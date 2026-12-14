import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'chat.dart';

/// チャットの保存先。会話（1対1・グループ）・参加者の既読位置・メッセージを持つ。
///
/// 通常は `ApiChatRepository`（AWS バックエンド）を使い、テストではメモリ上の
/// [InMemoryChatRepository] を使う。
abstract class ChatRepository {
  /// このプロセスの中で、送信・既読などがあったときに通知される。
  ///
  /// 画面はこれを購読して、すぐに表示を更新する。別の端末・別のプロセスからの変更は通知されないので、
  /// 画面側が一定間隔で読み直して補う（ポーリング）。
  Listenable get changes;

  /// アプリが前面で利用中であることをサーバーに知らせる。
  Future<void> heartbeatPresence(String userId);

  /// 明示的にバックグラウンドへ移ったときのオンライン状態を解除する。
  Future<void> markPresenceOffline(String userId);

  /// オンライン状態のユーザーIDを返す。
  Future<Set<String>> onlineUserIds(String userId);

  /// [userId] と [partnerId] の1対1の会話を開く。無ければ作る（何度呼んでも同じ会話）。
  /// 会話のIDを返す。
  ///
  /// 自分自身なら [ChatWithSelfException]、相手が登録されていなければ [ChatUserNotFoundException]
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  });

  /// グループの会話を新しく作り、会話のIDを返す（同じメンバー・同じ名前でも、呼ぶたびに別の会話になる）。
  ///
  /// [creatorId] が作った人で、[memberIds] は参加させる人（作った人を含めても含めなくてもよい。
  /// 重複は除く）。作った人のほかに [kMinChatGroupOtherMembers] 人以上が必要。
  /// グループ名が空・長すぎる、人数が足りない・多すぎるときは [InvalidChatInputException]、
  /// 登録されていないユーザーがいれば [ChatUserNotFoundException]
  Future<String> createGroupRoom({
    required String creatorId,
    required String name,
    required Iterable<String> memberIds,
  });

  /// [roomId] の会話の情報（種類・グループ名・参加者）。
  /// 参加者でなければ [ChatRoomAccessException]
  Future<ChatRoomInfo> roomInfo(String roomId, {required String userId});

  /// 1対1の会話 [roomId] での、[userId] から見た相手のユーザーID。
  /// 参加者でない・グループの会話なら [ChatRoomAccessException]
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
  /// 空・長すぎれば [InvalidChatInputException]。送った本人は、その会話を読んだ扱いになる。
  ///
  /// [image] を渡すと画像つきで送る（1メッセージ1枚。本文は空でもよい）。
  /// 画像が空・大きすぎる・対応していない形式なら [InvalidChatInputException]
  ///
  /// [file] を渡すと、画像以外のファイルつきで送る（1メッセージ1件。本文は空でもよい）。
  /// 画像とファイルは同時には送れない。ファイルが空・大きすぎる（[kMaxChatFileBytes]）ときは
  /// [InvalidChatInputException]
  Future<ChatMessage> send({
    required String roomId,
    required String senderId,
    required String body,
    ChatImage? image,
    ChatFile? file,
  });

  /// メッセージに添えられたファイル（画像以外）の中身。ファイルが無ければ null。
  /// メッセージが無い・会話の参加者でなければ [ChatRoomAccessException]
  Future<ChatFile?> file(int messageId, {required String userId});

  /// 自分が送ったメッセージの本文を書き換える。編集した時刻（[ChatMessage.editedAt]）が付く。
  /// 画像は差し替えられない（本文だけ）。
  ///
  /// メッセージが無い・自分が送ったものではないときは [ChatEditNotAllowedException]、
  /// 本文が空（画像つきなら空でもよい）・長すぎれば [InvalidChatInputException]。
  /// 本文が変わらないときは何もしない（編集済みにもならない）。更新後のメッセージを返す
  Future<ChatMessage> edit({
    required int messageId,
    required String userId,
    required String body,
  });

  /// 自分が送ったメッセージの送信を取り消す。会話には取り消し済みの表示を残す。
  ///
  /// メッセージが無い・自分が送ったものではない・既に取り消し済みなら
  /// [ChatWithdrawNotAllowedException]
  Future<ChatMessage> withdraw({
    required int messageId,
    required String userId,
  });

  /// [roomId] のメッセージのうち、[after] より後に編集されたものを返す（新着の取得では拾えない、
  /// 他の人の編集を画面に反映するため）。参加者でなければ [ChatRoomAccessException]
  Future<List<ChatMessage>> editedMessages(
    String roomId, {
    required String userId,
    required DateTime after,
  });

  /// メッセージに添えられた画像の中身。画像が無ければ null。
  /// メッセージが無い・会話の参加者でなければ [ChatRoomAccessException]
  Future<ChatImage?> image(int messageId, {required String userId});

  /// [userId] が [roomId] をいちばん新しいメッセージまで読んだことにする。
  /// 参加者でなければ [ChatRoomAccessException]
  Future<void> markRead({required String roomId, required String userId});

  /// [roomId] の参加者ごとの「最後に読んだメッセージID」（ユーザーID → メッセージID）。
  /// 既読マーク（目のマーク）用。自分を含む。参加者でなければ [ChatRoomAccessException]。
  ///
  /// 既定では空（既読の情報を持たない実装では、既読マークは出ない）
  Future<Map<String, int>> readPositions(
    String roomId, {
    required String userId,
  }) async =>
      const {};

  /// [userId] の未読メッセージ（他の人が送ったもの）の合計
  Future<int> unreadTotal(String userId);

  /// [roomId] を [userId] の会話一覧から消す。他の参加者には影響しない。
  ///
  /// メッセージは残り、新しいメッセージが送られると一覧に再び出る。消した時点までは既読になる。
  /// 参加者でなければ [ChatRoomAccessException]
  Future<void> hideRoom({required String roomId, required String userId});

  // ---- グループの管理 ----
  // いずれもグループの参加者だけができる。参加者でない・1対1の会話なら [ChatRoomAccessException]。
  // 変更したら [changes] で通知される。

  /// [memberIds] のユーザーをグループに招待する（すでにいる人・重複は無視）。
  ///
  /// 招待された人は、招待された時点より前のメッセージを読んだ扱いになる（未読に数えない）。
  /// 登録されていないユーザーがいれば [ChatUserNotFoundException]、
  /// 人数が [kMaxChatGroupMembers] を超えるなら [InvalidChatInputException]
  Future<void> addGroupMembers({
    required String roomId,
    required String userId,
    required Iterable<String> memberIds,
  });

  /// [memberId] をグループから外す。できるのはグループを作った人だけで、それ以外は
  /// [ChatGroupPermissionException]。作った人自身は外せず、外したあとの人数が
  /// [kMinChatGroupMembersAfterRemoval] 未満になるときも [InvalidChatInputException]
  Future<void> removeGroupMember({
    required String roomId,
    required String userId,
    required String memberId,
  });

  /// グループ名を変える。空・長すぎるときは [InvalidChatInputException]
  Future<void> renameGroup({
    required String roomId,
    required String userId,
    required String name,
  });

  /// [userId] 自身がグループから退出する。グループの参加者なら誰でもできる。
  ///
  /// 退出すると、会話一覧に出なくなり、メッセージも読めなくなる（以降は [ChatRoomAccessException]）。
  /// 作成者が退出したときは、残ったメンバーのうち先頭の人が新しい作成者になる
  /// （メンバーを外す権限が引き継がれる）。1対1の会話・参加者でないときは [ChatRoomAccessException]
  Future<void> leaveGroup({required String roomId, required String userId});

  /// グループのアイコン画像（PNG）。設定していなければ null
  Future<Uint8List?> groupIcon(String roomId, {required String userId});

  /// グループのアイコンを設定する（すでにあれば上書き）。画像は呼び出し側で縮小しておく。
  /// 空・大きすぎる画像は [InvalidChatInputException]
  Future<void> setGroupIcon({
    required String roomId,
    required String userId,
    required Uint8List image,
  });

  /// グループのアイコンを消す（設定していなくても何も起きない）
  Future<void> removeGroupIcon({
    required String roomId,
    required String userId,
  });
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

  /// 会話ID → 会話の情報（参加者を含む）
  final Map<String, ChatRoomInfo> _rooms = {};

  /// user ID → 最後に前面利用を確認した時刻
  final Map<String, DateTime> _presence = {};

  /// '会話ID|ユーザーID' → 最後に読んだメッセージID
  final Map<String, int> _lastRead = {};

  /// '会話ID|ユーザーID' → 一覧から消した時点の最新メッセージID
  final Map<String, int> _hidden = {};
  final List<ChatMessage> _messages = [];

  /// メッセージID → 添付画像
  final Map<int, ChatImage> _images = {};

  /// メッセージID → 添付ファイル（画像以外）
  final Map<int, ChatFile> _files = {};

  /// グループの会話ID → アイコン画像
  final Map<String, Uint8List> _groupIcons = {};
  int _nextId = 1;

  String _key(String roomId, String userId) => '$roomId|$userId';

  ChatRoomInfo _requireMember(String roomId, String userId) {
    final info = _rooms[roomId];
    if (info == null || !info.memberIds.contains(userId)) {
      throw const ChatRoomAccessException();
    }
    return info;
  }

  @override
  Listenable get changes => _signal;

  @override
  Future<void> heartbeatPresence(String userId) async {
    _presence[userId] = _now();
  }

  @override
  Future<void> markPresenceOffline(String userId) async {
    _presence.remove(userId);
  }

  @override
  Future<Set<String>> onlineUserIds(String userId) async {
    final cutoff = _now().subtract(const Duration(seconds: 90));
    _presence.removeWhere((_, lastSeen) => lastSeen.isBefore(cutoff));
    return {
      for (final entry in _presence.entries)
        if (entry.key != userId) entry.key,
    };
  }

  @override
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  }) async {
    if (userId == partnerId) throw const ChatWithSelfException();
    if (partnerId.trim().isEmpty) throw const ChatUserNotFoundException();
    final roomId = directRoomId(userId, partnerId);
    _rooms.putIfAbsent(
      roomId,
      () => ChatRoomInfo(
        roomId: roomId,
        kind: ChatRoomKind.direct,
        memberIds: [userId, partnerId],
      ),
    );
    _lastRead.putIfAbsent(_key(roomId, userId), () => 0);
    _lastRead.putIfAbsent(_key(roomId, partnerId), () => 0);
    return roomId;
  }

  @override
  Future<String> createGroupRoom({
    required String creatorId,
    required String name,
    required Iterable<String> memberIds,
  }) async {
    final groupName = validateChatGroupName(name);
    final members = validateChatGroupMembers(
      creatorId: creatorId,
      memberIds: memberIds,
    );
    final roomId = newGroupRoomId();
    _rooms[roomId] = ChatRoomInfo(
      roomId: roomId,
      kind: ChatRoomKind.group,
      memberIds: members,
      name: groupName,
      createdBy: creatorId,
    );
    for (final id in members) {
      _lastRead[_key(roomId, id)] = 0;
    }
    return roomId;
  }

  @override
  Future<ChatRoomInfo> roomInfo(String roomId, {required String userId}) async {
    return _requireMember(roomId, userId);
  }

  @override
  Future<String> partnerOf({
    required String roomId,
    required String userId,
  }) async {
    final partnerId = _requireMember(roomId, userId).partnerOf(userId);
    if (partnerId == null) throw const ChatRoomAccessException();
    return partnerId;
  }

  @override
  Future<List<ChatRoomSummary>> rooms(String userId) async {
    final result = <ChatRoomSummary>[];
    for (final info in _rooms.values) {
      if (!info.memberIds.contains(userId)) continue;
      final roomMessages = _messages.where((m) => m.roomId == info.roomId);
      if (roomMessages.isEmpty) continue;
      if (roomMessages.last.id <= (_hidden[_key(info.roomId, userId)] ?? 0)) {
        continue;
      }
      final lastRead = _lastRead[_key(info.roomId, userId)] ?? 0;
      result.add(
        ChatRoomSummary(
          roomId: info.roomId,
          partnerId: info.partnerOf(userId) ?? '',
          lastMessage: roomMessages.last,
          unreadCount: roomMessages
              .where(
                (m) => m.id > lastRead && m.senderId != userId && !m.isDeleted,
              )
              .length,
          kind: info.kind,
          name: info.name,
          memberIds: info.memberIds,
          iconUpdatedAt: info.iconUpdatedAt,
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
    ChatImage? image,
    ChatFile? file,
  }) async {
    if (image != null && file != null) {
      throw const InvalidChatInputException('画像とファイルは同時に送れません');
    }
    if (image != null) validateChatImage(image);
    if (file != null) {
      validateChatFile(name: file.name, size: file.bytes.length);
    }
    final text =
        validateChatBody(body, allowEmpty: image != null || file != null);
    _requireMember(roomId, senderId);
    final message = ChatMessage(
      id: _nextId++,
      roomId: roomId,
      senderId: senderId,
      body: text,
      sentAt: _now(),
      hasImage: image != null,
      fileName: file?.name,
      fileSize: file?.bytes.length ?? 0,
    );
    _messages.add(message);
    if (image != null) _images[message.id] = image;
    if (file != null) _files[message.id] = file;
    _lastRead[_key(roomId, senderId)] = message.id;
    _signal.changed();
    return message;
  }

  @override
  Future<ChatMessage> edit({
    required int messageId,
    required String userId,
    required String body,
  }) async {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0 || _messages[index].senderId != userId) {
      throw const ChatEditNotAllowedException();
    }
    final current = _messages[index];
    if (current.isDeleted) throw const ChatEditNotAllowedException();
    final text = validateChatBody(
      body,
      allowEmpty: current.hasImage || current.hasFile,
    );
    if (text == current.body) return current;
    final updated = current.edited(body: text, at: _now());
    _messages[index] = updated;
    _signal.changed();
    return updated;
  }

  @override
  Future<ChatMessage> withdraw({
    required int messageId,
    required String userId,
  }) async {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0 ||
        _messages[index].senderId != userId ||
        _messages[index].isDeleted) {
      throw const ChatWithdrawNotAllowedException();
    }
    _requireMember(_messages[index].roomId, userId);
    final updated = _messages[index].withdrawn(at: _now());
    _messages[index] = updated;
    _images.remove(messageId);
    _files.remove(messageId);
    _signal.changed();
    return updated;
  }

  @override
  Future<List<ChatMessage>> editedMessages(
    String roomId, {
    required String userId,
    required DateTime after,
  }) async {
    _requireMember(roomId, userId);
    return [
      for (final m in _messages)
        if (m.roomId == roomId &&
            ((m.editedAt != null && m.editedAt!.isAfter(after)) ||
                (m.deletedAt != null && m.deletedAt!.isAfter(after))))
          m,
    ];
  }

  @override
  Future<ChatImage?> image(int messageId, {required String userId}) async {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0) throw const ChatRoomAccessException();
    _requireMember(_messages[index].roomId, userId);
    return _images[messageId];
  }

  @override
  Future<ChatFile?> file(int messageId, {required String userId}) async {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0) throw const ChatRoomAccessException();
    _requireMember(_messages[index].roomId, userId);
    return _files[messageId];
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
  Future<Map<String, int>> readPositions(
    String roomId, {
    required String userId,
  }) async {
    final info = _requireMember(roomId, userId);
    return {
      for (final id in info.memberIds) id: _lastRead[_key(roomId, id)] ?? 0,
    };
  }

  @override
  Future<int> unreadTotal(String userId) async {
    var total = 0;
    for (final info in _rooms.values) {
      if (!info.memberIds.contains(userId)) continue;
      final lastRead = _lastRead[_key(info.roomId, userId)] ?? 0;
      total += _messages
          .where(
            (m) =>
                m.roomId == info.roomId &&
                m.id > lastRead &&
                m.senderId != userId &&
                !m.isDeleted,
          )
          .length;
    }
    return total;
  }

  @override
  Future<void> hideRoom({
    required String roomId,
    required String userId,
  }) async {
    _requireMember(roomId, userId);
    final latest = _latestMessageId(roomId);
    _hidden[_key(roomId, userId)] = latest;
    _lastRead[_key(roomId, userId)] = latest;
    _signal.changed();
  }

  ChatRoomInfo _requireGroupMember(String roomId, String userId) {
    final info = _requireMember(roomId, userId);
    if (!info.isGroup) throw const ChatRoomAccessException();
    return info;
  }

  int _latestMessageId(String roomId) => _messages
      .where((m) => m.roomId == roomId)
      .fold<int>(0, (max, m) => m.id > max ? m.id : max);

  @override
  Future<void> addGroupMembers({
    required String roomId,
    required String userId,
    required Iterable<String> memberIds,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    final added = <String>{
      for (final id in memberIds)
        if (id.trim().isNotEmpty && !info.memberIds.contains(id)) id,
    };
    if (added.isEmpty) return;
    if (info.memberIds.length + added.length > kMaxChatGroupMembers) {
      throw const InvalidChatInputException(
        'グループの人数は$kMaxChatGroupMembers人までです',
      );
    }
    final latest = _latestMessageId(roomId);
    _rooms[roomId] = info.copyWith(memberIds: [...info.memberIds, ...added]);
    for (final id in added) {
      _lastRead[_key(roomId, id)] = latest;
      _hidden.remove(_key(roomId, id));
    }
    _signal.changed();
  }

  @override
  Future<void> removeGroupMember({
    required String roomId,
    required String userId,
    required String memberId,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    if (info.createdBy != userId) throw const ChatGroupPermissionException();
    if (memberId == info.createdBy) {
      throw const InvalidChatInputException('グループを作成した人は外せません');
    }
    if (!info.memberIds.contains(memberId)) {
      throw const InvalidChatInputException('このユーザーはグループのメンバーではありません');
    }
    if (info.memberIds.length - 1 < kMinChatGroupMembersAfterRemoval) {
      throw const InvalidChatInputException(
        'グループには$kMinChatGroupMembersAfterRemoval人以上が必要です',
      );
    }
    _rooms[roomId] = info.copyWith(
      memberIds: [
        for (final id in info.memberIds)
          if (id != memberId) id,
      ],
    );
    _lastRead.remove(_key(roomId, memberId));
    _signal.changed();
  }

  @override
  Future<void> renameGroup({
    required String roomId,
    required String userId,
    required String name,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    final groupName = validateChatGroupName(name);
    if (groupName == info.name) return;
    _rooms[roomId] = info.copyWith(name: groupName);
    _signal.changed();
  }

  @override
  Future<void> leaveGroup({
    required String roomId,
    required String userId,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    final remaining = [
      for (final id in info.memberIds)
        if (id != userId) id,
    ];
    _lastRead.remove(_key(roomId, userId));
    if (remaining.isEmpty) {
      // 最後の1人が抜けたら、グループごと無くす
      _rooms.remove(roomId);
      _groupIcons.remove(roomId);
      _messages.removeWhere((m) => m.roomId == roomId);
    } else {
      _rooms[roomId] = info.copyWith(
        memberIds: remaining,
        // 作成者が抜けたら、残った先頭の人に引き継ぐ
        createdBy: info.createdBy == userId ? remaining.first : null,
      );
    }
    _signal.changed();
  }

  @override
  Future<Uint8List?> groupIcon(String roomId, {required String userId}) async {
    _requireGroupMember(roomId, userId);
    final icon = _groupIcons[roomId];
    return icon == null ? null : Uint8List.fromList(icon);
  }

  @override
  Future<void> setGroupIcon({
    required String roomId,
    required String userId,
    required Uint8List image,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    if (image.isEmpty) throw const InvalidChatInputException('画像が空です');
    if (image.length > kMaxChatImageBytes) {
      throw InvalidChatInputException(
        '画像が大きすぎます（${kMaxChatImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
      );
    }
    _groupIcons[roomId] = Uint8List.fromList(image);
    _rooms[roomId] = info.copyWith(iconUpdatedAt: _now());
    _signal.changed();
  }

  @override
  Future<void> removeGroupIcon({
    required String roomId,
    required String userId,
  }) async {
    final info = _requireGroupMember(roomId, userId);
    if (_groupIcons.remove(roomId) == null) return;
    _rooms[roomId] = info.copyWith(clearIcon: true);
    _signal.changed();
  }
}
