import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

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
    return [for (final row in rows) _postFromRow(row)];
  }

  @override
  Future<ClassPost> addPost({
    required String classId,
    required String author,
    required String title,
    required String body,
  }) async {
    validatePostInput(author: author, title: title, body: body);
    final createdAt = _now();
    final id = await _db.transaction((txn) async {
      await _requireClass(txn, classId);
      return txn.insert(_postsTable, {
        'class_id': classId,
        'author': author.trim(),
        'title': title.trim(),
        'body': body.trim(),
        'created_at': createdAt.toIso8601String(),
      });
    });
    return ClassPost(
      id: id,
      classId: classId,
      author: author.trim(),
      title: title.trim(),
      body: body.trim(),
      createdAt: createdAt,
    );
  }

  @override
  Future<void> deletePost(int id) async {
    final count = await _db.delete(
      _postsTable,
      where: 'post_id = ?',
      whereArgs: [id],
    );
    if (count == 0) throw const ClassPostNotFoundException();
  }

  @override
  Future<List<ClassFile>> files(String classId) async {
    final rows = await _db.query(
      _filesTable,
      where: 'class_id = ?',
      whereArgs: [classId],
      orderBy: 'uploaded_at DESC, file_id DESC',
    );
    return [for (final row in rows) _fileFromRow(row)];
  }

  @override
  Future<ClassFile> addFile({
    required String classId,
    required String name,
    required Uint8List bytes,
    required String uploader,
  }) async {
    validateFileInput(name: name, uploader: uploader, size: bytes.length);
    final uploadedAt = _now();

    final id = await _db.transaction((txn) async {
      await _requireClass(txn, classId);
      return txn.insert(_filesTable, {
        'class_id': classId,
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
  Future<void> deleteFile(int id) async {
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
      author: row['author']! as String,
      title: row['title']! as String,
      body: row['body']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
    );
  }

  static ClassFile _fileFromRow(Map<String, Object?> row) {
    return ClassFile(
      id: row['file_id']! as int,
      classId: row['class_id']! as String,
      name: row['name']! as String,
      size: row['size']! as int,
      uploader: row['uploader']! as String,
      uploadedAt: DateTime.parse(row['uploaded_at']! as String),
    );
  }
}
