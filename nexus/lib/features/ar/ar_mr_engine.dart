import 'dart:math' as math;
import 'dart:typed_data';

import 'ar_core.dart';
import 'ar_spatial.dart';

/// ステレオ MR セッションの進行段階。
enum ArMrStage { placing, ready, running, finished }

/// 3D 空間パネル上の操作ボタン種別。
enum ArMrPanelAction { start, restart, reposition, exit }

/// トリガー入力（selectstart）の処理結果。
enum ArMrSelectResult { none, lockedBoard, started, repositioned, hitSpot, exitRequested }

/// 3D HUD パネル内の正規化ボタン領域（UV: 左上 (0,0) ～ 右下 (1,1)）。
class ArMrButtonRect {
  const ArMrButtonRect({
    required this.action,
    required this.label,
    required this.u0,
    required this.v0,
    required this.u1,
    required this.v1,
    required this.accentHex,
  });

  final ArMrPanelAction action;
  final String label;
  final double u0;
  final double v0;
  final double u1;
  final double v1;
  final String accentHex;

  bool contains(double u, double v) => u >= u0 && u <= u1 && v >= v0 && v <= v1;
}

/// コントローラー振動フィードバック要求。
class ArMrHapticPulse {
  const ArMrHapticPulse({
    required this.handIndex,
    required this.intensity,
    required this.durationMs,
  });

  final int handIndex;
  final double intensity;
  final int durationMs;
}

/// 1 本の XR コントローラー（またはハンドレイ）の現在姿勢。
class ArMrControllerPose {
  const ArMrControllerPose({
    required this.handIndex,
    required this.rayOrigin,
    required this.rayDir,
    this.gripPos,
    this.gripForward,
    this.gripMatrix,
    this.thumbstickY = 0.0,
  });

  final int handIndex;
  final ArVec3 rayOrigin;
  final ArVec3 rayDir;
  final ArVec3? gripPos;
  final ArVec3? gripForward;
  final Float32List? gripMatrix;
  final double thumbstickY;

  /// 物理接触判定に用いるマレット先端のワールド座標。
  ArVec3? get malletTipPos {
    final g = gripPos;
    final f = gripForward;
    if (g == null || f == null) return null;
    return g + f * ArMrEngine.malletTipOffsetMeters;
  }
}

/// 毎フレーム計算されるコントローラーごとのレーザー照準結果。
class ArMrControllerHover {
  const ArMrControllerHover({
    required this.handIndex,
    required this.rayLength,
    required this.hitPointWorld,
    required this.hoveredSpotIndex,
    required this.hoveredAction,
  });

  final int handIndex;
  final double rayLength;
  final ArVec3? hitPointWorld;
  final int? hoveredSpotIndex;
  final ArMrPanelAction? hoveredAction;
}

/// フレーム更新結果（描画と振動再生に必要な出力）。
class ArMrFrameOutput {
  const ArMrFrameOutput({
    required this.hovers,
    required this.haptics,
    required this.hoveredAction,
    required this.hoveredSpotIndex,
  });

  final List<ArMrControllerHover> hovers;
  final List<ArMrHapticPulse> haptics;
  final ArMrPanelAction? hoveredAction;
  final int? hoveredSpotIndex;
}

/// PICO 4 等ステレオ WebXR MR 向けの純 Dart 空間ロジック＆当たり判定エンジン。
///
/// 外部 JS / WebGL に依存しないため、配置水平化・レイキャスト・物理接触・状態遷移を
/// すべて単体テストで厳密検証できる。
class ArMrEngine {
  ArMrEngine({ArCore? core}) : core = core ?? ArCore();

  static const double cellSpacing = 0.14;
  static const double spotRadius = 0.052;
  static const double maxRiseHeight = 0.115;
  static const double boardHalfExtent = 0.23;

  /// マレット先端までのコントローラー前方オフセット（m）。
  static const double malletTipOffsetMeters = 0.14;

  /// 物理ハンマー接触の水平ヒット半径（m）。
  static const double malletHitRadius = 0.068;

  /// 3D HUD パネルの盤面ローカル配置・寸法（m）。
  static const ArVec3 panelCenterLocal = ArVec3(0.0, 0.25, -0.27);
  static const double panelWidth = 0.50;
  static const double panelHeight = 0.19;
  static const double panelTiltRad = 0.30; // 約 17° 上向きチルト

