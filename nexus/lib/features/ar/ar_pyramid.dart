import 'dart:math' as math;
import 'dart:typed_data';

/// 単一階層のグレースケール画像。
class ArImageLevel {
  const ArImageLevel({
    required this.width,
    required this.height,
    required this.luma,
  });

  final int width;
  final int height;
  final Uint8List luma;

  /// 双線形補間で任意の実数座標の輝度値を取得する。
  double sampleBilinear(double x, double y) {
    final maxX = width - 1.001;
    final maxY = height - 1.001;
    final cx = x < 0 ? 0.0 : (x > maxX ? maxX : x);
    final cy = y < 0 ? 0.0 : (y > maxY ? maxY : y);
    final x0 = cx.toInt();
    final y0 = cy.toInt();
    final fx = cx - x0;
    final fy = cy - y0;

    final row0 = y0 * width + x0;
    final row1 = row0 + width;
    final v00 = luma[row0];
    final v10 = luma[row0 + 1];
    final v01 = luma[row1];
    final v11 = luma[row1 + 1];

    final top = v00 + (v10 - v00) * fx;
    final bot = v01 + (v11 - v01) * fx;
    return top + (bot - top) * fy;
  }
}

/// 2 階層グレースケール画像ピラミッド（Level 0: 原寸, Level 1: 1/2 平滑化）。
class ArImagePyramid {
  const ArImagePyramid(this.levels);

  factory ArImagePyramid.build(Uint8List luma, int width, int height) {
    final l0 = ArImageLevel(width: width, height: height, luma: luma);
    final l1 = _downsample2x(l0);
    return ArImagePyramid([l0, l1]);
  }

  final List<ArImageLevel> levels;

  int get width => levels.first.width;
  int get height => levels.first.height;

  static ArImageLevel _downsample2x(ArImageLevel src) {
    final dstW = math.max(16, src.width >> 1);
    final dstH = math.max(16, src.height >> 1);
    final out = Uint8List(dstW * dstH);
    final s = src.luma;
    final sw = src.width;
    final sh = src.height;

    for (var y = 0; y < dstH; y++) {
      final sy0 = y * 2 < sh ? y * 2 : sh - 1;
      final sy1 = sy0 + 1 < sh ? sy0 + 1 : sh - 1;
      final r0 = sy0 * sw;
      final r1 = sy1 * sw;
      final dRow = y * dstW;
      for (var x = 0; x < dstW; x++) {
        final sx0 = x * 2 < sw ? x * 2 : sw - 1;
        final sx1 = sx0 + 1 < sw ? sx0 + 1 : sw - 1;
        out[dRow + x] =
            (s[r0 + sx0] + s[r0 + sx1] + s[r1 + sx0] + s[r1 + sx1]) >> 2;
      }
    }
    return ArImageLevel(width: dstW, height: dstH, luma: out);
  }
}

/// コーナー特徴点（位置・応答強度・主方向角度）。
class ArKeypoint {
  const ArKeypoint({
    required this.x,
    required this.y,
    required this.response,
    required this.angle,
  });

  final double x;
  final double y;
  final double response;
  final double angle;
}

/// 256-bit 回転不変 rBRIEF バイナリ記述子。
class ArBinaryDescriptor {
  const ArBinaryDescriptor({required this.keypoint, required this.words});

  final ArKeypoint keypoint;
  final Uint32List words;
}

