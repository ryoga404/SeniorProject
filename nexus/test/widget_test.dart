import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/subject/subject_sample_data.dart';
import 'package:nexus/main.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(
    NexusApp(
      subjectRepository: InMemorySubjectRepository(seed: sampleSubjects),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('授業科目の一覧が表示され、キーワードで検索できる', (tester) async {
    await _pumpApp(tester);

    expect(find.text('プログラミング基礎'), findsOneWidget);
    expect(find.text('データベース基礎'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'データベース');
    await tester.pumpAndSettle();

    expect(find.text('データベース基礎'), findsOneWidget);
    expect(find.text('プログラミング基礎'), findsNothing);
  });

  testWidgets('授業科目を作成すると一覧に追加される', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.text('科目を作成'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'AA001');
    await tester.enterText(fields.at(1), '新しい科目');
    await tester.enterText(fields.at(2), '情報システム科');

    await tester.ensureVisible(find.text('登録する'));
    await tester.tap(find.text('登録する'));
    await tester.pumpAndSettle();

    expect(find.text('新しい科目'), findsOneWidget);
  });

  testWidgets('既存の科目IDで作成するとエラーが表示される', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.text('科目を作成'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'IT101');
    await tester.enterText(fields.at(1), '重複科目');
    await tester.enterText(fields.at(2), '情報システム科');

    await tester.ensureVisible(find.text('登録する'));
    await tester.tap(find.text('登録する'));
    await tester.pumpAndSettle();

    expect(find.text('科目ID「IT101」は既に登録されています'), findsOneWidget);
  });

  testWidgets('授業科目を削除すると一覧から消える', (tester) async {
    await _pumpApp(tester);

    // 画面外に出ないよう検索で1件に絞ってから開く
    await tester.enterText(find.byType(TextField), '卒業研究');
    await tester.pumpAndSettle();
    await tester.tap(find.text('卒業研究'));
    await tester.pumpAndSettle();
    expect(find.text('授業科目の確認'), findsOneWidget);

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('削除する'));
    await tester.pumpAndSettle();

    expect(find.text('該当する授業科目がありません'), findsOneWidget);
  });
}
