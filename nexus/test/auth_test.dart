import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/login_screen.dart';
import 'package:nexus/features/auth/otp.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_create_screen.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';
import 'package:nexus/util/HashingPassword.dart';

/// 送ったメールの代わりに、宛先とコードを覚えておくテスト用の送信役
class _CapturingSender implements OtpSender {
  final List<({String to, String code})> sent = [];

  String? get lastCode => sent.isEmpty ? null : sent.last.code;
  String? get lastTo => sent.isEmpty ? null : sent.last.to;

  @override
  Future<void> send({required String to, required String code}) async {
    sent.add((to: to, code: code));
  }
}

/// 必ず失敗する送信役（メールサーバーが落ちているとき）
class _FailingSender implements OtpSender {
  _FailingSender(this.error);

  final Object error;

  @override
  Future<void> send({required String to, required String code}) async =>
      throw error;
}

/// 学生はパスワードを持たない（メールアドレスだけ）
NewUser _student({
  String email = 'taro@example.com',
  String number = 'S001',
  String lastNameKana = 'やまだ',
  String address = '群馬県太田市あいう町1-2-3',
  String birthDate = '20050401',
  String phone2 = '090-1234-5678',
  String schoolEmail1 = '',
}) => NewUser(
  role: UserRole.student,
  email: email,
  lastName: '山田',
  firstName: '太郎',
  lastNameKana: lastNameKana,
  firstNameKana: 'たろう',
  number: number,
  address: address,
  birthDate: birthDate,
  phone2: phone2,
  schoolEmail1: schoolEmail1,
);

/// 教員はログインにはメールアドレスだけを使うが、パスワードも設定する。[role] で職種を選べる
NewUser _teacher({
  String email = 't@example.com',
  String number = 'T001',
  String password = 'password1',
  UserRole role = UserRole.teacher,
}) => NewUser(
  role: role,
  email: email,
  password: password,
  lastName: '佐藤',
  firstName: '先生',
  lastNameKana: 'さとう',
  firstNameKana: 'せんせい',
  number: number,
  address: '群馬県太田市あいう町4-5-6',
  birthDate: '19800315',
  phone2: '08011112222',
);

/// 認証コードを発行してログインする（メールの代わりに、発行されたコードを直接使う）
Future<AppUser> _loginWithCode(AuthRepository repo, String email) async {
  final destinations = await repo.loginDestinations(email);
  final issued = await repo.issueLoginCode(
    email: email,
    kind: destinations.first.kind,
  );
  return repo.verifyLoginCode(email: email, code: issued!.code);
}

