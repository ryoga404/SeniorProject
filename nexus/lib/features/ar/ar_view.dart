import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'ar_camera_view.dart';
import 'ar_core.dart';
import 'ar_layer_painter.dart';
import 'ar_sensor.dart';
import 'ar_spatial.dart';
import 'ar_tracker.dart';

/// 隠し機能として起動する AR ビュー。
///
/// ネットワークや外部サーバーとは一切通信せず、端末単体で動作する。
class ArView extends StatefulWidget {
  const ArView({
    super.key,
    this.core,
    this.sensor,
    this.cameraViewOverride,
    this.skipScan = false,
  });

  final ArCore? core;
  final ArSensor? sensor;
  final Widget? cameraViewOverride;
  final bool skipScan;

  @override
  State<ArView> createState() => _ArViewState();
}

class _ArViewState extends State<ArView> with SingleTickerProviderStateMixin {
  late final ArCore _core;
  late final ArSensor _sensor;
  late final ArSurfaceTracker _tracker;
  late final Ticker _ticker;

  Duration? _lastTick;
  ArPose _pose = const ArPose.identity();
  ArPlaneAnchor _anchor = ArPlaneAnchor.placeFromPose(const ArPose.identity());
  bool _hasAnchoredFromSensor = false;

  late bool _scanning;
  double _scanProgress = 0.0;
  int _scanLandmarks = 0;
  List<Offset> _scanFeatureNorms = const [];
  bool _trackingLocked = false;
  double _yawCorrection = 0.0;

  double _manualYaw = 0;
  double _manualPitch = -0.35;
  Size _viewport = const Size(400, 800);
  ArCameraStatus _cameraStatus = ArCameraStatus.loading;
  bool _starting = false;
  bool _enablingSensor = false;

  @override
  void initState() {
    super.initState();
    _core = widget.core ?? ArCore();
    _sensor = widget.sensor ?? createArSensor();
    _tracker = ArSurfaceTracker();
    _ticker = createTicker(_onTick);
    _scanning = !widget.skipScan;
    _anchor = ArPlaneAnchor.placeFromPose(_effectivePose, viewport: _viewport);
    unawaited(_tryStartSensorSilently());
  }

  Future<void> _tryStartSensorSilently() async {
    final started = await _sensor.requestPermissionAndStart(_onPoseUpdate);
    if (!mounted || !started) return;
    setState(() {
      _pose = _sensor.currentPose;
      if (!_hasAnchoredFromSensor) {
        _anchor = ArPlaneAnchor.placeFromPose(
          _pose,
          viewport: _viewport,
          focalScale: _tracker.calibratedFocalScale,
        );
        _hasAnchoredFromSensor = true;
      }
    });
  }

