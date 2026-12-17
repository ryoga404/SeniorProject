import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/login_screen.dart';
import 'package:nexus/features/auth/otp.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/notification/notification_center.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/notification/system_notifier.dart';
import 'package:nexus/features/shell/app_sidebar.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';

/// 送ったメールの代わりに、コードを覚えておくテスト用の送信役
class _CapturingSender implements OtpSender {
  String? lastCode;

  @override
  Future<void> send({required String to, required String code}) async {
    lastCode = code;
  }
}

NewUser _teacherInput(UserRole role, String email, String number) => NewUser(
  role: role,
  email: email,
  password: 'password1',
  lastName: '佐藤',
  firstName: '先生',
  lastNameKana: 'さとう',
  firstNameKana: 'せんせい',
  number: number,
  gender: '女性',
  address: '群馬県太田市あいう町4-5-6',
  birthDate: '19800315',
  phone2: '08011112222',
);

/// [user] を作ってログインし、ホーム画面（幅が広いのでサイドバーが常時出る）まで進める
Future<void> _loginAs(WidgetTester tester, NewUser user) async {
  final repo = InMemoryAuthRepository();
  await repo.createInitialAdmin(
    email: 'admin@example.com',
    password: 'password1',
  );
  await repo.createUser(creatorRole: UserRole.admin, user: user);
  final sender = _CapturingSender();
  final session = AuthSession(repo, sender: sender);
  await session.initialize();
  await session.selectInstitutionCode('EDCKCS01');
  await tester.pumpWidget(
    NexusApp(subjectRepository: InMemorySubjectRepository(), session: session),
  );
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(kLoginEmailKey), user.email);
  await tester.tap(find.byKey(kLoginSubmitKey));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(kLoginCodeKey), sender.lastCode!);
  await tester.tap(find.byKey(kLoginSubmitKey));
  await tester.pumpAndSettle();
}

/// サイドバーの項目名を、上から順に
List<String> _sidebarLabels(WidgetTester tester) => [
  for (final item in tester.widgetList<SidebarItem>(find.byType(SidebarItem)))
    item.label,
];

/// 「その他機能」を開く
Future<void> _expandOther(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(SidebarAccordion),
      matching: find.text('その他機能'),
    ),
  );
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder).dy;

void main() {
  testWidgets('管理者はホーム・チャット・通知・時間割を使えず、下部メニューはユーザー一覧とその他だけ', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = AuthSession(InMemoryAuthRepository());
    await session.initialize();
    await session.setUpAdmin('admin@example.com', 'password123');
    final center = NotificationCenter(
      repository: InMemoryNotificationRepository(),
      systemNotifier: const NoopSystemNotifier(),
      session: session,
    );
    addTearDown(center.dispose);

    await tester.pumpWidget(
      NexusApp(
        subjectRepository: InMemorySubjectRepository(),
        session: session,
        notificationCenter: center,
      ),
    );
    await tester.pumpAndSettle();

    Finder inBottomNav(String label) => find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        );

    expect(find.byIcon(Icons.menu), findsNothing);
    // 管理者の最初の画面はユーザー一覧。ホーム・チャット・時間割・通知はない
    expect(inBottomNav('ユーザー一覧'), findsOneWidget);
    expect(inBottomNav('その他'), findsOneWidget);
    expect(inBottomNav('ホーム'), findsNothing);
    expect(inBottomNav('チャット'), findsNothing);
    expect(inBottomNav('時間割'), findsNothing);
    expect(inBottomNav('通知'), findsNothing);
  });

  group('サイドバー', () {
    testWidgets('教員（就職）は、ホーム・チャット・時間割・通知と、その他機能（各種申請・設定）、ログアウトだけ', (
      tester,
    ) async {
      await _loginAs(
        tester,
        _teacherInput(UserRole.careerTeacher, 'career@example.com', 'T100'),
      );

      // 「その他機能」を開く前: ログアウトは「その他機能」の外にある
      expect(_sidebarLabels(tester), [
        'ホーム',
        'チャット',
        '時間割',
        '通知',
        'ログアウト',
      ]);

      await _expandOther(tester);

      expect(_sidebarLabels(tester), [
        'ホーム',
        'チャット',
        '時間割',
        '通知',
        '各種申請',
        '設定',
        'ログアウト',
      ]);
    });

    testWidgets('ログアウトは「その他機能」の中ではなく、その下に置かれる', (tester) async {
      await _loginAs(
        tester,
        _teacherInput(UserRole.careerTeacher, 'career@example.com', 'T100'),
      );
      final logout = find.widgetWithText(SidebarItem, 'ログアウト');

      // 閉じているとき
      expect(
        _top(tester, logout),
        greaterThan(_top(tester, find.byType(SidebarAccordion))),
      );

      // 開いているとき（開いた項目の、さらに下）
      await _expandOther(tester);
      expect(
        _top(tester, logout),
        greaterThan(_top(tester, find.widgetWithText(SidebarItem, '設定'))),
      );
      // ログアウトは、開閉する「その他機能」の子ではない
      expect(
        find.descendant(
          of: find.byType(SidebarAccordion),
          matching: find.widgetWithText(SidebarItem, 'ログアウト'),
        ),
        findsNothing,
      );
    });

    testWidgets('教員（通常）は、科目・クラス・学科・出席成績・ユーザー作成も使える', (tester) async {
      await _loginAs(
        tester,
        _teacherInput(UserRole.teacher, 'teacher@example.com', 'T200'),
      );
      await _expandOther(tester);

      expect(_sidebarLabels(tester), [
        'ホーム',
        'チャット',
        '時間割',
        '通知',
        '科目',
        'クラス',
        '学科',
        '各種申請',
        '出席・成績',
        'ユーザー作成',
        '設定',
        'ログアウト',
      ]);
    });
  });
}
