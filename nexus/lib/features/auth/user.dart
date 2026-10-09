/// ユーザーの役割（ロール）。
///
/// ユーザーを作れる役割は決まっている:
/// 管理者 → 教員だけ、教員 → 学生だけ、学生 → 作れない。
enum UserRole {
  admin(dbValue: 'admin', label: '管理者', level: 3),
  teacher(dbValue: 'teacher', label: '教員', level: 2),
  student(dbValue: 'student', label: '学生', level: 1);

  const UserRole({
    required this.dbValue,
    required this.label,
    required this.level,
  });

  /// DB（users.role）に保存する値
  final String dbValue;

  /// 画面に出す名前
  final String label;

  /// 権限の強さ（大きいほど強い）
  final int level;

  /// この役割のユーザーがパスワードを持つか。
  ///
  /// 管理者・教員は持つ（ログインには使わず、アカウント情報の変更など重要な操作の前の本人確認に使う）。
  /// 学生は持たず、メールアドレスだけで使う（作成時にパスワードを入力しない）。
  bool get usesPassword => this != UserRole.student;

  /// この役割のユーザーが、[target] の役割のユーザーを作れるか
  bool canCreate(UserRole target) => creatableRoles.contains(target);

  /// この役割のユーザーが作れる役割。管理者は教員・学生、教員は学生だけ
  List<UserRole> get creatableRoles {
    switch (this) {
      case UserRole.admin:
        return const [UserRole.teacher, UserRole.student];
      case UserRole.teacher:
        return const [UserRole.student];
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
