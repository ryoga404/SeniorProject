import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'ar_spatial.dart';

/// 3×3 平面ホモグラフィ行列（行優先 9 要素、`h[8] = 1` 正規化）。
class ArHomography {
  ArHomography._(this.m);

  factory ArHomography.fromList(List<double> values) {
    assert(values.length == 9);
    final out = Float64List(9);
    final scale = values[8].abs() > 1e-9 ? 1.0 / values[8] : 1.0;
    for (var i = 0; i < 9; i++) {
      out[i] = values[i] * scale;
    }
    return ArHomography._(out);
  }

  factory ArHomography.identity() => ArHomography._(
    Float64List.fromList([1, 0, 0, 0, 1, 0, 0, 0, 1]),
  );

  final Float64List m;

  /// 点 [p] を射影変換する。無限遠付近は null。
  Offset? project(Offset p) {
    final w = m[6] * p.dx + m[7] * p.dy + m[8];
    if (w.abs() < 1e-6) return null;
    final x = (m[0] * p.dx + m[1] * p.dy + m[2]) / w;
    final y = (m[3] * p.dx + m[4] * p.dy + m[5]) / w;
    return Offset(x, y);
  }

  /// 点 [p] の同次座標 w 成分（正であればカメラ前方）。
  double homogeneousW(Offset p) => m[6] * p.dx + m[7] * p.dy + m[8];

  /// 点 [p] における局所ヤコビアン（[radius] 移動した際の画面上ベクトル）。
  ({Offset axisU, Offset axisV}) localJacobian(Offset p, double radius) {
    final c = project(p);
    if (c == null) {
      return (axisU: Offset(radius, 0), axisV: Offset(0, radius));
    }
    final u = project(Offset(p.dx + radius, p.dy));
    final v = project(Offset(p.dx, p.dy + radius));
    return (
      axisU: u != null ? u - c : Offset(radius, 0),
      axisV: v != null ? v - c : Offset(0, radius),
    );
  }

  /// 行列積 `this * other`。
  ArHomography multiply(ArHomography other) {
    final a = m;
    final b = other.m;
    final out = List<double>.filled(9, 0);
    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 3; c++) {
        out[r * 3 + c] =
            a[r * 3] * b[c] +
            a[r * 3 + 1] * b[3 + c] +
            a[r * 3 + 2] * b[6 + c];
      }
    }
    return ArHomography.fromList(out);
  }

  /// 逆行列。特異行列なら null。
  ArHomography? inverse() {
    final a = m;
    final c00 = a[4] * a[8] - a[5] * a[7];
    final c01 = -(a[3] * a[8] - a[5] * a[6]);
    final c02 = a[3] * a[7] - a[4] * a[6];

    final c10 = -(a[1] * a[8] - a[2] * a[7]);
    final c11 = a[0] * a[8] - a[2] * a[6];
    final c12 = -(a[0] * a[7] - a[1] * a[6]);

    final c20 = a[1] * a[5] - a[2] * a[4];
    final c21 = -(a[0] * a[5] - a[2] * a[3]);
    final c22 = a[0] * a[4] - a[1] * a[3];

    final det = a[0] * c00 + a[1] * c01 + a[2] * c02;
    if (det.abs() < 1e-10) return null;

    return ArHomography.fromList([
      c00 / det,
      c10 / det,
      c20 / det,
      c01 / det,
      c11 / det,
      c21 / det,
      c02 / det,
      c12 / det,
      c22 / det,
    ]);
  }

  /// 射影結果が反転・退化していない物理的に妥当なホモグラフィか判定する。
  bool isPhysicallyValid(Size frameSize) {
    final w = frameSize.width;
    final h = frameSize.height;
    if (w <= 0 || h <= 0) return false;

    final ref = [
      Offset(w * 0.2, h * 0.2),
      Offset(w * 0.8, h * 0.2),
      Offset(w * 0.8, h * 0.8),
      Offset(w * 0.2, h * 0.8),
    ];

    final dst = <Offset>[];
    for (final p in ref) {
      if (homogeneousW(p) <= 0.1) return false;
      final q = project(p);
      if (q == null || !q.dx.isFinite || !q.dy.isFinite) return false;
      dst.add(q);
    }

    // 凸性および向きの整合チェック（すべて時計回り、スクリーン座標 Y 下向きで外積 > 0）
    for (var i = 0; i < 4; i++) {
      final a = dst[i];
      final b = dst[(i + 1) % 4];
      final c = dst[(i + 2) % 4];
      final cross =
          (b.dx - a.dx) * (c.dy - b.dy) - (b.dy - a.dy) * (c.dx - b.dx);
      if (cross <= 1e-2) return false;
    }

    // 面積比チェック
    final refArea = (w * 0.6) * (h * 0.6);
    final dstArea = _quadArea(dst);
    final areaRatio = dstArea / refArea;
    if (areaRatio < 0.06 || areaRatio > 16.0) return false;

    // 辺長比チェック（極端なせん断を棄却）
    var minEdge = double.infinity;
    var maxEdge = 0.0;
    for (var i = 0; i < 4; i++) {
      final len = (dst[(i + 1) % 4] - dst[i]).distance;
      if (len < minEdge) minEdge = len;
      if (len > maxEdge) maxEdge = len;
    }
    if (minEdge < 4.0 || (maxEdge / minEdge) > 8.0) return false;

    return true;
  }

  static double _quadArea(List<Offset> q) {
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      sum += a.dx * b.dy - b.dx * a.dy;
    }
    return sum.abs() * 0.5;
  }
}

