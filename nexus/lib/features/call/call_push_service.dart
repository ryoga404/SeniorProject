import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'call_models.dart';

/// Android（FCM + CallStyle）および将来の iOS（PushKit + CallKit）で共通利用する
/// ネイティブ着信プッシュ・着信音ブリッジ。
class CallPushService {
  CallPushService({
    MethodChannel? pushChannel,
    MethodChannel? ringtoneChannel,
    this.onStartRinging,
    this.onStopRinging,
    this.onStartRingback,
    this.onStopRingback,
    this.onReportCallEnded,
    this.initialRegistrationLoader,
    this.pendingActionLoader,
    this.fullScreenPermissionLoader,
    this.openFullScreenSettingsHandler,
    this.sleepCallReadinessLoader,
    this.openAppSettingsHandler,
  }) : _pushChannel = pushChannel ?? _defaultPushChannel,
       _ringtoneChannel = ringtoneChannel ?? _defaultRingtoneChannel {
    if (_isMobileNative && onStartRinging == null) {
      _pushChannel.setMethodCallHandler(_handleNativeCall);
    }
  }

  static const MethodChannel _defaultPushChannel = MethodChannel(
    'nexus/call_push',
  );
  static const MethodChannel _defaultRingtoneChannel = MethodChannel(
    'nexus/call_ringtone',
  );

  final MethodChannel _pushChannel;
  final MethodChannel _ringtoneChannel;

  // テスト用フック
  final VoidCallback? onStartRinging;
  final VoidCallback? onStopRinging;
  final VoidCallback? onStartRingback;
  final VoidCallback? onStopRingback;
  final void Function(String callId)? onReportCallEnded;
  final Future<PushRegistration?> Function()? initialRegistrationLoader;
  final Future<NativeCallAction?> Function()? pendingActionLoader;
  final Future<bool> Function()? fullScreenPermissionLoader;
  final Future<void> Function()? openFullScreenSettingsHandler;
  final Future<SleepCallReadiness> Function()? sleepCallReadinessLoader;
  final Future<void> Function()? openAppSettingsHandler;

  final StreamController<PushRegistration> _tokenRefreshController =
      StreamController<PushRegistration>.broadcast();
  final StreamController<NativeCallAction> _callActionController =
      StreamController<NativeCallAction>.broadcast();
  final StreamController<Map<String, String>> _foregroundPushController =
      StreamController<Map<String, String>>.broadcast();

  bool _ringing = false;
  bool _ringback = false;
  bool _disposed = false;

