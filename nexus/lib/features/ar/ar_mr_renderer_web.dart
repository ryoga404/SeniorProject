import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'ar_core.dart';
import 'ar_mr_engine.dart';
import 'ar_spatial.dart';

class _GlMesh {
  const _GlMesh({
    required this.posBuf,
    required this.normBuf,
    required this.idxBuf,
    required this.indexCount,
  });

  final web.WebGLBuffer posBuf;
  final web.WebGLBuffer normBuf;
  final web.WebGLBuffer idxBuf;
  final int indexCount;
}

/// PICO 4 等ステレオ WebXR パススルー向けの純 WebGL 1.0 3D レンダラー。
///
/// 外部ライブラリを一切使用せず、左右両眼へ以下を描画する：
/// - 机面クリップ（vBoardY < 0 を discard）付き 3×3 穴・3D ターゲット
/// - 両手コントローラーの 3D マレット・レーザーポインター・照準ドット
/// - Canvas2D 動的テクスチャによる 3D 空間 HUD パネル（ボタン操作対応）およびスコアポップアップ
class ArMrRendererWeb {
  ArMrRendererWeb(this._gl);

  final web.WebGLRenderingContext _gl;

  // シェーダー 1: 陰影付き 3D メッシュ
  web.WebGLProgram? _meshProg;
  int _aPos = -1;
  int _aNorm = -1;
  web.WebGLUniformLocation? _uProj;
  web.WebGLUniformLocation? _uView;
  web.WebGLUniformLocation? _uBoard;
  web.WebGLUniformLocation? _uLocal;
  web.WebGLUniformLocation? _uColor;
  web.WebGLUniformLocation? _uClipBelowZero;
  web.WebGLUniformLocation? _uUnlit;

  // シェーダー 2: テクスチャ付き 3D クワッド（HUD / フローティングスコア）
  web.WebGLProgram? _quadProg;
  int _qaPos = -1;
  int _qaUv = -1;
  web.WebGLUniformLocation? _quProj;
  web.WebGLUniformLocation? _quView;
  web.WebGLUniformLocation? _quModel;
  web.WebGLUniformLocation? _quTex;
  web.WebGLUniformLocation? _quAlpha;

  // プロシージャル 3D メッシュ
  _GlMesh? _boxMesh;
  _GlMesh? _cylMesh;
  _GlMesh? _sphereMesh;
  _GlMesh? _ringMesh;
  web.WebGLBuffer? _quadPosBuf;
  web.WebGLBuffer? _quadUvBuf;
  web.WebGLBuffer? _quadIdxBuf;

  // 動的 3D HUD テクスチャ
  web.HTMLCanvasElement? _hudCanvas;
  web.CanvasRenderingContext2D? _hudCtx;
  web.WebGLTexture? _hudTex;
  String _lastHudSignature = '';

  // スコアポップアップ用テクスチャキャッシュ
  final Map<String, web.WebGLTexture> _popupTexCache = {};

  static final Float32List _identityMat4 = Float32List.fromList([
    1, 0, 0, 0, //
    0, 1, 0, 0, //
    0, 0, 1, 0, //
    0, 0, 0, 1, //
  ]);

  bool initialize() {
    _meshProg = _compileProgram(_meshVertSrc, _meshFragSrc);
    _quadProg = _compileProgram(_quadVertSrc, _quadFragSrc);
    if (_meshProg == null || _quadProg == null) return false;

    final mp = _meshProg!;
    _aPos = _gl.getAttribLocation(mp, 'aPos');
    _aNorm = _gl.getAttribLocation(mp, 'aNorm');
    _uProj = _gl.getUniformLocation(mp, 'uProj');
    _uView = _gl.getUniformLocation(mp, 'uView');
    _uBoard = _gl.getUniformLocation(mp, 'uBoard');
    _uLocal = _gl.getUniformLocation(mp, 'uLocal');
    _uColor = _gl.getUniformLocation(mp, 'uColor');
    _uClipBelowZero = _gl.getUniformLocation(mp, 'uClipBelowZero');
    _uUnlit = _gl.getUniformLocation(mp, 'uUnlit');

    final qp = _quadProg!;
    _qaPos = _gl.getAttribLocation(qp, 'aPos');
    _qaUv = _gl.getAttribLocation(qp, 'aUv');
    _quProj = _gl.getUniformLocation(qp, 'uProj');
    _quView = _gl.getUniformLocation(qp, 'uView');
    _quModel = _gl.getUniformLocation(qp, 'uModel');
    _quTex = _gl.getUniformLocation(qp, 'uTex');
    _quAlpha = _gl.getUniformLocation(qp, 'uAlpha');

    _boxMesh = _buildBoxMesh();
    _cylMesh = _buildCylinderMesh(20);
    _sphereMesh = _buildSphereMesh(10, 16);
    _ringMesh = _buildRingMesh(24, 0.84, 1.12);
    _initQuadBuffers();
    _initHudTexture();

    return true;
  }

  /// フレーム開始時にパススルー透過クリアを行う。
  void beginFrame(JSAny? framebuffer) {
    final glObj = _gl as JSObject;
    glObj.callMethod<JSAny?>(
      'bindFramebuffer'.toJS,
      web.WebGLRenderingContext.FRAMEBUFFER.toJS,
      framebuffer,
    );
    _gl.clearColor(0.0, 0.0, 0.0, 0.0);
    _gl.clearDepth(1.0);
    _gl.enable(web.WebGLRenderingContext.DEPTH_TEST);
    _gl.depthFunc(web.WebGLRenderingContext.LEQUAL);
    _gl.enable(web.WebGLRenderingContext.BLEND);
    _gl.blendFuncSeparate(
      web.WebGLRenderingContext.SRC_ALPHA,
      web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
      web.WebGLRenderingContext.ONE,
      web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
    );
    _gl.clear(
      web.WebGLRenderingContext.COLOR_BUFFER_BIT |
          web.WebGLRenderingContext.DEPTH_BUFFER_BIT,
    );
  }

