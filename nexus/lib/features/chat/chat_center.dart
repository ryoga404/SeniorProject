import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../auth/user.dart';
import '../notification/app_notification.dart';
import '../notification/notification_center.dart';
import '../notification/notification_repository.dart';
import 'chat.dart';
import 'chat_repository.dart';

/// ログイン中のユーザーのチャットをまとめて扱う窓口。
///
/// - [send]: メッセージを送り、相手への通知（[NotificationKind.chatMessage]）を作る。
///   相手はログイン中であれば、[NotificationCenter] の定期更新でほぼリアルタイムにOSの通知が出る
/// - [unreadCount]: 未読メッセージの合計（サイドバーの「チャット」のバッジ）。
///   送信・既読などの変更を [ChatRepository.changes] で受け取り、[pollInterval] を渡したときは
///   一定間隔でも数え直す（別の端末・プロセスからの新着を拾う）
/// - [markRoomRead] / [setActiveRoom]: 会話を開いたときに、既読にしたり、その会話の通知を抑えたりする
///
/// 未読数が変わると通知されるので、画面は [ListenableBuilder] で購読する。
class ChatCenter extends ChangeNotifier {
  ChatCenter({
    required this.repository,
    required this.notifications,
    AuthSession? session,
    this.notificationCenter,
    this.pollInterval,
  }) : _session = session {
    repository.changes.addListener(_onRepositoryChanged);
    session?.addListener(_onSessionChanged);
    // すでにログイン済み（起動時に復元された）なら、すぐ始める
    _onSessionChanged();
  }

  final ChatRepository repository;

  /// 相手への通知を作る先
  final NotificationRepository notifications;

  /// OSの通知・通知の既読を扱う窓口。省略すると、会話を開いても通知の既読・抑制はしない
  final NotificationCenter? notificationCenter;

  /// ログイン中に未読数を数え直す間隔。null なら繰り返さない（テストでは省略する）
  final Duration? pollInterval;

  final AuthSession? _session;

  String? _userId;
  int _unreadCount = 0;
  bool _disposed = false;
  bool _pollingPaused = false;
  Timer? _timer;
  Timer? _presenceTimer;
  bool _presenceForeground = true;
  Set<String> _onlineUserIds = const {};

  /// ログイン中のユーザー。ログアウト中は null
  String? get userId => _userId;

  /// 未読メッセージの合計
  int get unreadCount => _unreadCount;

  /// オンラインであることを確認できたユーザーID
  Set<String> get onlineUserIds => Set.unmodifiable(_onlineUserIds);

  bool isOnline(String userId) => userId == _userId
      ? _presenceForeground
      : _onlineUserIds.contains(userId);

  void _onSessionChanged() {
    final id = _session?.currentUser?.id;
    if (id == _userId) return;
    final previousId = _userId;
    _userId = id;
    _unreadCount = 0;
    _restartTimer();
    if (previousId != null) unawaited(_markPresenceOffline(previousId));
    _onlineUserIds = const {};
    _restartPresenceTimer();
    notifyListeners();
    if (id != null) unawaited(refresh());
  }

  void _onRepositoryChanged() => unawaited(refresh());

  /// アプリがバックグラウンドの間は定期更新を止め、Aurora Serverless の自動一時停止を妨げないようにする
  void setPollingPaused(bool paused) {
    if (_pollingPaused == paused) return;
    _pollingPaused = paused;
    _restartTimer();
    if (!paused && _userId != null) unawaited(refresh());
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    final interval = pollInterval;
    if (interval == null || _userId == null || _disposed || _pollingPaused) return;
    _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
  }

  /// アプリが前面にあるか。通話中の通常ポーリング停止とは独立して扱う。
  void setPresenceForeground(bool foreground) {
    if (_presenceForeground == foreground) return;
    _presenceForeground = foreground;
    _restartPresenceTimer();
    if (!foreground) {
      final id = _userId;
      if (id != null) unawaited(_markPresenceOffline(id));
      if (_onlineUserIds.isNotEmpty) {
        _onlineUserIds = const {};
      }
    }
    notifyListeners();
  }

