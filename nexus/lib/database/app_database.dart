import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'database_factory_init.dart';

/// アプリのSQLiteデータベース（sqflite）。
///
/// テーブルは ER図（ER__v3）のうち、クラスや時間割・クラスルームに関わる次の5つ。
/// - courses（学科）: 学科ID・学科名・修業年限
/// - classes（クラス）: クラスID・年度・学科ID・学年・クラス名
/// - timetable_entries（時間割）: クラス × 日付 × 時限ごとの授業。
///   クラスIDは classes への外部キーなので、登録済みのクラスの時間割しか作れない
/// - class_posts（クラスルームの連絡事項）: クラスIDは classes への外部キー
/// - class_files（クラスルームの共有ファイルの情報）: 中身は DB ではなくファイルとして保存する
///   （[filesDirectory] 参照）
///
/// 所属・学籍は学生（個人情報マスタ）が前提なので、学生側を作るときに追加する。
/// テーブルを足すときは [version] を上げる。開発中なので、古いバージョンからの移行が面倒なときは
/// 既存データを捨てて作り直す（[_onUpgrade] 参照）。
class AppDatabase {
  AppDatabase._();

  /// 1: 学科・クラス
  /// 2: 時間割（timetable_entries）を追加。科目試験フラグあり。DBをリセットして作り直し
  /// 3: 時間割に科目のID（subject_id）を追加。登録済みの科目しか選べない。DBをリセットして作り直し
  /// 4: クラスルーム（class_posts / class_files）を追加。既存データは残してテーブルを足すだけ
  /// 5: class_posts にタイトル（title）を追加。既存データは残す
  /// 6: ユーザー関連（users / 学生・教員の個人情報 / ワンタイムパスワード / タグ）を追加。既存データは残す
  /// 7: ログインをメールアドレス + 認証コード（ワンタイムパスワード）に変更。
  ///    メールアドレスを複数登録できる user_emails を追加し、one_time_passwords に間違い回数（attempts）を追加。
  ///    既存データは残し、既存ユーザーのメールアドレスは user_emails に移す
  /// 8: 学生の各種申請と教師の承認・却下を追加
  /// 9: 教室使用申請と利用可能教室を追加
  /// 10: クラスルームに投稿者ID・返信(class_post_replies)を追加
  /// 11: クラスルームの投稿・返信・ファイルに投稿者の役割(author_role / uploader_role)を追加
  /// 12: クラスのメンバー(class_members)と既読(class_post_reads)を追加
  /// 13: classes に作成者(created_by)を追加
  /// 14: 出席(attendance_records)と成績(grade_records)を追加
  /// 15: 教員を職種ごとの役割に分ける(上位/通常/就職/事務/広報)。
  ///     users.role の制約(CHECK)を広げるため users を作り直す。データは残し、既存の `teacher` は「教員（通常）」のまま
  /// 16: ユーザーのアイコン画像(user_icons)を追加。既存データは残してテーブルを足すだけ
  /// 17: 通知(notifications)を追加。既存データは残してテーブルを足すだけ
  /// 18: チャット(chat_rooms / chat_room_members / chat_messages)を追加し、
  ///     notifications に参照ID(ref_id)を足す。既存データは残す
  /// 19: チャットに画像(chat_attachments)と、送信後の編集(chat_messages.edited_at)を追加。
  ///     chat_messages に画像の有無(has_image)も足す。既存データは残す
  /// 20: 時間割に行事(timetable_events：クラス × 日付に1件、何限かは決まっていないその日の予定)を追加。
  ///     既存データは残してテーブルを足すだけ
  /// 21: クラスルームの投稿に画像(class_post_images)・編集時刻(class_posts.edited_at)・リアクション
  ///     (class_post_reactions / class_reply_reactions)を追加し、コメントに返信先(class_post_replies.parent_reply_id)を足す。
  ///     既存データは残す
  /// 22: クラスルームの投稿にタグ(class_posts.tags。重要・締切をカンマ区切りで持つ。無ければ空文字)を追加。
  ///     既存データは残す（既存の投稿はタグなし）
  /// 23: グループチャットに対応（chat_rooms を kind = 'group' とグループ名（name）が持てるように作り直す。
  ///     データは残す）と、クラスの投稿を特定の学生だけに公開する class_post_recipients を追加。
  ///     既存の投稿は対象なし（＝全員に公開）のまま
  /// 24: グループチャットのアイコン画像(chat_room_icons)を追加。既存データは残してテーブルを足すだけ
  /// 25: 授業科目(subjects)を追加。これまで科目はメモリ上だけで、再起動すると消えていた。既存データは残してテーブルを足すだけ
  /// 26: classes に追加の学年(extra_grades。学科混合のクラスが複数の学年を持つため。カンマ区切り、無ければ空文字)を追加。既存データは残す
  /// 27: チャットにファイル添付（chat_messages.file_name / file_size と chat_files）を追加。
  ///     これまで列・テーブルが無く、チャットの送信が失敗していた。既存データは残す
  static const int version = 27;
  static const String fileName = 'nexus.db';

