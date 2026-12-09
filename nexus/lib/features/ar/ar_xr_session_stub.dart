import 'dart:ui' show VoidCallback;

import 'ar_xr_session.dart';

class _StubArXrSession implements ArXrSession {
  @override
  bool get hasNativeXrApi => false;

  @override
  bool get isRunning => false;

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
