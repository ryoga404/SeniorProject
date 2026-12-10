import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/school_class/class_list_screen.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';

const infoSystem = Course(id: 'IS', name: '情報システム科', years: 3);
const infoProcessing = Course(id: 'IP', name: '情報処理科', years: 2);

InMemoryClassRepository repositoryWithCourses({
  List<SchoolClass> classes = const [],
}) =>
    InMemoryClassRepository(
      courses: [infoSystem, infoProcessing],
      classes: classes,
    );

/// アプリを起動し、ホーム画面の「クラス」ボタンから一覧を開く
Future<void> openClassList(
  WidgetTester tester,
  ClassRepository repository,
) async {
  await tester.pumpWidget(
    NexusApp(
      subjectRepository: InMemorySubjectRepository(),
      classRepository: repository,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('クラス'));
  await tester.pumpAndSettle();
}

Future<void> openForm(WidgetTester tester, ClassRepository repository) async {
  await openClassList(tester, repository);
  await tester.tap(find.text('クラスを作成'));
  await tester.pumpAndSettle();
}

Future<void> selectCourse(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> submit(WidgetTester tester) async {
  await tester.ensureVisible(find.text('登録する'));
  await tester.tap(find.text('登録する'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('クラス一覧ではクラスIDを表示しない', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ClassListScreen(
          repository: repositoryWithCourses(
            classes: const [
              SchoolClass(
                id: 'IS1A',
                year: 2026,
                courseId: 'IS',
                grade: 1,
                name: '1年A組',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1年A組'), findsOneWidget);
    expect(find.text('IS1A'), findsNothing);
  });

  testWidgets('クラスが無いときは案内が表示される', (tester) async {
    await openClassList(tester, repositoryWithCourses());

    expect(find.text('クラスがありません'), findsOneWidget);
  });

  testWidgets('登録済みのクラスが年度・学科・学年つきで一覧に表示される', (tester) async {
    await openClassList(
      tester,
      repositoryWithCourses(
        classes: const [
          SchoolClass(
            id: 'IS1A',
            year: 2026,
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ],
      ),
    );

    expect(find.text('1年A組'), findsOneWidget);
    expect(find.text('IS1A'), findsNothing);
    expect(find.text('2026年度 ・ 情報システム科 ・ 1年'), findsOneWidget);
  });

  testWidgets('クラスを作成すると一覧に追加される', (tester) async {
    await openForm(tester, repositoryWithCourses());

    await tester.enterText(find.byKey(const ValueKey('class_id')), 'IS2B');
    await tester.enterText(find.byKey(const ValueKey('class_name')), '2年B組');
    await selectCourse(tester, '情報システム科（IS）');
    await tester.tap(find.text('2年'));
    await tester.pumpAndSettle();
    await submit(tester);

    expect(find.text('2年B組'), findsOneWidget);
    expect(find.text('IS2B'), findsNothing);
    expect(
      find.text('${currentSchoolYear()}年度 ・ 情報システム科 ・ 2年'),
      findsOneWidget,
    );
  });

  testWidgets('年度の初期値は今の年度', (tester) async {
    await openForm(tester, repositoryWithCourses());

    final field = tester.widget<TextFormField>(
      find.byKey(const ValueKey('class_year')),
    );
    expect(field.controller?.text, '${currentSchoolYear()}');
  });

  testWidgets('学年は選んだ学科の修業年限までしか選べない', (tester) async {
    await openForm(tester, repositoryWithCourses());

    expect(find.text('学科を選ぶと学年を選べます'), findsOneWidget);

    await selectCourse(tester, '情報処理科（IP）');
    expect(find.text('1年'), findsOneWidget);
    expect(find.text('2年'), findsOneWidget);
    expect(find.text('3年'), findsNothing);

    await selectCourse(tester, '情報システム科（IS）');
    expect(find.text('3年'), findsOneWidget);
  });

  testWidgets('未入力のまま登録しようとすると入力を促される', (tester) async {
    await openForm(tester, repositoryWithCourses());

    await submit(tester);

    expect(find.text('クラスIDを入力してください'), findsOneWidget);
    expect(find.text('学科を選んでください'), findsOneWidget);
    expect(find.text('クラス名を入力してください'), findsOneWidget);
  });

  testWidgets('年度が範囲外だと登録できない', (tester) async {
    await openForm(tester, repositoryWithCourses());

    await tester.enterText(find.byKey(const ValueKey('class_id')), 'IS1A');
    await tester.enterText(find.byKey(const ValueKey('class_year')), '1999');
    await tester.enterText(find.byKey(const ValueKey('class_name')), '1年A組');
    await selectCourse(tester, '情報システム科（IS）');
    await submit(tester);

    expect(find.textContaining('年度は'), findsOneWidget);
    expect(find.text('クラスの作成'), findsOneWidget);
  });

  testWidgets('既存のクラスIDで作成するとエラーが表示される', (tester) async {
    await openForm(
      tester,
      repositoryWithCourses(
        classes: [
          SchoolClass(
            id: 'IS1A',
            year: currentSchoolYear(),
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ],
      ),
    );

    await tester.enterText(find.byKey(const ValueKey('class_id')), 'IS1A');
    await tester.enterText(find.byKey(const ValueKey('class_name')), '1年B組');
    await selectCourse(tester, '情報システム科（IS）');
    await submit(tester);

    expect(find.text('クラスID「IS1A」は既に登録されています'), findsOneWidget);
  });

  testWidgets('同じ年度・学科・学年・クラス名で作成するとエラーが表示される', (tester) async {
    await openForm(
      tester,
      repositoryWithCourses(
        classes: [
          SchoolClass(
            id: 'IS1A',
            year: currentSchoolYear(),
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ],
      ),
    );

    await tester.enterText(find.byKey(const ValueKey('class_id')), 'IS1A-2');
    await tester.enterText(find.byKey(const ValueKey('class_name')), '1年A組');
    await selectCourse(tester, '情報システム科（IS）');
    await submit(tester);

    expect(
      find.text('同じ年度・学科・学年に「1年A組」というクラスが既にあります'),
      findsOneWidget,
    );
  });

  testWidgets('学科が無いときは案内が出て、その場で学科を追加して選べる', (tester) async {
    await openForm(tester, InMemoryClassRepository());

    expect(find.textContaining('まだ学科がありません'), findsOneWidget);

    await tester.tap(find.text('学科を追加'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('course_id')), 'IS');
    await tester.enterText(
      find.byKey(const ValueKey('course_name')),
      '情報システム科',
    );
    await tester.enterText(find.byKey(const ValueKey('course_years')), '3');
    await tester.tap(find.text('追加する'));
    await tester.pumpAndSettle();

    // 追加した学科が選ばれ、その修業年限までの学年が選べる
    expect(find.text('情報システム科（IS）'), findsOneWidget);
    expect(find.text('3年'), findsOneWidget);
    expect(find.textContaining('まだ学科がありません'), findsNothing);
  });

  testWidgets('学科の追加では、既存の学科IDや修業年限の誤りがエラーになる', (tester) async {
    await openForm(tester, repositoryWithCourses());

    await tester.tap(find.text('学科を追加'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('course_id')), 'IS');
    await tester.enterText(
      find.byKey(const ValueKey('course_name')),
      '別の学科',
    );
    await tester.enterText(find.byKey(const ValueKey('course_years')), '9');
    await tester.tap(find.text('追加する'));
    await tester.pumpAndSettle();
    expect(find.textContaining('修業年限は'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('course_years')), '2');
    await tester.tap(find.text('追加する'));
    await tester.pumpAndSettle();
    expect(find.text('学科ID「IS」は既に登録されています'), findsOneWidget);
  });

  testWidgets('一覧は年度・学科・学年で絞り込める', (tester) async {
    await openClassList(
      tester,
      repositoryWithCourses(
        classes: const [
          SchoolClass(
              id: '1', year: 2025, courseId: 'IS', grade: 1, name: '旧1年A組'),
          SchoolClass(
              id: '2', year: 2026, courseId: 'IS', grade: 1, name: '1年A組'),
          SchoolClass(
              id: '3', year: 2026, courseId: 'IP', grade: 2, name: '情報処理2年'),
        ],
      ),
    );
    expect(find.byType(ListTile), findsNWidgets(3));

    Future<void> openFilter() async {
      await tester.tap(find.byKey(const ValueKey('class_filter_button')));
      await tester.pumpAndSettle();
    }

    Future<void> apply() async {
      await tester.tap(find.text('適用'));
      await tester.pumpAndSettle();
    }

    await openFilter();
    await tester.tap(find.widgetWithText(ChoiceChip, '2026年度'));
    await apply();
    expect(find.text('旧1年A組'), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(2));

    await openFilter();
    await tester.tap(find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('情報処理科').last);
    await tester.pumpAndSettle();
    await apply();
    expect(find.text('情報処理2年'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);

    await openFilter();
    await tester.tap(find.widgetWithText(ChoiceChip, '1年'));
    await apply();
    expect(find.text('該当するクラスがありません'), findsOneWidget);

    await tester.tap(find.text('解除'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(3));
  });
}
