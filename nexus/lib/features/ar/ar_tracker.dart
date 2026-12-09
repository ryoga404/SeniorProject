import 'dart:math' as math;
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

/// スキャンで登録された机面上の特徴点ランドマーク。
class ArLandmark {
  const ArLandmark({
    required this.localOffset,
    required this.template,
    required this.normX,
    required this.normY,
  });

  /// アンカー中心からの水平面上オフセット（localOffset.y == 0）。
  final ArVec3 localOffset;

  /// 平均0・L2ノルム1に正規化された 9×9 ZNCC パッチ。
  final Float32List template;

  final double normX;
  final double normY;
}

/// 特定視点から取得された机面ランドマーク群のキーフレーム。
class ArKeyframe {
  const ArKeyframe({required this.pose, required this.landmarks});

  final ArPose pose;
  final List<ArLandmark> landmarks;
}

/// 事前スキャンの進行状況。
class ArScanStatus {
  const ArScanStatus({
    required this.progress,
    required this.keyframeCount,
    required this.landmarkCount,
    required this.calibratedFocalScale,
    required this.previewFeatureNorms,
    required this.isComplete,
  });

  final double progress;
  final int keyframeCount;
  final int landmarkCount;
  final double calibratedFocalScale;
  final List<Offset> previewFeatureNorms;
  final bool isComplete;
}

/// キーフレーム照合（閉ループ再位置推定）によるアンカー補正量。
class ArLocalizationUpdate {
  const ArLocalizationUpdate({
    required this.dxPx,
    required this.dyPx,
    required this.scaleRatio,
    required this.yawCorrectionRad,
    required this.matchedLandmarks,
    required this.locked,
  });

  final double dxPx;
  final double dyPx;
  final double scaleRatio;
  final double yawCorrectionRad;
  final int matchedLandmarks;
  final bool locked;
}

class _Corner {
  const _Corner(this.x, this.y, this.score);

  final int x;
  final int y;
  final double score;
}

class _LandmarkMatch {
  const _LandmarkMatch({
    required this.predPos,
    required this.measPos,
    required this.errX,
    required this.errY,
  });

  final Offset predPos;
  final Offset measPos;
  final double errX;
  final double errY;
}

/// 事前スキャンで机面のキーフレーム地図を構築し、
/// 以降は登録済みランドマークへ ZNCC で直接照合することで累積ズレを防ぐ。
class ArSurfaceTracker {
  static const int _patchHalf = 4;
  static const int _patchSide = _patchHalf * 2 + 1; // 9
  static const int _patchPixels = _patchSide * _patchSide; // 81
  static const int _searchRadius = 10;
  static const double _minPatchStd = 8.0;

  final List<ArKeyframe> _keyframes = [];
  final List<double> _focalSamples = [];

  double calibratedFocalScale = 0.80;
  ArFrameSample? _prevScanFrame;
  int _scanFramesProcessed = 0;

  bool get hasMap => _keyframes.isNotEmpty;

  int get totalLandmarks =>
      _keyframes.fold<int>(0, (sum, kf) => sum + kf.landmarks.length);

  void reset() {
    _keyframes.clear();
    _focalSamples.clear();
    calibratedFocalScale = 0.80;
    _prevScanFrame = null;
    _scanFramesProcessed = 0;
  }