  /// users.role に保存できる値(`UserRole.dbValue` と同じ)。役割を足すときはここと `UserRole` を同時に変え、
  /// [version] を上げて [_migrateUsersTable] のように users を作り直す
  static const String _roleValues =
      "'admin', 'teacher_senior', 'teacher', 'teacher_career', "
      "'teacher_clerk', 'teacher_publicity', 'student'";

  /// ユーザーのアイコン画像（version 16 で追加。新規作成と 15 → 16 の移行で共用）。
  ///
  /// 画像は端末のローカルDB（このファイル）にそのまま保存する。Linux ではDBファイル、Web ではブラウザ内の
  /// DB に入るので、アプリを再起動しても残る。アプリ側で 256×256 の PNG に縮小してから入れる。
  static const List<String> _iconSchema = [
    '''
CREATE TABLE user_icons (
  user_id    TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  image      BLOB NOT NULL,
  updated_at TEXT NOT NULL
)''',
  ];

  /// 通知（version 17 で追加。新規作成と 16 → 17 の移行で共用）。
  ///
  /// 受信者（user_id）ごとに1件ずつ持つ。
  /// - read_at: アプリの通知一覧で既読にした時刻（NULL なら未読）
  /// - delivered_at: 端末のOSの通知（Android / Linux）として表示した時刻（NULL ならまだ表示していない）
  /// class_id は、通知のきっかけになったクラス（情報として持つだけで外部キーにはしない。
  /// クラスが消えても通知は残す）。
  /// ref_id（version 18 で追加）は、通知の対象の識別子。チャットでは会話のルームID
  static const List<String> _notificationSchema = [
    '''
CREATE TABLE notifications (
  notification_id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id         TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  class_id        TEXT,
  kind            TEXT NOT NULL,
  title           TEXT NOT NULL,
  body            TEXT NOT NULL,
  created_at      TEXT NOT NULL,
  read_at         TEXT,
  delivered_at    TEXT,
  ref_id          TEXT
)''',
    'CREATE INDEX idx_notifications_user ON notifications (user_id, created_at)',
  ];

  /// チャット（version 18 で追加。新規作成と 17 → 18 の移行で共用）。
  ///
  /// - chat_rooms: 会話。1対1（kind = 'direct'）とグループ（kind = 'group'、version 23）。
  ///   グループは name にグループ名、created_by に作った人を持つ（1対1では name は空文字）
  /// - chat_room_members: 参加者。last_read_message_id より新しい相手のメッセージが未読。
  ///   1対1は2人、グループは3人以上
  /// - chat_messages: メッセージ。message_id は連番なので、新しいものほど大きい。
  ///   body は装飾つきの文字列（[b]太字[/b] など）で、画像だけのメッセージでは空文字。
  ///   has_image（version 19）は画像の有無、edited_at（version 19）は送信後に編集した最後の時刻（未編集は NULL）
  /// - chat_attachments（version 19）: メッセージに添えた画像の中身。1メッセージ1枚。
  ///   画像は大きいので、メッセージ一覧の取得には含めず、表示するときに別に読む
  static const List<String> _chatSchema = [
    _chatRoomsTableSql,
    _chatRoomIconsSql,
    '''
CREATE TABLE chat_room_members (
  room_id              TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  user_id              TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  last_read_message_id INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (room_id, user_id)
)''',
    'CREATE INDEX idx_chat_room_members_user ON chat_room_members (user_id)',
    '''
CREATE TABLE chat_messages (
  message_id INTEGER PRIMARY KEY AUTOINCREMENT,
  room_id    TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  sender_id  TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  body       TEXT NOT NULL,
  sent_at    TEXT NOT NULL,
  has_image  INTEGER NOT NULL DEFAULT 0 CHECK (has_image IN (0, 1)),
  edited_at  TEXT,
  file_name  TEXT,
  file_size  INTEGER NOT NULL DEFAULT 0
)''',
    'CREATE INDEX idx_chat_messages_room ON chat_messages (room_id, message_id)',
    _chatAttachmentSql,
    _chatFileSql,
  ];

  /// チャットの会話（version 23 でグループに対応。新規作成と 22 → 23 の作り直しで共用）
  static const String _chatRoomsTableSql = '''
CREATE TABLE chat_rooms (
  room_id    TEXT PRIMARY KEY,
  kind       TEXT NOT NULL DEFAULT 'direct' CHECK (kind IN ('direct', 'group')),
  name       TEXT NOT NULL DEFAULT '',
  created_by TEXT,
  created_at TEXT NOT NULL
)''';

  /// グループチャットのアイコン画像（version 24 で追加。新規作成と 23 → 24 の移行で共用）。
  /// 設定していないグループには行が無い。updated_at は、画面がアイコンを読み直す目印
  static const String _chatRoomIconsSql = '''
CREATE TABLE chat_room_icons (
  room_id    TEXT PRIMARY KEY REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  image      BLOB NOT NULL,
  updated_at TEXT NOT NULL
)''';

