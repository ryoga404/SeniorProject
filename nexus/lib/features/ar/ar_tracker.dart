import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'ar_spatial.dart';

/// カメラ映像の縮小グレースケールフレームと撮影時の姿勢。
class ArFrameSample {
  const ArFrameSample({
    required this.width,
    required this.height,
    required this.luma,
    required this.pose,
  });

  final int width;
  final int height;
  final Uint8List luma;
  final ArPose pose;
}

/// 映像パッチ追従による平面アンカーの補正量。
class ArTrackDelta {
  const ArTrackDelta({
    required this.residualDxNorm,
    required this.residualDyNorm,
    required this.scaleRatio,
    required this.inlierCount,
    required this.confident,
  });

  final double residualDxNorm;
  final double residualDyNorm;
  final double scaleRatio;
  final int inlierCount;
  final bool confident;
}

class _TrackedPatch {
  const _TrackedPatch({
    required this.prevPos,
    required this.currPos,
    required this.residualDx,
    required this.residualDy,
  });

  final Offset prevPos;
  final Offset currPos;
  final double residualDx;
  final double residualDy;
}

/// カメラ映像上のテクスチャ（机の木目や模様）をブロックマッチングで追従し、
/// センサーの回転予測では捉えきれない平行移動やドリフトを補正する。
class ArSurfaceTracker {
  static const int _patchHalf = 4;
  static const int _searchRadius = 6;
  static const double _minVariance = 28.0;

  ArFrameSample? _prev;

  void reset() {
    _prev = null;
  }

  /// 前フレームと現在フレームを比較し、アンカー位置の補正量を返す。
  ArTrackDelta? processFrame({
    required ArFrameSample current,
    required ArPlaneAnchor anchor,
    required Size viewport,
  }) {
    final prev = _prev;
    _prev = current;
    if (prev == null ||
        prev.width != current.width ||
        prev.height != current.height ||
        viewport.width <= 0 ||
        viewport.height <= 0) {
      return null;
    }

    final prevOrigin = projectWorldPoint(anchor.origin, prev.pose, viewport);
    final currOrigin = projectWorldPoint(anchor.origin, current.pose, viewport);
    if (prevOrigin == null || currOrigin == null) return null;

    final w = current.width;
    final h = current.height;
    final predDx =
        ((currOrigin.dx - prevOrigin.dx) / viewport.width) * w;
    final predDy =
        ((currOrigin.dy - prevOrigin.dy) / viewport.height) * h;

    final margin = _patchHalf + _searchRadius + 1;
    if (w <= margin * 2 + 4 || h <= margin * 2 + 4) return null;

    final centerX = ((prevOrigin.dx / viewport.width) * w)
        .round()
        .clamp(margin + 8, w - margin - 9);
    final centerY = ((prevOrigin.dy / viewport.height) * h)
        .round()
        .clamp(margin + 8, h - margin - 9);

    final predDxInt = predDx.round();
    final predDyInt = predDy.round();
    final inliers = <_TrackedPatch>[];

    const stepX = 10;
    const stepY = 8;
    for (var gy = -1; gy <= 1; gy++) {
      for (var gx = -1; gx <= 1; gx++) {
        final px = (centerX + gx * stepX).clamp(margin, w - margin - 1);
        final py = (centerY + gy * stepY).clamp(margin, h - margin - 1);

        if (_patchVariance(prev.luma, w, px, py) < _minVariance) continue;

        final match = _findBestMatch(
          prevLuma: prev.luma,
          currLuma: current.luma,
          width: w,
          height: h,
          px: px,
          py: py,
          predDx: predDxInt,
          predDy: predDyInt,
        );
        if (match == null) continue;

        inliers.add(
          _TrackedPatch(
            prevPos: Offset(px.toDouble(), py.toDouble()),
            currPos: Offset(px + match.dx, py + match.dy),
            residualDx: match.dx - predDx,
            residualDy: match.dy - predDy,
          ),
        );
      }
    }

    if (inliers.length < 3) {
      return ArTrackDelta(
        residualDxNorm: 0,
        residualDyNorm: 0,
        scaleRatio: 1.0,
        inlierCount: inliers.length,
        confident: false,
      );
    }

    final dxs = [for (final p in inliers) p.residualDx]..sort();
    final dys = [for (final p in inliers) p.residualDy]..sort();
    final medDx = dxs[dxs.length ~/ 2];
    final medDy = dys[dys.length ~/ 2];

    var scaleRatio = 1.0;
    if (inliers.length >= 4) {
      final ratios = <double>[];
      for (var i = 0; i < inliers.length; i++) {
        for (var j = i + 1; j < inliers.length; j++) {
          final prevDist = (inliers[i].prevPos - inliers[j].prevPos).distance;
          if (prevDist < 8.0) continue;
          final currDist = (inliers[i].currPos - inliers[j].currPos).distance;
          ratios.add(currDist / prevDist);
        }
      }
      if (ratios.isNotEmpty) {
        ratios.sort();
        final medScale = ratios[ratios.length ~/ 2];
        if ((medScale - 1.0).abs() >= 0.006) {
          scaleRatio = medScale.clamp(0.97, 1.03);
        }
      }
    }

    return ArTrackDelta(
      residualDxNorm: medDx / w,
      residualDyNorm: medDy / h,
      scaleRatio: scaleRatio,
      inlierCount: inliers.length,
      confident: true,
    );
  }

