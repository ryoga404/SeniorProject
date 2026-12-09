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

  /// 基準キーフレーム R0 → この補助キーフレームへのホモグラフィ。
  final ArHomography refToAux;
}

/// 4 段階ビジュアル慣性（VIO）平面ホモグラフィトラッカー。
///
/// 1. 4 象限 Shi-Tomasi 事前スキャン＋基準キーフレーム R0 登録
/// 2. IMU 事前予測付き 3 階層ピラミッド KLT＋Forward-Backward 誤差チェック
/// 3. 局所ヤコビアンによるアフィン変形 R0 直接照合（ゼロドリフト核）
/// 4. rBRIEF 記述子＋RANSAC による自動再検出
class ArSurfaceTracker {
  static const int _patchHalf = 3; // 7×7 パッチ
  static const int _patchSide = _patchHalf * 2 + 1;
  static const int _patchPixels = _patchSide * _patchSide; // 49

  ArTrackingState state = ArTrackingState.scanning;
  double calibratedFocalScale = 0.80;

  ArImagePyramid? _refPyramid;
  Size _refSize = const Size(160, 214);
  final List<_RefPatch> _refPatches = [];
  List<ArBinaryDescriptor> _refDescriptors = const [];
  final List<_AuxKeyframe> _auxKeyframes = [];

  ArImagePyramid? _prevPyramid;
  ArPose? _prevPose;
  ArHomography _currentH = ArHomography.identity();
  final ArCornerStabilizer _stabilizer = ArCornerStabilizer();

