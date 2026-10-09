/// 連絡事項のタイトル・本文・投稿者名の上限（入力チェック用）
const int kMaxPostTitleLength = 100;
const int kMaxPostBodyLength = 5000;
const int kMaxAuthorLength = 50;

/// ログイン機能ができるまでの、投稿・アップロードの共通の名前
const String kSystemUserName = 'システム';

/// 共有ファイル1件の大きさの上限（50MB）
const int kMaxClassFileBytes = 50 * 1024 * 1024;

/// クラスルームの連絡事項（Teams の投稿のように、タイトルと本文を持つ）
class ClassPost {
  const ClassPost({
    required this.id,
    required this.classId,
    required this.author,
    required this.title,
    required this.body,
    required this.createdAt,
  });

  /// 連絡ID（保存先が採番する）
  final int id;

  /// どのクラスのルームか（クラス機能で登録済みのクラスのID）
  final String classId;

  /// 投稿者名（ログインができるまでは [kSystemUserName] で統一）
  final String author;

  /// タイトル
  final String title;

  /// 本文
  final String body;

  /// 投稿日時
  final DateTime createdAt;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClassPost &&
            other.id == id &&
            other.classId == classId &&
            other.author == author &&
            other.title == title &&
            other.body == body &&
            other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(id, classId, author, title, body, createdAt);

  @override
  String toString() =>
      'ClassPost(id: $id, classId: $classId, title: $title, createdAt: $createdAt)';
}

/// クラスルームの共有ファイルの情報。中身は [ClassRoomRepository.readFile] で取り出す。
class ClassFile {
  const ClassFile({
    required this.id,
    required this.classId,
    required this.name,
    required this.size,
    required this.uploader,
    required this.uploadedAt,
  });

  /// ファイルID（保存先が採番する）
  final int id;

  /// どのクラスのルームか
  final String classId;

  /// ファイル名（アップロード時の名前）
  final String name;

  /// ファイルサイズ（バイト）
  final int size;

  /// アップロードした人の名前
  final String uploader;

  /// アップロード日時
  final DateTime uploadedAt;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClassFile &&
            other.id == id &&
            other.classId == classId &&
            other.name == name &&
            other.size == size &&
            other.uploader == uploader &&
            other.uploadedAt == uploadedAt;
  }

  @override
  int get hashCode =>
      Object.hash(id, classId, name, size, uploader, uploadedAt);

  @override
  String toString() =>
      'ClassFile(id: $id, classId: $classId, name: $name, size: $size)';
}

/// ファイルサイズの表示用文字列（例: 1.5 MB）
String formatFileSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return unit == 0
      ? '$bytes B'
      : '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}

/// 日時の表示用文字列（例: 2026/10/9 13:05）
String formatClassRoomDateTime(DateTime value) {
  final hh = value.hour.toString().padLeft(2, '0');
  final mm = value.minute.toString().padLeft(2, '0');
  return '${value.year}/${value.month}/${value.day} $hh:$mm';
}
