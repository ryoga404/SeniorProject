import 'package:flutter/foundation.dart';

/// 端末のOSの通知（Android の通知、Linux のデスクトップ通知）を出す窓口。
///
/// 実機では [LocalSystemNotifier]（`local_system_notifier.dart`）、
/// 対応していない環境（Web・iOS など）やテストでは [NoopSystemNotifier] /
/// [RecordingSystemNotifier] を使う。
abstract class SystemNotifier {
  /// 使う前に1回呼ぶ。失敗したら例外（呼び出し側は「通知は出せない」として扱う）
  Future<void> initialize();

  /// 通知の許可を求める。許可されていれば true。
  ///
  /// - Android 13 以降: 初回は許可ダイアログを出す。一度拒否されると、以降は出さずに false を返す
  ///   （端末の設定アプリから許可してもらう必要がある）
  /// - Android 12 以前・Linux: 許可は要らないので true
  Future<bool> requestPermission();

  /// 通知を1件出す。[id] が同じ通知は置き換わる
  Future<void> show({required int id, required String title, required String body});
}

/// この環境でOSの通知を出せるか。いまは Android と Linux だけ対応（Web は対象外）
bool get isSystemNotificationSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.linux);

/// 何もしない実装。OSの通知に対応していない環境用（アプリ内の通知一覧だけが使える）
class NoopSystemNotifier implements SystemNotifier {
  const NoopSystemNotifier();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {}
}

/// 出した通知を覚えておくだけの実装。テスト用
class RecordingSystemNotifier implements SystemNotifier {
  RecordingSystemNotifier({this.permissionGranted = true});

  /// [requestPermission] が返す値。テストで拒否された状態を作るときに false にする
  bool permissionGranted;

  int initializeCount = 0;
  int permissionRequestCount = 0;

  /// 出した通知（出した順）
  final List<ShownSystemNotification> shown = [];

  @override
  Future<void> initialize() async => initializeCount++;

  @override
  Future<bool> requestPermission() async {
    permissionRequestCount++;
    return permissionGranted;
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    shown.add(ShownSystemNotification(id: id, title: title, body: body));
  }
}

/// [RecordingSystemNotifier] が覚えている、出した通知1件
class ShownSystemNotification {
  const ShownSystemNotification({
    required this.id,
    required this.title,
    required this.body,
  });

  final int id;
  final String title;
  final String body;
}
