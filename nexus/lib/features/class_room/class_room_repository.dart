import 'dart:typed_data';

import '../auth/user.dart';
import '../chat/chat.dart'
    show detectChatImageMime, kChatImageMimeTypes, stripChatMarkup;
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

/// コメントが存在しない
class ClassReplyNotFoundException extends ClassRoomException {
  const ClassReplyNotFoundException() : super('コメントが見つかりません');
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

/// 限定公開の対象を整える（重複・空文字を除く）。
/// 限定公開にできるのは教員（学生以外）だけで、学生が指定したときは [ClassRoomPermissionException]。
/// 対象が空なら全員に公開（学生でもできる）
List<String> normalizePostRecipients(
  Iterable<String> ids, {
  required UserRole actorRole,
}) {
  final unique = <String>{
    for (final id in ids)
      if (id.trim().isNotEmpty) id,
  };
  if (unique.isEmpty) return const [];
  if (!actorRole.isStaff) throw const ClassRoomPermissionException();
  return unique.toList();
}

/// 限定公開の対象が、クラスに所属する学生ではないときのエラー
class InvalidPostRecipientException extends InvalidClassRoomInputException {
  const InvalidPostRecipientException()
      : super('公開する相手は、このクラスに所属する学生から選んでください');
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

/// タイトル・本文・投稿者名の入力チェック。問題があれば [InvalidClassRoomInputException]。
///
/// 画像がある投稿は、本文が空でもよい（[hasImages]）。装飾の記号（`[b]` など）だけで
/// 中身が無い本文も、空として扱う
void validatePostInput({
  required String author,
  required String title,
  required String body,
  bool hasImages = false,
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
  if (stripChatMarkup(body).trim().isEmpty && !hasImages) {
    throw const InvalidClassRoomInputException('本文を入力してください');
  }
  if (body.length > kMaxPostBodyLength) {
    throw const InvalidClassRoomInputException(
      '本文は$kMaxPostBodyLength文字以内で入力してください',
    );
  }
}

/// コメント（返信）の入力チェック
void validateReplyBody(String body) {
  if (stripChatMarkup(body).trim().isEmpty) {
    throw const InvalidClassRoomInputException('返信を入力してください');
  }
  if (body.trim().length > kMaxPostBodyLength) {
    throw const InvalidClassRoomInputException(
      '返信は$kMaxPostBodyLength文字以内で入力してください',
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

/// 選んだ画像のバイト列を、添付できる [ClassPostImage] にする。
/// 空・大きすぎる・対応していない形式なら [InvalidClassRoomInputException]
ClassPostImage classPostImageFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw const InvalidClassRoomInputException('画像が空です');
  }
  if (bytes.length > kMaxPostImageBytes) {
    throw InvalidClassRoomInputException(
      '画像が大きすぎます（${kMaxPostImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }
  final mime = detectChatImageMime(bytes);
  if (mime == null) {
    throw const InvalidClassRoomInputException(
      '対応していない画像です（PNG・JPEG・GIF・WebP を選んでください）',
    );
  }
  return ClassPostImage(bytes: bytes, mime: mime);
}

/// 保存する前の画像の最終チェック。[existing] は、すでに付いている画像の枚数。
/// リポジトリが呼ぶ（画面を通らない経路でも守る）
void validatePostImages(List<ClassPostImage> images, {int existing = 0}) {
  if (existing + images.length > kMaxPostImages) {
    throw const InvalidClassRoomInputException(
      '画像は1つの投稿に$kMaxPostImages枚までです',
    );
  }
  for (final image in images) {
    if (!kChatImageMimeTypes.contains(image.mime)) {
      throw const InvalidClassRoomInputException('対応していない画像です');
    }
    if (image.bytes.isEmpty) {
      throw const InvalidClassRoomInputException('画像が空です');
    }
    if (image.bytes.length > kMaxPostImageBytes) {
      throw InvalidClassRoomInputException(
        '画像が大きすぎます（${kMaxPostImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
      );
    }
  }
}

/// リアクションの絵文字のチェック
void validateReactionEmoji(String emoji) {
  if (!kClassReactionEmojis.contains(emoji)) {
    throw const InvalidClassRoomInputException('使えないリアクションです');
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
  if (name.trim().length > 255) {
    throw const InvalidClassRoomInputException('ファイル名は255文字以内にしてください');
  }
  if (size <= 0) {
    throw InvalidClassRoomInputException('ファイル「$name」は空です');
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
/// 通常は `ApiClassRoomRepository`（AWS バックエンド＋S3）を使い、
/// テストではメモリ上の [InMemoryClassRoomRepository] を使う。
abstract class ClassRoomRepository {
  /// クラスの連絡事項を、新しい順で返す。
  ///
  /// [viewerId] と [viewerRole] を渡すと、その人が見られる投稿だけを返す
  /// （特定の学生だけに公開した投稿は、投稿者・管理者・対象の学生以外には見えない）。
  /// どちらかを省略すると全部返す（ログインなしの開発用や、通知の作成など内部の用途）
  Future<List<ClassPost>> posts(
    String classId, {
    String? viewerId,
    UserRole? viewerRole,
  });

  /// 連絡事項を投稿する（画像は [images]。最大 [kMaxPostImages] 枚。タグは [tags]）。
  /// 入力が正しくなければ [InvalidClassRoomInputException]、
  /// クラスが無ければ [ClassRoomClassNotFoundException]
  ///
  /// [recipientIds] を渡すと、その学生だけに公開する（空ならクラスの全員に公開）。
  /// 限定公開にできるのは教員（学生以外）だけで、学生が指定したときは [ClassRoomPermissionException]。
  /// 対象がこのクラスに所属する学生でないときは [InvalidPostRecipientException]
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
  });

  /// 連絡事項を編集する。投稿者本人だけができる。更新後の投稿を返す。
  ///
  /// 画像は、[removeImageIds] を外して [addImages] を足す。タグは [tags] に差し替える
  /// （null なら今のまま。空のリストなら全部外す）。
  /// タイトル・本文・画像・タグのどれも変わらなければ何もせず、編集済みにもしない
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
  });

  /// [userId] がまだ読んでいない、掲示板の投稿を新しい順で返す（ホーム画面の「お知らせ」用）。
  ///
  /// 対象は、[userId] が入れるクラス（管理者も含め、作成したクラスか所属しているクラスだけ）の
  /// 投稿のうち、自分の投稿ではなく、まだ既読にしていないもの。最大 [limit] 件
  Future<List<ClassPostDigest>> unreadPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  });

  /// タグ（重要・締切）の付いた投稿を新しい順で返す（ホーム画面の「重要系」用）。
  ///
  /// 読んだかどうか・自分の投稿かどうかにかかわらず、入れるクラスの投稿が対象。最大 [limit] 件
  Future<List<ClassPostDigest>> taggedPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  });