  /// 3D HUD テクスチャを状態変化時のみ更新する（フレームごとに 1 回呼ぶ）。
  void syncHudTexture(ArMrEngine engine, ArMrPanelAction? hoveredAction) {
    final core = engine.core;
    final sec = core.timeRemaining.ceil();
    final sig =
        '${engine.stage.index}|${core.score}|${core.combo}|$sec|'
        '${engine.hasSurfaceHit}|${hoveredAction?.index ?? -1}';
    if (sig == _lastHudSignature) return;
    _lastHudSignature = sig;
    _redrawHudCanvas(engine, hoveredAction);
  }

  /// 通常キャンバス（iPhone 等）の 3D オーバーレイを透過クリアする。
  void clearTransparent(int width, int height) {
    _gl.bindFramebuffer(web.WebGLRenderingContext.FRAMEBUFFER, null);
    _gl.viewport(0, 0, width, height);
    _gl.clearColor(0.0, 0.0, 0.0, 0.0);
    _gl.clearDepth(1.0);
    _gl.clear(
      web.WebGLRenderingContext.COLOR_BUFFER_BIT |
          web.WebGLRenderingContext.DEPTH_BUFFER_BIT,
    );
  }

  /// スマホ単眼（Android WebXR / iPhone 透過 WebGL キャンバス）向けに 3D 盤面＆ターゲットを描画する。
  void renderHandheld({
    required int vpX,
    required int vpY,
    required int vpWidth,
    required int vpHeight,
    required Float32List viewMatrix,
    required Float32List projectionMatrix,
    required Float32List boardMatrix,
    required ArCore core,
    required bool isPlacing,
    required bool showBoardFrame,
    bool hasSurfaceHit = true,
  }) {
    _gl.viewport(vpX, vpY, vpWidth, vpHeight);
    _gl.enable(web.WebGLRenderingContext.DEPTH_TEST);
    _gl.depthFunc(web.WebGLRenderingContext.LEQUAL);
    _gl.enable(web.WebGLRenderingContext.BLEND);
    _gl.blendFuncSeparate(
      web.WebGLRenderingContext.SRC_ALPHA,
      web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
      web.WebGLRenderingContext.ONE,
      web.WebGLRenderingContext.ONE_MINUS_SRC_ALPHA,
    );
    _gl.depthMask(true);

    _gl.useProgram(_meshProg);
    _gl.uniformMatrix4fv(_uProj, false, projectionMatrix.toJS);
    _gl.uniformMatrix4fv(_uView, false, viewMatrix.toJS);
    _gl.uniformMatrix4fv(_uBoard, false, boardMatrix.toJS);

    _drawBoardHoles(placing: isPlacing);
    if (!isPlacing) {
      _drawTargets(core.spots, null);
    }

    _gl.depthMask(false);
    _gl.uniform1f(_uClipBelowZero, 0.0);
    _gl.uniform1f(_uUnlit, 1.0);
    if (isPlacing || showBoardFrame) {
      _drawBoardFrame(placing: isPlacing, hasSurfaceHit: hasSurfaceHit);
    }
    if (!isPlacing) {
      _drawHitRings(core.spots, null);
    }
    _gl.depthMask(true);
  }

  /// 片眼ビューポート分の 3D シーンを描画する（左眼・右眼で 2 回呼ばれる）。
  void renderEye({
    required int vpX,
    required int vpY,
    required int vpWidth,
    required int vpHeight,
    required Float32List viewMatrix,
    required Float32List projectionMatrix,
    required ArMrEngine engine,
    required List<ArMrControllerPose> controllers,
    required ArMrFrameOutput frameOut,
    required ArVec3 viewerPos,
  }) {
    _gl.viewport(vpX, vpY, vpWidth, vpHeight);
    _gl.depthMask(true);

    final boardMat = engine.boardMatrix;
    final viewJs = viewMatrix.toJS;
    final projJs = projectionMatrix.toJS;

    // --- Pass 1: 不透明 3D メッシュ（盤面穴・ターゲット・マレット） ---
    _gl.useProgram(_meshProg);
    _gl.uniformMatrix4fv(_uProj, false, projJs);
    _gl.uniformMatrix4fv(_uView, false, viewJs);

    if (boardMat != null) {
      final boardJs = boardMat.toJS;
      _gl.uniformMatrix4fv(_uBoard, false, boardJs);

      _drawBoardHoles(placing: engine.stage == ArMrStage.placing);
      if (engine.stage != ArMrStage.placing) {
        _drawTargets(engine.core.spots, frameOut.hoveredSpotIndex);
      }
    }

    // コントローラー 3D マレット（ワールド空間）
    _gl.uniformMatrix4fv(_uBoard, false, _identityMat4.toJS);
    _gl.uniform1f(_uClipBelowZero, 0.0);
    _gl.uniform1f(_uUnlit, 0.0);
    for (final c in controllers) {
      _drawControllerMallet(c);
    }

    // --- Pass 2: 半透明オーバーレイ（ガイド枠・衝撃波・レーザー・3D HUD・ポップアップ） ---
    _gl.depthMask(false);

    if (boardMat != null) {
      _gl.uniformMatrix4fv(_uBoard, false, boardMat.toJS);
      _gl.uniform1f(_uClipBelowZero, 0.0);
      _gl.uniform1f(_uUnlit, 1.0);
      if (engine.stage == ArMrStage.placing || engine.stage == ArMrStage.ready) {
        _drawBoardFrame(
          placing: engine.stage == ArMrStage.placing,
          hasSurfaceHit: engine.hasSurfaceHit,
        );
      }
      _drawHitRings(engine.core.spots, frameOut.hoveredSpotIndex);
    }

    // レーザーポインター＆照準ドット（ワールド空間）
    _gl.uniformMatrix4fv(_uBoard, false, _identityMat4.toJS);
    _gl.uniform1f(_uClipBelowZero, 0.0);
    _gl.uniform1f(_uUnlit, 1.0);
    for (var i = 0; i < controllers.length; i++) {
      final hover = i < frameOut.hovers.length ? frameOut.hovers[i] : null;
      _drawLaserRay(controllers[i], hover);
    }

    // 3D HUD パネル＆スコアポップアップ
    if (boardMat != null && _hudTex != null) {
      _gl.useProgram(_quadProg);
      _gl.uniformMatrix4fv(_quProj, false, projJs);
      _gl.uniformMatrix4fv(_quView, false, viewJs);
      _drawHudPanel(boardMat);
      _drawScorePopups(boardMat, engine.core.effects, viewerPos);
    }

    _gl.depthMask(true);
  }