  final ArCore core;

  ArMrStage stage = ArMrStage.placing;

  /// 現在の盤面ワールド変換行列（列優先 4×4、+Y 鉛直上向き・+Z ユーザー向き）。
  Float32List? boardMatrix;

  /// 現在の配置候補が実空間 Hit-Test による吸着か（false なら手動前方配置）。
  bool hasSurfaceHit = false;

  /// Hit-Test が得られない場合の手動配置距離（m）。
  double fallbackDistanceMeters = 0.85;

  final Map<int, Set<int>> _insideSpotsByHand = {};
  final Map<int, ArMrControllerHover> _lastHoverByHand = {};
  bool _hasValidPreview = false;

  /// 現在のステージで 3D パネルに表示するボタン一覧。
  List<ArMrButtonRect> currentPanelButtons() {
    switch (stage) {
      case ArMrStage.placing:
        return const [
          ArMrButtonRect(
            action: ArMrPanelAction.exit,
            label: '終了',
            u0: 0.72,
            v0: 0.66,
            u1: 0.95,
            v1: 0.92,
            accentHex: '#FF5252',
          ),
        ];
      case ArMrStage.ready:
        return const [
          ArMrButtonRect(
            action: ArMrPanelAction.reposition,
            label: '再配置',
            u0: 0.04,
            v0: 0.64,
            u1: 0.31,
            v1: 0.92,
            accentHex: '#4FC3F7',
          ),
          ArMrButtonRect(
            action: ArMrPanelAction.start,
            label: 'スタート',
            u0: 0.34,
            v0: 0.64,
            u1: 0.70,
            v1: 0.92,
            accentHex: '#00E676',
          ),
          ArMrButtonRect(
            action: ArMrPanelAction.exit,
            label: '終了',
            u0: 0.73,
            v0: 0.64,
            u1: 0.96,
            v1: 0.92,
            accentHex: '#FF5252',
          ),
        ];
      case ArMrStage.running:
        return const [
          ArMrButtonRect(
            action: ArMrPanelAction.reposition,
            label: '再配置',
            u0: 0.04,
            v0: 0.66,
            u1: 0.35,
            v1: 0.92,
            accentHex: '#4FC3F7',
          ),
          ArMrButtonRect(
            action: ArMrPanelAction.exit,
            label: '終了',
            u0: 0.65,
            v0: 0.66,
            u1: 0.96,
            v1: 0.92,
            accentHex: '#FF5252',
          ),
        ];
      case ArMrStage.finished:
        return const [
          ArMrButtonRect(
            action: ArMrPanelAction.reposition,
            label: '再配置',
            u0: 0.04,
            v0: 0.64,
            u1: 0.31,
            v1: 0.92,
            accentHex: '#4FC3F7',
          ),
          ArMrButtonRect(
            action: ArMrPanelAction.restart,
            label: 'もう一度',
            u0: 0.34,
            v0: 0.64,
            u1: 0.70,
            v1: 0.92,
            accentHex: '#00E676',
          ),
          ArMrButtonRect(
            action: ArMrPanelAction.exit,
            label: '終了',
            u0: 0.73,
            v0: 0.64,
            u1: 0.96,
            v1: 0.92,
            accentHex: '#FF5252',
          ),
        ];
    }
  }

  /// 3×3 スポット [index] の盤面ローカル中心座標。
  static ArVec3 spotLocalCenter(int index) {
    final row = (index ~/ 3) - 1;
    final col = (index % 3) - 1;
    return ArVec3(col * cellSpacing, 0.0, row * cellSpacing);
  }

