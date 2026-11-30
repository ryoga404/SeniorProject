import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'application_detail_mapper.dart';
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
  /// 28: ER図（ER_v6）に合わせる。認証系（users / user_emails / one_time_passwords）は変えない。
  ///     - 追加: roles / teacher_role_grants（教員ロール付与）、学籍まわり（student_registrations /
  ///       class_affiliations / student_registration_history / student_status_history / student_events）、
  ///       notification_events、申請まわり（application_types / approval_route_* / application_approvals /
  ///       application_history / application_attachments と種類ごとの明細テーブル）、audit_logs
  ///     - 列の追加: teachers.retired_on、subjects（course_id・teacher_number1〜3）、notifications（management_no・
  ///       from_user_id・event_id・application_id）、chat_rooms / chat_room_members / chat_messages
  ///     - 作り直し: applications（入力値のJSONをやめ、状態を7種類・多段承認に対応）、chat_messages（本文をNULL可に）、
  ///       chat_attachments（画像とファイルを1つに統合。chat_files は廃止）
  ///     既存データは残し、移行できるものは新しい構成へ移す
  static const int version = 28;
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
  ///
  /// version 28 でER図の通知に合わせた（ER図の「通知」）。
  /// - event_id: 通知イベント（notification_events）。NotificationKind の dbValue と同じ値
  /// - from_user_id: 通知を起こした人（システムからの通知は NULL）。宛先は user_id
  /// - application_id: 関連する申請番号（申請に関係しない通知は NULL）
  /// - management_no: 通知管理番号。同じときにまとめて作った通知（受信者ごとに1件）で共通の番号。
  ///   notification_id（ER図の No.）は受信者ごとの行の連番
  /// kind / title / body / read_at / delivered_at は、ER図に無い、アプリの画面用の列
  static const List<String> _notificationSchema = [
    _notificationEventSql,
    '''
CREATE TABLE notifications (
  notification_id INTEGER PRIMARY KEY AUTOINCREMENT,
  management_no   TEXT,
  user_id         TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  from_user_id    TEXT REFERENCES users (user_id) ON DELETE SET NULL,
  class_id        TEXT,
  event_id        TEXT REFERENCES notification_events (event_id),
  application_id  TEXT REFERENCES applications (application_id) ON DELETE SET NULL,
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

  /// 通知イベントのマスタ（version 28 で追加。ER図の「通知イベント」）。
  /// importance: high / normal / low
  static const String _notificationEventSql = '''
CREATE TABLE notification_events (
  event_id   TEXT PRIMARY KEY,
  summary    TEXT NOT NULL,
  importance TEXT NOT NULL DEFAULT 'normal' CHECK (importance IN ('high', 'normal', 'low'))
)''';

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
  ///
  /// version 28 でER図に合わせた（ER図の「チャット」）。
  /// - chat_rooms: DM識別キー・作成元タグ・最終メッセージ・アーカイブ日時を追加
  /// - chat_room_members: 権限（admin / member）・参加日時・退出日時（NULL=参加中）・通知ミュートを追加。
  ///   グループから外されたときは行を消さず、退出日時を入れる（参加中の判定は left_at IS NULL）
  /// - chat_messages: 種別（text / file / system）・返信元・クライアント生成ID（再送の重複防止）・削除日時（論理削除）を追加。
  ///   本文は NULL 可（画像・ファイルだけのメッセージでは NULL）
  /// - chat_attachments: 画像とファイルを1つにまとめた。ER図の保存キー（S3）の代わりに、端末のDBへ中身を直接入れる
  static const List<String> _chatSchema = [
    _chatRoomsTableSql,
    _chatRoomIconsSql,
    _chatRoomMembersTableSql,
    _chatMessagesTableSql,
    _chatAttachmentSql,
    ..._chatIndexSchema,
  ];

  /// チャットの索引。マイグレーションでは、列の追加・作り直しがすべて終わってから作る
  static const List<String> _chatIndexSchema = [
    'CREATE INDEX idx_chat_room_members_user ON chat_room_members (user_id)',
    'CREATE INDEX idx_chat_messages_room ON chat_messages (room_id, message_id)',
    // 同じ人が同じクライアント生成IDで2回送っても、1件にする（再送の重複防止）
    'CREATE UNIQUE INDEX idx_chat_messages_client ON chat_messages (sender_id, client_message_id) '
        'WHERE client_message_id IS NOT NULL',
    // 1対1の会話は、同じ2人なら1つだけ
    'CREATE UNIQUE INDEX idx_chat_rooms_dm_key ON chat_rooms (dm_key) WHERE dm_key IS NOT NULL',
    'CREATE INDEX idx_chat_attachments_message ON chat_attachments (message_id)',
  ];

  /// チャットの参加者（version 28 でER図に合わせた）
  static const String _chatRoomMembersTableSql = '''
CREATE TABLE chat_room_members (
  room_id              TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  user_id              TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  role                 TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
  joined_at            TEXT NOT NULL DEFAULT '',
  left_at              TEXT,
  last_read_message_id INTEGER NOT NULL DEFAULT 0,
  muted                INTEGER NOT NULL DEFAULT 0 CHECK (muted IN (0, 1)),
  PRIMARY KEY (room_id, user_id)
)''';

  /// チャットのメッセージ（version 28 でER図に合わせた。作り直しの [_migrateChatMessagesTable] と共用）
  static const String _chatMessagesTableSql = '''
CREATE TABLE chat_messages (
  message_id          INTEGER PRIMARY KEY AUTOINCREMENT,
  room_id             TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  sender_id           TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  message_type        TEXT NOT NULL DEFAULT 'text' CHECK (message_type IN ('text', 'file', 'system')),
  body                TEXT,
  reply_to_message_id INTEGER REFERENCES chat_messages (message_id) ON DELETE SET NULL,
  client_message_id   TEXT,
  sent_at             TEXT NOT NULL,
  edited_at           TEXT,
  deleted_at          TEXT,
  has_image           INTEGER NOT NULL DEFAULT 0 CHECK (has_image IN (0, 1)),
  file_name           TEXT,
  file_size           INTEGER NOT NULL DEFAULT 0
)''';

  /// チャットの会話（version 23 でグループに対応、version 28 でER図に合わせた。新規作成と 22 → 23 の作り直しで共用）
  ///
  /// dm_key は1対1の会話だけが持つ識別キー（room_id と同じ値。同じ2人の会話を重複させない）。
  /// created_from_tag_id は、タグから作ったグループの元のタグ。last_message_id / last_message_at は一覧表示用。
  static const String _chatRoomsTableSql = '''
CREATE TABLE chat_rooms (
  room_id             TEXT PRIMARY KEY,
  kind                TEXT NOT NULL DEFAULT 'direct' CHECK (kind IN ('direct', 'group')),
  name                TEXT NOT NULL DEFAULT '',
  dm_key              TEXT,
  created_by          TEXT,
  created_from_tag_id TEXT REFERENCES tags (tag_id) ON DELETE SET NULL,
  created_at          TEXT NOT NULL,
  last_message_id     INTEGER,
  last_message_at     TEXT,
  archived_at         TEXT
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

  /// チャットの画像（version 19 で追加。旧構成。version 28 で [_chatAttachmentSql] に統合している。
  /// 18 → 19 の移行だけが使う）
  static const String _legacyChatAttachmentSql = '''
CREATE TABLE chat_attachments (
  message_id INTEGER PRIMARY KEY REFERENCES chat_messages (message_id) ON DELETE CASCADE,
  mime       TEXT NOT NULL,
  image      BLOB NOT NULL
)''';

  /// チャットの添付ファイル（画像・ファイル共通。version 28 でER図に合わせて統合）。
  ///
  /// ER図の「保存キー（S3）」「サムネイルキー」の代わりに、このアプリは端末のDBに中身（content）を直接入れる。
  /// scan_status はウイルス検査の状態（pending=未 / clean=安全 / infected=検出）。
  /// 現状は1メッセージ1つ（画像またはファイル）だが、ER図どおり複数添付できる構造にしている。
  static const String _chatAttachmentSql = '''
CREATE TABLE chat_attachments (
  attachment_id    INTEGER PRIMARY KEY AUTOINCREMENT,
  message_id       INTEGER NOT NULL REFERENCES chat_messages (message_id) ON DELETE CASCADE,
  file_name        TEXT NOT NULL,
  mime             TEXT NOT NULL,
  size             INTEGER NOT NULL CHECK (size >= 0),
  content          BLOB NOT NULL,
  thumbnail        BLOB,
  duration_seconds INTEGER,
  scan_status      TEXT NOT NULL DEFAULT 'pending' CHECK (scan_status IN ('pending', 'clean', 'infected')),
  created_at       TEXT NOT NULL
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
  teacher_number TEXT NOT NULL UNIQUE,
  retired_on     TEXT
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

  /// 申請まわり（version 8 で追加、version 28 でER図（ER_v6）の構成に作り直し）。
  ///
  /// - applications（申請(基幹)）: 種類に関係ない共通項目だけ。状態は draft / pending / approved / rejected /
  ///   withdrawn / issued / received。承認は「承認済次数 / 必要次数」の多段承認で、必要次数・ルート版は提出時に固定する
  /// - application_types（申請種別マスタ）と承認ルート（approval_route_versions / approval_route_steps）
  /// - application_approvals（申請承認）: 次数ごとの承認実績
  /// - application_history（申請履歴）: 追記のみ。更新・削除はトリガーで拒否する
  /// - application_attachments（添付ファイル）
  /// - 種類ごとの明細（attendance_notices / classroom_requests / certificate_requests / student_discount_requests /
  ///   company_event_requests / commuter_pass_requests / bicycle_registrations / name_tag_reissue_requests）。
  ///   入力値との対応は [ApplicationDetailMapper] を参照
  /// - application_extra_fields: ER図に無い追加テーブル。明細テーブルに列が無い入力値（氏名・入力日・
  ///   クラス名・年齢など）を失わないためのもの
  /// - application_classrooms: ER図で「教室マスタ未作成のため仮」としている希望教室の選択肢。教室マスタとして使う
  ///
  /// 申請者（applicant_user_id）や承認者は users を参照する（学生・教員どちらも users にいる）。
  /// 履歴の実行者は学生・教員のどちらもありうるので、ER図どおり論理参照（外部キーなし）
  static const List<String> _applicationSchema = [
    _applicationClassroomsSql,
    '''
CREATE TABLE application_types (
  type_id               TEXT PRIMARY KEY,
  name                  TEXT NOT NULL,
  current_route_version INTEGER NOT NULL DEFAULT 1,
  has_issuance          INTEGER NOT NULL DEFAULT 0 CHECK (has_issuance IN (0, 1)),
  enabled               INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
  FOREIGN KEY (type_id, current_route_version)
    REFERENCES approval_route_versions (type_id, route_version) DEFERRABLE INITIALLY DEFERRED
)''',
    '''
CREATE TABLE approval_route_versions (
  type_id        TEXT NOT NULL REFERENCES application_types (type_id),
  route_version  INTEGER NOT NULL CHECK (route_version >= 1),
  required_steps INTEGER NOT NULL DEFAULT 1 CHECK (required_steps >= 0),
  effective_from TEXT NOT NULL,
  PRIMARY KEY (type_id, route_version)
)''',
    '''
CREATE TABLE approval_route_steps (
  type_id       TEXT NOT NULL,
  route_version INTEGER NOT NULL,
  step          INTEGER NOT NULL CHECK (step >= 1),
  role_id       TEXT NOT NULL REFERENCES roles (role_id),
  scope         TEXT NOT NULL DEFAULT 'ALL' CHECK (scope IN ('CLASS', 'ALL')),
  PRIMARY KEY (type_id, route_version, step, role_id),
  FOREIGN KEY (type_id, route_version) REFERENCES approval_route_versions (type_id, route_version)
)''',
    _applicationsTableSql,
    'CREATE INDEX idx_applications_applicant ON applications (applicant_user_id, updated_at)',
    'CREATE INDEX idx_applications_status ON applications (status, updated_at)',
    '''
CREATE TABLE application_approvals (
  application_id    TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  step              INTEGER NOT NULL CHECK (step >= 1),
  approver_user_id  TEXT NOT NULL REFERENCES users (user_id),
  approved_revision INTEGER NOT NULL,
  approved_at       TEXT NOT NULL,
  comment           TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (application_id, step)
)''',
    '''
CREATE TABLE application_history (
  history_id     INTEGER PRIMARY KEY AUTOINCREMENT,
  application_id TEXT NOT NULL REFERENCES applications (application_id),
  action         TEXT NOT NULL CHECK (action IN ('submit', 'edit', 'withdraw', 'approve', 'reject', 'issue', 'receive')),
  actor_user_id  TEXT NOT NULL,
  step           INTEGER,
  revision       INTEGER NOT NULL,
  comment        TEXT NOT NULL DEFAULT '',
  recorded_at    TEXT NOT NULL
)''',
    'CREATE INDEX idx_application_history_application ON application_history (application_id, history_id)',
    // 追記のみ（ER図の「申請履歴(追記のみ)」）。更新・削除を拒否する
    'CREATE TRIGGER trg_application_history_no_update BEFORE UPDATE ON application_history '
        "BEGIN SELECT RAISE(ABORT, 'application_history is append-only'); END",
    'CREATE TRIGGER trg_application_history_no_delete BEFORE DELETE ON application_history '
        "BEGIN SELECT RAISE(ABORT, 'application_history is append-only'); END",
    '''
CREATE TABLE application_attachments (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  attachment_id  INTEGER NOT NULL,
  file_name      TEXT NOT NULL,
  storage_path   TEXT NOT NULL,
  registered_at  TEXT NOT NULL,
  PRIMARY KEY (application_id, attachment_id)
)''',
    '''
CREATE TABLE application_extra_fields (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  field_key      TEXT NOT NULL,
  field_value    TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (application_id, field_key)
)''',
    // 出欠届（欠席・遅刻・早退）
    '''
CREATE TABLE attendance_notices (
  application_id  TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  notice_kind     TEXT NOT NULL CHECK (notice_kind IN ('absence', 'late', 'early_leave')),
  target_date     TEXT,
  notice_time     TEXT,
  reason_category TEXT,
  reason_detail   TEXT
)''',
    // 教室使用届。開始・終了は0時からの経過分。classroom_id が「希望教室」
    '''
CREATE TABLE classroom_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number     TEXT,
  company_name   TEXT,
  usage_date     TEXT,
  start_minute   INTEGER,
  end_minute     INTEGER,
  activity       TEXT,
  software       TEXT,
  classroom_id   TEXT REFERENCES application_classrooms (classroom_id)
)''',
    'CREATE INDEX idx_classroom_requests_slot ON classroom_requests (classroom_id, usage_date)',
    // 証明書申請と、その明細（証明書種別ごとの部数・発行日時）
    '''
CREATE TABLE certificate_types (
  cert_type_id TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  enabled      INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1))
)''',
    '''