/// 2 つの 3D カメラ姿勢間の純回転ホモグラフィ `H_rot = K · (R2^T R1) · K^-1` を計算する。
ArHomography rotationHomographyFromPoses({
  required ArPose fromPose,
  required ArPose toPose,
  required Size frameSize,
  double focalScale = 0.80,
}) {
  final f = math.max(frameSize.width, frameSize.height) * focalScale;
  final cx = frameSize.width * 0.5;
  final cy = frameSize.height * 0.5;
  if (f <= 1e-6) return ArHomography.identity();

  final a = fromPose.right * (1.0 / f);
  final b = fromPose.up * (-1.0 / f);
  final c =
      fromPose.forward +
      fromPose.right * (-cx / f) +
      fromPose.up * (cy / f);

  final rx0 = a.dot(toPose.right);
  final rx1 = b.dot(toPose.right);
  final rx2 = c.dot(toPose.right);

  final ry0 = a.dot(toPose.up);
  final ry1 = b.dot(toPose.up);
  final ry2 = c.dot(toPose.up);

  final rz0 = a.dot(toPose.forward);
  final rz1 = b.dot(toPose.forward);
  final rz2 = c.dot(toPose.forward);

  return ArHomography.fromList([
    f * rx0 + cx * rz0,
    f * rx1 + cx * rz1,
    f * rx2 + cx * rz2,
    -f * ry0 + cy * rz0,
    -f * ry1 + cy * rz1,
    -f * ry2 + cy * rz2,
    rz0,
    rz1,
    rz2,
  ]);
}