  double _patchVariance(Uint8List luma, int width, int px, int py) {
    var sum = 0;
    var sumSq = 0;
    var count = 0;
    for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
      final row = (py + dy) * width;
      for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
        final v = luma[row + px + dx];
        sum += v;
        sumSq += v * v;
        count++;
      }
    }
    final mean = sum / count;
    return (sumSq / count) - mean * mean;
  }

  ({double dx, double dy})? _findBestMatch({
    required Uint8List prevLuma,
    required Uint8List currLuma,
    required int width,
    required int height,
    required int px,
    required int py,
    required int predDx,
    required int predDy,
  }) {
    const side = _searchRadius * 2 + 1;
    final sads = List<int>.filled(side * side, 1 << 29);

    var bestSad = 1 << 29;
    var bestSx = 0;
    var bestSy = 0;
    var totalSad = 0;
    var validCount = 0;

    for (var sy = -_searchRadius; sy <= _searchRadius; sy++) {
      final cy = py + predDy + sy;
      if (cy - _patchHalf < 0 || cy + _patchHalf >= height) continue;
      for (var sx = -_searchRadius; sx <= _searchRadius; sx++) {
        final cx = px + predDx + sx;
        if (cx - _patchHalf < 0 || cx + _patchHalf >= width) continue;

        var sad = 0;
        for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
          final pRow = (py + dy) * width + px;
          final cRow = (cy + dy) * width + cx;
          for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
            sad += (prevLuma[pRow + dx] - currLuma[cRow + dx]).abs();
          }
        }
        final idx = (sy + _searchRadius) * side + (sx + _searchRadius);
        sads[idx] = sad;
        totalSad += sad;
        validCount++;
        if (sad < bestSad) {
          bestSad = sad;
          bestSx = sx;
          bestSy = sy;
        }
      }
    }

    if (validCount < 9) return null;
    final meanSad = totalSad / validCount;
    const patchPixels = (_patchHalf * 2 + 1) * (_patchHalf * 2 + 1);
    if (bestSad >= meanSad * 0.72 || (bestSad / patchPixels) >= 38.0) {
      return null;
    }

    // サブピクセル補間（放物線フィッティング）
    var subX = 0.0;
    var subY = 0.0;
    final ix = bestSx + _searchRadius;
    final iy = bestSy + _searchRadius;
    if (ix > 0 && ix < side - 1) {
      final sL = sads[iy * side + (ix - 1)].toDouble();
      final sC = bestSad.toDouble();
      final sR = sads[iy * side + (ix + 1)].toDouble();
      final denom = 2.0 * (sL - 2.0 * sC + sR);
      if (denom.abs() > 1e-3) {
        subX = ((sL - sR) / denom).clamp(-0.5, 0.5);
      }
    }
    if (iy > 0 && iy < side - 1) {
      final sU = sads[(iy - 1) * side + ix].toDouble();
      final sC = bestSad.toDouble();
      final sD = sads[(iy + 1) * side + ix].toDouble();
      final denom = 2.0 * (sU - 2.0 * sC + sD);
      if (denom.abs() > 1e-3) {
        subY = ((sU - sD) / denom).clamp(-0.5, 0.5);
      }
    }

    return (dx: predDx + bestSx + subX, dy: predDy + bestSy + subY);
  }
}
