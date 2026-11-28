import 'dart:typed_data';

import '../auth/user.dart';

/// 連絡事項のタイトル・本文・投稿者名の上限（入力チェック用）
const int kMaxPostTitleLength = 100;
const int kMaxPostBodyLength = 5000;
const int kMaxAuthorLength = 50;

/// ログイン機能ができるまでの、投稿・アップロードの共通の名前
const String kSystemUserName = 'システム';

/// 共有ファイル1件の大きさの上限（50MB）
const int kMaxClassFileBytes = 50 * 1024 * 1024;

/// 1つの投稿に添付できる画像の最大枚数
const int kMaxPostImages = 4;

/// 添付できる画像1枚の大きさの上限（5MB）
const int kMaxPostImageBytes = 5 * 1024 * 1024;

/// リアクションに使える絵文字。この中からだけ選べる（表示もこの順）
const List<String> kClassReactionEmojis = ['👍', '❤️', '😊', '🎉', '👀'];

/// リアクションを付ける対象
enum ClassReactionTarget { post, reply }

/// 絵文字ごとの、リアクションしたユーザーIDの一覧（押した順）
typedef ClassReactions = Map<String, List<String>>;

/// （絵文字, ユーザーID）の並びを、絵文字ごとにまとめる。
///
/// 並びは [kClassReactionEmojis] の順で、使えない絵文字は捨てる。
ClassReactions groupClassReactions(Iterable<MapEntry<String, String>> pairs) {
  final grouped = <String, List<String>>{};
  for (final pair in pairs) {
    grouped.putIfAbsent(pair.key, () => []).add(pair.value);
  }
  return {
    for (final emoji in kClassReactionEmojis)
      if (grouped.containsKey(emoji)) emoji: List.unmodifiable(grouped[emoji]!),
  };
}

class ClassMember {
  const ClassMember({
    required this.classId,
    required this.userId,
    required this.displayName,
    required this.role,
  });

  final String classId;
  final String userId;
  final String displayName;
  final UserRole role;
}

class ClassReadReceipt {
  const ClassReadReceipt({
    required this.userId,
    required this.displayName,
    required this.readAt,
  });

  final String userId;
  final String displayName;
  final DateTime readAt;
}

class ClassReadSummary {
  const ClassReadSummary({
    required this.readers,
    required this.memberCount,
  });

  final List<ClassReadReceipt> readers;
  final int memberCount;
}

/// 掲示板の投稿に付けられるタグ。1つの投稿に、どちらも付けなくても、両方付けてもよい。
///
/// タグの付いた投稿は、既読・未読にかかわらずホーム画面の「重要系」に出る
enum ClassPostTag {
  important('important', '重要'),
  deadline('deadline', '締切');

  const ClassPostTag(this.dbValue, this.label);

  /// DB に保存する値
  final String dbValue;

  /// 画面に出す名前
  final String label;

  static ClassPostTag? fromDbValue(String value) {
    for (final tag in values) {
      if (tag.dbValue == value) return tag;
    }
    return null;
  }
}

/// タグを DB に保存する文字列にする（[ClassPostTag] の定義順のカンマ区切り。無ければ空文字）
String encodeClassPostTags(Iterable<ClassPostTag> tags) => [
      for (final tag in ClassPostTag.values)
        if (tags.contains(tag)) tag.dbValue,
    ].join(',');

/// [encodeClassPostTags] の逆。知らない値は捨てる
List<ClassPostTag> decodeClassPostTags(String? value) {
  if (value == null || value.isEmpty) return const [];
  final found = <ClassPostTag>{};
  for (final part in value.split(',')) {
    final tag = ClassPostTag.fromDbValue(part.trim());
    if (tag != null) found.add(tag);
  }
  return [
    for (final tag in ClassPostTag.values)
      if (found.contains(tag)) tag,
  ];
}

/// 2つのユーザーIDの並びが同じか（並び順は問わない）
bool _sameIds(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final sortedA = [...a]..sort();
  final sortedB = [...b]..sort();
  for (var i = 0; i < sortedA.length; i++) {
    if (sortedA[i] != sortedB[i]) return false;
  }
  return true;
}

/// 限定公開の対象の組み合わせが同じか（並び順・重複は問わない）
bool sameClassPostRecipients(Iterable<String> a, Iterable<String> b) =>
    _sameIds(a.toSet().toList(), b.toSet().toList());

