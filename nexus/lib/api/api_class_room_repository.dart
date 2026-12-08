import 'dart:typed_data';

import '../features/auth/user.dart';
import '../features/class_room/class_room.dart';
import '../features/class_room/class_room_repository.dart';
import '../features/school_class/school_class.dart';
import 'api_client.dart';

/// AWS HTTP API + S3 を使う [ClassRoomRepository] 実装。
class ApiClassRoomRepository implements ClassRoomRepository {
  ApiClassRoomRepository(this._client);

  final ApiClient _client;

  Never _rethrowRoom(ApiException e) {
    switch (e.code) {
      case 'CLASSROOM_CLASS_NOT_FOUND':
        throw ClassRoomClassNotFoundException(
          (e.details['classId'] as String?) ?? '',
        );
      case 'CLASS_POST_NOT_FOUND':
        throw const ClassPostNotFoundException();
      case 'CLASS_REPLY_NOT_FOUND':
        throw const ClassReplyNotFoundException();
      case 'CLASS_FILE_NOT_FOUND':
        throw const ClassFileNotFoundException();
      case 'CLASSROOM_USER_NOT_FOUND':
        throw ClassRoomUserNotFoundException(
          (e.details['email'] as String?) ?? '',
        );
      case 'CLASSROOM_PERMISSION':
        throw const ClassRoomPermissionException();
      case 'INVALID_POST_RECIPIENT':
        throw const InvalidPostRecipientException();
      case 'INVALID_CLASSROOM_INPUT':
        throw InvalidClassRoomInputException(e.message);
      default:
        throw ClassRoomException(e.message);
    }
  }

  Future<List<Map<String, String>>> _uploadPostImages(
    String classId,
    List<ClassPostImage> images,
  ) async {
    final uploaded = <Map<String, String>>[];
    final encodedClass = Uri.encodeComponent(classId);
    for (final img in images) {
      final presign = await _client.postJson(
        '/classroom/classes/$encodedClass/post-images/presign',
        body: {'mime': img.mime, 'size': img.bytes.length},
      );
      await _client.uploadBytesToPresignedUrl(
        presign['uploadUrl'] as String,
        img.bytes,
        contentType: img.mime,
      );
      uploaded.add({
        's3Key': presign['s3Key'] as String,
        'mime': img.mime,
      });
    }
    return uploaded;
  }

