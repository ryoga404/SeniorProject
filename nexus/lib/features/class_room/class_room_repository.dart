import 'dart:typed_data';

import '../school_class/class_repository.dart';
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

/// 入力内容が正しくない（空・長すぎる・大きすぎるなど）
class InvalidClassRoomInputException extends ClassRoomException {
  const InvalidClassRoomInputException(super.message);
}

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
  });

  /// 連絡事項を削除。無ければ [ClassPostNotFoundException]
  Future<void> deletePost(int id);

  /// クラスの共有ファイルを、新しい順で返す
  Future<List<ClassFile>> files(String classId);

  /// ファイルをアップロードする。入力が正しくなければ [InvalidClassRoomInputException]、
  /// クラスが無ければ [ClassRoomClassNotFoundException]
  Future<ClassFile> addFile({
    required String classId,
    required String name,
    required Uint8List bytes,
    required String uploader,
  });

  /// ファイルの中身を取り出す。無ければ [ClassFileNotFoundException]
  Future<Uint8List> readFile(int id);

  /// ファイルを削除。無ければ [ClassFileNotFoundException]
  Future<void> deleteFile(int id);
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）。
///
/// [classRepository] を渡すと、クラスが登録済みかを確認する。
class InMemoryClassRoomRepository implements ClassRoomRepository {
  InMemoryClassRoomRepository({
    ClassRepository? classRepository,
    DateTime Function()? now,
  })  : _classRepository = classRepository,
        _now = now ?? DateTime.now;

  final ClassRepository? _classRepository;
  final DateTime Function() _now;

  final Map<int, ClassPost> _posts = {};
  final Map<int, ClassFile> _files = {};
  final Map<int, Uint8List> _contents = {};
  int _nextPostId = 1;
  int _nextFileId = 1;

  Future<void> _requireClass(String classId) async {
    final repo = _classRepository;
    if (repo != null && await repo.findById(classId) == null) {
      throw ClassRoomClassNotFoundException(classId);
    }
  }

  @override
  Future<List<ClassPost>> posts(String classId) async {
    return _posts.values.where((p) => p.classId == classId).toList()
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
  }) async {
    validatePostInput(author: author, title: title, body: body);
    await _requireClass(classId);
    final post = ClassPost(
      id: _nextPostId++,
      classId: classId,
      author: author.trim(),
      title: title.trim(),
      body: body.trim(),
      createdAt: _now(),
    );
    _posts[post.id] = post;
    return post;
  }

  @override
  Future<void> deletePost(int id) async {
    if (_posts.remove(id) == null) throw const ClassPostNotFoundException();
  }

  @override
  Future<List<ClassFile>> files(String classId) async {
    return _files.values.where((f) => f.classId == classId).toList()
      ..sort((a, b) {
        final byTime = b.uploadedAt.compareTo(a.uploadedAt);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
  }

  @override
  Future<ClassFile> addFile({
    required String classId,
    required String name,
    required Uint8List bytes,
    required String uploader,
  }) async {
    validateFileInput(name: name, uploader: uploader, size: bytes.length);
    await _requireClass(classId);
    final file = ClassFile(
      id: _nextFileId++,
      classId: classId,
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
  Future<void> deleteFile(int id) async {
    if (_files.remove(id) == null) throw const ClassFileNotFoundException();
    _contents.remove(id);
  }
}
