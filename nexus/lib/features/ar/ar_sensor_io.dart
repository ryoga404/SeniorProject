import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MissingPluginException, PlatformException;
import 'package:sensors_plus/sensors_plus.dart';

import 'ar_sensor.dart';
import 'ar_spatial.dart';

class _Quat {
  const _Quat(this.w, this.x, this.y, this.z);

  static const identity = _Quat(1, 0, 0, 0);

  final double w;
  final double x;
  final double y;
  final double z;

  _Quat operator *(_Quat o) => _Quat(
    w * o.w - x * o.x - y * o.y - z * o.z,
    w * o.x + x * o.w + y * o.z - z * o.y,
    w * o.y - x * o.z + y * o.w + z * o.x,
    w * o.z + x * o.y - y * o.x + z * o.w,
  );

  _Quat normalized() {
    final len = math.sqrt(w * w + x * x + y * y + z * z);
    if (len < 1e-8) return identity;
    return _Quat(w / len, x / len, y / len, z / len);
  }

  static _Quat fromAxisAngle(ArVec3 axis, double angle) {
    final half = angle * 0.5;
    final s = math.sin(half);
    return _Quat(math.cos(half), axis.x * s, axis.y * s, axis.z * s);
  }

  ArVec3 rotate(ArVec3 v) {
    final qv = _Quat(0, v.x, v.y, v.z);
    final qConj = _Quat(w, -x, -y, -z);
    final res = this * qv * qConj;
    return ArVec3(res.x, res.y, res.z);
  }
}

class _IoArSensor implements ArSensor {
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  void Function(ArPose)? _onUpdate;
  DateTime? _lastGyroTime;

  _Quat _q = _Quat.identity;
  bool _initializedFromGravity = false;
  bool _active = false;
  ArPose _pose = const ArPose.identity();

  @override
  ArPose get currentPose => _pose;

  @override
  bool get isActive => _active;

  @override
  Future<bool> requestPermissionAndStart(
    void Function(ArPose pose) onUpdate,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return false;
    }

    await _cancelSubs();
    _onUpdate = onUpdate;
    _lastGyroTime = null;
    _q = _Quat.identity;
    _initializedFromGravity = false;

    try {
      final completer = Completer<bool>();
      _accelSub =
          accelerometerEventStream(
            samplingPeriod: SensorInterval.gameInterval,
          ).listen(
            _handleAccel,
            onError: (Object _) {},
            cancelOnError: false,
          );

      _gyroSub =
          gyroscopeEventStream(
            samplingPeriod: SensorInterval.gameInterval,
          ).listen(
            (event) {
              _active = true;
              if (!completer.isCompleted) {
                completer.complete(true);
              }
              final now = event.timestamp;
              final prev = _lastGyroTime;
              _lastGyroTime = now;
              if (prev == null) return;

              final dt = now.difference(prev).inMicroseconds / 1000000.0;
              if (dt <= 0 || dt > 0.2) return;

              final wx = event.x * dt;
              final wy = event.y * dt;
              final wz = event.z * dt;
              final mag = math.sqrt(wx * wx + wy * wy + wz * wz);
              if (mag > 1e-6) {
                final delta = _Quat.fromAxisAngle(
                  ArVec3(wx / mag, wy / mag, wz / mag),
                  mag,
                );
                _q = (_q * delta).normalized();
              }
              _emitPose();
            },
            onError: (Object _) {
              _active = false;
              if (!completer.isCompleted) {
                completer.complete(false);
              }
            },
            cancelOnError: true,
          );

      return await completer.future.timeout(
        const Duration(milliseconds: 600),
        onTimeout: () {
          _active = _gyroSub != null;
          return _active;
        },
      );
    } on MissingPluginException {
      _active = false;
      return false;
    } on PlatformException {
      _active = false;
      return false;
    }
  }

  void _handleAccel(AccelerometerEvent event) {
    final gDev = ArVec3(event.x, event.y, event.z);
    final mag = gDev.length;
    if (mag < 8.2 || mag > 11.4) return;
    final gNorm = gDev * (1.0 / mag);
    const worldUp = ArVec3(0, 1, 0);

    if (!_initializedFromGravity) {
      _initializedFromGravity = true;
      final axis = gNorm.cross(worldUp);
      final sinA = axis.length;
      final cosA = gNorm.dot(worldUp).clamp(-1.0, 1.0);
      if (sinA > 1e-4) {
        _q = _Quat.fromAxisAngle(
          axis * (1.0 / sinA),
          math.atan2(sinA, cosA),
        ).normalized();
      } else if (cosA < 0) {
        _q = _Quat.fromAxisAngle(const ArVec3(1, 0, 0), math.pi);
      }
      _emitPose();
      return;
    }

    // 相補フィルタで重力の傾き（ピッチ・ロール）をドリフト補正する
    final estUp = _q.rotate(gNorm);
    final errAxis = estUp.cross(worldUp);
    final errLen = errAxis.length;
    if (errLen > 1e-4) {
      final angle = math.atan2(errLen, estUp.dot(worldUp).clamp(-1.0, 1.0));
      final corr = _Quat.fromAxisAngle(errAxis * (1.0 / errLen), angle * 0.04);
      _q = (corr * _q).normalized();
    }
  }

  void _emitPose() {
    _pose = ArPose(
      right: _q.rotate(const ArVec3(1, 0, 0)).normalized(),
      up: _q.rotate(const ArVec3(0, 1, 0)).normalized(),
      forward: _q.rotate(const ArVec3(0, 0, -1)).normalized(),
    );
    _onUpdate?.call(_pose);
  }

  Future<void> _cancelSubs() async {
    await _gyroSub?.cancel();
    await _accelSub?.cancel();
    _gyroSub = null;
    _accelSub = null;
  }

  @override
  void dispose() {
    _active = false;
    _onUpdate = null;
    unawaited(_cancelSubs());
  }
}

ArSensor createPlatformArSensor() => _IoArSensor();
