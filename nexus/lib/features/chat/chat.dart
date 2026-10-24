/// チャットのメッセージ1件の最大文字数（入力チェック用）
const int kMaxChatMessageLength = 2000;

/// 通知やルーム一覧に出す、メッセージの要約の最大文字数
const int kChatPreviewLength = 60;

/// チャットで起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class ChatException implements Exception {
  const ChatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// メッセージが空・長すぎる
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

/// 1対1の会話のID。同じ2人なら、どちらから作っても同じIDになる
/// （ユーザー ID を並べ替えてつなぐ）。
String directRoomId(String userA, String userB) {
  final ids = [userA, userB]..sort();
  return 'D:${ids[0]}:${ids[1]}';
}

/// メッセージの入力チェック。問題があれば [InvalidChatInputException]。
/// 前後の空白は取り除いた文字列を返す
String validateChatBody(String body) {
  final text = body.trim();
  if (text.isEmpty) {
    throw const InvalidChatInputException('メッセージを入力してください');
  }
  if (text.length > kMaxChatMessageLength) {
    throw const InvalidChatInputException(
      'メッセージは$kMaxChatMessageLength文字以内で入力してください',
    );
  }
  return text;
}

/// 通知・ルーム一覧用の短い要約。改行や連続した空白は1つの空白にし、長ければ省略する
String chatPreview(String body) {
  final oneLine = body.trim().replaceAll(RegExp(r'\s+'), ' ');
  return oneLine.length > kChatPreviewLength
      ? '${oneLine.substring(0, kChatPreviewLength)}…'
      : oneLine;
}

/// チャットのメッセージ1件（テキストのみ）
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.body,
    required this.sentAt,
  });

  /// メッセージID。連番なので、新しいものほど大きい
  final int id;

  final String roomId;
  final String senderId;
  final String body;
  final DateTime sentAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessage &&
          other.id == id &&
          other.roomId == roomId &&
          other.senderId == senderId &&
          other.body == body &&
          other.sentAt == sentAt;

  @override
  int get hashCode => Object.hash(id, roomId, senderId, body, sentAt);
}

/// 会話一覧の1行。自分から見た会話（相手・最後のメッセージ・未読数）
class ChatRoomSummary {
  const ChatRoomSummary({
    required this.roomId,
    required this.partnerId,
    required this.lastMessage,
    required this.unreadCount,
  });

  final String roomId;

  /// 会話の相手のユーザーID（名前などは呼び出し側がユーザー一覧から引く）
  final String partnerId;

  /// 最後のメッセージ。一覧に出るのはメッセージが1件以上ある会話だけ
  final ChatMessage lastMessage;

  /// 自分がまだ読んでいない、相手のメッセージの数
  final int unreadCount;
}
