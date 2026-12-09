import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'ar_3d_scene_controller.dart';
import 'ar_camera_view.dart';
import 'ar_core.dart';
import 'ar_gate_env.dart';
import 'ar_homography.dart';
import 'ar_layer_painter.dart';
import 'ar_mr_session.dart';
import 'ar_sensor.dart';
import 'ar_spatial.dart';
import 'ar_tracker.dart';
import 'ar_xr_session.dart';

enum _ArEngine { detecting, webXr, webXrStereo, vioHomography }

enum _ArStage { awaitingStart, scanning, ready, running, finished }

/// 隠し機能として起動する AR / MR ビュー。
///
/// PICO 4 等の XR ヘッドセットではステレオ WebXR パススルー MR、
/// Android Chrome では OS 標準 ARCore（WebXR）、非対応ブラウザでは VIO 平面ホモグラフィを
/// 自動選択し、視点追従モードを持たず空間ロックのみで動作する。
class ArView extends StatefulWidget {
  const ArView({
    super.key,
    this.core,
    this.sensor,
    this.xrSession,
    this.mrSession,
    this.cameraViewOverride,
    this.initialHomographyForTest,
    this.initialSampleSizeForTest,
    this.onBindFrameSink,
  });

  final ArCore? core;
  final ArSensor? sensor;
  final ArXrSession? xrSession;
  final ArMrSession? mrSession;
  final Widget? cameraViewOverride;
  final ArHomography? initialHomographyForTest;
  final Size? initialSampleSizeForTest;
  final void Function(ArFrameCallback sendFrame)? onBindFrameSink;

  @override
  State<ArView> createState() => _ArViewState();
}

class _ArViewState extends State<ArView> with SingleTickerProviderStateMixin {
  late final ArCore _core;
  late final ArSensor _sensor;
  late final ArXrSession _xrSession;
  late final ArMrSession _mrSession;
  late final Ar3dSceneController _scene3d;
  late final ArSurfaceTracker _tracker;
  late final Ticker _ticker;

  _ArEngine _engine = _ArEngine.detecting;
  _ArStage _stage = _ArStage.awaitingStart;

  Duration? _lastTick;
  Size _viewport = const Size(400, 800);
  ArCameraStatus _cameraStatus = ArCameraStatus.loading;
  bool _busyStart = false;
  bool _trackingLost = false;
  String? _mrErrorMessage;

  // Engine A (WebXR ARCore) 状態
  ArXrFrameData? _xrFrame;
  bool _xrLocked = false;

  // Engine B (VIO 平面ホモグラフィ) 状態
  ArPose? _pose;
  ArPose? _lastLockedPose;
  int _lastVisualLockMs = 0;
  ArHomography? _lockedH;
  Size _sampleSize = const Size(108, 144);
  Offset _refBoardCenterNorm = const Offset(0.5, 0.54);
  int _inlierCount = 0;
  double _scanProgress = 0.0;
  int _scanFeatures = 0;
  List<Offset> _scanFeatureNorms = const [];
  bool _needsTextureHint = false;

  @override
  void initState() {
    super.initState();
    _core = widget.core ?? ArCore();
    _sensor = widget.sensor ?? createArSensor();
    _xrSession = widget.xrSession ?? createArXrSession();
    _xrSession.bindCore(_core);
    _mrSession = widget.mrSession ?? createArMrSession();
    _scene3d = Ar3dSceneController()
      ..setOnReadyChanged(() {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      });
    _tracker = ArSurfaceTracker();
    _ticker = createTicker(_onTick);

    if (widget.initialHomographyForTest != null) {
      _engine = _ArEngine.vioHomography;
      _stage = _ArStage.ready;
      _lockedH = widget.initialHomographyForTest;
      _sampleSize = widget.initialSampleSizeForTest ?? const Size(108, 144);
      _inlierCount = 16;
      _cameraStatus = ArCameraStatus.active;
    } else if (isXrHeadsetEnvironment()) {
      _engine = _ArEngine.webXrStereo;
    } else if (!_xrSession.hasNativeXrApi) {
      _engine = _ArEngine.vioHomography;
    } else {
      unawaited(_detectEngine());
    }

    widget.onBindFrameSink?.call(_onCameraFrame);
  }

  Future<void> _detectEngine() async {
    final xrOk = await _xrSession.isSupported();
    if (!mounted) return;
    setState(() {
      _engine = xrOk ? _ArEngine.webXr : _ArEngine.vioHomography;
    });
  }

