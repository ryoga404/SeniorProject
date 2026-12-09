import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'ar_homography.dart';
import 'ar_pyramid.dart';
import 'ar_spatial.dart';

/// 平面トラッキングの状態（視点追従フォールバックは持たない）。
enum ArTrackingState { scanning, locked, lost }

/// カメラ映像の縮小グレースケールフレームと撮影時の姿勢（任意）。
class ArFrameSample {
  const ArFrameSample({
    required this.width,
    required this.height,
    required this.luma,
    this.pose,
  });

  final int width;
  final int height;
  final Uint8List luma;
  final ArPose? pose;
}

/// 事前スキャンの進行状況。
class ArScanStatus {
  const ArScanStatus({
    required this.progress,
    required this.featureCount,
    required this.quadrantCounts,
    required this.previewFeatureNorms,
    required this.needsTextureHint,
    required this.isComplete,
  });

  final double progress;
  final int featureCount;
  final List<int> quadrantCounts;
  final List<Offset> previewFeatureNorms;
  final bool needsTextureHint;
  final bool isComplete;
}

/// フレーム追跡結果。
class ArTrackUpdate {
  const ArTrackUpdate({
    required this.state,
    required this.homography,
    required this.inlierCount,
    required this.calibratedFocalScale,
    required this.sampleSize,
  });

  final ArTrackingState state;
  final ArHomography? homography;
  final int inlierCount;
  final double calibratedFocalScale;
  final Size sampleSize;
}

class _RefPatch {
  const _RefPatch({
    required this.keypoint,
    required this.zeroMean,
    required this.norm,
  });

  final ArKeypoint keypoint;
  final Float32List zeroMean;
  final double norm;
}

class _AuxKeyframe {
  const _AuxKeyframe({
    required this.descriptors,
    required this.refToAux,
  });

  final List<ArBinaryDescriptor> descriptors;
  final ArHomography refToAux;
}

/// 高速・高安定 4 段階 VIO 平面トラッカー（iPhone Safari JS 最適化版）。
///
/// 1. コントラスト適応型 Shi-Tomasi 事前スキャン＋基準キーフレーム R0 登録
/// 2. IMU 事前予測付き 2 階層ピラミッド 5×5 インライン KLT＋FB 誤差チェック
/// 3. 局所アフィン変形 R0 直接照合＋4-DOF 相似変換ベース（条件付き 8-DOF）でゼロドリフト＆暴走防止
/// 4. L1 ピラミッド rBRIEF 記述子＋RANSAC による低負荷自動再検出
class ArSurfaceTracker {
  static const int _patchHalf = 2; // 5×5 パッチ
  static const int _patchSide = _patchHalf * 2 + 1;
  static const int _patchPixels = _patchSide * _patchSide; // 25
  static const int _maxLostToleranceFrames = 6; // タップ振動・瞬間ブレ耐性（約 200ms）

  ArTrackingState state = ArTrackingState.scanning;
  double calibratedFocalScale = 0.80;

  ArImagePyramid? _refPyramid;
  Size _refSize = const Size(108, 144);
  final List<_RefPatch> _refPatches = [];
  List<ArBinaryDescriptor> _refDescriptors = const [];
  final List<_AuxKeyframe> _auxKeyframes = [];

  ArImagePyramid? _prevPyramid;
  ArPose? _prevPose;
  ArHomography _currentH = ArHomography.identity();
  final ArCornerStabilizer _stabilizer = ArCornerStabilizer();

  // 作業用再利用バッファ（GC 負荷削減）
  final Float64List _srcBuf = Float64List(_patchPixels);
  final Float64List _dstBuf = Float64List(_patchPixels);
  final Float64List _gxBuf = Float64List(_patchPixels);
  final Float64List _gyBuf = Float64List(_patchPixels);

  int _scanFrames = 0;
  int _stableGoodFrames = 0;
  final List<double> _focalSamples = [];
  int _lostFrames = 0;
  int _lastRelocMs = 0;

  bool get hasReference => _refPyramid != null;
  Size get referenceSize => _refSize;
  ArHomography get currentHomography => _currentH;