  /// クラスの投稿を、[userId] がすべて読んだことにする（掲示板を開いたとき）。
  /// 自分の投稿は対象にしない。すでに既読のものはそのまま
  Future<void> markClassPostsRead({
    required String classId,
    required String userId,
    required String displayName,
    UserRole? role,
  });

  /// 連絡事項を削除。本人または上位ロールのみ。
  Future<void> deletePost(
    int id, {
    String? actorId,
    UserRole? actorRole,
  });

  /// 投稿にコメントする。[parentReplyId] を渡すと、そのコメントへの返信になる
  /// （同じ投稿のコメントでなければ [ClassReplyNotFoundException]）
  Future<ClassReply> addReply({
    required int postId,
    required String author,
    required String body,
    String? authorId,
    UserRole? authorRole,
    int? parentReplyId,
  });

  /// リアクションを付ける。すでに同じ絵文字を付けていれば外す。
  /// 付けたら true、外したら false。使えない絵文字は [InvalidClassRoomInputException]
  Future<bool> toggleReaction({
    required ClassReactionTarget target,
    required int targetId,
    required String userId,
    required String emoji,
  });

  /// 投稿の添付画像の中身。無ければ null
  Future<ClassPostImage?> postImage(int imageId);

  Future<List<ClassMember>> members(String classId);

  /// [userId] が入れるクラス。管理者も含め、自分が作成したクラスか、所属しているクラスだけ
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

class _StoredImage {
  _StoredImage(this.id, this.image);

  final int id;
  final ClassPostImage image;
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
  final Map<int, List<_StoredImage>> _images = {};
  final Map<int, List<MapEntry<String, String>>> _postReactions = {};
  final Map<int, List<MapEntry<String, String>>> _replyReactions = {};
  final Map<int, ClassFile> _files = {};
  final Map<int, Uint8List> _contents = {};
  final Map<String, Map<String, ClassMember>> _members = {};
  final Map<int, Map<String, ClassReadReceipt>> _reads = {};
  int _nextPostId = 1;
  int _nextReplyId = 1;
  int _nextImageId = 1;
  int _nextFileId = 1;