  void _startVioScan() {
    _tracker.reset();
    if (mounted) {
      setState(() {
        _lockedH = null;
        _lastLockedPose = null;
        _trackingLost = false;
        _scanProgress = 0;
        _scanFeatures = 0;
        _scanFeatureNorms = const [];
        _needsTextureHint = false;
        _refBoardCenterNorm = const Offset(0.5, 0.54);
        _stage = _ArStage.scanning;
      });
    }
  }

  Future<void> _beginScan() async {
    if (_busyStart) return;

    // PICO 4 等の XR ヘッドセット: ユーザージェスチャー同期スタック内でステレオ MR を起動
    if (_engine == _ArEngine.webXrStereo) {
      setState(() {
        _busyStart = true;
        _mrErrorMessage = null;
      });
      try {
        final started = await _mrSession.start(
          core: _core,
          onEnded: _onMrSessionEnded,
        );
        if (!mounted) return;
        if (started) {
          setState(() => _stage = _ArStage.running);
        } else {
          setState(() {
            _mrErrorMessage =
                'WebXR MR セッションを開始できませんでした。\nPICO Browser でパススルー権限を許可して再試行してください。';
          });
        }
      } finally {
        if (mounted) {
          setState(() => _busyStart = false);
        }
      }
      return;
    }

    // iOS Safari 等、WebXR API 自体が存在しない環境では await を挟まず
    // タップの同期コールスタック内で即座にセンサー許可を要求する
    if (!_xrSession.hasNativeXrApi) {
      _engine = _ArEngine.vioHomography;
      if (!_sensor.isActive) {
        unawaited(_sensor.requestPermissionAndStart(_onPoseUpdate));
      }
      _startVioScan();
      return;
    }

    setState(() => _busyStart = true);

    try {
      if (_engine == _ArEngine.detecting) {
        final xrOk = await _xrSession.isSupported();
        _engine = xrOk ? _ArEngine.webXr : _ArEngine.vioHomography;
      }

      if (_engine == _ArEngine.webXr) {
        final started = await _xrSession.start(
          _onXrFrame,
          onEnded: _onXrSessionEnded,
        );
        if (started && mounted) {
          setState(() {
            _xrLocked = false;
            _trackingLost = false;
            _stage = _ArStage.scanning;
          });
          return;
        }
        // dom-overlay 非対応などの場合は自動で Engine B（VIO ホモグラフィ）へ切替
        _engine = _ArEngine.vioHomography;
      }

      if (!_sensor.isActive) {
        unawaited(_sensor.requestPermissionAndStart(_onPoseUpdate));
      }
      _startVioScan();
    } finally {
      if (mounted) {
        setState(() => _busyStart = false);
      }
    }
  }

  void _onPoseUpdate(ArPose pose) {
    if (!mounted) return;
    _pose = pose;
    // ロック中の 60fps 補間描画のため再描画する（ロスト時・未ロック時は補間しない）
    if (_engine == _ArEngine.vioHomography &&
        !_trackingLost &&
        _lockedH != null &&
        (_stage == _ArStage.ready || _stage == _ArStage.running)) {
      setState(() {});
    }
  }

  void _onXrFrame(ArXrFrameData frame) {
    if (!mounted) return;
    setState(() {
      _xrFrame = frame;
      if (_stage == _ArStage.ready || _stage == _ArStage.running) {
        _trackingLost = !frame.trackingValid || frame.anchorMatrix == null;
      }
    });
  }

  void _onXrSessionEnded() {
    if (!mounted) return;
    if (_ticker.isActive) _ticker.stop();
    setState(() {
      _xrFrame = null;
      _xrLocked = false;
      _trackingLost = false;
      _core.resetToReady();
      _stage = _ArStage.awaitingStart;
    });
  }

  void _onMrSessionEnded() {
    if (!mounted) return;
    setState(() {
      _stage = _ArStage.awaitingStart;
    });
  }