  /// 事前スキャン中のフレームを解析し、特徴点登録と画角キャリブレーションを行う。
  ArScanStatus processScanFrame({
    required ArFrameSample frame,
    required ArPlaneAnchor anchor,
    required Size viewport,
  }) {
    _scanFramesProcessed++;
    final corners = _detectCorners(frame.luma, frame.width, frame.height);
    final previewNorms = [
      for (final c in corners)
        Offset(c.x / frame.width, c.y / frame.height),
    ];

    final prev = _prevScanFrame;
    if (prev != null &&
        prev.width == frame.width &&
        prev.height == frame.height &&
        viewport.width > 0 &&
        viewport.height > 0) {
      _tryCalibrateFocal(prev, frame, viewport);
    }

    if (corners.length >= 6 && _shouldCaptureKeyframe(frame.pose)) {
      final landmarks = <ArLandmark>[];
      for (final c in corners) {
        final norm = Offset(c.x / frame.width, c.y / frame.height);
        final ray = rayFromNormalizedScreen(
          norm,
          frame.pose,
          viewport,
          focalScale: calibratedFocalScale,
        );
        if (ray.y.abs() <= 0.12 || (ray.y * anchor.origin.y) <= 0) continue;
        final t = anchor.origin.y / ray.y;
        if (t < 0.25 || t > 3.5) continue;

        final template = _extractNormalizedPatch(
          frame.luma,
          frame.width,
          c.x,
          c.y,
        );
        if (template == null) continue;

        final hitWorld = ArVec3(ray.x * t, anchor.origin.y, ray.z * t);
        final localOffset = ArVec3(
          hitWorld.x - anchor.origin.x,
          0,
          hitWorld.z - anchor.origin.z,
        );
        landmarks.add(
          ArLandmark(
            localOffset: localOffset,
            template: template,
            normX: norm.dx,
            normY: norm.dy,
          ),
        );
      }
      if (landmarks.length >= 6) {
        _keyframes.add(ArKeyframe(pose: frame.pose, landmarks: landmarks));
      }
    }

    _prevScanFrame = frame;

    final landmarkFactor = (totalLandmarks / 32.0).clamp(0.0, 1.0);
    final keyframeFactor = (_keyframes.length / 3.0).clamp(0.0, 1.0);
    final frameFactor = (_scanFramesProcessed / 28.0).clamp(0.0, 1.0);
    final progress =
        landmarkFactor * 0.45 + keyframeFactor * 0.40 + frameFactor * 0.15;

    final isComplete =
        (_keyframes.length >= 3 && totalLandmarks >= 20) ||
        (_keyframes.length >= 2 && _scanFramesProcessed >= 35) ||
        (_keyframes.isNotEmpty && _scanFramesProcessed >= 55);

    return ArScanStatus(
      progress: isComplete ? 1.0 : progress.clamp(0.0, 0.99),
      keyframeCount: _keyframes.length,
      landmarkCount: totalLandmarks,
      calibratedFocalScale: calibratedFocalScale,
      previewFeatureNorms: previewNorms,
      isComplete: isComplete,
    );
  }

  bool _shouldCaptureKeyframe(ArPose pose) {
    if (_keyframes.isEmpty) return true;
    if (_keyframes.length >= 4) return false;

    const minAngleCos = 0.996; // 約 5.1°
    var maxDot = -1.0;
    for (final kf in _keyframes) {
      final d = kf.pose.forward.dot(pose.forward);
      if (d > maxDot) maxDot = d;
    }
    if (maxDot < minAngleCos) return true;
    return _keyframes.length < 2 && _scanFramesProcessed >= 15;
  }

  void _tryCalibrateFocal(
    ArFrameSample prev,
    ArFrameSample curr,
    Size viewport,
  ) {
    final dYaw = curr.pose.forward.dot(prev.pose.right);
    final dPitch = curr.pose.forward.dot(prev.pose.up);
    final rotMag = math.sqrt(dYaw * dYaw + dPitch * dPitch);
    if (rotMag < 0.014 || rotMag > 0.25) return;

    final corners = _detectCorners(
      prev.luma,
      prev.width,
      prev.height,
      maxCount: 10,
    );
    if (corners.length < 4) return;

    final dxs = <double>[];
    final dys = <double>[];
    for (final c in corners) {
      final template = _extractNormalizedPatch(prev.luma, prev.width, c.x, c.y);
      if (template == null) continue;
      final hit = _findZnccMatch(
        template: template,
        currLuma: curr.luma,
        width: curr.width,
        height: curr.height,
        predX: c.x.toDouble(),
        predY: c.y.toDouble(),
        minZncc: 0.78,
      );
      if (hit == null) continue;
      dxs.add((hit.x - c.x) * (viewport.width / curr.width));
      dys.add((hit.y - c.y) * (viewport.height / curr.height));
    }

    if (dxs.length < 4) return;
    dxs.sort();
    dys.sort();
    final duPx = dxs[dxs.length ~/ 2];
    final dvPx = dys[dys.length ~/ 2];

    final ex = -dYaw;
    final ey = dPitch;
    final fPx = (duPx * ex + dvPx * ey) / (rotMag * rotMag);
    final fScale = fPx / math.max(viewport.width, viewport.height);
    if (fScale < 0.55 || fScale > 1.35) return;

    _focalSamples.add(fScale);
    final sorted = List<double>.from(_focalSamples)..sort();
    calibratedFocalScale = sorted[sorted.length ~/ 2];
  }