  Future<void> _enableSensorFromButton() async {
    if (_enablingSensor) return;
    setState(() => _enablingSensor = true);
    try {
      final started = await _sensor.requestPermissionAndStart(_onPoseUpdate);
      if (mounted && started) {
        setState(() {
          _pose = _sensor.currentPose;
          _yawCorrection = 0;
          _tracker.reset();
          _scanProgress = 0;
          _scanLandmarks = 0;
          _anchor = ArPlaneAnchor.placeFromPose(_pose, viewport: _viewport);
          _hasAnchoredFromSensor = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _enablingSensor = false);
      }
    }
  }

  void _onPoseUpdate(ArPose pose) {
    if (!mounted) return;
    setState(() {
      _pose = pose;
      if (!_hasAnchoredFromSensor) {
        _anchor = ArPlaneAnchor.placeFromPose(
          pose,
          viewport: _viewport,
          focalScale: _tracker.calibratedFocalScale,
        );
        _hasAnchoredFromSensor = true;
      }
    });
  }

  void _onCameraFrame(Uint8List luma, int width, int height) {
    if (!mounted || _viewport.width <= 0 || _viewport.height <= 0) return;
    final sample = ArFrameSample(
      width: width,
      height: height,
      luma: luma,
      pose: _effectivePose,
    );

    if (_scanning) {
      final status = _tracker.processScanFrame(
        frame: sample,
        anchor: _anchor,
        viewport: _viewport,
      );
      setState(() {
        _scanProgress = status.progress;
        _scanLandmarks = status.landmarkCount;
        _scanFeatureNorms = status.previewFeatureNorms;
        if (status.isComplete) {
          _scanning = false;
          _trackingLocked = true;
          HapticFeedback.mediumImpact();
        }
      });
      return;
    }

    final loc = _tracker.localize(
      current: sample,
      anchor: _anchor,
      viewport: _viewport,
    );
    if (loc == null) return;

    setState(() {
      if (loc.locked) {
        _anchor.shiftByScreenDelta(
          dxPx: loc.dxPx * 0.55,
          dyPx: loc.dyPx * 0.55,
          pose: _effectivePose,
          viewport: _viewport,
          focalScale: _tracker.calibratedFocalScale,
        );
        _anchor.applyScaleRatio(1.0 + (loc.scaleRatio - 1.0) * 0.35);
        _yawCorrection += loc.yawCorrectionRad * 0.30;
        _trackingLocked = true;
      } else {
        _trackingLocked = false;
      }
    });
  }

  void _onTick(Duration elapsed) {
    final prev = _lastTick;
    _lastTick = elapsed;
    if (prev == null || _core.phase != ArPhase.running) return;
    final dt = (elapsed - prev).inMicroseconds / 1000000.0;
    setState(() {
      _core.tick(dt);
    });
    if (_core.phase != ArPhase.running && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sensor.dispose();
    super.dispose();
  }

  ArPose get _effectivePose {
    final base = _sensor.isActive
        ? _pose
        : ArPose.fromYawPitchRoll(yaw: _manualYaw, pitch: _manualPitch);
    return base.rotatedAroundWorldUp(_yawCorrection);
  }

  Future<void> _startSession() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      if (!_sensor.isActive) {
        await _sensor.requestPermissionAndStart(_onPoseUpdate);
      }
    } finally {
      if (mounted) {
        setState(() {
          _starting = false;
          _scanning = false;
          final centerSpot = projectSpot(
            index: 4,
            anchor: _anchor,
            pose: _effectivePose,
            viewport: _viewport,
            focalScale: _tracker.calibratedFocalScale,
          );
          if (!centerSpot.isInFront || !centerSpot.isOnScreen) {
            _tracker.reset();
            _yawCorrection = 0;
            _trackingLocked = false;
            _anchor = ArPlaneAnchor.placeFromPose(
              _effectivePose,
              viewport: _viewport,
              focalScale: _tracker.calibratedFocalScale,
            );
          }
          _lastTick = null;
          _core.start();
        });
        if (!_ticker.isActive) {
          _ticker.start();
        }
      }
    }
  }

  void _startRescan({Offset? normalizedScreenPoint}) {
    _tracker.reset();
    if (_ticker.isActive) {
      _ticker.stop();
    }
    setState(() {
      _core.resetToReady();
      _yawCorrection = 0;
      _scanProgress = 0;
      _scanLandmarks = 0;
      _scanFeatureNorms = const [];
      _trackingLocked = false;
      if (!_sensor.isActive && normalizedScreenPoint == null) {
        _manualYaw = 0;
        _manualPitch = -0.35;
      }
      _anchor = ArPlaneAnchor.placeFromPose(
        _effectivePose,
        normalizedScreenPoint: normalizedScreenPoint ?? const Offset(0.5, 0.54),
        viewport: _viewport,
      );
      _hasAnchoredFromSensor = _sensor.isActive;
      _scanning =
          !widget.skipScan && _cameraStatus != ArCameraStatus.unavailable;
    });
  }

  List<ProjectedSpot> _projectSpots(Size viewport) {
    final pose = _effectivePose;
    final focalScale = _tracker.calibratedFocalScale;
    return [
      for (final spot in _core.spots)
        projectSpot(
          index: spot.index,
          anchor: _anchor,
          pose: pose,
          viewport: viewport,
          focalScale: focalScale,
        ),
    ];
  }

