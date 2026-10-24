import 'package:flutter/foundation.dart';

import 'chat.dart';

/// チャットの保存先。会話（1対1）・参加者の既読位置・メッセージを持つ。
///
/// 通常は [SqfliteChatRepository]（端末内のSQLite）を使い、テストではメモリ上の
/// [InMemoryChatRepository] を使う。サーバーのDBに移すときは、同じインターフェースの実装を差し替える。
abstract class ChatRepository {
  /// このプロセスの中で、送信・既読などがあったときに通知される。
  ///
  /// 画面はこれを購読して、すぐに表示を更新する。別の端末・別のプロセスからの変更は通知されないので、
  /// 画面側が一定間隔で読み直して補う（ポーリング）。
  Listenable get changes;

  /// [userId] と [partnerId] の1対1の会話を開く。無ければ作る（何度呼んでも同じ会話）。
  /// 会話のIDを返す。
  ///
  /// 自分自身なら [ChatWithSelfException]、相手が登録されていなければ [ChatUserNotFoundException]
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  });

  /// [roomId] の会話での、[userId] から見た相手のユーザーID。
  /// 参加者でなければ [ChatRoomAccessException]
  Future<String> partnerOf({required String roomId, required String userId});

  /// [userId] の会話一覧。メッセージが1件以上ある会話だけを、最後のメッセージが新しい順で返す
  Future<List<ChatRoomSummary>> rooms(String userId);

  /// [roomId] のメッセージを古い順で返す。参加者でなければ [ChatRoomAccessException]。
  ///
  /// [afterId] を渡すと、そのIDより新しいものだけ（新着の取得用）。
  /// 渡さないときは、新しい方から最大 [limit] 件（古い順に並べて返す）
  Future<List<ChatMessage>> messages(
    String roomId, {
    required String userId,
    int? afterId,
    int limit = 200,
  });

  /// メッセージを送る。参加者でなければ [ChatRoomAccessException]、
  /// 空・長すぎれば [InvalidChatInputException]。送った本人は、その会話を読んだ扱いになる
  Future<ChatMessage> send({
    required String roomId,
    required String senderId,
    required String body,
  });

  /// [userId] が [roomId] をいちばん新しいメッセージまで読んだことにする。
  /// 参加者でなければ [ChatRoomAccessException]
  Future<void> markRead({required String roomId, required String userId});

  /// [userId] の未読メッセージ（相手が送ったもの）の合計
  Future<int> unreadTotal(String userId);
}

/// [ChatRepository.changes] の実装用。変更があったことを購読者に知らせる
class ChatChangeSignal extends ChangeNotifier {
  void changed() => notifyListeners();
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemoryChatRepository implements ChatRepository {
  /// [now] はテスト用（送信時刻に使う）
  InMemoryChatRepository({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final ChatChangeSignal _signal = ChatChangeSignal();

  /// 会話ID → 参加者2人
  final Map<String, List<String>> _members = {};

  /// '会話ID|ユーザーID' → 最後に読んだメッセージID
  final Map<String, int> _lastRead = {};
  final List<ChatMessage> _messages = [];
  int _nextId = 1;

  String _key(String roomId, String userId) => '$roomId|$userId';

  void _requireMember(String roomId, String userId) {
    if (!(_members[roomId]?.contains(userId) ?? false)) {
      throw const ChatRoomAccessException();
    }
  }

  @override
  Listenable get changes => _signal;

  @override
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  }) async {
    if (userId == partnerId) throw const ChatWithSelfException();
    if (partnerId.trim().isEmpty) throw const ChatUserNotFoundException();
    final roomId = directRoomId(userId, partnerId);
    _members.putIfAbsent(roomId, () => [userId, partnerId]);
    _lastRead.putIfAbsent(_key(roomId, userId), () => 0);
    _lastRead.putIfAbsent(_key(roomId, partnerId), () => 0);
    return roomId;
  }

  @override
  Future<String> partnerOf({
    required String roomId,
    required String userId,
  }) async {
    _requireMember(roomId, userId);
    return _members[roomId]!.firstWhere((id) => id != userId);
  }

  @override
  Future<List<ChatRoomSummary>> rooms(String userId) async {
    final result = <ChatRoomSummary>[];
    for (final entry in _members.entries) {
      if (!entry.value.contains(userId)) continue;
      final roomMessages = _messages.where((m) => m.roomId == entry.key);
      if (roomMessages.isEmpty) continue;
      final lastRead = _lastRead[_key(entry.key, userId)] ?? 0;
      result.add(
        ChatRoomSummary(
          roomId: entry.key,
          partnerId: entry.value.firstWhere((id) => id != userId),
          lastMessage: roomMessages.last,
          unreadCount: roomMessages
              .where((m) => m.id > lastRead && m.senderId != userId)
              .length,
        ),
      );
    }
    result.sort((a, b) => b.lastMessage.id.compareTo(a.lastMessage.id));
    return result;
  }

  @override
  Future<List<ChatMessage>> messages(
    String roomId, {
    required String userId,
    int? afterId,
    int limit = 200,
  }) async {
    _requireMember(roomId, userId);
    final all = _messages.where((m) => m.roomId == roomId).toList();
    if (afterId != null) {
      return all.where((m) => m.id > afterId).take(limit).toList();
    }
    return all.length > limit ? all.sublist(all.length - limit) : all;
  }

  @override
  Future<ChatMessage> send({
    required String roomId,
    required String senderId,
    required String body,
  }) async {
    final text = validateChatBody(body);
    _requireMember(roomId, senderId);
    final message = ChatMessage(
      id: _nextId++,
      roomId: roomId,
      senderId: senderId,
      body: text,
      sentAt: _now(),
    );
    _messages.add(message);
    _lastRead[_key(roomId, senderId)] = message.id;
    _signal.changed();
    return message;
  }

  @override
  Future<void> markRead({
    required String roomId,
    required String userId,
  }) async {
    _requireMember(roomId, userId);
    final latest = _messages
        .where((m) => m.roomId == roomId)
        .fold<int>(0, (max, m) => m.id > max ? m.id : max);
    final key = _key(roomId, userId);
    if (latest > (_lastRead[key] ?? 0)) {
      _lastRead[key] = latest;
      _signal.changed();
    }
  }

  @override
  Future<int> unreadTotal(String userId) async {
    var total = 0;
    for (final entry in _members.entries) {
      if (!entry.value.contains(userId)) continue;
      final lastRead = _lastRead[_key(entry.key, userId)] ?? 0;
      total += _messages
          .where(
            (m) =>
                m.roomId == entry.key &&
                m.id > lastRead &&
                m.senderId != userId,
          )
          .length;
    }
    return total;
  }
}
