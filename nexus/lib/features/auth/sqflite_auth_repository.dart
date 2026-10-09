import 'package:sqflite/sqflite.dart';

import '../../util/HashingPassword.dart';
import 'auth_repository.dart';
import 'otp.dart';
import 'user.dart';

/// 端末内のSQLite（sqflite）に保存する実装。
///
/// 保存先のテーブルは AppDatabase の users と、学生（student_masters / students）・
/// 教員（teacher_masters / teachers）、メールアドレス（user_emails）、
/// 認証コード（one_time_passwords）。ユーザーの作成は1つのトランザクションで行い、
/// 途中で失敗したら users だけが残ることはない。
class SqfliteAuthRepository implements AuthRepository {
  SqfliteAuthRepository(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  @override
  Future<bool> hasUsers() async {
    final rows = await _db.query('users', columns: ['user_id'], limit: 1);
    return rows.isNotEmpty;
  }

  @override
  Future<AppUser> createInitialAdmin({
    required String email,
    required String password,
  }) {
    return _create(
      NewUser(role: UserRole.admin, email: email, password: password),
      initialSetup: true,
    );
  }

  @override
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  }) {
    if (!creatorRole.canCreate(user.role)) {
      throw UserPermissionDeniedException(creatorRole, user.role);
    }
    return _create(user);
  }

  Future<AppUser> _create(NewUser input, {bool initialSetup = false}) async {
    validateNewUser(input);
    final emails = input.emails;
    final primaryEmail = emails.first.address;
    final number = input.number.trim();
    final lastName = input.lastName.trim();
    final firstName = input.firstName.trim();
    final id = newUserId();
    final passwordHash = passwordHashFor(input);

    await _db.transaction((txn) async {
      if (initialSetup) {
        final any = await txn.query('users', columns: ['user_id'], limit: 1);
        if (any.isNotEmpty) throw const InitialSetupAlreadyDoneException();
      }

      // user_emails.email は COLLATE NOCASE なので、大文字小文字の違いも重複になる
      for (final e in emails) {
        final same = await txn.query(
          'user_emails',
          columns: ['user_id'],
          where: 'email = ?',
          whereArgs: [e.address],
          limit: 1,
        );
        if (same.isNotEmpty) throw DuplicateEmailException(e.address);
      }

      if (input.role == UserRole.student || input.role == UserRole.teacher) {
        final isStudent = input.role == UserRole.student;
        final sameNumber = await txn.query(
          isStudent ? 'students' : 'teachers',
          columns: ['user_id'],
          where: isStudent ? 'student_number = ?' : 'teacher_number = ?',
          whereArgs: [number],
          limit: 1,
        );
        if (sameNumber.isNotEmpty) throw DuplicateUserNumberException(number);
      }

      await txn.insert('users', {
        'user_id': id,
        'email': primaryEmail,
        'password_hash': passwordHash,
        'role': input.role.dbValue,
        'created_at': _now().toIso8601String(),
      });

      for (final e in emails) {
        await txn.insert('user_emails', {
          'email': e.address,
          'user_id': id,
          'kind': e.kind.dbValue,
        });
      }

      switch (input.role) {
        case UserRole.admin:
          break;
        case UserRole.student:
          await txn.insert('student_masters', {
            'user_id': id,
            ..._masterColumns(input, isStudent: true),
          });
          await txn.insert('students', {
            'user_id': id,
            'last_name': lastName,
            'first_name': firstName,
            'student_number': number,
          });
          break;
        case UserRole.teacher:
          await txn.insert('teacher_masters', {
            'user_id': id,
            ..._masterColumns(input, isStudent: false),
          });
          await txn.insert('teachers', {
            'user_id': id,
            'last_name': lastName,
            'first_name': firstName,
            'teacher_number': number,
          });
      }
    });

    return AppUser(
      id: id,
      email: primaryEmail,
      role: input.role,
      displayName: input.role == UserRole.admin
          ? primaryEmail
          : '$lastName $firstName',
      number: input.role == UserRole.admin ? null : number,
    );
  }

  /// 登録されているどのメールアドレスからでも、そのユーザーの users の1行を引く
  Future<Map<String, Object?>?> _userByEmail(
    DatabaseExecutor db,
    String email,
  ) async {
    final rows = await db.rawQuery(
      '''
SELECT u.*
FROM user_emails e
JOIN users u ON u.user_id = e.user_id
WHERE e.email = ?
LIMIT 1''',
      [email.trim()],
    );
    return rows.isEmpty ? null : rows.first;
  }

  @override
  Future<List<LoginDestination>> loginDestinations(String email) async {
    final typed = email.trim();
    final user = await _userByEmail(_db, typed);
    if (user == null) throw const InvalidCredentialsException();
    final rows = await _db.query(
      'user_emails',
      where: 'user_id = ?',
      whereArgs: [user['user_id']],
      orderBy: 'rowid',
    );
    return [
      for (final row in rows)
        LoginDestination(
          kind: EmailKind.fromDbValue(row['kind']! as String),
          masked: maskEmail(row['email']! as String),
          matchesInput:
              (row['email']! as String).toLowerCase() == typed.toLowerCase(),
        ),
    ];
  }

  @override
  Future<AppUser> loginWithEmail(String email) async {
    final user = await _userByEmail(_db, email);
    if (user == null) throw const InvalidCredentialsException();
    return _loadUser(user);
  }

  @override
  Future<IssuedCode?> issueLoginCode({
    required String email,
    required EmailKind kind,
  }) async {
    final user = await _userByEmail(_db, email);
    if (user == null) return null;
    final userId = user['user_id']! as String;

    return _db.transaction<IssuedCode?>((txn) async {
      final target = await txn.query(
        'user_emails',
        columns: ['email'],
        where: 'user_id = ? AND kind = ?',
        whereArgs: [userId, kind.dbValue],
        limit: 1,
      );
      if (target.isEmpty) {
        throw const InvalidUserInputException('選んだ送信先は登録されていません');
      }

      final now = _now();
      // 未使用のコードが残っているときだけ、再送の間隔を空けさせる
      final pending = await txn.query(
        'one_time_passwords',
        columns: ['issued_at'],
        where: 'user_id = ? AND is_used = 0',
        whereArgs: [userId],
        orderBy: 'otp_id DESC',
        limit: 1,
      );
      if (pending.isNotEmpty) {
        final wait = DateTime.parse(pending.first['issued_at']! as String)
            .add(kOtpResendInterval)
            .difference(now);
        if (wait > Duration.zero) throw OtpTooSoonException(wait.inSeconds + 1);
      }

      // 古い未使用のコードは使えなくする
      await txn.update(
        'one_time_passwords',
        {'is_used': 1},
        where: 'user_id = ? AND is_used = 0',
        whereArgs: [userId],
      );

      final code = generateOtpCode();
      await txn.insert('one_time_passwords', {
        // コードはパスワードと同じくハッシュで保存する（DBを見ても分からない）
        'password': HashingPassword.hashForStorage(code),
        'issued_at': now.toIso8601String(),
        'expires_at': now.add(kOtpLifetime).toIso8601String(),
        'is_used': 0,
        'attempts': 0,
        'user_id': userId,
      });
      return IssuedCode(code: code, to: target.first['email']! as String);
    });
  }

  @override
  Future<void> discardLoginCode(String email) async {
    final user = await _userByEmail(_db, email);
    if (user == null) return;
    await _db.update(
      'one_time_passwords',
      {'is_used': 1},
      where: 'user_id = ? AND is_used = 0',
      whereArgs: [user['user_id']],
    );
  }

  @override
  Future<AppUser> verifyLoginCode({
    required String email,
    required String code,
  }) async {
    final user = await _userByEmail(_db, email);
    if (user == null) throw const InvalidLoginCodeException();
    final userId = user['user_id']! as String;

    // 例外を投げるとトランザクションが巻き戻って「間違い回数」が残らないので、
    // 結果だけ返して、例外はトランザクションの外で投げる
    final ok = await _db.transaction<bool>((txn) async {
      final rows = await txn.query(
        'one_time_passwords',
        where: 'user_id = ? AND is_used = 0',
        whereArgs: [userId],
        orderBy: 'otp_id DESC',
        limit: 1,
      );
      if (rows.isEmpty) return false;

      final row = rows.first;
      final otpId = row['otp_id']! as int;
      final now = _now();

      if (now.isAfter(DateTime.parse(row['expires_at']! as String))) {
        await txn.update(
          'one_time_passwords',
          {'is_used': 1},
          where: 'otp_id = ?',
          whereArgs: [otpId],
        );
        return false;
      }

      if (HashingPassword.verify(code.trim(), row['password']! as String)) {
        await txn.update(
          'one_time_passwords',
          {'is_used': 1, 'used_at': now.toIso8601String()},
          where: 'otp_id = ?',
          whereArgs: [otpId],
        );
        return true;
      }

      final attempts = (row['attempts']! as int) + 1;
      await txn.update(
        'one_time_passwords',
        {'attempts': attempts, if (attempts >= kOtpMaxAttempts) 'is_used': 1},
        where: 'otp_id = ?',
        whereArgs: [otpId],
      );
      return false;
    });

    if (!ok) throw const InvalidLoginCodeException();
    return _loadUser(user);
  }

  @override
  Future<bool> confirmPassword({
    required String userId,
    required String password,
  }) async {
    final rows = await _db.query(
      'users',
      columns: ['password_hash'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return HashingPassword.verify(
      password,
      rows.first['password_hash']! as String,
    );
  }

  @override
  Future<List<AppUser>> students() async {
    final rows = await _db.rawQuery('''
SELECT u.user_id, u.email, s.last_name, s.first_name, s.student_number
FROM students s
JOIN users u ON u.user_id = s.user_id
ORDER BY s.student_number''');
    return [
      for (final row in rows)
        AppUser(
          id: row['user_id']! as String,
          email: row['email']! as String,
          role: UserRole.student,
          displayName: '${row['last_name']} ${row['first_name']}',
          number: row['student_number']! as String,
        ),
    ];
  }

  /// 個人情報マスタ（student_masters / teacher_masters）に入れる列。
  ///
  /// ふりがなはひらがなにそろえ、電話番号はハイフンを除く。生年月日は8桁（例: 20050401）のまま保存する。
  /// 学校配布メールアドレス②は学生のマスタにしか列が無いので、教員では使わない。
  /// ログインに使うメールアドレスは、別に user_emails にも入れる（ログインの入口を1か所で引くため）。
  Map<String, Object?> _masterColumns(
    NewUser input, {
    required bool isStudent,
  }) {
    return {
      'last_name': input.lastName.trim(),
      'first_name': input.firstName.trim(),
      'last_name_kana': normalizeKana(input.lastNameKana),
      'first_name_kana': normalizeKana(input.firstNameKana),
      'gender': input.gender,
      'address': input.address.trim(),
      'birth_date': input.birthDate.trim(),
      'school_email1': input.schoolEmail1.trim(),
      if (isStudent) 'school_email2': input.schoolEmail2.trim(),
      'phone1': normalizePhone(input.phone1),
      'phone2': normalizePhone(input.phone2),
      'contact_email': input.contactEmail.trim(),
    };
  }

  /// users の1行から、役割に応じた個人情報を読んで [AppUser] にする
  Future<AppUser> _loadUser(Map<String, Object?> row) async {
    final id = row['user_id']! as String;
    final email = row['email']! as String;
    final role = UserRole.fromDbValue(row['role']! as String);

    switch (role) {
      case UserRole.admin:
        return AppUser(id: id, email: email, role: role, displayName: email);
      case UserRole.student:
        final rows = await _db.query(
          'students',
          where: 'user_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) throw const InvalidCredentialsException();
        return AppUser(
          id: id,
          email: email,
          role: role,
          displayName: '${rows.first['last_name']} ${rows.first['first_name']}',
          number: rows.first['student_number']! as String,
        );
      case UserRole.teacher:
        final rows = await _db.query(
          'teachers',
          where: 'user_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) throw const InvalidCredentialsException();
        return AppUser(
          id: id,
          email: email,
          role: role,
          displayName: '${rows.first['last_name']} ${rows.first['first_name']}',
          number: rows.first['teacher_number']! as String,
        );
    }
  }
}