  Future<void> _lockXrHit() async {
    final ok = await _xrSession.lockAtCurrentHit();
    if (!mounted || !ok) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _xrLocked = true;
      _trackingLost = false;
      _stage = _ArStage.ready;
    });
  }

  void _onCameraFrame(Uint8List luma, int width, int height) {
    if (!mounted || _engine != _ArEngine.vioHomography) return;
    if (_stage == _ArStage.awaitingStart) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final dtSec = _lastVisualLockMs == 0
        ? (1.0 / 30.0)
        : ((nowMs - _lastVisualLockMs) / 1000.0).clamp(0.016, 0.12);

    final sample = ArFrameSample(
      width: width,
      height: height,
      luma: luma,
      pose: _sensor.isActive ? _pose : null,
    );

    if (_stage == _ArStage.scanning) {
      final status = _tracker.processScanFrame(sample);
      setState(() {
        _sampleSize = Size(width.toDouble(), height.toDouble());
        _scanProgress = status.progress;
        _scanFeatures = status.featureCount;
        _scanFeatureNorms = status.previewFeatureNorms;
        _needsTextureHint = status.needsTextureHint;
        if (status.isComplete) {
          _lockedH = _tracker.currentHomography;
          _lastLockedPose = _sensor.isActive ? _pose : null;
          _lastVisualLockMs = nowMs;
          _inlierCount = status.featureCount;
          _trackingLost = false;
          _stage = _ArStage.ready;
          HapticFeedback.mediumImpact();
        }
      });
      return;
    }

    final update = _tracker.processTrackFrame(
      sample,
      dtSeconds: dtSec,
      nowMs: nowMs,
    );
    setState(() {
      _sampleSize = update.sampleSize;
      if (update.state == ArTrackingState.locked && update.homography != null) {
        _lockedH = update.homography;
        _lastLockedPose = _sensor.isActive ? _pose : null;
        _lastVisualLockMs = nowMs;
        if (update.inlierCount > 0) {
          _inlierCount = update.inlierCount;
        }
        _trackingLost = false;
      } else if (update.state == ArTrackingState.lost) {
        _trackingLost = true;
      }
    });
  }

  void _onTick(Duration elapsed) {
    final prev = _lastTick;
    _lastTick = elapsed;
    if (prev == null || _stage != _ArStage.running) return;
    // ロスト中はタイマー・出現進行を一時停止する
    if (_trackingLost) return;

    final dt = (elapsed - prev).inMicroseconds / 1000000.0;
    setState(() {
      _core.tick(dt);
      if (_core.phase == ArPhase.finished) {
        _stage = _ArStage.finished;
      }
    });
    if (_stage != _ArStage.running && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _startSession() {
    if (_trackingLost) return;
    setState(() {
      _lastTick = null;
      _core.start();
      _stage = _ArStage.running;
    });
    if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _rescan() {
    if (_ticker.isActive) _ticker.stop();
    _core.resetToReady();
    if (_engine == _ArEngine.webXr && _xrSession.isRunning) {
      _xrSession.unlockAnchor();
      setState(() {
        _xrLocked = false;
        _trackingLost = false;
        _stage = _ArStage.scanning;
      });
      return;
    }
    _startVioScan();
  }

  /// Engine B ロック中の 60fps 表示用ホモグラフィ（最大 50ms・8° 以内の微小 IMU 補間のみ）。
  ArHomography? _displayHomography() {
    final base = _lockedH;
    if (base == null || _trackingLost) return null;

    if (_sensor.isActive && _pose != null && _lastLockedPose != null) {
      final elapsedMs =
          DateTime.now().millisecondsSinceEpoch - _lastVisualLockMs;
      if (elapsedMs >= 0 && elapsedMs <= 50) {
        final dot = _lastLockedPose!.forward
            .dot(_pose!.forward)
            .clamp(-1.0, 1.0);
        if (math.acos(dot) <= 0.14) {
          final hRot = rotationHomographyFromPoses(
            fromPose: _lastLockedPose!,
            toPose: _pose!,
            frameSize: _sampleSize,
            focalScale: _tracker.calibratedFocalScale,
          );
          final interp = hRot.multiply(base);
          if (interp.isPhysicallyValid(_sampleSize)) {
            return interp;
          }
        }
      }
    }
    return base;
  }

  ArMobile3dMatrices? _computeVio3dMatrices(Size viewport) {
    final h = _displayHomography();
    if (h == null) return null;
    return buildMobile3dMatricesFromHomography(
      homography: h,
      sampleSize: _sampleSize,
      viewport: viewport,
      refBoardCenterNorm: _refBoardCenterNorm,
      focalScale: _tracker.calibratedFocalScale,
      pose: _sensor.isActive ? _pose : null,
    );
  }

  List<ProjectedSpot> _projectSpots(
    Size viewport, {
    ArMobile3dMatrices? vio3dOverride,
  }) {
    if (_trackingLost) return const [];

    if (_engine == _ArEngine.webXr) {
      final f = _xrFrame;
      if (f == null || !f.trackingValid || f.anchorMatrix == null) {
        return const [];
      }
      return [
        for (final spot in _core.spots)
          projectSpotWithXrMatrices(
            index: spot.index,
            viewMatrix: f.viewMatrix,
            projectionMatrix: f.projectionMatrix,
            anchorMatrix: f.anchorMatrix!,
            viewport: viewport,
          ),
      ];
    }

    if (_scene3d.is3dActive) {
      final vio3d = vio3dOverride ?? _computeVio3dMatrices(viewport);
      if (vio3d != null) {
        return [
          for (final spot in _core.spots)
            projectSpotWithXrMatrices(
              index: spot.index,
              viewMatrix: vio3d.viewMatrix,
              projectionMatrix: vio3d.projectionMatrix,
              anchorMatrix: vio3d.boardMatrix,
              viewport: viewport,
            ),
        ];
      }
    }

    final h = _displayHomography();
    if (h == null) return const [];
    return [
      for (final spot in _core.spots)
        projectSpotWithHomography(
          index: spot.index,
          homography: h,
          sampleSize: _sampleSize,
          viewport: viewport,
          refBoardCenterNorm: _refBoardCenterNorm,
          focalScale: _tracker.calibratedFocalScale,
          pose: _sensor.isActive ? _pose : null,
        ),
    ];
  }

  List<Offset>? _projectBoardCorners(Size viewport) {
    if (_trackingLost) return null;

    if (_engine == _ArEngine.webXr) {
      final f = _xrFrame;
      if (f == null || !f.trackingValid) return null;
      final mat = _xrLocked ? f.anchorMatrix : f.hitPoseMatrix;
      if (mat == null) return null;
      return projectXrBoardCorners(
        viewMatrix: f.viewMatrix,
        projectionMatrix: f.projectionMatrix,
        anchorMatrix: mat,
        viewport: viewport,
      );
    }

    final h = _displayHomography();
    if (h == null) return null;
    return projectHomographyBoardCorners(
      homography: h,
      sampleSize: _sampleSize,
      viewport: viewport,
      refBoardCenterNorm: _refBoardCenterNorm,
    );
  }

  void _handleTapDown(TapDownDetails details, Size viewport) {
    if (_trackingLost) return;

    if (_stage == _ArStage.scanning && _engine == _ArEngine.webXr) {
      unawaited(_lockXrHit());
      return;
    }

    // Engine B の配置確認中：H^-1 で基準机面へ逆投影して 3×3 中心のみを微調整
    if (_stage == _ArStage.ready && _engine == _ArEngine.vioHomography) {
      final h = _displayHomography();
      final inv = h?.inverse();
      if (inv != null && viewport.width > 0 && viewport.height > 0) {
        final tapSample = Offset(
          (details.localPosition.dx / viewport.width) * _sampleSize.width,
          (details.localPosition.dy / viewport.height) * _sampleSize.height,
        );
        final refPt = inv.project(tapSample);
        if (refPt != null) {
          setState(() {
            _refBoardCenterNorm = Offset(
              (refPt.dx / _sampleSize.width).clamp(0.25, 0.75),
              (refPt.dy / _sampleSize.height).clamp(0.25, 0.75),
            );
          });
        }
      }
      return;
    }

    if (_stage != _ArStage.running) return;

    final projected = _projectSpots(viewport)
      ..sort((a, b) => a.depth.compareTo(b.depth));

    for (final p in projected) {
      if (!p.isInFront || !p.isOnScreen) continue;
      final spot = _core.spots[p.index];
      if (!spot.isTargetable) continue;

      final bodyCenter =
          p.screenPos + p.upAxis * (spot.progress.clamp(0.0, 1.0) * 0.45);
      final hitRadius = math.max(44.0, 56.0 * p.scale);
      final hitBody = (details.localPosition - bodyCenter).distance <= hitRadius;
      final hitBase =
          (details.localPosition - p.screenPos).distance <= hitRadius * 0.9;
      if (!hitBody && !hitBase) continue;

      final outcome = _core.tapSpot(spot.index);
      if (outcome.matched) {
        if (outcome.kind == ArSpotKind.bonus ||
            outcome.kind == ArSpotKind.blocked) {
          HapticFeedback.heavyImpact();
        } else {
          HapticFeedback.mediumImpact();
        }
        setState(() {});
      }
      return;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sensor.dispose();
    _xrSession.dispose();
    _mrSession.dispose();
    _scene3d.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isStereoMr = _engine == _ArEngine.webXrStereo;
    final xrTransparent = _engine == _ArEngine.webXr && _xrSession.isRunning;
    if (_engine == _ArEngine.webXr) {
      _xrSession.setShowBoardFrame(_stage == _ArStage.ready);
    }

    return Scaffold(
      backgroundColor: xrTransparent ? Colors.transparent : Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          _viewport = Size(constraints.maxWidth, constraints.maxHeight);
          final vio3d =
              (!isStereoMr &&
                  _engine == _ArEngine.vioHomography &&
                  _scene3d.is3dActive &&
                  !_trackingLost &&
                  (_stage == _ArStage.ready ||
                      _stage == _ArStage.running ||
                      _stage == _ArStage.finished))
              ? _computeVio3dMatrices(_viewport)
              : null;

          if (_scene3d.is3dActive) {
            if (vio3d != null) {
              _scene3d.update(
                matrices: vio3d,
                core: _core,
                visible: true,
                showBoardFrame: _stage == _ArStage.ready,
              );
            } else {
              _scene3d.clear();
            }
          }

          final render3dOverlayOnly =
              (_engine == _ArEngine.webXr && _xrSession.renders3dScene) ||
              (_engine == _ArEngine.vioHomography && _scene3d.is3dActive);
          final projected = isStereoMr
              ? const <ProjectedSpot>[]
              : _projectSpots(_viewport, vio3dOverride: vio3d);
          final boardCorners = isStereoMr
              ? null
              : _projectBoardCorners(_viewport);

          return Stack(
            fit: StackFit.expand,
            children: [
              if (!xrTransparent && !isStereoMr)
                widget.cameraViewOverride ??
                    ArCameraView(
                      viewportSize: _viewport,
                      onFrame: _onCameraFrame,
                      scene3dController: _scene3d,
                      onStatusChanged: (status) {
                        if (mounted && _cameraStatus != status) {
                          setState(() => _cameraStatus = status);
                        }
                      },
                    ),
              if (!isStereoMr)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) => _handleTapDown(details, _viewport),
                  child: CustomPaint(
                    painter: ArLayerPainter(
                      spots: _core.spots,
                      projectedSpots: projected,
                      effects: _core.effects,
                      boardCorners: boardCorners,
                      showBoardGuide: _stage == _ArStage.ready,
                      isScanning: _stage == _ArStage.scanning,
                      isTrackingLost: _trackingLost,
                      scanFeatureNorms: _scanFeatureNorms,
                      render3dOverlayOnly: render3dOverlayOnly,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              SafeArea(
                child: Column(
                  children: [
                    _buildTopHud(),
                    const Spacer(),
                    if (isStereoMr)
                      _buildStereoMrOverlay()
                    else if (!xrTransparent &&
                        _cameraStatus == ArCameraStatus.unavailable)
                      _buildCameraDeniedOverlay()
                    else if (_trackingLost &&
                        (_stage == _ArStage.ready ||
                            _stage == _ArStage.running))
                      _buildTrackingLostOverlay()
                    else if (_stage == _ArStage.awaitingStart)
                      _buildIntroOverlay()
                    else if (_stage == _ArStage.scanning)
                      _buildScanningOverlay()
                    else if (_stage == _ArStage.ready)
                      _buildReadyOverlay()
                    else if (_stage == _ArStage.finished)
                      _buildFinishedOverlay(),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopHud() {
    final seconds = _core.timeRemaining.ceil();
    final progress = (_core.timeRemaining / ArCore.sessionDurationSeconds)
        .clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          _HudCircleButton(
            icon: Icons.close,
            tooltip: '戻る',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'SCORE ${_core.score}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (_core.combo >= 2)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${_core.combo} COMBO',
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      Text(
                        '${seconds}s',
                        style: TextStyle(
                          color: seconds <= 10
                              ? Colors.redAccent
                              : Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 5,
                      backgroundColor: Colors.white24,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        seconds <= 10
                            ? Colors.redAccent
                            : const Color(0xFF69F0AE),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_engine != _ArEngine.webXrStereo) ...[
            const SizedBox(width: 8),
            _HudCircleButton(
              icon: Icons.center_focus_strong,
              tooltip: '再スキャン',
              onPressed: _stage == _ArStage.awaitingStart
                  ? _beginScan
                  : _rescan,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStereoMrOverlay() {
    final running = _mrSession.isRunning;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x8800E5FF)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x3300E5FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF00E5FF)),
                ),
                child: const Text(
                  'ステレオ MR パススルー対応',
                  style: TextStyle(
                    color: Color(0xFF80F2FF),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'MR 空間ターゲット',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _mrErrorMessage ??
                    (running
                        ? 'MR セッション実行中です。ヘッドセット内で操作してください。'
                        : '現実空間の机に 3×3 盤面を立体配置します。\nコントローラーで直接叩く／レーザー＋トリガーの両方に対応しています。'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _mrErrorMessage != null
                      ? Colors.amberAccent
                      : Colors.white70,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busyStart
                      ? null
                      : (running ? () => unawaited(_mrSession.end()) : _beginScan),
                  style: FilledButton.styleFrom(
                    backgroundColor: running
                        ? Colors.redAccent
                        : const Color(0xFF00E5FF),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: Text(
                    _busyStart
                        ? '準備中...'
                        : (running ? 'MR を終了' : 'MR を開始'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIntroOverlay() {
    final isXr = _engine == _ArEngine.webXr;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'AR 空間ターゲット',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              isXr
                  ? 'OS の AR 平面検出で机に盤面を固定します。\nボタンを押して机をスキャンしてください。'
                  : '机の模様や小物をスキャンして盤面を高精度固定します。\nボタンを押してスキャンを開始してください。',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busyStart ? null : _beginScan,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00E5FF),
                  foregroundColor: Colors.black,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(
                  _busyStart ? '準備中...' : 'スキャンを開始',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScanningOverlay() {
    if (_engine == _ArEngine.webXr) {
      final hasHit = _xrFrame?.hitPoseMatrix != null;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.76),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x8800E5FF)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'ARCore 平面スキャン中',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                hasHit
                    ? '平面を検出しました！机をタップまたは下のボタンで固定してください'
                    : 'カメラを机に向けてゆっくり左右に動かしてください',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: hasHit ? _lockXrHit : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF00E676),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(46),
                  ),
                  child: const Text(
                    'ここに固定',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final pct = (_scanProgress * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x8800E5FF)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.radar, color: Color(0xFF00E5FF), size: 22),
                SizedBox(width: 8),
                Text(
                  '机・床をスキャン中',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _needsTextureHint
                  ? '特徴点が不足しています。\nノート・ペン・コースターなど模様のあるものを机に置いてください'
                  : 'カメラを机に向けて少し静止してください',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _needsTextureHint ? Colors.amberAccent : Colors.white70,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _scanProgress,
                minHeight: 8,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF00E5FF),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '特徴点 $_scanFeatures',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                Text(
                  '$pct%',
                  style: const TextStyle(
                    color: Color(0xFF00E5FF),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadyOverlay() {
    final badgeText = _engine == _ArEngine.webXr
        ? 'ARCore 平面ロック中'
        : '平面ロック中（特徴点 $_inlierCount）';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0x3300E676),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF00E676)),
              ),
              child: Text(
                badgeText,
                style: const TextStyle(
                  color: Color(0xFF69F0AE),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'AR 空間ターゲット',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '出てきたターゲットをタップ！\n通常 +10点 / 金 +30点 / トゲ -15点',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _rescan,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: const Text('再スキャン'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _startSession,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00E676),
                      foregroundColor: Colors.black,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: const Text(
                      'スタート',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackingLostOverlay() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.84),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.amberAccent),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.amberAccent),
                SizedBox(width: 8),
                Text(
                  '再検出中…',
                  style: TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'スキャンした机にカメラを戻してください\n（タイマーは一時停止しています）',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _rescan,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
              ),
              child: const Text('別の場所を再スキャン'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraDeniedOverlay() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.86),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'カメラを利用できません',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '机面を固定するため、ブラウザまたは端末設定でカメラへのアクセスを許可してください。',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
              ),
              child: const Text('戻る'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFinishedOverlay() {
    final accuracyPercent = (_core.accuracy * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.84),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.amber,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _core.rank,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TIME UP!',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${_core.score} pts',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _ResultStat(label: 'ヒット', value: '${_core.hits}'),
                _ResultStat(label: '最大コンボ', value: '${_core.maxCombo}'),
                _ResultStat(label: '命中率', value: '$accuracyPercent%'),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      minimumSize: const Size.fromHeight(46),
                    ),
                    child: const Text('戻る'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _startSession,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00E676),
                      foregroundColor: Colors.black,
                      minimumSize: const Size.fromHeight(46),
                    ),
                    child: const Text(
                      'もう一度',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HudCircleButton extends StatelessWidget {
  const _HudCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.58),
      shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, color: Colors.white),
        onPressed: onPressed,
      ),
    );
  }
}

class _ResultStat extends StatelessWidget {
  const _ResultStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
