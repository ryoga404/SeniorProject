import 'ar_gate_env_stub.dart'
    if (dart.library.js_interop) 'ar_gate_env_web.dart'
    as impl;

/// テスト用の XR ヘッドセット環境オーバーライド。
bool? debugXrHeadsetOverride;

/// User-Agent 文字列がスタンドアロン XR ヘッドセット（PICO 4 / Quest 等）か判定する。
///
/// 一般的なデスクトップブラウザ（macOS / Windows / Linux）は false を返す。
bool isXrHeadsetUserAgent(String userAgent) {
  final ua = userAgent.toLowerCase();
  if (ua.isEmpty) return false;
  return ua.contains('picobrowser') ||
      ua.contains('pico 4') ||
      ua.contains('pico4') ||
      ua.contains('mobile vr') ||
      ua.contains('oculusbrowser') ||
      ua.contains('quest');
}

/// 現在の実行環境がスタンドアロン XR ヘッドセットか返す。
bool isXrHeadsetEnvironment() {
  final override = debugXrHeadsetOverride;
  if (override != null) return override;
  return impl.detectXrHeadsetPlatform();
}