bool _sameTags(List<ClassPostTag> a, List<ClassPostTag> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 2つのタグの組み合わせが同じか（並び順は問わない）
bool sameClassPostTags(Iterable<ClassPostTag> a, Iterable<ClassPostTag> b) =>
    encodeClassPostTags(a) == encodeClassPostTags(b);

/// ホーム画面に出す、掲示板の投稿1件（どのクラスの投稿かも一緒に持つ）
class ClassPostDigest {
  const ClassPostDigest({required this.post, required this.className});

  final ClassPost post;

  /// 投稿のあるクラスの名前（クラスが見つからないときはクラスID）
  final String className;
}

/// 投稿に添える画像（中身と種類）
class ClassPostImage {
  const ClassPostImage({required this.bytes, required this.mime});

  final Uint8List bytes;

  /// `image/png` など
  final String mime;
}

/// クラスルームの連絡事項（Teams の投稿のように、タイトルと本文を持つ）
///
/// 本文は装飾の記号（`[b]太字[/b]` など。チャットと同じ）を含む文字列。
/// 画像の中身は大きいので持たず、[imageIds] だけを持つ（表示するときに別に読む）。
class ClassPost {
  const ClassPost({
    required this.id,
    required this.classId,
    required this.authorId,
    required this.authorRole,
    required this.author,
    required this.title,
    required this.body,
    required this.createdAt,
    this.editedAt,
    this.tags = const [],
    this.imageIds = const [],
    this.reactions = const {},
    this.replies = const [],
    this.recipientIds = const [],
  });

  /// 連絡ID（保存先が採番する）
  final int id;

  /// どのクラスのルームか（クラス機能で登録済みのクラスのID）
  final String classId;

  /// 投稿者のユーザーID。旧データでは空文字の場合がある。
  final String authorId;

  final UserRole authorRole;

  /// 投稿者名（ログインができるまでは [kSystemUserName] で統一）
  final String author;

  /// タイトル
  final String title;

  /// 本文（装飾の記号を含む。画像だけの投稿では空文字）
  final String body;

  /// 投稿日時
  final DateTime createdAt;

  /// 投稿後に編集した最後の時刻。一度も編集していなければ null
  final DateTime? editedAt;

  /// 付いているタグ（[ClassPostTag] の定義順。無ければ空）
  final List<ClassPostTag> tags;

  /// 添付画像のID（表示順）
  final List<int> imageIds;

  /// 投稿へのリアクション
  final ClassReactions reactions;

  final List<ClassReply> replies;

  /// 限定公開の対象の学生のユーザーID。空ならクラスの全員に公開。
  /// 空でないとき、この投稿を見られるのは、投稿者本人・管理者・ここにある学生だけ
  final List<String> recipientIds;

  /// 特定の学生だけに公開している投稿か
  bool get isRestricted => recipientIds.isNotEmpty;

  /// [userId]（役割 [role]）がこの投稿を見られるか。
  /// 公開範囲の制限がなければ誰でも。制限があるときは、投稿者本人・管理者・対象の学生だけ
  bool isVisibleTo(String userId, UserRole role) =>
      !isRestricted ||
      role.isAdmin ||
      authorId == userId ||
      recipientIds.contains(userId);

  bool get isEdited => editedAt != null;

  ClassPost copyWith({
    String? title,
    String? body,
    DateTime? editedAt,
    List<ClassPostTag>? tags,
    List<int>? imageIds,
    ClassReactions? reactions,
    List<ClassReply>? replies,
    List<String>? recipientIds,
  }) {
    return ClassPost(
      id: id,
      classId: classId,
      authorId: authorId,
      authorRole: authorRole,
      author: author,
      title: title ?? this.title,
      body: body ?? this.body,
      createdAt: createdAt,
      editedAt: editedAt ?? this.editedAt,
      tags: tags ?? this.tags,
      imageIds: imageIds ?? this.imageIds,
      reactions: reactions ?? this.reactions,
      replies: replies ?? this.replies,
      recipientIds: recipientIds ?? this.recipientIds,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClassPost &&
            _sameTags(other.tags, tags) &&
            _sameIds(other.recipientIds, recipientIds) &&
            other.id == id &&
            other.classId == classId &&
            other.authorId == authorId &&
            other.authorRole == authorRole &&
            other.author == author &&
            other.title == title &&
            other.body == body &&
            other.createdAt == createdAt &&
            other.editedAt == editedAt &&
            other.replies == replies;
  }

  @override
  int get hashCode => Object.hash(
        id,
        classId,
        authorId,
        authorRole,
        author,
        title,
        body,
        createdAt,
        editedAt,
        Object.hashAll(tags),
        Object.hashAll([...recipientIds]..sort()),
        replies,
      );

  @override
  String toString() =>
      'ClassPost(id: $id, classId: $classId, title: $title, createdAt: $createdAt)';
}

/// 投稿へのコメント。[parentReplyId] があれば、そのコメントへの返信
class ClassReply {
  const ClassReply({
    required this.id,
    required this.postId,
    required this.authorId,
    required this.authorRole,
    required this.author,
    required this.body,
    required this.createdAt,
    this.parentReplyId,
    this.reactions = const {},
  });

  final int id;
  final int postId;
  final String authorId;
  final UserRole authorRole;
  final String author;
  final String body;
  final DateTime createdAt;

  /// 返信先のコメントのID。投稿への直接のコメントなら null
  final int? parentReplyId;

  /// コメントへのリアクション
  final ClassReactions reactions;

  ClassReply copyWith({ClassReactions? reactions}) {
    return ClassReply(
      id: id,
      postId: postId,
      authorId: authorId,
      authorRole: authorRole,
      author: author,
      body: body,
      createdAt: createdAt,
      parentReplyId: parentReplyId,
      reactions: reactions ?? this.reactions,
    );
  }
}

/// クラスルームの共有ファイルの情報。中身は [ClassRoomRepository.readFile] で取り出す。
class ClassFile {
  const ClassFile({
    required this.id,
    required this.classId,
    required this.uploaderId,
    required this.uploaderRole,
    required this.name,
    required this.size,
    required this.uploader,
    required this.uploadedAt,
  });

  /// ファイルID（保存先が採番する）
  final int id;

  /// どのクラスのルームか
  final String classId;

  /// アップロードしたユーザーのID。旧データでは空文字の場合がある。
  final String uploaderId;

  final UserRole uploaderRole;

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
            other.uploaderId == uploaderId &&
            other.uploaderRole == uploaderRole &&
            other.name == name &&
            other.size == size &&
            other.uploader == uploader &&
            other.uploadedAt == uploadedAt;
  }

  @override
  int get hashCode =>
      Object.hash(
        id,
        classId,
        uploaderId,
        uploaderRole,
        name,
        size,
        uploader,
        uploadedAt,
      );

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