/// Hartley 正規化付き DLT で対応点列から 3×3 ホモグラフィを解く。
ArHomography? solveHomographyDlt(
  List<Offset> src,
  List<Offset> dst, {
  List<double>? weights,
}) {
  final n = src.length;
  if (n < 4 || dst.length != n) return null;

  final normSrc = _normalizePoints(src);
  final normDst = _normalizePoints(dst);
  if (normSrc == null || normDst == null) return null;

  // 正規方程式 A^T W A x = A^T W b（8×8 対称系）
  final ata = List<Float64List>.generate(8, (_) => Float64List(8));
  final atb = Float64List(8);
  final row1 = Float64List(8);
  final row2 = Float64List(8);

  for (var i = 0; i < n; i++) {
    final w = weights != null ? weights[i] : 1.0;
    if (w <= 0) continue;

    final sx = normSrc.points[i].dx;
    final sy = normSrc.points[i].dy;
    final dx = normDst.points[i].dx;
    final dy = normDst.points[i].dy;

    row1[0] = sx;
    row1[1] = sy;
    row1[2] = 1;
    row1[3] = 0;
    row1[4] = 0;
    row1[5] = 0;
    row1[6] = -dx * sx;
    row1[7] = -dx * sy;

    row2[0] = 0;
    row2[1] = 0;
    row2[2] = 0;
    row2[3] = sx;
    row2[4] = sy;
    row2[5] = 1;
    row2[6] = -dy * sx;
    row2[7] = -dy * sy;

    for (var r = 0; r < 8; r++) {
      final w1 = w * row1[r];
      final w2 = w * row2[r];
      atb[r] += w1 * dx + w2 * dy;
      for (var c = r; c < 8; c++) {
        ata[r][c] += w1 * row1[c] + w2 * row2[c];
      }
    }
  }
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < r; c++) {
      ata[r][c] = ata[c][r];
    }
  }

  final sol = _solveLinear8(ata, atb);
  if (sol == null) return null;

  final hNorm = ArHomography.fromList([
    sol[0],
    sol[1],
    sol[2],
    sol[3],
    sol[4],
    sol[5],
    sol[6],
    sol[7],
    1.0,
  ]);
  return normDst.tInv.multiply(hNorm).multiply(normSrc.t);
}

/// RANSAC + Huber IRLS で外れ値に強いホモグラフィ推定を行う。
({ArHomography homography, List<int> inliers})? estimateHomographyRansac({
  required List<Offset> src,
  required List<Offset> dst,
  required Size frameSize,
  double thresholdPx = 1.6,
  int maxIterations = 120,
  int minInliers = 8,
  int seed = 1337,
}) {
  final n = src.length;
  if (n < 4 || n < minInliers || dst.length != n) return null;

  final rng = math.Random(seed);
  final threshSq = thresholdPx * thresholdPx;
  var bestInliers = <int>[];
  var bestErrorSum = double.infinity;

  final sampleSrc = List<Offset>.filled(4, Offset.zero);
  final sampleDst = List<Offset>.filled(4, Offset.zero);
  final picked = List<int>.filled(4, 0);

  for (var iter = 0; iter < maxIterations; iter++) {
    var count = 0;
    var guard = 0;
    while (count < 4 && guard < 32) {
      guard++;
      final idx = rng.nextInt(n);
      var dup = false;
      for (var k = 0; k < count; k++) {
        if (picked[k] == idx) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        picked[count++] = idx;
      }
    }
    if (count < 4) break;

    for (var k = 0; k < 4; k++) {
      sampleSrc[k] = src[picked[k]];
      sampleDst[k] = dst[picked[k]];
    }
    if (_hasCollinearTriple(sampleSrc) || _hasCollinearTriple(sampleDst)) {
      continue;
    }

    final candidate = solveHomographyDlt(sampleSrc, sampleDst);
    if (candidate == null || !candidate.isPhysicallyValid(frameSize)) continue;

    final inliers = <int>[];
    var errorSum = 0.0;
    for (var i = 0; i < n; i++) {
      final proj = candidate.project(src[i]);
      if (proj == null) continue;
      final dx = proj.dx - dst[i].dx;
      final dy = proj.dy - dst[i].dy;
      final errSq = dx * dx + dy * dy;
      if (errSq <= threshSq) {
        inliers.add(i);
        errorSum += errSq;
      }
    }

    if (inliers.length > bestInliers.length ||
        (inliers.length == bestInliers.length && errorSum < bestErrorSum)) {
      bestInliers = inliers;
      bestErrorSum = errorSum;
      if (bestInliers.length >= (n * 0.85).ceil() && iter >= 24) {
        break;
      }
    }
  }

  if (bestInliers.length < minInliers) return null;

  // 全インライアに対する Huber 重み付き IRLS 精密化
  var inSrc = [for (final i in bestInliers) src[i]];
  var inDst = [for (final i in bestInliers) dst[i]];
  var refined = solveHomographyDlt(inSrc, inDst);
  if (refined == null || !refined.isPhysicallyValid(frameSize)) return null;

  final huberDelta = thresholdPx * 0.75;
  for (var round = 0; round < 3; round++) {
    final weights = List<double>.filled(inSrc.length, 1.0);
    for (var i = 0; i < inSrc.length; i++) {
      final p = refined!.project(inSrc[i]);
      if (p == null) {
        weights[i] = 0;
      } else {
        final err = (p - inDst[i]).distance;
        weights[i] = err <= huberDelta ? 1.0 : (huberDelta / err);
      }
    }
    final next = solveHomographyDlt(inSrc, inDst, weights: weights);
    if (next == null || !next.isPhysicallyValid(frameSize)) break;
    refined = next;
  }

  final finalInliers = <int>[];
  for (var i = 0; i < n; i++) {
    final p = refined!.project(src[i]);
    if (p == null) continue;
    final dx = p.dx - dst[i].dx;
    final dy = p.dy - dst[i].dy;
    if (dx * dx + dy * dy <= threshSq * 1.25) {
      finalInliers.add(i);
    }
  }
  if (finalInliers.length < minInliers) return null;

  return (homography: refined!, inliers: finalInliers);
}

