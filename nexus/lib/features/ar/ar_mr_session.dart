import 'dart:ui' show VoidCallback;

import 'ar_core.dart';
import 'ar_mr_session_stub.dart'
    if (dart.library.js_interop) 'ar_mr_session_web.dart'
    as impl;

/// ステレオ WebXR パススルー（PICO 4 等 HMD）セッションの共通インターフェース。
abstract class ArMrSession {
  bool get hasNativeXrApi;

  bool get isRunning;

  Future<bool> isSupported();

  Future<bool> start({
    required ArCore core,
    VoidCallback? onEnded,
  });

  Future<void> end();

  void dispose();
}

ArMrSession createArMrSession() => impl.createPlatformMrSession();
