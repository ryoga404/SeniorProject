import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'ar_homography.dart';

/// 3D 空間ベクトル（+Y が鉛直上向き、+X が右、-Z が基準正面）。
class ArVec3 {
  const ArVec3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  ArVec3 operator +(ArVec3 other) =>
      ArVec3(x + other.x, y + other.y, z + other.z);

  ArVec3 operator -(ArVec3 other) =>
      ArVec3(x - other.x, y - other.y, z - other.z);

  ArVec3 operator *(double scalar) =>
      ArVec3(x * scalar, y * scalar, z * scalar);

  double dot(ArVec3 other) => x * other.x + y * other.y + z * other.z;

  ArVec3 cross(ArVec3 other) => ArVec3(
    y * other.z - z * other.y,
    z * other.x - x * other.z,
    x * other.y - y * other.x,
  );

  double get length => math.sqrt(x * x + y * y + z * z);

  ArVec3 normalized([ArVec3 fallback = const ArVec3(0, 0, -1)]) {
    final len = length;
    if (len < 1e-6) return fallback;
    return ArVec3(x / len, y / len, z / len);
  }
}

/// カメラの 3D 姿勢（ワールド座標系における直交基底）。
///
/// センサー併用時のフレーム間事前予測・60fps 補間・重力法線算出に用いる。
class ArPose {
  const ArPose({
    required this.right,
    required this.up,
    required this.forward,
  });

  const ArPose.identity()
    : right = const ArVec3(1, 0, 0),
      up = const ArVec3(0, 1, 0),
      forward = const ArVec3(0, 0, -1);

  factory ArPose.fromYawPitchRoll({
    required double yaw,
    required double pitch,
    double roll = 0,
  }) {
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final right0 = ArVec3(cy, 0, sy);
    final forward0 = ArVec3(sy, 0, -cy);
    const up0 = ArVec3(0, 1, 0);

    final cp = math.cos(pitch);
    final sp = math.sin(pitch);
    final forward1 = (forward0 * cp + up0 * sp).normalized();
    final up1 = (up0 * cp - forward0 * sp).normalized();

    if (roll.abs() < 1e-6) {
      return ArPose(right: right0, up: up1, forward: forward1);
    }
    final cr = math.cos(roll);
    final sr = math.sin(roll);
    final right2 = (right0 * cr - up1 * sr).normalized();
    final up2 = (up1 * cr + right0 * sr).normalized();
    return ArPose(right: right2, up: up2, forward: forward1);
  }

  final ArVec3 right;
  final ArVec3 up;
  final ArVec3 forward;

  /// ワールド鉛直上向き (+Y) を軸にヨー角 [yawRad] だけ回転した姿勢を返す。
  ArPose rotatedAroundWorldUp(double yawRad) {
    if (yawRad.abs() < 1e-6) return this;
    final c = math.cos(yawRad);
    final s = math.sin(yawRad);
    ArVec3 rot(ArVec3 v) => ArVec3(v.x * c - v.z * s, v.y, v.x * s + v.z * c);
    return ArPose(
      right: rot(right).normalized(),
      up: rot(up).normalized(),
      forward: rot(forward).normalized(),
    );
  }
}

/// 画面に投影された各ポイントの描画・当たり判定用データ。
class ProjectedSpot {
  const ProjectedSpot({
    required this.index,
    required this.screenPos,
    required this.axisU,
    required this.axisV,
    required this.upAxis,
    required this.scale,
    required this.depth,
    required this.isInFront,
    required this.isOnScreen,
    required this.offScreenDirection,
  });

  final int index;
  final Offset screenPos;

  /// 机面上の右方向ベクトル（半径ぶんの画面上ベクトル）。
  final Offset axisU;

  /// 机面上の奥行き方向ベクトル（半径ぶんの画面上ベクトル）。
  final Offset axisV;

  /// 机面から垂直上方へ伸びる画面上ベクトル。
  final Offset upAxis;

  final double scale;
  final double depth;
  final bool isInFront;
  final bool isOnScreen;

  /// 画面外の場合の方向（-1: 左、+1: 右、0: 画面内）。
  final int offScreenDirection;
}

double arFocalLength(Size viewport, {double focalScale = 0.80}) =>
    math.max(viewport.width, viewport.height) * focalScale;

