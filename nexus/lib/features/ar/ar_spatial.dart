import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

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
/// ジンバルロックを起こさず、ロール・チルト・パンを正確に表現する。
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

  /// テスト・ドラッグフォールバック用：ヨー・ピッチ・ロール（ラジアン）から姿勢を構築する。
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

/// 現実の水平面（机・テーブル等）に固定された 3×3 空間アンカー。
class ArPlaneAnchor {
  ArPlaneAnchor({
    required this.origin,
    required this.planeRight,
    required this.planeForward,
    this.cellSpacing = 0.18,
    this.spotRadius = 0.064,
  });

  /// 現在のカメラ姿勢から机・水平面を推定して配置する。
  factory ArPlaneAnchor.placeFromPose(
    ArPose pose, {
    Offset normalizedScreenPoint = const Offset(0.5, 0.54),
    Size viewport = const Size(400, 800),
    double deskHeightBelowCamera = 0.62,
    double focalScale = 0.80,
  }) {
    final ray = rayFromNormalizedScreen(
      normalizedScreenPoint,
      pose,
      viewport,
      focalScale: focalScale,
    );

    final ArVec3 origin;
    if (ray.y < -0.15) {
      final t = (-deskHeightBelowCamera / ray.y).clamp(0.45, 2.2);
      origin = ray * t;
    } else {
      final horiz = ArVec3(ray.x, 0, ray.z).normalized();
      origin = ArVec3(horiz.x * 1.15, -0.35, horiz.z * 1.15);
    }

    var horizForward = ArVec3(pose.forward.x, 0, pose.forward.z);
    if (horizForward.length < 0.15) {
      horizForward = ArVec3(pose.up.x, 0, pose.up.z);
    }
    final planeForward = horizForward.normalized();
    final planeRight = ArVec3(
      -planeForward.z,
      0,
      planeForward.x,
    ).normalized(const ArVec3(1, 0, 0));

    return ArPlaneAnchor(
      origin: origin,
      planeRight: planeRight,
      planeForward: planeForward,
    );
  }

  ArVec3 origin;
  final ArVec3 planeRight;
  final ArVec3 planeForward;
  final double cellSpacing;
  final double spotRadius;

  /// 3×3 グリッドの [index] 番目（0..8）のワールド座標を返す。
  ArVec3 spotWorldPosition(int index) {
    final row = (index ~/ 3) - 1;
    final col = (index % 3) - 1;
    return origin +
        planeRight * (col * cellSpacing) +
        planeForward * (-row * cellSpacing);
  }

  /// 映像トラッキングで検出された画面上のズレを、同一水平面上の移動として反映する。
  void shiftByScreenDelta({
    required double dxPx,
    required double dyPx,
    required ArPose pose,
    required Size viewport,
    double focalScale = 0.80,
  }) {
    if (viewport.width <= 0 || viewport.height <= 0) return;
    final currentScreen = projectWorldPoint(
      origin,
      pose,
      viewport,
      focalScale: focalScale,
    );
    if (currentScreen == null) return;

    final targetNorm = Offset(
      (currentScreen.dx + dxPx) / viewport.width,
      (currentScreen.dy + dyPx) / viewport.height,
    );
    final ray = rayFromNormalizedScreen(
      targetNorm,
      pose,
      viewport,
      focalScale: focalScale,
    );

    if (ray.y.abs() > 0.12 && (ray.y * origin.y) > 0) {
      final t = origin.y / ray.y;
      if (t > 0.30 && t < 3.5) {
        final candidate = ArVec3(ray.x * t, origin.y, ray.z * t);
        final delta = candidate - origin;
        final dist = delta.length;
        if (dist > 0.14) {
          origin = origin + delta * (0.14 / dist);
        } else {
          origin = candidate;
        }
        return;
      }
    }

    final depth = origin.dot(pose.forward).clamp(0.4, 2.5);
    final focal = arFocalLength(viewport, focalScale: focalScale);
    final worldDelta =
        pose.right * ((dxPx / focal) * depth) -
        pose.up * ((dyPx / focal) * depth);
    // 水平面から浮き沈みしないよう Y は維持する
    origin = ArVec3(
      origin.x + worldDelta.x.clamp(-0.10, 0.10),
      origin.y,
      origin.z + worldDelta.z.clamp(-0.10, 0.10),
    );
  }