  // スキャン中の状態
  int _scanFrames = 0;
  int _stableGoodFrames = 0;
  final List<double> _focalSamples = [];
  int _lostFrames = 0;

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
  }

  /// Stage 1: 4 象限バランス＆鮮明度を満たす基準キーフレーム R0 を構築する。
  ArScanStatus processScanFrame(ArFrameSample frame) {
    _scanFrames++;
    final sampleSize = Size(frame.width.toDouble(), frame.height.toDouble());
    final pyr = ArImagePyramid.build(frame.luma, frame.width, frame.height);
    final detected = detectBalancedCorners(pyr.levels[0]);

    final previewNorms = [
      for (final kp in detected.keypoints)
        Offset(kp.x / frame.width, kp.y / frame.height),
    ];

    // センサー併用時はスキャン中のわずかな回転から実画角を自動校正する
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
        .where((c) => c >= 5)
        .length;
    final goodFrame =
        detected.keypoints.length >= 24 &&
        coveredQuadrants >= 3 &&
        detected.sharpness >= 36.0;

    if (goodFrame) {
      _stableGoodFrames++;
    } else {
      _stableGoodFrames = math.max(0, _stableGoodFrames - 1);
    }

    _prevPyramid = pyr;
    _prevPose = frame.pose;

    final countFactor = (detected.keypoints.length / 28.0).clamp(0.0, 1.0);
    final quadFactor = (coveredQuadrants / 4.0).clamp(0.0, 1.0);
    final stableFactor = (_stableGoodFrames / 3.0).clamp(0.0, 1.0);
    final progress =
        countFactor * 0.35 + quadFactor * 0.35 + stableFactor * 0.30;

    final isComplete = _stableGoodFrames >= 3;
    if (isComplete) {
      _lockReferenceKeyframe(pyr, detected.keypoints, sampleSize, frame.pose);
    }

    return ArScanStatus(
      progress: isComplete ? 1.0 : progress.clamp(0.0, 0.98),
      featureCount: detected.keypoints.length,
      quadrantCounts: detected.quadrantCounts,
      previewFeatureNorms: previewNorms,
      needsTextureHint: _scanFrames >= 10 && detected.keypoints.length < 18,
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
    _refDescriptors = extractDescriptors(pyr.levels[0], keypoints);
    _auxKeyframes.clear();
    _prevPyramid = pyr;
    _prevPose = pose;
    _currentH = ArHomography.identity();
    _stabilizer.reset();
    _lostFrames = 0;
    state = ArTrackingState.locked;
  }

  /// Stage 2 + 3 + 4: 毎フレームのホモグラフィ追跡およびロスト時の自動再検出。
  ArTrackUpdate processTrackFrame(
    ArFrameSample frame, {
    double dtSeconds = 1.0 / 30.0,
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

    // Stage 4: ロスト時は rBRIEF + RANSAC で基準キーフレームから直接再検出
    if (state == ArTrackingState.lost) {
      final recovered = _tryRelocalize(currPyr, sampleSize);
      if (recovered != null) {
        final refined = _refineAgainstReference(
          hPred: recovered,
          currLevel: currPyr.levels[0],
          sampleSize: sampleSize,
        );
        final finalH = refined?.homography ?? recovered;
        final inliers = refined?.inliers.length ?? 10;
        _stabilizer.reset();
        _currentH = finalH;
        final displayH = _stabilizer.filter(finalH, sampleSize, dtSeconds);
        _prevPyramid = currPyr;
        _prevPose = frame.pose;
        _lostFrames = 0;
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

    // Stage 2: IMU 事前予測付き 3 階層ピラミッド KLT + FB 誤差チェック
    final hRot = (frame.pose != null && _prevPose != null)
        ? rotationHomographyFromPoses(
            fromPose: _prevPose!,
            toPose: frame.pose!,
            frameSize: sampleSize,
            focalScale: calibratedFocalScale,
          )
        : ArHomography.identity();

    var hPred = hRot.multiply(_currentH);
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
        }
      }
    }

    // Stage 3: 基準キーフレーム R0 へ局所アフィン変形で直接照合（ゼロドリフト核）
    var refined = _refineAgainstReference(
      hPred: hPred,
      currLevel: currPyr.levels[0],
      sampleSize: sampleSize,
    );

    // 急激な移動で hPred が外れた場合は rBRIEF でその場リカバリを試行
    if (refined == null) {
      final recovered = _tryRelocalize(currPyr, sampleSize);
      if (recovered != null) {
        refined = _refineAgainstReference(
          hPred: recovered,
          currLevel: currPyr.levels[0],
          sampleSize: sampleSize,
        );
      }
    }

    _prevPyramid = currPyr;
    _prevPose = frame.pose;

    if (refined != null) {
      // 内部状態 _currentH には遅延ゼロの厳密解を保持し、表示出力のみ 1-Euro で平滑化する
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

    _lostFrames++;
    if (_lostFrames >= 2) {
      state = ArTrackingState.lost;
      _stabilizer.reset();
      return ArTrackUpdate(
        state: ArTrackingState.lost,
        homography: null,
        inlierCount: 0,
        calibratedFocalScale: calibratedFocalScale,
        sampleSize: sampleSize,
      );
    }

    // 1 フレームの瞬間ブレだけ直前のロックを維持（2 フレーム連続で即 lost）
    return ArTrackUpdate(
      state: ArTrackingState.locked,
      homography: _currentH,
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
    const margin = 8.0;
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

      // Forward-Backward チェックで遮蔽・誤追従を除外
      final bwd = _kltPyramidTrack(currPyr, prevPyr, fwd, ptPrev);
      if (bwd == null || (bwd - ptPrev).distance > 0.85) continue;

      prevPts.add(ptPrev);
      currPts.add(fwd);
    }

    if (prevPts.length < 8) return null;

    final est = estimateHomographyRansac(
      src: prevPts,
      dst: currPts,
      frameSize: sampleSize,
      thresholdPx: 1.8,
      maxIterations: 90,
      minInliers: 8,
    );
    if (est == null) return null;

    // IMU 整合性ガード：端末が静止中なのに盤面中心が不自然に大きく跳んだら棄却
    if (prevPose != null && currPose != null) {
      final dot = prevPose.forward.dot(currPose.forward).clamp(-1.0, 1.0);
      final imuAngle = math.acos(dot);
      final center = Offset(w * 0.5, h * 0.5);
      final shifted = est.homography.project(center);
      if (imuAngle < 0.008 &&
          shifted != null &&
          (shifted - center).distance > 22.0) {
        return null;
      }
    }

    return est.homography;
  }

  Offset? _kltPyramidTrack(
    ArImagePyramid srcPyr,
    ArImagePyramid dstPyr,
    Offset srcPt,
    Offset initDstPt,
  ) {
    var gx = initDstPt.dx / 4.0;
    var gy = initDstPt.dy / 4.0;

    for (var lvl = 2; lvl >= 0; lvl--) {
      final scale = 1 << lvl;
      final sx = srcPt.dx / scale;
      final sy = srcPt.dy / scale;
      final srcLv = srcPyr.levels[lvl];
      final dstLv = dstPyr.levels[lvl];

      if (sx < _patchHalf + 1 ||
          sx >= srcLv.width - _patchHalf - 1 ||
          sy < _patchHalf + 1 ||
          sy >= srcLv.height - _patchHalf - 1) {
        return null;
      }

      // ソースパッチの平均除去（明度変化耐性）
      final srcPatch = Float64List(_patchPixels);
      var srcMean = 0.0;
      var k = 0;
      for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
        for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
          final v = srcLv.sampleBilinear(sx + dx, sy + dy);
          srcPatch[k++] = v;
          srcMean += v;
        }
      }
      srcMean /= _patchPixels;
      for (var i = 0; i < _patchPixels; i++) {
        srcPatch[i] -= srcMean;
      }

      for (var iter = 0; iter < 5; iter++) {
        if (gx < _patchHalf + 1 ||
            gx >= dstLv.width - _patchHalf - 1 ||
            gy < _patchHalf + 1 ||
            gy >= dstLv.height - _patchHalf - 1) {
          return null;
        }

        final dstPatch = Float64List(_patchPixels);
        final gxs = Float64List(_patchPixels);
        final gys = Float64List(_patchPixels);
        var dstMean = 0.0;
        var idx = 0;
        for (var dy = -_patchHalf; dy <= _patchHalf; dy++) {
          for (var dx = -_patchHalf; dx <= _patchHalf; dx++) {
            final px = gx + dx;
            final py = gy + dy;
            final v = dstLv.sampleBilinear(px, py);
            final g = dstLv.gradientAt(px, py);
            dstPatch[idx] = v;
            gxs[idx] = g.gx;
            gys[idx] = g.gy;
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
          final err = srcPatch[i] - (dstPatch[i] - dstMean);
          final ix = gxs[i];
          final iy = gys[i];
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

      if (lvl > 0) {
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

  /// Stage 3: 基準キーフレーム R0 の各特徴点パッチを H_pred の局所ヤコビアンで
  /// アフィン変形してライブ映像と直接照合し、絶対ホモグラフィ R0 → live を算出する。
  ({ArHomography homography, List<int> inliers})? _refineAgainstReference({
    required ArHomography hPred,
    required ArImageLevel currLevel,
    required Size sampleSize,
  }) {
    final srcPts = <Offset>[];
    final dstPts = <Offset>[];
    final w = currLevel.width.toDouble();
    final h = currLevel.height.toDouble();
    const border = 7.0;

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
      final liveVals = Float64List(_patchPixels);
      final gxs = Float64List(_patchPixels);
      final gys = Float64List(_patchPixels);

      var outOfBounds = false;
      for (var iter = 0; iter < 5; iter++) {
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
            final g = currLevel.gradientAt(lx, ly);
            liveVals[k] = v;
            gxs[k] = g.gx;
            gys[k] = g.gy;
            liveMean += v;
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
          final err = rp.zeroMean[i] - (liveVals[i] - liveMean);
          final ix = gxs[i];
          final iy = gys[i];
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
      final shift = Offset(cx - pred.dx, cy - pred.dy).distance;
      if (shift > 7.5) continue;

      // 最終位置での ZNCC 品質検証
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
          liveVals[k++] = v;
          liveMean += v;
        }
        if (outOfBounds) break;
      }
      if (outOfBounds) continue;
      liveMean /= _patchPixels;

      var dot = 0.0;
      var liveNormSq = 0.0;
      for (var i = 0; i < _patchPixels; i++) {
        final lv = liveVals[i] - liveMean;
        dot += rp.zeroMean[i] * lv;
        liveNormSq += lv * lv;
      }
      if (liveNormSq < 1e-3) continue;
      final zncc = dot / (rp.norm * math.sqrt(liveNormSq));
      if (zncc < 0.70) continue;

      srcPts.add(refPt);
      dstPts.add(Offset(cx, cy));
    }

    if (srcPts.length < 10) return null;

    return estimateHomographyRansac(
      src: srcPts,
      dst: dstPts,
      frameSize: sampleSize,
      thresholdPx: 1.6,
      maxIterations: 120,
      minInliers: 10,
    );
  }

  /// Stage 4: rBRIEF 記述子照合＋RANSAC により R0（または補助キーフレーム）から H を復元する。
  ArHomography? _tryRelocalize(ArImagePyramid currPyr, Size sampleSize) {
    final det = detectBalancedCorners(
      currPyr.levels[0],
      maxPerQuadrant: 16,
      minSpacing: 8,
    );
    if (det.keypoints.length < 10) return null;
    final liveDesc = extractDescriptors(currPyr.levels[0], det.keypoints);
    if (liveDesc.length < 10) return null;

    // まず基準キーフレーム R0 と照合
    final direct = _matchAndSolveHomography(
      refDesc: _refDescriptors,
      liveDesc: liveDesc,
      refToSource: ArHomography.identity(),
      sampleSize: sampleSize,
    );
    if (direct != null) return direct;

    // 補助キーフレーム群と照合して R0 → live を合成復元
    for (final aux in _auxKeyframes) {
      final viaAux = _matchAndSolveHomography(
        refDesc: aux.descriptors,
        liveDesc: liveDesc,
        refToSource: aux.refToAux,
        sampleSize: sampleSize,
      );
      if (viaAux != null) return viaAux;
    }
    return null;
  }

  ArHomography? _matchAndSolveHomography({
    required List<ArBinaryDescriptor> refDesc,
    required List<ArBinaryDescriptor> liveDesc,
    required ArHomography refToSource,
    required Size sampleSize,
  }) {
    final matches = matchDescriptors(refDesc, liveDesc);
    if (matches.length < 8) return null;

    final src = [
      for (final m in matches)
        Offset(refDesc[m.refIdx].keypoint.x, refDesc[m.refIdx].keypoint.y),
    ];
    final dst = [
      for (final m in matches)
        Offset(liveDesc[m.liveIdx].keypoint.x, liveDesc[m.liveIdx].keypoint.y),
    ];

    final est = estimateHomographyRansac(
      src: src,
      dst: dst,
      frameSize: sampleSize,
      thresholdPx: 3.5,
      maxIterations: 180,
      minInliers: 8,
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
    if (_auxKeyframes.length >= 2 || inliers < 22) return;
    final center = Offset(sampleSize.width * 0.5, sampleSize.height * 0.5);
    final projCenter = refToCurr.project(center);
    if (projCenter == null) return;
    if ((projCenter - center).distance < sampleSize.width * 0.12) return;

    for (final aux in _auxKeyframes) {
      final auxC = aux.refToAux.project(center);
      if (auxC != null && (auxC - projCenter).distance < sampleSize.width * 0.1) {
        return;
      }
    }

    final det = detectBalancedCorners(currPyr.levels[0]);
    if (det.keypoints.length < 18) return;
    final desc = extractDescriptors(currPyr.levels[0], det.keypoints);
    if (desc.length < 16) return;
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
    final count = math.min(keypoints.length, 16);
    for (var i = 0; i < count; i++) {
      final pt = Offset(keypoints[i].x, keypoints[i].y);
      final fwd = _kltPyramidTrack(prevPyr, currPyr, pt, pt);
      if (fwd == null) continue;
      final bwd = _kltPyramidTrack(currPyr, prevPyr, fwd, pt);
      if (bwd == null || (bwd - pt).distance > 0.7) continue;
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
      if (normSq < 64.0 * _patchPixels) continue;
      out.add(_RefPatch(keypoint: kp, zeroMean: vals, norm: math.sqrt(normSq)));
    }
    return out;
  }
}