void main() {
  group('パスワードのハッシュ', () {
    test('同じパスワードでも保存値は毎回違い、どちらも確認できる', () {
      final a = HashingPassword.hashForStorage('secret-pass');
      final b = HashingPassword.hashForStorage('secret-pass');

      expect(a, isNot(b));
      expect(HashingPassword.verify('secret-pass', a), isTrue);
      expect(HashingPassword.verify('secret-pass', b), isTrue);
      expect(HashingPassword.verify('wrong-pass', a), isFalse);
    });

    test('壊れた保存値は一致しない', () {
      expect(HashingPassword.verify('x', 'no-separator'), isFalse);
    });

    test('空の保存値（パスワードなし）には、どんな入力も一致しない', () {
      expect(HashingPassword.verify('', ''), isFalse);
      expect(HashingPassword.verify('password1', ''), isFalse);
    });
  });

  group('ロールの権限', () {
    test('管理者は教員と学生、教員は自分より下位の教員と学生を作れる', () {
      expect(UserRole.admin.creatableRoles, [
        UserRole.seniorTeacher,
        UserRole.teacher,
        UserRole.careerTeacher,
        UserRole.clerkTeacher,
        UserRole.publicityTeacher,
        UserRole.student,
      ]);
      expect(UserRole.seniorTeacher.creatableRoles, [
        UserRole.teacher,
        UserRole.careerTeacher,
        UserRole.clerkTeacher,
        UserRole.publicityTeacher,
        UserRole.student,
      ]);
      expect(UserRole.teacher.creatableRoles, [
        UserRole.careerTeacher,
        UserRole.clerkTeacher,
        UserRole.publicityTeacher,
        UserRole.student,
      ]);
      expect(UserRole.publicityTeacher.creatableRoles, isEmpty);
      expect(UserRole.student.creatableRoles, isEmpty);
    });

    test('同じ・上位の役割、管理者は作れない', () {
      expect(UserRole.admin.canCreate(UserRole.admin), isFalse);
      expect(UserRole.teacher.canCreate(UserRole.teacher), isFalse);
      expect(UserRole.teacher.canCreate(UserRole.seniorTeacher), isFalse);
      expect(UserRole.teacher.canCreate(UserRole.admin), isFalse);
      expect(UserRole.teacher.canCreate(UserRole.student), isTrue);
    });

    test('就職・事務・広報は別系統で、教員も学生も作れない', () {
      expect(UserRole.careerTeacher.creatableRoles, isEmpty);
      expect(UserRole.clerkTeacher.creatableRoles, isEmpty);
      expect(UserRole.publicityTeacher.creatableRoles, isEmpty);
      for (final role in [
        UserRole.careerTeacher,
        UserRole.clerkTeacher,
        UserRole.publicityTeacher,
      ]) {
        expect(role.canCreate(UserRole.student), isFalse, reason: role.label);
      }

      // 就職(430)は事務(400)・広報(370)よりレベルが高いが、系統が違うので作れない
      expect(UserRole.careerTeacher.canCreate(UserRole.clerkTeacher), isFalse);
      expect(
        UserRole.careerTeacher.canCreate(UserRole.publicityTeacher),
        isFalse,
      );
      expect(UserRole.clerkTeacher.canCreate(UserRole.careerTeacher), isFalse);
      expect(
        UserRole.clerkTeacher.canCreate(UserRole.publicityTeacher),
        isFalse,
      );
      expect(
        UserRole.publicityTeacher.canCreate(UserRole.careerTeacher),
        isFalse,
      );
      expect(
        UserRole.publicityTeacher.canCreate(UserRole.clerkTeacher),
        isFalse,
      );
      // 同じ系統・上位の教員も作れない
      expect(UserRole.careerTeacher.canCreate(UserRole.careerTeacher), isFalse);
      expect(UserRole.careerTeacher.canCreate(UserRole.teacher), isFalse);
    });

    test('上位・通常の教員は、就職・事務・広報のどれも作れる', () {
      for (final creator in [UserRole.seniorTeacher, UserRole.teacher]) {
        expect(
          creator.canCreate(UserRole.careerTeacher),
          isTrue,
          reason: creator.label,
        );
        expect(
          creator.canCreate(UserRole.clerkTeacher),
          isTrue,
          reason: creator.label,
        );
        expect(
          creator.canCreate(UserRole.publicityTeacher),
          isTrue,
          reason: creator.label,
        );
      }
    });

    test('系統の区分: 上位・通常は main、就職・事務・広報はそれぞれ別、管理者・学生はなし', () {
      expect(UserRole.seniorTeacher.line, TeacherLine.main);
      expect(UserRole.teacher.line, TeacherLine.main);
      expect(UserRole.careerTeacher.line, TeacherLine.career);
      expect(UserRole.clerkTeacher.line, TeacherLine.clerk);
      expect(UserRole.publicityTeacher.line, TeacherLine.publicity);
      expect(UserRole.admin.line, isNull);
      expect(UserRole.student.line, isNull);
    });

    test('リポジトリも守る: 就職の教員は事務の教員も学生も作れず、通常の教員は作れる', () async {
      final repo = InMemoryAuthRepository();

      await expectLater(
        repo.createUser(
          creatorRole: UserRole.careerTeacher,
          user: _teacher(role: UserRole.clerkTeacher),
        ),
        throwsA(isA<UserPermissionDeniedException>()),
      );
      await expectLater(
        repo.createUser(creatorRole: UserRole.careerTeacher, user: _student()),
        throwsA(isA<UserPermissionDeniedException>()),
      );

      // 通常の教員は学生を作れる
      final student = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );
      expect(student.role, UserRole.student);

      // 上位・通常の教員は、就職の教員を作れる
      final career = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _teacher(role: UserRole.careerTeacher),
      );
      expect(career.role, UserRole.careerTeacher);
    });

    test('レベルはアカウントレベル表の値で、上位あるいは順に大きい', () {
      expect(
        [for (final r in UserRole.values) r.level],
        [1000, 490, 460, 430, 400, 370, 200],
      );
    });

    test('教員・学生・管理者の区別', () {
      for (final role in UserRole.teacherRoles) {
        expect(role.isTeacher, isTrue, reason: role.label);
        expect(role.isStaff, isTrue, reason: role.label);
        expect(role.isStudent, isFalse, reason: role.label);
      }
      expect(UserRole.admin.isTeacher, isFalse);
      expect(UserRole.admin.isStaff, isTrue);
      expect(UserRole.student.isStaff, isFalse);
      expect(UserRole.student.isStudent, isTrue);
    });

    test('DBの値から役割を戻せる。以前の `teacher` は「教員（通常）」', () {
      for (final role in UserRole.values) {
        expect(UserRole.fromDbValue(role.dbValue), role);
      }
      expect(UserRole.fromDbValue('teacher'), UserRole.teacher);
      expect(UserRole.teacher.label, '教員（通常）');
      expect(() => UserRole.fromDbValue('unknown'), throwsArgumentError);
    });

    test('パスワードを持つのは管理者・教員（すべての職種）で、学生は持たない', () {
      expect(UserRole.admin.usesPassword, isTrue);
      for (final role in UserRole.teacherRoles) {
        expect(role.usesPassword, isTrue, reason: role.label);
      }
      expect(UserRole.student.usesPassword, isFalse);
    });
  });

  group('個人情報の入力チェック', () {
    test('ふりがなは必須で、ひらがな／カタカナのみ。保存時はひらがなにそろえる', () {
      expect(
        () => validateKana('', 'せい'),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => validateKana('山田', 'せい'),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => validateKana('yamada', 'せい'),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(() => validateKana('やまだ', 'せい'), returnsNormally);
      expect(() => validateKana('ヤマダ', 'せい'), returnsNormally);
      expect(normalizeKana('ヤマダ '), 'やまだ');
      expect(normalizeKana('やまだ'), 'やまだ');
    });

    test('生年月日は実在する過去の日付の8桁だけ', () {
      final today = DateTime(2026, 10, 9);
      void ok(String v) =>
          expect(() => validateBirthDate(v, today: today), returnsNormally);
      void ng(String v) => expect(
        () => validateBirthDate(v, today: today),
        throwsA(isA<InvalidUserInputException>()),
      );

      ok('20050401');
      ok('20040229'); // うるう年
      ng(''); // 未入力
      ng('2005401'); // 7桁
      ng('200504011'); // 9桁
      ng('2005-04-01'); // 数字以外
      ng('20050230'); // 2月30日はない
      ng('20050001'); // 0月
      ng('20230229'); // うるう年ではない
      ng('20261010'); // 未来
      ng('17991231'); // 1800年より前
      ok('18000101'); // 1800年は入れる
    });

    test('電話番号②は必須、①は任意。ハイフンを除くと10〜11桁', () {
      expect(
        () => validatePhone('', '電話番号②', required: true),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => validatePhone('', '電話番号①', required: false),
        returnsNormally,
      );
      expect(
        () => validatePhone('090-1234-5678', '電話番号②', required: true),
        returnsNormally,
      );
      expect(
        () => validatePhone('0270123456', '電話番号①', required: false),
        returnsNormally,
      );
      expect(
        () => validatePhone('12345', '電話番号②', required: true),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => validatePhone('abc-defg-hijk', '電話番号②', required: true),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(normalizePhone('090-1234-5678'), '09012345678');
    });

    test('任意のメールアドレスは空ならOK、入力があれば形式を確認する', () {
      expect(() => validateOptionalEmail('', '連絡用'), returnsNormally);
      expect(
        () => validateOptionalEmail('a@example.com', '連絡用'),
        returnsNormally,
      );
      expect(
        () => validateOptionalEmail('not-an-email', '連絡用'),
        throwsA(isA<InvalidUserInputException>()),
      );
    });

    test('住所・ふりがな・生年月日・携帯電話が無い学生は作れない', () async {
      final repo = InMemoryAuthRepository();

      Future<void> create(NewUser user) =>
          repo.createUser(creatorRole: UserRole.teacher, user: user);

      expect(
        () => create(_student(address: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(_student(lastNameKana: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(_student(birthDate: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(_student(phone2: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(await repo.hasUsers(), isFalse);
    });
  });

  group('登録するメールアドレス', () {
    test('ログイン用のメールアドレスが先頭になり、学校配布・連絡用が続く', () {
      final user = NewUser(
        role: UserRole.student,
        email: 'login@example.com',
        schoolEmail1: 'school@example.com',
        contactEmail: 'me@example.com',
      );

      expect(user.emails.map((e) => e.kind), [
        EmailKind.login,
        EmailKind.school1,
        EmailKind.contact,
      ]);
      expect(user.emails.first.address, 'login@example.com');
    });

    test('大文字小文字だけが違う同じアドレスは1つにまとめる', () {
      final user = NewUser(
        role: UserRole.student,
        email: 'a@example.com',
        schoolEmail1: 'A@Example.com',
      );

      expect(user.emails, hasLength(1));
    });
  });

  group('リポジトリ', () {
    test('初期管理者を作れるのはユーザーがいないときだけ', () async {
      final repo = InMemoryAuthRepository();
      expect(await repo.hasUsers(), isFalse);

      final admin = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      expect(admin.role, UserRole.admin);
      expect(await repo.hasUsers(), isTrue);

      expect(
        () => repo.createInitialAdmin(
          email: 'other@example.com',
          password: 'password1',
        ),
        throwsA(isA<InitialSetupAlreadyDoneException>()),
      );
    });

    test('学生はパスワードなし（メールアドレスだけ）で作れ、認証コードでログインできる', () async {
      final repo = InMemoryAuthRepository();
      final created = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );

      final user = await _loginWithCode(repo, 'taro@example.com');
      expect(user, created);
      expect(user.role, UserRole.student);
      expect(user.displayName, '山田 太郎');
      expect(user.number, 'S001');
    });

    test('学生はパスワードを持たないので、どんなパスワードでも本人確認できない', () async {
      final repo = InMemoryAuthRepository();
      final student = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );

      for (final password in ['', 'password1']) {
        expect(
          await repo.confirmPassword(userId: student.id, password: password),
          isFalse,
        );
      }
    });

    test('学生に（誤って）パスワードを渡しても、保存されず本人確認にも使えない', () async {
      final repo = InMemoryAuthRepository();
      final student = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: NewUser(
          role: UserRole.student,
          email: 'taro@example.com',
          password: 'password1',
          lastName: '山田',
          firstName: '太郎',
          lastNameKana: 'やまだ',
          firstNameKana: 'たろう',
          number: 'S001',
          address: '群馬県太田市あいう町1-2-3',
          birthDate: '20050401',
          phone2: '09012345678',
        ),
      );

      expect(
        await repo.confirmPassword(userId: student.id, password: 'password1'),
        isFalse,
      );
    });

    test('教員はパスワードが必須で、本人確認に使える（ログインには使わない）', () async {
      final repo = InMemoryAuthRepository();

      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: _teacher(password: ''),
        ),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: _teacher(password: 'short'),
        ),
        throwsA(isA<InvalidUserInputException>()),
      );

      final teacher = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _teacher(),
      );
      expect(
        await repo.confirmPassword(userId: teacher.id, password: 'password1'),
        isTrue,
      );
      expect(
        await repo.confirmPassword(userId: teacher.id, password: 'wrong-pass'),
        isFalse,
      );

      // ログインはメールアドレス + 認証コード
      final user = await _loginWithCode(repo, 't@example.com');
      expect(user.role, UserRole.teacher);
    });

    test('ログイン用のメールアドレスが認証コードの送り先になる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(schoolEmail1: 'school@example.com'),
      );

      final destinations = await repo.loginDestinations('taro@example.com');
      expect(destinations.map((d) => d.kind), [
        EmailKind.login,
        EmailKind.school1,
      ]);

      final issued = await repo.issueLoginCode(
        email: 'taro@example.com',
        kind: EmailKind.login,
      );
      expect(issued?.to, 'taro@example.com');
    });

    test('メールアドレスは大文字小文字を区別せずログインできる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());

      final user = await _loginWithCode(repo, 'TARO@Example.com');
      expect(user.email, 'taro@example.com');
    });

    test('教員は自分より下位の教員と学生を作れ、同じ・上位の教員や管理者は作れない', () async {
      final repo = InMemoryAuthRepository();

      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      // 下位の教員（就職）は作れる
      final career = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _teacher(
          email: 'career@example.com',
          number: 'T010',
          role: UserRole.careerTeacher,
        ),
      );
      expect(career.role, UserRole.careerTeacher);
      // 同じ役割（通常）・上位の教員は作れない
      expect(
        () => repo.createUser(creatorRole: UserRole.teacher, user: _teacher()),
        throwsA(isA<UserPermissionDeniedException>()),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.teacher,
          user: _teacher(
            email: 'senior@example.com',
            number: 'T011',
            role: UserRole.seniorTeacher,
          ),
        ),
        throwsA(isA<UserPermissionDeniedException>()),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.teacher,
          user: const NewUser(
            role: UserRole.admin,
            email: 'a@example.com',
            password: 'password1',
          ),
        ),
        throwsA(isA<UserPermissionDeniedException>()),
      );
    });

    test('一番下位の教員（広報）は学生しか作れない', () async {
      final repo = InMemoryAuthRepository();

      await repo.createUser(
        creatorRole: UserRole.publicityTeacher,
        user: _student(),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.publicityTeacher,
          user: _teacher(role: UserRole.publicityTeacher),
        ),
        throwsA(isA<UserPermissionDeniedException>()),
      );
    });

    test('管理者はすべての職種の教員と学生を作れるが、管理者は作れない', () async {
      final repo = InMemoryAuthRepository();

      var n = 0;
      for (final role in UserRole.teacherRoles) {
        n++;
        final created = await repo.createUser(
          creatorRole: UserRole.admin,
          user: _teacher(
            email: 'teacher$n@example.com',
            number: 'T10$n',
            role: role,
          ),
        );
        expect(created.role, role);
      }
      final student = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _student(),
      );
      expect(student.role, UserRole.student);

      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: const NewUser(
            role: UserRole.admin,
            email: 'a@example.com',
            password: 'password1',
          ),
        ),
        throwsA(isA<UserPermissionDeniedException>()),
      );
    });

    test('教員番号は職種が違っても重複できない', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(
        creatorRole: UserRole.admin,
        user: _teacher(role: UserRole.seniorTeacher),
      );

      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: _teacher(
            email: 'other@example.com',
            role: UserRole.clerkTeacher,
          ),
        ),
        throwsA(isA<DuplicateUserNumberException>()),
      );
    });

    test('教員の職種はログイン後も保たれる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(
        creatorRole: UserRole.admin,
        user: _teacher(role: UserRole.clerkTeacher),
      );

      final user = await _loginWithCode(repo, 't@example.com');
      expect(user.role, UserRole.clerkTeacher);
    });

    test('学生は誰も作れない', () async {
      final repo = InMemoryAuthRepository();

      expect(
        () => repo.createUser(creatorRole: UserRole.student, user: _student()),
        throwsA(isA<UserPermissionDeniedException>()),
      );
    });

    test('認証コードは1回しか使えず、違うコードや未登録のアドレスは同じエラー', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());

      final issued = await repo.issueLoginCode(
        email: 'taro@example.com',
        kind: EmailKind.login,
      );
      expect(
        () => repo.verifyLoginCode(email: 'taro@example.com', code: '000000'),
        throwsA(isA<InvalidLoginCodeException>()),
      );
      await repo.verifyLoginCode(email: 'taro@example.com', code: issued!.code);
      expect(
        () =>
            repo.verifyLoginCode(email: 'taro@example.com', code: issued.code),
        throwsA(isA<InvalidLoginCodeException>()),
      );
      // 登録のないアドレスには、コードを発行しない（何も送らない）
      expect(
        await repo.issueLoginCode(
          email: 'none@example.com',
          kind: EmailKind.contact,
        ),
        isNull,
      );
    });

    test('メールアドレス・学籍番号が重複すると作れない', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());

      expect(
        () => repo.createUser(
          creatorRole: UserRole.teacher,
          user: _student(email: 'TARO@example.com', number: 'S002'),
        ),
        throwsA(isA<DuplicateEmailException>()),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.teacher,
          user: _student(email: 'other@example.com'),
        ),
        throwsA(isA<DuplicateUserNumberException>()),
      );
    });

    test('メールアドレスが無い・形式が正しくない・名前が無いと作れない', () async {
      final repo = InMemoryAuthRepository();

      Future<void> create(NewUser user) =>
          repo.createUser(creatorRole: UserRole.teacher, user: user);

      NewUser student({
        String email = 'a@example.com',
        String lastName = '山田',
      }) => NewUser(
        role: UserRole.student,
        email: email,
        lastName: lastName,
        firstName: '太郎',
        number: 'S1',
      );

      expect(
        () => create(student(email: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(student(email: 'not-an-email')),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(student(lastName: '')),
        throwsA(isA<InvalidUserInputException>()),
      );
    });
  });

  group('メール送信', () {
    test('認証コードを発行して、選んだ宛先にメールで送る', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      final sender = _CapturingSender();
      final session = AuthSession(repo, sender: sender);

      await session.sendLoginCode('taro@example.com', EmailKind.login);

      expect(sender.sent, hasLength(1));
      expect(sender.lastTo, 'taro@example.com');
      expect(sender.lastCode, hasLength(kOtpLength));
      await session.verifyLoginCode('taro@example.com', sender.lastCode!);
      expect(session.currentUser?.displayName, '山田 太郎');
    });

    test('登録のないアドレスには何も送らず、「ログインできません」になる', () async {
      final sender = _CapturingSender();
      final session = AuthSession(InMemoryAuthRepository(), sender: sender);

      await expectLater(
        session.loginDestinations('none@example.com'),
        throwsA(isA<InvalidCredentialsException>()),
      );
      await expectLater(
        session.sendLoginCode('none@example.com', EmailKind.contact),
        throwsA(
          isA<InvalidCredentialsException>().having(
            (e) => e.message,
            'message',
            'ログインできません',
          ),
        ),
      );

      expect(sender.sent, isEmpty);
    });

    test('メールを送れなかったときはエラーになり、すぐにやり直せる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());

      // 送信に失敗する（サーバーが落ちている・想定外のエラー）
      for (final error in <Object>[const OtpSendException(), StateError('x')]) {
        final failing = AuthSession(repo, sender: _FailingSender(error));
        await expectLater(
          failing.sendLoginCode('taro@example.com', EmailKind.login),
          throwsA(isA<OtpSendException>()),
        );
      }

      // 送れなかったコードが残って、30秒の再送制限に引っかからない
      final sender = _CapturingSender();
      final session = AuthSession(repo, sender: sender);
      await session.sendLoginCode('taro@example.com', EmailKind.login);
      expect(sender.sent, hasLength(1));
    });

    test('メールが送れていても、続けて発行すると再送の間隔に引っかかる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      final session = AuthSession(repo, sender: _CapturingSender());

      await session.sendLoginCode('taro@example.com', EmailKind.login);
      expect(
        () => session.sendLoginCode('taro@example.com', EmailKind.login),
        throwsA(isA<OtpTooSoonException>()),
      );
    });

    test('別機関に所属するアカウントではログインできない', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(
        creatorRole: UserRole.teacher,
        user: const NewUser(
          role: UserRole.student,
          email: 'kitakyushu@example.com',
          lastName: '山田',
          firstName: '太郎',
          lastNameKana: 'やまだ',
          firstNameKana: 'たろう',
          number: 'S001',
          gender: '男性',
          address: '福岡県北九州市小倉北区1-1-1',
          birthDate: '20050401',
          phone2: '09012345678',
          institutionCode: 'EDCKCS01',
        ),
      );

      final sender = _CapturingSender();
      final session = AuthSession(repo, sender: sender);
      await session.initialize();
      await session.selectInstitutionCode('EDCKCS02');

      expect(
        () => session.loginDestinations('kitakyushu@example.com'),
        throwsA(isA<InvalidCredentialsException>()),
      );
      expect(
        () => session.sendLoginCode('kitakyushu@example.com', EmailKind.login),
        throwsA(isA<InvalidCredentialsException>()),
      );
      expect(
        () => session.loginWithEmail('kitakyushu@example.com'),
        throwsA(isA<InvalidCredentialsException>()),
      );

      await session.selectInstitutionCode('EDCKCS01');
      final destinations = await session.loginDestinations(
        'kitakyushu@example.com',
      );
      expect(destinations, hasLength(1));
      await session.sendLoginCode('kitakyushu@example.com', EmailKind.login);
      await session.verifyLoginCode('kitakyushu@example.com', sender.lastCode!);
      expect(session.currentUser?.institutionCode, 'EDCKCS01');
      expect(session.currentUser?.institutionName, 'KCS北九州情報専門学校');
    });
  });

  group('画面', () {
    late _CapturingSender sender;

    Future<AuthSession> pumpApp(
      WidgetTester tester,
      InMemoryAuthRepository repo,
    ) async {
      sender = _CapturingSender();
      final session = AuthSession(repo, sender: sender);
      await session.initialize();
      await session.selectInstitutionCode('EDCKCS01');
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: InMemorySubjectRepository(),
          session: session,
        ),
      );
      await tester.pumpAndSettle();
      return session;
    }

    /// メールアドレスを入れてコードを送り、届いたコードを入力してログインする
    Future<void> login(WidgetTester tester, String email) async {
      await tester.enterText(find.byKey(kLoginEmailKey), email);
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kLoginCodeKey), sender.lastCode!);
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();
    }

    /// ユーザー作成画面の必須の個人情報（ふりがな・生年月日・住所・携帯電話）を入力する。
    /// 住所は「郵便番号・都道府県・市区町村・番地以降」の4欄に分けて入れる
    Future<void> fillPersonal(WidgetTester tester) async {
      await tester.enterText(find.byKey(kNewUserLastKanaKey), 'すずき');
      await tester.enterText(find.byKey(kNewUserFirstKanaKey), 'はなこ');
      await tester.enterText(find.byKey(kNewUserBirthDateKey), '20050401');
      await tester.enterText(find.byKey(kNewUserPostalCodeKey), '3730000');
      // 都道府県は選択ボックス。一覧の先頭が確実に見えるので、北海道を選ぶ
      await tester.ensureVisible(find.byKey(kNewUserPrefectureKey));
      await tester.tap(find.byKey(kNewUserPrefectureKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('北海道').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kNewUserCityKey), '札幌市中央区');
      await tester.enterText(find.byKey(kNewUserAddressKey), 'あいう町1-2-3');
      await tester.enterText(find.byKey(kNewUserPhone2Key), '09012345678');
    }

    testWidgets('ユーザーがいないときは初期管理者の作成になり、作るとログインされる', (tester) async {
      final repo = InMemoryAuthRepository();
      final session = await pumpApp(tester, repo);

      expect(find.text('初期管理者の作成'), findsOneWidget);

      await tester.enterText(find.byKey(kLoginDisplayNameKey), '管理者 太郎');
      await tester.enterText(find.byKey(kLoginAdminBirthDateKey), '19800102');
      await tester.enterText(find.byKey(kLoginAdminAddressKey), '東京都千代田区1-2-3');
      await tester.enterText(find.byKey(kLoginAdminPhone2Key), '09012345678');
      await tester.enterText(find.byKey(kLoginEmailKey), 'admin@example.com');
      await tester.enterText(find.byKey(kLoginPasswordKey), 'password1');
      await tester.enterText(find.byKey(kLoginConfirmKey), 'password1');
      await tester.ensureVisible(find.byKey(kLoginSubmitKey));
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('時間割'), findsOneWidget);
      expect(find.text('管理者 太郎'), findsWidgets);
      expect(find.textContaining('管理者'), findsWidgets);
      final profile = await repo.profile(session.currentUser!.id);
      expect(profile.birthDate, '19800102');
      expect(profile.address, '東京都千代田区1-2-3');
      expect(profile.phone2, '09012345678');
    });

    testWidgets('初期管理者のパスワード確認が違うと作れない', (tester) async {
      await pumpApp(tester, InMemoryAuthRepository());

      await tester.enterText(find.byKey(kLoginDisplayNameKey), '管理者 太郎');
      await tester.enterText(find.byKey(kLoginEmailKey), 'admin@example.com');
      await tester.enterText(find.byKey(kLoginPasswordKey), 'password1');
      await tester.enterText(find.byKey(kLoginConfirmKey), 'different1');
      await tester.ensureVisible(find.byKey(kLoginSubmitKey));
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('パスワードが一致しません'), findsOneWidget);
      expect(find.text('初期管理者の作成'), findsOneWidget);
    });

    testWidgets('ログイン画面にパスワード欄は無く、メールの認証コードで入れる', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      await pumpApp(tester, repo);

      expect(find.byKey(kLoginPasswordKey), findsNothing);

      await tester.enterText(find.byKey(kLoginEmailKey), 'taro@example.com');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      // 認証コードがメールで送られ、コードの入力欄に変わる
      expect(sender.sent, hasLength(1));
      expect(sender.lastTo, 'taro@example.com');
      expect(find.byKey(kLoginCodeKey), findsOneWidget);

      await tester.enterText(find.byKey(kLoginCodeKey), sender.lastCode!);
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('時間割'), findsOneWidget);
      expect(find.textContaining('山田 太郎'), findsOneWidget);
    });

    testWidgets('登録のないメールアドレスでは「ログインできません」と出て、コード入力には進まない', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      await pumpApp(tester, repo);

      await tester.enterText(find.byKey(kLoginEmailKey), 'none@example.com');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('ログインできません'), findsOneWidget);
      expect(find.byKey(kLoginCodeKey), findsNothing);
      expect(sender.sent, isEmpty);
    });

    testWidgets('認証コードが違うとエラーが出る', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      await pumpApp(tester, repo);

      await tester.enterText(find.byKey(kLoginEmailKey), 'taro@example.com');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      final wrong = sender.lastCode == '000000' ? '111111' : '000000';
      await tester.enterText(find.byKey(kLoginCodeKey), wrong);
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('認証コードが違うか、有効期限が切れています'), findsOneWidget);
      expect(find.text('時間割'), findsNothing);
    });

    testWidgets('メールを送れなかったときは、送信失敗がログイン画面に出る', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      final session = AuthSession(
        repo,
        sender: _FailingSender(const OtpSendException()),
      );
      await session.initialize();
      await session.selectInstitutionCode('EDCKCS01');
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: InMemorySubjectRepository(),
          session: session,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(kLoginEmailKey), 'taro@example.com');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('認証コードを送信できませんでした'), findsOneWidget);
      // コード入力には進まない
      expect(find.byKey(kLoginCodeKey), findsNothing);
    });

    testWidgets('学生にはユーザー作成のタブが出ない', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      await pumpApp(tester, repo);

      await login(tester, 'taro@example.com');

      expect(find.text('ユーザー作成'), findsNothing);
      expect(find.text('ログアウト'), findsOneWidget);
    });

    testWidgets('ログアウトするとログイン画面に戻る', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      await pumpApp(tester, repo);
      await login(tester, 'taro@example.com');

      await tester.tap(find.text('ログアウト'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'ログアウト'));
      await tester.pumpAndSettle();

      expect(find.byKey(kLoginSubmitKey), findsOneWidget);
    });

    testWidgets('教員は学生をパスワードなし（メールアドレスだけ）で作成でき、役割に教員は出ない', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await pumpApp(tester, repo);
      await login(tester, 't@example.com');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();

      expect(find.text('学生'), findsWidgets);
      expect(find.text('教員'), findsNothing);
      // 学生の作成にはパスワード欄が無い
      expect(find.byKey(kNewUserPasswordKey), findsNothing);

      await tester.enterText(find.byKey(kNewUserLastNameKey), '鈴木');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '花子');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'S100');
      await fillPersonal(tester);
      await tester.enterText(
        find.byKey(kNewUserEmailKey),
        'hanako@example.com',
      );
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('「鈴木 花子」を作成しました'), findsOneWidget);

      // 作った学生は、入力したメールアドレスに認証コードが送られる
      final issued = await repo.issueLoginCode(
        email: 'hanako@example.com',
        kind: EmailKind.login,
      );
      expect(issued?.to, 'hanako@example.com');
      final created = await repo.verifyLoginCode(
        email: 'hanako@example.com',
        code: issued!.code,
      );
      expect(created.role, UserRole.student);
      expect(
        await repo.confirmPassword(userId: created.id, password: ''),
        isFalse,
      );
    });

    testWidgets('管理者は教員を作成でき（パスワードも設定）、番号の重複はその場でエラーになる', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await pumpApp(tester, repo);
      await login(tester, 'admin@example.com');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();

      expect(find.text('教員番号'), findsOneWidget);
      // 教員の作成にはパスワード欄がある（情報変更時の本人確認用）
      expect(find.byKey(kNewUserPasswordKey), findsOneWidget);

      await tester.enterText(find.byKey(kNewUserLastNameKey), '田中');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '次郎');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'T001');
      await fillPersonal(tester);
      await tester.enterText(find.byKey(kNewUserEmailKey), 'jiro@example.com');
      await tester.enterText(find.byKey(kNewUserPasswordKey), 'password1');
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('番号「T001」は既に登録されています'), findsOneWidget);
    });

    testWidgets('教員の作成でパスワードが短いとエラーになる', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      await pumpApp(tester, repo);
      await login(tester, 'admin@example.com');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(kNewUserLastNameKey), '田中');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '次郎');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'T002');
      await fillPersonal(tester);
      await tester.enterText(find.byKey(kNewUserEmailKey), 'jiro@example.com');
      await tester.enterText(find.byKey(kNewUserPasswordKey), 'short');
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(
        find.text('パスワードは$kMinPasswordLength文字以上で入力してください'),
        findsOneWidget,
      );
      // 作成されていない
      expect(
        await repo.issueLoginCode(
          email: 'jiro@example.com',
          kind: EmailKind.login,
        ),
        isNull,
      );
    });

    testWidgets('ふりがな・生年月日・住所・携帯電話が未入力だと作成できず、それぞれエラーが出る', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await pumpApp(tester, repo);
      await login(tester, 't@example.com');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();

      // 名前・番号・メールアドレスだけ入れて、個人情報は空のまま
      await tester.enterText(find.byKey(kNewUserLastNameKey), '鈴木');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '花子');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'S100');
      await tester.enterText(
        find.byKey(kNewUserEmailKey),
        'hanako@example.com',
      );
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('せい（ふりがな）を入力してください'), findsOneWidget);
      expect(find.text('めい（ふりがな）を入力してください'), findsOneWidget);
      expect(find.text('生年月日を入力してください'), findsOneWidget);
      expect(find.text('郵便番号を入力してください'), findsOneWidget);
      expect(find.text('都道府県を選択してください'), findsOneWidget);
      expect(find.text('市区町村を入力してください'), findsOneWidget);
      expect(find.text('番地以降の住所を入力してください'), findsOneWidget);
      expect(find.text('電話番号②を入力してください'), findsOneWidget);
      // 作成されていない
      expect(
        await repo.issueLoginCode(
          email: 'hanako@example.com',
          kind: EmailKind.login,
        ),
        isNull,
      );
    });
  });
}