  /// チャットに添付したファイルの中身（version 27 で追加。新規作成と 26 → 27 の移行で共用）。1メッセージ1ファイル
  static const String _chatFileSql = '''
CREATE TABLE chat_files (
  message_id INTEGER PRIMARY KEY REFERENCES chat_messages (message_id) ON DELETE CASCADE,
  file       BLOB NOT NULL
)''';

  /// チャットの画像（version 19 で追加。新規作成と 18 → 19 の移行で共用）
  static const String _chatAttachmentSql = '''
CREATE TABLE chat_attachments (
  message_id INTEGER PRIMARY KEY REFERENCES chat_messages (message_id) ON DELETE CASCADE,
  mime       TEXT NOT NULL,
  image      BLOB NOT NULL
)''';

  /// users テーブルの定義。新規作成と、version 15 への移行（作り直し）で共用
  static const String _usersTableSql = '''
CREATE TABLE users (
  user_id       TEXT PRIMARY KEY,
  email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  role          TEXT NOT NULL CHECK (role IN ($_roleValues)),
  created_at    TEXT NOT NULL
)''';

  /// ユーザー関連のテーブル・索引（version 6 で追加。新規作成と 5 → 6 の移行で共用）。
  ///
  /// ER図（ER仮_v3）のうち次のもの。固有識別子は users.user_id（アプリが採番する文字列）。
  /// - users（ユーザー情報）: メールアドレス・パスワード（ハッシュ）・作成時刻。
  ///   ER図に無い role（admin / teacher / student）を足している。ログイン後の権限の判定に使う
  /// - student_masters（個人情報マスターデータ）/ students（個人情報）: 学生。
  ///   学籍番号は、ER図の「学籍番号」テーブル（固有識別子 1:1 学籍番号）を students の列にまとめた
  /// - teacher_masters（教員個人情報マスターデータ）/ teachers（教員個人情報）: 教員。
  ///   教員番号も、ER図の「教員番号」テーブルを teachers の列にまとめた
  /// - one_time_passwords（ワンタイムパスワード）: 利用対象者は users への外部キー
  /// - tags（タグ）/ user_tags（付与タグ）: 学生・教員どちらにも付けられるよう user_id で持つ
  ///
  /// 管理者は個人情報を持たない（users のみ）。
  /// 学籍（enroll）・所属（belong）などの学生の在籍まわりは、学生側の機能を作るときに追加する。
  static const List<String> _userSchema = [
    _usersTableSql,
    '''
CREATE TABLE student_masters (
  user_id         TEXT PRIMARY KEY REFERENCES users (user_id),
  last_name       TEXT NOT NULL,
  first_name      TEXT NOT NULL,
  last_name_kana  TEXT NOT NULL DEFAULT '',
  first_name_kana TEXT NOT NULL DEFAULT '',
  gender          TEXT NOT NULL DEFAULT '',
  address         TEXT NOT NULL DEFAULT '',
  birth_date      TEXT,
  school_email1   TEXT NOT NULL DEFAULT '',
  school_email2   TEXT NOT NULL DEFAULT '',
  phone1          TEXT NOT NULL DEFAULT '',
  phone2          TEXT NOT NULL DEFAULT '',
  contact_email   TEXT NOT NULL DEFAULT ''
)''',
    '''
CREATE TABLE students (
  user_id        TEXT PRIMARY KEY REFERENCES student_masters (user_id),
  last_name      TEXT NOT NULL,
  first_name     TEXT NOT NULL,
  student_number TEXT NOT NULL UNIQUE
)''',
    '''
CREATE TABLE teacher_masters (
  user_id         TEXT PRIMARY KEY REFERENCES users (user_id),
  last_name       TEXT NOT NULL,
  first_name      TEXT NOT NULL,
  last_name_kana  TEXT NOT NULL DEFAULT '',
  first_name_kana TEXT NOT NULL DEFAULT '',
  gender          TEXT NOT NULL DEFAULT '',
  address         TEXT NOT NULL DEFAULT '',
  birth_date      TEXT,
  school_email1   TEXT NOT NULL DEFAULT '',
  phone1          TEXT NOT NULL DEFAULT '',
  phone2          TEXT NOT NULL DEFAULT '',
  contact_email   TEXT NOT NULL DEFAULT ''
)''',
    '''
CREATE TABLE teachers (
  user_id        TEXT PRIMARY KEY REFERENCES teacher_masters (user_id),
  last_name      TEXT NOT NULL,
  first_name     TEXT NOT NULL,
  teacher_number TEXT NOT NULL UNIQUE
)''',
    '''
CREATE TABLE one_time_passwords (
  otp_id      INTEGER PRIMARY KEY AUTOINCREMENT,
  password    TEXT NOT NULL,
  issued_at   TEXT NOT NULL,
  used_at     TEXT,
  expires_at  TEXT NOT NULL,
  is_used     INTEGER NOT NULL DEFAULT 0 CHECK (is_used IN (0, 1)),
  attempts    INTEGER NOT NULL DEFAULT 0,
  user_id     TEXT NOT NULL REFERENCES users (user_id)
)''',
    'CREATE INDEX idx_otp_user ON one_time_passwords (user_id)',
    ..._emailSchema,
    '''
CREATE TABLE tags (
  tag_id TEXT PRIMARY KEY,
  name   TEXT NOT NULL,
  note   TEXT NOT NULL DEFAULT ''
)''',
    '''
CREATE TABLE user_tags (
  tag_id  TEXT NOT NULL REFERENCES tags (tag_id),
  user_id TEXT NOT NULL REFERENCES users (user_id),
  PRIMARY KEY (tag_id, user_id)
)''',
  ];