  void _drawBoardHoles({required bool placing}) {
    final rimAlpha = placing ? 0.65 : 0.96;
    final holeAlpha = placing ? 0.45 : 0.94;

    _gl.uniform1f(_uClipBelowZero, 0.0);
    for (var i = 0; i < ArCore.spotCount; i++) {
      final c = ArMrEngine.spotLocalCenter(i);

      // 穴の暗い底面ディスク
      _gl.uniform1f(_uUnlit, 1.0);
      _drawMesh(
        _cylMesh!,
        _trs(c.x, 0.001, c.z, ArMrEngine.spotRadius * 0.94, 0.002, ArMrEngine.spotRadius * 0.94),
        0.06,
        0.04,
        0.03,
        holeAlpha,
      );

      // 立体的な縁リング
      _gl.uniform1f(_uUnlit, 0.0);
      _drawMesh(
        _ringMesh!,
        _trs(c.x, 0.004, c.z, ArMrEngine.spotRadius, 1.0, ArMrEngine.spotRadius),
        placing ? 0.0 : 0.43,
        placing ? 0.85 : 0.30,
        placing ? 0.98 : 0.25,
        rimAlpha,
      );
    }
  }

  void _drawTargets(List<ArSpot> spots, int? hoveredSpotIndex) {
    _gl.uniform1f(_uClipBelowZero, 1.0);
    _gl.uniform1f(_uUnlit, 0.0);

    for (final spot in spots) {
      if (spot.progress <= 0.01) continue;
      final c = ArMrEngine.spotLocalCenter(spot.index);
      final hit = spot.state == ArSpotState.hit;
      final hovered = hoveredSpotIndex == spot.index && spot.isTargetable;

      final squash = hit ? 0.66 : 1.0;
      final radius = ArMrEngine.spotRadius * (hit ? 0.88 : 0.78);
      final bodyH = 0.072 * squash;
      final rise = spot.progress.clamp(0.0, 1.0) * ArMrEngine.maxRiseHeight;
      final baseY = rise - bodyH - radius * 0.55;

      // 本体色
      late double br, bg, bb;
      late double ar, ag, ab;
      switch (spot.kind) {
        case ArSpotKind.standard:
          br = hovered ? 0.68 : 0.55;
          bg = hovered ? 0.46 : 0.36;
          bb = hovered ? 0.32 : 0.24;
          ar = 0.85;
          ag = 0.66;
          ab = 0.51;
        case ArSpotKind.bonus:
          br = 1.0;
          bg = 0.72;
          bb = 0.05;
          ar = 1.0;
          ag = 0.95;
          ab = 0.48;
        case ArSpotKind.blocked:
          br = 0.23;
          bg = 0.29;
          bb = 0.33;
          ar = 0.80;
          ag = 0.85;
          ab = 0.87;
      }

      // 胴体（円柱）
      _drawMesh(
        _cylMesh!,
        _trs(c.x, baseY, c.z, radius, bodyH, radius),
        br,
        bg,
        bb,
        1.0,
      );
      // 丸頭（球）
      final headY = baseY + bodyH;
      _drawMesh(
        _sphereMesh!,
        _trs(c.x, headY, c.z, radius, radius * squash, radius),
        br,
        bg,
        bb,
        1.0,
      );

      // 顔パーツ（正面 +Z 側）
      final faceY = headY - 0.008 * squash;
      _drawMesh(
        _sphereMesh!,
        _trs(
          c.x,
          faceY,
          c.z + radius * 0.74,
          radius * 0.54,
          radius * 0.36 * squash,
          radius * 0.32,
        ),
        ar,
        ag,
        ab,
        1.0,
      );

      // 鼻
      final isBlocked = spot.kind == ArSpotKind.blocked;
      _drawMesh(
        _sphereMesh!,
        _trs(
          c.x,
          faceY + 0.004 * squash,
          c.z + radius * 0.98,
          radius * 0.19,
          radius * 0.14 * squash,
          radius * 0.14,
        ),
        isBlocked ? 0.83 : 0.93,
        isBlocked ? 0.18 : 0.25,
        isBlocked ? 0.18 : 0.48,
        1.0,
      );

      // 両目
      final eyeY = headY + 0.012 * squash;
      final eyeDx = radius * 0.34;
      final eyeZ = c.z + radius * 0.82;
      for (final side in const [-1.0, 1.0]) {
        _drawMesh(
          _sphereMesh!,
          _trs(
            c.x + side * eyeDx,
            eyeY,
            eyeZ,
            radius * 0.12,
            radius * (hit ? 0.04 : 0.12) * squash,
            radius * 0.10,
          ),
          0.08,
          0.08,
          0.08,
          1.0,
        );
      }

      // ボーナス冠 / ブロック用ヘルメット＋トゲ
      final crownY = headY + radius * squash;
      if (spot.kind == ArSpotKind.bonus) {
        _drawMesh(
          _cylMesh!,
          _trs(c.x, crownY - 0.004, c.z, radius * 0.56, 0.018, radius * 0.56),
          1.0,
          0.92,
          0.0,
          1.0,
        );
        for (var k = 0; k < 4; k++) {
          final ang = k * math.pi * 0.5;
          _drawMesh(
            _boxMesh!,
            _trs(
              c.x + math.cos(ang) * radius * 0.42,
              crownY + 0.018,
              c.z + math.sin(ang) * radius * 0.42,
              0.009,
              0.016,
              0.009,
            ),
            1.0,
            0.84,
            0.0,
            1.0,
          );
        }
      } else if (spot.kind == ArSpotKind.blocked) {
        _drawMesh(
          _sphereMesh!,
          _trs(
            c.x,
            headY + 0.004 * squash,
            c.z,
            radius * 1.06,
            radius * 0.72 * squash,
            radius * 1.06,
          ),
          0.83,
          0.18,
          0.18,
          1.0,
        );
        for (final dx in const [-0.022, 0.0, 0.022]) {
          _drawMesh(
            _cylMesh!,
            _trs(c.x + dx, crownY - 0.005, c.z, 0.007, 0.024, 0.007),
            1.0,
            0.92,
            0.23,
            1.0,
          );
        }
      }
    }
    _gl.uniform1f(_uClipBelowZero, 0.0);
  }

