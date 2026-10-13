import 'dart:typed_data';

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

  @override
  Future<AppUser> updateUser({
    required String userId,
    required UserRole updaterRole,
    required UpdateUserData data,
  }) async {
    final existingRows = await _db.query(
      'users',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (existingRows.isEmpty) throw const InvalidCredentialsException();

    if (!updaterRole.isAdmin && !updaterRole.canCreate(data.role)) {
      throw UserPermissionDeniedException(updaterRole, data.role);
    }

    validateUpdateUser(data);
    final emails = data.emails;
    final primaryEmail = emails.first.address;
    final number = data.number.trim();
    final lastName = data.lastName.trim();
    final firstName = data.firstName.trim();

    await _db.transaction((txn) async {
      // メールアドレスの重複チェック（自分以外のユーザー）
      for (final e in emails) {
        final same = await txn.query(
          'user_emails',
          columns: ['user_id'],
          where: 'email = ? AND user_id != ?',
          whereArgs: [e.address, userId],
          limit: 1,
        );
        if (same.isNotEmpty) throw DuplicateEmailException(e.address);
      }

      // 番号の重複チェック（自分以外のユーザー）
      if (!data.role.isAdmin) {
        final isStudent = data.role.isStudent;
        final sameNumber = await txn.query(
          isStudent ? 'students' : 'teachers',
          columns: ['user_id'],
          where:
              '${isStudent ? 'student_number' : 'teacher_number'} = ? AND user_id != ?',
          whereArgs: [number, userId],
          limit: 1,
        );
        if (sameNumber.isNotEmpty) throw DuplicateUserNumberException(number);
      }

      // users テーブルの更新
      final userUpdates = <String, Object?>{
        'email': primaryEmail,
        'role': data.role.dbValue,
      };
      if (data.password.isNotEmpty) {
        userUpdates['password_hash'] =
            HashingPassword.hashForStorage(data.password);
      }
      await txn.update(
        'users',
        userUpdates,
        where: 'user_id = ?',
        whereArgs: [userId],
      );

      // user_emails の更新（既存レコードを消して再追加）
      await txn.delete('user_emails', where: 'user_id = ?', whereArgs: [userId]);
      for (final e in emails) {
        await txn.insert('user_emails', {
          'email': e.address,
          'user_id': userId,
          'kind': e.kind.dbValue,
        });
      }

      // 個人情報の更新
      if (data.role.isStudent) {
        await txn.update(
          'student_masters',
          _updateMasterColumns(data, isStudent: true),
          where: 'user_id = ?',
          whereArgs: [userId],
        );
        await txn.update(
          'students',
          {
            'last_name': lastName,
            'first_name': firstName,
            'student_number': number,
          },
          where: 'user_id = ?',
          whereArgs: [userId],
        );
      } else if (data.role.isTeacher) {
        await txn.update(
          'teacher_masters',
          _updateMasterColumns(data, isStudent: false),
          where: 'user_id = ?',
          whereArgs: [userId],
        );
        await txn.update(
          'teachers',
          {
            'last_name': lastName,
            'first_name': firstName,
            'teacher_number': number,
          },
          where: 'user_id = ?',
          whereArgs: [userId],
        );
      }
    });

    return AppUser(
      id: userId,
      email: primaryEmail,
      role: data.role,
      displayName: data.role == UserRole.admin
          ? primaryEmail
          : '$lastName $firstName',
      number: data.role == UserRole.admin ? null : number,
    );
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

      if (!input.role.isAdmin) {
        final isStudent = input.role.isStudent;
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

      if (input.role.isStudent) {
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
      } else if (input.role.isTeacher) {
        // 教員の職種は users.role で持つ（教員用のテーブルは職種を問わず共通）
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

  @override
  Future<List<AppUser>> allUsers() async {
    final rows = await _db.rawQuery('''
SELECT
  u.user_id,
  u.email,
  u.role,
  s.last_name AS s_last,
  s.first_name AS s_first,
  s.student_number,
  t.last_name AS t_last,
  t.first_name AS t_first,
  t.teacher_number
FROM users u
LEFT JOIN students s ON s.user_id = u.user_id
LEFT JOIN teachers t ON t.user_id = u.user_id
ORDER BY u.created_at ASC''');

    final list = <AppUser>[];
    for (final row in rows) {
      final role = UserRole.fromDbValue(row['role']! as String);
      final email = row['email']! as String;
      final id = row['user_id']! as String;
      if (role.isAdmin) {
        list.add(AppUser(id: id, email: email, role: role, displayName: email));
      } else if (role.isStudent) {
        final last = row['s_last'] as String? ?? '';
        final first = row['s_first'] as String? ?? '';
        final num = row['student_number'] as String?;
        list.add(AppUser(
          id: id,
          email: email,
          role: role,
          displayName: '$last $first'.trim(),
          number: num,
        ));
      } else {
        final last = row['t_last'] as String? ?? '';
        final first = row['t_first'] as String? ?? '';
        final num = row['teacher_number'] as String?;
        list.add(AppUser(
          id: id,
          email: email,
          role: role,
          displayName: '$last $first'.trim(),
          number: num,
        ));
      }
    }
    list.sort((a, b) {
      final roleCmp = b.role.level.compareTo(a.role.level);
      if (roleCmp != 0) return roleCmp;
      return (a.number ?? a.displayName).compareTo(b.number ?? b.displayName);
    });
    return list;
  }

  @override
  Future<UserProfile> profile(String userId) async {
    final rows = await _db.query(
      'users',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) throw const InvalidCredentialsException();
    final user = await _loadUser(rows.first);

    final emailRows = await _db.query(
      'user_emails',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'rowid',
    );
    final emails = [
      for (final row in emailRows)
        UserEmail(
          EmailKind.fromDbValue(row['kind']! as String),
          row['email']! as String,
        ),
    ];

    // 管理者は個人情報を持たない
    if (user.role.isAdmin) return UserProfile(user: user, emails: emails);

    final masters = await _db.query(
      user.role.isStudent ? 'student_masters' : 'teacher_masters',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    final m = masters.isEmpty ? const <String, Object?>{} : masters.first;
    String text(String key) => (m[key] as String?) ?? '';
    return UserProfile(
      user: user,
      lastName: text('last_name'),
      firstName: text('first_name'),
      lastNameKana: text('last_name_kana'),
      firstNameKana: text('first_name_kana'),
      gender: text('gender'),
      address: text('address'),
      birthDate: text('birth_date'),
      phone1: text('phone1'),
      phone2: text('phone2'),
      emails: emails,
    );
  }

  @override
  Future<Uint8List?> userIcon(String userId) async {
    final rows = await _db.query(
      'user_icons',
      columns: ['image'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['image'];
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    return null;
  }

  @override
  Future<void> setUserIcon(String userId, Uint8List image) async {
    if (image.isEmpty) {
      throw const InvalidUserInputException('画像が空です');
    }
    final user = await _db.query(
      'users',
      columns: ['user_id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (user.isEmpty) throw const InvalidCredentialsException();
    await _db.insert(
      'user_icons',
      {
        'user_id': userId,
        'image': image,
        'updated_at': _now().toIso8601String(),
      },
      // 1人1枚。設定済みなら入れ替える
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> removeUserIcon(String userId) async {
    await _db.delete('user_icons', where: 'user_id = ?', whereArgs: [userId]);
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

  Map<String, Object?> _updateMasterColumns(
    UpdateUserData input, {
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

    if (role.isAdmin) {
      return AppUser(id: id, email: email, role: role, displayName: email);
    }
    final table = role.isStudent ? 'students' : 'teachers';
    final rows = await _db.query(
      table,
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
      number: rows.first[role.isStudent ? 'student_number' : 'teacher_number']!
          as String,
    );
  }
}
