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

  @override
  Future<List<ClassPost>> posts(String classId) async {
    final rows = await _db.query(
      _postsTable,
      where: 'class_id = ?',
      whereArgs: [classId],
      orderBy: 'created_at DESC, post_id DESC',
    );
    final result = <ClassPost>[];
    for (final row in rows) {
      final post = _postFromRow(row);
      final replies = await _db.query(
        'class_post_replies',
        where: 'post_id = ?',
        whereArgs: [post.id],
        orderBy: 'created_at ASC, reply_id ASC',
      );
      result.add(
        ClassPost(
          id: post.id,
          classId: post.classId,
          authorId: post.authorId,
          authorRole: post.authorRole,
          author: post.author,
          title: post.title,
          body: post.body,
          createdAt: post.createdAt,
          replies: [for (final reply in replies) _replyFromRow(reply)],
        ),
      );
    }
    return result;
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
    final createdAt = _now();
    final id = await _db.transaction((txn) async {
      await _requireClass(txn, classId);
      return txn.insert(_postsTable, {
        'class_id': classId,
        'author_id': effectiveActorId(authorId, author),
        'author_role': effectiveRole(authorRole).dbValue,
        'author': author.trim(),
        'title': title.trim(),
        'body': body.trim(),
        'created_at': createdAt.toIso8601String(),
      });
    });
    return ClassPost(
      id: id,
      classId: classId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      title: title.trim(),
      body: body.trim(),
      createdAt: createdAt,
    );
  }

  @override
  Future<void> updatePost({
    required int id,
    required String title,
    required String body,
    String? actorId,
    UserRole? actorRole,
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
    validatePostInput(author: current.author, title: title, body: body);
    await _db.update(
      _postsTable,
      {'title': title.trim(), 'body': body.trim()},
      where: 'post_id = ?',
      whereArgs: [id],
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
    if (body.trim().isEmpty) {
      throw const InvalidClassRoomInputException('返信を入力してください');
    }
    if (body.trim().length > kMaxPostBodyLength) {
      throw const InvalidClassRoomInputException('返信は5000文字以内で入力してください');
    }
    final now = _now();
    final id = await _db.insert('class_post_replies', {
      'post_id': postId,
      'author_id': effectiveActorId(authorId, author),
      'author_role': effectiveRole(authorRole).dbValue,
      'author': author.trim(),
      'body': body.trim(),
      'created_at': now.toIso8601String(),
    });
    return ClassReply(
      id: id,
      postId: postId,
      authorId: effectiveActorId(authorId, author),
      authorRole: effectiveRole(authorRole),
      author: author.trim(),
      body: body.trim(),
      createdAt: now,
    );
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
    return ClassReadSummary(
      readers: [
        for (final row in rows)
          ClassReadReceipt(
            userId: row['user_id']! as String,
            displayName: _displayName(row),
            readAt: DateTime.parse(row['read_at']! as String),
          ),
      ],
      memberCount: count,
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
    return ClassPost(
      id: row['post_id']! as int,
      classId: row['class_id']! as String,
      authorId: row['author_id']! as String,
      authorRole: UserRole.fromDbValue(row['author_role']! as String),
      author: row['author']! as String,
      title: row['title']! as String,
      body: row['body']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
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