  /// メールアドレス（user_emails）のテーブル・索引（version 7 で追加。新規作成と 6 → 7 の移行で共用）。
  ///
  /// ログインは「登録しているどのメールアドレスでも入口になり、認証コードの送り先を選べる」。
  /// アドレスは大文字小文字を区別せず、ユーザーをまたいで重複しない。
  /// kind: login（管理者・移行前からあるユーザー）/ school1 / school2 / contact
  static const List<String> _emailSchema = [
    '''
CREATE TABLE user_emails (
  email   TEXT PRIMARY KEY COLLATE NOCASE,
  user_id TEXT NOT NULL REFERENCES users (user_id),
  kind    TEXT NOT NULL CHECK (kind IN ('login', 'school1', 'school2', 'contact'))
)''',
    'CREATE INDEX idx_user_emails_user ON user_emails (user_id)',
  ];

  /// 申請は種類ごとの入力値を JSON で保持し、状態遷移はこのテーブルで一元管理する。
  static const List<String> _applicationSchema = [
    '''
CREATE TABLE application_classrooms (
  classroom_id TEXT PRIMARY KEY,
  name         TEXT NOT NULL UNIQUE,
  enabled      INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
  created_at   TEXT NOT NULL,
  created_by   TEXT NOT NULL REFERENCES users (user_id)
)''',
    '''
CREATE TABLE applications (
  application_id   TEXT PRIMARY KEY,
  applicant_user_id TEXT NOT NULL REFERENCES users (user_id),
  type              TEXT NOT NULL,
  payload           TEXT NOT NULL,
  status            TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'rejected')),
  submitted_at      TEXT NOT NULL,
  updated_at        TEXT NOT NULL,
  reviewer_user_id  TEXT REFERENCES users (user_id),
  reviewed_at       TEXT,
  rejection_reason  TEXT NOT NULL DEFAULT ''
)''',
    'CREATE INDEX idx_applications_applicant ON applications (applicant_user_id, updated_at)',
    'CREATE INDEX idx_applications_status ON applications (status, updated_at)',
  ];

  /// クラスルームのテーブル・索引（version 4 で追加、version 5 でタイトル列を追加、
  /// version 21 で編集時刻・返信先・画像・リアクションを追加。新規作成と 3 → 21 の移行で共用）
  static const List<String> _roomSchema = [
    '''
CREATE TABLE class_posts (
  post_id    INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id   TEXT NOT NULL REFERENCES classes (class_id),
  author_id  TEXT NOT NULL DEFAULT '',
  author_role TEXT NOT NULL DEFAULT 'student',
  author     TEXT NOT NULL,
  title      TEXT NOT NULL DEFAULT '',
  body       TEXT NOT NULL,
  created_at TEXT NOT NULL,
  edited_at  TEXT,
  tags       TEXT NOT NULL DEFAULT ''
)''',
    'CREATE INDEX idx_class_posts_class ON class_posts (class_id, created_at)',
    '''
CREATE TABLE class_post_replies (
  reply_id   INTEGER PRIMARY KEY AUTOINCREMENT,
  post_id    INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  author_id  TEXT NOT NULL DEFAULT '',
  author_role TEXT NOT NULL DEFAULT 'student',
  author     TEXT NOT NULL,
  body       TEXT NOT NULL,
  created_at TEXT NOT NULL,
  parent_reply_id INTEGER REFERENCES class_post_replies (reply_id) ON DELETE CASCADE
)''',
    'CREATE INDEX idx_class_post_replies_post ON class_post_replies (post_id, created_at)',
    '''
CREATE TABLE class_files (
  file_id     INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id    TEXT NOT NULL REFERENCES classes (class_id),
  uploader_id TEXT NOT NULL DEFAULT '',
  uploader_role TEXT NOT NULL DEFAULT 'student',
  name        TEXT NOT NULL,
  size        INTEGER NOT NULL CHECK (size >= 0),
  uploader    TEXT NOT NULL,
  uploaded_at TEXT NOT NULL
)''',
    'CREATE INDEX idx_class_files_class ON class_files (class_id, uploaded_at)',
    ..._roomExtraSchema,
  ];

