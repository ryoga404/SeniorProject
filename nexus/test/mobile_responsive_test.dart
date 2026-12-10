import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/classroom_status_screen.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_create_screen.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_group_dialog.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/notification/notification_center.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/notification/system_notifier.dart';
import 'package:nexus/features/records/attendance_screen.dart';
import 'package:nexus/features/records/records_repository.dart';
import 'package:nexus/features/school_class/class_form_screen.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/settings/attendance_settings.dart';
import 'package:nexus/features/settings/feature_settings.dart';
import 'package:nexus/features/settings/grade_settings.dart';
import 'package:nexus/features/settings/settings_screen.dart';
import 'package:nexus/features/shell/mobile_more_menu.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_form_screen.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';
import 'package:nexus/features/timetable/timetable_screen.dart';
import 'package:nexus/main.dart';

void _usePhoneViewport(WidgetTester tester, {Size size = const Size(360, 640)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _wrapWithMedia(
  Widget child, {
  double keyboardHeight = 0,
  double textScale = 1.0,
}) {
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          viewInsets: EdgeInsets.only(bottom: keyboardHeight),
          textScaler: TextScaler.linear(textScale),
        ),
        child: child,
      ),
    ),
  );
}

void main() {
  group('スマホ画面（360×640）レスポンシブ＆操作性検証', () {
    testWidgets('HomeScreen は単一 AppBar＋ボトムナビで主要画面へ切替でき、二重 AppBar にならない',
        (tester) async {
      _usePhoneViewport(tester);

      final authRepo = InMemoryAuthRepository();
      final session = AuthSession(authRepo);
      await session.initialize();
      await session.setUpAdmin('admin@example.com', 'password123');

      final notifRepo = InMemoryNotificationRepository();
      final notifCenter = NotificationCenter(
        repository: notifRepo,
        systemNotifier: const NoopSystemNotifier(),
        session: session,
      );
      addTearDown(notifCenter.dispose);

      final chatCenter = ChatCenter(
        repository: InMemoryChatRepository(),
        notifications: notifRepo,
        session: session,
        notificationCenter: notifCenter,
      );
      addTearDown(chatCenter.dispose);

      final classRepo = InMemoryClassRepository();
      final subjectRepo = InMemorySubjectRepository();
      final appRepo = InMemoryApplicationRepository();

      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjectRepo,
          classRepository: classRepo,
          applicationRepository: appRepo,
          session: session,
          notificationRepository: notifRepo,
          notificationCenter: notifCenter,
          chatCenter: chatCenter,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);

      // ボトムナビからチャット・時間割・通知へ切り替え（いずれも単一 AppBar）
      for (final label in ['チャット', '時間割', '通知']) {
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(label),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(AppBar),
          findsOneWidget,
          reason: '$label画面で二重 AppBar が発生しないこと',
        );
      }

      // 「その他」メニューから「クラス」「ユーザー一覧」を開いても単一 AppBar（ハンバーガー・ドロワーはない）
      expect(find.byIcon(Icons.menu), findsNothing);
      Future<void> openMoreMenu() async {
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('その他'),
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder inMoreMenu(String label) => find.descendant(
            of: find.byType(MobileMoreMenu),
            matching: find.text(label),
          );

      await openMoreMenu();
      expect(find.byKey(kMobileMoreMenuKey), findsOneWidget);
      await tester.tap(inMoreMenu('クラス'));
      await tester.pumpAndSettle();
      expect(find.byKey(kMobileMoreMenuKey), findsNothing,
          reason: '項目を選ぶとメニューは閉じる');
      expect(find.byType(AppBar), findsOneWidget);

      await openMoreMenu();
      await tester.tap(inMoreMenu('ユーザー一覧'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);

      // 「その他」をもう一度押すと閉じる
      await openMoreMenu();
      expect(find.byKey(kMobileMoreMenuKey), findsOneWidget);
      await openMoreMenu();
      expect(find.byKey(kMobileMoreMenuKey), findsNothing);
    });

    testWidgets('TimetableScreen は 360px 週間表示でもオーバーフローせず、キーボード模擬の編集も崩れない',
        (tester) async {
      _usePhoneViewport(tester);

      final classRepo = InMemoryClassRepository();
      await classRepo.addCourse(
        const Course(id: 'IS', name: '情報システム科', years: 2),
      );
      final year = DateTime.now().year;
      await classRepo.create(
        SchoolClass(
          id: 'IS1A-$year',
          name: 'IS1A',
          year: year,
          courseId: 'IS',
          grade: 1,
        ),
      );
      final subjectRepo = InMemorySubjectRepository();
      await subjectRepo.create(
        Subject(
          id: 'SUB1',
          name: 'プログラミング基礎演習',
          department: '情報システム科',
          term: Term.values.first,
          grade: 1,
        ),
      );
      final ttRepo = InMemoryTimetableRepository(
        classRepository: classRepo,
        subjectRepository: subjectRepo,
      );
      final today = timetableDateOnly(DateTime.now());
      await ttRepo.save(
        TimetableEntry(
          classId: 'IS1A-$year',
          date: today,
          period: 1,
          subjectId: 'SUB1',
          subjectName: 'プログラミング基礎演習',
          teacher: '山田太郎',
          room: '301コンピュータ実習室',
          notice: '持ち物あり',
          isPersonal: true,
        ),
      );

      await tester.pumpWidget(
        _wrapWithMedia(
          TimetableScreen(
            repository: ttRepo,
            classRepository: classRepo,
            subjectRepository: subjectRepo,
            canEdit: true,
            embedded: true,
          ),
          textScale: 1.15,
        ),
      );
      await tester.pumpAndSettle();

      // 初期表示は週間ビュー（案B）で横スクロール可能＆ヘッダーは1段コンパクト
      expect(find.text('プログラミング基礎演習'), findsOneWidget);
      expect(find.text('週間'), findsOneWidget);
      // 1タップで日別表示へ切替・週間表示へ復帰できる
      await tester.tap(find.text('週間'));
      await tester.pumpAndSettle();
      expect(find.text('日別'), findsOneWidget);
      await tester.tap(find.text('日別'));
      await tester.pumpAndSettle();
      expect(find.text('週間'), findsOneWidget);

      // 編集モードへ切替えて空きコマをタップ → フルスクリーン編集ダイアログが開く
      await tester.tap(find.text('編集'));
      await tester.pumpAndSettle();
      expect(find.text('完了'), findsOneWidget);
      final monday = timetableDateOf(today, TimetableDay.monday);
      await tester.tap(find.byKey(timetableCellKey('IS1A-$year', monday, 2)));
      await tester.pumpAndSettle();
      expect(find.text('登録する'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ChatScreen の新規会話・グループ名編集は 360px＋キーボード展開でもオーバーフローしない',
        (tester) async {
      _usePhoneViewport(tester);

      final authRepo = InMemoryAuthRepository();
      await authRepo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password123',
      );
      final u1 = await authRepo.createUser(
        creatorRole: UserRole.admin,
        user: const NewUser(
          role: UserRole.student,
          email: 's1@example.com',
          lastName: '山田',
          firstName: '太郎',
          lastNameKana: 'やまだ',
          firstNameKana: 'たろう',
          number: 'S001',
          gender: '男性',
          address: '東京都千代田区1-1',
          birthDate: '20050401',
          phone2: '09011112222',
        ),
      );
      final u2 = await authRepo.createUser(
        creatorRole: UserRole.admin,
        user: const NewUser(
          role: UserRole.student,
          email: 's2@example.com',
          lastName: '鈴木',
          firstName: '花子',
          lastNameKana: 'すずき',
          firstNameKana: 'はなこ',
          number: 'S002',
          gender: '女性',
          address: '東京都千代田区1-2',
          birthDate: '20050502',
          phone2: '09033334444',
        ),
      );

      final session = AuthSession(authRepo);
      await session.initialize();
      final admin = (await authRepo.allUsers()).firstWhere((u) => u.role.isAdmin);

      final chatRepo = InMemoryChatRepository();
      final groupId = await chatRepo.createGroupRoom(
        creatorId: admin.id,
        name: '卒業制作プロジェクト連絡グループ',
        memberIds: [u1.id, u2.id],
      );
      await chatRepo.send(
        roomId: groupId,
        senderId: admin.id,
        body: 'よろしくお願いします',
      );
      final notifRepo = InMemoryNotificationRepository();
      final chatCenter = ChatCenter(
        repository: chatRepo,
        notifications: notifRepo,
        session: session,
      );
      addTearDown(chatCenter.dispose);

      await tester.pumpWidget(
        _wrapWithMedia(
          ChatScreen(
            chat: chatCenter,
            user: admin,
            loadUsers: authRepo.allUsers,
          ),
          keyboardHeight: 280,
        ),
      );
      await tester.pumpAndSettle();

      // 新規会話ダイアログをキーボード表示模擬で開いてもオーバーフローしない
      await tester.tap(find.byKey(kChatNewButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('新しい会話'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      // グループ会話→グループ情報→グループ名編集モードでもオーバーフローしない
      await tester.tap(find.byKey(chatRoomTileKey(groupId)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatGroupInfoOpenKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatGroupNameEditKey));
      await tester.pumpAndSettle();
      expect(find.byKey(kChatGroupNameFieldKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AttendanceManagementScreen は 15名以上でも縦スクロールできボトムシートが溢れない',
        (tester) async {
      _usePhoneViewport(tester);

      const teacher = AppUser(
        id: 't1',
        email: 'teacher@example.com',
        role: UserRole.teacher,
        displayName: '担当教員',
        number: 'T001',
      );
      final classRepo = InMemoryClassRepository();
      await classRepo.addCourse(
        const Course(id: 'IS', name: '情報システム科', years: 2),
      );
      final cls = SchoolClass(
        id: 'C1',
        name: 'IS1A',
        year: DateTime.now().year,
        courseId: 'IS',
        grade: 1,
        createdBy: teacher.id,
      );
      await classRepo.create(cls);
      final roomRepo = InMemoryClassRoomRepository(classRepository: classRepo);
      for (var i = 1; i <= 15; i++) {
        await roomRepo.addMember(
          classId: cls.id,
          userId: 'stu-$i',
          displayName: 'テスト学生$i',
          role: UserRole.student,
        );
      }

      final subjectRepo = InMemorySubjectRepository();
      final ttRepo = InMemoryTimetableRepository(
        classRepository: classRepo,
        subjectRepository: subjectRepo,
      );

      await tester.pumpWidget(
        _wrapWithMedia(
          AttendanceManagementScreen(
            records: InMemoryAcademicRecordsRepository(),
            classRooms: roomRepo,
            subjects: subjectRepo,
            timetable: ttRepo,
            classRepository: classRepo,
            user: teacher,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 15名いてもオーバーフローせず、末尾の学生まで縦スクロールでき、ボトムシートが溢れず開く
      expect(find.text('テスト学生1'), findsOneWidget);
      await tester.ensureVisible(find.text('テスト学生15'));
      await tester.pumpAndSettle();
      expect(find.text('テスト学生15'), findsOneWidget);
      await tester.ensureVisible(find.text('未登録').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('未登録').last);
      await tester.pumpAndSettle();
      expect(find.text('出席'), findsOneWidget);
      expect(find.text('公欠'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ClassroomStatusScreen は週送りしても ScrollController 共有エラーが出ない',
        (tester) async {
      _usePhoneViewport(tester);

      final repo = InMemoryApplicationRepository();
      await repo.addClassroom(name: '第1コンピュータ実習室（本館3階）', createdBy: 'admin');

      await tester.pumpWidget(
        _wrapWithMedia(
          Scaffold(
            body: ClassroomStatusScreen(
              repository: repo,
              creatorUserId: 'admin',
              canManage: true,
              canManageBlockedSlots: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('次の週'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('前の週'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen 5タブ・成績設定・SubjectForm・ClassForm・UserCreate が 360px+拡大文字で崩れない',
        (tester) async {
      _usePhoneViewport(tester);

      // 1. SettingsScreen (5 tabs + grade settings)
      await tester.pumpWidget(
        _wrapWithMedia(
          SettingsScreen(
            settings: FeatureSettings(),
            attendanceSettings: AttendanceSettings(),
            gradeSettings: GradeSettings(),
            academicSettings: AcademicSettings(),
            applicationRepository: InMemoryApplicationRepository(),
            approvalActorUserId: 'admin',
          ),
          textScale: 1.2,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('成績設定'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 2. SubjectFormScreen (ChoiceChip化)
      await tester.pumpWidget(
        _wrapWithMedia(
          SubjectFormScreen(
            repository: InMemorySubjectRepository(),
            loadDepartments: () async => ['非常に長い学科名情報システムエンジニアリング専攻'],
          ),
          textScale: 1.2,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 3. ClassFormScreen
      final classRepo = InMemoryClassRepository();
      await classRepo.addCourse(const Course(id: 'C1', name: '情報科', years: 4));
      await tester.pumpWidget(
        _wrapWithMedia(
          ClassFormScreen(repository: classRepo),
          textScale: 1.2,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 4. UserCreateScreen pushed from another route -> AppBar with Back button
      final authRepo = InMemoryAuthRepository();
      const admin = AppUser(
        id: 'admin',
        email: 'admin@example.com',
        role: UserRole.admin,
        displayName: '管理者',
      );
      await tester.pumpWidget(
        _wrapWithMedia(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => UserCreateScreen(
                        repository: authRepo,
                        creator: admin,
                        classRepository: classRepo,
                      ),
                    ),
                  ),
                  child: const Text('開く'),
                ),
              ),
            ),
          ),
          textScale: 1.15,
        ),
      );
      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
