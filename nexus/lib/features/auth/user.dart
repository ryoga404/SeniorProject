const int kMaxAdminUsers = 3;

/// ユーザーの役割（ロール）。アカウントレベル表（Obsidian「アカウントレベル」）の
/// 「利用可能」の行に対応する。
///
/// 教員は職種ごとに分かれ、[level] の大きいほど上位:
/// 管理者(1000) > 教員（上位）(490) > 教員（通常）(460) > 教員（就職）(430)
/// > 教員（事務）(400) > 教員（広報）(370) > 学生(200)。
///
/// ユーザーを作れる役割は決まっている:
/// - 管理者: 管理者（最大 [kMaxAdminUsers] 人）、教員（すべての職種）と学生
/// - 教員（上位）: 教員（通常）・教員（就職）・教員（事務）・教員（広報）。学生は作れない
/// - 教員（通常）: 学生だけ
/// - 教員（就職・事務・広報）: 誰も作れない
/// - 学生: 作れない
///
/// 利用停止・退職・卒業などのアカウント状態は、まだ持たない（役割とは別に扱う）。

enum UserRole {
  admin(dbValue: 'admin', label: '管理者', level: 1000),
  seniorTeacher(
    dbValue: 'teacher_senior',
    label: '教員（上位）',
    level: 490,
    line: TeacherLine.main,
  ),

  /// 通常の教員。以前の「教員」（DB の値 `teacher`）は、この役割として扱う
  teacher(
    dbValue: 'teacher',
    label: '教員（通常）',
    level: 460,
    line: TeacherLine.main,
  ),
  careerTeacher(
    dbValue: 'teacher_career',
    label: '教員（就職）',
    level: 430,
    line: TeacherLine.career,
  ),
  clerkTeacher(
    dbValue: 'teacher_clerk',
    label: '教員（事務）',
    level: 400,
    line: TeacherLine.clerk,
  ),
  publicityTeacher(
    dbValue: 'teacher_publicity',
    label: '教員（広報）',
    level: 370,
    line: TeacherLine.publicity,
  ),
  student(dbValue: 'student', label: '学生', level: 200);

  const UserRole({
    required this.dbValue,
    required this.label,
    required this.level,
    this.line,
  });

  /// DB（users.role など）に保存する値
  final String dbValue;

  /// 画面に出す名前
  final String label;

  /// 権限の強さ（大きいほど強い）。アカウントレベル表の値
  final int level;

  /// 教員の系統。管理者・学生は null
  final TeacherLine? line;

  /// 教員の役割。上位から順に並ぶ
  static const List<UserRole> teacherRoles = [
    seniorTeacher,
    teacher,
    careerTeacher,
    clerkTeacher,
    publicityTeacher,
  ];

  bool get isAdmin => this == UserRole.admin;

  bool get isStudent => this == UserRole.student;

  /// 教員（職種を問わない）
  bool get isTeacher => teacherRoles.contains(this);

  /// 学生以外（管理者・教員）。申請の承認や出席・成績の入力などができる側
  bool get isStaff => !isStudent;

  /// この役割のユーザーがパスワードを持つか。
  ///
  /// 管理者・教員は持つ（ログインには使わず、アカウント情報の変更など重要な操作の前の本人確認に使う）。
  /// 学生は持たず、メールアドレスだけで使う（作成時にパスワードを入力しない）。
  bool get usesPassword => !isStudent;

  /// この役割のユーザーが、[target] の役割のユーザーを作れるか
  bool canCreate(UserRole target) => creatableRoles.contains(target);

  /// この役割が、[current] のユーザーを [target] へ変更できるか。
  /// 学生は学生ロール固定とし、変更元・変更先の両方が自分より下位の場合だけ許可する。
  bool canChangeRole(UserRole current, UserRole target) =>
      !current.isStudent &&
      !target.isStudent &&
      level > current.level &&
      level > target.level;

