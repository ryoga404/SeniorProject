import 'dart:math';
import 'dart:typed_data';

/// チャットのメッセージ1件の最大文字数（入力チェック用。装飾の記号 `[b]` なども数える）
const int kMaxChatMessageLength = 2000;

/// 通知やルーム一覧に出す、メッセージの要約の最大文字数
const int kChatPreviewLength = 60;

/// チャットに添付できる画像の大きさの上限（5MB）
const int kMaxChatImageBytes = 5 * 1024 * 1024;

/// チャットに添付できるファイル（画像以外）の大きさの上限（20MB）
const int kMaxChatFileBytes = 20 * 1024 * 1024;

/// 添付できる画像の種類（MIME タイプ）
const List<String> kChatImageMimeTypes = [
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
];

/// グループ名の最大文字数
const int kMaxChatGroupNameLength = 50;

/// グループを作るときに、作った本人のほかに必要な人数（本人と合わせて3人以上）
const int kMinChatGroupOtherMembers = 2;

/// グループの最大人数（作った本人を含む）
const int kMaxChatGroupMembers = 100;

/// チャットで起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class ChatException implements Exception {
  const ChatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// メッセージが空・長すぎる、画像が使えない
class InvalidChatInputException extends ChatException {
  const InvalidChatInputException(super.message);
}

/// 自分自身との会話は作れない
class ChatWithSelfException extends ChatException {
  const ChatWithSelfException() : super('自分自身とは会話できません');
}

/// 相手のユーザーが見つからない
class ChatUserNotFoundException extends ChatException {
  const ChatUserNotFoundException() : super('相手のユーザーが見つかりません');
}

/// 会話が存在しない、または参加者ではない（どちらかは区別しない）
class ChatRoomAccessException extends ChatException {
  const ChatRoomAccessException() : super('この会話は開けません');
}

/// メッセージが無い、または自分が送ったものではないので編集できない
class ChatEditNotAllowedException extends ChatException {
  const ChatEditNotAllowedException() : super('このメッセージは編集できません');
}

/// メッセージが無い、取り消し済み、または自分が送ったものではないので取り消せない
class ChatWithdrawNotAllowedException extends ChatException {
  const ChatWithdrawNotAllowedException() : super('このメッセージは送信を取り消せません');
}

/// グループからメンバーを外せるのは、グループを作った人だけ
class ChatGroupPermissionException extends ChatException {
  const ChatGroupPermissionException()
      : super('メンバーを外せるのは、グループを作成した人だけです');
}

/// メンバーを外したあとも、グループに残す最小の人数（作った人を含む）
const int kMinChatGroupMembersAfterRemoval = 2;

/// 1対1の会話のID。同じ2人なら、どちらから作っても同じIDになる
/// （ユーザー ID を並べ替えてつなぐ）。
String directRoomId(String userA, String userB) {
  final ids = [userA, userB]..sort();
  return 'D:${ids[0]}:${ids[1]}';
}

/// 新しいグループの会話のID。1対1と違い、メンバーから決まらないので、作るたびに新しく採番する
String newGroupRoomId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final random = Random.secure().nextInt(1 << 32).toRadixString(36);
  return 'G:$time$random';
}

/// グループ名の入力チェック。問題があれば [InvalidChatInputException]。前後の空白を除いた名前を返す
String validateChatGroupName(String name) {
  final text = name.trim();
  if (text.isEmpty) {
    throw const InvalidChatInputException('グループ名を入力してください');
  }
  if (text.length > kMaxChatGroupNameLength) {
    throw const InvalidChatInputException(
      'グループ名は$kMaxChatGroupNameLength文字以内で入力してください',
    );
  }
  return text;
}

/// グループのメンバーの入力チェック。問題があれば [InvalidChatInputException]。
///
/// 重複と空のIDは除き、作った本人を先頭にしたメンバー全員のIDを返す。
/// 本人のほかに [kMinChatGroupOtherMembers] 人以上、全体で [kMaxChatGroupMembers] 人以下
List<String> validateChatGroupMembers({
  required String creatorId,
  required Iterable<String> memberIds,
}) {
  final others = <String>{
    for (final id in memberIds)
      if (id.trim().isNotEmpty && id != creatorId) id,
  };
  if (others.length < kMinChatGroupOtherMembers) {
    throw const InvalidChatInputException(
      'グループには、自分のほかに$kMinChatGroupOtherMembers人以上を選んでください',
    );
  }
  if (others.length + 1 > kMaxChatGroupMembers) {
    throw const InvalidChatInputException(
      'グループの人数は$kMaxChatGroupMembers人までです',
    );
  }
  return [creatorId, ...others];
}

