import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/notification/app_notification.dart';
import 'package:nexus/features/notification/notification_center.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/notification/notifications_screen.dart';
import 'package:nexus/features/notification/system_notifier.dart';
import 'package:nexus/features/notification/timetable_change_notifier.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';
import 'package:nexus/features/timetable/timetable_screen.dart';
import 'package:nexus/main.dart';

const _course = Course(id: 'IS', name: '情報システム科', years: 3);

const _subjects = [
  Subject(
    id: 'NW',
    name: 'ネットワーク',
    term: Term.firstHalf,
    grade: 1,
    department: '情報システム科',
  ),
];

final _class = SchoolClass(
  id: 'A',
  year: currentSchoolYear(),
  courseId: 'IS',
  grade: 1,
  name: '1年A組',
);

final _today = timetableDateOnly(DateTime.now());

TimetableEntry _entry({
  String room = 'A101',
  String notice = '',
  bool isExam = false,
  String classId = 'A',
}) => TimetableEntry(
  classId: classId,
  date: _today,
  period: 1,
  subjectId: 'NW',
  subjectName: 'ネットワーク',
  teacher: '山田太郎',
  room: room,
  notice: notice,
  isExam: isExam,
);

NewNotification _newFor(
  String userId, {
  String title = 'お知らせ',
  String? classId,
}) =>
    NewNotification(
      userId: userId,
      classId: classId,
      kind: NotificationKind.timetableUpdated,
      title: title,
      body: '本文',
    );

