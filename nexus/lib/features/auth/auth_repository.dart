import 'dart:math';

import '../../util/HashingPassword.dart';
import 'user.dart';

/// パスワードの最小文字数
const int kMinPasswordLength = 8;

/// 名前・番号などの最大文字数
const int kMaxNameLength = 50;
const int kMaxNumberLength = 20;

/// 認証・ユーザー作成で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// メールアドレスかパスワードが違う（どちらが違うかは教えない）
class InvalidCredentialsException extends AuthException {
  const InvalidCredentialsException()
      : super('メールアドレスまたはパスワードが違います');
}

/// 入力内容が正しくない（空・形式違い・短すぎるなど）
class InvalidUserInputException extends AuthException {
  const InvalidUserInputException(super.message);
}

/// 同じメールアドレスのユーザーが既にいる
class DuplicateEmailException extends AuthException {
  const DuplicateEmailException(String email)
      : super('メールアドレス「$email」は既に登録されています');
}

/// 同じ学籍番号・教員番号のユーザーが既にいる
class DuplicateUserNumberException extends AuthException {
  const DuplicateUserNumberException(String number)
      : super('番号「$number」は既に登録されています');
}

/// 自分と同じか上の役割のユーザーは作れない
class UserPermissionDeniedException extends AuthException {
  UserPermissionDeniedException(UserRole creator, UserRole target)
      : super('${creator.label}は${target.label}を作成できません');
}

/// 初期管理者は、ユーザーが1人もいないときだけ作れる
class InitialSetupAlreadyDoneException extends AuthException {
  const InitialSetupAlreadyDoneException()
      : super('初期設定はすでに完了しています');
}

/// 新しく作るユーザーの入力内容
class NewUser {
  const NewUser({
    required this.role,
    required this.email,
    required this.password,
    this.lastName = '',
    this.firstName = '',
    this.lastNameKana = '',
    this.firstNameKana = '',
    this.number = '',
  });

  final UserRole role;
  final String email;
  final String password;

  /// 姓・名（学生・教員は必須。管理者は使わない）
  final String lastName;
  final String firstName;

  /// フリガナ（任意）
  final String lastNameKana;
  final String firstNameKana;

  /// 学籍番号（学生）／教員番号（教員）。管理者は使わない
  final String number;
}

final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// メールアドレスの入力チェック。問題があれば [InvalidUserInputException]
void validateEmail(String email) {
  final value = email.trim();
  if (value.isEmpty) {
    throw const InvalidUserInputException('メールアドレスを入力してください');
  }
  if (!_emailPattern.hasMatch(value)) {
    throw const InvalidUserInputException('メールアドレスの形式が正しくありません');
  }
}

/// パスワードの入力チェック。問題があれば [InvalidUserInputException]
void validatePassword(String password) {
  if (password.length < kMinPasswordLength) {
    throw const InvalidUserInputException(
      'パスワードは$kMinPasswordLength文字以上で入力してください',
    );
  }
}

/// ユーザー作成の入力チェック。問題があれば [InvalidUserInputException]
void validateNewUser(NewUser user) {
  validateEmail(user.email);
  validatePassword(user.password);
  if (user.role == UserRole.admin) return;

  _requireText(user.lastName, '姓', kMaxNameLength);
  _requireText(user.firstName, '名', kMaxNameLength);
  _requireText(user.number, user.role == UserRole.student ? '学籍番号' : '教員番号',
      kMaxNumberLength);
  if (user.lastNameKana.trim().length > kMaxNameLength ||
      user.firstNameKana.trim().length > kMaxNameLength) {
    throw const InvalidUserInputException(
      'フリガナは$kMaxNameLength文字以内で入力してください',
    );
  }
}

void _requireText(String value, String label, int max) {
  if (value.trim().isEmpty) {
    throw InvalidUserInputException('$labelを入力してください');
  }
  if (value.trim().length > max) {
    throw InvalidUserInputException('$labelは$max文字以内で入力してください');
  }
}

/// 固有識別子を新しく作る
String newUserId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final random = Random.secure().nextInt(1 << 32).toRadixString(36);
  return 'U$time$random';
}

/// ユーザーの保存先と認証。
///
/// 通常は [SqfliteAuthRepository]（端末内のSQLite）を使い、
/// テストではメモリ上の [InMemoryAuthRepository] を使う。
abstract class AuthRepository {
  /// ユーザーが1人でもいるか。いなければ初期管理者の作成から始める
  Future<bool> hasUsers();

  /// 初期管理者を作る。ユーザーがいるときは [InitialSetupAlreadyDoneException]
  Future<AppUser> createInitialAdmin({
    required String email,
    required String password,
  });

  /// ユーザーを作る。作る人の役割 [creatorRole] が、作る役割より上でなければ
  /// [UserPermissionDeniedException]。入力が正しくなければ [InvalidUserInputException]、
  /// メールや番号が重複していれば [DuplicateEmailException] / [DuplicateUserNumberException]
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  });

  /// ログインする。違えば [InvalidCredentialsException]
  Future<AppUser> login({required String email, required String password});

  /// 登録済みの学生を、学籍番号順で返す
  Future<List<AppUser>> students();
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemoryAuthRepository implements AuthRepository {
  final Map<String, _StoredUser> _users = {};

  @override
  Future<bool> hasUsers() async => _users.isNotEmpty;

  @override
  Future<AppUser> createInitialAdmin({
    required String email,
    required String password,
  }) async {
    if (_users.isNotEmpty) throw const InitialSetupAlreadyDoneException();
    return _add(NewUser(role: UserRole.admin, email: email, password: password));
  }

  @override
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  }) async {
    if (!creatorRole.canCreate(user.role)) {
      throw UserPermissionDeniedException(creatorRole, user.role);
    }
    return _add(user);
  }

  AppUser _add(NewUser input) {
    validateNewUser(input);
    final email = input.email.trim();
    final number = input.number.trim();
    if (_users.values.any((u) => u.user.email.toLowerCase() == email.toLowerCase())) {
      throw DuplicateEmailException(email);
    }
    if (input.role != UserRole.admin &&
        _users.values.any(
          (u) => u.user.role == input.role && u.user.number == number,
        )) {
      throw DuplicateUserNumberException(number);
    }
    final user = AppUser(
      id: newUserId(),
      email: email,
      role: input.role,
      displayName: input.role == UserRole.admin
          ? email
          : '${input.lastName.trim()} ${input.firstName.trim()}',
      number: input.role == UserRole.admin ? null : number,
    );
    _users[user.id] = _StoredUser(
      user,
      HashingPassword.hashForStorage(input.password),
    );
    return user;
  }

  @override
  Future<AppUser> login({
    required String email,
    required String password,
  }) async {
    final target = email.trim().toLowerCase();
    for (final stored in _users.values) {
      if (stored.user.email.toLowerCase() == target) {
        if (HashingPassword.verify(password, stored.passwordHash)) {
          return stored.user;
        }
        break;
      }
    }
    throw const InvalidCredentialsException();
  }

  @override
  Future<List<AppUser>> students() async {
    return _users.values
        .map((u) => u.user)
        .where((u) => u.role == UserRole.student)
        .toList()
      ..sort((a, b) => (a.number ?? '').compareTo(b.number ?? ''));
  }
}

class _StoredUser {
  const _StoredUser(this.user, this.passwordHash);

  final AppUser user;
  final String passwordHash;
}
