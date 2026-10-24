import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'system_notifier.dart';

/// Android と Linux で、実際にOSの通知を出す実装（`flutter_local_notifications`）。
///
/// 対応していない環境（Web・iOS など）では使わず、[NoopSystemNotifier] にすること
/// （[isSystemNotificationSupported] で判定する）。
///
/// - Android: 通知の権限（`POST_NOTIFICATIONS`、Android 13 以降は実行時に許可が要る）を
///   [requestPermission] で求める。権限の宣言は `android/app/src/main/AndroidManifest.xml`
/// - Linux: 許可は不要。デスクトップの通知デーモン（D-Bus の org.freedesktop.Notifications）に送る
class LocalSystemNotifier implements SystemNotifier {
  LocalSystemNotifier();

  /// 時間割の変更を知らせる通知のチャンネル（Android 8 以降は、通知は必ずチャンネルに属する）
  static const String _channelId = 'timetable_changes';
  static const String _channelName = '時間割の変更';
  static const String _channelDescription = '所属するクラスの時間割が追加・更新されたときの通知';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      linux: LinuxInitializationSettings(defaultActionName: '開く'),
    );
    await _plugin.initialize(settings);
    _initialized = true;
  }

  @override
  Future<bool> requestPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      // Linux には通知の許可の仕組みがない
      return true;
    }
    final android = _android;
    if (android == null) return false;
    // Android 12 以前は許可が要らず true が返る。13 以降は未許可なら許可ダイアログを出す
    final granted = await android.requestNotificationsPermission();
    return granted ?? await android.areNotificationsEnabled() ?? false;
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) {
    return _plugin.show(
      id,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          // 本文が複数行でも、通知を開いたときに全文が読めるようにする
          styleInformation: BigTextStyleInformation(body),
        ),
        linux: const LinuxNotificationDetails(),
      ),
    );
  }
}