  /// 指定位置 [origin] に水平（+Y 鉛直上向き）かつユーザー [viewerPos] 向き（+Z）の
  /// 4×4 列優先変換行列を構築する。
  static Float32List buildLevelBoardMatrix({
    required ArVec3 origin,
    required ArVec3 viewerPos,
  }) {
    final dx = viewerPos.x - origin.x;
    final dz = viewerPos.z - origin.z;
    final horizLen = math.sqrt(dx * dx + dz * dz);
    final zAxis = horizLen > 1e-4
        ? ArVec3(dx / horizLen, 0.0, dz / horizLen)
        : const ArVec3(0.0, 0.0, 1.0);
    const yAxis = ArVec3(0.0, 1.0, 0.0);
    final xAxis = yAxis.cross(zAxis).normalized(const ArVec3(1.0, 0.0, 0.0));

    return Float32List.fromList([
      xAxis.x, xAxis.y, xAxis.z, 0.0, // col 0 (+X)
      yAxis.x, yAxis.y, yAxis.z, 0.0, // col 1 (+Y)
      zAxis.x, zAxis.y, zAxis.z, 0.0, // col 2 (+Z, toward viewer)
      origin.x, origin.y, origin.z, 1.0, // col 3 (translation)
    ]);
  }

  /// ワールド座標点 [worldPt] を剛体 4×4 行列 [boardMat] のローカル座標へ変換する。
  static ArVec3 worldToBoardPoint(Float32List boardMat, ArVec3 worldPt) {
    final dx = worldPt.x - boardMat[12];
    final dy = worldPt.y - boardMat[13];
    final dz = worldPt.z - boardMat[14];
    return ArVec3(
      boardMat[0] * dx + boardMat[1] * dy + boardMat[2] * dz,
      boardMat[4] * dx + boardMat[5] * dy + boardMat[6] * dz,
      boardMat[8] * dx + boardMat[9] * dy + boardMat[10] * dz,
    );
  }

  /// ワールド方向ベクトル [worldDir] を剛体 4×4 行列 [boardMat] のローカル方向へ変換する。
  static ArVec3 worldToBoardDir(Float32List boardMat, ArVec3 worldDir) {
    return ArVec3(
      boardMat[0] * worldDir.x +
          boardMat[1] * worldDir.y +
          boardMat[2] * worldDir.z,
      boardMat[4] * worldDir.x +
          boardMat[5] * worldDir.y +
          boardMat[6] * worldDir.z,
      boardMat[8] * worldDir.x +
          boardMat[9] * worldDir.y +
          boardMat[10] * worldDir.z,
    ).normalized();
  }

  /// 盤面ローカル座標点 [localPt] をワールド座標へ変換する。
  static ArVec3 boardToWorldPoint(Float32List boardMat, ArVec3 localPt) {
    return ArVec3(
      boardMat[0] * localPt.x +
          boardMat[4] * localPt.y +
          boardMat[8] * localPt.z +
          boardMat[12],
      boardMat[1] * localPt.x +
          boardMat[5] * localPt.y +
          boardMat[9] * localPt.z +
          boardMat[13],
      boardMat[2] * localPt.x +
          boardMat[6] * localPt.y +
          boardMat[10] * localPt.z +
          boardMat[14],
    );
  }

  /// 配置モードに戻す（再配置）。
  void beginReposition() {
    core.resetToReady();
    stage = ArMrStage.placing;
    _insideSpotsByHand.clear();
  }

  /// セッション状態を初期化する。
  void reset() {
    core.resetToReady();
    stage = ArMrStage.placing;
    boardMatrix = null;
    hasSurfaceHit = false;
    _hasValidPreview = false;
    _insideSpotsByHand.clear();
    _lastHoverByHand.clear();
  }

