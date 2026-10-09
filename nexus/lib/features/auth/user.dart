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
