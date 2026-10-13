import 'dart:typed_data';

import '../auth/user.dart';
import '../school_class/class_repository.dart';
import '../school_class/school_class.dart';
import 'class_room.dart';

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class ClassRoomException implements Exception {
  const ClassRoomException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// クラスが登録されていない。ルームは、クラス機能で登録済みのクラスにしかない
class ClassRoomClassNotFoundException extends ClassRoomException {
  ClassRoomClassNotFoundException(String id)
      : super('クラスID「$id」は登録されていないため、ルームを使えません');
}

/// 連絡事項が存在しない
class ClassPostNotFoundException extends ClassRoomException {
  const ClassPostNotFoundException() : super('連絡事項が見つかりません');
}

/// 共有ファイルが存在しない（記録はあるが中身が失われている場合も含む）
class ClassFileNotFoundException extends ClassRoomException {
  const ClassFileNotFoundException() : super('ファイルが見つかりません');
}

class ClassRoomPermissionException extends ClassRoomException {
  const ClassRoomPermissionException() : super('この操作を実行する権限がありません');
}

class ClassRoomUserNotFoundException extends ClassRoomException {
  ClassRoomUserNotFoundException(String email)
      : super('メールアドレス「$email」のユーザーが見つかりません');
}

/// 入力内容が正しくない（空・長すぎる・大きすぎるなど）
class InvalidClassRoomInputException extends ClassRoomException {
  const InvalidClassRoomInputException(super.message);
}

enum ClassFileSort { newest, oldest, nameAscending, nameDescending, sizeAscending, sizeDescending }

String effectiveActorId(String? actorId, String displayName) =>
    actorId ?? displayName;

UserRole effectiveRole(UserRole? role) => role ?? UserRole.admin;

bool canManageClassRoomContent({
  required String ownerId,
  required UserRole ownerRole,
  required String actorId,
  required UserRole actorRole,
}) =>
    ownerId.isNotEmpty &&
    (ownerId == actorId || actorRole.level > ownerRole.level);

/// タイトル・本文・投稿者名の入力チェック。問題があれば [InvalidClassRoomInputException]
void validatePostInput({
  required String author,
  required String title,
  required String body,
}) {
  validateAuthor(author);
  if (title.trim().isEmpty) {
    throw const InvalidClassRoomInputException('タイトルを入力してください');
  }
  if (title.trim().length > kMaxPostTitleLength) {
    throw const InvalidClassRoomInputException(
      'タイトルは$kMaxPostTitleLength文字以内で入力してください',
    );
  }
  if (body.trim().isEmpty) {
    throw const InvalidClassRoomInputException('本文を入力してください');
  }
  if (body.length > kMaxPostBodyLength) {
    throw const InvalidClassRoomInputException(
      '本文は$kMaxPostBodyLength文字以内で入力してください',
    );
  }
}

/// 投稿者名の入力チェック
void validateAuthor(String author) {
  if (author.trim().isEmpty) {
    throw const InvalidClassRoomInputException('投稿者名を入力してください');
  }
  if (author.trim().length > kMaxAuthorLength) {
    throw const InvalidClassRoomInputException(
      '投稿者名は$kMaxAuthorLength文字以内で入力してください',
    );
  }
}

/// アップロードするファイルの入力チェック
void validateFileInput({
  required String name,
  required String uploader,
  required int size,
}) {
  validateAuthor(uploader);
  if (name.trim().isEmpty) {
    throw const InvalidClassRoomInputException('ファイル名がありません');
  }
  if (size > kMaxClassFileBytes) {
    throw InvalidClassRoomInputException(
      'ファイル「$name」は大きすぎます（上限 ${formatFileSize(kMaxClassFileBytes)}）',
    );
  }
}

/// クラスルーム（連絡事項・共有ファイル）の保存先。クラスごとに持つ。
///
/// ルームはクラス機能（[ClassRepository]）で登録したクラスだけにあり、
/// 登録されていないクラスへの投稿・アップロードは [ClassRoomClassNotFoundException]。
///
/// 通常は [SqfliteClassRoomRepository]（端末内のSQLite＋ファイル保存）を使い、
/// テストではメモリ上の [InMemoryClassRoomRepository] を使う。
abstract class ClassRoomRepository {
  /// クラスの連絡事項を、新しい順で返す
  Future<List<ClassPost>> posts(String classId);

  /// 連絡事項を投稿する。入力が正しくなければ [InvalidClassRoomInputException]、
  /// クラスが無ければ [ClassRoomClassNotFoundException]
  Future<ClassPost> addPost({
    required String classId,
    required String author,
    required String title,
    required String body,
    String? authorId,
    UserRole? authorRole,
  });

  Future<void> updatePost({
    required int id,
    required String title,
    required String body,
    String? actorId,
    UserRole? actorRole,
  });

  /// 連絡事項を削除。本人または上位ロールのみ。
  Future<void> deletePost(
    int id, {
    String? actorId,
    UserRole? actorRole,
  });

  Future<ClassReply> addReply({
    required int postId,
    required String author,
    required String body,
    String? authorId,
    UserRole? authorRole,
  });

  Future<List<ClassMember>> members(String classId);

  Future<List<SchoolClass>> accessibleClasses({
    required ClassQuery query,
    required String userId,
    required UserRole role,
  });

  Future<void> addMember({
    required String classId,
    required String userId,
    required String displayName,
    required UserRole role,
  });

  Future<ClassMember> inviteMemberByEmail({
    required String classId,
    required String email,
  });

  Future<void> removeMember({
    required String classId,
    required String userId,
  });

  Future<void> markPostRead({
    required int postId,
    required String userId,
    required String displayName,
  });

  Future<ClassReadSummary> readSummary({
    required int postId,
    required String classId,
  });

  /// クラスの共有ファイルを、新しい順で返す
  Future<List<ClassFile>> files(
    String classId, {
    String query = '',
    ClassFileSort sort = ClassFileSort.newest,
  });

  /// ファイルをアップロードする。入力が正しくなければ [InvalidClassRoomInputException]、
  /// クラスが無ければ [ClassRoomClassNotFoundException]
  Future<ClassFile> addFile({
    required String classId,
    required String name,
    required Uint8List bytes,
    required String uploader,
    String? uploaderId,
    UserRole? uploaderRole,
  });

  /// ファイルの中身を取り出す。無ければ [ClassFileNotFoundException]
  Future<Uint8List> readFile(int id);

  /// ファイルを削除。無ければ [ClassFileNotFoundException]
  Future<void> deleteFile(
    int id, {
    String? actorId,
    UserRole? actorRole,
  });
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）。
///
/// [classRepository] を渡すと、クラスが登録済みかを確認する。
class InMemoryClassRoomRepository implements ClassRoomRepository {
  InMemoryClassRoomRepository({
    ClassRepository? classRepository,
    Iterable<AppUser> users = const [],
    DateTime Function()? now,
  })  : _classRepository = classRepository,
        _now = now ?? DateTime.now,
        _usersByEmail = {
          for (final user in users) user.email.trim().toLowerCase(): user,
        };

  final ClassRepository? _classRepository;
  final DateTime Function() _now;
  final Map<String, AppUser> _usersByEmail;

  final Map<int, ClassPost> _posts = {};
  final Map<int, List<ClassReply>> _replies = {};
  final Map<int, ClassFile> _files = {};
  final Map<int, Uint8List> _contents = {};
  final Map<String, Map<String, ClassMember>> _members = {};
  final Map<int, Map<String, ClassReadReceipt>> _reads = {};
  int _nextPostId = 1;
  int _nextReplyId = 1;
  int _nextFileId = 1;

  Future<void> _requireClass(String classId) async {
    final repo = _classRepository;
    if (repo != null && await repo.findById(classId) == null) {
      throw ClassRoomClassNotFoundException(classId);
    }
  }

  @override
  Future<List<ClassPost>> posts(String classId) async {
    return _posts.values
        .where((p) => p.classId == classId)
        .map(
          (p) => ClassPost(
            id: p.id,
            classId: p.classId,
            authorId: p.authorId,
            authorRole: p.authorRole,
            author: p.author,
            title: p.title,
            body: p.body,
            createdAt: p.createdAt,
            replies: List.unmodifiable(_replies[p.id] ?? const []),
          ),
        )
        .toList()
      ..sort((a, b) {
        final byTime = b.createdAt.compareTo(a.createdAt);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
  }

  @override
  Future<ClassPost> addPost({
    required String classId,
    required String author,
    required String title,
    required String body,
    String? authorId,
    UserRole? authorRole,
  }) async {
    validatePostInput(author: author, title: title, body: body);
    await _requireClass(classId);
    final post = ClassPost(
      id: _nextPostId++,
      classId: classId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      title: title.trim(),
      body: body.trim(),
      createdAt: _now(),
    );
    _posts[post.id] = post;
    return post;
  }

  @override
  Future<void> updatePost({
    required int id,
    required String title,
    required String body,
    String? actorId,
    UserRole? actorRole,
  }) async {
    final current = _posts[id];
    if (current == null) throw const ClassPostNotFoundException();
    if (!canManageClassRoomContent(
      ownerId: current.authorId,
      ownerRole: current.authorRole,
      actorId: effectiveActorId(actorId, current.author),
      actorRole: effectiveRole(actorRole),
    ) ||
        current.authorId != effectiveActorId(actorId, current.author)) {
      throw const ClassRoomPermissionException();
    }
    validatePostInput(author: current.author, title: title, body: body);
    _posts[id] = ClassPost(
      id: current.id,
      classId: current.classId,
      authorId: current.authorId,
      authorRole: current.authorRole,
      author: current.author,
      title: title.trim(),
      body: body.trim(),
      createdAt: current.createdAt,
      replies: current.replies,
    );
  }

  @override
  Future<void> deletePost(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final post = _posts[id];
    if (post == null) throw const ClassPostNotFoundException();
    if (!canManageClassRoomContent(
      ownerId: post.authorId,
      ownerRole: post.authorRole,
      actorId: effectiveActorId(actorId, post.author),
      actorRole: effectiveRole(actorRole),
    )) {
      throw const ClassRoomPermissionException();
    }
    _posts.remove(id);
    _replies.remove(id);
  }

  @override
  Future<ClassReply> addReply({
    required int postId,
    required String author,
    required String body,
    String? authorId,
    UserRole? authorRole,
  }) async {
    final post = _posts[postId];
    if (post == null) throw const ClassPostNotFoundException();
    validateAuthor(author);
    if (body.trim().isEmpty) {
      throw const InvalidClassRoomInputException('返信を入力してください');
    }
    if (body.trim().length > kMaxPostBodyLength) {
      throw const InvalidClassRoomInputException('返信は5000文字以内で入力してください');
    }
    final reply = ClassReply(
        id: _nextReplyId++,
      postId: postId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      body: body.trim(),
      createdAt: _now(),
    );
    _replies.putIfAbsent(postId, () => []).add(reply);
    return reply;
  }

  @override
  Future<List<ClassMember>> members(String classId) async =>
      (_members[classId]?.values ?? const <ClassMember>[]).toList()
        ..sort((a, b) => a.displayName.compareTo(b.displayName));

  @override
  Future<List<SchoolClass>> accessibleClasses({
    required ClassQuery query,
    required String userId,
    required UserRole role,
  }) async {
    final classes = await (_classRepository?.search(query) ?? Future.value([]));
    return [
      for (final schoolClass in classes)
        if (role == UserRole.admin ||
            schoolClass.createdBy == userId ||
            (_members[schoolClass.id]?.containsKey(userId) ?? false))
          schoolClass,
    ];
  }

  @override
  Future<void> addMember({
    required String classId,
    required String userId,
    required String displayName,
    required UserRole role,
  }) async {
    await _requireClass(classId);
    _members.putIfAbsent(classId, () => {})[userId] = ClassMember(
      classId: classId,
      userId: userId,
      displayName: displayName,
      role: role,
    );
  }

  @override
  Future<ClassMember> inviteMemberByEmail({
    required String classId,
    required String email,
  }) async {
    final user = _usersByEmail[email.trim().toLowerCase()];
    if (user == null) throw ClassRoomUserNotFoundException(email);
    final member = ClassMember(
      classId: classId,
      userId: user.id,
      displayName: user.displayName,
      role: user.role,
    );
    await addMember(
      classId: classId,
      userId: member.userId,
      displayName: member.displayName,
      role: member.role,
    );
    return member;
  }

  @override
  Future<void> removeMember({
    required String classId,
    required String userId,
  }) async {
    _members[classId]?.remove(userId);
  }

  @override
  Future<void> markPostRead({
    required int postId,
    required String userId,
    required String displayName,
  }) async {
    if (!_posts.containsKey(postId)) throw const ClassPostNotFoundException();
    _reads.putIfAbsent(postId, () => {})[userId] = ClassReadReceipt(
      userId: userId,
      displayName: displayName,
      readAt: _now(),
    );
  }

  @override
  Future<ClassReadSummary> readSummary({
    required int postId,
    required String classId,
  }) async {
    if (!_posts.containsKey(postId)) throw const ClassPostNotFoundException();
    return ClassReadSummary(
      readers: (_reads[postId]?.values ?? const <ClassReadReceipt>[]).toList()
        ..sort((a, b) => a.readAt.compareTo(b.readAt)),
      memberCount: (_members[classId]?.length ?? 0),
    );
  }

  @override
  Future<List<ClassFile>> files(
    String classId, {
    String query = '',
    ClassFileSort sort = ClassFileSort.newest,
  }) async {
    final normalized = query.trim().toLowerCase();
    final result = _files.values.where((f) {
      return f.classId == classId &&
          (normalized.isEmpty || f.name.toLowerCase().contains(normalized));
    }).toList();
    result.sort((a, b) {
      final comparison = switch (sort) {
        ClassFileSort.newest => b.uploadedAt.compareTo(a.uploadedAt),
        ClassFileSort.oldest => a.uploadedAt.compareTo(b.uploadedAt),
        ClassFileSort.nameAscending => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        ClassFileSort.nameDescending => b.name.toLowerCase().compareTo(a.name.toLowerCase()),
        ClassFileSort.sizeAscending => a.size.compareTo(b.size),
        ClassFileSort.sizeDescending => b.size.compareTo(a.size),
      };
      return comparison != 0 ? comparison : b.id.compareTo(a.id);
    });
    return result;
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
    await _requireClass(classId);
    final file = ClassFile(
      id: _nextFileId++,
      classId: classId,
      uploaderId: effectiveActorId(uploaderId, uploader),
      uploaderRole: effectiveRole(uploaderRole),
      name: name.trim(),
      size: bytes.length,
      uploader: uploader.trim(),
      uploadedAt: _now(),
    );
    _files[file.id] = file;
    _contents[file.id] = Uint8List.fromList(bytes);
    return file;
  }

  @override
  Future<Uint8List> readFile(int id) async {
    final content = _contents[id];
    if (content == null) throw const ClassFileNotFoundException();
    return Uint8List.fromList(content);
  }

  @override
  Future<void> deleteFile(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final file = _files[id];
    if (file == null) throw const ClassFileNotFoundException();
    if (!canManageClassRoomContent(
      ownerId: file.uploaderId,
      ownerRole: file.uploaderRole,
      actorId: effectiveActorId(actorId, file.uploader),
      actorRole: effectiveRole(actorRole),
    )) {
      throw const ClassRoomPermissionException();
    }
    _files.remove(id);
    _contents.remove(id);
  }
}