  void _handleTapDown(TapDownDetails details, Size viewport) {
    if (_scanning || _core.phase == ArPhase.ready) {
      final norm = Offset(
        (details.localPosition.dx / viewport.width).clamp(0.15, 0.85),
        (details.localPosition.dy / viewport.height).clamp(0.25, 0.85),
      );
      setState(() {
        _anchor = ArPlaneAnchor.placeFromPose(
          _effectivePose,
          normalizedScreenPoint: norm,
          viewport: viewport,
          focalScale: _tracker.calibratedFocalScale,
        );
      });
      return;
    }
    if (_core.phase != ArPhase.running) return;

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

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_sensor.isActive) return;
    setState(() {
      _manualYaw = (_manualYaw - details.delta.dx * 0.0045).clamp(-1.3, 1.3);
      _manualPitch = (_manualPitch + details.delta.dy * 0.0045).clamp(
        -1.15,
        0.45,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          _viewport = Size(constraints.maxWidth, constraints.maxHeight);
          final projected = _projectSpots(_viewport);

          return Stack(
            fit: StackFit.expand,
            children: [
              widget.cameraViewOverride ??
                  ArCameraView(
                    viewportSize: _viewport,
                    onFrame: _onCameraFrame,
                    onStatusChanged: (status) {
                      if (!mounted) return;
                      if (_cameraStatus != status ||
                          (status == ArCameraStatus.unavailable && _scanning)) {
                        setState(() {
                          _cameraStatus = status;
                          if (status == ArCameraStatus.unavailable) {
                            _scanning = false;
                          }
                        });
                      }
                    },
                  ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) => _handleTapDown(details, _viewport),
                onPanUpdate: _handlePanUpdate,
                child: CustomPaint(
                  painter: ArLayerPainter(
                    spots: _core.spots,
                    projectedSpots: projected,
                    effects: _core.effects,
                    anchor: _anchor,
                    pose: _effectivePose,
                    showPlaneGuide: _core.phase == ArPhase.ready,
                    isScanning: _scanning,
                    scanFeatureNorms: _scanFeatureNorms,
                    focalScale: _tracker.calibratedFocalScale,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    _buildTopHud(),
                    const Spacer(),
                    if (_scanning)
                      _buildScanningOverlay()
                    else if (_core.phase == ArPhase.ready)
                      _buildReadyOverlay()
                    else if (_core.phase == ArPhase.finished)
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
          const SizedBox(width: 8),
          _HudCircleButton(
            icon: Icons.center_focus_strong,
            tooltip: '再スキャン',
            onPressed: () => _startRescan(),
          ),
        ],
      ),
    );
  }

  Widget _buildScanningOverlay() {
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
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.radar,
                  color: Color(0xFF00E5FF),
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Text(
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
            const Text(
              'カメラを机に向けてゆっくり少し動かしてください\n（木目や模様のある面だと位置がピタッと固定されます）',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.45),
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
                  '特徴点 $_scanLandmarks',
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
            if (!_sensor.isActive) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _enablingSensor ? null : _enableSensorFromButton,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF00E5FF),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(44),
                  ),
                  child: Text(
                    _enablingSensor ? 'センサー準備中...' : 'センサーを有効にしてスキャン',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => setState(() => _scanning = false),
              child: const Text(
                'このまま配置',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadyOverlay() {
    final locked = _trackingLocked && _tracker.hasMap;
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
                color: locked
                    ? const Color(0x3300E676)
                    : const Color(0x33FFC107),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: locked
                      ? const Color(0xFF00E676)
                      : const Color(0xFFFFC107),
                ),
              ),
              child: Text(
                locked ? '特徴点ロック中' : '姿勢追従モード',
                style: TextStyle(
                  color: locked
                      ? const Color(0xFF69F0AE)
                      : Colors.amberAccent,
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
              '机の上をタップで位置微調整、準備できたらスタート！\n'
              '通常 +10点 / 金 +30点 / トゲ -15点',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
            ),
            if (_cameraStatus == ArCameraStatus.unavailable) ...[
              const SizedBox(height: 8),
              const Text(
                '※カメラが使えない環境ではグリッド背景で動作します',
                style: TextStyle(color: Colors.amberAccent, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                if (_cameraStatus != ArCameraStatus.unavailable) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _startRescan(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white38),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: const Text('再スキャン'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _starting ? null : _startSession,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00E676),
                      foregroundColor: Colors.black,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: Text(
                      _starting ? '準備中...' : 'スタート',
                      style: const TextStyle(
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