  /// 投稿を特定の学生だけに公開するときの対象（version 23 で追加）。
  /// 投稿に対象が1人もいなければ、クラスの全員に公開。既にあってもエラーにならないよう IF NOT EXISTS
  static const String _postRecipientsSql = '''
CREATE TABLE IF NOT EXISTS class_post_recipients (
  post_id INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  PRIMARY KEY (post_id, user_id)
)''';

  /// クラスルームの投稿の画像・リアクション（version 21 で追加。新規作成と 20 → 21 の移行で共用）。
  ///
  /// - class_post_images: 投稿に添えた画像の中身。1投稿に最大4枚で、sort_order が表示順。
  ///   画像は大きいので投稿の一覧には含めず、表示するときに別に読む
  /// - class_post_reactions / class_reply_reactions: 投稿・コメントへの絵文字リアクション。
  ///   同じ人が同じ絵文字を1回だけ付けられる。user_id は外部キーにしない
  ///   （ログインが無い開発用の動作では、ユーザーIDの代わりに名前が入るため）
  static const List<String> _roomExtraSchema = [
    _postRecipientsSql,
    '''
CREATE TABLE class_post_images (
  image_id   INTEGER PRIMARY KEY AUTOINCREMENT,
  post_id    INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  mime       TEXT NOT NULL,
  image      BLOB NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0
)''',
    'CREATE INDEX idx_class_post_images_post ON class_post_images (post_id, sort_order)',
    '''
CREATE TABLE class_post_reactions (
  post_id    INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL,
  emoji      TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (post_id, user_id, emoji)
)''',
    '''
CREATE TABLE class_reply_reactions (
  reply_id   INTEGER NOT NULL REFERENCES class_post_replies (reply_id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL,
  emoji      TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (reply_id, user_id, emoji)
)''',
  ];

  static const List<String> _roomMembershipSchema = [
    '''
CREATE TABLE class_members (
  class_id  TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  user_id   TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  added_at  TEXT NOT NULL,
  PRIMARY KEY (class_id, user_id)
)''',
    'CREATE INDEX idx_class_members_user ON class_members (user_id)',
    '''
CREATE TABLE class_post_reads (
  post_id   INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id   TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  read_at   TEXT NOT NULL,
  PRIMARY KEY (post_id, user_id)
)''',
    'CREATE INDEX idx_class_post_reads_post ON class_post_reads (post_id, read_at)',
  ];

  static const List<String> _recordsSchema = [
    '''
CREATE TABLE attendance_records (
  attendance_id INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id      TEXT NOT NULL REFERENCES classes (class_id),
  student_id    TEXT NOT NULL REFERENCES users (user_id),
  date          TEXT NOT NULL,
  subject_id    TEXT NOT NULL,
  period        INTEGER NOT NULL CHECK (period >= 0),
  status        TEXT NOT NULL,
  note          TEXT NOT NULL DEFAULT '',
  recorded_by   TEXT NOT NULL REFERENCES users (user_id),
  UNIQUE (class_id, student_id, date, subject_id, period)
)''',
    'CREATE INDEX idx_attendance_student ON attendance_records (student_id, date)',
    '''
CREATE TABLE grade_records (
  grade_id   INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id   TEXT NOT NULL REFERENCES classes (class_id),
  student_id TEXT NOT NULL REFERENCES users (user_id),
  subject_id TEXT NOT NULL,
  term       TEXT NOT NULL,
  score      INTEGER NOT NULL CHECK (score >= 0 AND score <= 100),
  note       TEXT NOT NULL DEFAULT '',
  recorded_by TEXT NOT NULL REFERENCES users (user_id),
  UNIQUE (class_id, student_id, subject_id, term)
)''',
    'CREATE INDEX idx_grades_student ON grade_records (student_id, subject_id, term)',
  ];

  /// 授業科目（version 25 で追加。新規作成と 24 → 25 の移行で共用）。
  /// term は Term の名前（firstHalf / secondHalf）、grade は 0 なら共通。absence_limit が NULL なら評価不可にしない
  static const List<String> _subjectSchema = [
    '''
CREATE TABLE IF NOT EXISTS subjects (
  subject_id    TEXT PRIMARY KEY,
  name          TEXT NOT NULL,
  term          TEXT NOT NULL,
  grade         INTEGER NOT NULL,
  department    TEXT NOT NULL DEFAULT '',
  absence_limit INTEGER
)''',
  ];

  /// 時間割の行事（version 20 で追加。新規作成と 19 → 20 の移行で共用）。
  ///
  /// 遠足・健康診断など、何限かは決まっていないが「その日にある」こと。クラス × 日付に1件。
  /// クラスを消すと、そのクラスの行事も一締に消える（時間割の授業と違い、行事だけでクラスの削除を止めない）。
  static const List<String> _timetableEventSchema = [
    '''
CREATE TABLE timetable_events (
  class_id TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  date     TEXT NOT NULL,
  title    TEXT NOT NULL,
  note     TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (class_id, date)
)''',
    'CREATE INDEX idx_timetable_events_date ON timetable_events (date)',
  ];