/// ワールド座標 [point] を 3D 姿勢 [pose] で画面座標へ投影する（テスト・検証用）。
Offset? projectWorldPoint(
  ArVec3 point,
  ArPose pose,
  Size viewport, {
  double focalScale = 0.80,
}) {
  final z = point.dot(pose.forward);
  if (z <= 0.15) return null;
  final x = point.dot(pose.right);
  final y = point.dot(pose.up);
  final f = arFocalLength(viewport, focalScale: focalScale);
  return Offset(
    viewport.width * 0.5 + (x / z) * f,
    viewport.height * 0.5 - (y / z) * f,
  );
}

// --- Engine A: WebXR (ARCore) 4×4 行列投影 ---

({Offset screen, double clipW})? _projectXrLocalPoint({
  required double lx,
  required double ly,
  required double lz,
  required Float32List anchorMatrix,
  required Float32List viewMatrix,
  required Float32List projectionMatrix,
  required Size viewport,
}) {
  // 列優先 4×4: anchor * [lx, ly, lz, 1]^T
  final wx =
      anchorMatrix[0] * lx +
      anchorMatrix[4] * ly +
      anchorMatrix[8] * lz +
      anchorMatrix[12];
  final wy =
      anchorMatrix[1] * lx +
      anchorMatrix[5] * ly +
      anchorMatrix[9] * lz +
      anchorMatrix[13];
  final wz =
      anchorMatrix[2] * lx +
      anchorMatrix[6] * ly +
      anchorMatrix[10] * lz +
      anchorMatrix[14];

  // view * world
  final vx =
      viewMatrix[0] * wx +
      viewMatrix[4] * wy +
      viewMatrix[8] * wz +
      viewMatrix[12];
  final vy =
      viewMatrix[1] * wx +
      viewMatrix[5] * wy +
      viewMatrix[9] * wz +
      viewMatrix[13];
  final vz =
      viewMatrix[2] * wx +
      viewMatrix[6] * wy +
      viewMatrix[10] * wz +
      viewMatrix[14];

  // projection * view
  final cx =
      projectionMatrix[0] * vx +
      projectionMatrix[4] * vy +
      projectionMatrix[8] * vz +
      projectionMatrix[12];
  final cy =
      projectionMatrix[1] * vx +
      projectionMatrix[5] * vy +
      projectionMatrix[9] * vz +
      projectionMatrix[13];
  final cw =
      projectionMatrix[3] * vx +
      projectionMatrix[7] * vy +
      projectionMatrix[11] * vz +
      projectionMatrix[15];

  if (cw <= 0.12) return null;
  final ndcX = cx / cw;
  final ndcY = cy / cw;
  return (
    screen: Offset(
      (ndcX + 1.0) * 0.5 * viewport.width,
      (1.0 - ndcY) * 0.5 * viewport.height,
    ),
    clipW: cw,
  );
}

/// WebXR（ARCore）の 4×4 行列から 3×3 スポット [index] を画面座標へ厳密投影する。
ProjectedSpot projectSpotWithXrMatrices({
  required int index,
  required Float32List viewMatrix,
  required Float32List projectionMatrix,
  required Float32List anchorMatrix,
  required Size viewport,
  double cellSpacing = 0.14,
  double spotRadius = 0.052,
}) {
  final row = (index ~/ 3) - 1;
  final col = (index % 3) - 1;
  final lx = col * cellSpacing;
  final lz = row * cellSpacing;

  final centerRes = _projectXrLocalPoint(
    lx: lx,
    ly: 0,
    lz: lz,
    anchorMatrix: anchorMatrix,
    viewMatrix: viewMatrix,
    projectionMatrix: projectionMatrix,
    viewport: viewport,
  );
  if (centerRes == null) {
    return ProjectedSpot(
      index: index,
      screenPos: Offset.zero,
      axisU: Offset.zero,
      axisV: Offset.zero,
      upAxis: const Offset(0, -1),
      scale: 0,
      depth: 0,
      isInFront: false,
      isOnScreen: false,
      offScreenDirection: 0,
    );
  }

  final center = centerRes.screen;
  final uRes = _projectXrLocalPoint(
    lx: lx + spotRadius,
    ly: 0,
    lz: lz,
    anchorMatrix: anchorMatrix,
    viewMatrix: viewMatrix,
    projectionMatrix: projectionMatrix,
    viewport: viewport,
  );
  final vRes = _projectXrLocalPoint(
    lx: lx,
    ly: 0,
    lz: lz + spotRadius,
    anchorMatrix: anchorMatrix,
    viewMatrix: viewMatrix,
    projectionMatrix: projectionMatrix,
    viewport: viewport,
  );
  final upRes = _projectXrLocalPoint(
    lx: lx,
    ly: spotRadius * 2.1,
    lz: lz,
    anchorMatrix: anchorMatrix,
    viewMatrix: viewMatrix,
    projectionMatrix: projectionMatrix,
    viewport: viewport,
  );

  final axisU = uRes != null ? uRes.screen - center : const Offset(44, 0);
  final axisV = vRes != null ? vRes.screen - center : const Offset(0, 22);
  final upAxis = upRes != null ? upRes.screen - center : const Offset(0, -80);
  final scale = (axisU.distance / 52.0).clamp(0.38, 2.2);

  const margin = 48.0;
  final isOnScreen =
      center.dx >= -margin &&
      center.dx <= viewport.width + margin &&
      center.dy >= -margin &&
      center.dy <= viewport.height + margin;
  final offDir = isOnScreen ? 0 : (center.dx < viewport.width * 0.5 ? -1 : 1);

  return ProjectedSpot(
    index: index,
    screenPos: center,
    axisU: axisU,
    axisV: axisV,
    upAxis: upAxis,
    scale: scale,
    depth: centerRes.clipW,
    isInFront: true,
    isOnScreen: isOnScreen,
    offScreenDirection: offDir,
  );
}

