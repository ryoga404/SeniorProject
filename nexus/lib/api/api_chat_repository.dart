import 'package:flutter/foundation.dart';

import '../features/chat/chat.dart';
import '../features/chat/chat_repository.dart';
import 'api_client.dart';

/// AWS HTTP API + S3 を使う [ChatRepository] 実装。
class ApiChatRepository implements ChatRepository {
  ApiChatRepository(this._client);

  final ApiClient _client;
  final ChatChangeSignal _signal = ChatChangeSignal();

  @override
  Listenable get changes => _signal;

  @override
  Future<void> heartbeatPresence(String userId) async {
    await _client.postJson('/chat/presence/heartbeat');
  }

  @override
  Future<void> markPresenceOffline(String userId) async {
    await _client.postJson('/chat/presence/offline');
  }

  @override
  Future<Set<String>> onlineUserIds(String userId) async {
    final data = await _client.getJson('/chat/presence');
    final ids = data['userIds'] as List<dynamic>? ?? const [];
    return {for (final id in ids) '$id'};
  }

  Never _rethrowChat(ApiException e) {
    switch (e.code) {
      case 'CHAT_WITH_SELF':
        throw const ChatWithSelfException();
      case 'CHAT_USER_NOT_FOUND':
        throw const ChatUserNotFoundException();
      case 'CHAT_ROOM_ACCESS':
        throw const ChatRoomAccessException();
      case 'CHAT_EDIT_NOT_ALLOWED':
        throw const ChatEditNotAllowedException();
      case 'CHAT_WITHDRAW_NOT_ALLOWED':
        throw const ChatWithdrawNotAllowedException();
      case 'CHAT_GROUP_PERMISSION':
        throw const ChatGroupPermissionException();
      case 'INVALID_CHAT_INPUT':
        throw InvalidChatInputException(e.message);
      default:
        throw ChatException(e.message);
    }
  }