/// 最小二乗法で 4-DOF 相似変換（平行移動・回転・等方スケール）を解析解として求める。
ArHomography? solveSimilarityLeastSquares(List<Offset> src, List<Offset> dst) {
  final n = src.length;
  if (n < 2 || dst.length != n) return null;

  var sx = 0.0;
  var sy = 0.0;
  var dx = 0.0;
  var dy = 0.0;
  for (var i = 0; i < n; i++) {
    sx += src[i].dx;
    sy += src[i].dy;
    dx += dst[i].dx;
    dy += dst[i].dy;
  }
  sx /= n;
  sy /= n;
  dx /= n;
  dy /= n;

  var den = 0.0;
  var numA = 0.0;
  var numB = 0.0;
  for (var i = 0; i < n; i++) {
    final px = src[i].dx - sx;
    final py = src[i].dy - sy;
    final qx = dst[i].dx - dx;
    final qy = dst[i].dy - dy;
    den += px * px + py * py;
    numA += px * qx + py * qy;
    numB += px * qy - py * qx;
  }
  if (den < 1e-4) return null;

  final a = numA / den;
  final b = numB / den;
  final scale = math.sqrt(a * a + b * b);
  if (scale < 0.32 || scale > 3.2) return null;

  final tx = dx - (a * sx - b * sy);
  final ty = dy - (b * sx + a * sy);
  return ArHomography.fromList([a, -b, tx, b, a, ty, 0, 0, 1]);
}

