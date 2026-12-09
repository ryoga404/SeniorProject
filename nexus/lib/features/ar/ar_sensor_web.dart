import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'ar_sensor.dart';
import 'ar_spatial.dart';

class _WebArSensor implements ArSensor {
  void Function(ArPose)? _onUpdate;
  JSFunction? _listener;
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
    dispose();
    _onUpdate = onUpdate;

    try {
      final ctor = globalContext.getProperty('DeviceOrientationEvent'.toJS);
      if (ctor == null || ctor.isUndefinedOrNull) {
        return false;
      }
      if (ctor.isA<JSObject>()) {
        final ctorObj = ctor as JSObject;
        final reqProp = ctorObj.getProperty('requestPermission'.toJS);
        if (reqProp != null && reqProp.isA<JSFunction>()) {
          final promise = ctorObj.callMethod<JSPromise<JSString>>(
            'requestPermission'.toJS,
          );
          final result = (await promise.toDart).toDart;
          if (result != 'granted') {
            return false;
          }
        }
      }

      final completer = Completer<bool>();
      _listener = ((web.Event rawEvent) {
        final event = rawEvent as web.DeviceOrientationEvent;
        final alphaDeg = event.alpha;
        final betaDeg = event.beta;
        final gammaDeg = event.gamma;
        if (alphaDeg == null || betaDeg == null || gammaDeg == null) {
          return;
        }

        _active = true;
        if (!completer.isCompleted) {
          completer.complete(true);
        }

        final nextPose = _poseFromEuler(
          alphaDeg: alphaDeg,
          betaDeg: betaDeg,
          gammaDeg: gammaDeg,
          screenAngleDeg: _screenAngleDegrees(),
        );

        // ジッターを抑えつつ遅延がほぼ出ない追従係数で更新する
        _pose = ArPose(
          right: (_pose.right * 0.15 + nextPose.right * 0.85).normalized(),
          up: (_pose.up * 0.15 + nextPose.up * 0.85).normalized(),
          forward: (_pose.forward * 0.15 + nextPose.forward * 0.85)
              .normalized(),
        );
        _onUpdate?.call(_pose);
      }).toJS;

      web.window.addEventListener('deviceorientation', _listener);

      return await completer.future.timeout(
        const Duration(milliseconds: 500),
        onTimeout: () => _active,
      );
    } catch (_) {
      dispose();
      return false;
    }
  }

  static double _screenAngleDegrees() {
    try {
      return web.window.screen.orientation.angle.toDouble();
    } catch (_) {
      return 0;
    }
  }

  static ArPose _poseFromEuler({
    required double alphaDeg,
    required double betaDeg,
    required double gammaDeg,
    required double screenAngleDeg,
  }) {
    const deg2rad = math.pi / 180.0;
    final a = alphaDeg * deg2rad;
    final b = betaDeg * deg2rad;
    final g = gammaDeg * deg2rad;

    final cA = math.cos(a);
    final sA = math.sin(a);
    final cB = math.cos(b);
    final sB = math.sin(b);
    final cG = math.cos(g);
    final sG = math.sin(g);

    // W3C Z-X'-Y'' 回転行列 (ENU: E=x, N=y, U=z -> World: X=E, Y=U, Z=-N)
    final col0 = ArVec3(
      cA * cG - sA * sB * sG,
      -cB * sG,
      -(sA * cG + cA * sB * sG),
    );
    final col1 = ArVec3(
      -sA * cB,
      sB,
      -(cA * cB),
    );
    final col2 = ArVec3(
      cA * sG + sA * sB * cG,
      cB * cG,
      -(sA * sG - cA * sB * cG),
    );

    final sRad = -screenAngleDeg * deg2rad;
    final sCos = math.cos(sRad);
    final sSin = math.sin(sRad);

    final right = (col0 * sCos + col1 * sSin).normalized();
    final forward = (col2 * -1.0).normalized();
    // 直交性を保証するため forward と right から up を求める
    final up = right.cross(forward).normalized();

    return ArPose(right: right, up: up, forward: forward);
  }

  @override
  void dispose() {
    if (_listener != null) {
      web.window.removeEventListener('deviceorientation', _listener);
      _listener = null;
    }
    _active = false;
    _onUpdate = null;
  }
}

ArSensor createPlatformArSensor() => _WebArSensor();