  /// 毎フレームの進行更新・配置プレビュー更新・ホバー計算・物理ハンマー衝突判定を行う。
  ArMrFrameOutput updateFrame({
    required double dtSeconds,
    required ArVec3 viewerPos,
    required ArVec3 viewerForward,
    required List<ArMrControllerPose> controllers,
    Float32List? hitPoseMatrix,
    Float32List? anchorMatrix,
  }) {
    final haptics = <ArMrHapticPulse>[];

    // 1. 盤面位置の更新
    if (stage == ArMrStage.placing) {
      // 親指スティック上下でフォールバック距離を調整（-1: 上倒しで遠ざける）
      for (final c in controllers) {
        if (c.thumbstickY.abs() > 0.15) {
          fallbackDistanceMeters =
              (fallbackDistanceMeters - c.thumbstickY * dtSeconds * 0.75)
                  .clamp(0.45, 1.80);
        }
      }

      if (hitPoseMatrix != null) {
        final hitOrigin = ArVec3(
          hitPoseMatrix[12],
          hitPoseMatrix[13],
          hitPoseMatrix[14],
        );
        boardMatrix = buildLevelBoardMatrix(
          origin: hitOrigin,
          viewerPos: viewerPos,
        );
        hasSurfaceHit = true;
        _hasValidPreview = true;
      } else if (controllers.isNotEmpty) {
        final primary = controllers.first;
        final previewOrigin =
            primary.rayOrigin + primary.rayDir * fallbackDistanceMeters;
        boardMatrix = buildLevelBoardMatrix(
          origin: previewOrigin,
          viewerPos: viewerPos,
        );
        hasSurfaceHit = false;
        _hasValidPreview = true;
      } else {
        // コントローラー未検出時は視線前方の机高さ（視点 -0.35m）にプレビュー
        final flatFwd = ArVec3(
          viewerForward.x,
          0.0,
          viewerForward.z,
        ).normalized(const ArVec3(0, 0, -1));
        final previewOrigin =
            viewerPos + flatFwd * fallbackDistanceMeters + const ArVec3(0, -0.35, 0);
        boardMatrix = buildLevelBoardMatrix(
          origin: previewOrigin,
          viewerPos: viewerPos,
        );
        hasSurfaceHit = false;
        _hasValidPreview = true;
      }
    } else if (anchorMatrix != null) {
      // アンカー追跡中は実空間アンカー位置を水平化して反映
      final anchorOrigin = ArVec3(
        anchorMatrix[12],
        anchorMatrix[13],
        anchorMatrix[14],
      );
      final current = boardMatrix;
      if (current != null) {
        // 初期配置時の向きを保ったままアンカー位置だけ追従させる
        final updated = Float32List.fromList(current);
        updated[12] = anchorOrigin.x;
        updated[13] = anchorOrigin.y;
        updated[14] = anchorOrigin.z;
        boardMatrix = updated;
      } else {
        boardMatrix = buildLevelBoardMatrix(
          origin: anchorOrigin,
          viewerPos: viewerPos,
        );
      }
    }

    // 2. タイマー・出現進行
    if (stage == ArMrStage.running) {
      core.tick(dtSeconds);
      if (core.phase == ArPhase.finished) {
        stage = ArMrStage.finished;
        _insideSpotsByHand.clear();
      }
    }

    // 3. 物理ハンマー接触判定（running 中のみ）
    final mat = boardMatrix;
    if (stage == ArMrStage.running && mat != null) {
      for (final controller in controllers) {
        final tipWorld = controller.malletTipPos;
        if (tipWorld == null) continue;
        final tipLocal = worldToBoardPoint(mat, tipWorld);
        final prevInside = _insideSpotsByHand.putIfAbsent(
          controller.handIndex,
          () => <int>{},
        );
        final nextInside = <int>{};

        for (final spot in core.spots) {
          final center = spotLocalCenter(spot.index);
          final dx = tipLocal.x - center.x;
          final dz = tipLocal.z - center.z;
          final horizSq = dx * dx + dz * dz;
          final activeTop = math.max(0.04, spot.progress * maxRiseHeight) + 0.045;
          final inside =
              horizSq <= malletHitRadius * malletHitRadius &&
              tipLocal.y >= -0.025 &&
              tipLocal.y <= activeTop;
          if (!inside) continue;

          nextInside.add(spot.index);
          if (!prevInside.contains(spot.index) && spot.isTargetable) {
            final outcome = core.tapSpot(spot.index);
            if (outcome.matched) {
              haptics.add(_hapticForOutcome(controller.handIndex, outcome));
            }
          }
        }
        prevInside
          ..clear()
          ..addAll(nextInside);
      }
    }

    // 4. コントローラーごとのレーザー照準（スポット＆3Dパネルボタン）
    final hovers = <ArMrControllerHover>[];
    ArMrPanelAction? anyHoveredAction;
    int? anyHoveredSpot;
    _lastHoverByHand.clear();

    for (final controller in controllers) {
      final hover = _raycastController(controller, mat);
      hovers.add(hover);
      _lastHoverByHand[controller.handIndex] = hover;
      anyHoveredAction ??= hover.hoveredAction;
      anyHoveredSpot ??= hover.hoveredSpotIndex;
    }

    return ArMrFrameOutput(
      hovers: hovers,
      haptics: haptics,
      hoveredAction: anyHoveredAction,
      hoveredSpotIndex: anyHoveredSpot,
    );
  }