  /// このバージョンで作るテーブル・索引
  static const List<String> schema = [
    '''
CREATE TABLE courses (
  course_id TEXT PRIMARY KEY,
  name      TEXT NOT NULL,
  years     INTEGER NOT NULL CHECK (years >= 1)
)''',
    '''
CREATE TABLE classes (
  class_id    TEXT PRIMARY KEY,
  school_year INTEGER NOT NULL,
  course_id   TEXT NOT NULL REFERENCES courses (course_id),
  grade       INTEGER NOT NULL CHECK (grade >= 1),
  name        TEXT NOT NULL,
  created_by  TEXT,
  extra_grades TEXT NOT NULL DEFAULT '',
  UNIQUE (school_year, course_id, grade, name)
)''',
    'CREATE INDEX idx_classes_course ON classes (course_id)',
    '''
CREATE TABLE timetable_entries (
  class_id     TEXT NOT NULL REFERENCES classes (class_id),
  date         TEXT NOT NULL,
  period       INTEGER NOT NULL CHECK (period >= 1),
  subject_id   TEXT NOT NULL,
  subject_name TEXT NOT NULL,
  teacher      TEXT NOT NULL DEFAULT '',
  room         TEXT NOT NULL DEFAULT '',
  notice       TEXT NOT NULL DEFAULT '',
  is_exam      INTEGER NOT NULL DEFAULT 0 CHECK (is_exam IN (0, 1)),
  PRIMARY KEY (class_id, date, period)
)''',
    'CREATE INDEX idx_timetable_entries_date ON timetable_entries (date)',
    ..._timetableEventSchema,
    ..._subjectSchema,
    ..._roomSchema,
    ..._roomMembershipSchema,
    ..._userSchema,
    ..._iconSchema,
    ..._notificationSchema,
    ..._chatSchema,
    ..._applicationSchema,
    ..._recordsSchema,
  ];

  /// テーブルを作り直すときに消す順番（外部キーの子 → 親）
  static const List<String> _tablesToDrop = [
    'chat_room_icons',
    'chat_files',
    'chat_attachments',
    'chat_messages',
    'chat_room_members',
    'chat_rooms',
    'notifications',
    'user_icons',
    'applications',
    'application_classrooms',
    'user_emails',
    'user_tags',
    'tags',
    'one_time_passwords',
    'students',
    'student_masters',
    'teachers',
    'teacher_masters',
    'users',
    'class_reply_reactions',
    'class_post_reactions',
    'class_post_recipients',
    'class_post_images',
    'class_post_replies',
    'class_post_reads',
    'class_members',
    'class_files',
    'class_posts',
    'grade_records',
    'attendance_records',
    'timetable_entries',
    'timetable_events',
    'subjects',
    'classes',
    'courses',
  ];

  /// 実行環境に合わせて sqflite を初期化する。アプリ起動時（[open] の前）に1回呼ぶ。
  ///
  /// - Linux / Windows: FFI 版に切り替える（標準の sqflite は動かない）
  /// - Web: WebAssembly 版（データはブラウザ内に保存。初回は
  ///   `dart run sqflite_common_ffi_web:setup` が必要）
  /// - Android / iOS / macOS: 何もしない
  ///
  /// 実際の切り替えは database_factory_init.dart（条件付きエクスポート）を参照。
  static void initializeFactory() => initializeDatabaseFactory();

  /// クラスルームの共有ファイルの中身を保存するフォルダのパス。DBファイルと同じ場所に置く。
  static Future<String> filesDirectory({DatabaseFactory? factory}) async {
    final dbFactory = factory ?? databaseFactory;
    return p.join(await dbFactory.getDatabasesPath(), 'class_room_files');
  }