/// メッセージの入力チェック。問題があれば [InvalidChatInputException]。
/// 前後の空白は取り除いた文字列を返す。
///
/// 画像つきのメッセージは本文が空でもよいので、そのときは [allowEmpty] を true にする。
/// 装飾の記号（`[b]` など）だけで中身が無い本文も、空として扱う
String validateChatBody(String body, {bool allowEmpty = false}) {
  final text = body.trim();
  if (text.length > kMaxChatMessageLength) {
    throw const InvalidChatInputException(
      'メッセージは$kMaxChatMessageLength文字以内で入力してください',
    );
  }
  if (stripChatMarkup(text).trim().isEmpty) {
    if (allowEmpty) return '';
    throw const InvalidChatInputException('メッセージを入力してください');
  }
  return text;
}

/// 通知・ルーム一覧用の短い要約。装飾の記号は取り除き、改行や連続した空白は1つの空白にし、
/// 長ければ省略する
String chatPreview(String body) {
  final oneLine = stripChatMarkup(body).trim().replaceAll(RegExp(r'\s+'), ' ');
  return oneLine.length > kChatPreviewLength
      ? '${oneLine.substring(0, kChatPreviewLength)}…'
      : oneLine;
}

/// メッセージ1件の要約。画像つきなら先頭に「[画像]」、ファイルつきなら「[ファイル] 名前」を付ける
/// （添付だけなら、その印のみ）
String chatMessagePreview(ChatMessage message) {
  if (message.isDeleted) return 'メッセージの送信を取り消しました';
  final text = chatPreview(message.body);
  final mark = message.hasFile
      ? '[ファイル] ${message.fileName}'
      : (message.hasImage ? '[画像]' : '');
  if (mark.isEmpty) return text;
  return text.isEmpty ? mark : '$mark $text';
}

/// OSの通知・通知一覧に出す要約。[chatMessagePreview] と同じだが、ファイル名は出さない
/// （画面ロック中などにファイル名が見えないように。「[ファイル]」だけ）
String chatNotificationPreview(ChatMessage message) {
  if (message.isDeleted) return 'メッセージの送信を取り消しました';
  final text = chatPreview(message.body);
  final mark = message.hasFile ? '[ファイル]' : (message.hasImage ? '[画像]' : '');
  if (mark.isEmpty) return text;
  return text.isEmpty ? mark : '$mark $text';
}

// ---------------------------------------------------------------------------
// 画像以外のファイル
// ---------------------------------------------------------------------------

/// チャットに添付する画像以外のファイル（名前と中身）
class ChatFile {
  const ChatFile({required this.name, required this.bytes});

  /// ファイル名（フォルダを含まない）
  final String name;
  final Uint8List bytes;
}