/// WebXR 盤面の 4 隅（プレビュー枠描画用）を画面座標へ投影する。
List<Offset>? projectXrBoardCorners({
  required Float32List viewMatrix,
  required Float32List projectionMatrix,
  required Float32List anchorMatrix,
  required Size viewport,
  double cellSpacing = 0.14,
}) {
  final half = cellSpacing * 1.55;
  final localCorners = [
    (-half, -half),
    (half, -half),
    (half, half),
    (-half, half),
  ];
  final out = <Offset>[];
  for (final (lx, lz) in localCorners) {
    final res = _projectXrLocalPoint(
      lx: lx,
      ly: 0,
      lz: lz,
      anchorMatrix: anchorMatrix,
      viewMatrix: viewMatrix,
      projectionMatrix: projectionMatrix,
      viewport: viewport,
    );
    if (res == null) return null;
    out.add(res.screen);
  }
  return out;
}

// --- Engine B: 平面ホモグラフィ投影 ---

/// 基準キーフレーム上の 3×3 スポット [index] をホモグラフィ [homography] で画面座標へ投影する。
ProjectedSpot projectSpotWithHomography({
  required int index,
  required ArHomography homography,
  required Size sampleSize,
  required Size viewport,
  Offset refBoardCenterNorm = const Offset(0.5, 0.54),
  double refCellSpacingNorm = 0.165,
  double refSpotRadiusNorm = 0.058,
  double focalScale = 0.80,
  ArPose? pose,
}) {
  final sw = sampleSize.width;
  final sh = sampleSize.height;
  final minDim = math.min(sw, sh);

  final row = (index ~/ 3) - 1;
  final col = (index % 3) - 1;
  final step = minDim * refCellSpacingNorm;
  // 机を斜めから見た自然な縦横比（奥行き方向 0.72 倍）で基準配置する
  final refPt = Offset(
    refBoardCenterNorm.dx * sw + col * step,
    refBoardCenterNorm.dy * sh + row * step * 0.72,
  );

  final wHom = homography.homogeneousW(refPt);
  final liveSample = homography.project(refPt);
  if (liveSample == null || wHom <= 0.12) {
    return ProjectedSpot(
      index: index,
      screenPos: Offset.zero,
      axisU: Offset.zero,
      axisV: Offset.zero,
      upAxis: const Offset(0, -1),
      scale: 0,
      depth: 0,
      isInFront: false,
      isOnScreen: false,
      offScreenDirection: 0,
    );
  }

  final scaleX = viewport.width / sw;
  final scaleY = viewport.height / sh;
  final center = Offset(liveSample.dx * scaleX, liveSample.dy * scaleY);

  final radiusSample = minDim * refSpotRadiusNorm;
  final jac = homography.localJacobian(refPt, radiusSample);
  final axisU = Offset(jac.axisU.dx * scaleX, jac.axisU.dy * scaleY);
  // 机面楕円の縦軸は基準配置の透視比（0.55）を掛ける
  final axisV = Offset(
    jac.axisV.dx * scaleX * 0.55,
    jac.axisV.dy * scaleY * 0.55,
  );
  final radiusPx = axisU.distance.clamp(14.0, 140.0);
  final scale = (radiusPx / 52.0).clamp(0.38, 2.2);

  final upAxis = computeDeskUpAxis(
    homography: homography,
    refCenter: refPt,
    liveCenter: liveSample,
    frameSize: sampleSize,
    localRadiusPx: radiusPx,
    focalScale: focalScale,
    pose: pose,
  );

  const margin = 48.0;
  final isOnScreen =
      center.dx >= -margin &&
      center.dx <= viewport.width + margin &&
      center.dy >= -margin &&
      center.dy <= viewport.height + margin;
  final offDir = isOnScreen ? 0 : (center.dx < viewport.width * 0.5 ? -1 : 1);

  return ProjectedSpot(
    index: index,
    screenPos: center,
    axisU: axisU,
    axisV: axisV,
    upAxis: upAxis,
    scale: scale,
    depth: wHom,
    isInFront: true,
    isOnScreen: isOnScreen,
    offScreenDirection: offDir,
  );
}

