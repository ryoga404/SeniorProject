import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/login_screen.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_create_screen.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';
import 'package:nexus/util/HashingPassword.dart';

NewUser _student({
  String email = 'taro@example.com',
  String number = 'S001',
}) =>
    NewUser(
      role: UserRole.student,
      email: email,
      password: 'password1',
      lastName: '山田',
      firstName: '太郎',
      number: number,
    );

NewUser _teacher({String email = 't@example.com', String number = 'T001'}) =>
    NewUser(
      role: UserRole.teacher,
      email: email,
      password: 'password1',
      lastName: '佐藤',
      firstName: '先生',
      number: number,
    );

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
  });

  group('ロールの権限', () {
    test('作れるのは自分より下の役割だけ', () {
      expect(UserRole.admin.creatableRoles, [UserRole.teacher, UserRole.student]);
      expect(UserRole.teacher.creatableRoles, [UserRole.student]);
      expect(UserRole.student.creatableRoles, isEmpty);
      expect(UserRole.admin.canCreate(UserRole.admin), isFalse);
      expect(UserRole.teacher.canCreate(UserRole.teacher), isFalse);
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

    test('管理者は教員と学生を作れ、作ったユーザーでログインできる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await repo.createUser(creatorRole: UserRole.admin, user: _student());

      final user = await repo.login(
        email: 'taro@example.com',
        password: 'password1',
      );
      expect(user.role, UserRole.student);
      expect(user.displayName, '山田 太郎');
      expect(user.number, 'S001');
    });

    test('メールアドレスは大文字小文字を区別せずログインできる', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());

      final user = await repo.login(
        email: 'TARO@Example.com',
        password: 'password1',
      );
      expect(user.email, 'taro@example.com');
    });

    test('教員は学生しか作れず、教員や管理者は作れない', () async {
      final repo = InMemoryAuthRepository();

      await repo.createUser(creatorRole: UserRole.teacher, user: _student());
      expect(
        () => repo.createUser(creatorRole: UserRole.teacher, user: _teacher()),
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

    test('学生は誰も作れない', () async {
      final repo = InMemoryAuthRepository();

      expect(
        () => repo.createUser(creatorRole: UserRole.student, user: _student()),
        throwsA(isA<UserPermissionDeniedException>()),
      );
    });

    test('パスワードが違う・ユーザーがいないときは同じエラー', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());

      expect(
        () => repo.login(email: 'taro@example.com', password: 'wrong-pass'),
        throwsA(isA<InvalidCredentialsException>()),
      );
      expect(
        () => repo.login(email: 'none@example.com', password: 'password1'),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });

    test('メールアドレス・学籍番号が重複すると作れない', () async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());

      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: _student(email: 'TARO@example.com', number: 'S002'),
        ),
        throwsA(isA<DuplicateEmailException>()),
      );
      expect(
        () => repo.createUser(
          creatorRole: UserRole.admin,
          user: _student(email: 'other@example.com'),
        ),
        throwsA(isA<DuplicateUserNumberException>()),
      );
    });

    test('入力が正しくないと作れない', () async {
      final repo = InMemoryAuthRepository();

      Future<void> create(NewUser user) =>
          repo.createUser(creatorRole: UserRole.admin, user: user);

      expect(
        () => create(
          const NewUser(
            role: UserRole.student,
            email: 'not-an-email',
            password: 'password1',
            lastName: '山田',
            firstName: '太郎',
            number: 'S1',
          ),
        ),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(
          const NewUser(
            role: UserRole.student,
            email: 'a@example.com',
            password: 'short',
            lastName: '山田',
            firstName: '太郎',
            number: 'S1',
          ),
        ),
        throwsA(isA<InvalidUserInputException>()),
      );
      expect(
        () => create(
          const NewUser(
            role: UserRole.student,
            email: 'a@example.com',
            password: 'password1',
            lastName: '',
            firstName: '太郎',
            number: 'S1',
          ),
        ),
        throwsA(isA<InvalidUserInputException>()),
      );
    });
  });

  group('画面', () {
    Future<AuthSession> pumpApp(
      WidgetTester tester,
      InMemoryAuthRepository repo,
    ) async {
      final session = AuthSession(repo);
      await session.initialize();
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: InMemorySubjectRepository(),
          session: session,
        ),
      );
      await tester.pumpAndSettle();
      return session;
    }

    Future<void> login(WidgetTester tester, String email, String password) async {
      await tester.enterText(find.byKey(kLoginEmailKey), email);
      await tester.enterText(find.byKey(kLoginPasswordKey), password);
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();
    }

    testWidgets('ユーザーがいないときは初期管理者の作成になり、作るとログインされる', (tester) async {
      await pumpApp(tester, InMemoryAuthRepository());

      expect(find.text('初期管理者の作成'), findsOneWidget);

      await tester.enterText(find.byKey(kLoginEmailKey), 'admin@example.com');
      await tester.enterText(find.byKey(kLoginPasswordKey), 'password1');
      await tester.enterText(find.byKey(kLoginConfirmKey), 'password1');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('時間割'), findsOneWidget);
      expect(find.textContaining('管理者'), findsWidgets);
    });

    testWidgets('初期管理者のパスワード確認が違うと作れない', (tester) async {
      await pumpApp(tester, InMemoryAuthRepository());

      await tester.enterText(find.byKey(kLoginEmailKey), 'admin@example.com');
      await tester.enterText(find.byKey(kLoginPasswordKey), 'password1');
      await tester.enterText(find.byKey(kLoginConfirmKey), 'different1');
      await tester.tap(find.byKey(kLoginSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('パスワードが一致しません'), findsOneWidget);
      expect(find.text('初期管理者の作成'), findsOneWidget);
    });

    testWidgets('ログイン画面で間違えるとエラーが出て、正しいとホームが開く', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());
      await pumpApp(tester, repo);

      expect(find.text('ログイン'), findsWidgets);

      await login(tester, 'taro@example.com', 'wrong-pass');
      expect(find.text('メールアドレスまたはパスワードが違います'), findsOneWidget);

      await login(tester, 'taro@example.com', 'password1');
      expect(find.text('時間割'), findsOneWidget);
      expect(find.textContaining('山田 太郎'), findsOneWidget);
    });

    testWidgets('学生にはユーザー作成のタブが出ない', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());
      await pumpApp(tester, repo);

      await login(tester, 'taro@example.com', 'password1');

      expect(find.text('ユーザー作成'), findsNothing);
      expect(find.text('ログアウト'), findsOneWidget);
    });

    testWidgets('ログアウトするとログイン画面に戻る', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _student());
      await pumpApp(tester, repo);
      await login(tester, 'taro@example.com', 'password1');

      await tester.tap(find.text('ログアウト'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'ログアウト'));
      await tester.pumpAndSettle();

      expect(find.byKey(kLoginSubmitKey), findsOneWidget);
    });

    testWidgets('教員は学生だけを作成でき、役割の選択肢に教員は出ない', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await pumpApp(tester, repo);
      await login(tester, 't@example.com', 'password1');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();

      expect(find.text('学生'), findsWidgets);
      expect(find.text('教員'), findsNothing);

      await tester.enterText(find.byKey(kNewUserLastNameKey), '鈴木');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '花子');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'S100');
      await tester.enterText(find.byKey(kNewUserEmailKey), 'hanako@example.com');
      await tester.enterText(find.byKey(kNewUserPasswordKey), 'password1');
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('「鈴木 花子」を作成しました'), findsOneWidget);
      final created = await repo.login(
        email: 'hanako@example.com',
        password: 'password1',
      );
      expect(created.role, UserRole.student);
    });

    testWidgets('管理者は教員を選んで作成でき、番号の重複はその場でエラーになる', (tester) async {
      final repo = InMemoryAuthRepository();
      await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      await repo.createUser(creatorRole: UserRole.admin, user: _teacher());
      await pumpApp(tester, repo);
      await login(tester, 'admin@example.com', 'password1');

      await tester.tap(find.text('ユーザー作成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('教員'));
      await tester.pumpAndSettle();

      expect(find.text('教員番号'), findsOneWidget);

      await tester.enterText(find.byKey(kNewUserLastNameKey), '田中');
      await tester.enterText(find.byKey(kNewUserFirstNameKey), '次郎');
      await tester.enterText(find.byKey(kNewUserNumberKey), 'T001');
      await tester.enterText(find.byKey(kNewUserEmailKey), 'jiro@example.com');
      await tester.enterText(find.byKey(kNewUserPasswordKey), 'password1');
      await tester.ensureVisible(find.byKey(kNewUserSubmitKey));
      await tester.tap(find.byKey(kNewUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('番号「T001」は既に登録されています'), findsOneWidget);
    });
  });
}
