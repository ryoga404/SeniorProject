import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/mono_form_theme.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_dialogs.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_period_config.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';
import 'package:nexus/features/timetable/timetable_screen.dart';
import 'package:nexus/features/timetable/timetable_viewer.dart';
import 'package:nexus/home_screen.dart';
import 'package:nexus/main.dart';

const infoSystem = Course(id: 'IS', name: '情報システム科', years: 3);

/// 科目機能に登録済みの科目（時間割に入れられるのはこれだけ）
const testSubjects = [
  Subject(
    id: 'NW',
    name: 'ネットワーク',
    term: Term.firstHalf,
    grade: 1,
    department: '情報システム科',
  ),
  Subject(
    id: 'DB',
    name: 'データベース',
    term: Term.secondHalf,
    grade: 1,
    department: '情報システム科',
  ),
  Subject(
    id: 'EX',
    name: '前期試験',
    term: Term.firstHalf,
    grade: 1,
    department: '情報システム科',
  ),
  Subject(
    id: 'B2',
    name: '別の科目',
    term: Term.firstHalf,
    grade: 2,
    department: '情報システム科',
  ),
];

/// ドロップダウンに表示される名前
String subjectLabel(Subject s) => '${s.name}（${s.id}）';

final schoolYear = currentSchoolYear();

/// 登録済みのクラス（時間割はこのクラスにしか作れない）
final classA = SchoolClass(
  id: 'A',
  year: schoolYear,
  courseId: 'IS',
  grade: 1,
  name: '1年A組',
);
final classB = SchoolClass(
  id: 'B',
  year: schoolYear,
  courseId: 'IS',
  grade: 2,
  name: '2年A組',
);
final classC = SchoolClass(
  id: 'C',
  year: schoolYear,
  courseId: 'IS',
  grade: 3,
  name: '3年A組',
);

/// タブに表示される見出し（学科名 + クラス名）
String tabLabel(SchoolClass c) => '情報システム科 ${c.name}';

/// 今週から [weeksLater] 週後の [day] の日付
DateTime weekDay(int weeksLater, TimetableDay day) {
  final now = DateTime.now();
  return timetableDateOf(
    DateTime(now.year, now.month, now.day + 7 * weeksLater),
    day,
  );
}

final thisMonday = weekDay(0, TimetableDay.monday);
final nextMonday = weekDay(1, TimetableDay.monday);

final network = TimetableEntry(
  classId: 'A',
  date: thisMonday,
  period: 1,
  subjectId: 'NW',
  subjectName: 'ネットワーク',
  teacher: '山田太郎',
  room: 'A101',
  notice: '初回は教科書を持参',
);

final examB = TimetableEntry(
  classId: 'B',
  date: thisMonday,
  period: 1,
  subjectId: 'DB',
  subjectName: 'データベース',
  teacher: '佐藤花子',
  room: 'B201',
);

final examEntry = TimetableEntry(
  classId: 'A',
  date: thisMonday,
  period: 2,
  subjectId: 'EX',
  subjectName: '前期試験',
  isExam: true,
);

Future<ClassRepository> classesWith(
  ClassRepository repo,
  Iterable<SchoolClass> classes,
) async {
  await repo.addCourse(infoSystem);
  for (final c in classes) {
    await repo.create(c);
  }
  return repo;
}

