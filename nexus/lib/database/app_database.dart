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
  static const int version = 9;
  static const String fileName = 'nexus.db';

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
    '''
CREATE TABLE users (
  user_id       TEXT PRIMARY KEY,
  email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  role          TEXT NOT NULL CHECK (role IN ('admin', 'teacher', 'student')),
  created_at    TEXT NOT NULL
)''',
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

  /// クラスルームのテーブル・索引（version 4 で追加、version 5 でタイトル列を追加。
  /// 新規作成と 3 → 5 の移行で共用）
  static const List<String> _roomSchema = [
    '''
CREATE TABLE class_posts (
  post_id    INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id   TEXT NOT NULL REFERENCES classes (class_id),
  author     TEXT NOT NULL,
  title      TEXT NOT NULL DEFAULT '',
  body       TEXT NOT NULL,
  created_at TEXT NOT NULL
)''',
    'CREATE INDEX idx_class_posts_class ON class_posts (class_id, created_at)',
    '''
CREATE TABLE class_files (
  file_id     INTEGER PRIMARY KEY AUTOINCREMENT,
  class_id    TEXT NOT NULL REFERENCES classes (class_id),
  name        TEXT NOT NULL,
  size        INTEGER NOT NULL CHECK (size >= 0),
  uploader    TEXT NOT NULL,
  uploaded_at TEXT NOT NULL
)''',
    'CREATE INDEX idx_class_files_class ON class_files (class_id, uploaded_at)',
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
    ..._roomSchema,
    ..._userSchema,
    ..._applicationSchema,
  ];

  /// テーブルを作り直すときに消す順番（外部キーの子 → 親）
  static const List<String> _tablesToDrop = [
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
    'class_files',
    'class_posts',
    'timetable_entries',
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
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onDowngrade: _onDowngrade,
      ),
    );
  }

  /// 外部キー制約（クラスの学科ID → 学科、時間割のクラスID → クラス）を有効にする。SQLiteは既定で無効。
  static Future<void> _onConfigure(Database db) =>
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
  }

  /// 古いビルドに戻した場合も、列構成が合わないので作り直す。
  static Future<void> _onDowngrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) => _reset(db);

  static Future<void> _reset(Database db) async {
    for (final table in _tablesToDrop) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
    for (final statement in schema) {
      await db.execute(statement);
    }
  }
}