  void reset() {
    state = ArTrackingState.scanning;
    calibratedFocalScale = 0.80;
    _refPyramid = null;
    _refPatches.clear();
    _refDescriptors = const [];
    _auxKeyframes.clear();
    _prevPyramid = null;
    _prevPose = null;
    _currentH = ArHomography.identity();
    _stabilizer.reset();
    _scanFrames = 0;
    _stableGoodFrames = 0;
    _focalSamples.clear();
    _lostFrames = 0;
    _lastRelocMs = 0;
  }

  /// Stage 1: 実機の机でも高速にロックできる適応型事前スキャン。
  ArScanStatus processScanFrame(ArFrameSample frame) {
    _scanFrames++;
    final sampleSize = Size(frame.width.toDouble(), frame.height.toDouble());
    final pyr = ArImagePyramid.build(frame.luma, frame.width, frame.height);
    final detected = detectBalancedCorners(pyr.levels[0]);

    final previewNorms = [
      for (final kp in detected.keypoints)
        Offset(kp.x / frame.width, kp.y / frame.height),
    ];

    if (_prevPyramid != null &&
        _prevPose != null &&
        frame.pose != null &&
        _prevPyramid!.width == frame.width &&
        _prevPyramid!.height == frame.height) {
      _tryCalibrateFocal(
        prevPyr: _prevPyramid!,
        currPyr: pyr,
        prevPose: _prevPose!,
        currPose: frame.pose!,
        keypoints: detected.keypoints,
      );
    }

    final coveredQuadrants = detected.quadrantCounts
        .where((c) => c >= 3)
        .length;
    final goodFrame =
        detected.keypoints.length >= 14 &&
        coveredQuadrants >= 2 &&
        detected.sharpness >= 12.0;

    if (goodFrame) {
      _stableGoodFrames++;
    } else {
      _stableGoodFrames = math.max(0, _stableGoodFrames - 1);
    }

    _prevPyramid = pyr;
    _prevPose = frame.pose;

    final countFactor = (detected.keypoints.length / 18.0).clamp(0.0, 1.0);
    final quadFactor = (coveredQuadrants / 3.0).clamp(0.0, 1.0);
    final stableFactor = (_stableGoodFrames / 2.0).clamp(0.0, 1.0);
    final progress =
        countFactor * 0.35 + quadFactor * 0.30 + stableFactor * 0.35;

    final isComplete = _stableGoodFrames >= 2;
    if (isComplete) {
      _lockReferenceKeyframe(pyr, detected.keypoints, sampleSize, frame.pose);
    }

    return ArScanStatus(
      progress: isComplete ? 1.0 : progress.clamp(0.0, 0.98),
      featureCount: detected.keypoints.length,
      quadrantCounts: detected.quadrantCounts,
      previewFeatureNorms: previewNorms,
      needsTextureHint: _scanFrames >= 10 && detected.keypoints.length < 12,
      isComplete: isComplete,
    );
  }

  void _lockReferenceKeyframe(
    ArImagePyramid pyr,
    List<ArKeypoint> keypoints,
    Size sampleSize,
    ArPose? pose,
  ) {
    _refPyramid = pyr;
    _refSize = sampleSize;
    _refPatches
      ..clear()
      ..addAll(_extractRefPatches(pyr.levels[0], keypoints));
    _refDescriptors = extractDescriptors(pyr, keypoints);
    _auxKeyframes.clear();
    _prevPyramid = pyr;
    _prevPose = pose;
    _currentH = ArHomography.identity();
    _stabilizer.reset();
    _lostFrames = 0;
    state = ArTrackingState.locked;
  }