  Future<void> _requireClass(String classId) async {
    final repo = _classRepository;
    if (repo != null && await repo.findById(classId) == null) {
      throw ClassRoomClassNotFoundException(classId);
    }
  }

  /// 保存している投稿に、画像・リアクション・コメントを付けて返す
  ClassPost _view(ClassPost post) {
    return post.copyWith(
      imageIds: [
        for (final image in _images[post.id] ?? const <_StoredImage>[]) image.id,
      ],
      reactions: groupClassReactions(_postReactions[post.id] ?? const []),
      replies: List.unmodifiable([
        for (final reply in _replies[post.id] ?? const <ClassReply>[])
          reply.copyWith(
            reactions: groupClassReactions(_replyReactions[reply.id] ?? const []),
          ),
      ]),
    );
  }

  @override
  Future<List<ClassPost>> posts(
    String classId, {
    String? viewerId,
    UserRole? viewerRole,
  }) async {
    return _posts.values
        .where((p) => p.classId == classId)
        .where(
          (p) =>
              viewerId == null ||
              viewerRole == null ||
              p.isVisibleTo(viewerId, viewerRole),
        )
        .map(_view)
        .toList()
      ..sort((a, b) {
        final byTime = b.createdAt.compareTo(a.createdAt);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
  }

  /// 限定公開の対象が、クラスに所属する学生だけか確かめる
  void _requireStudentMembers(String classId, List<String> recipientIds) {
    for (final id in recipientIds) {
      final member = _members[classId]?[id];
      if (member == null || !member.role.isStudent) {
        throw const InvalidPostRecipientException();
      }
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
    final recipients = normalizePostRecipients(
      recipientIds,
      actorRole: effectiveRole(authorRole),
    );
    await _requireClass(classId);
    _requireStudentMembers(classId, recipients);
    final post = ClassPost(
      id: _nextPostId++,
      classId: classId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      title: title.trim(),
      body: body.trim(),
      createdAt: _now(),
      tags: decodeClassPostTags(encodeClassPostTags(tags)),
      recipientIds: recipients,
    );
    _posts[post.id] = post;
    if (images.isNotEmpty) {
      _images[post.id] = [
        for (final image in images) _StoredImage(_nextImageId++, image),
      ];
    }
    return _view(post);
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
    final stored = _images[id] ?? <_StoredImage>[];
    final removing = [
      for (final image in stored)
        if (removeImageIds.contains(image.id)) image,
    ];
    final remaining = stored.length - removing.length;
    validatePostInput(
      author: current.author,
      title: title,
      body: body,
      hasImages: remaining + addImages.length > 0,
    );
    validatePostImages(addImages, existing: remaining);

    final newTitle = title.trim();
    final newBody = body.trim();
    final newTags = tags == null
        ? current.tags
        : decodeClassPostTags(encodeClassPostTags(tags));
    final newRecipients = recipientIds == null
        ? current.recipientIds
        : normalizePostRecipients(
            recipientIds,
            actorRole: effectiveRole(actorRole),
          );
    if (recipientIds != null &&
        !sameClassPostRecipients(newRecipients, current.recipientIds)) {
      _requireStudentMembers(current.classId, newRecipients);
    }
    final changed = newTitle != current.title ||
        newBody != current.body ||
        removing.isNotEmpty ||
        addImages.isNotEmpty ||
        !sameClassPostRecipients(newRecipients, current.recipientIds) ||
        !sameClassPostTags(newTags, current.tags);
    if (!changed) return _view(current);

    stored.removeWhere((image) => removeImageIds.contains(image.id));
    for (final image in addImages) {
      stored.add(_StoredImage(_nextImageId++, image));
    }
    _images[id] = stored;
    _posts[id] = current.copyWith(
      title: newTitle,
      body: newBody,
      editedAt: _now(),
      tags: newTags,
      recipientIds: newRecipients,
    );
    return _view(_posts[id]!);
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
    for (final reply in _replies.remove(id) ?? const <ClassReply>[]) {
      _replyReactions.remove(reply.id);
    }
    _postReactions.remove(id);
    _images.remove(id);
    _reads.remove(id);
  }

  /// [userId] が入れるクラスの投稿のうち、[test] に合うものを新しい順で [limit] 件
  Future<List<ClassPostDigest>> _digests({
    required String userId,
    required UserRole role,
    required bool Function(ClassPost post) test,
    required int limit,
  }) async {
    final newestFirst = _posts.values.where(test).toList()
      ..sort((a, b) {
        final byTime = b.createdAt.compareTo(a.createdAt);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
    final classes = <String, SchoolClass?>{};
    final result = <ClassPostDigest>[];
    for (final post in newestFirst) {
      if (result.length >= limit) break;
      if (!classes.containsKey(post.classId)) {
        classes[post.classId] = await _classRepository?.findById(post.classId);
      }
      final schoolClass = classes[post.classId];
      // 管理者も、自分が作成したクラスか、所属しているクラスだけ
      final canEnter = schoolClass?.createdBy == userId ||
          (_members[post.classId]?.containsKey(userId) ?? false);
      if (!canEnter) continue;
      if (!post.isVisibleTo(userId, role)) continue;
      result.add(
        ClassPostDigest(
          post: _view(post),
          className: schoolClass?.name ?? post.classId,
        ),
      );
    }
    return result;
  }

  @override
  Future<List<ClassPostDigest>> unreadPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  }) {
    return _digests(
      userId: userId,
      role: role,
      limit: limit,
      test: (post) =>
          post.authorId != userId &&
          !(_reads[post.id]?.containsKey(userId) ?? false),
    );
  }

  @override
  Future<List<ClassPostDigest>> taggedPosts({
    required String userId,
    required UserRole role,
    int limit = 20,
  }) {
    return _digests(
      userId: userId,
      role: role,
      limit: limit,
      test: (post) => post.tags.isNotEmpty,
    );
  }

  @override
  Future<void> markClassPostsRead({
    required String classId,
    required String userId,
    required String displayName,
    UserRole? role,
  }) async {
    for (final post in _posts.values) {
      if (post.classId != classId || post.authorId == userId) continue;
      // 見られない限定公開の投稿は、読んだことにしない
      if (!post.isVisibleTo(userId, role ?? UserRole.student)) continue;
      _reads.putIfAbsent(post.id, () => {}).putIfAbsent(
            userId,
            () => ClassReadReceipt(
              userId: userId,
              displayName: displayName,
              readAt: _now(),
            ),
          );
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
    final post = _posts[postId];
    if (post == null) throw const ClassPostNotFoundException();
    validateAuthor(author);
    validateReplyBody(body);
    if (parentReplyId != null &&
        !(_replies[postId] ?? const <ClassReply>[])
            .any((reply) => reply.id == parentReplyId)) {
      throw const ClassReplyNotFoundException();
    }
    final reply = ClassReply(
      id: _nextReplyId++,
      postId: postId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      body: body.trim(),
      createdAt: _now(),
      parentReplyId: parentReplyId,
    );
    _replies.putIfAbsent(postId, () => []).add(reply);
    return reply;
  }

  @override
  Future<bool> toggleReaction({
    required ClassReactionTarget target,
    required int targetId,
    required String userId,
    required String emoji,
  }) async {
    validateReactionEmoji(emoji);
    final Map<int, List<MapEntry<String, String>>> store;
    switch (target) {
      case ClassReactionTarget.post:
        if (!_posts.containsKey(targetId)) {
          throw const ClassPostNotFoundException();
        }
        store = _postReactions;
      case ClassReactionTarget.reply:
        final exists = _replies.values.any(
          (replies) => replies.any((reply) => reply.id == targetId),
        );
        if (!exists) throw const ClassReplyNotFoundException();
        store = _replyReactions;
    }
    final list = store.putIfAbsent(targetId, () => []);
    final index = list.indexWhere(
      (entry) => entry.key == emoji && entry.value == userId,
    );
    if (index >= 0) {
      list.removeAt(index);
      return false;
    }
    list.add(MapEntry(emoji, userId));
    return true;
  }

  @override
  Future<ClassPostImage?> postImage(int imageId) async {
    for (final images in _images.values) {
      for (final image in images) {
        if (image.id == imageId) return image.image;
      }
    }
    return null;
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
        if (schoolClass.createdBy == userId ||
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
    final readPost = _posts[postId]!;
    return ClassReadSummary(
      readers: (_reads[postId]?.values ?? const <ClassReadReceipt>[]).toList()
        ..sort((a, b) => a.readAt.compareTo(b.readAt)),
      // 限定公開の投稿は、対象の学生の人数が分母
      memberCount: readPost.isRestricted
          ? readPost.recipientIds.length
          : (_members[classId]?.length ?? 0),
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