/// ホモグラフィ盤面の 4 隅（ガイド枠描画用）を画面座標へ投影する。
List<Offset>? projectHomographyBoardCorners({
  required ArHomography homography,
  required Size sampleSize,
  required Size viewport,
  Offset refBoardCenterNorm = const Offset(0.5, 0.54),
  double refCellSpacingNorm = 0.165,
}) {
  final sw = sampleSize.width;
  final sh = sampleSize.height;
  final minDim = math.min(sw, sh);
  final halfX = minDim * refCellSpacingNorm * 1.55;
  final halfY = halfX * 0.72;
  final cx = refBoardCenterNorm.dx * sw;
  final cy = refBoardCenterNorm.dy * sh;

  final refCorners = [
    Offset(cx - halfX, cy - halfY),
    Offset(cx + halfX, cy - halfY),
    Offset(cx + halfX, cy + halfY),
    Offset(cx - halfX, cy + halfY),
  ];

  final scaleX = viewport.width / sw;
  final scaleY = viewport.height / sh;
  final out = <Offset>[];
  for (final p in refCorners) {
    if (homography.homogeneousW(p) <= 0.12) return null;
    final q = homography.project(p);
    if (q == null) return null;
    out.add(Offset(q.dx * scaleX, q.dy * scaleY));
  }
  return out;
}

// --- スマホ（Engine B: VIO ホモグラフィ）向け 3D 射影・盤面行列変換 ---

/// スマホ単眼 3D WebGL 描画およびタップ投影に共通利用する 4×4 行列セット（列優先）。
class ArMobile3dMatrices {
  const ArMobile3dMatrices({
    required this.viewMatrix,
    required this.projectionMatrix,
    required this.boardMatrix,
  });

  final Float32List viewMatrix;
  final Float32List projectionMatrix;
  final Float32List boardMatrix;
}

