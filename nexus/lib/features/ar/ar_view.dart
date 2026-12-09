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
  });

  final ArCore? core;
  final ArSensor? sensor;
  final Widget? cameraViewOverride;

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

  double _manualYaw = 0;
  double _manualPitch = -0.35;
  Size _viewport = const Size(400, 800);
  ArCameraStatus _cameraStatus = ArCameraStatus.loading;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _core = widget.core ?? ArCore();
    _sensor = widget.sensor ?? createArSensor();
    _tracker = ArSurfaceTracker();
    _ticker = createTicker(_onTick);
    _anchor = ArPlaneAnchor.placeFromPose(_effectivePose, viewport: _viewport);
    unawaited(_tryStartSensorSilently());
  }

  Future<void> _tryStartSensorSilently() async {
    final started = await _sensor.requestPermissionAndStart(_onPoseUpdate);
    if (!mounted || !started) return;
    setState(() {
      _pose = _sensor.currentPose;
      if (!_hasAnchoredFromSensor) {
        _anchor = ArPlaneAnchor.placeFromPose(_pose, viewport: _viewport);
        _hasAnchoredFromSensor = true;
      }
    });
  }

  void _onPoseUpdate(ArPose pose) {
    if (!mounted) return;
    setState(() {
      _pose = pose;
      if (!_hasAnchoredFromSensor) {
        _anchor = ArPlaneAnchor.placeFromPose(pose, viewport: _viewport);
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
    final delta = _tracker.processFrame(
      current: sample,
      anchor: _anchor,
      viewport: _viewport,
    );
    if (delta == null || !delta.confident) return;

    setState(() {
      _anchor.shiftByScreenDelta(
        dxPx: delta.residualDxNorm * _viewport.width,
        dyPx: delta.residualDyNorm * _viewport.height,
        pose: _effectivePose,
        viewport: _viewport,
      );
      _anchor.applyScaleRatio(delta.scaleRatio);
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
    if (_sensor.isActive) return _pose;
    return ArPose.fromYawPitchRoll(yaw: _manualYaw, pitch: _manualPitch);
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
          final centerSpot = projectSpot(
            index: 4,
            anchor: _anchor,
            pose: _effectivePose,
            viewport: _viewport,
          );
          if (!centerSpot.isInFront || !centerSpot.isOnScreen) {
            _tracker.reset();
            _anchor = ArPlaneAnchor.placeFromPose(
              _effectivePose,
              viewport: _viewport,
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

  void _recenter({Offset? normalizedScreenPoint}) {
    _tracker.reset();
    setState(() {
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
    });
  }

  List<ProjectedSpot> _projectSpots(Size viewport) {
    final pose = _effectivePose;
    return [
      for (final spot in _core.spots)
        projectSpot(
          index: spot.index,
          anchor: _anchor,
          pose: pose,
          viewport: viewport,
        ),
    ];
  }

  void _handleTapDown(TapDownDetails details, Size viewport) {
    if (_core.phase == ArPhase.ready) {
      _recenter(
        normalizedScreenPoint: Offset(
          (details.localPosition.dx / viewport.width).clamp(0.15, 0.85),
          (details.localPosition.dy / viewport.height).clamp(0.25, 0.85),
        ),
      );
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
                      if (mounted && _cameraStatus != status) {
                        setState(() => _cameraStatus = status);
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
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    _buildTopHud(),
                    const Spacer(),
                    if (_core.phase == ArPhase.ready) _buildReadyOverlay(),
                    if (_core.phase == ArPhase.finished)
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
            icon: Icons.my_location,
            tooltip: '位置をリセット',
            onPressed: () => _recenter(),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyOverlay() {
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
            const Text(
              '机の上をタップして盤面を固定し、出てきたターゲットをタップ！\n'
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
            SizedBox(
              width: double.infinity,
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