  void _drawBoardFrame({required bool placing, required bool hasSurfaceHit}) {
    const half = ArMrEngine.boardHalfExtent;
    const thick = 0.006;
    const y = 0.003;
    final r = placing ? (hasSurfaceHit ? 0.0 : 1.0) : 0.0;
    final g = placing ? (hasSurfaceHit ? 0.90 : 0.75) : 0.90;
    final b = placing ? (hasSurfaceHit ? 1.0 : 0.20) : 0.46;
    final a = placing ? 0.85 : 0.55;

    // 4 辺のフレームバー
    _drawMesh(_boxMesh!, _trs(0, y, -half, half * 2 + thick, thick, thick), r, g, b, a);
    _drawMesh(_boxMesh!, _trs(0, y, half, half * 2 + thick, thick, thick), r, g, b, a);
    _drawMesh(_boxMesh!, _trs(-half, y, 0, thick, thick, half * 2), r, g, b, a);
    _drawMesh(_boxMesh!, _trs(half, y, 0, thick, thick, half * 2), r, g, b, a);

    // 配置プレビュー時は薄い半透明ベース面も表示
    if (placing) {
      _drawMesh(_boxMesh!, _trs(0, 0.0005, 0, half * 2, 0.001, half * 2), r, g, b, 0.14);
    }
  }

  void _drawHitRings(List<ArSpot> spots, int? hoveredSpotIndex) {
    for (final spot in spots) {
      final c = ArMrEngine.spotLocalCenter(spot.index);

      if (hoveredSpotIndex == spot.index && spot.isTargetable) {
        _drawMesh(
          _ringMesh!,
          _trs(c.x, 0.008, c.z, ArMrEngine.spotRadius * 1.18, 1.0, ArMrEngine.spotRadius * 1.18),
          0.0,
          0.95,
          1.0,
          0.85,
        );
      }

      if (spot.state == ArSpotState.hit) {
        final t = (spot.stateElapsed / 0.28).clamp(0.0, 1.0);
        final rad = ArMrEngine.spotRadius * (1.0 + t * 1.1);
        final alpha = (1.0 - t) * 0.88;
        final isBlocked = spot.kind == ArSpotKind.blocked;
        final isBonus = spot.kind == ArSpotKind.bonus;
        _drawMesh(
          _ringMesh!,
          _trs(c.x, 0.02 + t * 0.04, c.z, rad, 1.0, rad),
          isBlocked ? 1.0 : 1.0,
          isBlocked ? 0.30 : (isBonus ? 0.88 : 1.0),
          isBlocked ? 0.30 : (isBonus ? 0.15 : 1.0),
          alpha,
        );
      }
    }
  }

  void _drawControllerMallet(ArMrControllerPose c) {
    final g = c.gripPos;
    final fwd = c.gripForward;
    final gripMat = c.gripMatrix;
    if (g == null || fwd == null || gripMat == null) return;

    // 持ち手シャフト（grip ローカルで -Z 方向へ 0.14m 伸ばす）
    final shaftLocal = _trs(0, 0, -ArMrEngine.malletTipOffsetMeters * 0.5, 0.016, 0.016, ArMrEngine.malletTipOffsetMeters);
    _drawMesh(_boxMesh!, _mulMat4(gripMat, shaftLocal), 0.82, 0.85, 0.90, 0.95);

    // 先端ハンマーヘッド（円柱を横向きに配置）
    final headLocal = _mulMat4(
      _trs(0, 0, -ArMrEngine.malletTipOffsetMeters, 1, 1, 1),
      _rotZ(math.pi * 0.5),
    );
    final headScaled = _mulMat4(headLocal, _trs(0, -0.042, 0, 0.028, 0.084, 0.028));
    _drawMesh(_cylMesh!, _mulMat4(gripMat, headScaled), 0.95, 0.35, 0.18, 0.96);

    // 打面アクセントキャップ
    final tipDot = _trs(0, 0, -ArMrEngine.malletTipOffsetMeters, 0.032, 0.032, 0.032);
    _drawMesh(_sphereMesh!, _mulMat4(gripMat, tipDot), 1.0, 0.88, 0.25, 0.95);
  }

  void _drawLaserRay(ArMrControllerPose c, ArMrControllerHover? hover) {
    final len = hover?.rayLength ?? 1.5;
    final hasHit = hover?.hoveredAction != null || hover?.hoveredSpotIndex != null;
    final r = hasHit ? 0.0 : 0.45;
    final g = hasHit ? 1.0 : 0.92;
    final b = hasHit ? 0.65 : 1.0;

    final mid = c.rayOrigin + c.rayDir * (len * 0.5);
    final rayMat = _orientAlongZ(mid, c.rayDir, 0.005, 0.005, len);
    _drawMesh(_boxMesh!, rayMat, r, g, b, hasHit ? 0.95 : 0.72);

    final hitPt = hover?.hitPointWorld;
    if (hitPt != null) {
      _drawMesh(
        _sphereMesh!,
        _trs(hitPt.x, hitPt.y, hitPt.z, 0.015, 0.015, 0.015),
        r,
        g,
        b,
        0.98,
      );
    }
  }

  void _drawHudPanel(Float32List boardMat) {
    const c = ArMrEngine.panelCenterLocal;
    final localModel = _mulMat4(
      _trs(c.x, c.y, c.z, 1, 1, 1),
      _mulMat4(
        _rotX(-ArMrEngine.panelTiltRad),
        _trs(0, 0, 0, ArMrEngine.panelWidth, ArMrEngine.panelHeight, 1.0),
      ),
    );
    final worldModel = _mulMat4(boardMat, localModel);
    _drawTexturedQuad(worldModel, _hudTex!, 0.96);
  }

  void _drawScorePopups(
    Float32List boardMat,
    List<ArSpotEffect> effects,
    ArVec3 viewerPos,
  ) {
    for (final effect in effects) {
      final c = ArMrEngine.spotLocalCenter(effect.spotIndex);
      final t = (effect.elapsed / ArSpotEffect.durationSeconds).clamp(0.0, 1.0);
      final localPos = ArVec3(c.x, 0.13 + t * 0.10, c.z);
      final worldPos = ArMrEngine.boardToWorldPoint(boardMat, localPos);
      final toViewer = (viewerPos - worldPos).normalized(const ArVec3(0, 0, 1));
      final billMat = _billboardMat4(worldPos, toViewer, 0.14, 0.055);
      final tex = _getPopupTexture(effect);
      _drawTexturedQuad(billMat, tex, effect.opacity);
    }
  }

