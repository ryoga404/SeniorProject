import 'ar_sensor.dart';
import 'ar_spatial.dart';

class _StubArSensor implements ArSensor {
  @override
  ArPose get currentPose => const ArPose.identity();

  @override
  bool get isActive => false;

  @override
  Future<bool> requestPermissionAndStart(
    void Function(ArPose pose) onUpdate,
  ) async => false;

  @override
  void dispose() {}
}

ArSensor createPlatformArSensor() => _StubArSensor();