  /// Stage 2 + 3 + 4: 毎フレームの軽量平面追跡およびロスト時の自動再検出。
  ArTrackUpdate processTrackFrame(
    ArFrameSample frame, {
    double dtSeconds = 1.0 / 30.0,
    int? nowMs,
  }) {
    final sampleSize = Size(frame.width.toDouble(), frame.height.toDouble());
    if (_refPyramid == null ||
        frame.width != _refPyramid!.width ||
        frame.height != _refPyramid!.height) {
      return ArTrackUpdate(
        state: state,
        homography: null,
        inlierCount: 0,
        calibratedFocalScale: calibratedFocalScale,
        sampleSize: sampleSize,
      );
    }

    final currPyr = ArImagePyramid.build(frame.luma, frame.width, frame.height);
    final currentMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    // Stage 4: ロスト時は 120ms 間隔で L1 rBRIEF 再検出を実行（UI スパイク防止）
    if (state == ArTrackingState.lost) {
      if (_lastRelocMs > 0 && (currentMs - _lastRelocMs) < 120) {
        _prevPyramid = currPyr;
        _prevPose = frame.pose;
        return ArTrackUpdate(
          state: ArTrackingState.lost,
          homography: null,
          inlierCount: 0,
          calibratedFocalScale: calibratedFocalScale,
          sampleSize: sampleSize,
        );
      }
      _lastRelocMs = currentMs;

      final recovered = _tryRelocalize(currPyr, sampleSize);
      if (recovered != null) {
        final refined = _refineAgainstReference(
          hPred: recovered,
          currLevel: currPyr.levels[0],
          sampleSize: sampleSize,
        );
        final finalH = refined?.homography ?? recovered;
        final inliers = refined?.inliers.length ?? 6;
        _stabilizer.reset();
        _currentH = finalH;
        final displayH = _stabilizer.filter(finalH, sampleSize, dtSeconds);
        _prevPyramid = currPyr;
        _prevPose = frame.pose;
        _lostFrames = 0;
        _lastRelocMs = 0;
        state = ArTrackingState.locked;
        return ArTrackUpdate(
          state: ArTrackingState.locked,
          homography: displayH,
          inlierCount: inliers,
          calibratedFocalScale: calibratedFocalScale,
          sampleSize: sampleSize,
        );
      }
      _prevPyramid = currPyr;
      _prevPose = frame.pose;
      return ArTrackUpdate(
        state: ArTrackingState.lost,
        homography: null,
        inlierCount: 0,
        calibratedFocalScale: calibratedFocalScale,
        sampleSize: sampleSize,
      );
    }

    // Stage 2: IMU 事前予測付き 2 階層 5×5 KLT（Similarity RANSAC で暴走防止）
    final hRot = (frame.pose != null && _prevPose != null)
        ? rotationHomographyFromPoses(
            fromPose: _prevPose!,
            toPose: frame.pose!,
            frameSize: sampleSize,
            focalScale: calibratedFocalScale,
          )
        : ArHomography.identity();

    var hPred = hRot.multiply(_currentH);
    ArHomography? kltComposed;
    if (_prevPyramid != null) {
      final incH = _trackIncrementalKlt(
        prevPyr: _prevPyramid!,
        currPyr: currPyr,
        hRot: hRot,
        sampleSize: sampleSize,
        prevPose: _prevPose,
        currPose: frame.pose,
      );
      if (incH != null) {
        final composed = incH.multiply(_currentH);
        if (composed.isPhysicallyValid(sampleSize)) {
          hPred = composed;
          kltComposed = composed;
        }
      }
    }

    // Stage 3: 基準キーフレーム R0 へ局所アフィン変形で直接照合（ゼロドリフト）
    final refined = _refineAgainstReference(
      hPred: hPred,
      currLevel: currPyr.levels[0],
      sampleSize: sampleSize,
    );

    _prevPyramid = currPyr;
    _prevPose = frame.pose;

    if (refined != null) {
      _currentH = refined.homography;
      final displayH = _stabilizer.filter(
        refined.homography,
        sampleSize,
        dtSeconds,
      );
      _lostFrames = 0;
      _maybeAddAuxKeyframe(
        currPyr,
        _currentH,
        refined.inliers.length,
        sampleSize,
      );

      return ArTrackUpdate(
        state: ArTrackingState.locked,
        homography: displayH,
        inlierCount: refined.inliers.length,
        calibratedFocalScale: calibratedFocalScale,
        sampleSize: sampleSize,
      );
    }

    // タップ振動などの瞬間ブレ（最大 6 フレーム ≈ 200ms）は KLT 結果か直前ロックで粘り、
    // 超過したら確実に lost へ遷移（視点追従モードには落とさない）
    _lostFrames++;
    if (_lostFrames >= _maxLostToleranceFrames) {
      state = ArTrackingState.lost;
      _lastRelocMs = 0;
      _stabilizer.reset();
      return ArTrackUpdate(
        state: ArTrackingState.lost,
        homography: null,
        inlierCount: 0,
        calibratedFocalScale: calibratedFocalScale,
        sampleSize: sampleSize,
      );
    }

    if (kltComposed != null) {
      _currentH = kltComposed;
    }
    return ArTrackUpdate(
      state: ArTrackingState.locked,
      homography: _stabilizer.filter(_currentH, sampleSize, dtSeconds),
      inlierCount: 0,
      calibratedFocalScale: calibratedFocalScale,
      sampleSize: sampleSize,
    );
  }

