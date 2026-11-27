import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/notification/app_notification.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/notification/timetable_change_notifier.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/school_class/sqflite_class_repository.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/sqflite_timetable_repository.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';
import 'package:nexus/features/timetable/timetable_screen.dart';
import 'package:nexus/features/timetable/timetable_viewer.dart';
import 'package:nexus/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

final _classB = SchoolClass(
  id: 'B',
  year: currentSchoolYear(),
  courseId: 'IS',
  grade: 1,
  name: '1年B組',
);

final _today = timetableDateOnly(DateTime.now());
final _tomorrow = DateTime(_today.year, _today.month, _today.day + 1);

TimetableEvent _event({
  String classId = 'A',
  DateTime? date,
  String title = '遠足',
  String note = '',
}) => TimetableEvent(
  classId: classId,
  date: date ?? _today,
  title: title,
  note: note,
);

TimetableEntry _lesson() => TimetableEntry(
  classId: 'A',
  date: _today,
  period: 1,
  subjectId: 'NW',
  subjectName: 'ネットワーク',
  teacher: '山田太郎',
  room: 'A101',
);

Future<TimetableRepository> _memoryRepository() async {
  final classes = InMemoryClassRepository(courses: [_course], classes: [_class]);
  return InMemoryTimetableRepository(
    classRepository: classes,
    subjectRepository: InMemorySubjectRepository(seed: _subjects),
  );
}

Future<TimetableRepository> _sqliteRepository() async {
  sqfliteFfiInit();
  final db = await AppDatabase.open(
    path: inMemoryDatabasePath,
    factory: databaseFactoryFfi,
  );
  addTearDown(db.close);
  final classes = SqfliteClassRepository(db);
  await classes.addCourse(_course);
  await classes.create(_class);
  return SqfliteTimetableRepository(
    db,
    InMemorySubjectRepository(seed: _subjects),
  );
}