  /// 端末の前後移動に伴うスケール比でカメラからの相対距離を調整する。
  void applyScaleRatio(double scaleRatio) {
    if ((scaleRatio - 1.0).abs() < 1e-4) return;
    final clamped = scaleRatio.clamp(0.97, 1.03);
    final next = origin * (1.0 / clamped);
    final dist = next.length;
    if (dist < 0.38 || dist > 2.6) return;
    origin = ArVec3(next.x, next.y.clamp(-1.5, -0.20), next.z);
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

  /// 水平面上の右方向ベクトル（半径ぶんの画面上ベクトル）。
  final Offset axisU;

  /// 水平面上の奥行き方向ベクトル（半径ぶんの画面上ベクトル）。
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

/// 正規化された画面座標 [norm]（0..1）からカメラ空間レイをワールド座標で返す。
ArVec3 rayFromNormalizedScreen(
  Offset norm,
  ArPose pose,
  Size viewport, {
  double focalScale = 0.80,
}) {
  final f = arFocalLength(viewport, focalScale: focalScale);
  final dx = (norm.dx - 0.5) * viewport.width / f;
  final dy = (0.5 - norm.dy) * viewport.height / f;
  return (pose.forward + pose.right * dx + pose.up * dy).normalized();
}

/// ワールド座標 [point] を画面座標へ投影する。カメラ後方なら null。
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

/// アンカー上のスポット [index] を現在の姿勢・画面サイズへ投影する。
ProjectedSpot projectSpot({
  required int index,
  required ArPlaneAnchor anchor,
  required ArPose pose,
  required Size viewport,
  double focalScale = 0.80,
}) {
  final pos = anchor.spotWorldPosition(index);
  final z = pos.dot(pose.forward);
  final x = pos.dot(pose.right);
  if (z <= 0.18) {
    return ProjectedSpot(
      index: index,
      screenPos: Offset.zero,
      axisU: Offset.zero,
      axisV: Offset.zero,
      upAxis: const Offset(0, -1),
      scale: 0,
      depth: z,
      isInFront: false,
      isOnScreen: false,
      offScreenDirection: x < 0 ? -1 : 1,
    );
  }

  final center = projectWorldPoint(
    pos,
    pose,
    viewport,
    focalScale: focalScale,
  )!;
  final uPt =
      projectWorldPoint(
        pos + anchor.planeRight * anchor.spotRadius,
        pose,
        viewport,
        focalScale: focalScale,
      ) ??
      (center + const Offset(48, 0));
  final vPt =
      projectWorldPoint(
        pos + anchor.planeForward * anchor.spotRadius,
        pose,
        viewport,
        focalScale: focalScale,
      ) ??
      (center + const Offset(0, -24));
  final upPt =
      projectWorldPoint(
        pos + ArVec3(0, anchor.spotRadius * 2.1, 0),
        pose,
        viewport,
        focalScale: focalScale,
      ) ??
      (center + const Offset(0, -80));

  final axisU = uPt - center;
  final axisV = vPt - center;
  final upAxis = upPt - center;
  final scale = (axisU.distance / 52.0).clamp(0.38, 2.2);

  const margin = 48.0;
  final isOnScreen =
      center.dx >= -margin &&
      center.dx <= viewport.width + margin &&
      center.dy >= -margin &&
      center.dy <= viewport.height + margin;
  final offScreenDirection = isOnScreen
      ? 0
      : (center.dx < viewport.width * 0.5 ? -1 : 1);

  return ProjectedSpot(
    index: index,
    screenPos: center,
    axisU: axisU,
    axisV: axisV,
    upAxis: upAxis,
    scale: scale,
    depth: z,
    isInFront: true,
    isOnScreen: isOnScreen,
    offScreenDirection: offScreenDirection,
  );
}