  void _drawMesh(
    _GlMesh mesh,
    Float32List localMat,
    double r,
    double g,
    double b,
    double a,
  ) {
    _gl.uniformMatrix4fv(_uLocal, false, localMat.toJS);
    _gl.uniform4f(_uColor, r, g, b, a);

    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, mesh.posBuf);
    _gl.enableVertexAttribArray(_aPos);
    _gl.vertexAttribPointer(
      _aPos,
      3,
      web.WebGLRenderingContext.FLOAT,
      false,
      0,
      0,
    );

    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, mesh.normBuf);
    _gl.enableVertexAttribArray(_aNorm);
    _gl.vertexAttribPointer(
      _aNorm,
      3,
      web.WebGLRenderingContext.FLOAT,
      false,
      0,
      0,
    );

    _gl.bindBuffer(web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER, mesh.idxBuf);
    _gl.drawElements(
      web.WebGLRenderingContext.TRIANGLES,
      mesh.indexCount,
      web.WebGLRenderingContext.UNSIGNED_SHORT,
      0,
    );
  }

  void _drawTexturedQuad(
    Float32List modelMat,
    web.WebGLTexture tex,
    double alpha,
  ) {
    _gl.uniformMatrix4fv(_quModel, false, modelMat.toJS);
    _gl.uniform1f(_quAlpha, alpha);
    _gl.activeTexture(web.WebGLRenderingContext.TEXTURE0);
    _gl.bindTexture(web.WebGLRenderingContext.TEXTURE_2D, tex);
    _gl.uniform1i(_quTex, 0);

    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _quadPosBuf);
    _gl.enableVertexAttribArray(_qaPos);
    _gl.vertexAttribPointer(
      _qaPos,
      3,
      web.WebGLRenderingContext.FLOAT,
      false,
      0,
      0,
    );

    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _quadUvBuf);
    _gl.enableVertexAttribArray(_qaUv);
    _gl.vertexAttribPointer(
      _qaUv,
      2,
      web.WebGLRenderingContext.FLOAT,
      false,
      0,
      0,
    );

    _gl.bindBuffer(web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER, _quadIdxBuf);
    _gl.drawElements(
      web.WebGLRenderingContext.TRIANGLES,
      6,
      web.WebGLRenderingContext.UNSIGNED_SHORT,
      0,
    );
  }

  void _initHudTexture() {
    final canvas = web.HTMLCanvasElement()
      ..width = 512
      ..height = 196;
    _hudCanvas = canvas;
    _hudCtx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    final tex = _gl.createTexture();
    if (tex == null) return;
    _hudTex = tex;
    _gl.bindTexture(web.WebGLRenderingContext.TEXTURE_2D, tex);
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_WRAP_S,
      web.WebGLRenderingContext.CLAMP_TO_EDGE,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_WRAP_T,
      web.WebGLRenderingContext.CLAMP_TO_EDGE,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_MIN_FILTER,
      web.WebGLRenderingContext.LINEAR,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_MAG_FILTER,
      web.WebGLRenderingContext.LINEAR,
    );
  }

  void _redrawHudCanvas(ArMrEngine engine, ArMrPanelAction? hoveredAction) {
    final ctx = _hudCtx;
    final canvas = _hudCanvas;
    final tex = _hudTex;
    if (ctx == null || canvas == null || tex == null) return;

    final w = canvas.width.toDouble();
    final h = canvas.height.toDouble();
    ctx.clearRect(0, 0, w, h);

    // 背景パネル
    _fillRoundedRect(ctx, 4, 4, w - 8, h - 8, 22, 'rgba(10, 16, 28, 0.88)');
    _strokeRoundedRect(
      ctx,
      4,
      4,
      w - 8,
      h - 8,
      22,
      engine.stage == ArMrStage.placing ? '#00E5FF' : '#00E676',
      3,
    );

    final core = engine.core;
    ctx.textBaseline = 'middle';

    switch (engine.stage) {
      case ArMrStage.placing:
        ctx.fillStyle = '#FFFFFF'.toJS;
        ctx.font = 'bold 28px sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText('机に向けてトリガーで配置', w * 0.5, 48);
        ctx.fillStyle = '#B0BEC5'.toJS;
        ctx.font = '19px sans-serif';
        ctx.fillText(
          engine.hasSurfaceHit
              ? '実空間の平面を検出しました'
              : 'スティック上下で距離を調整できます',
          w * 0.5,
          92,
        );
      case ArMrStage.ready:
        ctx.fillStyle = '#69F0AE'.toJS;
        ctx.font = 'bold 22px sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText('MR 空間ロック完了', w * 0.5, 38);
        ctx.fillStyle = '#FFFFFF'.toJS;
        ctx.font = 'bold 26px sans-serif';
        ctx.fillText('AR 空間ターゲット', w * 0.5, 74);
        ctx.fillStyle = '#CFD8DC'.toJS;
        ctx.font = '17px sans-serif';
        ctx.fillText('直接叩く / レーザー＋トリガー 両対応', w * 0.5, 104);
      case ArMrStage.running:
        ctx.fillStyle = '#FFFFFF'.toJS;
        ctx.font = 'bold 30px sans-serif';
        ctx.textAlign = 'left';
        ctx.fillText('SCORE ${core.score}', 26, 44);

        final sec = core.timeRemaining.ceil();
        ctx.fillStyle = (sec <= 10 ? '#FF5252' : '#FFFFFF').toJS;
        ctx.textAlign = 'right';
        ctx.fillText('${sec}s', w - 26, 44);

        if (core.combo >= 2) {
          ctx.fillStyle = '#FFD54F'.toJS;
          ctx.font = 'bold 22px sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('${core.combo} COMBO', w * 0.5, 44);
        }

        // 残り時間ゲージ
        final ratio = (core.timeRemaining / ArCore.sessionDurationSeconds)
            .clamp(0.0, 1.0);
        _fillRoundedRect(ctx, 26, 78, w - 52, 18, 9, 'rgba(255,255,255,0.18)');
        _fillRoundedRect(
          ctx,
          26,
          78,
          (w - 52) * ratio,
          18,
          9,
          sec <= 10 ? '#FF5252' : '#69F0AE',
        );
      case ArMrStage.finished:
        ctx.fillStyle = '#FFD54F'.toJS;
        ctx.font = 'bold 30px sans-serif';
        ctx.textAlign = 'left';
        ctx.fillText('RANK ${core.rank}', 28, 46);
        ctx.fillStyle = '#FFFFFF'.toJS;
        ctx.textAlign = 'right';
        ctx.fillText('${core.score} pts', w - 28, 46);

        final acc = (core.accuracy * 100).round();
        ctx.fillStyle = '#CFD8DC'.toJS;
        ctx.font = '20px sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText(
          'ヒット ${core.hits}   最大コンボ ${core.maxCombo}   命中率 $acc%',
          w * 0.5,
          92,
        );
    }

    // 3D ボタン描画（ArMrEngine の UV 定義と厳密一致）
    for (final btn in engine.currentPanelButtons()) {
      final bx = btn.u0 * w;
      final by = btn.v0 * h;
      final bw = (btn.u1 - btn.u0) * w;
      final bh = (btn.v1 - btn.v0) * h;
      final isHovered = hoveredAction == btn.action;
      _fillRoundedRect(
        ctx,
        bx,
        by,
        bw,
        bh,
        12,
        isHovered ? btn.accentHex : 'rgba(255,255,255,0.14)',
      );
      _strokeRoundedRect(
        ctx,
        bx,
        by,
        bw,
        bh,
        12,
        btn.accentHex,
        isHovered ? 3.5 : 2.0,
      );
      ctx.fillStyle = (isHovered ? '#0A101C' : '#FFFFFF').toJS;
      ctx.font = 'bold 22px sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText(btn.label, bx + bw * 0.5, by + bh * 0.52);
    }

    _uploadCanvasTexture(tex, canvas);
  }

  web.WebGLTexture _getPopupTexture(ArSpotEffect effect) {
    final key = '${effect.label}|${effect.isPositive}|${effect.isBonus}';
    final cached = _popupTexCache[key];
    if (cached != null) return cached;

    final canvas = web.HTMLCanvasElement()
      ..width = 256
      ..height = 96;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx != null) {
      ctx.clearRect(0, 0, 256, 96);
      ctx.font = '900 52px sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.lineWidth = 8;
      ctx.strokeStyle = 'rgba(0,0,0,0.85)'.toJS;
      ctx.strokeText(effect.label, 128, 48);
      final color = !effect.isPositive
          ? '#FF5252'
          : (effect.isBonus ? '#FFEA00' : '#69F0AE');
      ctx.fillStyle = color.toJS;
      ctx.fillText(effect.label, 128, 48);
    }

    final tex = _gl.createTexture()!;
    _gl.bindTexture(web.WebGLRenderingContext.TEXTURE_2D, tex);
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_WRAP_S,
      web.WebGLRenderingContext.CLAMP_TO_EDGE,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_WRAP_T,
      web.WebGLRenderingContext.CLAMP_TO_EDGE,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_MIN_FILTER,
      web.WebGLRenderingContext.LINEAR,
    );
    _gl.texParameteri(
      web.WebGLRenderingContext.TEXTURE_2D,
      web.WebGLRenderingContext.TEXTURE_MAG_FILTER,
      web.WebGLRenderingContext.LINEAR,
    );
    _uploadCanvasTexture(tex, canvas);
    _popupTexCache[key] = tex;
    return tex;
  }

  void _uploadCanvasTexture(
    web.WebGLTexture tex,
    web.HTMLCanvasElement canvas,
  ) {
    _gl.bindTexture(web.WebGLRenderingContext.TEXTURE_2D, tex);
    (_gl as JSObject).callMethodVarArgs<JSAny?>(
      'texImage2D'.toJS,
      [
        web.WebGLRenderingContext.TEXTURE_2D.toJS,
        0.toJS,
        web.WebGLRenderingContext.RGBA.toJS,
        web.WebGLRenderingContext.RGBA.toJS,
        web.WebGLRenderingContext.UNSIGNED_BYTE.toJS,
        canvas,
      ],
    );
  }

  static void _fillRoundedRect(
    web.CanvasRenderingContext2D ctx,
    double x,
    double y,
    double w,
    double h,
    double r,
    String color,
  ) {
    if (w <= 0 || h <= 0) return;
    final rr = math.min(r, math.min(w * 0.5, h * 0.5));
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.lineTo(x + w - rr, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + rr);
    ctx.lineTo(x + w, y + h - rr);
    ctx.quadraticCurveTo(x + w, y + h, x + w - rr, y + h);
    ctx.lineTo(x + rr, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - rr);
    ctx.lineTo(x, y + rr);
    ctx.quadraticCurveTo(x, y, x + rr, y);
    ctx.closePath();
    ctx.fillStyle = color.toJS;
    ctx.fill();
  }

  static void _strokeRoundedRect(
    web.CanvasRenderingContext2D ctx,
    double x,
    double y,
    double w,
    double h,
    double r,
    String color,
    double lineWidth,
  ) {
    final rr = math.min(r, math.min(w * 0.5, h * 0.5));
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.lineTo(x + w - rr, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + rr);
    ctx.lineTo(x + w, y + h - rr);
    ctx.quadraticCurveTo(x + w, y + h, x + w - rr, y + h);
    ctx.lineTo(x + rr, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - rr);
    ctx.lineTo(x, y + rr);
    ctx.quadraticCurveTo(x, y, x + rr, y);
    ctx.closePath();
    ctx.strokeStyle = color.toJS;
    ctx.lineWidth = lineWidth;
    ctx.stroke();
  }

  // --- WebGL バッファ・ジオメトリ生成 ---

  web.WebGLProgram? _compileProgram(String vSrc, String fSrc) {
    final vs = _compileShader(web.WebGLRenderingContext.VERTEX_SHADER, vSrc);
    final fs = _compileShader(web.WebGLRenderingContext.FRAGMENT_SHADER, fSrc);
    if (vs == null || fs == null) return null;
    final prog = _gl.createProgram();
    if (prog == null) return null;
    _gl.attachShader(prog, vs);
    _gl.attachShader(prog, fs);
    _gl.linkProgram(prog);
    final ok = _gl.getProgramParameter(
      prog,
      web.WebGLRenderingContext.LINK_STATUS,
    );
    if (ok == null || (ok.isA<JSBoolean>() && !(ok as JSBoolean).toDart)) {
      return null;
    }
    return prog;
  }

  web.WebGLShader? _compileShader(int type, String src) {
    final shader = _gl.createShader(type);
    if (shader == null) return null;
    _gl.shaderSource(shader, src);
    _gl.compileShader(shader);
    final ok = _gl.getShaderParameter(
      shader,
      web.WebGLRenderingContext.COMPILE_STATUS,
    );
    if (ok == null || (ok.isA<JSBoolean>() && !(ok as JSBoolean).toDart)) {
      return null;
    }
    return shader;
  }

  _GlMesh _uploadMesh(List<double> pos, List<double> norm, List<int> idx) {
    final posBuf = _gl.createBuffer()!;
    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, posBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ARRAY_BUFFER,
      Float32List.fromList(pos).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );

    final normBuf = _gl.createBuffer()!;
    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, normBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ARRAY_BUFFER,
      Float32List.fromList(norm).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );

    final idxBuf = _gl.createBuffer()!;
    _gl.bindBuffer(web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER, idxBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER,
      Uint16List.fromList(idx).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );

    return _GlMesh(
      posBuf: posBuf,
      normBuf: normBuf,
      idxBuf: idxBuf,
      indexCount: idx.length,
    );
  }

  void _initQuadBuffers() {
    _quadPosBuf = _gl.createBuffer();
    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _quadPosBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ARRAY_BUFFER,
      Float32List.fromList([
        -0.5, 0.5, 0.0, // 左上
        0.5, 0.5, 0.0, // 右上
        0.5, -0.5, 0.0, // 右下
        -0.5, -0.5, 0.0, // 左下
      ]).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );

    _quadUvBuf = _gl.createBuffer();
    _gl.bindBuffer(web.WebGLRenderingContext.ARRAY_BUFFER, _quadUvBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ARRAY_BUFFER,
      Float32List.fromList([
        0.0, 0.0, // 左上
        1.0, 0.0, // 右上
        1.0, 1.0, // 右下
        0.0, 1.0, // 左下
      ]).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );

    _quadIdxBuf = _gl.createBuffer();
    _gl.bindBuffer(web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER, _quadIdxBuf);
    _gl.bufferData(
      web.WebGLRenderingContext.ELEMENT_ARRAY_BUFFER,
      Uint16List.fromList([0, 2, 1, 0, 3, 2]).toJS,
      web.WebGLRenderingContext.STATIC_DRAW,
    );
  }

  _GlMesh _buildBoxMesh() {
    const pos = <double>[
      // +Z
      -0.5, -0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5, 0.5, -0.5, 0.5, 0.5,
      // -Z
      0.5, -0.5, -0.5, -0.5, -0.5, -0.5, -0.5, 0.5, -0.5, 0.5, 0.5, -0.5,
      // +Y
      -0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, -0.5, -0.5, 0.5, -0.5,
      // -Y
      -0.5, -0.5, -0.5, 0.5, -0.5, -0.5, 0.5, -0.5, 0.5, -0.5, -0.5, 0.5,
      // +X
      0.5, -0.5, 0.5, 0.5, -0.5, -0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5,
      // -X
      -0.5, -0.5, -0.5, -0.5, -0.5, 0.5, -0.5, 0.5, 0.5, -0.5, 0.5, -0.5,
    ];
    const norm = <double>[
      0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1,
      0, 0, -1, 0, 0, -1, 0, 0, -1, 0, 0, -1,
      0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0,
      0, -1, 0, 0, -1, 0, 0, -1, 0, 0, -1, 0,
      1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0,
      -1, 0, 0, -1, 0, 0, -1, 0, 0, -1, 0, 0,
    ];
    final idx = <int>[];
    for (var f = 0; f < 6; f++) {
      final b = f * 4;
      idx.addAll([b, b + 1, b + 2, b, b + 2, b + 3]);
    }
    return _uploadMesh(pos, norm, idx);
  }

  _GlMesh _buildCylinderMesh(int segs) {
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];

    // 側面
    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2.0;
      final cx = math.cos(a);
      final cz = math.sin(a);
      pos.addAll([cx, 0.0, cz, cx, 1.0, cz]);
      norm.addAll([cx, 0.0, cz, cx, 0.0, cz]);
    }
    for (var i = 0; i < segs; i++) {
      final b = i * 2;
      idx.addAll([b, b + 1, b + 3, b, b + 3, b + 2]);
    }

    // 上蓋
    final topCenter = pos.length ~/ 3;
    pos.addAll([0.0, 1.0, 0.0]);
    norm.addAll([0.0, 1.0, 0.0]);
    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2.0;
      pos.addAll([math.cos(a), 1.0, math.sin(a)]);
      norm.addAll([0.0, 1.0, 0.0]);
    }
    for (var i = 0; i < segs; i++) {
      idx.addAll([topCenter, topCenter + 1 + i + 1, topCenter + 1 + i]);
    }

    return _uploadMesh(pos, norm, idx);
  }

  _GlMesh _buildSphereMesh(int rings, int sectors) {
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];

    for (var r = 0; r <= rings; r++) {
      final phi = (r / rings) * math.pi;
      final sinP = math.sin(phi);
      final cosP = math.cos(phi);
      for (var s = 0; s <= sectors; s++) {
        final theta = (s / sectors) * math.pi * 2.0;
        final x = sinP * math.cos(theta);
        final y = cosP;
        final z = sinP * math.sin(theta);
        pos.addAll([x, y, z]);
        norm.addAll([x, y, z]);
      }
    }
    final stride = sectors + 1;
    for (var r = 0; r < rings; r++) {
      for (var s = 0; s < sectors; s++) {
        final a = r * stride + s;
        final b = a + stride;
        idx.addAll([a, b, a + 1, a + 1, b, b + 1]);
      }
    }
    return _uploadMesh(pos, norm, idx);
  }

  _GlMesh _buildRingMesh(int segs, double innerR, double outerR) {
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];

    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2.0;
      final cx = math.cos(a);
      final cz = math.sin(a);
      pos.addAll([cx * innerR, 0.0, cz * innerR, cx * outerR, 0.0, cz * outerR]);
      norm.addAll([0.0, 1.0, 0.0, 0.0, 1.0, 0.0]);
    }
    for (var i = 0; i < segs; i++) {
      final b = i * 2;
      idx.addAll([b, b + 2, b + 3, b, b + 3, b + 1]);
    }
    return _uploadMesh(pos, norm, idx);
  }

  // --- 4×4 行列ユーティリティ（列優先） ---

  static Float32List _trs(
    double tx,
    double ty,
    double tz,
    double sx,
    double sy,
    double sz,
  ) {
    return Float32List.fromList([
      sx, 0, 0, 0, //
      0, sy, 0, 0, //
      0, 0, sz, 0, //
      tx, ty, tz, 1, //
    ]);
  }

  static Float32List _rotX(double rad) {
    final c = math.cos(rad);
    final s = math.sin(rad);
    return Float32List.fromList([
      1, 0, 0, 0, //
      0, c, s, 0, //
      0, -s, c, 0, //
      0, 0, 0, 1, //
    ]);
  }

  static Float32List _rotZ(double rad) {
    final c = math.cos(rad);
    final s = math.sin(rad);
    return Float32List.fromList([
      c, s, 0, 0, //
      -s, c, 0, 0, //
      0, 0, 1, 0, //
      0, 0, 0, 1, //
    ]);
  }

  static Float32List _mulMat4(Float32List a, Float32List b) {
    final out = Float32List(16);
    for (var col = 0; col < 4; col++) {
      final b0 = b[col * 4];
      final b1 = b[col * 4 + 1];
      final b2 = b[col * 4 + 2];
      final b3 = b[col * 4 + 3];
      out[col * 4] = a[0] * b0 + a[4] * b1 + a[8] * b2 + a[12] * b3;
      out[col * 4 + 1] = a[1] * b0 + a[5] * b1 + a[9] * b2 + a[13] * b3;
      out[col * 4 + 2] = a[2] * b0 + a[6] * b1 + a[10] * b2 + a[14] * b3;
      out[col * 4 + 3] = a[3] * b0 + a[7] * b1 + a[11] * b2 + a[15] * b3;
    }
    return out;
  }

  static Float32List _orientAlongZ(
    ArVec3 center,
    ArVec3 dir,
    double sx,
    double sy,
    double sz,
  ) {
    final z = dir.normalized(const ArVec3(0, 0, -1));
    final refUp = z.y.abs() > 0.92 ? const ArVec3(1, 0, 0) : const ArVec3(0, 1, 0);
    final x = refUp.cross(z).normalized(const ArVec3(1, 0, 0));
    final y = z.cross(x).normalized(const ArVec3(0, 1, 0));
    return Float32List.fromList([
      x.x * sx, x.y * sx, x.z * sx, 0, //
      y.x * sy, y.y * sy, y.z * sy, 0, //
      z.x * sz, z.y * sz, z.z * sz, 0, //
      center.x, center.y, center.z, 1, //
    ]);
  }

  static Float32List _billboardMat4(
    ArVec3 pos,
    ArVec3 toViewer,
    double width,
    double height,
  ) {
    final z = ArVec3(toViewer.x, 0.0, toViewer.z).normalized(const ArVec3(0, 0, 1));
    const y = ArVec3(0.0, 1.0, 0.0);
    final x = y.cross(z).normalized(const ArVec3(1, 0, 0));
    return Float32List.fromList([
      x.x * width, x.y * width, x.z * width, 0, //
      y.x * height, y.y * height, y.z * height, 0, //
      z.x, z.y, z.z, 0, //
      pos.x, pos.y, pos.z, 1, //
    ]);
  }

  void dispose() {
    for (final tex in _popupTexCache.values) {
      _gl.deleteTexture(tex);
    }
    _popupTexCache.clear();
    if (_hudTex != null) {
      _gl.deleteTexture(_hudTex);
      _hudTex = null;
    }
  }

  static const String _meshVertSrc = '''
attribute vec3 aPos;
attribute vec3 aNorm;
uniform mat4 uProj;
uniform mat4 uView;
uniform mat4 uBoard;
uniform mat4 uLocal;
varying vec3 vNormal;
varying float vBoardY;
void main() {
  vec4 localPos = uLocal * vec4(aPos, 1.0);
  vBoardY = localPos.y;
  vec4 worldPos = uBoard * localPos;
  vNormal = normalize(mat3(uBoard) * mat3(uLocal) * aNorm);
  gl_Position = uProj * uView * worldPos;
}
''';

  static const String _meshFragSrc = '''
precision mediump float;
uniform vec4 uColor;
uniform float uClipBelowZero;
uniform float uUnlit;
varying vec3 vNormal;
varying float vBoardY;
void main() {
  if (uClipBelowZero > 0.5 && vBoardY < 0.001) {
    discard;
  }
  if (uUnlit > 0.5) {
    gl_FragColor = uColor;
    return;
  }
  vec3 lightDir = normalize(vec3(0.35, 0.85, 0.45));
  float ndl = max(dot(normalize(vNormal), lightDir), 0.0);
  float hemi = 0.42 + 0.58 * ndl;
  gl_FragColor = vec4(uColor.rgb * hemi, uColor.a);
}
''';

  static const String _quadVertSrc = '''
attribute vec3 aPos;
attribute vec2 aUv;
uniform mat4 uProj;
uniform mat4 uView;
uniform mat4 uModel;
varying vec2 vUv;
void main() {
  vUv = aUv;
  gl_Position = uProj * uView * uModel * vec4(aPos, 1.0);
}
''';

  static const String _quadFragSrc = '''
precision mediump float;
uniform sampler2D uTex;
uniform float uAlpha;
varying vec2 vUv;
void main() {
  vec4 texel = texture2D(uTex, vUv);
  if (texel.a < 0.02) discard;
  gl_FragColor = vec4(texel.rgb, texel.a * uAlpha);
}
''';
}
