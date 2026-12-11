/// 通知の種類。DBには [dbValue] を保存する。
enum NotificationKind {
  /// 時間割に授業が追加された
  timetableAdded('timetable_added'),

  /// 時間割の授業が更新された
  timetableUpdated('timetable_updated'),

  /// チャットでメッセージが届いた（[AppNotification.refId] が会話のルームID）
  chatMessage('chat_message'),

  /// チャットで音声／ビデオ通話の着信があった（[AppNotification.refId] が会話のルームID）
  chatCall('chat_call'),

  /// クラスルームに新しい投稿があった（クラスのメンバー全員へ。[AppNotification.refId] が投稿ID）
  classPostCreated('class_post_created'),

  /// クラスルームの投稿が編集された（クラスのメンバー全員へ）
  classPostEdited('class_post_edited'),

  /// 自分の投稿にコメントが付いた
  classPostComment('class_post_comment'),

  /// 自分のコメントに返信が付いた
  classReplyReply('class_reply_reply'),

  /// 自分の投稿・コメントにリアクションが付いた
  classReaction('class_reaction');

  const NotificationKind(this.dbValue);

  final String dbValue;

  /// クラスルームに関する通知か（タップしたときにそのクラスルームを開く）
  bool get isClassRoom => switch (this) {
    classPostCreated ||
    classPostEdited ||
    classPostComment ||
    classReplyReply ||
    classReaction => true,
    _ => false,
  };

  /// 時間割に関する通知か（タップしたときにそのクラスの時間割を開く）
  bool get isTimetable => this == timetableAdded || this == timetableUpdated;

  /// DBの値から種類を求める。未知の値（新しい版で足された種類など）は更新扱いにする
  static NotificationKind fromDb(String value) => values.firstWhere(
        (k) => k.dbValue == value,
        orElse: () => NotificationKind.timetableUpdated,
      );
}

/// ユーザー宛ての通知1件。
///
/// 通知は受信者（[userId]）ごとに1件ずつ作る。
/// - [readAt]: アプリの通知一覧で既読にした時刻。null なら未読
/// - [deliveredAt]: 端末のOSの通知（Android / Linux）として表示した時刻。null ならまだ表示していない
class AppNotification {
  const AppNotification({
    required this.id,
    required this.userId,
    required this.kind,
    required this.title,
    required this.body,
    required this.createdAt,
    this.classId,
    this.refId,
    this.readAt,
    this.deliveredAt,
    this.isImportant = false,
  });

  final int id;

  /// 受信者
  final String userId;

  /// 通知のきっかけになったクラス。クラスに関係しない通知は null
  final String? classId;

  /// 通知の対象の識別子。チャットの通知では会話のルームID。ない通知は null
  final String? refId;

  final NotificationKind kind;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? readAt;
  final DateTime? deliveredAt;

  /// 「重要」タグの付いた投稿に関する通知か（既読一括削除では残す）
  final bool isImportant;

  bool get isRead => readAt != null;
  bool get isDelivered => deliveredAt != null;
}

/// これから作る通知（IDや時刻はリポジトリが決める）
class NewNotification {
  const NewNotification({
    required this.userId,
    required this.kind,
    required this.title,
    required this.body,
    this.classId,
    this.refId,
    this.fromUserId,
    this.applicationId,
    this.isImportant = false,
  });

  final String userId;
  final String? classId;
  final String? refId;

  /// 通知を起こした人（ER図のFrom。システムからの通知は null）
  final String? fromUserId;

  /// 関連する申請番号（申請に関係しない通知は null）
  final String? applicationId;
  final NotificationKind kind;
  final String title;
  final String body;
  final bool isImportant;
}