/// コントラスト適応型 4 象限バランス Shi-Tomasi コーナー検出。
({
  List<ArKeypoint> keypoints,
  List<int> quadrantCounts,
  double sharpness,
}) detectBalancedCorners(
  ArImageLevel level, {
  int maxPerQuadrant = 7,
  int minSpacing = 8,
  double floorResponse = 45.0,
}) {
  final w = level.width;
  final h = level.height;
  final luma = level.luma;
  const margin = 9;
  if (w <= margin * 2 + 6 || h <= margin * 2 + 6) {
    return (
      keypoints: const [],
      quadrantCounts: const [0, 0, 0, 0],
      sharpness: 0,
    );
  }

  final minX = math.max(margin, (w * 0.08).round());
  final maxX = math.min(w - margin - 1, (w * 0.92).round());
  final minY = math.max(margin, (h * 0.08).round());
  final maxY = math.min(h - margin - 1, (h * 0.92).round());

  final halfX = w * 0.5;
  final halfY = h * 0.5;

  final buckets = List<List<({int x, int y, double score})>>.generate(
    4,
    (_) => [],
  );

  var maxResp = 0.0;
  var lapSumSq = 0.0;
  var lapCount = 0;

  for (var y = minY; y <= maxY; y += 2) {
    for (var x = minX; x <= maxX; x += 2) {
      final center = luma[y * w + x];
      final lap =
          luma[(y - 1) * w + x] +
          luma[(y + 1) * w + x] +
          luma[y * w + x - 1] +
          luma[y * w + x + 1] -
          4 * center;
      lapSumSq += lap * lap;
      lapCount++;

      // 3×3 構造テンソルで高速かつ鮮明にコーナー強度を算出
      var sxx = 0.0;
      var syy = 0.0;
      var sxy = 0.0;
      for (var dy = -1; dy <= 1; dy++) {
        final row = (y + dy) * w;
        final rowUp = (y + dy - 1) * w;
        final rowDn = (y + dy + 1) * w;
        for (var dx = -1; dx <= 1; dx++) {
          final ix = (luma[row + x + dx + 1] - luma[row + x + dx - 1])
              .toDouble();
          final iy = (luma[rowDn + x + dx] - luma[rowUp + x + dx]).toDouble();
          sxx += ix * ix;
          syy += iy * iy;
          sxy += ix * iy;
        }
      }

      final trace = sxx + syy;
      final diff = sxx - syy;
      final disc = math.sqrt(diff * diff + 4.0 * sxy * sxy);
      final lambdaMin = 0.5 * (trace - disc) / 9.0;
      if (lambdaMin < floorResponse) continue;
      if (lambdaMin > maxResp) maxResp = lambdaMin;

      final qIdx = (y >= halfY ? 2 : 0) + (x >= halfX ? 1 : 0);
      buckets[qIdx].add((x: x, y: y, score: lambdaMin));
    }
  }

  final adaptiveMin = math.max(floorResponse, maxResp * 0.04);
  final minDistSq = minSpacing * minSpacing;
  final selected = <ArKeypoint>[];
  final counts = List<int>.filled(4, 0);

  for (var q = 0; q < 4; q++) {
    final list = buckets[q]..sort((a, b) => b.score.compareTo(a.score));
    for (final c in list) {
      if (c.score < adaptiveMin) break;
      var tooClose = false;
      for (final existing in selected) {
        final dx = c.x - existing.x;
        final dy = c.y - existing.y;
        if (dx * dx + dy * dy < minDistSq) {
          tooClose = true;
          break;
        }
      }
      if (tooClose) continue;
      final refined = _refineLocalPeak(level, c.x, c.y);
      final angle = _centroidOrientation(level, refined.x, refined.y);
      selected.add(
        ArKeypoint(
          x: refined.x.toDouble(),
          y: refined.y.toDouble(),
          response: c.score,
          angle: angle,
        ),
      );
      counts[q]++;
      if (counts[q] >= maxPerQuadrant) break;
    }
  }

  final sharpness = lapCount == 0 ? 0.0 : lapSumSq / lapCount;
  return (keypoints: selected, quadrantCounts: counts, sharpness: sharpness);
}

({int x, int y}) _refineLocalPeak(ArImageLevel level, int cx, int cy) {
  final w = level.width;
  final h = level.height;
  final luma = level.luma;
  var bestX = cx;
  var bestY = cy;
  var bestScore = -1.0;

  for (var oy = -1; oy <= 1; oy++) {
    final y = cy + oy;
    if (y < 4 || y >= h - 4) continue;
    for (var ox = -1; ox <= 1; ox++) {
      final x = cx + ox;
      if (x < 4 || x >= w - 4) continue;
      var sxx = 0.0;
      var syy = 0.0;
      var sxy = 0.0;
      for (var dy = -1; dy <= 1; dy++) {
        final row = (y + dy) * w;
        final rowUp = (y + dy - 1) * w;
        final rowDn = (y + dy + 1) * w;
        for (var dx = -1; dx <= 1; dx++) {
          final ix = (luma[row + x + dx + 1] - luma[row + x + dx - 1])
              .toDouble();
          final iy = (luma[rowDn + x + dx] - luma[rowUp + x + dx]).toDouble();
          sxx += ix * ix;
          syy += iy * iy;
          sxy += ix * iy;
        }
      }
      final trace = sxx + syy;
      final diff = sxx - syy;
      final score = trace - math.sqrt(diff * diff + 4.0 * sxy * sxy);
      if (score > bestScore) {
        bestScore = score;
        bestX = x;
        bestY = y;
      }
    }
  }
  return (x: bestX, y: bestY);
}

double _centroidOrientation(ArImageLevel level, int cx, int cy) {
  var m10 = 0.0;
  var m01 = 0.0;
  final w = level.width;
  final luma = level.luma;
  const r = 4;
  for (var dy = -r; dy <= r; dy++) {
    final row = (cy + dy) * w + cx;
    for (var dx = -r; dx <= r; dx++) {
      if (dx * dx + dy * dy > r * r) continue;
      final v = luma[row + dx].toDouble();
      m10 += dx * v;
      m01 += dy * v;
    }
  }
  return math.atan2(m01, m10);
}

/// 256 ペアの決定論 rBRIEF サンプリングテーブル（L1 画像上で半径 5.5px = L0 換算 11px）。
final Float32List _briefPairsL1 = _buildBriefPattern();

