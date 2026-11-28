import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../auth/user.dart';
import '../school_class/school_class.dart';
import 'class_room.dart';
import 'class_room_repository.dart';

/// 端末内のSQLite（sqflite）と、ファイル保存用のフォルダに保存する実装。
///
/// 連絡事項・ファイルの情報は DB（AppDatabase.schema の class_posts / class_files）、
/// ファイルの中身は [filesDirectory] の中に「ファイルID」の名前で保存する。
/// （元のファイル名は DB に持つので、同じ名前のファイルを複数置いても衝突しない）
///
/// 投稿に添える画像は、ファイルと違って小さく数も限られるので、DB（class_post_images）に直接入れる。
/// コメント・リアクションも DB（class_post_replies / class_post_reactions / class_reply_reactions）。
///
/// Web（ブラウザ）ではフォルダを使えないため [filesDirectory] を null にする。
/// そのときファイルの中身は、同じ DB の `class_file_contents` テーブル（初回に自動で作る）に保存する。
class SqfliteClassRoomRepository implements ClassRoomRepository {
  SqfliteClassRoomRepository(
    this._db, {
    this.filesDirectory,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Database _db;

  /// ファイルの中身を保存するフォルダ（無ければ作る）。null のときは DB 内のテーブルに保存する（Web 用）
  final Directory? filesDirectory;

  final DateTime Function() _now;

  static const String _postsTable = 'class_posts';
  static const String _filesTable = 'class_files';
  static const String _contentsTable = 'class_file_contents';

  bool _contentsTableReady = false;

  File _fileFor(Directory directory, int id) =>
      File(p.join(directory.path, '$id'));

  /// Web 用のファイル中身テーブルを用意する。
  /// スキーマのバージョンを上げないで済むよう、使うときに作る。
  Future<void> _ensureContentsTable() async {
    if (_contentsTableReady) return;
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS $_contentsTable ('
      'file_id INTEGER PRIMARY KEY, content BLOB NOT NULL)',
    );
    _contentsTableReady = true;
  }

  Future<void> _writeContent(int id, Uint8List bytes) async {
    final directory = filesDirectory;
    if (directory == null) {
      await _ensureContentsTable();
      await _db.insert(
        _contentsTable,
        {'file_id': id, 'content': bytes},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await directory.create(recursive: true);
    await _fileFor(directory, id).writeAsBytes(bytes, flush: true);
  }

  /// 中身を読む。無ければ null
  Future<Uint8List?> _readContent(int id) async {
    final directory = filesDirectory;
    if (directory == null) {
      await _ensureContentsTable();
      final rows = await _db.query(
        _contentsTable,
        columns: ['content'],
        where: 'file_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return Uint8List.fromList(rows.first['content']! as List<int>);
    }
    final file = _fileFor(directory, id);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<void> _deleteContent(int id) async {
    final directory = filesDirectory;
    if (directory == null) {
      await _ensureContentsTable();
      await _db.delete(_contentsTable, where: 'file_id = ?', whereArgs: [id]);
      return;
    }
    final file = _fileFor(directory, id);
    if (await file.exists()) await file.delete();
  }

  Future<void> _requireClass(DatabaseExecutor db, String classId) async {
    final rows = await db.query(
      'classes',
      columns: ['class_id'],
      where: 'class_id = ?',
      whereArgs: [classId],
      limit: 1,
    );
    if (rows.isEmpty) throw ClassRoomClassNotFoundException(classId);
  }

  /// 投稿を、画像・コメント・リアクションつきで読む。新しい順。
  ///
  /// [filter] は class_posts（別名 p）への条件（例: `p.class_id = ?`）。
  /// 投稿ごとに問い合わせを繰り返さないよう、種類ごとに1回でまとめて読んで振り分ける
  Future<List<ClassPost>> _loadPosts(String filter, List<Object?> args) async {
    final postRows = await _db.rawQuery(
      'SELECT p.* FROM $_postsTable p WHERE $filter '
      'ORDER BY p.created_at DESC, p.post_id DESC',
      args,
    );
    if (postRows.isEmpty) return const [];

    final replyRows = await _db.rawQuery(
      'SELECT r.* FROM class_post_replies r '
      'JOIN $_postsTable p ON p.post_id = r.post_id WHERE $filter '
      'ORDER BY r.created_at ASC, r.reply_id ASC',
      args,
    );
    final imageRows = await _db.rawQuery(
      'SELECT i.image_id, i.post_id FROM class_post_images i '
      'JOIN $_postsTable p ON p.post_id = i.post_id WHERE $filter '
      'ORDER BY i.sort_order ASC, i.image_id ASC',
      args,
    );
    final postReactionRows = await _db.rawQuery(
      'SELECT x.post_id, x.emoji, x.user_id FROM class_post_reactions x '
      'JOIN $_postsTable p ON p.post_id = x.post_id WHERE $filter '
      'ORDER BY x.created_at ASC',
      args,
    );
    final replyReactionRows = await _db.rawQuery(
      'SELECT x.reply_id, x.emoji, x.user_id FROM class_reply_reactions x '
      'JOIN class_post_replies r ON r.reply_id = x.reply_id '
      'JOIN $_postsTable p ON p.post_id = r.post_id WHERE $filter '
      'ORDER BY x.created_at ASC',
      args,
    );
    final recipientRows = await _db.rawQuery(
      'SELECT x.post_id, x.user_id FROM class_post_recipients x '
      'JOIN $_postsTable p ON p.post_id = x.post_id WHERE $filter '
      'ORDER BY x.rowid ASC',
      args,
    );
    final recipientsByPost = <int, List<String>>{};
    for (final row in recipientRows) {
      recipientsByPost
          .putIfAbsent(row['post_id']! as int, () => [])
          .add(row['user_id']! as String);
    }

    final imageIdsByPost = <int, List<int>>{};
    for (final row in imageRows) {
      imageIdsByPost
          .putIfAbsent(row['post_id']! as int, () => [])
          .add(row['image_id']! as int);
    }
    final postReactions = <int, List<MapEntry<String, String>>>{};
    for (final row in postReactionRows) {
      postReactions.putIfAbsent(row['post_id']! as int, () => []).add(
        MapEntry(row['emoji']! as String, row['user_id']! as String),
      );
    }
    final replyReactions = <int, List<MapEntry<String, String>>>{};
    for (final row in replyReactionRows) {
      replyReactions.putIfAbsent(row['reply_id']! as int, () => []).add(
        MapEntry(row['emoji']! as String, row['user_id']! as String),
      );
    }
    final repliesByPost = <int, List<ClassReply>>{};
    for (final row in replyRows) {
      final reply = _replyFromRow(row).copyWith(
        reactions: groupClassReactions(
          replyReactions[row['reply_id']! as int] ?? const [],
        ),
      );
      repliesByPost.putIfAbsent(reply.postId, () => []).add(reply);
    }

    return [
      for (final row in postRows)
        _postFromRow(row).copyWith(
          imageIds: imageIdsByPost[row['post_id']! as int] ?? const [],
          reactions: groupClassReactions(
            postReactions[row['post_id']! as int] ?? const [],
          ),
          replies: repliesByPost[row['post_id']! as int] ?? const [],
          recipientIds: recipientsByPost[row['post_id']! as int] ?? const [],
        ),
    ];
  }

  Future<ClassPost> _loadPost(int id) async {
    final posts = await _loadPosts('p.post_id = ?', [id]);
    if (posts.isEmpty) throw const ClassPostNotFoundException();
    return posts.single;
  }

  /// [userId]（役割 [role]）が見られる投稿だけに絞る条件（class_posts は別名 p）。
  ///
  /// 公開範囲を限っていない投稿は誰でも、限っている投稿は投稿者本人・対象の学生・管理者だけ
  ({String sql, List<Object?> args}) _visibleTo(String userId, UserRole role) {
    if (role.isAdmin) return (sql: '1 = 1', args: const <Object?>[]);
    return (
      sql: 'NOT EXISTS (SELECT 1 FROM class_post_recipients vr '
          'WHERE vr.post_id = p.post_id) '
          'OR p.author_id = ? '
          'OR EXISTS (SELECT 1 FROM class_post_recipients vr2 '
          'WHERE vr2.post_id = p.post_id AND vr2.user_id = ?)',
      args: <Object?>[userId, userId],
    );
  }

  /// 限定公開の対象が、クラスに所属する学生だけか確かめる
  Future<void> _requireStudentMembers(
    DatabaseExecutor db,
    String classId,
    List<String> recipientIds,
  ) async {
    for (final id in recipientIds) {
      final rows = await db.rawQuery(
        'SELECT 1 FROM class_members cm '
        'JOIN users u ON u.user_id = cm.user_id '
        "WHERE cm.class_id = ? AND cm.user_id = ? AND u.role = 'student' "
        'LIMIT 1',
        [classId, id],
      );
      if (rows.isEmpty) throw const InvalidPostRecipientException();
    }
  }

  Future<List<String>> _recipientsOf(DatabaseExecutor db, int postId) async {
    final rows = await db.query(
      'class_post_recipients',
      columns: ['user_id'],
      where: 'post_id = ?',
      whereArgs: [postId],
      orderBy: 'rowid ASC',
    );
    return [for (final row in rows) row['user_id']! as String];
  }

  @override
  Future<List<ClassPost>> posts(
    String classId, {
    String? viewerId,
    UserRole? viewerRole,
  }) {
    if (viewerId == null || viewerRole == null) {
      return _loadPosts('p.class_id = ?', [classId]);
    }
    final visible = _visibleTo(viewerId, viewerRole);
    return _loadPosts(
      'p.class_id = ? AND (${visible.sql})',
      [classId, ...visible.args],
    );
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
    final createdAt = _now();
    final id = await _db.transaction((txn) async {
      await _requireClass(txn, classId);
      await _requireStudentMembers(txn, classId, recipients);
      final id = await txn.insert(_postsTable, {
        'class_id': classId,
        'author_id': effectiveActorId(authorId, author),
        'author_role': effectiveRole(authorRole).dbValue,
        'author': author.trim(),
        'title': title.trim(),
        'body': body.trim(),
        'created_at': createdAt.toIso8601String(),
        'tags': encodeClassPostTags(tags),
      });
      for (var i = 0; i < images.length; i++) {
        await txn.insert('class_post_images', {
          'post_id': id,
          'mime': images[i].mime,
          'image': images[i].bytes,
          'sort_order': i,
        });
      }
      for (final userId in recipients) {
        await txn.insert('class_post_recipients', {
          'post_id': id,
          'user_id': userId,
        });
      }
      return id;
    });
    return _loadPost(id);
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
    final rows = await _db.query(
      _postsTable,
      where: 'post_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw const ClassPostNotFoundException();
    final current = _postFromRow(rows.first);
    final effectiveId = effectiveActorId(actorId, current.author);
    if (current.authorId != effectiveId) {
      throw const ClassRoomPermissionException();
    }

    final imageRows = await _db.query(
      'class_post_images',
      columns: ['image_id'],
      where: 'post_id = ?',
      whereArgs: [id],
    );
    final existingIds = [for (final row in imageRows) row['image_id']! as int];
    final removing = [
      for (final imageId in existingIds)
        if (removeImageIds.contains(imageId)) imageId,
    ];
    final remaining = existingIds.length - removing.length;

    validatePostInput(
      author: current.author,
      title: title,
      body: body,
      hasImages: remaining + addImages.length > 0,
    );
    validatePostImages(addImages, existing: remaining);

    final newTitle = title.trim();
    final newBody = body.trim();
    final newTags = tags == null ? current.tags : decodeClassPostTags(encodeClassPostTags(tags));
    final currentRecipients = await _recipientsOf(_db, id);
    final newRecipients = recipientIds == null
        ? currentRecipients
        : normalizePostRecipients(
            recipientIds,
            actorRole: effectiveRole(actorRole),
          );
    final recipientsChanged =
        !sameClassPostRecipients(newRecipients, currentRecipients);
    if (recipientsChanged) {
      await _requireStudentMembers(_db, current.classId, newRecipients);
    }
    final changed = newTitle != current.title ||
        newBody != current.body ||
        removing.isNotEmpty ||
        addImages.isNotEmpty ||
        recipientsChanged ||
        !sameClassPostTags(newTags, current.tags);
    if (!changed) return _loadPost(id);

    final editedAt = _now();
    await _db.transaction((txn) async {
      await txn.update(
        _postsTable,
        {
          'title': newTitle,
          'body': newBody,
          'edited_at': editedAt.toIso8601String(),
          'tags': encodeClassPostTags(newTags),
        },
        where: 'post_id = ?',
        whereArgs: [id],
      );
      for (final imageId in removing) {
        await txn.delete(
          'class_post_images',
          where: 'image_id = ? AND post_id = ?',
          whereArgs: [imageId, id],
        );
      }
      if (recipientsChanged) {
        await txn.delete(
          'class_post_recipients',
          where: 'post_id = ?',
          whereArgs: [id],
        );
        for (final userId in newRecipients) {
          await txn.insert('class_post_recipients', {
            'post_id': id,
            'user_id': userId,
          });
        }
      }
      if (addImages.isNotEmpty) {
        final maxRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(sort_order), -1) AS max_order '
          'FROM class_post_images WHERE post_id = ?',
          [id],
        );
        var order = (maxRows.first['max_order']! as int) + 1;
        for (final image in addImages) {
          await txn.insert('class_post_images', {
            'post_id': id,
            'mime': image.mime,
            'image': image.bytes,
            'sort_order': order++,
          });
        }
      }
    });
    return _loadPost(id);
  }

  /// [userId] が入れるクラスの投稿のうち、[condition]（class_posts は別名 p）に合うものを新しい順で読む。
  ///
  /// 入れるクラスは、管理者なら全クラス。それ以外は、作成したクラスか、所属しているクラス
  Future<List<ClassPostDigest>> _digests({
    required String userId,
    required UserRole role,
    required String condition,
    List<Object?> conditionArgs = const [],
    required int limit,
  }) async {
    final args = <Object?>[];
    var access = '1 = 1';
    if (role != UserRole.admin) {
      access = '(c.created_by = ? OR EXISTS ('
          'SELECT 1 FROM class_members cm '
          'WHERE cm.class_id = p.class_id AND cm.user_id = ?))';
      args.addAll([userId, userId]);
    }
    args.addAll(conditionArgs);
    // 限定公開の投稿は、見られる人の分だけ
    final visible = _visibleTo(userId, role);
    args.addAll(visible.args);
    args.add(limit);
    final rows = await _db.rawQuery(
      'SELECT p.*, c.name AS class_name FROM $_postsTable p '
      'JOIN classes c ON c.class_id = p.class_id '
      'WHERE $access AND ($condition) AND (${visible.sql}) '
      'ORDER BY p.created_at DESC, p.post_id DESC LIMIT ?',
      args,
    );
    return [
      for (final row in rows)
        ClassPostDigest(
          post: _postFromRow(row),
          className: row['class_name']! as String,
        ),
    ];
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
      condition: 'p.author_id <> ? AND NOT EXISTS ('
          'SELECT 1 FROM class_post_reads r '
          'WHERE r.post_id = p.post_id AND r.user_id = ?)',
      conditionArgs: [userId, userId],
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
      condition: "p.tags <> ''",
    );
  }

  @override
  Future<void> markClassPostsRead({
    required String classId,
    required String userId,
    required String displayName,
    UserRole? role,
  }) async {
    // すでに既読のものは、読んだ時刻を変えないようそのままにする（INSERT OR IGNORE）。
    // 見られない限定公開の投稿は、読んだことにしない
    final visible = _visibleTo(userId, role ?? UserRole.student);
    await _db.rawInsert(
      'INSERT OR IGNORE INTO class_post_reads (post_id, user_id, read_at) '
      'SELECT p.post_id, ?, ? FROM $_postsTable p '
      'WHERE p.class_id = ? AND p.author_id <> ? AND (${visible.sql})',
      [userId, _now().toIso8601String(), classId, userId, ...visible.args],
    );
  }

  @override
  Future<void> deletePost(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final rows = await _db.query(
      _postsTable,
      columns: ['author_id', 'author', 'author_role'],
      where: 'post_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw const ClassPostNotFoundException();
    final ownerId = rows.first['author_id']! as String;
    final ownerRole = UserRole.fromDbValue(rows.first['author_role']! as String);
    if (!canManageClassRoomContent(
      ownerId: ownerId,
      ownerRole: ownerRole,
      actorId: effectiveActorId(actorId, rows.first['author']! as String),
      actorRole: effectiveRole(actorRole),
    )) {
      throw const ClassRoomPermissionException();
    }
    // 画像・コメント・リアクションは、外部キーの ON DELETE CASCADE で一緒に消える
    final count = await _db.delete(
      _postsTable,
      where: 'post_id = ?',
      whereArgs: [id],
    );
    if (count == 0) throw const ClassPostNotFoundException();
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
    final post = await _db.query(
      _postsTable,
      columns: ['post_id'],
      where: 'post_id = ?',
      whereArgs: [postId],
      limit: 1,
    );
    if (post.isEmpty) throw const ClassPostNotFoundException();
    validateAuthor(author);
    validateReplyBody(body);
    if (parentReplyId != null) {
      final parent = await _db.query(
        'class_post_replies',
        columns: ['reply_id'],
        where: 'reply_id = ? AND post_id = ?',
        whereArgs: [parentReplyId, postId],
        limit: 1,
      );
      if (parent.isEmpty) throw const ClassReplyNotFoundException();
    }
    final now = _now();
    final id = await _db.insert('class_post_replies', {
      'post_id': postId,
      'author_id': effectiveActorId(authorId, author),
      'author_role': effectiveRole(authorRole).dbValue,
      'author': author.trim(),
      'body': body.trim(),
      'created_at': now.toIso8601String(),
      'parent_reply_id': parentReplyId,
    });
    return ClassReply(
      id: id,
      postId: postId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      body: body.trim(),
      createdAt: now,
      parentReplyId: parentReplyId,
    );
  }

  @override
  Future<bool> toggleReaction({
    required ClassReactionTarget target,
    required int targetId,
    required String userId,
    required String emoji,
  }) async {
    validateReactionEmoji(emoji);
    final isPost = target == ClassReactionTarget.post;
    final targetTable = isPost ? _postsTable : 'class_post_replies';
    final targetColumn = isPost ? 'post_id' : 'reply_id';
    final reactionTable = isPost ? 'class_post_reactions' : 'class_reply_reactions';

    return _db.transaction<bool>((txn) async {
      final exists = await txn.query(
        targetTable,
        columns: [targetColumn],
        where: '$targetColumn = ?',
        whereArgs: [targetId],
        limit: 1,
      );
      if (exists.isEmpty) {
        throw isPost
            ? const ClassPostNotFoundException()
            : const ClassReplyNotFoundException();
      }
      final removed = await txn.delete(
        reactionTable,
        where: '$targetColumn = ? AND user_id = ? AND emoji = ?',
        whereArgs: [targetId, userId, emoji],
      );
      if (removed > 0) return false;
      await txn.insert(reactionTable, {
        targetColumn: targetId,
        'user_id': userId,
        'emoji': emoji,
        'created_at': _now().toIso8601String(),
      });
      return true;
    });
  }

  @override
  Future<ClassPostImage?> postImage(int imageId) async {
    final rows = await _db.query(
      'class_post_images',
      where: 'image_id = ?',
      whereArgs: [imageId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['image'];
    final bytes = value is Uint8List
        ? value
        : Uint8List.fromList((value! as List).cast<int>());
    return ClassPostImage(bytes: bytes, mime: rows.first['mime']! as String);
  }

  @override
  Future<List<ClassMember>> members(String classId) async {
    final rows = await _db.rawQuery('''
SELECT cm.class_id, cm.user_id, u.role, u.email,
       s.last_name AS student_last_name, s.first_name AS student_first_name,
       t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
FROM class_members cm
JOIN users u ON u.user_id = cm.user_id
LEFT JOIN students s ON s.user_id = u.user_id
LEFT JOIN teachers t ON t.user_id = u.user_id
WHERE cm.class_id = ?
ORDER BY u.role, cm.user_id''', [classId]);
    return [
      for (final row in rows)
        ClassMember(
          classId: row['class_id']! as String,
          userId: row['user_id']! as String,
          role: UserRole.fromDbValue(row['role']! as String),
          displayName: _displayName(row),
        ),
    ];
  }

  @override
  Future<List<SchoolClass>> accessibleClasses({
    required ClassQuery query,
    required String userId,
    required UserRole role,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (role != UserRole.admin) {
      where.add('(c.created_by = ? OR cm.user_id = ?)');
      args.addAll([userId, userId]);
    }
    if (query.year != null) {
      where.add('c.school_year = ?');
      args.add(query.year);
    }
    if (query.courseId != null) {
      where.add('c.course_id = ?');
      args.add(query.courseId);
    }
    if (query.grade != null) {
      where.add('c.grade = ?');
      args.add(query.grade);
    }
    final rows = await _db.rawQuery('''
SELECT DISTINCT c.*
FROM classes c
LEFT JOIN class_members cm ON cm.class_id = c.class_id
${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
ORDER BY c.school_year DESC, c.grade ASC, c.course_id ASC, c.name ASC''', args);
    return [for (final row in rows) _classFromRow(row)];
  }

  @override
  Future<ClassMember> inviteMemberByEmail({
    required String classId,
    required String email,
  }) async {
    await _requireClass(_db, classId);
    final rows = await _db.rawQuery('''
SELECT u.user_id, u.role, u.email,
       s.last_name AS student_last_name, s.first_name AS student_first_name,
       t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
FROM user_emails e
JOIN users u ON u.user_id = e.user_id
LEFT JOIN students s ON s.user_id = u.user_id
LEFT JOIN teachers t ON t.user_id = u.user_id
WHERE e.email = ?
LIMIT 1''', [email.trim()]);
    if (rows.isEmpty) throw ClassRoomUserNotFoundException(email.trim());
    final row = rows.first;
    final member = ClassMember(
      classId: classId,
      userId: row['user_id']! as String,
      role: UserRole.fromDbValue(row['role']! as String),
      displayName: _displayName(row),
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
  Future<void> addMember({
    required String classId,
    required String userId,
    required String displayName,
    required UserRole role,
  }) async {
    await _requireClass(_db, classId);
    await _db.insert(
      'class_members',
      {
        'class_id': classId,
        'user_id': userId,
        'added_at': _now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> removeMember({
    required String classId,
    required String userId,
  }) async {
    await _db.delete(
      'class_members',
      where: 'class_id = ? AND user_id = ?',
      whereArgs: [classId, userId],
    );
  }

  @override
  Future<void> markPostRead({
    required int postId,
    required String userId,
    required String displayName,
  }) async {
    final post = await _db.query(
      _postsTable,
      columns: ['post_id'],
      where: 'post_id = ?',
      whereArgs: [postId],
      limit: 1,
    );
    if (post.isEmpty) throw const ClassPostNotFoundException();
    await _db.insert(
      'class_post_reads',
      {
        'post_id': postId,
        'user_id': userId,
        'read_at': _now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<ClassReadSummary> readSummary({
    required int postId,
    required String classId,
  }) async {
    final post = await _db.query(
      _postsTable,
      columns: ['post_id'],
      where: 'post_id = ? AND class_id = ?',
      whereArgs: [postId, classId],
      limit: 1,
    );
    if (post.isEmpty) throw const ClassPostNotFoundException();
    final rows = await _db.rawQuery('''
SELECT r.user_id, r.read_at, u.email,
       s.last_name AS student_last_name, s.first_name AS student_first_name,
       t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
FROM class_post_reads r
JOIN users u ON u.user_id = r.user_id
LEFT JOIN students s ON s.user_id = u.user_id
LEFT JOIN teachers t ON t.user_id = u.user_id
WHERE r.post_id = ?
ORDER BY r.read_at ASC''', [postId]);
    final count = Sqflite.firstIntValue(
      await _db.rawQuery(
        'SELECT COUNT(*) FROM class_members WHERE class_id = ?',
        [classId],
      ),
    ) ?? 0;
    // 限定公開の投稿は、対象の学生の人数が分母
    final recipientCount = Sqflite.firstIntValue(
      await _db.rawQuery(
        'SELECT COUNT(*) FROM class_post_recipients WHERE post_id = ?',
        [postId],
      ),
    ) ?? 0;
    return ClassReadSummary(
      readers: [
        for (final row in rows)
          ClassReadReceipt(
            userId: row['user_id']! as String,
            displayName: _displayName(row),
            readAt: DateTime.parse(row['read_at']! as String),
          ),
      ],
      memberCount: recipientCount > 0 ? recipientCount : count,
    );
  }

  @override
  Future<List<ClassFile>> files(
    String classId, {
    String query = '',
    ClassFileSort sort = ClassFileSort.newest,
  }) async {
    final where = <String>['class_id = ?'];
    final args = <Object?>[classId];
    if (query.trim().isNotEmpty) {
      where.add('LOWER(name) LIKE ?');
      args.add('%${query.trim().toLowerCase()}%');
    }
    final orderBy = switch (sort) {
      ClassFileSort.newest => 'uploaded_at DESC, file_id DESC',
      ClassFileSort.oldest => 'uploaded_at ASC, file_id ASC',
      ClassFileSort.nameAscending => 'name COLLATE NOCASE ASC, file_id DESC',
      ClassFileSort.nameDescending => 'name COLLATE NOCASE DESC, file_id DESC',
      ClassFileSort.sizeAscending => 'size ASC, file_id DESC',
      ClassFileSort.sizeDescending => 'size DESC, file_id DESC',
    };
    final rows = await _db.query(
      _filesTable,
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: orderBy,
    );
    return [for (final row in rows) _fileFromRow(row)];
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
    final uploadedAt = _now();

    final id = await _db.transaction((txn) async {
      await _requireClass(txn, classId);
      return txn.insert(_filesTable, {
        'class_id': classId,
        'uploader_id': effectiveActorId(uploaderId, uploader),
        'uploader_role': effectiveRole(uploaderRole).dbValue,
        'name': name.trim(),
        'size': bytes.length,
        'uploader': uploader.trim(),
        'uploaded_at': uploadedAt.toIso8601String(),
      });
    });

    // 中身の保存に失敗したら、記録だけが残らないよう取り消す
    try {
      await _writeContent(id, bytes);
    } catch (_) {
      await _db.delete(_filesTable, where: 'file_id = ?', whereArgs: [id]);
      rethrow;
    }

    return ClassFile(
      id: id,
      classId: classId,
      uploaderId: effectiveActorId(uploaderId, uploader),
      uploaderRole: effectiveRole(uploaderRole),
      name: name.trim(),
      size: bytes.length,
      uploader: uploader.trim(),
      uploadedAt: uploadedAt,
    );
  }

  @override
  Future<Uint8List> readFile(int id) async {
    final rows = await _db.query(
      _filesTable,
      columns: ['file_id'],
      where: 'file_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw const ClassFileNotFoundException();
    final content = await _readContent(id);
    if (content == null) throw const ClassFileNotFoundException();
    return content;
  }

  @override
  Future<void> deleteFile(
    int id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final owner = await _db.query(
      _filesTable,
      columns: ['uploader_id', 'uploader', 'uploader_role'],
      where: 'file_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (owner.isEmpty) throw const ClassFileNotFoundException();
    if (!canManageClassRoomContent(
      ownerId: owner.first['uploader_id']! as String,
      ownerRole: UserRole.fromDbValue(owner.first['uploader_role']! as String),
      actorId: effectiveActorId(actorId, owner.first['uploader']! as String),
      actorRole: effectiveRole(actorRole),
    )) {
      throw const ClassRoomPermissionException();
    }
    final count = await _db.delete(
      _filesTable,
      where: 'file_id = ?',
      whereArgs: [id],
    );
    if (count == 0) throw const ClassFileNotFoundException();
    await _deleteContent(id);
  }

  static ClassPost _postFromRow(Map<String, Object?> row) {
    final editedAt = row['edited_at'] as String?;
    return ClassPost(
      id: row['post_id']! as int,
      classId: row['class_id']! as String,
      authorId: row['author_id']! as String,
      authorRole: UserRole.fromDbValue(row['author_role']! as String),
      author: row['author']! as String,
      title: row['title']! as String,
      body: row['body']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      editedAt: editedAt == null ? null : DateTime.parse(editedAt),
      tags: decodeClassPostTags(row['tags'] as String?),
    );
  }

  static String _displayName(Map<String, Object?> row) {
    final studentLast = row['student_last_name'] as String?;
    final studentFirst = row['student_first_name'] as String?;
    if (studentLast != null && studentFirst != null) {
      return '$studentLast $studentFirst';
    }
    final teacherLast = row['teacher_last_name'] as String?;
    final teacherFirst = row['teacher_first_name'] as String?;
    if (teacherLast != null && teacherFirst != null) {
      return '$teacherLast $teacherFirst';
    }
    return row['email']! as String;
  }

  static ClassReply _replyFromRow(Map<String, Object?> row) {
    return ClassReply(
      id: row['reply_id']! as int,
      postId: row['post_id']! as int,
      authorId: row['author_id']! as String,
      authorRole: UserRole.fromDbValue(row['author_role']! as String),
      author: row['author']! as String,
      body: row['body']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      parentReplyId: row['parent_reply_id'] as int?,
    );
  }

  static SchoolClass _classFromRow(Map<String, Object?> row) {
    return SchoolClass(
      id: row['class_id']! as String,
      year: row['school_year']! as int,
      courseId: row['course_id']! as String,
      grade: row['grade']! as int,
      name: row['name']! as String,
      createdBy: row['created_by'] as String?,
      extraGrades: decodeExtraGrades(row['extra_grades'] as String?),
    );
  }

  static ClassFile _fileFromRow(Map<String, Object?> row) {
    return ClassFile(
      id: row['file_id']! as int,
      classId: row['class_id']! as String,
      uploaderId: row['uploader_id']! as String,
      uploaderRole: UserRole.fromDbValue(row['uploader_role']! as String),
      name: row['name']! as String,
      size: row['size']! as int,
      uploader: row['uploader']! as String,
      uploadedAt: DateTime.parse(row['uploaded_at']! as String),
    );
  }
}