  /// この役割が作れる役割。教員の職種は上位から順、最後に学生。
  ///
/// - 管理者: 管理者（全体で最大3人）、教員すべてと学生
  /// - 教員（上位）: 教員（通常）・教員（就職）・教員（事務）・教員（広報）
  /// - 教員（通常）: 学生だけ
  /// - 教員（就職・事務・広報）・学生: なし
  List<UserRole> get creatableRoles {
    switch (this) {
      case UserRole.admin:
        return const [...teacherRoles, UserRole.student, UserRole.admin];
      case UserRole.seniorTeacher:
        return const [teacher, careerTeacher, clerkTeacher, publicityTeacher];
      case UserRole.teacher:
        return const [UserRole.student];
      case UserRole.careerTeacher:
      case UserRole.clerkTeacher:
      case UserRole.publicityTeacher:
      case UserRole.student:
        return const [];
    }
  }

  /// DBの値から役割を得る。未知の値なら [ArgumentError]
  static UserRole fromDbValue(String value) {
    for (final role in UserRole.values) {
      if (role.dbValue == value) return role;
    }
    throw ArgumentError.value(value, 'value', '未知のロールです');
  }
}

/// 教員の系統。同じ系統の中でだけ、上下関係でユーザーを作れる。
///
/// 上位・通常は [main]（全系統の下位を作れる）。就職・事務・広報はそれぞれ別系統で、
/// 互いのアカウントを作れない。
enum TeacherLine { main, career, clerk, publicity }

/// ログインしているユーザー（パスワードなどの秘密は含まない）
class AppUser {
  const AppUser({
    required this.id,
    required this.email,
    required this.role,
    required this.displayName,
    this.number,
    this.institutionCode,
    this.institutionName,
    this.enrollmentStatus,
  });

  /// 固有識別子（users.user_id）
  final String id;

  final String email;

  final UserRole role;

  /// 画面に出す名前。学生・教員は「姓 名」、管理者は登録した表示名
  final String displayName;

  /// 学籍番号（学生）／教員番号（教員）。管理者は null
  final String? number;

  /// 所属する教育機関コード（DB の users.institution_code）
  final String? institutionCode;

  /// 所属する教育機関名（DB の institutions.name）
  final String? institutionName;

  /// 学生の在籍状態（enrolled / on_leave / graduated / withdrawn）。学生以外は null
  final String? enrollmentStatus;

  /// 休学中かどうか
  bool get isOnLeave => enrollmentStatus == 'on_leave';

  /// 退学済みかどうか
  bool get isWithdrawn => enrollmentStatus == 'withdrawn';

  /// 休学・退学などの補助表示ラベル（在籍中または不明時は null）
  String? get enrollmentStatusLabel => switch (enrollmentStatus) {
    'on_leave' => '休学中',
    'withdrawn' => '退学',
    'graduated' => '卒業',
    _ => null,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppUser &&
            other.id == id &&
            other.email == email &&
            other.role == role &&
            other.displayName == displayName &&
            other.number == number &&
            other.institutionCode == institutionCode &&
            other.institutionName == institutionName &&
            other.enrollmentStatus == enrollmentStatus;
  }

  @override
  int get hashCode => Object.hash(
    id,
    email,
    role,
    displayName,
    number,
    institutionCode,
    institutionName,
    enrollmentStatus,
  );

  @override
  String toString() => 'AppUser(id: $id, role: ${role.dbValue}, email: $email)';
}

/// ユーザー画面に出す、本人の個人情報。
///
/// 学生・教員は個人情報マスタ（student_masters / teacher_masters）の内容、管理者は表示名と基本情報を持つ。
class UserProfile {
  const UserProfile({
    required this.user,
    this.lastName = '',
    this.firstName = '',
    this.lastNameKana = '',
    this.firstNameKana = '',
    this.gender = '',
    this.address = '',
    this.birthDate = '',
    this.phone1 = '',
    this.phone2 = '',
    this.courseIds = const [],
    this.emails = const [],
  });