void main() {
  for (final (name, create) in <(String, Future<TimetableRepository> Function())>[
    ('メモリ', _memoryRepository),
    ('SQLite', _sqliteRepository),
  ]) {
    group('行事の保存（$name）', () {
      late TimetableRepository repository;

      setUp(() async => repository = await create());

      test('登録した行事を取り出せる（題名・メモの前後の空白は取り除く）', () async {
        await repository.saveEvent(
          _event(title: '  遠足  ', note: '  9時に集合  '),
        );

        final events = await repository.findEvents();
        expect(events, hasLength(1));
        expect(events.single.title, '遠足');
        expect(events.single.note, '9時に集合');
        expect(events.single.classId, 'A');
        expect(events.single.date, _today);
      });

      test('日付の時刻は無視して、その日の行事として扱う', () async {
        await repository.saveEvent(
          _event(date: DateTime(_today.year, _today.month, _today.day, 15, 30)),
        );

        final events = await repository.findEvents(from: _today, to: _today);
        expect(events.single.date, _today);
      });

      test('同じクラス・日付に保存し直すと上書きされる（1日1件）', () async {
        await repository.saveEvent(_event(title: '遠足'));
        await repository.saveEvent(_event(title: '健康診断', note: '体操服'));

        final events = await repository.findEvents();
        expect(events, hasLength(1));
        expect(events.single.title, '健康診断');
        expect(events.single.note, '体操服');
      });

      test('日付の範囲とクラスで絞り込める', () async {
        await repository.saveEvent(_event(date: _today, title: '今日'));
        await repository.saveEvent(_event(date: _tomorrow, title: '明日'));

        expect(
          (await repository.findEvents(from: _tomorrow)).map((e) => e.title),
          ['明日'],
        );
        expect(
          (await repository.findEvents(to: _today)).map((e) => e.title),
          ['今日'],
        );
        expect(await repository.findEvents(classId: 'A'), hasLength(2));
        expect(await repository.findEvents(classId: 'Z'), isEmpty);
      });

      test('行事名が空だと保存できない', () async {
        await expectLater(
          repository.saveEvent(_event(title: '   ')),
          throwsA(isA<InvalidTimetableEventException>()),
        );
        expect(await repository.findEvents(), isEmpty);
      });

      test('行事名・メモが長すぎると保存できない', () async {
        await expectLater(
          repository.saveEvent(
            _event(title: 'あ' * (kMaxTimetableEventTitleLength + 1)),
          ),
          throwsA(isA<InvalidTimetableEventException>()),
        );
        await expectLater(
          repository.saveEvent(
            _event(note: 'あ' * (kMaxTimetableEventNoteLength + 1)),
          ),
          throwsA(isA<InvalidTimetableEventException>()),
        );
      });

      test('上限ちょうどの長さなら保存できる', () async {
        await repository.saveEvent(
          _event(
            title: 'あ' * kMaxTimetableEventTitleLength,
            note: 'あ' * kMaxTimetableEventNoteLength,
          ),
        );

        expect(await repository.findEvents(), hasLength(1));
      });

      test('登録されていないクラスには保存できない', () async {
        await expectLater(
          repository.saveEvent(_event(classId: 'Z')),
          throwsA(isA<TimetableClassNotFoundException>()),
        );
      });

      test('削除でき、行事が無い日の削除はエラーになる', () async {
        await repository.saveEvent(_event());

        await repository.deleteEvent('A', _today);
        expect(await repository.findEvents(), isEmpty);

        await expectLater(
          repository.deleteEvent('A', _today),
          throwsA(isA<TimetableEventNotFoundException>()),
        );
      });

      test('行事は授業とは別に持つ（授業の保存・削除に影響しない）', () async {
        await repository.saveEvent(_event());
        await repository.save(_lesson());

        await repository.delete('A', _today, 1);

        expect(await repository.findEvents(), hasLength(1));
        expect(await repository.findAll(), isEmpty);
      });
    });
  }

  test('SQLite: クラスを削除すると、そのクラスの行事も一緒に消える', () async {
    sqfliteFfiInit();
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    final classes = SqfliteClassRepository(db);
    await classes.addCourse(_course);
    await classes.create(_class);
    final repository = SqfliteTimetableRepository(
      db,
      InMemorySubjectRepository(seed: _subjects),
    );
    await repository.saveEvent(_event());

    await classes.delete('A');

    expect(await repository.findEvents(), isEmpty);
  });

  group('TimetableChangeNotifier.notifyEventSaved', () {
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

    test('行事を追加すると、クラスのメンバー全員に通知が作られる', () async {
      final count = await notifier.notifyEventSaved(
        event: _event(note: '9時に集合'),
      );

      expect(count, 3);
      for (final id in ['u1', 'u2', 'teacher']) {
        final mine = await notifications.forUser(id);
        expect(mine, hasLength(1));
        expect(mine.single.kind, NotificationKind.timetableAdded);
        expect(mine.single.title, '行事が追加されました');
        expect(mine.single.classId, 'A');
      }
    });

    test('本文にクラス名・日付・行事名・メモが入る', () async {
      await notifier.notifyEventSaved(event: _event(note: '9時に集合'));

      final body = (await notifications.forUser('u1')).single.body;
      expect(body, contains('情報システム科 1年A組'));
      expect(body, contains('${_today.month}月${_today.day}日'));
      expect(body, contains('遠足'));
      expect(body, contains('9時に集合'));
    });

    test('更新すると「更新」の通知になる', () async {
      await notifier.notifyEventSaved(
        event: _event(title: '健康診断'),
        previous: _event(title: '遠足'),
      );

      final n = (await notifications.forUser('u1')).single;
      expect(n.kind, NotificationKind.timetableUpdated);
      expect(n.title, '行事が更新されました');
      expect(n.body, contains('健康診断'));
    });

    test('操作した本人には通知しない', () async {
      final count = await notifier.notifyEventSaved(
        event: _event(),
        actorId: 'teacher',
      );

      expect(count, 2);
      expect(await notifications.forUser('teacher'), isEmpty);
    });

    test('内容が変わっていない更新は通知しない', () async {
      final count = await notifier.notifyEventSaved(
        event: _event(note: 'メモ'),
        previous: _event(note: 'メモ'),
      );

      expect(count, 0);
      expect(await notifications.forUser('u1'), isEmpty);
    });

    test('クラスに所属していないユーザーには通知しない', () async {
      await notifier.notifyEventSaved(event: _event());

      expect(await notifications.forUser('outsider'), isEmpty);
    });
  });

  group('時間割画面の行事の行', () {
    late InMemoryClassRepository classes;
    late InMemorySubjectRepository subjects;
    late InMemoryClassRoomRepository rooms;
    late InMemoryNotificationRepository notifications;
    late InMemoryTimetableRepository timetable;

    Future<void> openApp(
      WidgetTester tester, {
      TimetableViewer viewer = const TimetableViewer.everyone(),
    }) async {
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjects,
          classRepository: classes,
          classRoomRepository: rooms,
          timetableRepository: timetable,
          notificationRepository: notifications,
          timetableViewer: viewer,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openTimetable(
      WidgetTester tester, {
      bool editing = false,
    }) async {
      await openApp(tester);
      await tester.tap(find.text('時間割'));
      await tester.pumpAndSettle();
      if (editing) {
        await tester.tap(find.text('編集'));
        await tester.pumpAndSettle();
      }
    }

    Finder eventCell() => find.byKey(timetableEventCellKey('A', _today));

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

    testWidgets('「行事」の行が、曜日の見出しと1限のあいだにある', (tester) async {
      await openTimetable(tester);

      expect(find.text('行事'), findsOneWidget);
      final header = tester.getTopLeft(find.text('月')).dy;
      final event = tester.getTopLeft(find.text('行事')).dy;
      final first = tester.getTopLeft(find.text('1限')).dy;
      expect(header, lessThan(event));
      expect(event, lessThan(first));
    });

    testWidgets('登録済みの行事は、その日のマスに行事名が出る', (tester) async {
      await timetable.saveEvent(_event(title: '遠足'));
      await openTimetable(tester);

      expect(
        find.descendant(of: eventCell(), matching: find.text('遠足')),
        findsOneWidget,
      );
    });

    testWidgets('閲覧: 行事のマスをタップすると、行事名とメモが表示される', (tester) async {
      await timetable.saveEvent(_event(title: '遠足', note: '9時に集合'));
      await openTimetable(tester);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();

      expect(find.text('行事名'), findsOneWidget);
      expect(find.text('9時に集合'), findsOneWidget);

      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('閲覧: 行事のない日のマスをタップしても何も起きない', (tester) async {
      await openTimetable(tester);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('編集: 行事を追加でき、クラスのメンバーに通知が作られる', (tester) async {
      await openTimetable(tester, editing: true);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('event_title_field')),
        '遠足',
      );
      await tester.enterText(
        find.byKey(const ValueKey('event_note_field')),
        '9時に集合',
      );
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: eventCell(), matching: find.text('遠足')),
        findsOneWidget,
      );
      final saved = await timetable.findEvents(classId: 'A');
      expect(saved.single.note, '9時に集合');

      final mine = await notifications.forUser('student1');
      expect(mine, hasLength(1));
      expect(mine.single.title, '行事が追加されました');
      expect(mine.single.body, contains('遠足'));
    });

    testWidgets('編集: 行事名を入れないと登録できない', (tester) async {
      await openTimetable(tester, editing: true);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      expect(find.text('行事名を入力してください'), findsOneWidget);
      expect(await timetable.findEvents(), isEmpty);
    });

    testWidgets('編集: 行事を更新でき、更新の通知が作られる', (tester) async {
      await timetable.saveEvent(_event(title: '遠足'));
      await openTimetable(tester, editing: true);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('event_title_field')),
        '健康診断',
      );
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: eventCell(), matching: find.text('健康診断')),
        findsOneWidget,
      );
      final mine = await notifications.forUser('student1');
      expect(mine.single.title, '行事が更新されました');
    });

    testWidgets('編集: 内容を変えずに保存し直しても通知は作られない', (tester) async {
      await timetable.saveEvent(_event(title: '遠足'));
      await openTimetable(tester, editing: true);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      expect(await notifications.forUser('student1'), isEmpty);
    });

    testWidgets('編集: 行事を削除でき、通知は作られない', (tester) async {
      await timetable.saveEvent(_event(title: '遠足'));
      await openTimetable(tester, editing: true);

      await tester.tap(eventCell());
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(await timetable.findEvents(), isEmpty);
      expect(
        find.descendant(of: eventCell(), matching: find.text('遠足')),
        findsNothing,
      );
      expect(await notifications.forUser('student1'), isEmpty);
    });
  });

  group('ホームの「今日の時間割」の行事', () {
    late InMemoryClassRepository classes;
    late InMemorySubjectRepository subjects;
    late InMemoryNotificationRepository notifications;
    late InMemoryTimetableRepository timetable;

    Future<void> openHome(
      WidgetTester tester, {
      TimetableViewer viewer = const TimetableViewer.everyone(),
    }) async {
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjects,
          classRepository: classes,
          timetableRepository: timetable,
          notificationRepository: notifications,
          timetableViewer: viewer,
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      classes = InMemoryClassRepository(
        courses: [_course],
        classes: [_class, _classB],
      );
      subjects = InMemorySubjectRepository(seed: _subjects);
      notifications = InMemoryNotificationRepository();
      timetable = InMemoryTimetableRepository(
        classRepository: classes,
        subjectRepository: subjects,
        seed: [_lesson()],
      );
    });

    testWidgets('今日の行事が、授業の上に出る', (tester) async {
      await timetable.saveEvent(_event(title: '遠足'));
      await openHome(tester);

      expect(find.text('行事'), findsOneWidget);
      expect(find.text('遠足'), findsOneWidget);
      expect(find.text('ネットワーク'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('遠足')).dy,
        lessThan(tester.getTopLeft(find.text('ネットワーク')).dy),
      );
    });

    testWidgets('明日の行事は出ない', (tester) async {
      await timetable.saveEvent(_event(date: _tomorrow, title: '明日の遠足'));
      await openHome(tester);

      expect(find.text('明日の遠足'), findsNothing);
      expect(find.text('行事'), findsNothing);
    });

    testWidgets('学生には、所属するクラスの行事だけが出る（授業がなくても出る）', (tester) async {
      await timetable.saveEvent(_event(classId: 'A', title: 'A組の遠足'));
      await timetable.saveEvent(_event(classId: 'B', title: 'B組の遠足'));
      await openHome(
        tester,
        viewer: const TimetableViewer.student(classIds: {'B'}),
      );

      expect(find.text('B組の遠足'), findsOneWidget);
      expect(find.text('A組の遠足'), findsNothing);
      expect(find.text('今日の授業はありません'), findsOneWidget);
    });
  });
}
