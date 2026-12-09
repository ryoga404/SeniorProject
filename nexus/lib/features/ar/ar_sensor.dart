import 'ar_sensor_stub.dart'
    if (dart.library.js_interop) 'ar_sensor_web.dart'
    if (dart.library.io) 'ar_sensor_io.dart'
    as impl;
import 'ar_spatial.dart';

/// 端末の 3D 姿勢（ワールド空間基底）を取得する共通インターフェース。
abstract class ArSensor {
  Future<bool> requestPermissionAndStart(void Function(ArPose pose) onUpdate);

  ArPose get currentPose;

  bool get isActive;

  void dispose();
}

ArSensor createArSensor() => impl.createPlatformArSensor();