/// 保存・送信する前のファイルのチェック。空・大きすぎる・名前が無いときは [InvalidChatInputException]。
/// 画面を通らない経路でも守るため、リポジトリが呼ぶ
void validateChatFile({required String name, required int size}) {
  if (name.trim().isEmpty) {
    throw const InvalidChatInputException('ファイル名がありません');
  }
  if (size <= 0) {
    throw const InvalidChatInputException('ファイルが空です');
  }
  if (size > kMaxChatFileBytes) {
    throw InvalidChatInputException(
      'ファイルが大きすぎます（${kMaxChatFileBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }
}

// ---------------------------------------------------------------------------
// 文字の装飾（太字・斜体・下線）
// ---------------------------------------------------------------------------

/// 装飾を表す記号。`[b]太字[/b]` / `[i]斜体[/i]` / `[u]下線[/u]`（重ねてもよい）。
///
/// 本文は装飾の記号を含んだ文字列のまま保存する。開く記号に対応する閉じる記号が後ろに無いとき、
/// 閉じる記号だけがあるときは、記号ではなく普通の文字として扱う
final RegExp _markupTag = RegExp(r'\[(/?)([biu])\]');

/// 装飾を解釈した本文の一部分。同じ装飾が続く範囲ごとに分かれる
class ChatSegment {
  const ChatSegment(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.isTag = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;

  /// 装飾の記号そのもの（`[b]` など）。表示するときは取り除き、入力欄では薄く見せる
  final bool isTag;

  @override
  bool operator ==(Object other) =>
      other is ChatSegment &&
      other.text == text &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.isTag == isTag;

  @override
  int get hashCode => Object.hash(text, bold, italic, underline, isTag);

  @override
  String toString() =>
      'ChatSegment($text${bold ? ', b' : ''}${italic ? ', i' : ''}'
      '${underline ? ', u' : ''}${isTag ? ', tag' : ''})';
}

/// 装飾つきの本文を、[ChatSegment] の並びにする。つなげると元の文字列に戻る
List<ChatSegment> parseChatMarkup(String source) {
  final segments = <ChatSegment>[];
  final buffer = StringBuffer();
  var bold = false;
  var italic = false;
  var underline = false;

  void flush() {
    if (buffer.isEmpty) return;
    segments.add(
      ChatSegment(
        buffer.toString(),
        bold: bold,
        italic: italic,
        underline: underline,
      ),
    );
    buffer.clear();
  }

  var pos = 0;
  while (pos < source.length) {
    final match = _markupTag.matchAsPrefix(source, pos);
    if (match != null) {
      final closing = match.group(1) == '/';
      final kind = match.group(2)!;
      final isOpen = switch (kind) {
        'b' => bold,
        'i' => italic,
        _ => underline,
      };
      // 開くのは、閉じる記号が後ろにあるときだけ。閉じるのは、開いているときだけ
      final valid = closing
          ? isOpen
          : !isOpen && source.contains('[/$kind]', match.end);
      if (valid) {
        flush();
        segments.add(
          ChatSegment(
            match.group(0)!,
            bold: bold,
            italic: italic,
            underline: underline,
            isTag: true,
          ),
        );
        final next = !closing;
        switch (kind) {
          case 'b':
            bold = next;
          case 'i':
            italic = next;
          default:
            underline = next;
        }
        pos = match.end;
        continue;
      }
    }
    buffer.writeCharCode(source.codeUnitAt(pos));
    pos++;
  }
  flush();
  return segments;
}

/// 装飾の記号を取り除いた、表示される文字だけの本文
String stripChatMarkup(String source) => parseChatMarkup(source)
    .where((s) => !s.isTag)
    .map((s) => s.text)
    .join();

// ---------------------------------------------------------------------------
// 画像
// ---------------------------------------------------------------------------

/// チャットに添付する画像（中身と種類）
class ChatImage {
  const ChatImage({required this.bytes, required this.mime});

  final Uint8List bytes;

  /// `image/png` など（[kChatImageMimeTypes] のどれか）
  final String mime;
}

/// 先頭のバイト列から画像の種類を判別する。PNG・JPEG・GIF・WebP 以外は null。
///
/// ファイル名の拡張子は偽れるので、中身で見る
String? detectChatImageMime(Uint8List bytes) {
  bool startsWith(List<int> prefix, [int offset = 0]) {
    if (bytes.length < offset + prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[offset + i] != prefix[i]) return false;
    }
    return true;
  }

  if (startsWith(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'image/png';
  }
  if (startsWith(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (startsWith(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  // WebP は「RIFF ???? WEBP」
  if (startsWith(const [0x52, 0x49, 0x46, 0x46]) &&
      startsWith(const [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  return null;
}

/// 選んだ画像のバイト列を、添付できる [ChatImage] にする。
/// 空・大きすぎる・対応していない形式なら [InvalidChatInputException]
ChatImage chatImageFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw const InvalidChatInputException('画像が空です');
  }
  if (bytes.length > kMaxChatImageBytes) {
    throw InvalidChatInputException(
      '画像が大きすぎます（${kMaxChatImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }
  final mime = detectChatImageMime(bytes);
  if (mime == null) {
    throw const InvalidChatInputException(
      '対応していない画像です（PNG・JPEG・GIF・WebP を選んでください）',
    );
  }
  return ChatImage(bytes: bytes, mime: mime);
}

/// 保存する前の最終チェック。リポジトリが呼ぶ（画面を通らない経路でも守る）
void validateChatImage(ChatImage image) {
  if (!kChatImageMimeTypes.contains(image.mime)) {
    throw const InvalidChatInputException('対応していない画像です');
  }
  if (image.bytes.isEmpty) {
    throw const InvalidChatInputException('画像が空です');
  }
  if (image.bytes.length > kMaxChatImageBytes) {
    throw InvalidChatInputException(
      '画像が大きすぎます（${kMaxChatImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }
}

// ---------------------------------------------------------------------------
// メッセージ・会話一覧
// ---------------------------------------------------------------------------

/// チャットのメッセージ1件。本文は装飾の記号を含む文字列（[parseChatMarkup] で解釈する）。
/// 画像の中身は大きいので持たず、[hasImage] だけを持つ（表示するときに別に読む）
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.body,
    required this.sentAt,
    this.hasImage = false,
    this.editedAt,
    this.fileName,
    this.fileSize = 0,
    this.deletedAt,
    this.messageType = 'text',
  });

  /// メッセージID。連番なので、新しいものほど大きい
  final int id;

  final String roomId;
  final String senderId;

  /// 本文。画像だけのメッセージでは空文字
  final String body;
  final DateTime sentAt;

  /// メッセージ種別（`'text'` / `'file'` / `'system'`）
  final String messageType;

  bool get isSystem => messageType == 'system';

  /// 画像が添えられているか
  final bool hasImage;

  /// 送信後に編集した最後の時刻。一度も編集していなければ null
  final DateTime? editedAt;

  bool get isEdited => editedAt != null;

  /// 画像以外のファイルの名前。ファイルが無ければ null（中身は表示・保存するときに別に読む）
  final String? fileName;

  /// ファイルのサイズ（バイト）。ファイルが無ければ 0
  final int fileSize;

  /// 画像以外のファイルが添えられているか
  bool get hasFile => fileName != null;

  /// 送信を取り消した時刻。null なら通常のメッセージ
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// 本文と編集時刻を差し替えたもの
  ChatMessage edited({required String body, required DateTime at}) =>
      ChatMessage(
        id: id,
        roomId: roomId,
        senderId: senderId,
        body: body,
        sentAt: sentAt,
        hasImage: hasImage,
        editedAt: at,
        fileName: fileName,
        fileSize: fileSize,
        deletedAt: deletedAt,
        messageType: messageType,
      );

  /// 送信を取り消した状態。本文と添付を表示しない
  ChatMessage withdrawn({required DateTime at}) => ChatMessage(
    id: id,
    roomId: roomId,
    senderId: senderId,
    body: '',
    sentAt: sentAt,
    editedAt: editedAt,
    fileName: null,
    fileSize: 0,
    deletedAt: at,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessage &&
          other.id == id &&
          other.roomId == roomId &&
          other.senderId == senderId &&
          other.body == body &&
          other.sentAt == sentAt &&
          other.hasImage == hasImage &&
          other.editedAt == editedAt &&
          other.fileName == fileName &&
          other.fileSize == fileSize &&
          other.deletedAt == deletedAt &&
          other.messageType == messageType;

  @override
  int get hashCode => Object.hash(
        id,
        roomId,
        senderId,
        body,
        sentAt,
        hasImage,
        editedAt,
        fileName,
        fileSize,
        deletedAt,
        messageType,
      );
}

/// 会話の種類
enum ChatRoomKind {
  /// 2人の会話
  direct,

  /// 3人以上の会話（グループ名がある）
  group,
}

/// 1つの会話の情報（種類・グループ名・参加者）。参加者でなければ読めない
class ChatRoomInfo {
  const ChatRoomInfo({
    required this.roomId,
    required this.kind,
    required this.memberIds,
    this.name = '',
    this.createdBy,
    this.iconUpdatedAt,
  });

  final String roomId;
  final ChatRoomKind kind;

  /// 参加者のユーザーID（グループでは作った人が先頭）
  final List<String> memberIds;

  /// グループ名。1対1では空文字
  final String name;

  /// グループを作った人のユーザーID。1対1では null
  final String? createdBy;

  /// グループのアイコンを設定した（変えた）最後の時刻。設定していなければ null。
  /// 画面は、これが変わったときにアイコンを読み直す
  final DateTime? iconUpdatedAt;

  bool get isGroup => kind == ChatRoomKind.group;

  ChatRoomInfo copyWith({
    List<String>? memberIds,
    String? name,
    String? createdBy,
    DateTime? iconUpdatedAt,
    bool clearIcon = false,
  }) =>
      ChatRoomInfo(
        roomId: roomId,
        kind: kind,
        memberIds: memberIds ?? this.memberIds,
        name: name ?? this.name,
        createdBy: createdBy ?? this.createdBy,
        iconUpdatedAt: clearIcon ? null : (iconUpdatedAt ?? this.iconUpdatedAt),
      );

  /// 1対1での [userId] から見た相手のユーザーID。グループ・参加者でないときは null
  String? partnerOf(String userId) {
    if (isGroup || !memberIds.contains(userId)) return null;
    for (final id in memberIds) {
      if (id != userId) return id;
    }
    return null;
  }
}

/// 会話一覧の1行。自分から見た会話（相手またはグループ・最後のメッセージ・未読数）
class ChatRoomSummary {
  const ChatRoomSummary({
    required this.roomId,
    required this.partnerId,
    required this.lastMessage,
    required this.unreadCount,
    this.kind = ChatRoomKind.direct,
    this.name = '',
    this.memberIds = const [],
    this.iconUpdatedAt,
  });

  final String roomId;

  /// 1対1の会話の相手のユーザーID（名前などは呼び出し側がユーザー一覧から引く）。
  /// グループでは空文字（参加者は [memberIds]）
  final String partnerId;

  /// 最後のメッセージ。一覧に出るのはメッセージが1件以上ある会話だけ
  final ChatMessage lastMessage;

  /// 自分がまだ読んでいない、他の人のメッセージの数
  final int unreadCount;

  final ChatRoomKind kind;

  /// グループ名。1対1では空文字
  final String name;

  /// 参加者のユーザーID（自分を含む）
  final List<String> memberIds;

  /// グループのアイコンを設定した最後の時刻（未設定・1対1は null）
  final DateTime? iconUpdatedAt;

  bool get isGroup => kind == ChatRoomKind.group;
}
