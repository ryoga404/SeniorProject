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
  /// [pollInterval] を渡すと、ログインしている間その間隔で [refresh] を繰り返す。
  /// 別の端末・プロセスが作った通知（チャットの新着など）を、ほぼリアルタイムで受け取るためのもの。
  /// 省略すると繰り返さない（テストでは省略する）
  NotificationCenter({
    required this.repository,
    required this.systemNotifier,
    AuthSession? session,
    this.pollInterval,
  }) : _session = session {
    session?.addListener(_onSessionChanged);
    // すでにログイン済み（起動時に復元された）なら、すぐ始める
    _onSessionChanged();
  }

  final NotificationRepository repository;
  final SystemNotifier systemNotifier;
  final AuthSession? _session;

  /// ログイン中に [refresh] を繰り返す間隔。null なら繰り返さない
  final Duration? pollInterval;

  final StreamController<AppNotification> _liveNotifications =
      StreamController<AppNotification>.broadcast();

  /// アプリが前面で開いている間に新しく受け取った通知。過去分は流さない。
  Stream<AppNotification> get liveNotifications => _liveNotifications.stream;

  /// 一度にOSの通知として出す最大件数。長く開かなかった後に、通知が何十件も一斉に出るのを防ぐ。
  /// 超えた分は、アプリの通知一覧にだけ残す（新しいものを優先して出す）
  static const int maxSystemNotificationsPerRefresh = 10;

  String? _userId;
  int _unreadCount = 0;
  bool? _permissionGranted;
  bool _disposed = false;
  bool _pollingPaused = false;
  bool _liveBaselineReady = false;
  final Set<int> _seenLiveNotificationIds = {};
  Timer? _timer;

  /// いま画面で開いているチャットの会話のID。その会話の新着通知は、OSの通知を出さず既読にする
  String? _activeChatRoomId;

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
    _activeChatRoomId = null;
    _liveBaselineReady = false;
    _seenLiveNotificationIds.clear();
    _restartTimer();
    notifyListeners();
    if (id != null) unawaited(refresh());
  }

  /// アプリがバックグラウンドの間は定期更新を止め、Aurora Serverless の自動一時停止を妨げないようにする
  void setPollingPaused(bool paused) {
    if (_pollingPaused == paused) return;
    _pollingPaused = paused;
    // 前景へ戻った直後の取得を基準にし、バックグラウンド中の通知は表示しない。
    _liveBaselineReady = false;
    _seenLiveNotificationIds.clear();
    _restartTimer();
    if (!paused && _userId != null) unawaited(refresh());
  }

  /// ログインしている間だけ、[pollInterval] ごとに [refresh] する
  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    final interval = pollInterval;
    if (interval == null || _userId == null || _disposed || _pollingPaused) return;
    _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
  }

  /// 画面で開いているチャットの会話を伝える（閉じたら null）。
  ///
  /// 開いている会話に届いた通知は、画面ですでに見えているので、OSの通知を出さずに既読にする
  void setActiveChatRoom(String? roomId) {
    _activeChatRoomId = roomId;
  }

  /// 会話 [roomId] を閉じたことを伝える。いま開いている会話が [roomId] のときだけ解除する。
  ///
  /// 会話を切り替えるときは、新しい画面の開始が古い画面の破棄より先に起きる。
  /// 無条件に null に戻すと、新しい会話の設定を消してしまうので、こちらを使う
  void clearActiveChatRoom(String roomId) {
    if (_activeChatRoomId == roomId) _activeChatRoomId = null;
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
      final permissionBefore = _permissionGranted;
      await _ensurePermission();
      final pending = await repository.undelivered(userId);
      if (_pollingPaused) {
        _liveBaselineReady = false;
        _seenLiveNotificationIds.clear();
      } else if (_liveBaselineReady) {
        for (final notification in pending) {
          if (_seenLiveNotificationIds.add(notification.id) &&
              _isLiveToastKind(notification.kind) &&
              !(notification.kind == NotificationKind.chatMessage &&
                  notification.refId == _activeChatRoomId)) {
            _liveNotifications.add(notification);
          }
        }
      } else {
        _seenLiveNotificationIds.addAll(pending.map((n) => n.id));
        _liveBaselineReady = true;
      }
      if (pending.isNotEmpty) {
        // 開いている会話の通知は、OSの通知を出さずに既読にする
        final activeRoom = _activeChatRoomId;
        final hidden = [
          for (final n in pending)
            if (activeRoom != null &&
                n.kind == NotificationKind.chatMessage &&
                n.refId == activeRoom)
              n,
        ];
        final visible = [
          for (final n in pending)
            if (!hidden.contains(n)) n,
        ];
        if (hidden.isNotEmpty) {
          await repository.markReadByRef(
            userId,
            kind: NotificationKind.chatMessage,
            refId: activeRoom!,
          );
        }
        if (visible.isNotEmpty && _permissionGranted == true) {
          final recent = visible.length > maxSystemNotificationsPerRefresh
              ? visible.sublist(
                  visible.length - maxSystemNotificationsPerRefresh,
                )
              : visible;
          for (final notification in recent) {
            await _show(notification);
          }
        }
        // 許可がなくて出せなかったものも「表示済み」にする。
        // 後から許可したときに、古い通知が一斉に出るのを防ぐ（一覧にはずっと残る）
        await repository.markDelivered([for (final n in pending) n.id]);
      }
      final unread = await repository.unreadCount(userId);
      if (_userId == userId) {
        final changed = unread != _unreadCount;
        _unreadCount = unread;
        // 定期更新では、何も変わらないのに画面を作り直さない
        if (!changed && pending.isEmpty && permissionBefore == _permissionGranted) {
          return;
        }
      }
    } catch (e, stack) {
      debugPrint('[通知] 更新に失敗: $e\n$stack');
    }
    if (!_disposed && _userId == userId) notifyListeners();
  }

  bool _isLiveToastKind(NotificationKind kind) => switch (kind) {
    NotificationKind.chatMessage ||
    NotificationKind.classPostCreated ||
    NotificationKind.classPostComment ||
    NotificationKind.classReplyReply ||
    NotificationKind.classReaction => true,
    _ => false,
  };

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

  Future<void> deleteRead() async {
    final userId = _userId;
    if (userId == null) return;
    await repository.deleteRead(userId);
  }

  Future<void> delete(int id) async {
    final userId = _userId;
    if (userId == null) return;
    await repository.delete(id, userId: userId);
    await _reloadUnread(userId);
  }

  /// チャットの会話 [roomId] の通知をまとめて既読にする（会話を開いたときに呼ぶ）
  Future<void> markChatRoomRead(String roomId) async {
    final userId = _userId;
    if (userId == null) return;
    await repository.markReadByRef(
      userId,
      kind: NotificationKind.chatMessage,
      refId: roomId,
    );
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
    _timer?.cancel();
    unawaited(_liveNotifications.close());
    _session?.removeListener(_onSessionChanged);
    super.dispose();
  }
}