  ArHomography? _trackIncrementalKlt({
    required ArImagePyramid prevPyr,
    required ArImagePyramid currPyr,
    required ArHomography hRot,
    required Size sampleSize,
    required ArPose? prevPose,
    required ArPose? currPose,
  }) {
    final prevPts = <Offset>[];
    final currPts = <Offset>[];
    const margin = 6.0;
    final w = sampleSize.width;
    final h = sampleSize.height;

    for (final rp in _refPatches) {
      final ptPrev = _currentH.project(Offset(rp.keypoint.x, rp.keypoint.y));
      if (ptPrev == null ||
          ptPrev.dx < margin ||
          ptPrev.dx >= w - margin ||
          ptPrev.dy < margin ||
          ptPrev.dy >= h - margin) {
        continue;
      }

      final guess = hRot.project(ptPrev) ?? ptPrev;
      final fwd = _kltPyramidTrack(prevPyr, currPyr, ptPrev, guess);
      if (fwd == null) continue;

      final bwd = _kltPyramidTrack(currPyr, prevPyr, fwd, ptPrev);
      if (bwd == null || (bwd - ptPrev).distance > 1.8) continue;

      prevPts.add(ptPrev);
      currPts.add(fwd);
    }

    if (prevPts.length < 6) return null;

    final est = estimateSimilarityRansac(
      src: prevPts,
      dst: currPts,
      frameSize: sampleSize,
      thresholdPx: 2.2,
      maxIterations: 60,
      minInliers: 6,
    );
    if (est == null) return null;

    if (prevPose != null && currPose != null) {
      final dot = prevPose.forward.dot(currPose.forward).clamp(-1.0, 1.0);
      final imuAngle = math.acos(dot);
      final center = Offset(w * 0.5, h * 0.5);
      final shifted = est.homography.project(center);
      if (imuAngle < 0.008 &&
          shifted != null &&
          (shifted - center).distance > 20.0) {
        return null;
      }
    }

    return est.homography;
  }

  /// インライン 2 階層 5×5 KLT（オブジェクト生成ゼロで iOS Safari JS を高速化）。
  Offset? _kltPyramidTrack(
    ArImagePyramid srcPyr,
    ArImagePyramid dstPyr,
    Offset srcPt,
    Offset initDstPt,
  ) {
    var gx = initDstPt.dx * 0.5;
    var gy = initDstPt.dy * 0.5;

    for (var lvl = 1; lvl >= 0; lvl--) {
      final sx = lvl == 1 ? srcPt.dx * 0.5 : srcPt.dx;
      final sy = lvl == 1 ? srcPt.dy * 0.5 : srcPt.dy;
      final srcLv = srcPyr.levels[lvl];
      final dstLv = dstPyr.levels[lvl];
      final sw = srcLv.width;
      final sh = srcLv.height;
      final dw = dstLv.width;
      final dh = dstLv.height;

      if (sx < _patchHalf + 1 ||
          sx >= sw - _patchHalf - 1 ||
          sy < _patchHalf + 1 ||
          sy >= sh - _patchHalf - 1) {
        return null;
      }

      var srcMean = 0.0;
      var k = 0;
      for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
        for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
          final v = srcLv.sampleBilinear(sx + dx, sy + dy);
          _srcBuf[k++] = v;
          srcMean += v;
        }
      }
      srcMean /= _patchPixels;
      for (var i = 0; i < _patchPixels; i++) {
        _srcBuf[i] -= srcMean;
      }

