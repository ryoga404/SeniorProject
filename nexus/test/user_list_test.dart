import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/otp.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_list_screen.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';
import 'package:nexus/home_screen.dart';

NewUser _student({
  String email = 'student@example.com',
  String number = 'S001',
  String lastName = '山田',
  String firstName = '太郎',
}) =>
    NewUser(
      role: UserRole.student,
      email: email,
      lastName: lastName,
      firstName: firstName,
      lastNameKana: 'やまだ',
      firstNameKana: 'たろう',
      number: number,
      gender: '男性',
      address: '群馬県太田市1-2-3',
      birthDate: '20050401',
      phone2: '09012345678',
    );

NewUser _teacher({
  UserRole role = UserRole.teacher,
  String email = 'teacher@example.com',
  String number = 'T001',
  String lastName = '佐藤',
  String firstName = '先生',
}) =>
    NewUser(
      role: role,
      email: email,
      password: 'password1',
      lastName: lastName,
      firstName: firstName,
      lastNameKana: 'さとう',
      firstNameKana: 'せんせい',
      number: number,
      gender: '女性',
      address: '群馬県太田市4-5-6',
      birthDate: '19800315',
      phone2: '08011112222',
    );

void main() {
  group('allUsers リポジトリ契約テスト', () {
    void testAllUsers(String label, Future<AuthRepository> Function() openRepo) {
      group(label, () {
        late AuthRepository repo;
        late AppUser admin;
        late AppUser teacher;
        late AppUser student;

        setUp(() async {
          repo = await openRepo();
          admin = await repo.createInitialAdmin(
            email: 'admin@example.com',
            password: 'password1',
          );
          teacher = await repo.createUser(
            creatorRole: UserRole.admin,
            user: _teacher(),
          );
          student = await repo.createUser(
            creatorRole: UserRole.admin,
            user: _student(),
          );
        });

        test('全ユーザーがロールのレベル順（管理者 > 教員 > 学生）で取得できる', () async {
          final users = await repo.allUsers();
          expect(users.length, 3);

          // 管理者
          expect(users[0].id, admin.id);
          expect(users[0].role, UserRole.admin);
          expect(users[0].email, 'admin@example.com');
          expect(users[0].displayName, 'admin@example.com');
          expect(users[0].number, isNull);

          // 教員
          expect(users[1].id, teacher.id);
          expect(users[1].role, UserRole.teacher);
          expect(users[1].displayName, '佐藤 先生');
          expect(users[1].number, 'T001');

          // 学生
          expect(users[2].id, student.id);
          expect(users[2].role, UserRole.student);
          expect(users[2].displayName, '山田 太郎');
          expect(users[2].number, 'S001');
        });
      });
    }

    testAllUsers('InMemoryAuthRepository', () async => InMemoryAuthRepository());
  });

  group('UserListScreen ウィジェットテスト', () {
    late InMemoryAuthRepository repo;
    late AppUser admin;
    late AppUser teacher;
    late AppUser student;

    setUp(() async {
      repo = InMemoryAuthRepository();
      admin = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      teacher = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _teacher(email: 'sato@example.com', number: 'T001'),
      );
      student = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _student(email: 'yamada@example.com', number: 'S001'),
      );
    });

    Widget createScreen({required AppUser currentUser}) {
      return MaterialApp(
        home: UserListScreen(
          repository: repo,
          currentUser: currentUser,
        ),
      );
    }

    testWidgets('初期表示で全ユーザーが表示される', (tester) async {
      await tester.pumpWidget(createScreen(currentUser: admin));
      await tester.pumpAndSettle();

      expect(find.text('ユーザー一覧'), findsOneWidget);
      expect(find.text('admin@example.com'), findsNothing);
      expect(find.text('****'), findsNWidgets(3));
      expect(find.text('佐藤 先生'), findsOneWidget);
      expect(find.text('山田 太郎'), findsOneWidget);
      expect(find.text('教員番号: T001'), findsOneWidget);
      expect(find.text('学籍番号: S001'), findsOneWidget);
    });

    testWidgets('検索バーでキーワード絞り込みができる', (tester) async {
      await tester.pumpWidget(createScreen(currentUser: admin));
      await tester.pumpAndSettle();

      // 名前で検索
      await tester.enterText(find.byKey(kUserListSearchKey), '山田');
      await tester.pumpAndSettle();

      expect(find.text('山田 太郎'), findsOneWidget);
      expect(find.text('佐藤 先生'), findsNothing);
      expect(find.text('admin@example.com'), findsNothing);

      // 番号で検索
      await tester.enterText(find.byKey(kUserListSearchKey), 'T001');
      await tester.pumpAndSettle();

      expect(find.text('山田 太郎'), findsNothing);
      expect(find.text('佐藤 先生'), findsOneWidget);

      // クリア
      await tester.enterText(find.byKey(kUserListSearchKey), '');
      await tester.pumpAndSettle();

      expect(find.text('山田 太郎'), findsOneWidget);
      expect(find.text('佐藤 先生'), findsOneWidget);
    });

    testWidgets('ロールチップで分類別に絞り込みができる', (tester) async {
      await tester.pumpWidget(createScreen(currentUser: admin));
      await tester.pumpAndSettle();

      // 教員チップを選択
      await tester.tap(find.byKey(kUserListCategoryTeacherKey));
      await tester.pumpAndSettle();

      expect(find.text('佐藤 先生'), findsOneWidget);
      expect(find.text('山田 太郎'), findsNothing);
      expect(find.text('admin@example.com'), findsNothing);

      // 学生チップを選択
      await tester.tap(find.byKey(kUserListCategoryStudentKey));
      await tester.pumpAndSettle();

      expect(find.text('山田 太郎'), findsOneWidget);
      expect(find.text('佐藤 先生'), findsNothing);

      // 管理者チップを選択
      await tester.tap(find.byKey(kUserListCategoryAdminKey));
      await tester.pumpAndSettle();

      expect(find.text('admin@example.com'), findsNothing);
      expect(find.text('****'), findsOneWidget);
      expect(find.text('佐藤 先生'), findsNothing);
      expect(find.text('山田 太郎'), findsNothing);
    });

    testWidgets('ユーザーカードをタップすると詳細シートが表示され、閉じるボタンで閉じる', (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createScreen(currentUser: admin));
      await tester.pumpAndSettle();

      // 学生のカードをタップ
      await tester.tap(find.byKey(userListTileKey(student.id)));
      await tester.pumpAndSettle();

      // 詳細シートの内容確認
      expect(find.text('基本情報'), findsOneWidget);
      expect(find.text('アカウント情報'), findsOneWidget);
      expect(find.text('S001'), findsOneWidget);
      expect(find.text('やまだ たろう'), findsOneWidget);
      expect(find.text('群馬県太田市1-2-3'), findsNothing);
      expect(find.text('09012345678'), findsNothing);
      expect(find.text('yamada@example.com'), findsNothing);
      expect(find.text('ユーザーID'), findsNothing);
      expect(find.text(student.id), findsNothing);

      final detailScrollable = find
          .descendant(
            of: find.byType(DraggableScrollableSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> reveal(String label, String value) async {
        final button = find.byTooltip('$labelを表示');
        await tester.scrollUntilVisible(
          button,
          100,
          scrollable: detailScrollable,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text(value), findsOneWidget);
      }

      await reveal('住所', '群馬県太田市1-2-3');
      await reveal('ログイン用', 'yamada@example.com');

      // 閉じるボタンをタップ
      await tester.drag(detailScrollable, const Offset(0, 1000));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.text('基本情報'), findsNothing);
    });
  });

  group('HomeScreen のユーザー一覧タブ表示テスト', () {
    late InMemoryAuthRepository repo;
    late AppUser admin;
    late AppUser student;

    setUp(() async {
      repo = InMemoryAuthRepository();
      admin = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      student = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _student(),
      );
    });

    testWidgets('管理者でログイン時は「ユーザー一覧」タブが表示される', (tester) async {
      final session = AuthSession(repo, sender: const DebugOtpSender());
      await session.loginWithEmail(admin.email);
      final classRepo = InMemoryClassRepository();
      final subjectRepo = InMemorySubjectRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            subjectRepository: subjectRepo,
            timetableRepository: InMemoryTimetableRepository(
              classRepository: classRepo,
              subjectRepository: subjectRepo,
            ),
            classRepository: classRepo,
            classRoomRepository: InMemoryClassRoomRepository(),
            session: session,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(kHomeTabUserListKey), findsOneWidget);
      expect(find.text('ユーザー一覧'), findsOneWidget);
    });

    testWidgets('ログアウト確認ダイアログからキャンセルとログアウトを選べる', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final session = AuthSession(repo, sender: const DebugOtpSender());
      await session.loginWithEmail(admin.email);
      final classRepo = InMemoryClassRepository();
      final subjectRepo = InMemorySubjectRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            subjectRepository: subjectRepo,
            timetableRepository: InMemoryTimetableRepository(
              classRepository: classRepo,
              subjectRepository: subjectRepo,
            ),
            classRepository: classRepo,
            classRoomRepository: InMemoryClassRoomRepository(),
            session: session,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final accountName = find.text(admin.displayName).last;
      await tester.tap(accountName);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kHomeLogoutKey));
      await tester.pumpAndSettle();

      expect(find.text('ログアウトしますか？'), findsOneWidget);
      expect(
        find.text('ログアウトすると、次回は再度ログインが必要です。'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(OutlinedButton, 'キャンセル'));
      await tester.pumpAndSettle();
      expect(session.currentUser, isNotNull);

      await tester.tap(find.text(admin.displayName).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kHomeLogoutKey));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'ログアウト'));
      await tester.pumpAndSettle();

      expect(session.currentUser, isNull);
    });

    testWidgets('学生でログイン時は「ユーザー一覧」タブが表示されない', (tester) async {
      final session = AuthSession(repo, sender: const DebugOtpSender());
      await session.loginWithEmail(student.email);
      final classRepo = InMemoryClassRepository();
      final subjectRepo = InMemorySubjectRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            subjectRepository: subjectRepo,
            timetableRepository: InMemoryTimetableRepository(
              classRepository: classRepo,
              subjectRepository: subjectRepo,
            ),
            classRepository: classRepo,
            classRoomRepository: InMemoryClassRoomRepository(),
            session: session,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(kHomeTabUserListKey), findsNothing);
      expect(find.text('ユーザー一覧'), findsNothing);
    });
  });
}
