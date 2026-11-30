import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'chat_repository.dart';

/// 端末内のSQLite（sqflite）に保存する実装。
/// テーブルは `chat_rooms` / `chat_room_members` / `chat_messages`（[AppDatabase] 参照）。
///
/// 同じDBを使うプロセスの中では [changes] で即座に変更が伝わる。別の端末・プロセスの変更は伝わらないので、
/// 画面が一定間隔で読み直す。
class SqfliteChatRepository implements ChatRepository {
  /// [now] はテスト用（送信・作成の時刻に使う）
  SqfliteChatRepository(this._db, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;
  final ChatChangeSignal _signal = ChatChangeSignal();

  @override
  Listenable get changes => _signal;

  Future<void> _requireMember(
    DatabaseExecutor db,
    String roomId,
    String userId,
  ) async {
    // 退出している（left_at がある）人は参加者ではない
    final rows = await db.query(
      'chat_room_members',
      columns: ['room_id'],
      where: 'room_id = ? AND user_id = ? AND left_at IS NULL',
      whereArgs: [roomId, userId],
      limit: 1,
    );
    if (rows.isEmpty) throw const ChatRoomAccessException();
  }

  @override
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  }) async {
    if (userId == partnerId) throw const ChatWithSelfException();
    final roomId = directRoomId(userId, partnerId);
    await _db.transaction((txn) async {
      for (final id in [userId, partnerId]) {
        final rows = await txn.query(
          'users',
          columns: ['user_id'],
          where: 'user_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) throw const ChatUserNotFoundException();
      }
      await txn.insert(
        'chat_rooms',
        {
          'room_id': roomId,
          'kind': 'direct',
          // DM識別キー（同じ2人の会話を重複させない）
          'dm_key': roomId,
          'created_at': _now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      for (final id in [userId, partnerId]) {
        await txn.insert(
          'chat_room_members',
          {
            'room_id': roomId,
            'user_id': id,
            'role': 'member',
            'joined_at': _now().toIso8601String(),
            'last_read_message_id': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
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
    await _db.transaction((txn) async {
      for (final id in members) {
        final rows = await txn.query(
          'users',
          columns: ['user_id'],
          where: 'user_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) throw const ChatUserNotFoundException();
      }
      await txn.insert('chat_rooms', {
        'room_id': roomId,
        'kind': 'group',
        'name': groupName,
        'created_by': creatorId,
        'created_at': _now().toIso8601String(),
      });
      // 作った人が先頭になるよう、順番どおりに入れる（作った人は管理者）
      for (final id in members) {
        await txn.insert('chat_room_members', {
          'room_id': roomId,
          'user_id': id,
          'role': id == creatorId ? 'admin' : 'member',
          'joined_at': _now().toIso8601String(),
          'last_read_message_id': 0,
        });
      }
    });
    return roomId;
  }

  @override
  Future<ChatRoomInfo> roomInfo(String roomId, {required String userId}) async {
    await _requireMember(_db, roomId, userId);
    final rooms = await _db.query(
      'chat_rooms',
      where: 'room_id = ?',
      whereArgs: [roomId],
      limit: 1,
    );
    if (rooms.isEmpty) throw const ChatRoomAccessException();
    final memberRows = await _db.query(
      'chat_room_members',
      columns: ['user_id'],
      where: 'room_id = ? AND left_at IS NULL',
      whereArgs: [roomId],
      orderBy: 'rowid ASC',
    );
    final iconRows = await _db.query(
      'chat_room_icons',
      columns: ['updated_at'],
      where: 'room_id = ?',
      whereArgs: [roomId],
      limit: 1,
    );
    final room = rooms.first;
    return ChatRoomInfo(
      roomId: roomId,
      kind: room['kind'] == 'group' ? ChatRoomKind.group : ChatRoomKind.direct,
      memberIds: [for (final row in memberRows) row['user_id']! as String],
      name: (room['name'] as String?) ?? '',
      createdBy: room['created_by'] as String?,
      iconUpdatedAt: iconRows.isEmpty
          ? null
          : DateTime.parse(iconRows.first['updated_at']! as String),
    );
  }

  @override
  Future<String> partnerOf({
    required String roomId,
    required String userId,
  }) async {
    final partnerId = (await roomInfo(roomId, userId: userId)).partnerOf(userId);
    if (partnerId == null) throw const ChatRoomAccessException();
    return partnerId;
  }

  @override
  Future<List<ChatRoomSummary>> rooms(String userId) async {
    // 会話ごとに、種類・グループ名・最後のメッセージID・未読数を1回の問い合わせで求める
    final rows = await _db.rawQuery('''
SELECT r.room_id AS room_id,
       r.kind AS kind,
       r.name AS name,
       (SELECT updated_at FROM chat_room_icons WHERE room_id = r.room_id) AS icon_at,
       (SELECT MAX(message_id) FROM chat_messages WHERE room_id = r.room_id) AS last_id,
       (SELECT COUNT(*) FROM chat_messages c
         WHERE c.room_id = r.room_id
           AND c.message_id > m.last_read_message_id
           AND c.sender_id <> m.user_id) AS unread
FROM chat_room_members m
JOIN chat_rooms r ON r.room_id = m.room_id
WHERE m.user_id = ? AND m.left_at IS NULL
ORDER BY last_id DESC''', [userId]);

    final withMessages = [
      for (final row in rows)
        if (row['last_id'] != null) row,
    ];
    if (withMessages.isEmpty) return const [];

    final ids = [for (final row in withMessages) row['last_id']! as int];
    final placeholders = List.filled(ids.length, '?').join(', ');
    final lastRows = await _db.query(
      'chat_messages',
      where: 'message_id IN ($placeholders)',
      whereArgs: ids,
    );
    final lastById = {
      for (final row in lastRows) row['message_id']! as int: _fromRow(row),
    };

    // 参加者をまとめて読み、会話ごとに振り分ける（作った人・入れた順）
    final roomIds = [for (final row in withMessages) row['room_id']! as String];
    final roomPlaceholders = List.filled(roomIds.length, '?').join(', ');
    final memberRows = await _db.rawQuery(
      'SELECT room_id, user_id FROM chat_room_members '
      'WHERE room_id IN ($roomPlaceholders) AND left_at IS NULL ORDER BY rowid ASC',
      roomIds,
    );
    final membersByRoom = <String, List<String>>{};
    for (final row in memberRows) {
      membersByRoom
          .putIfAbsent(row['room_id']! as String, () => [])
          .add(row['user_id']! as String);
    }

    return [
      for (final row in withMessages)
        _summaryFromRow(
          row,
          userId: userId,
          members: membersByRoom[row['room_id']! as String] ?? const [],
          lastMessage: lastById[row['last_id']! as int]!,
        ),
    ];
  }

  ChatRoomSummary _summaryFromRow(
    Map<String, Object?> row, {
    required String userId,
    required List<String> members,
    required ChatMessage lastMessage,
  }) {
    final isGroup = row['kind'] == 'group';
    return ChatRoomSummary(
      roomId: row['room_id']! as String,
      // 1対1の相手。グループでは空文字
      partnerId: isGroup
          ? ''
          : members.firstWhere((id) => id != userId, orElse: () => ''),
      lastMessage: lastMessage,
      unreadCount: row['unread']! as int,
      kind: isGroup ? ChatRoomKind.group : ChatRoomKind.direct,
      name: (row['name'] as String?) ?? '',
      memberIds: members,
      iconUpdatedAt: row['icon_at'] == null
          ? null
          : DateTime.parse(row['icon_at']! as String),
    );
  }

  @override
  Future<List<ChatMessage>> messages(
    String roomId, {
    required String userId,
    int? afterId,
    int limit = 200,
  }) async {
    await _requireMember(_db, roomId, userId);
    if (afterId != null) {
      final rows = await _db.query(
        'chat_messages',
        where: 'room_id = ? AND message_id > ?',
        whereArgs: [roomId, afterId],
        orderBy: 'message_id ASC',
        limit: limit,
      );
      return rows.map(_fromRow).toList();
    }
    // 新しい方から limit 件取り、古い順に並べ直す
    final rows = await _db.query(
      'chat_messages',
      where: 'room_id = ?',
      whereArgs: [roomId],
      orderBy: 'message_id DESC',
      limit: limit,
    );
    return rows.map(_fromRow).toList().reversed.toList();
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
    final text = validateChatBody(body, allowEmpty: image != null || file != null);
    final sentAt = _now();
    final id = await _db.transaction((txn) async {
      await _requireMember(txn, roomId, senderId);
      final id = await txn.insert('chat_messages', {
        'room_id': roomId,
        'sender_id': senderId,
        // 画像・ファイルだけのメッセージは、本文なし（NULL）
        'message_type': image != null || file != null ? 'file' : 'text',
        'body': text.isEmpty ? null : text,
        'sent_at': sentAt.toIso8601String(),
        'has_image': image == null ? 0 : 1,
        'file_name': file?.name,
        'file_size': file?.bytes.length ?? 0,
      });
      if (file != null) {
        await txn.insert('chat_attachments', {
          'message_id': id,
          'file_name': file.name,
          'mime': 'application/octet-stream',
          'size': file.bytes.length,
          'content': file.bytes,
          'created_at': sentAt.toIso8601String(),
        });
      }
      if (image != null) {
        await txn.insert('chat_attachments', {
          'message_id': id,
          'file_name': 'image.${_imageExtension(image.mime)}',
          'mime': image.mime,
          'size': image.bytes.length,
          'content': image.bytes,
          'created_at': sentAt.toIso8601String(),
        });
      }
      // 会話の最後のメッセージ（一覧表示用）
      await txn.update(
        'chat_rooms',
        {'last_message_id': id, 'last_message_at': sentAt.toIso8601String()},
        where: 'room_id = ?',
        whereArgs: [roomId],
      );
      // 送った本人は、その会話をいちばん新しいところまで読んだ扱いにする
      await txn.update(
        'chat_room_members',
        {'last_read_message_id': id},
        where: 'room_id = ? AND user_id = ?',
        whereArgs: [roomId, senderId],
      );
      return id;
    });
    _signal.changed();
    return ChatMessage(
      id: id,
      roomId: roomId,
      senderId: senderId,
      body: text,
      sentAt: sentAt,
      hasImage: image != null,
      fileName: file?.name,
      fileSize: file?.bytes.length ?? 0,
    );
  }

  @override
  Future<ChatMessage> edit({
    required int messageId,
    required String userId,
    required String body,
  }) async {
    final editedAt = _now();
    final updated = await _db.transaction<ChatMessage>((txn) async {
      final rows = await txn.query(
        'chat_messages',
        where: 'message_id = ? AND sender_id = ?',
        whereArgs: [messageId, userId],
        limit: 1,
      );
      if (rows.isEmpty) throw const ChatEditNotAllowedException();
      final current = _fromRow(rows.first);
      final text = validateChatBody(
        body,
        allowEmpty: current.hasImage || current.hasFile,
      );
      if (text == current.body) return current;
      await txn.update(
        'chat_messages',
        {'body': text, 'edited_at': editedAt.toIso8601String()},
        where: 'message_id = ?',
        whereArgs: [messageId],
      );
      return current.edited(body: text, at: editedAt);
    });
    _signal.changed();
    return updated;
  }

  @override
  Future<List<ChatMessage>> editedMessages(
    String roomId, {
    required String userId,
    required DateTime after,
  }) async {
    await _requireMember(_db, roomId, userId);
    final rows = await _db.query(
      'chat_messages',
      where: 'room_id = ? AND edited_at > ?',
      whereArgs: [roomId, after.toIso8601String()],
      orderBy: 'message_id ASC',
    );
    return rows.map(_fromRow).toList();
  }

  @override
  Future<ChatImage?> image(int messageId, {required String userId}) async {
    final owner = await _db.query(
      'chat_messages',
      columns: ['room_id'],
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    if (owner.isEmpty) throw const ChatRoomAccessException();
    await _requireMember(_db, owner.first['room_id']! as String, userId);
    final rows = await _db.query(
      'chat_attachments',
      where: "message_id = ? AND mime LIKE 'image/%'",
      whereArgs: [messageId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['content'];
    final bytes = value is Uint8List
        ? value
        : Uint8List.fromList((value! as List).cast<int>());
    return ChatImage(bytes: bytes, mime: rows.first['mime']! as String);
  }

  @override
  Future<ChatFile?> file(int messageId, {required String userId}) async {
    final owner = await _db.query(
      'chat_messages',
      columns: ['room_id', 'file_name'],
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    if (owner.isEmpty) throw const ChatRoomAccessException();
    await _requireMember(_db, owner.first['room_id']! as String, userId);
    final name = owner.first['file_name'] as String?;
    if (name == null) return null;
    final rows = await _db.query(
      'chat_attachments',
      where: "message_id = ? AND mime NOT LIKE 'image/%'",
      whereArgs: [messageId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['content'];
    final bytes = value is Uint8List
        ? value
        : Uint8List.fromList((value! as List).cast<int>());
    return ChatFile(name: name, bytes: bytes);
  }

  @override
  Future<void> markRead({
    required String roomId,
    required String userId,
  }) async {
    await _requireMember(_db, roomId, userId);
    final changed = await _db.rawUpdate(
      '''
UPDATE chat_room_members
SET last_read_message_id =
  (SELECT COALESCE(MAX(message_id), 0) FROM chat_messages WHERE room_id = ?)
WHERE room_id = ? AND user_id = ?
  AND last_read_message_id <
  (SELECT COALESCE(MAX(message_id), 0) FROM chat_messages WHERE room_id = ?)''',
      [roomId, roomId, userId, roomId],
    );
    if (changed > 0) _signal.changed();
  }

  @override
  Future<int> unreadTotal(String userId) async {
    final rows = await _db.rawQuery(
      '''
SELECT COUNT(*) FROM chat_messages c
JOIN chat_room_members m
  ON m.room_id = c.room_id AND m.user_id = ? AND m.left_at IS NULL
WHERE c.sender_id <> ? AND c.message_id > m.last_read_message_id''',
      [userId, userId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  /// 会話がグループで、[userId] が参加者であることを確かめ、会話の行を返す
  Future<Map<String, Object?>> _requireGroupMember(
    DatabaseExecutor db,
    String roomId,
    String userId,
  ) async {
    await _requireMember(db, roomId, userId);
    final rows = await db.query(
      'chat_rooms',
      where: 'room_id = ?',
      whereArgs: [roomId],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['kind'] != 'group') {
      throw const ChatRoomAccessException();
    }
    return rows.first;
  }

  Future<List<String>> _memberIds(DatabaseExecutor db, String roomId) async {
    final rows = await db.query(
      'chat_room_members',
      columns: ['user_id'],
      where: 'room_id = ? AND left_at IS NULL',
      whereArgs: [roomId],
      orderBy: 'rowid ASC',
    );
    return [for (final row in rows) row['user_id']! as String];
  }

  static String _imageExtension(String mime) => switch (mime) {
    'image/png' => 'png',
    'image/jpeg' => 'jpg',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    _ => 'img',
  };

  @override
  Future<void> addGroupMembers({
    required String roomId,
    required String userId,
    required Iterable<String> memberIds,
  }) async {
    await _db.transaction((txn) async {
      await _requireGroupMember(txn, roomId, userId);
      final existing = (await _memberIds(txn, roomId)).toSet();
      final added = <String>{
        for (final id in memberIds)
          if (id.trim().isNotEmpty && !existing.contains(id)) id,
      };
      if (added.isEmpty) return;
      if (existing.length + added.length > kMaxChatGroupMembers) {
        throw const InvalidChatInputException(
          'グループの人数は$kMaxChatGroupMembers人までです',
        );
      }
      for (final id in added) {
        final rows = await txn.query(
          'users',
          columns: ['user_id'],
          where: 'user_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) throw const ChatUserNotFoundException();
      }
      // 招待された時点より前のメッセージは、読んだ扱い（未読に数えない）
      final rows = await txn.rawQuery(
        'SELECT COALESCE(MAX(message_id), 0) FROM chat_messages WHERE room_id = ?',
        [roomId],
      );
      final latest = Sqflite.firstIntValue(rows) ?? 0;
      // 以前に外れた人が戻るときは、同じ行を参加中に戻す（replace で作り直す）
      for (final id in added) {
        await txn.insert('chat_room_members', {
          'room_id': roomId,
          'user_id': id,
          'role': 'member',
          'joined_at': _now().toIso8601String(),
          'left_at': null,
          'last_read_message_id': latest,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    _signal.changed();
  }

  @override
  Future<void> removeGroupMember({
    required String roomId,
    required String userId,
    required String memberId,
  }) async {
    await _db.transaction((txn) async {
      final room = await _requireGroupMember(txn, roomId, userId);
      final creator = room['created_by'] as String?;
      if (creator != userId) throw const ChatGroupPermissionException();
      if (memberId == creator) {
        throw const InvalidChatInputException('グループを作成した人は外せません');
      }
      final ids = await _memberIds(txn, roomId);
      if (!ids.contains(memberId)) {
        throw const InvalidChatInputException('このユーザーはグループのメンバーではありません');
      }
      if (ids.length - 1 < kMinChatGroupMembersAfterRemoval) {
        throw const InvalidChatInputException(
          'グループには$kMinChatGroupMembersAfterRemoval人以上が必要です',
        );
      }
      // 行は消さず、退出日時を入れる（参加中の判定は left_at IS NULL）
      await txn.update(
        'chat_room_members',
        {'left_at': _now().toIso8601String()},
        where: 'room_id = ? AND user_id = ? AND left_at IS NULL',
        whereArgs: [roomId, memberId],
      );
    });
    _signal.changed();
  }

  @override
  Future<void> renameGroup({
    required String roomId,
    required String userId,
    required String name,
  }) async {
    await _db.transaction((txn) async {
      await _requireGroupMember(txn, roomId, userId);
      final groupName = validateChatGroupName(name);
      await txn.update(
        'chat_rooms',
        {'name': groupName},
        where: 'room_id = ?',
        whereArgs: [roomId],
      );
    });
    _signal.changed();
  }

  @override
  Future<Uint8List?> groupIcon(String roomId, {required String userId}) async {
    await _requireGroupMember(_db, roomId, userId);
    final rows = await _db.query(
      'chat_room_icons',
      columns: ['image'],
      where: 'room_id = ?',
      whereArgs: [roomId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['image'];
    return value is Uint8List
        ? value
        : Uint8List.fromList((value! as List).cast<int>());
  }

  @override
  Future<void> setGroupIcon({
    required String roomId,
    required String userId,
    required Uint8List image,
  }) async {
    await _requireGroupMember(_db, roomId, userId);
    if (image.isEmpty) throw const InvalidChatInputException('画像が空です');
    if (image.length > kMaxChatImageBytes) {
      throw InvalidChatInputException(
        '画像が大きすぎます（${kMaxChatImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
      );
    }
    await _db.insert(
      'chat_room_icons',
      {
        'room_id': roomId,
        'image': image,
        'updated_at': _now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _signal.changed();
  }

  @override
  Future<void> removeGroupIcon({
    required String roomId,
    required String userId,
  }) async {
    await _requireGroupMember(_db, roomId, userId);
    final count = await _db.delete(
      'chat_room_icons',
      where: 'room_id = ?',
      whereArgs: [roomId],
    );
    if (count > 0) _signal.changed();
  }

  ChatMessage _fromRow(Map<String, Object?> row) => ChatMessage(
        id: row['message_id']! as int,
        roomId: row['room_id']! as String,
        senderId: row['sender_id']! as String,
        body: (row['body'] as String?) ?? '',
        sentAt: DateTime.parse(row['sent_at']! as String),
        hasImage: (row['has_image']! as int) == 1,
        fileName: row['file_name'] as String?,
        fileSize: (row['file_size'] as int?) ?? 0,
        editedAt: row['edited_at'] == null
            ? null
            : DateTime.parse(row['edited_at']! as String),
      );
}