  @override
  Future<List<ClassPost>> posts(
    String classId, {
    String? viewerId,
    UserRole? viewerRole,
  }) async {
    try {
      final data = await _client.getJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/posts',
      );
      final list = data['posts'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parsePost(item),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassPost> addPost({
    required String classId,
    required String author,
    required String title,
    required String body,
    String? authorId,
    UserRole? authorRole,
    List<ClassPostImage> images = const [],
    List<ClassPostTag> tags = const [],
    List<String> recipientIds = const [],
  }) async {
    validatePostInput(
      author: author,
      title: title,
      body: body,
      hasImages: images.isNotEmpty,
    );
    validatePostImages(images);
    try {
      final uploadedImages = await _uploadPostImages(classId, images);
      final data = await _client.postJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/posts',
        body: {
          'author': author,
          'title': title,
          'body': body,
          'images': uploadedImages,
          'tags': [for (final t in tags) t.dbValue],
          'recipientIds': recipientIds,
        },
      );
      return _parsePost(data['post'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassPost> updatePost({
    required int id,
    required String title,
    required String body,
    String? actorId,
    UserRole? actorRole,
    List<int> removeImageIds = const [],
    List<ClassPostImage> addImages = const [],
    List<ClassPostTag>? tags,
    List<String>? recipientIds,
  }) async {
    // 投稿者名と既存の画像はここでは分からないので、仮の値を渡して
    // タイトルと本文の長さを確認する（本文が空でよいかはサーバーが判断する）
    validatePostInput(
      author: kSystemUserName,
      title: title,
      body: body,
      hasImages: true,
    );
    validatePostImages(addImages);
    try {
      final uploadedImages = <Map<String, String>>[];
      for (final img in addImages) {
        final presign = await _client.postJson(
          '/classroom/posts/$id/images/presign',
          body: {'mime': img.mime, 'size': img.bytes.length},
        );
        await _client.uploadBytesToPresignedUrl(
          presign['uploadUrl'] as String,
          img.bytes,
          contentType: img.mime,
        );
        uploadedImages.add({
          's3Key': presign['s3Key'] as String,
          'mime': img.mime,
        });
      }
      final data = await _client.putJson(
        '/classroom/posts/$id',
        body: {
          'title': title,
          'body': body,
          'removeImageIds': removeImageIds,
          'addImages': uploadedImages,
          if (tags != null) 'tags': [for (final t in tags) t.dbValue],
          'recipientIds': ?recipientIds,
        },
      );
      return _parsePost(data['post'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> deletePost(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    try {
      await _client.deleteJson('/classroom/posts/$id');
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<List<ClassPostDigest>> unreadPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  }) async {
    try {
      final data = await _client.getJson(
        '/classroom/posts/unread',
        query: {'limit': '$limit'},
      );
      final list = data['digests'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          ClassPostDigest(
            post: _parsePost(item['post'] as Map<String, dynamic>),
            className: item['className'] as String,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<List<ClassPostDigest>> taggedPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  }) async {
    try {
      final data = await _client.getJson(
        '/classroom/posts/tagged',
        query: {'limit': '$limit'},
      );
      final list = data['digests'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          ClassPostDigest(
            post: _parsePost(item['post'] as Map<String, dynamic>),
            className: item['className'] as String,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> markClassPostsRead({
    required String classId,
    required String userId,
    required String displayName,
    UserRole? role,
  }) async {
    try {
      await _client.postJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/posts/read-all',
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassReply> addReply({
    required int postId,
    required String author,
    required String body,
    String? authorId,
    UserRole? authorRole,
    int? parentReplyId,
  }) async {
    validateAuthor(author);
    validateReplyBody(body);
    try {
      final data = await _client.postJson(
        '/classroom/posts/$postId/replies',
        body: {
          'author': author,
          'body': body,
          'parentReplyId': ?parentReplyId,
        },
      );
      return _parseReply(data['reply'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<bool> toggleReaction({
    required ClassReactionTarget target,
    required int targetId,
    required String userId,
    required String emoji,
  }) async {
    validateReactionEmoji(emoji);
    try {
      final data = await _client.postJson(
        '/classroom/reactions/toggle',
        body: {
          'target': target == ClassReactionTarget.post ? 'post' : 'reply',
          'targetId': targetId,
          'emoji': emoji,
        },
      );
      return data['added'] as bool? ?? false;
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassPostImage?> postImage(int imageId) async {
    try {
      final data = await _client.getJson('/classroom/post-images/$imageId');
      final img = data['image'] as Map<String, dynamic>?;
      if (img == null) return null;
      final bytes = await _client.downloadBytesFromPresignedUrl(
        img['downloadUrl'] as String,
      );
      return ClassPostImage(bytes: bytes, mime: img['mime'] as String);
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<List<ClassMember>> members(String classId) async {
    try {
      final data = await _client.getJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/members',
      );
      final list = data['members'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          ClassMember(
            classId: item['classId'] as String,
            userId: item['userId'] as String,
            displayName: item['displayName'] as String,
            role: UserRole.fromDbValue(item['role'] as String),
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<List<SchoolClass>> accessibleClasses({
    required ClassQuery query,
    required String userId,
    required UserRole role,
  }) async {
    try {
      final params = <String, String>{
        if (query.year != null) 'year': '${query.year}',
        if (query.courseId != null) 'courseId': query.courseId!,
        if (query.grade != null) 'grade': '${query.grade}',
      };
      final data = await _client.getJson(
        '/classroom/accessible-classes',
        query: params,
      );
      final list = data['classes'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          SchoolClass(
            id: item['id'] as String,
            year: (item['year'] as num).toInt(),
            courseId: item['courseId'] as String,
            grade: (item['grade'] as num).toInt(),
            name: item['name'] as String,
            createdBy: item['createdBy'] as String?,
            extraGrades: [
              for (final g
                  in (item['extraGrades'] as List<dynamic>? ?? const []))
                (g as num).toInt(),
            ],
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> addMember({
    required String classId,
    required String userId,
    required String displayName,
    required UserRole role,
  }) async {
    try {
      await _client.postJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/members',
        body: {'userId': userId},
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassMember> inviteMemberByEmail({
    required String classId,
    required String email,
  }) async {
    try {
      final data = await _client.postJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/members/invite',
        body: {'email': email},
      );
      final m = data['member'] as Map<String, dynamic>;
      return ClassMember(
        classId: m['classId'] as String,
        userId: m['userId'] as String,
        displayName: m['displayName'] as String,
        role: UserRole.fromDbValue(m['role'] as String),
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> removeMember({
    required String classId,
    required String userId,
  }) async {
    try {
      await _client.deleteJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/members/${Uri.encodeComponent(userId)}',
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> markPostRead({
    required int postId,
    required String userId,
    required String displayName,
  }) async {
    try {
      await _client.postJson('/classroom/posts/$postId/read');
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassReadSummary> readSummary({
    required int postId,
    required String classId,
  }) async {
    try {
      final data = await _client.getJson(
        '/classroom/posts/$postId/reads',
        query: {'classId': classId},
      );
      final s = data['summary'] as Map<String, dynamic>;
      final readers = (s['readers'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(
            (r) => ClassReadReceipt(
              userId: r['userId'] as String,
              displayName: r['displayName'] as String,
              readAt: parseApiDateTime(r['readAt'] as String),
            ),
          )
          .toList();
      return ClassReadSummary(
        readers: readers,
        memberCount: (s['memberCount'] as num?)?.toInt() ?? 0,
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<List<ClassFile>> files(
    String classId, {
    String query = '',
    ClassFileSort sort = ClassFileSort.newest,
  }) async {
    try {
      final data = await _client.getJson(
        '/classroom/classes/${Uri.encodeComponent(classId)}/files',
        query: {
          if (query.trim().isNotEmpty) 'query': query.trim(),
          'sort': sort.name,
        },
      );
      final list = data['files'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseFile(item),
      ];
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<ClassFile> addFile({
    required String classId,
    required String name,
    required Uint8List bytes,
    required String uploader,
    String? uploaderId,
    UserRole? uploaderRole,
  }) async {
    validateFileInput(name: name, uploader: uploader, size: bytes.length);
    try {
      final encodedClass = Uri.encodeComponent(classId);
      final presign = await _client.postJson(
        '/classroom/classes/$encodedClass/files/presign',
        body: {'size': bytes.length},
      );
      await _client.uploadBytesToPresignedUrl(
        presign['uploadUrl'] as String,
        bytes,
        contentType: 'application/octet-stream',
      );
      final data = await _client.postJson(
        '/classroom/classes/$encodedClass/files',
        body: {
          'name': name.trim(),
          'uploader': uploader.trim(),
          's3Key': presign['s3Key'],
        },
      );
      return _parseFile(data['file'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<Uint8List> readFile(int id) async {
    try {
      final data = await _client.getJson('/classroom/files/$id');
      return await _client.downloadBytesFromPresignedUrl(
        data['downloadUrl'] as String,
      );
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  @override
  Future<void> deleteFile(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    try {
      await _client.deleteJson('/classroom/files/$id');
    } on ApiException catch (e) {
      _rethrowRoom(e);
    }
  }

  static ClassReactions _parseReactions(Map<String, dynamic>? raw) {
    if (raw == null) return const {};
    return {
      for (final entry in raw.entries)
        entry.key: List<String>.unmodifiable(
          (entry.value as List<dynamic>).map((e) => '$e'),
        ),
    };
  }

  static ClassReply _parseReply(Map<String, dynamic> map) => ClassReply(
        id: (map['id'] as num).toInt(),
        postId: (map['postId'] as num).toInt(),
        authorId: map['authorId'] as String,
        authorRole: UserRole.fromDbValue(map['authorRole'] as String),
        author: map['author'] as String,
        body: map['body'] as String,
        createdAt: parseApiDateTime(map['createdAt'] as String),
        parentReplyId: (map['parentReplyId'] as num?)?.toInt(),
        reactions: _parseReactions(map['reactions'] as Map<String, dynamic>?),
      );

  static ClassPost _parsePost(Map<String, dynamic> map) {
    final editedAt = map['editedAt'] as String?;
    return ClassPost(
      id: (map['id'] as num).toInt(),
      classId: map['classId'] as String,
      authorId: map['authorId'] as String,
      authorRole: UserRole.fromDbValue(map['authorRole'] as String),
      author: map['author'] as String,
      title: (map['title'] as String?) ?? '',
      body: map['body'] as String,
      createdAt: parseApiDateTime(map['createdAt'] as String),
      editedAt: editedAt == null ? null : parseApiDateTime(editedAt),
      tags: [
        for (final t in (map['tags'] as List<dynamic>? ?? const []))
          ?ClassPostTag.fromDbValue('$t'),
      ],
      imageIds: [
        for (final id in (map['imageIds'] as List<dynamic>? ?? const []))
          (id as num).toInt(),
      ],
      reactions: _parseReactions(map['reactions'] as Map<String, dynamic>?),
      replies: [
        for (final r in (map['replies'] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>())
          _parseReply(r),
      ],
      recipientIds: [
        for (final r in (map['recipientIds'] as List<dynamic>? ?? const []))
          '$r',
      ],
    );
  }

  static ClassFile _parseFile(Map<String, dynamic> map) => ClassFile(
        id: (map['id'] as num).toInt(),
        classId: map['classId'] as String,
        uploaderId: map['uploaderId'] as String,
        uploaderRole: UserRole.fromDbValue(map['uploaderRole'] as String),
        name: map['name'] as String,
        size: (map['size'] as num).toInt(),
        uploader: map['uploader'] as String,
        uploadedAt: parseApiDateTime(map['uploadedAt'] as String),
      );
}