/// 2 点最小ソルバによる超頑健 4-DOF 相似変換 RANSAC。
///
/// 透視成分 `(h6, h7)` をゼロに拘束するため、台形崩壊や画面外への吹っ飛びが起きない。
({ArHomography homography, List<int> inliers})? estimateSimilarityRansac({
  required List<Offset> src,
  required List<Offset> dst,
  required Size frameSize,
  double thresholdPx = 2.0,
  int maxIterations = 70,
  int minInliers = 6,
  int seed = 1337,
}) {
  final n = src.length;
  if (n < 2 || n < minInliers || dst.length != n) return null;

  final rng = math.Random(seed);
  final threshSq = thresholdPx * thresholdPx;
  var bestInliers = <int>[];
  var bestErrSum = double.infinity;

  for (var iter = 0; iter < maxIterations; iter++) {
    final i1 = rng.nextInt(n);
    var i2 = rng.nextInt(n - 1);
    if (i2 >= i1) i2++;

    final p1 = src[i1];
    final p2 = src[i2];
    final q1 = dst[i1];
    final q2 = dst[i2];

    final pdx = p2.dx - p1.dx;
    final pdy = p2.dy - p1.dy;
    final den = pdx * pdx + pdy * pdy;
    if (den < 25.0) continue;

    final qdx = q2.dx - q1.dx;
    final qdy = q2.dy - q1.dy;
    final a = (pdx * qdx + pdy * qdy) / den;
    final b = (pdx * qdy - pdy * qdx) / den;
    final scaleSq = a * a + b * b;
    if (scaleSq < 0.12 || scaleSq > 9.0) continue;

    final tx = q1.dx - (a * p1.dx - b * p1.dy);
    final ty = q1.dy - (b * p1.dx + a * p1.dy);

    final inliers = <int>[];
    var errSum = 0.0;
    for (var i = 0; i < n; i++) {
      final p = src[i];
      final ex = (a * p.dx - b * p.dy + tx) - dst[i].dx;
      final ey = (b * p.dx + a * p.dy + ty) - dst[i].dy;
      final e2 = ex * ex + ey * ey;
      if (e2 <= threshSq) {
        inliers.add(i);
        errSum += e2;
      }
    }

    if (inliers.length > bestInliers.length ||
        (inliers.length == bestInliers.length && errSum < bestErrSum)) {
      bestInliers = inliers;
      bestErrSum = errSum;
      if (bestInliers.length >= (n * 0.85).ceil() && iter >= 16) break;
    }
  }

  if (bestInliers.length < minInliers) return null;

  final inSrc = [for (final i in bestInliers) src[i]];
  final inDst = [for (final i in bestInliers) dst[i]];
  final refined = solveSimilarityLeastSquares(inSrc, inDst);
  if (refined == null || !refined.isPhysicallyValid(frameSize)) return null;

  final finalInliers = <int>[];
  for (var i = 0; i < n; i++) {
    final p = refined.project(src[i]);
    if (p == null) continue;
    final dx = p.dx - dst[i].dx;
    final dy = p.dy - dst[i].dy;
    if (dx * dx + dy * dy <= threshSq * 1.25) {
      finalInliers.add(i);
    }
  }
  if (finalInliers.length < minInliers) return null;

  return (homography: refined, inliers: finalInliers);
}