CREATE TABLE certificate_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number     TEXT,
  company_name   TEXT,
  notes          TEXT
)''',
    '''
CREATE TABLE certificate_request_items (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  cert_type_id   TEXT NOT NULL REFERENCES certificate_types (cert_type_id),
  copies         INTEGER NOT NULL DEFAULT 1 CHECK (copies >= 1),
  issued_at      TEXT,
  PRIMARY KEY (application_id, cert_type_id)
)''',
    // 学割申請書
    '''
CREATE TABLE student_discount_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  ticket_type    TEXT,
  route          TEXT,
  period_start   TEXT,
  period_end     TEXT,
  ticket_count   TEXT,
  purpose        TEXT
)''',
    // 定期申請書（ER図で項目が仮。現在の申請画面には無い）
    '''
CREATE TABLE commuter_pass_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  route          TEXT,
  period         TEXT,
  pass_kind      TEXT
)''',
    // 会社説明会・受験希望申込書
    '''
CREATE TABLE company_event_requests (
  application_id  TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number      TEXT,
  company_name    TEXT,
  desired_job     TEXT,
  desired_content TEXT,
  event_date      TEXT,
  documents       TEXT,
  notes           TEXT
)''',
    // 自転車登録届（ER図で項目が仮）
    '''
CREATE TABLE bicycle_registrations (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  model_color    TEXT,
  parking_place  TEXT,
  anti_theft_no  TEXT
)''',
    // 在校生名刺再発行申請書（ER図で項目が仮）
    '''