  /// コントローラーのトリガー押下（selectstart）を処理する。
  ({ArMrSelectResult result, ArMrHapticPulse? haptic}) handleSelect(
    int handIndex,
  ) {
    final hover = _lastHoverByHand[handIndex];

    // 3D パネル上のボタン操作はどのステージでも優先
    final action = hover?.hoveredAction;
    if (action != null) {
      switch (action) {
        case ArMrPanelAction.start:
        case ArMrPanelAction.restart:
          core.start();
          stage = ArMrStage.running;
          _insideSpotsByHand.clear();
          return (
            result: ArMrSelectResult.started,
            haptic: ArMrHapticPulse(
              handIndex: handIndex,
              intensity: 0.45,
              durationMs: 45,
            ),
          );
        case ArMrPanelAction.reposition:
          beginReposition();
          return (
            result: ArMrSelectResult.repositioned,
            haptic: ArMrHapticPulse(
              handIndex: handIndex,
              intensity: 0.35,
              durationMs: 40,
            ),
          );
        case ArMrPanelAction.exit:
          return (
            result: ArMrSelectResult.exitRequested,
            haptic: ArMrHapticPulse(
              handIndex: handIndex,
              intensity: 0.35,
              durationMs: 40,
            ),
          );
      }
    }

    if (stage == ArMrStage.placing) {
      if (!_hasValidPreview || boardMatrix == null) {
        return (result: ArMrSelectResult.none, haptic: null);
      }
      stage = ArMrStage.ready;
      return (
        result: ArMrSelectResult.lockedBoard,
        haptic: ArMrHapticPulse(
          handIndex: handIndex,
          intensity: 0.55,
          durationMs: 60,
        ),
      );
    }

    if (stage == ArMrStage.running) {
      final spotIndex = hover?.hoveredSpotIndex;
      if (spotIndex != null) {
        final outcome = core.tapSpot(spotIndex);
        if (outcome.matched) {
          return (
            result: ArMrSelectResult.hitSpot,
            haptic: _hapticForOutcome(handIndex, outcome),
          );
        }
      }
    }

    return (result: ArMrSelectResult.none, haptic: null);
  }

  /// グリップ押下（squeezestart）で配置モードへ戻す。
  ArMrHapticPulse? handleSqueeze(int handIndex) {
    if (stage == ArMrStage.placing) return null;
    beginReposition();
    return ArMrHapticPulse(
      handIndex: handIndex,
      intensity: 0.35,
      durationMs: 45,
    );
  }

  ArMrHapticPulse _hapticForOutcome(int handIndex, ArTapOutcome outcome) {
    switch (outcome.kind) {
      case ArSpotKind.bonus:
        return ArMrHapticPulse(
          handIndex: handIndex,
          intensity: 0.95,
          durationMs: 110,
        );
      case ArSpotKind.blocked:
        return ArMrHapticPulse(
          handIndex: handIndex,
          intensity: 1.0,
          durationMs: 180,
        );
      case ArSpotKind.standard:
      case null:
        return ArMrHapticPulse(
          handIndex: handIndex,
          intensity: 0.65,
          durationMs: 65,
        );
    }
  }

