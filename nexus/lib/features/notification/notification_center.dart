import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import 'app_notification.dart';
import 'notification_repository.dart';
import 'system_notifier.dart';

/// ログイン中のユーザーの通知をまとめて扱う窓口。
///
/// - [session] のログイン状態を見ていて、ログインした（起動時にログインが復元された場合も含む）ときに
///   [refresh] する。ログアウトすると未読数を空にする
/// - [refresh]: まだOSの通知として表示していないもの（[NotificationRepository.undelivered]）を
///   [SystemNotifier] で表示して「表示済み」にし、未読数を数え直す
/// - 通知の許可は、ログイン後の最初の [refresh] で1回だけ求める（Android 13 以降は許可ダイアログが出る）
///
/// 未読数が変わると通知されるので、画面は [ListenableBuilder] で購読する。
class NotificationCenter extends ChangeNotifier {
  NotificationCenter({
    required this.repository,
    required this.systemNotifier,
    AuthSession? session,
  }) : _session = session {
    session?.addListener(_onSessionChanged);
    // すでにログイン済み（起動時に復元された）なら、すぐ始める
    _onSessionChanged();
  }

  final NotificationRepository repository;
  final SystemNotifier systemNotifier;
  final AuthSession? _session;

  /// 一度にOSの通知として出す最大件数。長く開かなかった後に、通知が何十件も一斉に出るのを防ぐ。
  /// 超えた分は、アプリの通知一覧にだけ残す（新しいものを優先して出す）
  static const int maxSystemNotificationsPerRefresh = 10;

  String? _userId;
  int _unreadCount = 0;
  bool? _permissionGranted;
  bool _disposed = false;

  /// [refresh] を1つずつ順番に実行するための列（同時に動くと同じ通知を二重に出してしまう）
  Future<void> _queue = Future<void>.value();

  /// 通知を受け取るユーザー。ログアウト中は null
  String? get userId => _userId;

  /// 未読の件数（サイドバーの「通知」のバッジ）
  int get unreadCount => _unreadCount;

  /// OSの通知が許可されているか。まだ確認していなければ null。
  /// false のときも、アプリの通知一覧では確認できる
  bool? get systemPermissionGranted => _permissionGranted;

  void _onSessionChanged() {
    final id = _session?.currentUser?.id;
    if (id == _userId) return;
    _userId = id;
    _unreadCount = 0;
    notifyListeners();
    if (id != null) unawaited(refresh());
  }

  /// 未配信の通知をOSの通知として表示し、未読数を数え直す。
  /// 失敗してもアプリは止めない（ログに残すだけ）
  Future<void> refresh() {
    _queue = _queue.then((_) => _refresh());
    return _queue;
  }

  Future<void> _refresh() async {
    final userId = _userId;
    if (userId == null || _disposed) return;
    try {
      await _ensurePermission();
      final pending = await repository.undelivered(userId);
      if (pending.isNotEmpty) {
        if (_permissionGranted == true) {
          final recent = pending.length > maxSystemNotificationsPerRefresh
              ? pending.sublist(pending.length - maxSystemNotificationsPerRefresh)
              : pending;
          for (final notification in recent) {
            await _show(notification);
          }
        }
        // 許可がなくて出せなかったものも「表示済み」にする。
        // 後から許可したときに、古い通知が一斉に出るのを防ぐ（一覧にはずっと残る）
        await repository.markDelivered([for (final n in pending) n.id]);
      }
      final unread = await repository.unreadCount(userId);
      if (_userId == userId) _unreadCount = unread;
    } catch (e, stack) {
      debugPrint('[通知] 更新に失敗: $e\n$stack');
    }
    if (!_disposed && _userId == userId) notifyListeners();
  }

  Future<void> _show(AppNotification notification) async {
    try {
      await systemNotifier.show(
        id: notification.id,
        title: notification.title,
        body: notification.body,
      );
    } catch (e, stack) {
      // 1件出せなくても、残りは出す
      debugPrint('[通知] OSの通知を出せませんでした: $e\n$stack');
    }
  }

  Future<void> _ensurePermission() async {
    if (_permissionGranted != null) return;
    try {
      await systemNotifier.initialize();
      _permissionGranted = await systemNotifier.requestPermission();
    } catch (e, stack) {
      // OSの通知が使えない環境でも、アプリの通知一覧は使える
      debugPrint('[通知] OSの通知を使えません: $e\n$stack');
      _permissionGranted = false;
    }
  }

  /// 通知の許可をもう一度求める（通知一覧の案内から呼ぶ）。
  /// Android で一度拒否されていると、ダイアログは出ない。端末の設定アプリから許可してもらう
  Future<void> retryPermission() {
    _permissionGranted = null;
    return refresh();
  }

  /// ログイン中のユーザー宛ての通知を新しい順で返す。ログアウト中は空
  Future<List<AppNotification>> notifications() async {
    final userId = _userId;
    if (userId == null) return const [];
    return repository.forUser(userId);
  }

  Future<void> markRead(int id) async {
    final userId = _userId;
    if (userId == null) return;
    await repository.markRead(id, userId: userId);
    await _reloadUnread(userId);
  }

  Future<void> markAllRead() async {
    final userId = _userId;
    if (userId == null) return;
    await repository.markAllRead(userId);
    await _reloadUnread(userId);
  }

  Future<void> _reloadUnread(String userId) async {
    final unread = await repository.unreadCount(userId);
    if (_disposed || _userId != userId) return;
    _unreadCount = unread;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session?.removeListener(_onSessionChanged);
    super.dispose();
  }
}