  /// 登録済みキーフレームと現在映像を照合し、アンカー位置・姿勢のズレ補正量を返す。
  ArLocalizationUpdate? localize({
    required ArFrameSample current,
    required ArPlaneAnchor anchor,
    required Size viewport,
  }) {
    if (_keyframes.isEmpty || viewport.width <= 0 || viewport.height <= 0) {
      return null;
    }

    var bestKf = _keyframes.first;
    var bestDot = bestKf.pose.forward.dot(current.pose.forward);
    for (var i = 1; i < _keyframes.length; i++) {
      final d = _keyframes[i].pose.forward.dot(current.pose.forward);
      if (d > bestDot) {
        bestDot = d;
        bestKf = _keyframes[i];
      }
    }

    final w = current.width;
    final h = current.height;
    final matches = <_LandmarkMatch>[];

    for (final lm in bestKf.landmarks) {
      final worldPos = anchor.origin + lm.localOffset;
      final screenPt = projectWorldPoint(
        worldPos,
        current.pose,
        viewport,
        focalScale: calibratedFocalScale,
      );
      if (screenPt == null) continue;

      final predX = (screenPt.dx / viewport.width) * w;
      final predY = (screenPt.dy / viewport.height) * h;
      if (predX < _patchHalf + 2 ||
          predX >= w - _patchHalf - 2 ||
          predY < _patchHalf + 2 ||
          predY >= h - _patchHalf - 2) {
        continue;
      }

      final found = _findZnccMatch(
        template: lm.template,
        currLuma: current.luma,
        width: w,
        height: h,
        predX: predX,
        predY: predY,
        minZncc: 0.72,
      );
      if (found == null) continue;

      matches.add(
        _LandmarkMatch(
          predPos: Offset(predX, predY),
          measPos: Offset(found.x, found.y),
          errX: found.x - predX,
          errY: found.y - predY,
        ),
      );
    }

    if (matches.length < 4) {
      return ArLocalizationUpdate(
        dxPx: 0,
        dyPx: 0,
        scaleRatio: 1.0,
        yawCorrectionRad: 0,
        matchedLandmarks: matches.length,
        locked: false,
      );
    }

    final rawEx = [for (final m in matches) m.errX]..sort();
    final rawEy = [for (final m in matches) m.errY]..sort();
    final medEx = rawEx[rawEx.length ~/ 2];
    final medEy = rawEy[rawEy.length ~/ 2];

    final inliers = [
      for (final m in matches)
        if ((m.errX - medEx).abs() <= 3.0 && (m.errY - medEy).abs() <= 3.0) m,
    ];
    if (inliers.length < 4) {
      return ArLocalizationUpdate(
        dxPx: 0,
        dyPx: 0,
        scaleRatio: 1.0,
        yawCorrectionRad: 0,
        matchedLandmarks: inliers.length,
        locked: false,
      );
    }

    final exs = [for (final m in inliers) m.errX]..sort();
    final eys = [for (final m in inliers) m.errY]..sort();
    final finalEx = exs[exs.length ~/ 2];
    final finalEy = eys[eys.length ~/ 2];

    var scaleRatio = 1.0;
    var yawCorrectionRad = 0.0;
    final ratios = <double>[];
    final angles = <double>[];
    for (var i = 0; i < inliers.length; i++) {
      for (var j = i + 1; j < inliers.length; j++) {
        final pVec = inliers[j].predPos - inliers[i].predPos;
        final pDist = pVec.distance;
        if (pDist < 10.0) continue;
        final mVec = inliers[j].measPos - inliers[i].measPos;
        final mDist = mVec.distance;
        if (mDist < 4.0) continue;
        ratios.add(mDist / pDist);

        final cross = pVec.dx * mVec.dy - pVec.dy * mVec.dx;
        final dot = pVec.dx * mVec.dx + pVec.dy * mVec.dy;
        angles.add(math.atan2(cross, dot));
      }
    }

    if (ratios.isNotEmpty) {
      ratios.sort();
      final medScale = ratios[ratios.length ~/ 2];
      if ((medScale - 1.0).abs() >= 0.012) {
        scaleRatio = medScale.clamp(0.97, 1.03);
      }
    }
    if (angles.isNotEmpty) {
      angles.sort();
      final medTheta = angles[angles.length ~/ 2];
      if (medTheta.abs() >= 0.015) {
        yawCorrectionRad = (-medTheta).clamp(-0.04, 0.04);
      }
    }

    return ArLocalizationUpdate(
      dxPx: (finalEx / w) * viewport.width,
      dyPx: (finalEy / h) * viewport.height,
      scaleRatio: scaleRatio,
      yawCorrectionRad: yawCorrectionRad,
      matchedLandmarks: inliers.length,
      locked: true,
    );
  }