      final dstLuma = dstLv.luma;
      for (var iter = 0; iter < 4; iter++) {
        if (gx < _patchHalf + 1 ||
            gx >= dw - _patchHalf - 1 ||
            gy < _patchHalf + 1 ||
            gy >= dh - _patchHalf - 1) {
          return null;
        }

        var dstMean = 0.0;
        var idx = 0;
        for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
          final py = gy + dy;
          final y0 = py.toInt();
          final fy = py - y0;
          final row0 = y0 * dw;
          final row1 = row0 + dw;
          for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
            final px = gx + dx;
            final x0 = px.toInt();
            final fx = px - x0;

            final i00 = dstLuma[row0 + x0];
            final i10 = dstLuma[row0 + x0 + 1];
            final i01 = dstLuma[row1 + x0];
            final i11 = dstLuma[row1 + x0 + 1];

            final top = i00 + (i10 - i00) * fx;
            final bot = i01 + (i11 - i01) * fx;
            final v = top + (bot - top) * fy;
            // 双線形補間の解析勾配（余分な周辺サンプリング不要！）
            final gradX = (i10 - i00) * (1.0 - fy) + (i11 - i01) * fy;
            final gradY = (i01 - i00) * (1.0 - fx) + (i11 - i10) * fx;

            _dstBuf[idx] = v;
            _gxBuf[idx] = gradX;
            _gyBuf[idx] = gradY;
            dstMean += v;
            idx++;
          }
        }
        dstMean /= _patchPixels;

        var gxx = 0.0;
        var gxy = 0.0;
        var gyy = 0.0;
        var bx = 0.0;
        var by = 0.0;
        for (var i = 0; i < _patchPixels; i++) {
          final err = _srcBuf[i] - (_dstBuf[i] - dstMean);
          final ix = _gxBuf[i];
          final iy = _gyBuf[i];
          gxx += ix * ix;
          gxy += ix * iy;
          gyy += iy * iy;
          bx += ix * err;
          by += iy * err;
        }

        final det = gxx * gyy - gxy * gxy;
        if (det.abs() < 1e-3) break;
        final du = ((gyy * bx - gxy * by) / det).clamp(-2.5, 2.5);
        final dv = ((-gxy * bx + gxx * by) / det).clamp(-2.5, 2.5);
        gx += du;
        gy += dv;
        if (du * du + dv * dv < 1e-4) break;
      }

      if (lvl == 1) {
        gx *= 2.0;
        gy *= 2.0;
      }
    }

    if (gx < _patchHalf ||
        gx >= dstPyr.width - _patchHalf ||
        gy < _patchHalf ||
        gy >= dstPyr.height - _patchHalf) {
      return null;
    }
    return Offset(gx, gy);
  }

  /// Stage 3: 基準キーフレーム R0 への 5×5 アフィン変形直接照合＋Similarity ベース推定。
  ({ArHomography homography, List<int> inliers})? _refineAgainstReference({
    required ArHomography hPred,
    required ArImageLevel currLevel,
    required Size sampleSize,
  }) {
    final srcPts = <Offset>[];
    final dstPts = <Offset>[];
    final w = currLevel.width;
    final h = currLevel.height;
    final luma = currLevel.luma;
    const border = 5.0;

    for (final rp in _refPatches) {
      final refPt = Offset(rp.keypoint.x, rp.keypoint.y);
      if (hPred.homogeneousW(refPt) <= 0.12) continue;
      final pred = hPred.project(refPt);
      if (pred == null ||
          pred.dx < border ||
          pred.dx >= w - border ||
          pred.dy < border ||
          pred.dy >= h - border) {
        continue;
      }

      final jac = hPred.localJacobian(refPt, 1.0);
      final j00 = jac.axisU.dx;
      final j10 = jac.axisU.dy;
      final j01 = jac.axisV.dx;
      final j11 = jac.axisV.dy;

      var cx = pred.dx;
      var cy = pred.dy;
      var outOfBounds = false;

      for (var iter = 0; iter < 4; iter++) {
        var liveMean = 0.0;
        var k = 0;
        for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
          for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
            final lx = cx + j00 * dx + j01 * dy;
            final ly = cy + j10 * dx + j11 * dy;
            if (lx < 1 || lx >= w - 2 || ly < 1 || ly >= h - 2) {
              outOfBounds = true;
              break;
            }
            final x0 = lx.toInt();
            final y0 = ly.toInt();
            final fx = lx - x0;
            final fy = ly - y0;
            final r0 = y0 * w + x0;
            final r1 = r0 + w;

            final i00 = luma[r0];
            final i10 = luma[r0 + 1];
            final i01 = luma[r1];
            final i11 = luma[r1 + 1];

            final top = i00 + (i10 - i00) * fx;
            final bot = i01 + (i11 - i01) * fx;
            _dstBuf[k] = top + (bot - top) * fy;
            _gxBuf[k] = (i10 - i00) * (1.0 - fy) + (i11 - i01) * fy;
            _gyBuf[k] = (i01 - i00) * (1.0 - fx) + (i11 - i10) * fx;
            liveMean += _dstBuf[k];
            k++;
          }
          if (outOfBounds) break;
        }
        if (outOfBounds) break;

        liveMean /= _patchPixels;
        var gxx = 0.0;
        var gxy = 0.0;
        var gyy = 0.0;
        var bx = 0.0;
        var by = 0.0;
        for (var i = 0; i < _patchPixels; i++) {
          final err = rp.zeroMean[i] - (_dstBuf[i] - liveMean);
          final ix = _gxBuf[i];
          final iy = _gyBuf[i];
          gxx += ix * ix;
          gxy += ix * iy;
          gyy += iy * iy;
          bx += ix * err;
          by += iy * err;
        }
        final det = gxx * gyy - gxy * gxy;
        if (det.abs() < 1e-3) break;
        final du = ((gyy * bx - gxy * by) / det).clamp(-2.5, 2.5);
        final dv = ((-gxy * bx + gxx * by) / det).clamp(-2.5, 2.5);
        cx += du;
        cy += dv;
        if (du * du + dv * dv < 1e-4) break;
      }

      if (outOfBounds) continue;
      if (Offset(cx - pred.dx, cy - pred.dy).distance > 7.5) continue;

      var liveMean = 0.0;
      var k = 0;
      for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
        for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
          final lx = cx + j00 * dx + j01 * dy;
          final ly = cy + j10 * dx + j11 * dy;
          if (lx < 1 || lx >= w - 2 || ly < 1 || ly >= h - 2) {
            outOfBounds = true;
            break;
          }
          final v = currLevel.sampleBilinear(lx, ly);
          _dstBuf[k++] = v;
          liveMean += v;
        }
        if (outOfBounds) break;
      }
      if (outOfBounds) continue;
      liveMean /= _patchPixels;

      var dot = 0.0;
      var liveNormSq = 0.0;
      for (var i = 0; i < _patchPixels; i++) {
        final lv = _dstBuf[i] - liveMean;
        dot += rp.zeroMean[i] * lv;
        liveNormSq += lv * lv;
      }
      if (liveNormSq < 1e-3) continue;
      final zncc = dot / (rp.norm * math.sqrt(liveNormSq));
      if (zncc < 0.58) continue;

      srcPts.add(refPt);
      dstPts.add(Offset(cx, cy));
    }

    if (srcPts.length < 6) return null;

    return estimateRobustPlanarTransform(
      src: srcPts,
      dst: dstPts,
      frameSize: sampleSize,
      thresholdPx: 2.0,
      minInliers: 6,
    );
  }

  /// Stage 4: L1 rBRIEF 記述子照合＋Similarity RANSAC で R0（または補助 KF）から復元。
  ArHomography? _tryRelocalize(ArImagePyramid currPyr, Size sampleSize) {
    final det = detectBalancedCorners(
      currPyr.levels[0],
      maxPerQuadrant: 10,
      minSpacing: 7,
    );
    if (det.keypoints.length < 6) return null;
    final liveDesc = extractDescriptors(currPyr, det.keypoints);
    if (liveDesc.length < 6) return null;

    final direct = _matchAndSolve(
      refDesc: _refDescriptors,
      liveDesc: liveDesc,
      refToSource: ArHomography.identity(),
      sampleSize: sampleSize,
    );
    if (direct != null) return direct;

    for (final aux in _auxKeyframes) {
      final viaAux = _matchAndSolve(
        refDesc: aux.descriptors,
        liveDesc: liveDesc,
        refToSource: aux.refToAux,
        sampleSize: sampleSize,
      );
      if (viaAux != null) return viaAux;
    }
    return null;
  }

  ArHomography? _matchAndSolve({
    required List<ArBinaryDescriptor> refDesc,
    required List<ArBinaryDescriptor> liveDesc,
    required ArHomography refToSource,
    required Size sampleSize,
  }) {
    final matches = matchDescriptors(refDesc, liveDesc);
    if (matches.length < 6) return null;

    final src = [
      for (final m in matches)
        Offset(refDesc[m.refIdx].keypoint.x, refDesc[m.refIdx].keypoint.y),
    ];
    final dst = [
      for (final m in matches)
        Offset(liveDesc[m.liveIdx].keypoint.x, liveDesc[m.liveIdx].keypoint.y),
    ];

    final est = estimateSimilarityRansac(
      src: src,
      dst: dst,
      frameSize: sampleSize,
      thresholdPx: 3.5,
      maxIterations: 90,
      minInliers: 6,
    );
    if (est == null) return null;

    final hRefToLive = est.homography.multiply(refToSource);
    return hRefToLive.isPhysicallyValid(sampleSize) ? hRefToLive : null;
  }

  void _maybeAddAuxKeyframe(
    ArImagePyramid currPyr,
    ArHomography refToCurr,
    int inliers,
    Size sampleSize,
  ) {
    if (_auxKeyframes.length >= 3 || inliers < 14) return;
    final center = Offset(sampleSize.width * 0.5, sampleSize.height * 0.5);
    final projCenter = refToCurr.project(center);
    if (projCenter == null) return;
    if ((projCenter - center).distance < sampleSize.width * 0.12) return;

    for (final aux in _auxKeyframes) {
      final auxC = aux.refToAux.project(center);
      if (auxC != null &&
          (auxC - projCenter).distance < sampleSize.width * 0.1) {
        return;
      }
    }

    final det = detectBalancedCorners(currPyr.levels[0]);
    if (det.keypoints.length < 14) return;
    final desc = extractDescriptors(currPyr, det.keypoints);
    if (desc.length < 12) return;
    _auxKeyframes.add(_AuxKeyframe(descriptors: desc, refToAux: refToCurr));
  }

  void _tryCalibrateFocal({
    required ArImagePyramid prevPyr,
    required ArImagePyramid currPyr,
    required ArPose prevPose,
    required ArPose currPose,
    required List<ArKeypoint> keypoints,
  }) {
    final dYaw = currPose.forward.dot(prevPose.right);
    final dPitch = currPose.forward.dot(prevPose.up);
    final rotMag = math.sqrt(dYaw * dYaw + dPitch * dPitch);
    if (rotMag < 0.015 || rotMag > 0.22) return;

    final dxs = <double>[];
    final dys = <double>[];
    final count = math.min(keypoints.length, 14);
    for (var i = 0; i < count; i++) {
      final pt = Offset(keypoints[i].x, keypoints[i].y);
      final fwd = _kltPyramidTrack(prevPyr, currPyr, pt, pt);
      if (fwd == null) continue;
      final bwd = _kltPyramidTrack(currPyr, prevPyr, fwd, pt);
      if (bwd == null || (bwd - pt).distance > 1.2) continue;
      dxs.add(fwd.dx - pt.dx);
      dys.add(fwd.dy - pt.dy);
    }
    if (dxs.length < 5) return;
    dxs.sort();
    dys.sort();
    final du = dxs[dxs.length ~/ 2];
    final dv = dys[dys.length ~/ 2];

    final ex = -dYaw;
    final ey = dPitch;
    final fPx = (du * ex + dv * ey) / (rotMag * rotMag);
    final fScale = fPx / math.max(currPyr.width, currPyr.height);
    if (fScale < 0.55 || fScale > 1.35) return;

    _focalSamples.add(fScale);
    final sorted = List<double>.from(_focalSamples)..sort();
    calibratedFocalScale = sorted[sorted.length ~/ 2];
  }

  List<_RefPatch> _extractRefPatches(
    ArImageLevel level,
    List<ArKeypoint> keypoints,
  ) {
    final out = <_RefPatch>[];
    for (final kp in keypoints) {
      if (kp.x < _patchHalf + 2 ||
          kp.x >= level.width - _patchHalf - 2 ||
          kp.y < _patchHalf + 2 ||
          kp.y >= level.height - _patchHalf - 2) {
        continue;
      }
      final vals = Float32List(_patchPixels);
      var mean = 0.0;
      var k = 0;
      for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
        for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
          final v = level.sampleBilinear(kp.x + dx, kp.y + dy);
          vals[k++] = v;
          mean += v;
        }
      }
      mean /= _patchPixels;
      var normSq = 0.0;
      for (var i = 0; i < _patchPixels; i++) {
        vals[i] -= mean;
        normSq += vals[i] * vals[i];
      }
      if (normSq < 25.0 * _patchPixels) continue;
      out.add(_RefPatch(keypoint: kp, zeroMean: vals, norm: math.sqrt(normSq)));
    }
    return out;
  }
}
