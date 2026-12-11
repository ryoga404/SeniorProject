import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 通話中に近接センサーで画面を自動消灯するコントローラー（Android 向け）。
///
/// Android の `PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK` を使い、
/// 受話口（スピーカー OFF・カメラ OFF）での通話中に端末を耳へ近づけると
/// OS レベルで画面消灯＋誤タッチ防止を行う。
class CallProximityController {
  CallProximityController({
    MethodChannel? channel,
    this.onSetEnabled,
  }) : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'nexus/call_proximity',
  );

  final MethodChannel _channel;
  final void Function(bool enabled)? onSetEnabled;
  bool _enabled = false;

  bool get isEnabled => _enabled;

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    final hook = onSetEnabled;
    if (hook != null) {
      hook(enabled);
      return;
    }
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    unawaited(
      _channel
          .invokeMethod<void>('setEnabled', {'enabled': enabled})
          .catchError((Object e) {
            if (e is! MissingPluginException) {
              debugPrint('[通話] 近接センサー制御に失敗: $e');
            }
          }),
    );
  }

  void dispose() {
    setEnabled(false);
  }
}