/// VIO 平面ホモグラフィ [homography] と任意の IMU 姿勢 [pose] から、
/// 3D WebGL 描画と画面タップ投影に共通利用する厳密な 4×4 行列を構築する。
///
/// 盤面中心の投影座標は [projectSpotWithHomography] とサブピクセル精度で一致する。
ArMobile3dMatrices? buildMobile3dMatricesFromHomography({
  required ArHomography homography,
  required Size sampleSize,
  required Size viewport,
  Offset refBoardCenterNorm = const Offset(0.5, 0.54),
  double refCellSpacingNorm = 0.165,
  double focalScale = 0.80,
  double cellSpacingMeters = 0.14,
  ArPose? pose,
}) {
  final sw = sampleSize.width;
  final sh = sampleSize.height;
  final vw = viewport.width;
  final vh = viewport.height;
  if (sw <= 1 || sh <= 1 || vw <= 1 || vh <= 1) return null;

  final refCenter = Offset(
    refBoardCenterNorm.dx * sw,
    refBoardCenterNorm.dy * sh,
  );
  if (homography.homogeneousW(refCenter) <= 0.12) return null;
  final liveSample = homography.project(refCenter);
  if (liveSample == null) return null;

  final scaleX = vw / sw;
  final scaleY = vh / sh;
  final sx = liveSample.dx * scaleX;
  final sy = liveSample.dy * scaleY;

  final minDim = math.min(sw, sh);
  final stepSample = minDim * refCellSpacingNorm;
  final jac = homography.localJacobian(refCenter, stepSample);
  final uScreen = Offset(jac.axisU.dx * scaleX, jac.axisU.dy * scaleY);
  final uLenPx = uScreen.distance.clamp(24.0, math.max(vw, vh) * 0.65);

  final fPx = arFocalLength(viewport, focalScale: focalScale);
  final depth = (fPx * cellSpacingMeters / uLenPx).clamp(0.32, 2.80);

  // 透視射影行列（1px あたりの X/Y スケールを厳密一致）
  const near = 0.04;
  const far = 16.0;
  const nf = 1.0 / (near - far);
  final fx = (2.0 * fPx) / vw;
  final fy = (2.0 * fPx) / vh;
  final projectionMatrix = Float32List.fromList([
    fx, 0, 0, 0, //
    0, fy, 0, 0, //
    0, 0, (far + near) * nf, -1, //
    0, 0, (2.0 * far * near) * nf, 0, //
  ]);

  final viewMatrix = Float32List.fromList([
    1, 0, 0, 0, //
    0, 1, 0, 0, //
    0, 0, 1, 0, //
    0, 0, 0, 1, //
  ]);

  // カメラ空間における盤面中心の 3D 位置（投影すると (sx, sy) に完全一致）
  final tx = ((sx - vw * 0.5) / fPx) * depth;
  final ty = ((vh * 0.5 - sy) / fPx) * depth;
  final tz = -depth;

  // 画面上の盤面右方向ベクトル（Y 上向きカメラ空間）
  final uDir = ArVec3(
    uScreen.dx,
    -uScreen.dy,
    0.0,
  ).normalized(const ArVec3(1.0, 0.0, 0.0));
  final sUp = ArVec3(-uDir.y, uDir.x, 0.0).normalized(const ArVec3(0.0, 1.0, 0.0));

  // 机面の 3D 法線 Y_b（IMU 重力があれば優先し、極端な角度での反転を防ぐ）
  ArVec3 yAxis;
  if (pose != null) {
    final rawUp = ArVec3(pose.right.y, pose.up.y, -pose.forward.y);
    final rawLen = rawUp.length;
    if (rawLen > 0.2) {
      final n = rawUp * (1.0 / rawLen);
      // 机面を常に上から見下ろす向き（+Z カメラ側成分 >= 0.35）に保つ
      if (n.z >= 0.35 && n.y >= 0.15) {
        yAxis = n;
      } else {
        final safeZ = n.z.clamp(0.35, 0.92);
        final safeY = math.max(0.28, n.y.abs());
        yAxis = ArVec3(n.x * 0.6, safeY, safeZ).normalized(
          const ArVec3(0.0, 0.743, 0.669),
        );
      }
    } else {
      yAxis = (sUp * 0.743 + const ArVec3(0.0, 0.0, 0.669)).normalized();
    }
  } else {
    // IMU 未利用時: 自然な俯角（約 42°）の机面法線
    yAxis = (sUp * 0.743 + const ArVec3(0.0, 0.0, 0.669)).normalized();
  }

  // 右手系の正規直交基底 (X_b, Y_b, Z_b) を構築
  final xProj = uDir - yAxis * uDir.dot(yAxis);
  final xAxis = xProj.normalized(const ArVec3(1.0, 0.0, 0.0));
  final zAxis = xAxis.cross(yAxis).normalized(const ArVec3(0.0, -0.669, 0.743));
  final orthoY = zAxis.cross(xAxis).normalized(const ArVec3(0.0, 0.743, 0.669));

  final boardMatrix = Float32List.fromList([
    xAxis.x, xAxis.y, xAxis.z, 0.0, // col 0 (+X)
    orthoY.x, orthoY.y, orthoY.z, 0.0, // col 1 (+Y: 机面法線)
    zAxis.x, zAxis.y, zAxis.z, 0.0, // col 2 (+Z: 手前＝カメラ向き)
    tx, ty, tz, 1.0, // col 3 (盤面中心)
  ]);

  return ArMobile3dMatrices(
    viewMatrix: viewMatrix,
    projectionMatrix: projectionMatrix,
    boardMatrix: boardMatrix,
  );
}