/// 時間割リポジトリの規則を確かめる
void timetableRepositoryContract(
  String label,
  Future<(ClassRepository, TimetableRepository)> Function() open,
) {
  group(label, () {
    late TimetableRepository repo;

    setUp(() async {
      final opened = await open();
      await classesWith(opened.$1, [classA, classB]);
      repo = opened.$2;
    });

    test('登録されていないクラスの時間割は保存できない', () async {
      await expectLater(
        repo.save(
          TimetableEntry(
            classId: 'NONE',
            date: thisMonday,
            period: 1,
            subjectId: 'NW',
            subjectName: 'x',
          ),
        ),
        throwsA(isA<TimetableClassNotFoundException>()),
      );
      expect(await repo.findAll(classId: 'NONE'), isEmpty);
    });

    test('登録されていない科目は時間割に入れられない', () async {
      await expectLater(
        repo.save(network.copyWith(subjectId: 'NONE', subjectName: '未登録の科目')),
        throwsA(isA<TimetableSubjectNotFoundException>()),
      );
      expect(await repo.findAll(), isEmpty);
    });

    test('登録済みのクラスなら保存・取得できる', () async {
      await repo.save(network);
      expect(await repo.find('A', thisMonday, 1), network);
    });

    test('科目試験フラグを保存・取得でき、既定は false', () async {
      await repo.save(network);
      await repo.save(examEntry);
      expect((await repo.find('A', thisMonday, 1))?.isExam, isFalse);
      expect((await repo.find('A', thisMonday, 2))?.isExam, isTrue);
    });

    test('同じコマに保存すると上書きされ、科目試験フラグも更新される', () async {
      await repo.save(network);
      await repo.save(network.copyWith(room: 'B202', isExam: true));
      final found = await repo.find('A', thisMonday, 1);
      expect(found?.room, 'B202');
      expect(found?.isExam, isTrue);
      expect(await repo.findAll(), hasLength(1));
    });

    test('同じ曜日・時限でも、日付が違えば別のコマになる', () async {
      await repo.save(network);
      expect(await repo.find('A', nextMonday, 1), isNull);

      await repo.save(network.withDate(nextMonday).copyWith(room: 'B202'));
      expect((await repo.find('A', thisMonday, 1))?.room, 'A101');
      expect((await repo.find('A', nextMonday, 1))?.room, 'B202');
    });

    test('クラスが違えば同じ日付・時限でも別のコマになる', () async {
      await repo.save(network);
      await repo.save(examB);
      expect(await repo.find('A', thisMonday, 1), network);
      expect(await repo.find('B', thisMonday, 1), examB);
    });

    test('時刻の付いた日付でも同じ日として扱う', () async {
      await repo.save(
        TimetableEntry(
          classId: 'A',
          date: DateTime(
            thisMonday.year,
            thisMonday.month,
            thisMonday.day,
            13,
            30,
          ),
          period: 2,
          subjectId: 'NW',
          subjectName: '午後の授業',
        ),
      );
      final found = await repo.find('A', thisMonday, 2);
      expect(found?.subjectName, '午後の授業');
      expect(found?.date, thisMonday);
    });

    test('範囲外の時限は InvalidTimetablePeriodException', () async {
      for (final period in [0, kPeriodCount + 1]) {
        await expectLater(
          repo.save(
            TimetableEntry(
              classId: 'A',
              date: thisMonday,
              period: period,
              subjectId: 'NW',
              subjectName: 'x',
            ),
          ),
          throwsA(isA<InvalidTimetablePeriodException>()),
        );
      }
    });

    test('削除できる / 未登録のコマの削除は TimetableEntryNotFoundException', () async {
      await repo.save(network);
      await repo.delete('A', thisMonday, 1);
      expect(await repo.find('A', thisMonday, 1), isNull);
      await expectLater(
        repo.delete('A', thisMonday, 1),
        throwsA(isA<TimetableEntryNotFoundException>()),
      );
    });

    test('findAll は classId で絞れ、日付 → 時限の順に並ぶ', () async {
      final second = TimetableEntry(
        classId: 'A',
        date: thisMonday,
        period: 3,
        subjectId: 'NW',
        subjectName: 'b',
      );
      final third = TimetableEntry(
        classId: 'A',
        date: weekDay(0, TimetableDay.tuesday),
        period: 1,
        subjectId: 'NW',
        subjectName: 'c',
      );
      for (final e in [third, examB, second, network]) {
        await repo.save(e);
      }
      final names = (await repo.findAll(classId: 'A'))
          .map((e) => e.subjectName);
      expect(names, ['ネットワーク', 'b', 'c']);
    });
  });
}

