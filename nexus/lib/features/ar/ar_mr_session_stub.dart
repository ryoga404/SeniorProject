import 'dart:ui' show VoidCallback;

import 'ar_core.dart';
import 'ar_mr_session.dart';

class _StubArMrSession implements ArMrSession {
  @override
  bool get hasNativeXrApi => false;

  @override
  bool get isRunning => false;

  @override
  Future<bool> isSupported() async => false;

  @override
  Future<bool> start({
    required ArCore core,
    VoidCallback? onEnded,
  }) async => false;

  @override
  Future<void> end() async {}

  @override
  void dispose() {}
}

ArMrSession createPlatformMrSession() => _StubArMrSession();