  /// データベースを開く（無ければテーブルごと作る）。
  ///
  /// [path] を省略すると端末の標準の場所の [fileName] を使う。
  /// テストでは `path: inMemoryDatabasePath` と `factory` を渡す。
  static Future<Database> open({String? path, DatabaseFactory? factory}) async {
    final dbFactory = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await dbFactory.getDatabasesPath(), fileName);
    return dbFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: _onConfigure,
        onOpen: _onOpen,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onDowngrade: _onDowngrade,
      ),
    );
  }

  /// マイグレーション中は外部キー制約を無効にする。外部キーが参照しているテーブル(users)を作り直すのに必要。
  /// トランザクションの中では切り替えられないので、開く前のここで無効にし、できあがったあとの
  /// [_onOpen] で有効に戻す。
  static Future<void> _onConfigure(Database db) =>
      db.execute('PRAGMA foreign_keys = OFF');

  /// 外部キー制約（クラスの学科ID → 学科、時間割のクラスID → クラスなど）を有効にする。SQLiteは既定で無効。
  static Future<void> _onOpen(Database db) =>
      db.execute('PRAGMA foreign_keys = ON');

  static Future<void> _onCreate(Database db, int version) async {
    for (final statement in schema) {
      await db.execute(statement);
    }
  }

  /// version 3 未満からは列構成が大きく違うので、既存のテーブルをすべて消して作り直す（DBリセット）。
  /// version 3 からはデータを残し、足りないテーブル・列だけ足す。
  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 3) {
      await _reset(db);
      return;
    }
    if (oldVersion < 4) {
      // クラスルームのテーブルがまだ無い。最新の列構成（title あり）で作る
      for (final statement in _roomSchema) {
        await db.execute(statement);
      }
    } else if (oldVersion < 5) {
      // 既存の連絡事項はタイトル空で残す
      await db.execute(
        "ALTER TABLE class_posts ADD COLUMN title TEXT NOT NULL DEFAULT ''",
      );
    }
    if (oldVersion < 6) {
      // ユーザー関連は最新の列構成（attempts・user_emails あり）で作るので、これで version 7 まで完了する
      for (final statement in _userSchema) {
        await db.execute(statement);
      }
    } else if (oldVersion < 7) {
      await db.execute(
        'ALTER TABLE one_time_passwords ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0',
      );
      for (final statement in _emailSchema) {
        await db.execute(statement);
      }
      // 既存のユーザーは、登録時のメールアドレスを「ログイン用」として引き継ぐ
      await db.execute(
        "INSERT INTO user_emails (email, user_id, kind) SELECT email, user_id, 'login' FROM users",
      );
    }
    if (oldVersion < 8) {
      for (final statement in _applicationSchema) {
        await db.execute(statement);
      }
    } else if (oldVersion < 9) {
      for (final statement in _applicationSchema) {
        if (statement.startsWith('CREATE TABLE application_classrooms')) {
          await db.execute(statement);
        }
      }
    }
    if (oldVersion >= 4 && oldVersion < 10) {
      await db.execute(
        "ALTER TABLE class_posts ADD COLUMN author_id TEXT NOT NULL DEFAULT ''",
      );
      await db.execute(
        "ALTER TABLE class_files ADD COLUMN uploader_id TEXT NOT NULL DEFAULT ''",
      );
      await db.execute('''
CREATE TABLE class_post_replies (
  reply_id   INTEGER PRIMARY KEY AUTOINCREMENT,
  post_id    INTEGER NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  author_id  TEXT NOT NULL DEFAULT '',
  author     TEXT NOT NULL,
  body       TEXT NOT NULL,
  created_at TEXT NOT NULL
)''');
      await db.execute(
        'CREATE INDEX idx_class_post_replies_post ON class_post_replies (post_id, created_at)',
      );
    }
    if (oldVersion >= 4 && oldVersion < 11) {
      await db.execute(
        "ALTER TABLE class_posts ADD COLUMN author_role TEXT NOT NULL DEFAULT 'student'",
      );
      await db.execute(
        "ALTER TABLE class_files ADD COLUMN uploader_role TEXT NOT NULL DEFAULT 'student'",
      );
      await db.execute(
        "ALTER TABLE class_post_replies ADD COLUMN author_role TEXT NOT NULL DEFAULT 'student'",
      );
    }
    if (oldVersion < 12) {
      for (final statement in _roomMembershipSchema) {
        await db.execute(statement);
      }
    }
    if (oldVersion < 13) {
      await db.execute(
        'ALTER TABLE classes ADD COLUMN created_by TEXT',
      );
    }
    if (oldVersion < 14) {
      for (final statement in _recordsSchema) {
        await db.execute(statement);
      }
    }
    // version 6 未満からの場合は上で最新の users を作っているので作り直さない
    if (oldVersion >= 6 && oldVersion < 15) {
      await _migrateUsersTable(db);
    }
    if (oldVersion < 16) {
      for (final statement in _iconSchema) {
        await db.execute(statement);
      }
    }
    if (oldVersion < 17) {
      // 最新の列構成（ref_id あり）で作る
      for (final statement in _notificationSchema) {
        await db.execute(statement);
      }
    } else if (oldVersion < 18) {
      await db.execute('ALTER TABLE notifications ADD COLUMN ref_id TEXT');
    }
    if (oldVersion < 18) {
      // 最新の列構成（画像・編集あり）で作るので、これで version 19 まで完了する
      for (final statement in _chatSchema) {
        await db.execute(statement);
      }
    } else if (oldVersion < 19) {
      await db.execute(
        'ALTER TABLE chat_messages ADD COLUMN has_image INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute('ALTER TABLE chat_messages ADD COLUMN edited_at TEXT');
      await db.execute(_chatAttachmentSql);
    }
    if (oldVersion < 20) {
      for (final statement in _timetableEventSchema) {
        await db.execute(statement);
      }
    }
    // version 4 未満からの場合は上で最新の列構成（編集時刻・返信先・画像・リアクションあり）で作っているので足さない
    if (oldVersion >= 4 && oldVersion < 21) {
      // 既存の投稿は未編集、既存のコメントは投稿への直接のコメントとして残す
      await db.execute('ALTER TABLE class_posts ADD COLUMN edited_at TEXT');
      await db.execute(
        'ALTER TABLE class_post_replies ADD COLUMN parent_reply_id INTEGER '
        'REFERENCES class_post_replies (reply_id) ON DELETE CASCADE',
      );
      for (final statement in _roomExtraSchema) {
        await db.execute(statement);
      }
    }
    // version 4 未満からの場合は上で最新の列構成（tags あり）で作っているので足さない。
    // version 21 以前から来た場合は、既存の投稿をタグなしで残す
    if (oldVersion >= 4 && oldVersion < 22) {
      await db.execute(
        "ALTER TABLE class_posts ADD COLUMN tags TEXT NOT NULL DEFAULT ''",
      );
    }
    // version 4 未満からの場合は、上で最新の列構成で作っている（IF NOT EXISTS なので重ねて実行してもよい）
    if (oldVersion >= 4 && oldVersion < 23) {
      await db.execute(_postRecipientsSql);
    }
    // チャットは version 18 未満からの場合、上で最新の列構成（グループ対応）で作っている
    if (oldVersion >= 18 && oldVersion < 23) {
      await _migrateChatRoomsTable(db);
    }
    // version 18 未満からの場合は、上で最新の列構成（アイコンあり）で作っている
    if (oldVersion >= 18 && oldVersion < 24) {
      await db.execute(_chatRoomIconsSql);
    }
    if (oldVersion < 25) {
      for (final statement in _subjectSchema) {
        await db.execute(statement);
      }
    }
    // version 18 未満からの場合は、上で最新の列構成（ファイル添付あり）で作っている
    if (oldVersion >= 18 && oldVersion < 27) {
      await db.execute('ALTER TABLE chat_messages ADD COLUMN file_name TEXT');
      await db.execute(
        'ALTER TABLE chat_messages ADD COLUMN file_size INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(_chatFileSql);
    }
    if (oldVersion >= 3 && oldVersion < 26) {
      await db.execute(
        "ALTER TABLE classes ADD COLUMN extra_grades TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  /// chat_rooms を作り直して、グループ（kind = 'group'）とグループ名を持てるようにする
  /// （SQLite は CHECK 制約を後から変えられない）。既存の会話はすべて 1対1のまま残す。
  ///
  /// chat_room_members / chat_messages の外部キーはテーブル名 `chat_rooms` を参照しているので、
  /// 同じ名前に戻せばそのままつながる（外部キー無効の状態で実行すること。[_onConfigure] 参照）。
  static Future<void> _migrateChatRoomsTable(Database db) async {
    await db.execute(
      _chatRoomsTableSql.replaceFirst(
        'CREATE TABLE chat_rooms ',
        'CREATE TABLE chat_rooms_new ',
      ),
    );
    await db.execute(
      'INSERT INTO chat_rooms_new (room_id, kind, created_at) '
      'SELECT room_id, kind, created_at FROM chat_rooms',
    );
    await db.execute('DROP TABLE chat_rooms');
    await db.execute('ALTER TABLE chat_rooms_new RENAME TO chat_rooms');
  }

  /// users を作り直して、users.role の許可値を広げる（SQLite は CHECK 制約を後から変えられない）。
  ///
  /// 既存の行はそのまま写す。他のテーブルの外部キーはテーブル名 `users` を参照しているので、
  /// 同じ名前に戻せばそのままつながる（外部キー無効の状態で実行すること。[_onConfigure] 参照）。
  static Future<void> _migrateUsersTable(Database db) async {
    await db.execute(
      _usersTableSql.replaceFirst('CREATE TABLE users ', 'CREATE TABLE users_new '),
    );
    await db.execute(
      'INSERT INTO users_new (user_id, email, password_hash, role, created_at) '
      'SELECT user_id, email, password_hash, role, created_at FROM users',
    );
    await db.execute('DROP TABLE users');
    await db.execute('ALTER TABLE users_new RENAME TO users');
  }

  /// 古いビルドに戻した場合は、データを消さずそのまま開く。
  ///
  /// 移行は列・テーブルを足すものが中心で、古いビルドは足された分を使わないだけなので、
  /// 既存データは読み書きできる（以前は全テーブルを消して作り直していたため、バージョンを戻すと
  /// データがすべて消えた）。users の作り直しなど、古いビルドと合わなくなる変更を入れるときは、
  /// ここで扱いを決めること
  static Future<void> _onDowngrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {}

  static Future<void> _reset(Database db) async {
    for (final table in _tablesToDrop) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
    for (final statement in schema) {
      await db.execute(statement);
    }
  }
}