CREATE TABLE name_tag_reissue_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  reason         TEXT,
  copies         TEXT,
  changes        TEXT
)''',
  ];

  /// 教室の選択肢（version 9 で追加）
  static const String _applicationClassroomsSql = '''
CREATE TABLE application_classrooms (
  classroom_id TEXT PRIMARY KEY,
  name         TEXT NOT NULL UNIQUE,
  enabled      INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
  created_at   TEXT NOT NULL,
  created_by   TEXT NOT NULL REFERENCES users (user_id)
)''';

  /// 申請(基幹)。旧構成からの作り直し（[_migrateApplications]）と共用。
  ///
  /// - class_id: 申請時のクラス（所属が無ければ NULL）
  /// - approved_steps: 承認済次数（0=未承認）、required_steps: 必要次数、route_version: ルート版。
  ///   必要次数とルート版は提出時に固定する
  /// - revision: 版番号（編集して再提出するごとに +1）
  /// - origin_application_id: 再申請のときの元の申請番号
  static const String _applicationsTableSql = '''
CREATE TABLE applications (
  application_id        TEXT PRIMARY KEY,
  type_id               TEXT NOT NULL REFERENCES application_types (type_id),
  applicant_user_id     TEXT NOT NULL REFERENCES users (user_id),
  class_id              TEXT REFERENCES classes (class_id) ON DELETE SET NULL,
  status                TEXT NOT NULL CHECK (status IN ('draft', 'pending', 'approved', 'rejected', 'withdrawn', 'issued', 'received')),
  approved_steps        INTEGER NOT NULL DEFAULT 0 CHECK (approved_steps >= 0),
  required_steps        INTEGER NOT NULL DEFAULT 1 CHECK (required_steps >= 0),
  route_version         INTEGER NOT NULL DEFAULT 1,
  revision              INTEGER NOT NULL DEFAULT 1,
  origin_application_id TEXT REFERENCES applications (application_id) ON DELETE SET NULL,
  created_at            TEXT NOT NULL,
  submitted_at          TEXT,
  updated_at            TEXT NOT NULL
)''';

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
  /// term は Term の名前（firstHalf / secondHalf）、grade は 0 なら共通。absence_limit が NULL なら評価不可にしない。
  ///
  /// version 28 でER図の「科目」に合わせた。course_id（学科ID）と担当教員番号①②③を追加。
  /// department（学科名）は画面の絞り込み用に残す。「共通」など学科に対応しない科目は course_id が NULL
  static const List<String> _subjectSchema = [
    '''