  List<_Corner> _detectCorners(
    Uint8List luma,
    int width,
    int height, {
    int maxCount = 20,
  }) {
    const margin = 12;
    if (width <= margin * 2 + 4 || height <= margin * 2 + 4) return const [];

    final minX = math.max(margin, (width * 0.11).round());
    final maxX = math.min(width - margin - 1, (width * 0.89).round());
    final minY = math.max(margin, (height * 0.11).round());
    final maxY = math.min(height - margin - 1, (height * 0.89).round());

    final candidates = <_Corner>[];
    for (var y = minY; y <= maxY; y += 2) {
      for (var x = minX; x <= maxX; x += 2) {
        var sxx = 0.0;
        var syy = 0.0;
        var sxy = 0.0;
        for (var dy = -2; dy <= 2; dy++) {
          final row = (y + dy) * width;
          final rowUp = (y + dy - 1) * width;
          final rowDn = (y + dy + 1) * width;
          for (var dx = -2; dx <= 2; dx++) {
            final ix = (luma[row + x + dx + 1] - luma[row + x + dx - 1])
                .toDouble();
            final iy = (luma[rowDn + x + dx] - luma[rowUp + x + dx]).toDouble();
            sxx += ix * ix;
            syy += iy * iy;
            sxy += ix * iy;
          }
        }
        final det = sxx * syy - sxy * sxy;
        final trace = sxx + syy;
        final resp = det - 0.05 * trace * trace;
        if (resp > 5e4) {
          candidates.add(_Corner(x, y, resp));
        }
      }
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));

