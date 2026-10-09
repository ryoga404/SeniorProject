import 'package:sqflite/sqflite.dart';

import '../../util/HashingPassword.dart';
import 'auth_repository.dart';
import 'user.dart';

/// 端末内のSQLite（sqflite）に保存する実装。
///
/// 保存先のテーブルは AppDatabase の users と、学生（student_masters / students）・
/// 教員（teacher_masters / teachers）。ユーザーの作成は1つのトランザクションで行い、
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
    final email = input.email.trim();
    final number = input.number.trim();
    final lastName = input.lastName.trim();
    final firstName = input.firstName.trim();
    final id = newUserId();
    final passwordHash = HashingPassword.hashForStorage(input.password);

    await _db.transaction((txn) async {
      if (initialSetup) {
        final any = await txn.query('users', columns: ['user_id'], limit: 1);
        if (any.isNotEmpty) throw const InitialSetupAlreadyDoneException();
      }

      // users.email は COLLATE NOCASE なので、大文字小文字の違いも重複になる
      final sameEmail = await txn.query(
        'users',
        columns: ['user_id'],
        where: 'email = ?',
        whereArgs: [email],
        limit: 1,
      );
      if (sameEmail.isNotEmpty) throw DuplicateEmailException(email);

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
        'email': email,
        'password_hash': passwordHash,
        'role': input.role.dbValue,
        'created_at': _now().toIso8601String(),
      });

      switch (input.role) {
        case UserRole.admin:
          break;
        case UserRole.student:
          await txn.insert('student_masters', {
            'user_id': id,
            'last_name': lastName,
            'first_name': firstName,
            'last_name_kana': input.lastNameKana.trim(),
            'first_name_kana': input.firstNameKana.trim(),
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
            'last_name': lastName,
            'first_name': firstName,
            'last_name_kana': input.lastNameKana.trim(),
            'first_name_kana': input.firstNameKana.trim(),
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
      email: email,
      role: input.role,
      displayName:
          input.role == UserRole.admin ? email : '$lastName $firstName',
      number: input.role == UserRole.admin ? null : number,
    );
  }

  @override
  Future<AppUser> login({
    required String email,
    required String password,
  }) async {
    final rows = await _db.query(
      'users',
      where: 'email = ?',
      whereArgs: [email.trim()],
      limit: 1,
    );
    if (rows.isEmpty) throw const InvalidCredentialsException();
    final row = rows.first;
    if (!HashingPassword.verify(password, row['password_hash']! as String)) {
      throw const InvalidCredentialsException();
    }
    return _loadUser(row);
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
