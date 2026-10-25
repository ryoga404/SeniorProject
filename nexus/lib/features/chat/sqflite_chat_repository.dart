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
    final rows = await db.query(
      'chat_room_members',
      columns: ['room_id'],
      where: 'room_id = ? AND user_id = ?',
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
          'created_at': _now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      for (final id in [userId, partnerId]) {
        await txn.insert(
          'chat_room_members',
          {'room_id': roomId, 'user_id': id, 'last_read_message_id': 0},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    return roomId;
  }

  @override
  Future<String> partnerOf({
    required String roomId,
    required String userId,
  }) async {
    await _requireMember(_db, roomId, userId);
    final rows = await _db.query(
      'chat_room_members',
      columns: ['user_id'],
      where: 'room_id = ? AND user_id <> ?',
      whereArgs: [roomId, userId],
      limit: 1,
    );
    if (rows.isEmpty) throw const ChatRoomAccessException();
    return rows.first['user_id']! as String;
  }

  @override
  Future<List<ChatRoomSummary>> rooms(String userId) async {
    // 会話ごとに、相手・最後のメッセージID・未読数を1回の問い合わせで求める
    final rows = await _db.rawQuery('''
SELECT m.room_id AS room_id,
       o.user_id AS partner_id,
       (SELECT MAX(message_id) FROM chat_messages WHERE room_id = m.room_id) AS last_id,
       (SELECT COUNT(*) FROM chat_messages c
         WHERE c.room_id = m.room_id
           AND c.message_id > m.last_read_message_id
           AND c.sender_id <> m.user_id) AS unread
FROM chat_room_members m
JOIN chat_room_members o ON o.room_id = m.room_id AND o.user_id <> m.user_id
WHERE m.user_id = ?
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

    return [
      for (final row in withMessages)
        ChatRoomSummary(
          roomId: row['room_id']! as String,
          partnerId: row['partner_id']! as String,
          lastMessage: lastById[row['last_id']! as int]!,
          unreadCount: row['unread']! as int,
        ),
    ];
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
  }) async {
    if (image != null) validateChatImage(image);
    final text = validateChatBody(body, allowEmpty: image != null);
    final sentAt = _now();
    final id = await _db.transaction((txn) async {
      await _requireMember(txn, roomId, senderId);
      final id = await txn.insert('chat_messages', {
        'room_id': roomId,
        'sender_id': senderId,
        'body': text,
        'sent_at': sentAt.toIso8601String(),
        'has_image': image == null ? 0 : 1,
      });
      if (image != null) {
        await txn.insert('chat_attachments', {
          'message_id': id,
          'mime': image.mime,
          'image': image.bytes,
        });
      }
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
      final text = validateChatBody(body, allowEmpty: current.hasImage);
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
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['image'];
    final bytes = value is Uint8List
        ? value
        : Uint8List.fromList((value! as List).cast<int>());
    return ChatImage(bytes: bytes, mime: rows.first['mime']! as String);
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
JOIN chat_room_members m ON m.room_id = c.room_id AND m.user_id = ?
WHERE c.sender_id <> ? AND c.message_id > m.last_read_message_id''',
      [userId, userId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  ChatMessage _fromRow(Map<String, Object?> row) => ChatMessage(
        id: row['message_id']! as int,
        roomId: row['room_id']! as String,
        senderId: row['sender_id']! as String,
        body: row['body']! as String,
        sentAt: DateTime.parse(row['sent_at']! as String),
        hasImage: (row['has_image']! as int) == 1,
        editedAt: row['edited_at'] == null
            ? null
            : DateTime.parse(row['edited_at']! as String),
      );
}