  ArMrControllerHover _raycastController(
    ArMrControllerPose controller,
    Float32List? boardMat,
  ) {
    const defaultLength = 1.6;
    if (boardMat == null) {
      return ArMrControllerHover(
        handIndex: controller.handIndex,
        rayLength: defaultLength,
        hitPointWorld: null,
        hoveredSpotIndex: null,
        hoveredAction: null,
      );
    }

    final localOrigin = worldToBoardPoint(boardMat, controller.rayOrigin);
    final localDir = worldToBoardDir(boardMat, controller.rayDir);

    // 1. 3D HUD パネルとの交差判定
    final panelHit = _raycastPanel(localOrigin, localDir);
    if (panelHit != null) {
      ArMrPanelAction? action;
      for (final btn in currentPanelButtons()) {
        if (btn.contains(panelHit.u, panelHit.v)) {
          action = btn.action;
          break;
        }
      }
      final worldHit = boardToWorldPoint(boardMat, panelHit.localPos);
      return ArMrControllerHover(
        handIndex: controller.handIndex,
        rayLength: panelHit.t,
        hitPointWorld: worldHit,
        hoveredSpotIndex: null,
        hoveredAction: action,
      );
    }

    // 2. 出現中ターゲットの 3D バウンディング球との交差判定
    if (stage == ArMrStage.running) {
      double bestT = double.infinity;
      int? bestSpot;
      ArVec3? bestLocal;
      for (final spot in core.spots) {
        if (!spot.isTargetable) continue;
        final c = spotLocalCenter(spot.index);
        final height = spot.progress.clamp(0.0, 1.0) * maxRiseHeight;
        final sphereCenter = ArVec3(c.x, height * 0.55 + 0.02, c.z);
        const radius = spotRadius * 1.35;
        final t = _raySphereIntersect(localOrigin, localDir, sphereCenter, radius);
        if (t != null && t < bestT) {
          bestT = t;
          bestSpot = spot.index;
          bestLocal = localOrigin + localDir * t;
        }
      }
      if (bestSpot != null && bestLocal != null) {
        return ArMrControllerHover(
          handIndex: controller.handIndex,
          rayLength: bestT,
          hitPointWorld: boardToWorldPoint(boardMat, bestLocal),
          hoveredSpotIndex: bestSpot,
          hoveredAction: null,
        );
      }
    }

    // 3. 盤面平面（y = 0）との交差判定（レーザー先端ドット用）
    if (localDir.y.abs() > 1e-4) {
      final t = -localOrigin.y / localDir.y;
      if (t > 0.05 && t < 3.0) {
        final hitLocal = localOrigin + localDir * t;
        if (hitLocal.x.abs() <= boardHalfExtent * 1.15 &&
            hitLocal.z.abs() <= boardHalfExtent * 1.15) {
          return ArMrControllerHover(
            handIndex: controller.handIndex,
            rayLength: t,
            hitPointWorld: boardToWorldPoint(boardMat, hitLocal),
            hoveredSpotIndex: null,
            hoveredAction: null,
          );
        }
      }
    }

    return ArMrControllerHover(
      handIndex: controller.handIndex,
      rayLength: defaultLength,
      hitPointWorld: null,
      hoveredSpotIndex: null,
      hoveredAction: null,
    );
  }

  ({double t, double u, double v, ArVec3 localPos})? _raycastPanel(
    ArVec3 rayOrigin,
    ArVec3 rayDir,
  ) {
    final sinT = math.sin(panelTiltRad);
    final cosT = math.cos(panelTiltRad);
    final normal = ArVec3(0.0, sinT, cosT);
    final up = ArVec3(0.0, cosT, -sinT);
    const right = ArVec3(1.0, 0.0, 0.0);

    final denom = rayDir.dot(normal);
    if (denom.abs() < 1e-5) return null;
    final t = (panelCenterLocal - rayOrigin).dot(normal) / denom;
    if (t <= 0.05 || t > 4.0) return null;

    final hit = rayOrigin + rayDir * t;
    final rel = hit - panelCenterLocal;
    final localX = rel.dot(right);
    final localY = rel.dot(up);
    if (localX.abs() > panelWidth * 0.5 || localY.abs() > panelHeight * 0.5) {
      return null;
    }

    final u = (localX / panelWidth) + 0.5;
    final v = 0.5 - (localY / panelHeight);
    return (t: t, u: u, v: v, localPos: hit);
  }

  static double? _raySphereIntersect(
    ArVec3 origin,
    ArVec3 dir,
    ArVec3 center,
    double radius,
  ) {
    final oc = origin - center;
    final b = oc.dot(dir);
    final c = oc.dot(oc) - radius * radius;
    final disc = b * b - c;
    if (disc < 0) return null;
    final sqrtD = math.sqrt(disc);
    final t0 = -b - sqrtD;
    if (t0 > 0.03) return t0;
    final t1 = -b + sqrtD;
    if (t1 > 0.03) return t1;
    return null;
  }
}
