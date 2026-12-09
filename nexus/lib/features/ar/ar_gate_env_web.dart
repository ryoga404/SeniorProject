import 'package:web/web.dart' as web;

import 'ar_gate_env.dart';

bool detectXrHeadsetPlatform() {
  try {
    return isXrHeadsetUserAgent(web.window.navigator.userAgent);
  } catch (_) {
    return false;
  }
}