  void _restartPresenceTimer() {
    _presenceTimer?.cancel();
    _presenceTimer = null;
    final id = _userId;
    if (id == null || !_presenceForeground || _disposed) return;
    unawaited(_refreshPresence(id));
    _presenceTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshPresence(id)),
    );
  }

  Future<void> _refreshPresence(String userId) async {
    if (_disposed || !_presenceForeground || _userId != userId) return;
    try {
      await repository.heartbeatPresence(userId);
      final online = await repository.onlineUserIds(userId);
      if (_disposed || !_presenceForeground || _userId != userId) return;
      if (!setEquals(online, _onlineUserIds)) {
        _onlineUserIds = online;
        notifyListeners();
      }
    } catch (e, stack) {
      debugPrint('[チャット] オンライン状態の更新に失敗: $e\n$stack');
      if (!_disposed && _userId == userId && _onlineUserIds.isNotEmpty) {
        _onlineUserIds = const {};
        notifyListeners();
      }
    }
  }

  Future<void> _markPresenceOffline(String userId) async {
    try {
      await repository.markPresenceOffline(userId);
    } catch (e, stack) {
      debugPrint('[チャット] オフライン状態の更新に失敗: $e\n$stack');
    }
  }

  /// 未読数を数え直す。失敗してもアプリは止めない
  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || _disposed) return;
    try {
      final unread = await repository.unreadTotal(userId);
      if (_disposed || _userId != userId || unread == _unreadCount) return;
      _unreadCount = unread;
      notifyListeners();
    } catch (e, stack) {
      debugPrint('[チャット] 未読数の更新に失敗: $e\n$stack');
    }
  }

  /// メッセージを送り、他の参加者への通知を作る。送ったメッセージを返す。
  ///
  /// グループでは、送った本人以外のメンバー全員に通知する。
  ///
  /// [image] を渡すと画像つきで送る（本文は空でもよい）。通知には「[画像]」と出る。
  /// 空・長すぎ・画像が使えないときは [InvalidChatInputException]、参加者でなければ [ChatRoomAccessException]。
  /// 通知を作れなくても、メッセージは送れたものとして扱う（ログに残すだけ）
  Future<ChatMessage> send({
    required AppUser sender,
    required String roomId,
    required String body,
    ChatImage? image,
    ChatFile? file,
  }) async {
    final message = await repository.send(
      roomId: roomId,
      senderId: sender.id,
      body: body,
      image: image,
      file: file,
    );
    try {
      // 送った本人以外の参加者全員に通知する（1対1なら相手1人、グループなら他のメンバー全員）
      final info = await repository.roomInfo(roomId, userId: sender.id);
      final recipients = [
        for (final id in info.memberIds)
          if (id != sender.id) id,
      ];
      // 通知にはファイル名を出さない（ロック画面などで見えるため）
      final preview = chatNotificationPreview(message);
      await notifications.addAll([
        for (final recipientId in recipients)
          NewNotification(
            userId: recipientId,
            kind: NotificationKind.chatMessage,
            refId: roomId,
            // グループは、グループ名を見出しにして、誰の発言かを本文の先頭に付ける
            title: info.isGroup ? info.name : sender.displayName,
            body: info.isGroup ? '${sender.displayName}: $preview' : preview,
          ),
      ]);
    } catch (e, stack) {
      debugPrint('[チャット] 相手への通知を作れませんでした: $e\n$stack');
    }
    return message;
  }

  /// 自分が送ったメッセージの本文を編集する。更新後のメッセージを返す。
  ///
  /// 相手への通知は新しく作らない（編集のたびに通知が鳴らないように）。相手の画面には、
  /// 開いていれば数秒以内に編集内容が反映される。
  /// 自分が送ったものではない・無いときは [ChatEditNotAllowedException]、
  /// 空・長すぎるときは [InvalidChatInputException]
  Future<ChatMessage> edit({
    required AppUser sender,
    required int messageId,
    required String body,
  }) {
    return repository.edit(
      messageId: messageId,
      userId: sender.id,
      body: body,
    );
  }

  /// 自分が送ったメッセージの送信を取り消す。
  Future<ChatMessage> withdraw({
    required AppUser sender,
    required int messageId,
  }) {
    return repository.withdraw(messageId: messageId, userId: sender.id);
  }

  /// いま画面で開いている会話を伝える（閉じたら null）。
  /// その会話に届いた通知は、OSの通知を出さずに既読にする
  void setActiveRoom(String? roomId) =>
      notificationCenter?.setActiveChatRoom(roomId);

  /// 会話 [roomId] を閉じたことを伝える（いま開いている会話が [roomId] のときだけ解除）
  void clearActiveRoom(String roomId) =>
      notificationCenter?.clearActiveChatRoom(roomId);

  /// 会話をいちばん新しいメッセージまで読んだことにして、その会話の通知も既読にする
  Future<void> markRoomRead(String roomId) async {
    final userId = _userId;
    if (userId == null) return;
    await repository.markRead(roomId: roomId, userId: userId);
    await notificationCenter?.markChatRoomRead(roomId);
    await refresh();
  }

  /// 会話を自分の一覧から消して、その会話の通知も既読にする
  Future<void> hideRoom(String roomId, {required String userId}) async {
    await repository.hideRoom(roomId: roomId, userId: userId);
    try {
      await notificationCenter?.markChatRoomRead(roomId);
    } catch (e, stack) {
      // 一覧からは消せているので、通知の既読の失敗はログに残すだけ
      debugPrint('[チャット] 通知の既読に失敗: $e\n$stack');
    }
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _presenceTimer?.cancel();
    final id = _userId;
    if (id != null) unawaited(_markPresenceOffline(id));
    repository.changes.removeListener(_onRepositoryChanged);
    _session?.removeListener(_onSessionChanged);
    super.dispose();
  }
}