  final AppUser user;
  final String lastName;
  final String firstName;
  final String lastNameKana;
  final String firstNameKana;

  /// 未回答は空文字
  final String gender;
  final String address;

  /// 生年月日。年4桁・月2桁・日2桁の8桁（例: 20050401）。未登録は空文字
  final String birthDate;
  final String phone1;
  final String phone2;

  /// 所属学科のID（学生のみ。登録順で、先頭が主となる学科）。学生以外・未登録は空
  final List<String> courseIds;

  /// 登録しているメールアドレス（ログイン用・メールアドレス・メールアドレス２・予備）
  final List<UserEmail> emails;

  /// 氏名（「姓 名」）。管理者は [AppUser.displayName] を返す。
  String get fullName => lastName.isEmpty && firstName.isEmpty
      ? user.displayName
      : '$lastName $firstName';

  /// ふりがな（「せい めい」）。未登録は空文字
  String get fullNameKana => lastNameKana.isEmpty && firstNameKana.isEmpty
      ? ''
      : '$lastNameKana $firstNameKana';

  /// 生年月日の表示（例: 2005年4月1日）。未登録・形式不正なら空文字
  String get birthDateLabel {
    if (!RegExp(r'^[0-9]{8}$').hasMatch(birthDate)) return '';
    final year = int.parse(birthDate.substring(0, 4));
    final month = int.parse(birthDate.substring(4, 6));
    final day = int.parse(birthDate.substring(6, 8));
    return '$year年$month月$day日';
  }
}

/// ユーザーが登録しているメールアドレスの種類。
///
/// 学生・教員は「メールアドレス（school1）・メールアドレス２・予備メールアドレス（contact）」のうち入力したもの、
/// 管理者は「ログイン用」の1つ。どれでもログインの入口になり、認証コードの送り先にも選べる。
///
/// 画面での呼び名だけを変えていて、DB（user_emails.kind）の値は以前のまま
/// （school1 = 以前の「学校配布①」、contact = 以前の「連絡用」）。
enum EmailKind {
  login(dbValue: 'login', label: 'ログイン用'),
  school1(dbValue: 'school1', label: 'メールアドレス'),
  school2(dbValue: 'school2', label: 'メールアドレス２'),
  contact(dbValue: 'contact', label: '予備メールアドレス');

  const EmailKind({required this.dbValue, required this.label});

  /// DB（user_emails.kind）に保存する値
  final String dbValue;

  /// 画面に出す名前
  final String label;

  /// DBの値から種類を得る。未知の値なら [ArgumentError]
  static EmailKind fromDbValue(String value) {
    for (final kind in EmailKind.values) {
      if (kind.dbValue == value) return kind;
    }
    throw ArgumentError.value(value, 'value', '未知のメール種別です');
  }
}

/// ユーザーが登録しているメールアドレスと、その種類
class UserEmail {
  const UserEmail(this.kind, this.address);

  final EmailKind kind;
  final String address;
}

/// ログイン画面に出す、認証コードの送信先の候補。
///
/// アドレスは伏せ字で渡す（ログイン前の人に、登録済みのアドレスをそのまま見せない）。
class LoginDestination {
  const LoginDestination({
    required this.kind,
    required this.masked,
    required this.matchesInput,
  });

  final EmailKind kind;

  /// 伏せ字にしたアドレス（例: ta***@example.com）
  final String masked;

  /// ログイン画面で入力されたアドレスそのものか（初期選択に使う）
  final bool matchesInput;
}

/// メールアドレスの一部を伏せる。ローカル部は先頭2文字だけ見せ、ドメインはそのまま出す。
String maskEmail(String email) {
  final value = email.trim();
  final at = value.lastIndexOf('@');
  if (at <= 0) return '***';
  final local = value.substring(0, at);
  final visible = local.length <= 2 ? 1 : 2;
  return '${local.substring(0, visible)}***${value.substring(at)}';
}