void main() {
  group('日付まわりの関数', () {
    test('timetableDateOf はその週（月曜始まり）の日付を返す', () {
      final friday = DateTime(2026, 10, 9);
      expect(
        timetableDateOf(friday, TimetableDay.monday),
        DateTime(2026, 10, 5),
      );
      expect(
        timetableDateOf(friday, TimetableDay.friday),
        DateTime(2026, 10, 9),
      );
      expect(
        timetableDateOf(friday, TimetableDay.sunday),
        DateTime(2026, 10, 11),
      );
    });

    test('timetableDateOf は月曜・日曜でも同じ週になり、月またぎも正しい', () {
      final monday = DateTime(2026, 10, 5);
      expect(
        timetableDateOf(monday, TimetableDay.sunday),
        DateTime(2026, 10, 11),
      );

      final sunday = DateTime(2026, 11, 1);
      expect(
        timetableDateOf(sunday, TimetableDay.monday),
        DateTime(2026, 10, 26),
      );
      expect(
        timetableDateOf(sunday, TimetableDay.sunday),
        DateTime(2026, 11, 1),
      );
    });

    test('timetableDateOnly は時刻を落とす', () {
      expect(
        timetableDateOnly(DateTime(2026, 10, 9, 13, 30, 15)),
        DateTime(2026, 10, 9),
      );
    });

    test('timetableWeekLabel は同じ月なら年月をひとつだけ出す', () {
      expect(
        timetableWeekLabel(DateTime(2026, 10, 5), DateTime(2026, 10, 11)),
        '2026年10月',
      );
    });

    test('timetableWeekLabel は月・年をまたぐ週は両方を出す', () {
      expect(
        timetableWeekLabel(DateTime(2026, 10, 26), DateTime(2026, 11, 1)),
        '2026年10月・11月',
      );
      expect(
        timetableWeekLabel(DateTime(2026, 12, 28), DateTime(2027, 1, 3)),
        '2026年12月・2027年1月',
      );
    });

    test('TimetableEntry は日付から曜日を求め、withDate で日付だけ変えられる', () {
      expect(network.day, TimetableDay.monday);
      final moved = network.withDate(DateTime(2026, 10, 9, 15));
      expect(moved.date, DateTime(2026, 10, 9));
      expect(moved.day, TimetableDay.friday);
      expect(moved.subjectName, network.subjectName);
    });

    test('科目試験フラグは copyWith / withDate で引き継がれ、等価判定にも使われる', () {
      expect(network.isExam, isFalse);
      final exam = network.copyWith(isExam: true);
      expect(exam.isExam, isTrue);
      expect(exam.withDate(nextMonday).isExam, isTrue);
      expect(exam.copyWith(room: 'X').isExam, isTrue);
      expect(exam == network, isFalse);
    });
  });

  timetableRepositoryContract('InMemoryTimetableRepository', () async {
    final classes = InMemoryClassRepository();
    return (
      classes as ClassRepository,
      InMemoryTimetableRepository(
        classRepository: classes,
        subjectRepository: InMemorySubjectRepository(seed: testSubjects),
      ) as TimetableRepository,
    );
  });

  group('時間割画面', () {
    Future<void> openTimetable(
      WidgetTester tester, {
      List<SchoolClass> classes = const [],
      List<TimetableEntry> seed = const [],
      TimetableViewer viewer = const TimetableViewer.everyone(),
      bool canEdit = true,
      bool withDefaultClasses = true,
      List<Subject> subjects = testSubjects,
      TimetablePeriodSettings? periodSettings,
      void Function(InMemoryTimetableRepository repository)?
      onRepositoryCreated,
    }) async {
      final classRepository = InMemoryClassRepository(
        courses: [infoSystem],
        classes: withDefaultClasses ? [classA, classB] : classes,
      );
      final subjectRepository = InMemorySubjectRepository(seed: subjects);
      final repository = InMemoryTimetableRepository(
        classRepository: classRepository,
        subjectRepository: subjectRepository,
        seed: seed,
        periodSettings: periodSettings,
      );
      onRepositoryCreated?.call(repository);
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjectRepository,
          classRepository: classRepository,
          timetableRepository: repository,
          canEditTimetable: canEdit,
          timetableViewer: viewer,
          timetablePeriodSettings: periodSettings,
        ),
      );
      await tester.pumpAndSettle();
      // ホーム画面の「時間割」ボタンから開く
      await tester.tap(find.text('時間割'));
      await tester.pumpAndSettle();
    }

    Finder cell(String classId, DateTime date, int period) =>
        find.byKey(timetableCellKey(classId, date, period));

    Finder textIn(Finder cellFinder, String text) =>
        find.descendant(of: cellFinder, matching: find.text(text));

    Color cellColor(WidgetTester tester, Finder cellFinder) => tester
        .widget<Material>(
          find
              .descendant(of: cellFinder, matching: find.byType(Material))
              .first,
        )
        .color!;

    /// 今週から [weeks] 週後の週の日付見出し（月〜日）がすべて表示されているか
    void expectWeekDates(int weeks) {
      for (final day in TimetableDay.values) {
        final date = weekDay(weeks, day);
        expect(find.text('${date.month}/${date.day}'), findsOneWidget);
      }
    }

    Future<void> goToNextWeek(WidgetTester tester) async {
      await tester.tap(find.byTooltip('次の週'));
      await tester.pumpAndSettle();
    }

    Future<void> switchToEditMode(WidgetTester tester) async {
      await tester.tap(find.text('編集'));
      await tester.pumpAndSettle();
    }

    /// 登録ダイアログの科目ドロップダウンから、登録済みの科目を選ぶ
    Future<void> selectSubject(WidgetTester tester, Subject subject) async {
      await tester.tap(find.byKey(const ValueKey('subject_field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(subjectLabel(subject)).last);
      await tester.pumpAndSettle();
    }

    testWidgets('タブには登録済みのクラスだけが並び、切り替えるとそのクラスの時間割が出る', (tester) async {
      await openTimetable(tester, seed: [network, examB]);

      expect(find.text(tabLabel(classA)), findsOneWidget);
      expect(find.text(tabLabel(classB)), findsOneWidget);
      expect(find.text(tabLabel(classC)), findsNothing);

      expect(textIn(cell('A', thisMonday, 1), 'ネットワーク'), findsOneWidget);
      expect(find.text('データベース'), findsNothing);

      await tester.tap(find.text(tabLabel(classB)));
      await tester.pumpAndSettle();

      expect(textIn(cell('B', thisMonday, 1), 'データベース'), findsOneWidget);
      expect(find.text('ネットワーク'), findsNothing);
    });

    testWidgets('時間割の画面にはクラスの追加・削除の操作が無い', (tester) async {
      await openTimetable(tester);
      await switchToEditMode(tester);

      expect(find.text('クラスを追加'), findsNothing);
      expect(find.text('このクラスを削除'), findsNothing);
    });

    testWidgets('再読み込みボタンで表示中の時間割を取り直す', (tester) async {
      late InMemoryTimetableRepository repository;
      await openTimetable(
        tester,
        onRepositoryCreated: (value) => repository = value,
      );

      final refreshedEntry = TimetableEntry(
        classId: 'A',
        date: thisMonday,
        period: 3,
        subjectId: 'NW',
        subjectName: '再読み込み後の授業',
      );
      expect(find.text('再読み込み後の授業'), findsNothing);
      await repository.save(refreshedEntry);

      await tester.tap(find.byTooltip('時間割を再読み込み'));
      await tester.pumpAndSettle();

      expect(textIn(cell('A', thisMonday, 3), '再読み込み後の授業'), findsOneWidget);
    });

    testWidgets('休講・教室変更・試験フラグで指定の色を表示し、メモは状態タグを隠す', (tester) async {
      await openTimetable(
        tester,
        seed: [
          network.copyWith(
            notice: const TimetableNotice(
              isCancelled: true,
              message: '通常メモ',
            ).storedValue,
          ),
          TimetableEntry(
            classId: 'A',
            date: thisMonday,
            period: 2,
            subjectId: 'NW',
            subjectName: 'ネットワーク',
            notice: const TimetableNotice(
              isClassroomChanged: true,
              message: '教室変更メモ',
            ).storedValue,
          ),
          TimetableEntry(
            classId: 'A',
            date: thisMonday,
            period: 3,
            subjectId: 'EX',
            subjectName: '前期試験',
            isExam: true,
          ),
        ],
      );

      final context = tester.element(find.byType(TimetableScreen));
      final scheme = Theme.of(context).colorScheme;
      final canceledSubject = tester.widget<Text>(
        textIn(cell('A', thisMonday, 1), 'ネットワーク'),
      );
      final changedSubject = tester.widget<Text>(
        textIn(cell('A', thisMonday, 2), 'ネットワーク'),
      );
      final examSubject = tester.widget<Text>(
        textIn(cell('A', thisMonday, 3), '前期試験'),
      );
      expect(
        cellColor(tester, cell('A', thisMonday, 1)),
        scheme.errorContainer,
      );
      expect(canceledSubject.style?.color, scheme.error);
      expect(
        cellColor(tester, cell('A', thisMonday, 2)),
        scheme.primaryContainer,
      );
      expect(changedSubject.style?.color, scheme.error);
      expect(
        cellColor(tester, cell('A', thisMonday, 3)),
        const Color(0xFFDCEBFF),
      );
      expect(examSubject.style?.color, const Color(0xFF174EA6));

      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();
      expect(find.text('通常メモ'), findsOneWidget);
      expect(find.text('【状態:休講】'), findsNothing);
    });

    testWidgets('教室を変更して保存すると自動的に赤文字になる', (tester) async {
      await openTimetable(tester, seed: [network]);
      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), 'A202');
      await tester.ensureVisible(find.text('更新する'));
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      final subject = tester.widget<Text>(
        textIn(cell('A', thisMonday, 1), 'ネットワーク'),
      );
      expect(
        subject.style?.color,
        Theme.of(tester.element(find.byType(TimetableScreen)))
            .colorScheme
            .error,
      );
    });

    testWidgets('既存授業に休講・教室変更を指定して保存できる', (tester) async {
      await openTimetable(
        tester,
        seed: [
          network,
          TimetableEntry(
            classId: 'A',
            date: thisMonday,
            period: 2,
            subjectId: 'NW',
            subjectName: 'ネットワーク',
            room: 'B201',
          ),
        ],
      );
      await switchToEditMode(tester);

      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('cancelled_switch')),
      );
      await tester.tap(find.byKey(const ValueKey('cancelled_switch')));
      await tester.ensureVisible(find.text('更新する'));
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      await tester.tap(cell('A', thisMonday, 2));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('classroom_changed_switch')),
      );
      await tester.tap(find.byKey(const ValueKey('classroom_changed_switch')));
      await tester.ensureVisible(find.text('更新する'));
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      for (final period in [1, 2]) {
        final subject = tester.widget<Text>(
          textIn(cell('A', thisMonday, period), 'ネットワーク'),
        );
        expect(
          subject.style?.color,
          Theme.of(tester.element(find.byType(TimetableScreen)))
              .colorScheme
              .error,
        );
      }

      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('cancelled_switch')),
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller
            ?.text,
        '初回は教科書を持参',
      );
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
    });

    testWidgets('マスをタップして登録し、閲覧モードのポップアップで確認できる', (tester) async {
      await openTimetable(tester);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      await selectSubject(tester, testSubjects[0]);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'A101');
      await tester.enterText(fields.at(1), '初回は教科書を持参');
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      expect(textIn(cell('A', thisMonday, 1), 'ネットワーク'), findsOneWidget);

      await tester.tap(find.text('閲覧'));
      await tester.pumpAndSettle();
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      expect(find.text(timetableSlotLabel(thisMonday, 1)), findsOneWidget);
      expect(find.text('初回は教科書を持参'), findsOneWidget);
      // 科目試験ではないのでバッジは出ない
      expect(find.text('科目試験'), findsNothing);

      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      expect(find.text(timetableSlotLabel(thisMonday, 1)), findsNothing);
    });

    testWidgets('登録ダイアログに科目試験のトグルがあり、最初はオフ', (tester) async {
      await openTimetable(tester);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('exam_switch')),
      );
      expect(toggle.value, isFalse);
    });

    testWidgets('科目試験は青系、通常の授業はモノトーンで表示される', (tester) async {
      await openTimetable(tester, seed: [network]);
      final context = tester.element(find.byType(TimetableScreen));
      final scheme = Theme.of(context).colorScheme;

      // 機能画面では共通モノトーンテーマのプライマリ色を使う
      expect(scheme.primary, kMonoInk);
      expect(scheme.primaryContainer, scheme.secondaryContainer);
      final homeContext = tester.element(find.byType(HomeScreen));
      expect(Theme.of(homeContext).colorScheme.primary, isNot(kMonoInk));
      expect(
        cellColor(tester, cell('A', thisMonday, 1)),
        scheme.primaryContainer,
      );

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 2));
      await tester.pumpAndSettle();
      await selectSubject(tester, testSubjects[2]);
      await tester.ensureVisible(find.byKey(const ValueKey('exam_switch')));
      await tester.tap(find.byKey(const ValueKey('exam_switch')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      expect(
        cellColor(tester, cell('A', thisMonday, 2)),
        const Color(0xFFDCEBFF),
      );
      expect(
        tester
            .widget<Text>(textIn(cell('A', thisMonday, 2), '前期試験'))
            .style
            ?.color,
        const Color(0xFF174EA6),
      );
      expect(
        cellColor(tester, cell('A', thisMonday, 1)),
        scheme.primaryContainer,
      );

      // 閲覧モードのポップアップにも「科目試験」と出る
      await tester.tap(find.text('閲覧'));
      await tester.pumpAndSettle();
      await tester.tap(cell('A', thisMonday, 2));
      await tester.pumpAndSettle();
      expect(find.text('科目試験'), findsOneWidget);
    });

    testWidgets('登録済みの科目試験を編集すると、トグルがオンで開き、オフにするとモノトーンに戻る', (tester) async {
      await openTimetable(tester, seed: [examEntry]);
      final context = tester.element(find.byType(TimetableScreen));
      final scheme = Theme.of(context).colorScheme;
      expect(
        cellColor(tester, cell('A', thisMonday, 2)),
        const Color(0xFFDCEBFF),
      );

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 2));
      await tester.pumpAndSettle();

      final examSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('exam_switch')),
      );
      expect(examSwitch.value, isTrue);
      expect(examSwitch.selected, isTrue);
      expect(examSwitch.selectedTileColor, const Color(0xFFDCEBFF));

      await tester.ensureVisible(find.byKey(const ValueKey('exam_switch')));
      await tester.tap(find.byKey(const ValueKey('exam_switch')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('更新する'));
      await tester.tap(find.text('更新する'));
      await tester.pumpAndSettle();

      expect(
        cellColor(tester, cell('A', thisMonday, 2)),
        scheme.primaryContainer,
      );
    });

    testWidgets('曜日の上に今週の日付が表示される', (tester) async {
      await openTimetable(tester);
      expectWeekDates(0);
    });

    testWidgets('日別では表示日の見出しを使い、曜日選択ボタンを表示しない', (tester) async {
      await openTimetable(tester);
      await goToNextWeek(tester);
      await tester.tap(find.text('日別'));
      await tester.pumpAndSettle();

      final day = TimetableDay.values[DateTime.now().weekday - 1];
      final selectedDate = weekDay(1, day);
      expect(
        find.text('${selectedDate.month}/${selectedDate.day}（${day.label}）'),
        findsOneWidget,
      );
      expect(
        find.text('${selectedDate.month}/${selectedDate.day}'),
        findsOneWidget,
      );
      expect(find.textContaining('〜'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();
      final nextDate = selectedDate.add(const Duration(days: 1));
      final nextDay = TimetableDay.values[nextDate.weekday - 1];
      expect(
        find.text('${nextDate.month}/${nextDate.day}（${nextDay.label}）'),
        findsOneWidget,
      );
      expect(find.text('${nextDate.month}/${nextDate.day}'), findsOneWidget);

      await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await tester.pumpAndSettle();
      expect(
        find.text('${selectedDate.month}/${selectedDate.day}（${day.label}）'),
        findsOneWidget,
      );
    });

    testWidgets('前・次の週ボタンで週を移動できる', (tester) async {
      await openTimetable(tester);

      expectWeekDates(0);

      await goToNextWeek(tester);
      expectWeekDates(1);

      await tester.tap(find.byTooltip('前の週'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('前の週'));
      await tester.pumpAndSettle();
      expectWeekDates(-1);

      await goToNextWeek(tester);
      expectWeekDates(0);
    });

    testWidgets('左右スワイプで週が切り替わる', (tester) async {
      await openTimetable(tester);

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();
      expectWeekDates(1);

      await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await tester.pumpAndSettle();
      expectWeekDates(0);
    });

    testWidgets('週が変わると、その週に登録した授業だけが表示される', (tester) async {
      await openTimetable(tester, seed: [network]);

      expect(textIn(cell('A', thisMonday, 1), 'ネットワーク'), findsOneWidget);

      // 来週には今週の授業は出ない
      await goToNextWeek(tester);
      expect(find.text('ネットワーク'), findsNothing);

      // 来週のマスに別の授業を登録する
      await switchToEditMode(tester);
      await tester.tap(cell('A', nextMonday, 1));
      await tester.pumpAndSettle();
      await selectSubject(tester, testSubjects[3]);
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();
      expect(textIn(cell('A', nextMonday, 1), '別の科目'), findsOneWidget);

      // 今週の内容は変わっていない
      await tester.tap(find.byTooltip('前の週'));
      await tester.pumpAndSettle();
      expect(textIn(cell('A', thisMonday, 1), 'ネットワーク'), findsOneWidget);
      expect(find.text('別の科目'), findsNothing);
    });

    testWidgets('科目を選ばないと登録できない', (tester) async {
      await openTimetable(tester);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      expect(find.text('科目を選択してください'), findsOneWidget);
      expect(find.text('登録する'), findsOneWidget);
    });

    testWidgets('科目は登録済みのものからしか選べない（自由入力欄はない）', (tester) async {
      await openTimetable(tester, subjects: [testSubjects[0], testSubjects[1]]);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      // テキスト入力欄は「教室」「連絡事項」の2つだけ（担当教員は科目から自動）
      expect(find.byType(TextFormField), findsNWidgets(2));

      await tester.tap(find.byKey(const ValueKey('subject_field')));
      await tester.pumpAndSettle();
      expect(find.text(subjectLabel(testSubjects[0])), findsOneWidget);
      expect(find.text(subjectLabel(testSubjects[1])), findsOneWidget);
      // 登録されていない科目は並ばない
      expect(find.text(subjectLabel(testSubjects[2])), findsNothing);
      expect(find.text(subjectLabel(testSubjects[3])), findsNothing);
    });

    testWidgets('登録済みの科目が1つも無いと、案内が出て登録できない', (tester) async {
      await openTimetable(tester, subjects: const []);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      expect(find.textContaining('登録済みの科目がありません'), findsOneWidget);

      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();
      expect(find.text('科目を選択してください'), findsOneWidget);
    });

    testWidgets('登録済みの授業を編集すると、科目が選ばれた状態で開く', (tester) async {
      await openTimetable(tester, seed: [network]);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      final field = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const ValueKey('subject_field')),
      );
      expect(field.initialValue, 'NW');
    });

    testWidgets('登録済みの授業を削除できる', (tester) async {
      await openTimetable(tester, seed: [network]);

      await switchToEditMode(tester);
      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('削除'));
      await tester.tap(find.text('削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(find.text('ネットワーク'), findsNothing);
    });

    testWidgets('閲覧モードでは空きマスをタップしても何も開かない', (tester) async {
      await openTimetable(tester);

      await tester.tap(cell('A', thisMonday, 1));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('canEdit が false なら編集への切り替えが表示されない', (tester) async {
      await openTimetable(tester, canEdit: false);

      expect(find.text('編集'), findsNothing);
      expect(find.byType(SegmentedButton<bool>), findsNothing);
    });

    testWidgets('学生は所属クラスのタブだけ表示され、絞り込みは外せない', (tester) async {
      await openTimetable(
        tester,
        withDefaultClasses: false,
        classes: [classA, classB, classC],
        viewer: const TimetableViewer.student(classIds: {'B'}),
      );

      expect(find.text(tabLabel(classB)), findsOneWidget);
      expect(find.text(tabLabel(classA)), findsNothing);
      expect(find.text(tabLabel(classC)), findsNothing);
      expect(find.text('自分に関連のみ'), findsNothing);
    });

    testWidgets('教員は自分が担当する授業のあるクラスのタブだけ表示される', (tester) async {
      await openTimetable(
        tester,
        seed: [network, examB],
        viewer: const TimetableViewer.teacher(name: '佐藤花子'),
      );

      expect(find.text(tabLabel(classB)), findsOneWidget);
      expect(find.text(tabLabel(classA)), findsNothing);
    });

    testWidgets('関連するクラスが無い場合はメッセージが出る', (tester) async {
      await openTimetable(
        tester,
        viewer: const TimetableViewer.student(classIds: {}),
      );

      expect(find.textContaining('所属しているクラスの時間割がありません'), findsOneWidget);
    });

    testWidgets('クラスが1つも登録されていないときは、クラス機能での作成を促すメッセージが出る', (tester) async {
      await openTimetable(tester, withDefaultClasses: false, classes: const []);

      expect(find.textContaining('クラスがありません'), findsOneWidget);
    });

    testWidgets('時限数の設定が時間割の行数に反映される', (tester) async {
      final settings = TimetablePeriodSettings(
        config: TimetablePeriodConfig.defaults.withPeriodCount(6),
      );
      await openTimetable(tester, periodSettings: settings);

      expect(cell('A', thisMonday, 6), findsOneWidget);
      expect(find.text('6限'), findsOneWidget);
    });
  });

  group('ホームの「今日の時間割」', () {
    final today = timetableDateOnly(DateTime.now());
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final todayTitle =
        '今日の時間割（${TimetableDay.values[today.weekday - 1].label}）';

    Finder cellOnToday(String classId, int period) =>
        find.byKey(timetableCellKey(classId, today, period));

    Future<void> openHome(
      WidgetTester tester,
      List<TimetableEntry> seed, {
      TimetableViewer viewer = const TimetableViewer.everyone(),
    }) async {
      final classRepository = InMemoryClassRepository(
        courses: [infoSystem],
        classes: [classA, classB],
      );
      final subjectRepository = InMemorySubjectRepository(seed: testSubjects);
      await tester.pumpWidget(
        NexusApp(
          subjectRepository: subjectRepository,
          classRepository: classRepository,
          timetableRepository: InMemoryTimetableRepository(
            classRepository: classRepository,
            subjectRepository: subjectRepository,
            seed: seed,
          ),
          timetableViewer: viewer,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('今日の授業だけが時限順に出て、他の日の授業は出ない', (tester) async {
      await openHome(tester, [
        // 時限順でない並べ方で登録して、表示側で並べ替えられることも確かめる
        examEntry.withDate(today),
        network.withDate(today),
        network.withDate(tomorrow).copyWith(subjectName: '明日の授業'),
      ]);

      expect(find.text(todayTitle), findsOneWidget);
      expect(find.text('ネットワーク'), findsOneWidget);
      expect(find.text('前期試験'), findsOneWidget);
      expect(find.text('A101'), findsOneWidget);
      expect(find.text('明日の授業'), findsNothing);
      expect(
        tester.getTopLeft(find.text('1限')).dy,
        lessThan(tester.getTopLeft(find.text('2限')).dy),
      );
    });

    testWidgets('今日の授業が無いときはその旨を表示する', (tester) async {
      await openHome(tester, [network.withDate(tomorrow)]);

      expect(find.text(todayTitle), findsOneWidget);
      expect(find.text('今日の授業はありません'), findsOneWidget);

      await tester.tap(find.text(todayTitle));
      await tester.pumpAndSettle();
      expect(find.text('今日の授業はありません'), findsOneWidget);

      await tester.tap(find.text('今日の授業はありません'));
      await tester.pumpAndSettle();
      final todayWeekday = TimetableDay.values[today.weekday - 1];
      expect(
        find.text('${today.month}/${today.day}（${todayWeekday.label}）'),
        findsOneWidget,
      );
      expect(find.byTooltip('次の日'), findsOneWidget);
      expect(find.textContaining('〜'), findsNothing);
    });

    testWidgets('学生は所属クラスの授業だけが出る', (tester) async {
      await openHome(tester, [
        network.withDate(today),
        examB.withDate(today),
      ], viewer: const TimetableViewer.student(classIds: {'B'}));

      expect(find.text('データベース'), findsOneWidget);
    });

    testWidgets('時間割を編集してホームに戻ると、今日の時間割に反映される', (tester) async {
      await openHome(tester, const []);
      expect(find.text('今日の授業はありません'), findsOneWidget);

      await tester.tap(find.text('時間割'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('編集'));
      await tester.pumpAndSettle();
      await tester.tap(cellOnToday('A', 1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subject_field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(subjectLabel(testSubjects[0])).last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('登録する'));
      await tester.tap(find.text('登録する'));
      await tester.pumpAndSettle();

      // サイドバーの「ホーム」で戻る
      await tester.tap(find.text('ホーム'));
      await tester.pumpAndSettle();

      expect(find.text('今日の授業はありません'), findsNothing);
      expect(find.text('ネットワーク'), findsOneWidget);
    });
  });

  group('TimetableViewer', () {
    test('everyone はすべてのクラスに関連する', () {
      expect(const TimetableViewer.everyone().isRelatedTo(classA, []), isTrue);
    });

    test('student は所属クラスだけに関連する', () {
      const viewer = TimetableViewer.student(classIds: {'A', 'B'});
      expect(viewer.isRelatedTo(classA, []), isTrue);
      expect(viewer.isRelatedTo(classB, []), isTrue);
      expect(viewer.isRelatedTo(classC, []), isFalse);
    });

    test('teacher は担当教員欄に名前があるクラスに関連する', () {
      const viewer = TimetableViewer.teacher(name: '山田太郎');
      expect(viewer.isRelatedTo(classA, [network]), isTrue);
      expect(viewer.isRelatedTo(classB, [examB]), isFalse);
      expect(viewer.isRelatedTo(classC, []), isFalse);
    });

    test('teacher は複数名表記・空白の違いを吸収し、部分一致はしない', () {
      final multi = network.copyWith(teacher: '佐藤花子、山田 太郎');
      const viewer = TimetableViewer.teacher(name: '山田太郎');
      expect(viewer.isRelatedTo(classA, [multi]), isTrue);

      final similar = network.copyWith(teacher: '山田太郎丸');
      expect(viewer.isRelatedTo(classA, [similar]), isFalse);
    });

    test('teacher は担任クラスを classIds で追加できる', () {
      const viewer = TimetableViewer.teacher(name: '山田太郎', classIds: {'C'});
      expect(viewer.isRelatedTo(classC, []), isTrue);
    });
  });
}