CREATE TABLE IF NOT EXISTS subjects (
  subject_id      TEXT PRIMARY KEY,
  name            TEXT NOT NULL,
  course_id       TEXT REFERENCES courses (course_id) ON DELETE SET NULL,
  term            TEXT NOT NULL,
  grade           INTEGER NOT NULL,
  department      TEXT NOT NULL DEFAULT '',
  absence_limit   INTEGER,
  teacher_number1 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL,
  teacher_number2 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL,
  teacher_number3 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL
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

  /// ロールと教員ロール付与（version 28 で追加。ER図の「ロール」「教員ロール付与」）。
  ///
  /// - roles: role_id は `UserRole.dbValue` と同じ値（[_roleSeeds] 参照）
  /// - teacher_role_grants: 教員がどのロールをいつからいつまで持つか。target_class_id が NULL なら全体、
  ///   指定があればそのクラスだけ。終了日が NULL なら現在有効
  ///
  /// 認証の元として使う users.role は変えない。教員ロール付与は users.role に合わせて、
  /// トリガー（[_erTriggerSchema]）が自動で作る・閉じる。
  static const List<String> _roleSchema = [
    '''
CREATE TABLE roles (
  role_id   TEXT PRIMARY KEY,
  role_name TEXT NOT NULL
)''',
    '''
CREATE TABLE teacher_role_grants (
  grant_id        INTEGER PRIMARY KEY AUTOINCREMENT,
  teacher_user_id TEXT NOT NULL REFERENCES teachers (user_id) ON DELETE CASCADE,
  role_id         TEXT NOT NULL REFERENCES roles (role_id),
  target_class_id TEXT REFERENCES classes (class_id) ON DELETE CASCADE,
  start_date      TEXT NOT NULL,
  end_date        TEXT
)''',
    'CREATE INDEX idx_teacher_role_grants_teacher ON teacher_role_grants (teacher_user_id, end_date)',
  ];

  /// 学生の学籍まわり（version 28 で追加。ER図の「学籍」「所属」「学籍履歴」「学籍状態履歴」「イベント」）。
  ///
  /// - student_registrations（学籍）: 入学区分（new=新入学 / transfer=編入）・入学時学年・入学日・終了日（NULL=在籍中）・終了事由
  /// - class_affiliations（所属）: 学生がどのクラスにいたか。終了日が NULL なら現在。
  ///   クラスのメンバー（class_members）を足し引きするときにトリガーで同期する
  /// - student_events（イベント）と、それを記録する student_registration_history（学籍履歴・追記のみ）、
  ///   在学/休学の期間を持つ student_status_history（学籍状態履歴）
  ///
  /// 学生を作ると、トリガーが学籍・学籍履歴・在学の状態履歴を自動で作る。
  static const List<String> _studentRecordSchema = [
    '''
CREATE TABLE student_events (
  event_id TEXT PRIMARY KEY,
  content  TEXT NOT NULL
)''',
    '''
CREATE TABLE student_registrations (
  user_id        TEXT PRIMARY KEY REFERENCES students (user_id) ON DELETE CASCADE,
  admission_type TEXT NOT NULL DEFAULT 'new' CHECK (admission_type IN ('new', 'transfer')),
  entry_grade    INTEGER NOT NULL DEFAULT 1 CHECK (entry_grade >= 1),
  entered_on     TEXT NOT NULL,
  ended_on       TEXT,
  end_reason     TEXT CHECK (end_reason IS NULL OR end_reason IN ('graduated', 'withdrawn', 'expelled', 'transferred_out'))
)''',
    '''
CREATE TABLE class_affiliations (
  user_id       TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  class_id      TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  attendance_no INTEGER,
  start_date    TEXT NOT NULL,
  end_date      TEXT,
  PRIMARY KEY (user_id, class_id, start_date)
)''',
    'CREATE INDEX idx_class_affiliations_class ON class_affiliations (class_id, end_date)',
    '''
CREATE TABLE student_registration_history (
  history_id   INTEGER PRIMARY KEY AUTOINCREMENT,
  recorded_at  TEXT NOT NULL,
  effective_on TEXT NOT NULL,
  event_id     TEXT NOT NULL REFERENCES student_events (event_id),
  user_id      TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  note         TEXT NOT NULL DEFAULT ''
)''',
    'CREATE INDEX idx_student_registration_history_user ON student_registration_history (user_id, history_id)',
    // 追記のみ（ER図の「学籍履歴(イベントログ・追記のみ)」）。更新・削除を拒否する。
    // 学生を消すときに履歴を連鎖削除できないようにするので、学籍履歴は消されない前提
    'CREATE TRIGGER trg_student_registration_history_no_update BEFORE UPDATE ON student_registration_history '
        "BEGIN SELECT RAISE(ABORT, 'student_registration_history is append-only'); END",
    'CREATE TRIGGER trg_student_registration_history_no_delete BEFORE DELETE ON student_registration_history '
        "BEGIN SELECT RAISE(ABORT, 'student_registration_history is append-only'); END",
    '''
CREATE TABLE student_status_history (
  user_id    TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  status     TEXT NOT NULL CHECK (status IN ('enrolled', 'on_leave')),
  start_date TEXT NOT NULL,
  end_date   TEXT,
  event_id   TEXT REFERENCES student_events (event_id),
  PRIMARY KEY (user_id, start_date)
)''',
  ];

  /// 監査ログ（version 28 で追加。ER図の「監査ログ（追記のみ）」）。
  ///
  /// 追記のみ（更新・削除はトリガーで拒否）。prev_hash / log_hash は改ざん検知用のハッシュチェーン。
  /// 現在はテーブルだけで、書き込む処理（ハッシュの計算を含む）はまだ無い。
  /// 端末IDは、ER図で端末テーブルを参照しているが、認証系（端末・セッション）は今回作らないので外部キーにしない
  static const List<String> _auditSchema = [
    '''
CREATE TABLE audit_logs (
  log_id        INTEGER PRIMARY KEY AUTOINCREMENT,
  occurred_at   TEXT NOT NULL,
  source        TEXT NOT NULL CHECK (source IN ('student_server', 'teacher_server', 'admin')),
  actor_user_id TEXT,
  actor_kind    TEXT CHECK (actor_kind IS NULL OR actor_kind IN ('student', 'teacher', 'system')),
  device_id     TEXT,
  client_ip     TEXT,
  operation     TEXT NOT NULL,
  target_kind   TEXT,
  target_id     TEXT,
  result        TEXT NOT NULL CHECK (result IN ('success', 'failure')),
  changes       TEXT,
  request_id    TEXT,
  prev_hash     TEXT,
  log_hash      TEXT NOT NULL
)''',
    'CREATE INDEX idx_audit_logs_time ON audit_logs (occurred_at)',
    'CREATE INDEX idx_audit_logs_actor ON audit_logs (actor_user_id, occurred_at)',
    'CREATE TRIGGER trg_audit_logs_no_update BEFORE UPDATE ON audit_logs '
        "BEGIN SELECT RAISE(ABORT, 'audit_logs is append-only'); END",
    'CREATE TRIGGER trg_audit_logs_no_delete BEFORE DELETE ON audit_logs '
        "BEGIN SELECT RAISE(ABORT, 'audit_logs is append-only'); END",
  ];

  /// ER図の構造を保つためのトリガー（version 28 で追加）。
  ///
  /// 認証系の users や、既存のリポジトリ（ユーザー作成・クラスメンバー管理）のコードを変えずに、
  /// 教員ロール付与・学籍・所属を users.role やクラスメンバーに合わせて保つ。
  ///
  /// 注意: users を作り直すと（[_migrateUsersTable] のように DROP TABLE すると）users のトリガーが消える。
  /// 作り直したあとはこのトリガーを作り直すこと
  static const List<String> _erTriggerSchema = [
    // 教員を作ったとき: users.role に対応するロール付与（全体・現在有効）を作る
    '''
CREATE TRIGGER trg_teachers_grant_role AFTER INSERT ON teachers
BEGIN
  INSERT INTO teacher_role_grants (teacher_user_id, role_id, start_date)
  SELECT NEW.user_id, u.role, substr(u.created_at, 1, 10)
  FROM users u
  WHERE u.user_id = NEW.user_id AND u.role LIKE 'teacher%';
END''',
    // users.role を変えたとき: 古い付与を今日で閉じ、新しいロールの付与を作る
    '''
CREATE TRIGGER trg_users_role_changed AFTER UPDATE OF role ON users
WHEN OLD.role <> NEW.role
BEGIN
  UPDATE teacher_role_grants
  SET end_date = date('now', 'localtime')
  WHERE teacher_user_id = NEW.user_id AND end_date IS NULL;
  INSERT INTO teacher_role_grants (teacher_user_id, role_id, start_date)
  SELECT NEW.user_id, NEW.role, date('now', 'localtime')
  FROM teachers t
  WHERE t.user_id = NEW.user_id AND NEW.role LIKE 'teacher%';
END''',
    // 学生を作ったとき: 学籍・学籍履歴（入学）・在学の状態履歴を作る
    '''
CREATE TRIGGER trg_students_register AFTER INSERT ON students
BEGIN
  INSERT INTO student_registrations (user_id, entered_on)
  SELECT NEW.user_id, substr(u.created_at, 1, 10) FROM users u WHERE u.user_id = NEW.user_id;
  INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id)
  SELECT u.created_at, substr(u.created_at, 1, 10), 'enrolled', NEW.user_id
  FROM users u WHERE u.user_id = NEW.user_id;
  INSERT INTO student_status_history (user_id, status, start_date, event_id)
  SELECT NEW.user_id, 'enrolled', substr(u.created_at, 1, 10), 'enrolled'
  FROM users u WHERE u.user_id = NEW.user_id;
END''',
    // クラスに学生を足したとき: 所属を作る（教員・管理者は所属を持たない）
    '''
CREATE TRIGGER trg_class_members_affiliate AFTER INSERT ON class_members
WHEN EXISTS (SELECT 1 FROM students WHERE user_id = NEW.user_id)
BEGIN
  INSERT OR IGNORE INTO class_affiliations (user_id, class_id, start_date)
  VALUES (NEW.user_id, NEW.class_id, substr(NEW.added_at, 1, 10));
END''',
    // クラスから学生を外したとき: 所属を今日で閉じる
    '''
CREATE TRIGGER trg_class_members_leave AFTER DELETE ON class_members
WHEN EXISTS (SELECT 1 FROM students WHERE user_id = OLD.user_id)
BEGIN
  UPDATE class_affiliations
  SET end_date = date('now', 'localtime')
  WHERE user_id = OLD.user_id AND class_id = OLD.class_id AND end_date IS NULL;
END''',
  ];

  /// マスターの初期値（version 28）。ロールは `UserRole.dbValue` と同じ値。
  /// ロールを足すときは [_roleValues] と同時に変える
  static const List<(String, String)> _roleSeeds = [
    ('admin', '管理者'),
    ('teacher_senior', '教員（上位）'),
    ('teacher', '教員（通常）'),
    ('teacher_career', '教員（就職）'),
    ('teacher_clerk', '教員（事務）'),
    ('teacher_publicity', '教員（広報）'),
    ('student', '学生'),
  ];

  /// 学籍イベントの初期値。ER図の「入学区分（新入学/編入）」「終了事由（卒業/退学/除籍/他校転出）」「状態（在学/休学）」に対応
  static const List<(String, String)> _studentEventSeeds = [
    ('enrolled', '入学'),
    ('transferred_in', '編入'),
    ('leave', '休学'),
    ('return', '復学'),
    ('graduated', '卒業'),
    ('withdrawn', '退学'),
    ('expelled', '除籍'),
    ('transferred_out', '他校転出'),
  ];

  /// 通知イベントの初期値。event_id は `NotificationKind.dbValue` と同じ値（概要・重要度）
  static const List<(String, String, String)> _notificationEventSeeds = [
    ('timetable_added', '時間割に授業が追加された', 'normal'),
    ('timetable_updated', '時間割の授業が更新された', 'normal'),
    ('chat_message', 'チャットでメッセージが届いた', 'normal'),
    ('class_post_created', 'クラスルームに新しい投稿があった', 'high'),
    ('class_post_edited', 'クラスルームの投稿が編集された', 'normal'),
    ('class_post_comment', '自分の投稿にコメントが付いた', 'normal'),
    ('class_reply_reply', '自分のコメントに返信が付いた', 'normal'),
    ('class_reaction', '自分の投稿・コメントにリアクションが付いた', 'low'),
  ];

  /// 証明書種別マスタの初期値（ER図の「成績/卒業見込/卒業/推薦書」）
  static const List<(String, String)> _certificateTypeSeeds = [
    ('transcript', '成績証明書'),
    ('expected_graduation', '卒業見込証明書'),
    ('graduation', '卒業証明書'),
    ('recommendation', '推薦書'),
  ];

  /// 申請種別マスタの初期値（種別ID・種別名・発行あり）。種別IDは、申請画面の `ApplicationType.value` と同じ値。
  /// 「発行あり」（承認後に発行・受取がある種別）は証明書・学割・名札再発行をこちらで仮に決めた
  /// （学校の運用に合わせて調整すること）
  static const List<(String, String, int)> _applicationTypeSeeds = [
    ('late', '遅刻届', 0),
    ('absence', '欠席届', 0),
    ('early_leave', '早退届', 0),
    ('classroom', '教室使用届', 0),
    ('certificate', '各種証明書発行届', 1),
    ('commuting_pass', '学割申請書', 1),
    ('company_event', '会社説明会・受験希望申込書', 0),
    ('bicycle', '自転車登録届', 0),
    ('resume', '履歴書購入申込書', 0),
    ('name_tag', '在校生名札再発行申込書', 1),
    ('other', 'その他の申請', 0),
  ];

  /// 承認ルート（1次）を負うロール。管理者・教員（上位・通常）はすべての種別、
  /// 就職・事務・広報の教員は、担当の種別だけ。`application.dart` の `kApplicationReviewScope` と同じ内容
  static const List<String> _routeRolesForAllTypes = [
    'admin',
    'teacher_senior',
    'teacher',
  ];
  static const Map<String, Set<String>> _routeRolesByType = {
    'teacher_career': {'certificate', 'company_event', 'resume'},
    'teacher_clerk': {'classroom'},
    'teacher_publicity': {'classroom'},
  };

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
    ..._roleSchema,
    ..._studentRecordSchema,
    ..._auditSchema,
    ..._erTriggerSchema,
  ];

  /// テーブルを作り直すときに消す順番（外部キーの子 → 親）
  static const List<String> _tablesToDrop = [
    'audit_logs',
    'student_status_history',
    'student_registration_history',
    'class_affiliations',
    'student_registrations',
    'student_events',
    'teacher_role_grants',
    'roles',
    'chat_room_icons',
    'chat_files',
    'chat_attachments',
    'chat_messages',
    'chat_room_members',
    'chat_rooms',
    'notifications',
    'notification_events',
    'user_icons',
    'application_extra_fields',
    'attendance_notices',
    'classroom_requests',
    'certificate_request_items',
    'certificate_requests',
    'certificate_types',
    'student_discount_requests',
    'commuter_pass_requests',
    'company_event_requests',
    'bicycle_registrations',
    'name_tag_reissue_requests',
    'application_attachments',
    'application_history',
    'application_approvals',
    'applications',
    'approval_route_steps',
    'application_types',
    'approval_route_versions',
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
    await _seedMasters(db);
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
      // 旧構成（画像だけ）で作る。ER図の構成へは、あとの version 28 への移行でまとめて移す
      await db.execute(_legacyChatAttachmentSql);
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
    if (oldVersion < 28) {
      await _migrateToEr(db, oldVersion);
    }
  }

  /// version 28（ER_v6）への移行。認証系（users / user_emails / one_time_passwords）は触らない。
  ///
  /// 古いバージョンから来た場合、通知・チャット・申請・科目は上の手順で最新の列構成で作られているので、
  /// 作り直し・列の追加は、それぞれの旧バージョン以上のときだけ行う。
  static Future<void> _migrateToEr(Database db, int oldVersion) async {
    // 新しく足すテーブル（どの旧バージョンからでも、まだ無い）
    for (final statement in [
      ..._roleSchema,
      ..._studentRecordSchema,
      ..._auditSchema,
    ]) {
      await db.execute(statement);
    }

    // 教員の退職日（version 6 未満からは、最新の teachers を作っている）
    if (oldVersion >= 6) {
      await _addColumnIfMissing(db, 'teachers', 'retired_on', 'TEXT');
    }

    // 通知（version 17 未満からは、最新の列構成で作っている）
    if (oldVersion >= 17) {
      await db.execute(_notificationEventSql);
      await _addColumnIfMissing(db, 'notifications', 'management_no', 'TEXT');
      await _addColumnIfMissing(db, 'notifications', 'from_user_id', 'TEXT');
      await _addColumnIfMissing(db, 'notifications', 'event_id', 'TEXT');
      await _addColumnIfMissing(db, 'notifications', 'application_id', 'TEXT');
    }

    // 科目（version 25 未満からは、最新の列構成で作っている）
    if (oldVersion >= 25) {
      await _addColumnIfMissing(db, 'subjects', 'course_id', 'TEXT');
      await _addColumnIfMissing(db, 'subjects', 'teacher_number1', 'TEXT');
      await _addColumnIfMissing(db, 'subjects', 'teacher_number2', 'TEXT');
      await _addColumnIfMissing(db, 'subjects', 'teacher_number3', 'TEXT');
    }

    // マスタの初期値（以降の移行が外部キーで参照するので、先に入れる）
    // 申請まわりのテーブルは、version 8 未満からは最新の構成で作っている。それ以外は次で作り直す
    var applicationRows = const <Map<String, Object?>>[];
    if (oldVersion >= 8) {
      applicationRows = await db.query('applications');
      await db.execute('DROP TABLE applications');
      for (final statement in _applicationSchema) {
        // 教室の選択肢（version 9 で追加）は、そのまま使う
        if (statement.startsWith('CREATE TABLE application_classrooms')) continue;
        await db.execute(statement);
      }
    }
    await _seedMasters(db);
    if (oldVersion >= 8) {
      await _migrateApplications(db, applicationRows);
    }

    // チャット（version 18 未満からは、最新の列構成で作っている）
    if (oldVersion >= 18) {
      await _migrateChatToEr(db);
    }

    await _backfillErRows(db, oldVersion);
    for (final statement in _erTriggerSchema) {
      await db.execute(statement);
    }
  }

  /// 列が無いときだけ追加する（旧バージョンの途中で作り直された表には、すでにあるため）
  static Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.any((row) => row['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  /// マスタの初期値を入れる。すでにある行は変えない（何度呼んでもよい）
  static Future<void> _seedMasters(Database db) async {
    for (final (id, name) in _roleSeeds) {
      await db.insert('roles', {
        'role_id': id,
        'role_name': name,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final (id, content) in _studentEventSeeds) {
      await db.insert('student_events', {
        'event_id': id,
        'content': content,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final (id, summary, importance) in _notificationEventSeeds) {
      await db.insert('notification_events', {
        'event_id': id,
        'summary': summary,
        'importance': importance,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final (id, name) in _certificateTypeSeeds) {
      await db.insert('certificate_types', {
        'cert_type_id': id,
        'name': name,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final (id, name, hasIssuance) in _applicationTypeSeeds) {
      await db.insert('application_types', {
        'type_id': id,
        'name': name,
        'current_route_version': 1,
        'has_issuance': hasIssuance,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await db.insert('approval_route_versions', {
        'type_id': id,
        'route_version': 1,
        'required_steps': 1,
        'effective_from': '2000-01-01',
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final roleId in _routeRolesFor(id)) {
        await db.insert('approval_route_steps', {
          'type_id': id,
          'route_version': 1,
          'step': 1,
          'role_id': roleId,
          'scope': 'ALL',
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  /// 申請の種別 [typeId] の1次承認を負うロール
  static List<String> _routeRolesFor(String typeId) => [
    ..._routeRolesForAllTypes,
    for (final entry in _routeRolesByType.entries)
      if (entry.value.contains(typeId)) entry.key,
  ];

  /// 旧 applications の行（入力値はJSON・状態は3種類・1段階の承認）を新しい構成へ移す
  static Future<void> _migrateApplications(
    Database db,
    List<Map<String, Object?>> rows,
  ) async {
    final knownTypes = {for (final (id, _, _) in _applicationTypeSeeds) id};
    for (final row in rows) {
      final id = row['application_id']! as String;
      final applicant = row['applicant_user_id']! as String;
      final rawType = row['type']! as String;
      final type = knownTypes.contains(rawType) ? rawType : 'other';
      final status = row['status']! as String;
      final submittedAt = row['submitted_at']! as String;
      final updatedAt = row['updated_at']! as String;
      final reviewer = row['reviewer_user_id'] as String?;
      final reviewedAt = row['reviewed_at'] as String?;
      final reason = (row['rejection_reason'] as String?) ?? '';

      // 申請時のクラス。クラスのメンバーなら、その（先頭の）クラス
      final classRows = await db.query(
        'class_members',
        columns: ['class_id'],
        where: 'user_id = ?',
        whereArgs: [applicant],
        orderBy: 'added_at',
        limit: 1,
      );
      final approved = status == 'approved';
      await db.insert('applications', {
        'application_id': id,
        'type_id': type,
        'applicant_user_id': applicant,
        'class_id': classRows.isEmpty ? null : classRows.first['class_id'],
        'status': status,
        'approved_steps': approved ? 1 : 0,
        'required_steps': 1,
        'route_version': 1,
        'revision': 1,
        'created_at': submittedAt,
        'submitted_at': submittedAt,
        'updated_at': updatedAt,
      });

      Map<String, String> payload = const {};
      try {
        final decoded = jsonDecode(row['payload']! as String);
        if (decoded is Map) {
          payload = decoded.map((k, v) => MapEntry('$k', '$v'));
        }
      } on FormatException {
        // 読めない入力値は空として移す
      }
      await ApplicationDetailMapper.write(
        db,
        applicationId: id,
        type: type,
        payload: payload,
      );

      await db.insert('application_history', {
        'application_id': id,
        'action': 'submit',
        'actor_user_id': applicant,
        'revision': 1,
        'recorded_at': submittedAt,
      });
      if (reviewer != null && (approved || status == 'rejected')) {
        final at = reviewedAt ?? updatedAt;
        if (approved) {
          await db.insert('application_approvals', {
            'application_id': id,
            'step': 1,
            'approver_user_id': reviewer,
            'approved_revision': 1,
            'approved_at': at,
          });
        }
        await db.insert('application_history', {
          'application_id': id,
          'action': approved ? 'approve' : 'reject',
          'actor_user_id': reviewer,
          'step': 1,
          'revision': 1,
          'comment': approved ? '' : reason,
          'recorded_at': at,
        });
      }
    }
  }

  /// チャットをER図の構成へ移す。
  /// 旧構成の画像（chat_attachments）とファイル（chat_files）は、新しい chat_attachments に1つにまとめる
  static Future<void> _migrateChatToEr(Database db) async {
    // 会話・参加者は列を足す
    await _addColumnIfMissing(db, 'chat_rooms', 'dm_key', 'TEXT');
    await _addColumnIfMissing(db, 'chat_rooms', 'created_from_tag_id', 'TEXT');
    await _addColumnIfMissing(db, 'chat_rooms', 'last_message_id', 'INTEGER');
    await _addColumnIfMissing(db, 'chat_rooms', 'last_message_at', 'TEXT');
    await _addColumnIfMissing(db, 'chat_rooms', 'archived_at', 'TEXT');
    await db.execute(
      "UPDATE chat_rooms SET dm_key = room_id WHERE kind = 'direct' AND dm_key IS NULL",
    );
    await _addColumnIfMissing(
      db,
      'chat_room_members',
      'role',
      "TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member'))",
    );
    await _addColumnIfMissing(
      db,
      'chat_room_members',
      'joined_at',
      "TEXT NOT NULL DEFAULT ''",
    );
    await _addColumnIfMissing(db, 'chat_room_members', 'left_at', 'TEXT');
    await _addColumnIfMissing(
      db,
      'chat_room_members',
      'muted',
      'INTEGER NOT NULL DEFAULT 0 CHECK (muted IN (0, 1))',
    );
    await db.execute(
      'UPDATE chat_room_members SET joined_at = '
      '(SELECT created_at FROM chat_rooms r WHERE r.room_id = chat_room_members.room_id) '
      "WHERE joined_at = ''",
    );
    await db.execute(
      "UPDATE chat_room_members SET role = 'admin' WHERE EXISTS "
      '(SELECT 1 FROM chat_rooms r WHERE r.room_id = chat_room_members.room_id '
      "AND r.kind = 'group' AND r.created_by = chat_room_members.user_id)",
    );

    // メッセージは、本文をNULL可にするため作り直す（外部キーは、同じ名前に戻せばつながる）
    await db.execute(
      _chatMessagesTableSql.replaceFirst(
        'CREATE TABLE chat_messages ',
        'CREATE TABLE chat_messages_new ',
      ),
    );
    await db.execute('''
INSERT INTO chat_messages_new
  (message_id, room_id, sender_id, message_type, body, sent_at, edited_at, has_image, file_name, file_size)
SELECT message_id, room_id, sender_id,
       CASE WHEN has_image = 1 OR file_name IS NOT NULL THEN 'file' ELSE 'text' END,
       CASE WHEN body = '' THEN NULL ELSE body END,
       sent_at, edited_at, has_image, file_name, file_size
FROM chat_messages''');
    await db.execute('DROP TABLE chat_messages');
    await db.execute('ALTER TABLE chat_messages_new RENAME TO chat_messages');

    // 添付は、旧構成（画像）を退避して、新しい構成に画像とファイルをまとめて移す
    await db.execute(
      'ALTER TABLE chat_attachments RENAME TO chat_attachments_legacy',
    );
    await db.execute(_chatAttachmentSql);
    await db.execute('''
INSERT INTO chat_attachments (message_id, file_name, mime, size, content, created_at)
SELECT a.message_id,
       'image.' || CASE a.mime
         WHEN 'image/png' THEN 'png'
         WHEN 'image/jpeg' THEN 'jpg'
         WHEN 'image/gif' THEN 'gif'
         WHEN 'image/webp' THEN 'webp'
         ELSE 'img' END,
       a.mime, length(a.image), a.image, m.sent_at
FROM chat_attachments_legacy a
JOIN chat_messages m ON m.message_id = a.message_id''');
    await db.execute('''
INSERT INTO chat_attachments (message_id, file_name, mime, size, content, created_at)
SELECT f.message_id, m.file_name, 'application/octet-stream', length(f.file), f.file, m.sent_at
FROM chat_files f
JOIN chat_messages m ON m.message_id = f.message_id
WHERE m.file_name IS NOT NULL''');
    await db.execute('DROP TABLE chat_attachments_legacy');
    await db.execute('DROP TABLE chat_files');

    // 会話の最後のメッセージ（一覧表示用）
    await db.execute('''
UPDATE chat_rooms SET
  last_message_id = (SELECT MAX(message_id) FROM chat_messages WHERE room_id = chat_rooms.room_id),
  last_message_at = (SELECT sent_at FROM chat_messages
    WHERE room_id = chat_rooms.room_id ORDER BY message_id DESC LIMIT 1)''');

    // 索引は、列の追加・作り直しがすべて終わってから作る（旧構成の同名の索引は、あれば消す）
    for (final statement in _chatIndexSchema) {
      final name = RegExp(r'INDEX (\w+) ON').firstMatch(statement)!.group(1)!;
      await db.execute('DROP INDEX IF EXISTS $name');
      await db.execute(statement);
    }
  }

  /// 既存のデータから、新しく足したテーブルの行を作る（トリガーは、これから作る行にだけ働くため）
  static Future<void> _backfillErRows(Database db, int oldVersion) async {
    // 通知: 通知イベントは種類と同じ値
    if (oldVersion >= 17) {
      await db.execute(
        'UPDATE notifications SET event_id = kind '
        'WHERE event_id IS NULL AND kind IN (SELECT event_id FROM notification_events)',
      );
    }
    // 科目: 学科名が学科と一致するものは、学科IDを入れる
    if (oldVersion >= 25) {
      await db.execute(
        'UPDATE subjects SET course_id = '
        '(SELECT course_id FROM courses WHERE courses.name = subjects.department LIMIT 1) '
        "WHERE course_id IS NULL AND department <> ''",
      );
    }
    // 教員: users.role に対応するロール付与（全体・現在有効）
    await db.execute('''
INSERT INTO teacher_role_grants (teacher_user_id, role_id, start_date)
SELECT t.user_id, u.role, substr(u.created_at, 1, 10)
FROM teachers t JOIN users u ON u.user_id = t.user_id
WHERE u.role LIKE 'teacher%' ''');
    // 学生: 学籍・学籍履歴（入学）・在学の状態履歴
    await db.execute('''
INSERT INTO student_registrations (user_id, entered_on)
SELECT s.user_id, substr(u.created_at, 1, 10)
FROM students s JOIN users u ON u.user_id = s.user_id''');
    await db.execute('''
INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id)
SELECT u.created_at, substr(u.created_at, 1, 10), 'enrolled', s.user_id
FROM students s JOIN users u ON u.user_id = s.user_id''');
    await db.execute('''
INSERT INTO student_status_history (user_id, status, start_date, event_id)
SELECT s.user_id, 'enrolled', substr(u.created_at, 1, 10), 'enrolled'
FROM students s JOIN users u ON u.user_id = s.user_id''');
    // 所属: クラスのメンバーになっている学生
    await db.execute('''
INSERT OR IGNORE INTO class_affiliations (user_id, class_id, start_date)
SELECT m.user_id, m.class_id, substr(m.added_at, 1, 10)
FROM class_members m JOIN students s ON s.user_id = m.user_id''');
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
    await _seedMasters(db);
  }
}