/// まず 4-DOF 相似変換で安全に推定し、インライアが画面全体に十分広がっている場合のみ
/// 破綻しない範囲で 8-DOF ホモグラフィへアップグレードする。
({ArHomography homography, List<int> inliers})? estimateRobustPlanarTransform({
  required List<Offset> src,
  required List<Offset> dst,
  required Size frameSize,
  double thresholdPx = 2.0,
  int minInliers = 6,
}) {
  final sim = estimateSimilarityRansac(
    src: src,
    dst: dst,
    frameSize: frameSize,
    thresholdPx: thresholdPx,
    minInliers: minInliers,
  );
  if (sim == null) return null;

  // インライアが 14 点以上かつ画面面積の 18% 以上に広がっているときのみ 8-DOF を試す
  if (sim.inliers.length >= 14) {
    var minX = double.infinity;
    var maxX = -double.infinity;
    var minY = double.infinity;
    var maxY = -double.infinity;
    for (final i in sim.inliers) {
      final p = src[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    final spreadArea = (maxX - minX) * (maxY - minY);
    final frameArea = frameSize.width * frameSize.height;
    if (frameArea > 0 && spreadArea >= frameArea * 0.18) {
      final h8 = estimateHomographyRansac(
        src: src,
        dst: dst,
        frameSize: frameSize,
        thresholdPx: thresholdPx,
        maxIterations: 80,
        minInliers: math.max(12, sim.inliers.length - 2),
      );
      if (h8 != null && _isCloseToSimilarity(h8.homography, sim.homography, frameSize)) {
        return h8;
      }
    }
  }

  return sim;
}

bool _isCloseToSimilarity(
  ArHomography h8,
  ArHomography sim,
  Size frameSize,
) {
  final w = frameSize.width;
  final h = frameSize.height;
  final maxAllowed = math.max(w, h) * 0.08;
  for (final pt in [
    Offset(w * 0.25, h * 0.25),
    Offset(w * 0.75, h * 0.25),
    Offset(w * 0.75, h * 0.75),
    Offset(w * 0.25, h * 0.75),
  ]) {
    final p8 = h8.project(pt);
    final ps = sim.project(pt);
    if (p8 == null || ps == null) return false;
    if ((p8 - ps).distance > maxAllowed) return false;
  }
  return true;
}

/// 机面に対する鉛直上向きベクトル（画面ピクセル単位）を算出する。
///
/// センサー姿勢があれば重力ベクトルを優先し、無い場合はホモグラフィ分解 `H = K [r1 r2 t]` から算出する。
Offset computeDeskUpAxis({
  required ArHomography homography,
  required Offset refCenter,
  required Offset liveCenter,
  required Size frameSize,
  required double localRadiusPx,
  double focalScale = 0.80,
  ArPose? pose,
}) {
  final targetLen = (localRadiusPx * 2.1).clamp(24.0, 220.0);

  if (pose != null) {
    const worldUp = ArVec3(0, 1, 0);
    final ux = worldUp.dot(pose.right);
    final uy = worldUp.dot(pose.up);
    final screenUp = Offset(ux, -uy);
    final mag = screenUp.distance;
    if (mag > 0.18) {
      return Offset(
        (screenUp.dx / mag) * targetLen,
        (screenUp.dy / mag) * targetLen,
      );
    }
  }

  // ホモグラフィから机面の 3D 法線 r3 = r1 × r2 を分解する
  final f = math.max(frameSize.width, frameSize.height) * focalScale;
  final cx = frameSize.width * 0.5;
  final cy = frameSize.height * 0.5;
  final h = homography.m;

  var m1 = ArVec3((h[0] - cx * h[6]) / f, (cy * h[6] - h[3]) / f, h[6]);
  var m2 = ArVec3((h[1] - cx * h[7]) / f, (cy * h[7] - h[4]) / f, h[7]);
  var m3 = ArVec3((h[2] - cx * h[8]) / f, (cy * h[8] - h[5]) / f, h[8]);
  if (m3.z < 0) {
    m1 = m1 * -1.0;
    m2 = m2 * -1.0;
    m3 = m3 * -1.0;
  }

  final r1 = m1.normalized(const ArVec3(1, 0, 0));
  final r2 = m2.normalized(const ArVec3(0, 0, 1));
  var r3 = r1.cross(r2).normalized(const ArVec3(0, 1, 0));
  if (r3.y < 0) {
    r3 = r3 * -1.0;
  }

  final screenUp = Offset(r3.x, -r3.y);
  final mag = screenUp.distance;
  if (mag < 0.12) {
    return Offset(0, -targetLen);
  }
  return Offset(
    (screenUp.dx / mag) * targetLen,
    (screenUp.dy / mag) * targetLen,
  );
}

/// 盤面の 4 隅座標へ 1-Euro 適応ローパスフィルタを適用し、静止時ジッターを除去する。
class ArCornerStabilizer {
  ArCornerStabilizer({
    this.minCutoff = 4.5,
    this.beta = 0.35,
    this.dCutoff = 1.5,
  });

  final double minCutoff;
  final double beta;
  final double dCutoff;

  List<Offset>? _prevFiltered;
  List<Offset>? _prevDeriv;

  void reset() {
    _prevFiltered = null;
    _prevDeriv = null;
  }

  ArHomography filter(
    ArHomography raw,
    Size frameSize,
    double dtSeconds,
  ) {
    final w = frameSize.width;
    final h = frameSize.height;
    final ref = [
      Offset(w * 0.25, h * 0.25),
      Offset(w * 0.75, h * 0.25),
      Offset(w * 0.75, h * 0.75),
      Offset(w * 0.25, h * 0.75),
    ];

    final live = <Offset>[];
    for (final p in ref) {
      final q = raw.project(p);
      if (q == null) return raw;
      live.add(q);
    }

    final dt = dtSeconds.clamp(0.008, 0.12);
    if (_prevFiltered == null) {
      _prevFiltered = live;
      _prevDeriv = List<Offset>.filled(4, Offset.zero);
      return raw;
    }

    final nextFiltered = <Offset>[];
    final nextDeriv = <Offset>[];
    final alphaD = _alpha(dt, dCutoff);

    for (var i = 0; i < 4; i++) {
      final prev = _prevFiltered![i];
      final rawD = Offset(
        (live[i].dx - prev.dx) / dt,
        (live[i].dy - prev.dy) / dt,
      );
      final prevD = _prevDeriv![i];
      final filtD = Offset(
        prevD.dx + alphaD * (rawD.dx - prevD.dx),
        prevD.dy + alphaD * (rawD.dy - prevD.dy),
      );
      final speed = filtD.distance;
      final cutoff = minCutoff + beta * speed;
      final alpha = _alpha(dt, cutoff);
      final filt = Offset(
        prev.dx + alpha * (live[i].dx - prev.dx),
        prev.dy + alpha * (live[i].dy - prev.dy),
      );
      nextFiltered.add(filt);
      nextDeriv.add(filtD);
    }

    _prevFiltered = nextFiltered;
    _prevDeriv = nextDeriv;

    final stabilized = solveHomographyDlt(ref, nextFiltered);
    if (stabilized == null || !stabilized.isPhysicallyValid(frameSize)) {
      return raw;
    }
    return stabilized;
  }

  static double _alpha(double dt, double cutoff) {
    final tau = 1.0 / (2.0 * math.pi * cutoff);
    return 1.0 / (1.0 + tau / dt);
  }
}

bool _hasCollinearTriple(List<Offset> pts) {
  for (var i = 0; i < 4; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final c = pts[(i + 2) % 4];
    final area2 =
        ((b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx)).abs();
    if (area2 < 12.0) return true;
  }
  return false;
}

({List<Offset> points, ArHomography t, ArHomography tInv})? _normalizePoints(
  List<Offset> pts,
) {
  var mx = 0.0;
  var my = 0.0;
  for (final p in pts) {
    mx += p.dx;
    my += p.dy;
  }
  mx /= pts.length;
  my /= pts.length;

  var meanDist = 0.0;
  for (final p in pts) {
    final dx = p.dx - mx;
    final dy = p.dy - my;
    meanDist += math.sqrt(dx * dx + dy * dy);
  }
  meanDist /= pts.length;
  if (meanDist < 1e-6) return null;

  final scale = math.sqrt2 / meanDist;
  final out = [
    for (final p in pts) Offset((p.dx - mx) * scale, (p.dy - my) * scale),
  ];
  final t = ArHomography.fromList([
    scale,
    0,
    -scale * mx,
    0,
    scale,
    -scale * my,
    0,
    0,
    1,
  ]);
  final invScale = 1.0 / scale;
  final tInv = ArHomography.fromList([
    invScale,
    0,
    mx,
    0,
    invScale,
    my,
    0,
    0,
    1,
  ]);
  return (points: out, t: t, tInv: tInv);
}

Float64List? _solveLinear8(List<Float64List> a, Float64List b) {
  const n = 8;
  final mat = List<Float64List>.generate(n, (i) {
    final row = Float64List(n + 1);
    for (var j = 0; j < n; j++) {
      row[j] = a[i][j];
    }
    row[n] = b[i];
    return row;
  });

  for (var col = 0; col < n; col++) {
    var pivotRow = col;
    var maxAbs = mat[col][col].abs();
    for (var row = col + 1; row < n; row++) {
      final v = mat[row][col].abs();
      if (v > maxAbs) {
        maxAbs = v;
        pivotRow = row;
      }
    }
    if (maxAbs < 1e-12) return null;
    if (pivotRow != col) {
      final tmp = mat[col];
      mat[col] = mat[pivotRow];
      mat[pivotRow] = tmp;
    }

    final pivot = mat[col][col];
    for (var j = col; j <= n; j++) {
      mat[col][j] /= pivot;
    }
    for (var row = 0; row < n; row++) {
      if (row == col) continue;
      final factor = mat[row][col];
      if (factor == 0) continue;
      for (var j = col; j <= n; j++) {
        mat[row][j] -= factor * mat[col][j];
      }
    }
  }

  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    x[i] = mat[i][n];
    if (!x[i].isFinite) return null;
  }
  return x;
}