void main() {
  group('InMemoryNotificationRepository', () {
    late InMemoryNotificationRepository repository;

    setUp(() => repository = InMemoryNotificationRepository());

    test('受信者ごとに保存され、新しい順に返る', () async {
      await repository.addAll([_newFor('u1', title: '1件目')]);
      await repository.addAll([
        _newFor('u1', title: '2件目'),
        _newFor('u2', title: '他人宛て'),
      ]);

      final mine = await repository.forUser('u1');
      expect(mine.map((n) => n.title), ['2件目', '1件目']);
      expect(await repository.unreadCount('u1'), 2);
      expect(await repository.unreadCount('u2'), 1);
    });

    test('既読にすると未読数が減り、他人の通知は既読にならない', () async {
      await repository.addAll([_newFor('u1'), _newFor('u2')]);
      final mine = (await repository.forUser('u1')).single;
      final others = (await repository.forUser('u2')).single;

      // 他人宛ての通知は、別のユーザーとしては既読にできない
      await repository.markRead(others.id, userId: 'u1');
      expect(await repository.unreadCount('u2'), 1);

      await repository.markRead(mine.id, userId: 'u1');
      expect(await repository.unreadCount('u1'), 0);
      expect((await repository.forUser('u1')).single.isRead, isTrue);
    });

    test('すべて既読にできる', () async {
      await repository.addAll([_newFor('u1'), _newFor('u1'), _newFor('u2')]);

      await repository.markAllRead('u1');

      expect(await repository.unreadCount('u1'), 0);
      expect(await repository.unreadCount('u2'), 1);
    });

    test('既読通知だけを本人宛てから削除する', () async {
      await repository.addAll([
        _newFor('u1', title: '既読'),
        _newFor('u1', title: '未読'),
        _newFor('u2', title: '他人の既読'),
      ]);
      final mine = await repository.forUser('u1');
      final theirs = (await repository.forUser('u2')).single;
      await repository.markRead(
        mine.firstWhere((n) => n.title == '既読').id,
        userId: 'u1',
      );
      await repository.markRead(theirs.id, userId: 'u2');

      await repository.deleteRead('u1');

      expect((await repository.forUser('u1')).map((n) => n.title), ['未読']);
      expect((await repository.forUser('u2')).map((n) => n.title), ['他人の既読']);
    });

    test('OSの通知として表示済みにすると、未配信から外れる（既読とは別）', () async {
      await repository.addAll([_newFor('u1'), _newFor('u1')]);
      final pending = await repository.undelivered('u1');
      expect(pending, hasLength(2));

      await repository.markDelivered([pending.first.id]);

      expect((await repository.undelivered('u1')).map((n) => n.id), [
        pending.last.id,
      ]);
      // 表示しても未読のまま
      expect(await repository.unreadCount('u1'), 2);
    });
  });

  group('TimetableChangeNotifier', () {
    late InMemoryClassRoomRepository rooms;
    late InMemoryNotificationRepository notifications;
    late TimetableChangeNotifier notifier;

    setUp(() async {
      final classes = InMemoryClassRepository(
        courses: [_course],
        classes: [_class],
      );
      rooms = InMemoryClassRoomRepository(classRepository: classes);
      notifications = InMemoryNotificationRepository();
      notifier = TimetableChangeNotifier(
        classRoomRepository: rooms,
        classRepository: classes,
        notifications: notifications,
      );
      for (final id in ['u1', 'u2', 'teacher']) {
        await rooms.addMember(
          classId: 'A',
          userId: id,
          displayName: id,
          role: id == 'teacher' ? UserRole.admin : UserRole.student,
        );
      }
    });

    test('授業を追加すると、クラスのメンバー全員に「追加」の通知が作られる', () async {
      final count = await notifier.notifySaved(entry: _entry());

      expect(count, 3);
      for (final id in ['u1', 'u2', 'teacher']) {
        final mine = await notifications.forUser(id);
        expect(mine, hasLength(1));
        expect(mine.single.kind, NotificationKind.timetableAdded);
        expect(mine.single.title, '時間割が追加されました');
        expect(mine.single.classId, 'A');
      }
    });

    test('本文にクラス名・日時・科目・教室が入る', () async {
      await notifier.notifySaved(
        entry: _entry(notice: '教科書を持参', isExam: true),
      );

      final body = (await notifications.forUser('u1')).single.body;
      expect(body, contains('情報システム科 1年A組'));
      expect(body, contains('1限'));
      expect(body, contains('ネットワーク'));
      expect(body, contains('A101'));
      expect(body, contains('科目試験'));
      expect(body, contains('教科書を持参'));
    });

    test('状態マーカーは通知で状態表示になり、メモ本文には出ない', () async {
      await notifier.notifySaved(
        entry: _entry(
          notice: const TimetableNotice(
            isCancelled: true,
            isClassroomChanged: true,
            message: '通常メモ',
          ).storedValue,
        ),
      );

      final body = (await notifications.forUser('u1')).single.body;
      expect(body, contains('【休講】'));
      expect(body, contains('【教室変更】'));
      expect(body, contains('通常メモ'));
      expect(body, isNot(contains('【状態:休講】')));
      expect(body, isNot(contains('【状態:教室変更】')));
    });

    test('更新すると「更新」の通知になる', () async {
      await notifier.notifySaved(
        entry: _entry(room: 'B202'),
        previous: _entry(room: 'A101'),
      );

      final n = (await notifications.forUser('u1')).single;
      expect(n.kind, NotificationKind.timetableUpdated);
      expect(n.title, '時間割が更新されました');
      expect(n.body, contains('B202'));
    });

    test('操作した本人には通知しない', () async {
      final count = await notifier.notifySaved(
        entry: _entry(),
        actorId: 'teacher',
      );

      expect(count, 2);
      expect(await notifications.forUser('teacher'), isEmpty);
      expect(await notifications.forUser('u1'), hasLength(1));
    });

    test('内容が変わっていない更新（保存し直しただけ）は通知しない', () async {
      final count = await notifier.notifySaved(
        entry: _entry(),
        previous: _entry(),
      );

      expect(count, 0);
      expect(await notifications.forUser('u1'), isEmpty);
    });

    test('クラスに所属していないユーザーには通知しない', () async {
      await notifier.notifySaved(entry: _entry());

      expect(await notifications.forUser('outsider'), isEmpty);
    });

    test('メンバーがいないクラスでは何も作らない', () async {
      final count = await notifier.notifySaved(entry: _entry(classId: 'Z'));

      expect(count, 0);
    });
  });

  group('NotificationCenter', () {
    late InMemoryAuthRepository auth;
    late AuthSession session;
    late InMemoryNotificationRepository repository;
    late RecordingSystemNotifier system;
    late NotificationCenter center;

    Future<String> logIn() async {
      await session.initialize();
      await session.setUpAdmin('admin@example.com', 'password123');
      return session.currentUser!.id;
    }

    NotificationCenter createCenter() => NotificationCenter(
      repository: repository,
      systemNotifier: system,
      session: session,
    );

    setUp(() {
      auth = InMemoryAuthRepository();
      session = AuthSession(auth);
      repository = InMemoryNotificationRepository();
      system = RecordingSystemNotifier();
      center = createCenter();
    });

    tearDown(() => center.dispose());

    test('ログインしている間だけ、未配信の通知をOSの通知として出す', () async {
      // ログインしていない間は何も出さない
      await center.refresh();
      expect(system.shown, isEmpty);

      final userId = await logIn();
      await repository.addAll([_newFor(userId, title: '届いた通知')]);
      await center.refresh();

      expect(system.shown.map((n) => n.title), ['届いた通知']);
      expect(center.unreadCount, 1);
    });

    test('一度出した通知は、もう一度更新しても出し直さない', () async {
      final userId = await logIn();
      await repository.addAll([_newFor(userId)]);

      await center.refresh();
      await center.refresh();

      expect(system.shown, hasLength(1));
      expect(center.unreadCount, 1);
    });

    test('他のユーザー宛ての通知は出さない・数えない', () async {
      final userId = await logIn();
      await repository.addAll([_newFor('someone-else')]);

      await center.refresh();

      expect(system.shown, isEmpty);
      expect(center.unreadCount, 0);
      expect(await repository.undelivered('someone-else'), hasLength(1));
      expect(userId, isNot('someone-else'));
    });

    test('通知の許可は、ログイン後に1回だけ求める', () async {
      final userId = await logIn();
      await repository.addAll([_newFor(userId)]);

      await center.refresh();
      await center.refresh();

      expect(system.initializeCount, 1);
      expect(system.permissionRequestCount, 1);
      expect(center.systemPermissionGranted, isTrue);
    });

    test('許可されていないときはOSの通知を出さないが、一覧では未読として残る', () async {
      system.permissionGranted = false;
      final userId = await logIn();
      await repository.addAll([_newFor(userId)]);

      await center.refresh();

      expect(system.shown, isEmpty);
      expect(center.systemPermissionGranted, isFalse);
      expect(center.unreadCount, 1);
      // 後から許可しても、古い通知が一斉に出ないよう「表示済み」にしてある
      expect(await repository.undelivered(userId), isEmpty);
    });

    test('許可をもう一度求められ、許可されれば以後の通知が出る', () async {
      system.permissionGranted = false;
      final userId = await logIn();
      await center.refresh();
      expect(center.systemPermissionGranted, isFalse);

      system.permissionGranted = true;
      await center.retryPermission();
      expect(center.systemPermissionGranted, isTrue);

      await repository.addAll([_newFor(userId, title: '許可後の通知')]);
      await center.refresh();
      expect(system.shown.map((n) => n.title), ['許可後の通知']);
    });

    test('一度に出すのは新しいものから最大件数まで。残りも表示済みにする', () async {
      final userId = await logIn();
      const total = NotificationCenter.maxSystemNotificationsPerRefresh + 5;
      await repository.addAll([
        for (var i = 1; i <= total; i++) _newFor(userId, title: '通知$i'),
      ]);

      await center.refresh();

      expect(
        system.shown,
        hasLength(NotificationCenter.maxSystemNotificationsPerRefresh),
      );
      expect(system.shown.last.title, '通知$total');
      expect(system.shown.any((n) => n.title == '通知1'), isFalse);
      expect(await repository.undelivered(userId), isEmpty);
      expect(center.unreadCount, total);
    });

    test('既読にすると未読数が減る', () async {
      final userId = await logIn();
      await repository.addAll([_newFor(userId), _newFor(userId)]);
      await center.refresh();
      expect(center.unreadCount, 2);

      final first = (await center.notifications()).first;
      await center.markRead(first.id);
      expect(center.unreadCount, 1);

      await center.markAllRead();
      expect(center.unreadCount, 0);
    });

    test('ログアウトすると未読数が空になり、別のユーザーとしてやり直せる', () async {
      final userId = await logIn();
      await repository.addAll([_newFor(userId)]);
      await center.refresh();
      expect(center.unreadCount, 1);

      session.logout();

      expect(center.userId, isNull);
      expect(center.unreadCount, 0);
      expect(await center.notifications(), isEmpty);
    });

    test('起動時にすでにログインしていれば、すぐ通知を出す', () async {
      final userId = await logIn();
      await repository.addAll([_newFor(userId, title: '復元後の通知')]);

      // ログインが復元された状態でアプリが起動した場合（センターを後から作る）
      final restored = createCenter();
      addTearDown(restored.dispose);
      await restored.refresh();

      expect(system.shown.map((n) => n.title), contains('復元後の通知'));
      expect(restored.unreadCount, 1);
    });

    test('OSの通知を使えない環境でも、一覧と未読数は使える', () async {
      final noop = const NoopSystemNotifier();
      final other = NotificationCenter(
        repository: repository,
        systemNotifier: noop,
        session: session,
      );
      addTearDown(other.dispose);
      final userId = await logIn();
      await repository.addAll([_newFor(userId)]);

      await other.refresh();

      expect(other.systemPermissionGranted, isFalse);
      expect(other.unreadCount, 1);
      expect(await other.notifications(), hasLength(1));
    });
  });

  group('NotificationsScreen', () {
    late AuthSession session;
    late InMemoryNotificationRepository repository;
    late RecordingSystemNotifier system;
    late NotificationCenter center;
    late String userId;

    /// 通知一覧を開く。通知センターは、OSの通知の許可をここで決めてから作る
    /// （作った直後の更新で許可を求め、結果を覚えてしまうため）
    Future<void> open(
      WidgetTester tester, {
      bool permissionGranted = true,
    }) async {
      system.permissionGranted = permissionGranted;
      center = NotificationCenter(
        repository: repository,
        systemNotifier: system,
        session: session,
      );
      await tester.pumpWidget(
        MaterialApp(home: NotificationsScreen(center: center)),
      );
      await tester.pumpAndSettle();
    }

    setUp(() async {
      session = AuthSession(InMemoryAuthRepository());
      repository = InMemoryNotificationRepository();
      system = RecordingSystemNotifier();
      await session.initialize();
      await session.setUpAdmin('admin@example.com', 'password123');
      userId = session.currentUser!.id;
    });

    tearDown(() => center.dispose());

    testWidgets('通知がなければ、その旨を表示する', (tester) async {
      await open(tester);

      expect(find.text('通知はありません'), findsOneWidget);
    });

    testWidgets('通知が新しい順に並び、タップすると既読になって内容を表示する', (tester) async {
      // クラスを分けて、まとめられないようにする
      await repository.addAll([_newFor(userId, title: '古い通知', classId: 'A')]);
      await repository.addAll([_newFor(userId, title: '新しい通知', classId: 'B')]);
      await open(tester);

      expect(find.text('新しい通知'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('新しい通知')).dy,
        lessThan(tester.getTopLeft(find.text('古い通知')).dy),
      );
      expect(center.unreadCount, 2);
      expect(find.text('未読 2件'), findsOneWidget);

      await tester.tap(find.text('新しい通知'));
      await tester.pumpAndSettle();

      expect(center.unreadCount, 1);
      expect(find.text('未読 1件'), findsOneWidget);
      // 内容を表示するポップアップ
      expect(find.text('閉じる'), findsOneWidget);
    });

    testWidgets('同じまとまりはタップで展開し、右側のボタンでまとめる', (tester) async {
      await repository.addAll([_newFor(userId, title: '古い通知', classId: 'A')]);
      await repository.addAll([_newFor(userId, title: '新しい通知', classId: 'A')]);
      await open(tester);

      expect(find.text('新しい通知'), findsOneWidget);
      expect(find.text('古い通知'), findsNothing);

      // 1回目のタップは展開だけ（既読にしない）
      await tester.tap(find.text('新しい通知'));
      await tester.pumpAndSettle();
      expect(find.text('古い通知'), findsOneWidget);
      expect(center.unreadCount, 2);

      // 2回目のタップで開く
      await tester.tap(find.text('新しい通知'));
      await tester.pumpAndSettle();
      expect(find.text('閉じる'), findsOneWidget);
      expect(center.unreadCount, 1);
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('まとめる').first);
      await tester.pumpAndSettle();
      expect(find.text('古い通知'), findsNothing);
    });

    testWidgets('「すべて既読」で未読がなくなる', (tester) async {
      await repository.addAll([_newFor(userId), _newFor(userId)]);
      await open(tester);
      expect(center.unreadCount, 2);

      await tester.tap(find.text('すべて既読'));
      await tester.pumpAndSettle();

      expect(center.unreadCount, 0);
    });

    testWidgets('既読削除ボタンは「すべて既読」の隣にあり、既読だけ削除する', (tester) async {
      await repository.addAll([
        _newFor(userId, title: '既読通知'),
        _newFor(userId, title: '未読通知'),
      ]);
      final items = await repository.forUser(userId);
      await repository.markRead(
        items.firstWhere((n) => n.title == '既読通知').id,
        userId: userId,
      );
      await open(tester);

      expect(find.text('すべて既読'), findsOneWidget);
      expect(find.text('既読を削除'), findsOneWidget);
      await tester.tap(find.text('既読を削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(find.text('既読通知'), findsNothing);
      expect(find.text('未読通知'), findsOneWidget);
      expect(center.unreadCount, 1);
    });

    testWidgets('既読削除ボタンで重要タグの通知は消えず、個別メニューや右クリックで削除できる', (tester) async {
      await repository.addAll([
        NewNotification(
          userId: userId,
          kind: NotificationKind.classPostCreated,
          title: '重要なお知らせ',
          body: '必ず確認してください',
          classId: 'A',
          refId: '1',
          isImportant: true,
        ),
        _newFor(userId, title: '通常の既読通知', classId: 'B'),
      ]);
      await repository.markAllRead(userId);
      await open(tester);

      // 既読削除しても重要通知は残る
      await tester.tap(find.text('既読を削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(find.text('通常の既読通知'), findsNothing);
      expect(find.text('重要なお知らせ'), findsOneWidget);
      expect(find.text('重要'), findsOneWidget);

      // ・・・メニューから手動で個別削除できる
      final remaining = (await repository.forUser(userId)).single;
      await tester.tap(find.byKey(ValueKey('notification_menu_${remaining.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('この通知を削除'));
      await tester.pumpAndSettle();

      expect(find.text('重要なお知らせ'), findsNothing);
      expect(await repository.forUser(userId), isEmpty);
    });

    testWidgets('右クリックでも通知を個別削除できる', (tester) async {
      await repository.addAll([_newFor(userId, title: '右クリック削除対象', classId: 'A')]);
      final item = (await repository.forUser(userId)).single;
      await open(tester);
      expect(center.unreadCount, 1);

      await tester.tap(
        find.byKey(ValueKey('notification_${item.id}')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('この通知を削除'));
      await tester.pumpAndSettle();

      expect(find.text('右クリック削除対象'), findsNothing);
      expect(center.unreadCount, 0);
    });

    testWidgets('グループ状態では個別削除できず、展開して解除すると個別削除できる', (tester) async {
      await repository.addAll([_newFor(userId, title: '1件目', classId: 'A')]);
      await repository.addAll([_newFor(userId, title: '2件目', classId: 'A')]);
      final items = await repository.forUser(userId);
      final top = items.first;
      await open(tester);

      // グループ状態では・・・メニューが出ず、右クリックしても削除メニューが出ない
      expect(find.byKey(ValueKey('notification_menu_${top.id}')), findsNothing);
      await tester.tap(
        find.byKey(ValueKey('notification_${top.id}')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('この通知を削除'), findsNothing);

      // タップしてグループを解除（展開）すると個別削除できるようになる
      await tester.tap(find.text('2件目'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('notification_menu_${top.id}')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('notification_menu_${top.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('この通知を削除'));
      await tester.pumpAndSettle();

      expect(find.text('2件目'), findsNothing);
      expect(find.text('1件目'), findsOneWidget);
    });

    testWidgets('OSの通知が許可されていないときは、案内を出す', (tester) async {
      await open(tester, permissionGranted: false);

      expect(
        find.byKey(const ValueKey('notification_permission_notice')),
        findsOneWidget,
      );
    });

    testWidgets('OSの通知が許可されていれば、案内は出さない', (tester) async {
      await open(tester);

      expect(
        find.byKey(const ValueKey('notification_permission_notice')),
        findsNothing,
      );
    });

    testWidgets('取得失敗時は無限ローディングにせずエラーと再読み込みボタンを出し、再試行で復帰する', (tester) async {
      final failingRepo = _FailingNotificationRepository();
      await failingRepo.addAll([_newFor(userId, title: '復帰後の通知')]);
      system.permissionGranted = true;
      center = NotificationCenter(
        repository: failingRepo,
        systemNotifier: system,
        session: session,
      );
      await tester.pumpWidget(
        MaterialApp(home: NotificationsScreen(center: center)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('notifications_retry')),
        findsOneWidget,
      );

      failingRepo.shouldFail = false;
      await tester.tap(find.byKey(const ValueKey('notifications_retry')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('notifications_retry')), findsNothing);
      expect(find.text('復帰後の通知'), findsOneWidget);
    });
  });

  group('時間割の保存から通知まで', () {
    late InMemoryClassRepository classes;
    late InMemorySubjectRepository subjects;
    late InMemoryClassRoomRepository rooms;
    late InMemoryNotificationRepository notifications;
    late InMemoryTimetableRepository timetable;

    Future<void> openTimetableEditing(WidgetTester tester) async {
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjects,
          classRepository: classes,
          classRoomRepository: rooms,
          timetableRepository: timetable,
          notificationRepository: notifications,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('時間割'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('編集'));
      await tester.pumpAndSettle();
    }

    setUp(() async {
      classes = InMemoryClassRepository(courses: [_course], classes: [_class]);
      subjects = InMemorySubjectRepository(seed: _subjects);
      rooms = InMemoryClassRoomRepository(classRepository: classes);
      notifications = InMemoryNotificationRepository();
      timetable = InMemoryTimetableRepository(
        classRepository: classes,
        subjectRepository: subjects,
      );
      await rooms.addMember(
        classId: 'A',
        userId: 'student1',
        displayName: '学生1',
        role: UserRole.student,
      );
    });

    testWidgets('授業を追加すると、そのクラスの学生に通知が作られる', (tester) async {
      await openTimetableEditing(tester);

      await tester.tap(find.byKey(timetableCellKey('A', _today, 1)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subject_field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ネットワーク（NW）').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      final mine = await notifications.forUser('student1');
      expect(mine, hasLength(1));
      expect(mine.single.kind, NotificationKind.timetableAdded);
      expect(mine.single.body, contains('ネットワーク'));
      // 所属していないユーザーには作られない
      expect(await notifications.forUser('outsider'), isEmpty);
    });

    testWidgets('授業を更新すると、更新の通知が作られる', (tester) async {
      await timetable.save(_entry());
      await openTimetableEditing(tester);

      await tester.tap(find.byKey(timetableCellKey('A', _today, 1)));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '教室'), 'B202');
      await tester.ensureVisible(find.text('更新する'));
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      final mine = await notifications.forUser('student1');
      expect(mine, hasLength(1));
      expect(mine.single.kind, NotificationKind.timetableUpdated);
      expect(mine.single.body, contains('B202'));
    });

    testWidgets('授業を削除しても通知は作られない', (tester) async {
      await timetable.save(_entry());
      await openTimetableEditing(tester);

      await tester.tap(find.byKey(timetableCellKey('A', _today, 1)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(await notifications.forUser('student1'), isEmpty);
    });
  });
}

class _FailingNotificationRepository extends InMemoryNotificationRepository {
  bool shouldFail = true;

  @override
  Future<List<AppNotification>> forUser(String userId, {int limit = 100}) {
    if (shouldFail) {
      return Future<List<AppNotification>>.error(Exception('DB error'));
    }
    return super.forUser(userId, limit: limit);
  }
}