    final selected = <_Corner>[];
    const minDistSq = 100; // 10px
    for (final c in candidates) {
      var tooClose = false;
      for (final s in selected) {
        final dx = c.x - s.x;
        final dy = c.y - s.y;
        if (dx * dx + dy * dy < minDistSq) {
          tooClose = true;
          break;
        }
      }
      if (tooClose) continue;
      selected.add(c);
      if (selected.length >= maxCount) break;
    }
    return selected;
  }

  Float32List? _extractNormalizedPatch(
    Uint8List luma,
    int width,
    int px,
    int py,
  ) {
    var sum = 0.0;
    var sumSq = 0.0;
    for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
      final row = (py + dy) * width + px;
      for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
        final v = luma[row + dx].toDouble();
        sum += v;
        sumSq += v * v;
      }
    }
    final mean = sum / _patchPixels;
    final variance = (sumSq / _patchPixels) - mean * mean;
    if (variance < _minPatchStd * _minPatchStd) return null;

    final norm = math.sqrt(variance * _patchPixels);
    final out = Float32List(_patchPixels);
    var k = 0;
    for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
      final row = (py + dy) * width + px;
      for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
        out[k++] = (luma[row + dx] - mean) / norm;
      }
    }
    return out;
  }

  ({double x, double y})? _findZnccMatch({
    required Float32List template,
    required Uint8List currLuma,
    required int width,
    required int height,
    required double predX,
    required double predY,
    required double minZncc,
  }) {
    final baseX = predX.round();
    final baseY = predY.round();

    var coarseBestZncc = -1.0;
    var coarseX = baseX;
    var coarseY = baseY;

    // 段階1: 2px 刻みで粗探索
    for (var sy = -_searchRadius; sy <= _searchRadius; sy += 2) {
      final cy = baseY + sy;
      if (cy - _patchHalf < 0 || cy + _patchHalf >= height) continue;
      for (var sx = -_searchRadius; sx <= _searchRadius; sx += 2) {
        final cx = baseX + sx;
        if (cx - _patchHalf < 0 || cx + _patchHalf >= width) continue;
        final z = _evalZncc(template, currLuma, width, cx, cy);
        if (z > coarseBestZncc) {
          coarseBestZncc = z;
          coarseX = cx;
          coarseY = cy;
        }
      }
    }

    // 段階2: 粗探索の最良点周辺 ±2px を 1px 刻みで精探索（3×3 grid 保持でサブピクセル補間）
    const fineR = 2;
    const fineSide = fineR * 2 + 1;
    final grid = List<double>.filled(fineSide * fineSide, -1.0);
    var bestZncc = -1.0;
    var bestFx = 0;
    var bestFy = 0;

    for (var fy = -fineR; fy <= fineR; fy++) {
      final cy = coarseY + fy;
      if (cy - _patchHalf < 0 || cy + _patchHalf >= height) continue;
      for (var fx = -fineR; fx <= fineR; fx++) {
        final cx = coarseX + fx;
        if (cx - _patchHalf < 0 || cx + _patchHalf >= width) continue;
        final z = _evalZncc(template, currLuma, width, cx, cy);
        grid[(fy + fineR) * fineSide + (fx + fineR)] = z;
        if (z > bestZncc) {
          bestZncc = z;
          bestFx = fx;
          bestFy = fy;
        }
      }
    }

    if (bestZncc < minZncc) return null;

    var subX = 0.0;
    var subY = 0.0;
    final ix = bestFx + fineR;
    final iy = bestFy + fineR;
    if (ix > 0 && ix < fineSide - 1) {
      final zL = grid[iy * fineSide + (ix - 1)];
      final zC = bestZncc;
      final zR = grid[iy * fineSide + (ix + 1)];
      if (zL > 0 && zR > 0) {
        final denom = 2.0 * (zL - 2.0 * zC + zR);
        if (denom.abs() > 1e-4) {
          subX = ((zL - zR) / denom).clamp(-0.5, 0.5);
        }
      }
    }
    if (iy > 0 && iy < fineSide - 1) {
      final zU = grid[(iy - 1) * fineSide + ix];
      final zC = bestZncc;
      final zD = grid[(iy + 1) * fineSide + ix];
      if (zU > 0 && zD > 0) {
        final denom = 2.0 * (zU - 2.0 * zC + zD);
        if (denom.abs() > 1e-4) {
          subY = ((zU - zD) / denom).clamp(-0.5, 0.5);
        }
      }
    }

    return (x: coarseX + bestFx + subX, y: coarseY + bestFy + subY);
  }

  double _evalZncc(
    Float32List template,
    Uint8List luma,
    int width,
    int cx,
    int cy,
  ) {
    var dot = 0.0;
    var sumC = 0.0;
    var sumSqC = 0.0;
    var k = 0;
    for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
      final row = (cy + dy) * width + cx;
      for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
        final c = luma[row + dx].toDouble();
        dot += template[k++] * c;
        sumC += c;
        sumSqC += c * c;
      }
    }
    final varSq = sumSqC - (sumC * sumC) / _patchPixels;
    if (varSq < _minPatchStd * _minPatchStd * _patchPixels) return -1.0;
    return dot / math.sqrt(varSq);
  }
}