  bool get isRinging => _ringing;
  bool get isRingbackPlaying => _ringback;
  Stream<PushRegistration> get tokenRefreshes => _tokenRefreshController.stream;
  Stream<NativeCallAction> get callActions => _callActionController.stream;
  Stream<Map<String, String>> get foregroundPushes =>
      _foregroundPushController.stream;

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onPushTokenRefresh':
        final reg = PushRegistration.tryFromMap(
          call.arguments as Map<Object?, Object?>?,
        );
        if (reg != null) {
          _tokenRefreshController.add(reg);
        }
      case 'onCallAction':
        final action = NativeCallAction.tryFromMap(
          call.arguments as Map<Object?, Object?>?,
        );
        if (action != null) {
          _callActionController.add(action);
        }
      case 'onForegroundPush':
        final raw = call.arguments as Map<Object?, Object?>?;
        if (raw != null) {
          _foregroundPushController.add({
            for (final entry in raw.entries)
              if (entry.key != null && entry.value != null)
                '${entry.key}': '${entry.value}',
          });
        }
    }
    return null;
  }

  /// テストからネイティブの応答・拒否アクションを疑似発火するためのヘルパー。
  @visibleForTesting
  void emitCallAction(NativeCallAction action) {
    if (!_disposed) _callActionController.add(action);
  }

  Future<PushRegistration?> getPushRegistration() async {
    if (initialRegistrationLoader != null) {
      return initialRegistrationLoader!();
    }
    if (!_isMobileNative) return null;
    try {
      final raw = await _pushChannel.invokeMethod<Map<Object?, Object?>>(
        'getPushRegistration',
      );
      return PushRegistration.tryFromMap(raw);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[通話Push] トークン取得に失敗: $e');
      return null;
    }
  }

  Future<NativeCallAction?> consumePendingAction() async {
    if (pendingActionLoader != null) {
      return pendingActionLoader!();
    }
    if (!_isMobileNative) return null;
    try {
      final raw = await _pushChannel.invokeMethod<Map<Object?, Object?>>(
        'consumePendingAction',
      );
      return NativeCallAction.tryFromMap(raw);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[通話Push] ペンディング着信アクション取得に失敗: $e');
      return null;
    }
  }

  Future<void> saveApiConfig({
    required String baseUrl,
    String? authToken,
  }) async {
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('saveApiConfig', {
        'baseUrl': baseUrl,
        'authToken': authToken ?? '',
      });
    } on MissingPluginException {
      // ignore
    } catch (e) {
      debugPrint('[通話Push] API 設定の同期に失敗: $e');
    }
  }

  Future<void> setActiveCallRoom(String? roomId) async {
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('setActiveCallRoom', {
        'roomId': roomId ?? '',
      });
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  Future<void> reportCallConnected(String callId) async {
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('reportCallConnected', {
        'callId': callId,
      });
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  Future<void> reportCallEnded(String callId) async {
    onReportCallEnded?.call(callId);
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('reportCallEnded', {
        'callId': callId,
      });
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  Future<SleepCallReadiness> getSleepCallReadiness() async {
    if (sleepCallReadinessLoader != null) {
      return sleepCallReadinessLoader!();
    }
    if (fullScreenPermissionLoader != null) {
      final ok = await fullScreenPermissionLoader!();
      return SleepCallReadiness(
        notificationsEnabled: true,
        fullScreenIntentAllowed: ok,
        ignoringBatteryOptimizations: true,
      );
    }
    if (!_isMobileNative) return const SleepCallReadiness.ready();
    try {
      final raw = await _pushChannel.invokeMethod<Map<Object?, Object?>>(
        'getSleepCallReadiness',
      );
      if (raw == null) return const SleepCallReadiness.ready();
      return SleepCallReadiness(
        notificationsEnabled: (raw['notificationsEnabled'] as bool?) ?? true,
        fullScreenIntentAllowed:
            (raw['fullScreenIntentAllowed'] as bool?) ?? true,
        ignoringBatteryOptimizations:
            (raw['ignoringBatteryOptimizations'] as bool?) ?? true,
      );
    } on MissingPluginException {
      return const SleepCallReadiness.ready();
    } catch (_) {
      return const SleepCallReadiness.ready();
    }
  }

  Future<void> openAppSettings() async {
    if (openAppSettingsHandler != null) {
      await openAppSettingsHandler!();
      return;
    }
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('openAppSettings');
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  Future<bool> canUseFullScreenIntent() async {
    if (fullScreenPermissionLoader != null) {
      return fullScreenPermissionLoader!();
    }
    if (!_isMobileNative) return true;
    try {
      final ok = await _pushChannel.invokeMethod<bool>(
        'canUseFullScreenIntent',
      );
      return ok ?? true;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> openFullScreenIntentSettings() async {
    if (openFullScreenSettingsHandler != null) {
      await openFullScreenSettingsHandler!();
      return;
    }
    if (!_isMobileNative) return;
    try {
      await _pushChannel.invokeMethod<void>('openFullScreenIntentSettings');
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  void startRinging() {
    if (_ringing || _disposed) return;
    _ringing = true;
    final hook = onStartRinging;
    if (hook != null) {
      hook();
      return;
    }
    if (!_isMobileNative) return;
    unawaited(
      _ringtoneChannel.invokeMethod<void>('startRinging').catchError((
        Object e,
      ) {
        if (e is! MissingPluginException) {
          debugPrint('[通話] 着信音の再生に失敗: $e');
        }
      }),
    );
  }

  void stopRinging() {
    if (!_ringing) return;
    _ringing = false;
    final hook = onStopRinging;
    if (hook != null) {
      hook();
      return;
    }
    if (!_isMobileNative) return;
    unawaited(
      _ringtoneChannel.invokeMethod<void>('stopRinging').catchError((
        Object e,
      ) {
        if (e is! MissingPluginException) {
          debugPrint('[通話] 着信音の停止に失敗: $e');
        }
      }),
    );
  }

  void startRingback() {
    if (_ringback || _disposed) return;
    _ringback = true;
    final hook = onStartRingback;
    if (hook != null) {
      hook();
      return;
    }
    if (!_isMobileNative) return;
    unawaited(
      _ringtoneChannel.invokeMethod<void>('startRingback').catchError((
        Object e,
      ) {
        if (e is! MissingPluginException) {
          debugPrint('[通話] 呼び出し音の再生に失敗: $e');
        }
      }),
    );
  }

  void stopRingback() {
    if (!_ringback) return;
    _ringback = false;
    final hook = onStopRingback;
    if (hook != null) {
      hook();
      return;
    }
    if (!_isMobileNative) return;
    unawaited(
      _ringtoneChannel.invokeMethod<void>('stopRingback').catchError((
        Object e,
      ) {
        if (e is! MissingPluginException) {
          debugPrint('[通話] 呼び出し音の停止に失敗: $e');
        }
      }),
    );
  }

  void dispose() {
    stopRinging();
    stopRingback();
    _disposed = true;
    if (_isMobileNative && onStartRinging == null) {
      _pushChannel.setMethodCallHandler(null);
    }
    unawaited(_tokenRefreshController.close());
    unawaited(_callActionController.close());
    unawaited(_foregroundPushController.close());
  }
}

/// Android 端末でスリープ着信を確実に表示するための権限状態。
@immutable
class SleepCallReadiness {
  const SleepCallReadiness({
    required this.notificationsEnabled,
    required this.fullScreenIntentAllowed,
    required this.ignoringBatteryOptimizations,
  });

  const SleepCallReadiness.ready()
    : notificationsEnabled = true,
      fullScreenIntentAllowed = true,
      ignoringBatteryOptimizations = true;

  final bool notificationsEnabled;
  final bool fullScreenIntentAllowed;
  final bool ignoringBatteryOptimizations;

  bool get needsAnySetting =>
      !notificationsEnabled ||
      !fullScreenIntentAllowed ||
      !ignoringBatteryOptimizations;

  @override
  bool operator ==(Object other) =>
      other is SleepCallReadiness &&
      other.notificationsEnabled == notificationsEnabled &&
      other.fullScreenIntentAllowed == fullScreenIntentAllowed &&
      other.ignoringBatteryOptimizations == ignoringBatteryOptimizations;

  @override
  int get hashCode => Object.hash(
    notificationsEnabled,
    fullScreenIntentAllowed,
    ignoringBatteryOptimizations,
  );
}