Float32List _buildBriefPattern() {
  final rng = math.Random(20261209);
  final out = Float32List(256 * 4);
  for (var i = 0; i < 256; i++) {
    for (var p = 0; p < 2; p++) {
      final u1 = math.max(1e-6, rng.nextDouble());
      final u2 = rng.nextDouble();
      final r = (math.sqrt(-2.0 * math.log(u1)) * 2.2).clamp(0.7, 5.2);
      final theta = 2.0 * math.pi * u2;
      out[i * 4 + p * 2] = r * math.cos(theta);
      out[i * 4 + p * 2 + 1] = r * math.sin(theta);
    }
  }
  return out;
}

/// 事前平滑済みの L1 ピラミッド画像から 256-bit rBRIEF 記述子を高速抽出する。
List<ArBinaryDescriptor> extractDescriptors(
  ArImagePyramid pyramid,
  List<ArKeypoint> keypoints,
) {
  final l1 = pyramid.levels[1];
  final out = <ArBinaryDescriptor>[];
  const borderL0 = 11.0;

  for (final kp in keypoints) {
    if (kp.x < borderL0 ||
        kp.x >= pyramid.width - borderL0 ||
        kp.y < borderL0 ||
        kp.y >= pyramid.height - borderL0) {
      continue;
    }
    final lx = kp.x * 0.5;
    final ly = kp.y * 0.5;
    final cosA = math.cos(kp.angle);
    final sinA = math.sin(kp.angle);
    final words = Uint32List(8);

    for (var i = 0; i < 256; i++) {
      final base = i * 4;
      final ax = _briefPairsL1[base];
      final ay = _briefPairsL1[base + 1];
      final bx = _briefPairsL1[base + 2];
      final by = _briefPairsL1[base + 3];

      final rax = lx + ax * cosA - ay * sinA;
      final ray = ly + ax * sinA + ay * cosA;
      final rbx = lx + bx * cosA - by * sinA;
      final rby = ly + bx * sinA + by * cosA;

      if (l1.sampleBilinear(rax, ray) < l1.sampleBilinear(rbx, rby)) {
        words[i >> 5] |= 1 << (i & 31);
      }
    }
    out.add(ArBinaryDescriptor(keypoint: kp, words: words));
  }
  return out;
}

/// Lowe 比率検定＋相互一致による 256-bit rBRIEF マッチング。
List<({int refIdx, int liveIdx, int distance})> matchDescriptors(
  List<ArBinaryDescriptor> refDesc,
  List<ArBinaryDescriptor> liveDesc, {
  double ratioThreshold = 0.85,
  int maxDistance = 84,
}) {
  if (refDesc.isEmpty || liveDesc.isEmpty) return const [];

  final refBest = List<int>.filled(refDesc.length, -1);
  final refBestDist = List<int>.filled(refDesc.length, 256);

  for (var i = 0; i < refDesc.length; i++) {
    final rw = refDesc[i].words;
    var best = 256;
    var second = 256;
    var bestJ = -1;
    for (var j = 0; j < liveDesc.length; j++) {
      final d = _hammingDistance(rw, liveDesc[j].words);
      if (d < best) {
        second = best;
        best = d;
        bestJ = j;
      } else if (d < second) {
        second = d;
      }
    }
    if (bestJ >= 0 && best <= maxDistance && best < second * ratioThreshold) {
      refBest[i] = bestJ;
      refBestDist[i] = best;
    }
  }

  final liveBest = List<int>.filled(liveDesc.length, -1);
  for (var j = 0; j < liveDesc.length; j++) {
    final lw = liveDesc[j].words;
    var best = 256;
    var bestI = -1;
    for (var i = 0; i < refDesc.length; i++) {
      final d = _hammingDistance(refDesc[i].words, lw);
      if (d < best) {
        best = d;
        bestI = i;
      }
    }
    liveBest[j] = bestI;
  }

  final matches = <({int refIdx, int liveIdx, int distance})>[];
  for (var i = 0; i < refDesc.length; i++) {
    final j = refBest[i];
    if (j >= 0 && liveBest[j] == i) {
      matches.add((refIdx: i, liveIdx: j, distance: refBestDist[i]));
    }
  }
  return matches;
}

int _hammingDistance(Uint32List a, Uint32List b) {
  var total = 0;
  for (var i = 0; i < 8; i++) {
    var v = a[i] ^ b[i];
    v = v - ((v >> 1) & 0x55555555);
    v = (v & 0x33333333) + ((v >> 2) & 0x33333333);
    v = (v + (v >> 4)) & 0x0F0F0F0F;
    v = (v + (v >> 8)) & 0x00FF00FF;
    v = (v + (v >> 16)) & 0x0000003F;
    total += v;
  }
  return total;
}
