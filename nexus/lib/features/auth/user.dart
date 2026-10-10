/// ユーザーの役割（ロール）。アカウントレベル表（Obsidian「アカウントレベル」）の
/// 「利用可能」の行に対応する。
///
/// 教員は職種ごとに分かれ、[level] の大きいほど上位:
/// 管理者(1000) > 教員（上位）(490) > 教員（通常）(460) > 教員（就職）(430)
/// > 教員（事務）(400) > 教員（広報）(370) > 学生(200)。
///
/// ユーザーを作れる役割は決まっている:
/// - 管理者: 教員（すべての職種）と学生
/// - 教員（上位・通常）: 自分より下位の教員（就職・事務・広報を含む）と学生
/// - 教員（就職・事務・広報）: 誰も作れない（学生も作れない）。就職・事務・広報は互いに別系統（[TeacherLine]）で、
///   たとえ [level] が低くても、他の系統の教員は作れない（就職の教員が事務の教員を作れない、など）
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

  /// この役割のユーザーが作れる役割。教員の職種は上位から順、最後に学生。
  ///
  /// - 管理者: 教員すべてと学生
  /// - 教員（上位・通常）: 自分より [level] が低い教員（どの系統でも）と学生
  /// - 教員（就職・事務・広報）: なし。自分と同じ系統に下位の役割がなく、学生も作れない
  /// - 学生: なし
  List<UserRole> get creatableRoles {
    if (isStudent) return const [];
    return [
      for (final role in teacherRoles)
        if (_canCreateTeacher(role)) role,
      if (_canCreateStudent) UserRole.student,
    ];
  }

  /// 学生を作れるか。管理者と、上位・通常の教員だけ（就職・事務・広報は不可）
  bool get _canCreateStudent => isAdmin || line == TeacherLine.main;

  /// この役割が、教員の役割 [target] を作れるか（学生は [creatableRoles] で別に足す）
  bool _canCreateTeacher(UserRole target) {
    if (isAdmin) return true;
    if (target.level >= level) return false;
    // 上位・通常の教員は全系統の下位を作れる。就職・事務・広報は自分の系統の下位だけ
    return line == TeacherLine.main || line == target.line;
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
  });

  /// 固有識別子（users.user_id）
  final String id;

  final String email;

  final UserRole role;

  /// 画面に出す名前。学生・教員は「姓 名」、管理者はメールアドレス
  final String displayName;

  /// 学籍番号（学生）／教員番号（教員）。管理者は null
  final String? number;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppUser &&
            other.id == id &&
            other.email == email &&
            other.role == role &&
            other.displayName == displayName &&
            other.number == number;
  }

  @override
  int get hashCode => Object.hash(id, email, role, displayName, number);

  @override
  String toString() => 'AppUser(id: $id, role: ${role.dbValue}, email: $email)';
}

/// ユーザー画面に出す、本人の個人情報。
///
/// 学生・教員は個人情報マスタ（student_masters / teacher_masters）の内容、管理者は個人情報を持たないので
/// メールアドレスだけ（氏名などは空）。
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

  /// 登録しているメールアドレス（ログイン用・学校配布①②・連絡用）
  final List<UserEmail> emails;

  /// 氏名（「姓 名」）。管理者は空ではなく [AppUser.displayName]（メールアドレス）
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
/// 学生・教員は「学校配布①②・連絡用」のうち入力したもの、管理者は「ログイン用」の1つ。
/// どれでもログインの入口になり、認証コードの送り先にも選べる。
enum EmailKind {
  login(dbValue: 'login', label: 'ログイン用'),
  school1(dbValue: 'school1', label: '学校配布①'),
  school2(dbValue: 'school2', label: '学校配布②'),
  contact(dbValue: 'contact', label: '連絡用');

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
