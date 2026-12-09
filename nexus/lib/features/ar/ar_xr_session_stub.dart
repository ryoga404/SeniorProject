import 'dart:ui' show VoidCallback;

import 'ar_core.dart';
import 'ar_xr_session.dart';

class _StubArXrSession implements ArXrSession {
  @override
  bool get hasNativeXrApi => false;

  @override
  bool get isRunning => false;

  @override
  bool get renders3dScene => false;

  @override
  void bindCore(ArCore core) {}

  @override
  void setShowBoardFrame(bool show) {}

  @override
  Future<bool> isSupported() async => false;

  @override
  Future<bool> start(
    void Function(ArXrFrameData frame) onFrame, {
    VoidCallback? onEnded,
  }) async => false;

  @override
  Future<bool> lockAtCurrentHit() async => false;

  @override
  void unlockAnchor() {}

  @override
  Future<void> end() async {}

  @override
  void dispose() {}
}

ArXrSession createPlatformXrSession() => _StubArXrSession();