  @override
  Future<String> openDirectRoom({
    required String userId,
    required String partnerId,
  }) async {
    try {
      final data = await _client.postJson(
        '/chat/rooms/direct',
        body: {'partnerId': partnerId},
      );
      return data['roomId'] as String;
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<String> createGroupRoom({
    required String creatorId,
    required String name,
    required Iterable<String> memberIds,
  }) async {
    try {
      final data = await _client.postJson(
        '/chat/rooms/group',
        body: {'name': name, 'memberIds': memberIds.toList()},
      );
      _signal.changed();
      return data['roomId'] as String;
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<ChatRoomInfo> roomInfo(String roomId, {required String userId}) async {
    try {
      final data = await _client.getJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}',
      );
      return _parseRoomInfo(data['room'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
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
    try {
      final data = await _client.getJson('/chat/rooms');
      final list = data['rooms'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          _parseSummary(item),
      ];
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<List<ChatMessage>> messages(
    String roomId, {
    required String userId,
    int? afterId,
    int limit = 200,
  }) async {
    try {
      final data = await _client.getJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/messages',
        query: {
          if (afterId != null) 'afterId': '$afterId',
          'limit': '$limit',
        },
      );
      final list = data['messages'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          _parseMessage(item),
      ];
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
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
    final text = validateChatBody(
      body,
      allowEmpty: image != null || file != null,
    );
    try {
      final encodedRoom = Uri.encodeComponent(roomId);
      Map<String, Object?>? imagePayload;
      Map<String, Object?>? filePayload;
      if (image != null) {
        final presign = await _client.postJson(
          '/chat/rooms/$encodedRoom/attachments/presign',
          body: {'kind': 'image', 'mime': image.mime, 'size': image.bytes.length},
        );
        await _client.uploadBytesToPresignedUrl(
          presign['uploadUrl'] as String,
          image.bytes,
          contentType: image.mime,
        );
        imagePayload = {
          's3Key': presign['s3Key'],
          'mime': image.mime,
          'size': image.bytes.length,
        };
      } else if (file != null) {
        final presign = await _client.postJson(
          '/chat/rooms/$encodedRoom/attachments/presign',
          body: {'kind': 'file', 'size': file.bytes.length},
        );
        await _client.uploadBytesToPresignedUrl(
          presign['uploadUrl'] as String,
          file.bytes,
          contentType: 'application/octet-stream',
        );
        filePayload = {
          's3Key': presign['s3Key'],
          'name': file.name,
          'size': file.bytes.length,
        };
      }

      final data = await _client.postJson(
        '/chat/rooms/$encodedRoom/messages',
        body: {
          'body': text,
          'image': ?imagePayload,
          'file': ?filePayload,
        },
      );
      _signal.changed();
      return _parseMessage(data['message'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<ChatMessage> edit({
    required int messageId,
    required String userId,
    required String body,
  }) async {
    try {
      final data = await _client.patchJson(
        '/chat/messages/$messageId',
        body: {'body': body},
      );
      _signal.changed();
      return _parseMessage(data['message'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<ChatMessage> withdraw({
    required int messageId,
    required String userId,
  }) async {
    try {
      final data = await _client.deleteJson('/chat/messages/$messageId');
      _signal.changed();
      return _parseMessage(data['message'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<List<ChatMessage>> editedMessages(
    String roomId, {
    required String userId,
    required DateTime after,
  }) async {
    try {
      final data = await _client.getJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/messages',
        query: {'editedAfter': after.toUtc().toIso8601String()},
      );
      final list = data['messages'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          _parseMessage(item),
      ];
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<ChatImage?> image(int messageId, {required String userId}) async {
    try {
      final data = await _client.getJson('/chat/messages/$messageId/image');
      final img = data['image'] as Map<String, dynamic>?;
      if (img == null) return null;
      final bytes = await _client.downloadBytesFromPresignedUrl(
        img['downloadUrl'] as String,
      );
      return ChatImage(bytes: bytes, mime: img['mime'] as String);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<ChatFile?> file(int messageId, {required String userId}) async {
    try {
      final data = await _client.getJson('/chat/messages/$messageId/file');
      final f = data['file'] as Map<String, dynamic>?;
      if (f == null) return null;
      final bytes = await _client.downloadBytesFromPresignedUrl(
        f['downloadUrl'] as String,
      );
      return ChatFile(name: f['name'] as String, bytes: bytes);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> markRead({
    required String roomId,
    required String userId,
  }) async {
    try {
      await _client.postJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/read',
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<Map<String, int>> readPositions(
    String roomId, {
    required String userId,
  }) async {
    try {
      final data = await _client.getJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/reads',
      );
      final reads = data['reads'] as Map<String, dynamic>? ?? const {};
      return {
        for (final entry in reads.entries)
          entry.key: (entry.value as num?)?.toInt() ?? 0,
      };
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<int> unreadTotal(String userId) async {
    try {
      final data = await _client.getJson('/chat/unread-total');
      return (data['count'] as num?)?.toInt() ?? 0;
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> hideRoom({
    required String roomId,
    required String userId,
  }) async {
    try {
      await _client.postJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/hide',
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> addGroupMembers({
    required String roomId,
    required String userId,
    required Iterable<String> memberIds,
  }) async {
    try {
      await _client.postJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/members',
        body: {'memberIds': memberIds.toList()},
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> removeGroupMember({
    required String roomId,
    required String userId,
    required String memberId,
  }) async {
    try {
      await _client.deleteJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/members/${Uri.encodeComponent(memberId)}',
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> renameGroup({
    required String roomId,
    required String userId,
    required String name,
  }) async {
    try {
      await _client.patchJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}',
        body: {'name': name},
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> leaveGroup({
    required String roomId,
    required String userId,
  }) async {
    try {
      await _client.postJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/leave',
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<Uint8List?> groupIcon(String roomId, {required String userId}) async {
    try {
      final data = await _client.getJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/icon',
      );
      final url = data['downloadUrl'] as String?;
      if (url == null) return null;
      return await _client.downloadBytesFromPresignedUrl(url);
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> setGroupIcon({
    required String roomId,
    required String userId,
    required Uint8List image,
  }) async {
    if (image.isEmpty) throw const InvalidChatInputException('画像が空です');
    try {
      final encodedRoom = Uri.encodeComponent(roomId);
      final presign = await _client.postJson(
        '/chat/rooms/$encodedRoom/icon/presign',
        body: {'size': image.length},
      );
      await _client.uploadBytesToPresignedUrl(
        presign['uploadUrl'] as String,
        image,
        contentType: 'image/png',
      );
      await _client.putJson(
        '/chat/rooms/$encodedRoom/icon',
        body: {'s3Key': presign['s3Key']},
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  @override
  Future<void> removeGroupIcon({
    required String roomId,
    required String userId,
  }) async {
    try {
      await _client.deleteJson(
        '/chat/rooms/${Uri.encodeComponent(roomId)}/icon',
      );
      _signal.changed();
    } on ApiException catch (e) {
      _rethrowChat(e);
    }
  }

  static ChatMessage _parseMessage(Map<String, dynamic> map) {
    final editedAt = map['editedAt'] as String?;
    final deletedAt = map['deletedAt'] as String?;
    return ChatMessage(
      id: (map['id'] as num).toInt(),
      roomId: map['roomId'] as String,
      senderId: map['senderId'] as String,
      body: (map['body'] as String?) ?? '',
      sentAt: parseApiDateTime(map['sentAt'] as String),
      hasImage: map['hasImage'] as bool? ?? false,
      fileName: map['fileName'] as String?,
      fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
      editedAt: editedAt == null ? null : parseApiDateTime(editedAt),
      deletedAt: deletedAt == null ? null : parseApiDateTime(deletedAt),
      messageType: (map['messageType'] as String?) ?? 'text',
    );
  }

  static ChatRoomInfo _parseRoomInfo(Map<String, dynamic> map) {
    final iconAt = map['iconUpdatedAt'] as String?;
    return ChatRoomInfo(
      roomId: map['roomId'] as String,
      kind: map['kind'] == 'group' ? ChatRoomKind.group : ChatRoomKind.direct,
      memberIds: [
        for (final id in (map['memberIds'] as List<dynamic>? ?? const []))
          '$id',
      ],
      name: (map['name'] as String?) ?? '',
      createdBy: map['createdBy'] as String?,
      iconUpdatedAt: iconAt == null ? null : parseApiDateTime(iconAt),
    );
  }

  static ChatRoomSummary _parseSummary(Map<String, dynamic> map) {
    final iconAt = map['iconUpdatedAt'] as String?;
    return ChatRoomSummary(
      roomId: map['roomId'] as String,
      partnerId: (map['partnerId'] as String?) ?? '',
      lastMessage: _parseMessage(map['lastMessage'] as Map<String, dynamic>),
      unreadCount: (map['unreadCount'] as num?)?.toInt() ?? 0,
      kind: map['kind'] == 'group' ? ChatRoomKind.group : ChatRoomKind.direct,
      name: (map['name'] as String?) ?? '',
      memberIds: [
        for (final id in (map['memberIds'] as List<dynamic>? ?? const []))
          '$id',
      ],
      iconUpdatedAt: iconAt == null ? null : parseApiDateTime(iconAt),
    );
  }
}
