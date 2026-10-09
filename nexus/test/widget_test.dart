import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/settings/app_feature.dart';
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

/// アプリを起動し、ホーム画面の「科目」ボタンから授業科目の一覧を開く
Future<void> _openSubjectList(WidgetTester tester) async {
  await _pumpApp(tester);
  await tester.tap(find.text('科目'));
  await tester.pumpAndSettle();
}

/// ホーム画面下部の「設定」タブから設定画面を開く
Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.text('設定'));
  await tester.pumpAndSettle();
}

void main() {
  group('ホーム画面と設定', () {
    testWidgets('ホーム画面には機能ボタンが並び、タブは設定のみ', (tester) async {
      await _pumpApp(tester);

      expect(find.text('時間割'), findsOneWidget);
      expect(find.text('科目'), findsOneWidget);
      expect(find.text('クラス'), findsOneWidget);
      expect(find.text('設定'), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNothing);
    });

    testWidgets('機能ボタンをタップするとその画面が開く', (tester) async {
      await _pumpApp(tester);

      await tester.tap(find.text('科目'));
      await tester.pumpAndSettle();
      expect(find.text('授業科目'), findsOneWidget);
    });

    testWidgets('設定にはすべての機能のトグルがあり、最初はすべて有効', (tester) async {
      await _pumpApp(tester);
      await _openSettings(tester);

      for (final feature in AppFeature.values) {
        final tile = tester.widget<SwitchListTile>(
          find.byKey(ValueKey('feature_switch_${feature.name}')),
        );
        expect(tile.value, isTrue, reason: feature.label);
      }
    });

    testWidgets('トグルをオフにするとホーム画面のボタンが消え、オンで戻る', (tester) async {
      await _pumpApp(tester);
      await _openSettings(tester);

      await tester.tap(find.byKey(const ValueKey('feature_switch_timetable')));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('時間割'), findsNothing);
      expect(find.text('科目'), findsOneWidget);

      await _openSettings(tester);
      await tester.tap(find.byKey(const ValueKey('feature_switch_timetable')));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('時間割'), findsOneWidget);
    });

    testWidgets('すべての機能をオフにすると案内メッセージが出る', (tester) async {
      await _pumpApp(tester);
      await _openSettings(tester);

      for (final feature in AppFeature.values) {
        await tester.tap(find.byKey(ValueKey('feature_switch_${feature.name}')));
        await tester.pumpAndSettle();
      }

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('有効な機能がありません'), findsOneWidget);
    });
  });

  testWidgets('授業科目の一覧が表示され、キーワードで検索できる', (tester) async {
    await _openSubjectList(tester);

    expect(find.text('プログラミング基礎'), findsOneWidget);
    expect(find.text('データベース基礎'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'データベース');
    await tester.pumpAndSettle();

    expect(find.text('データベース基礎'), findsOneWidget);
    expect(find.text('プログラミング基礎'), findsNothing);
  });

  testWidgets('授業科目を作成すると一覧に追加される', (tester) async {
    await _openSubjectList(tester);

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
    await _openSubjectList(tester);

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
    await _openSubjectList(tester);

    // 画面外に出ないよう検索で1件に絞ってから開く
    await tester.enterText(find.byType(TextField), '卒業研究');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '卒業研究'));
    await tester.pumpAndSettle();
    expect(find.text('授業科目の確認'), findsOneWidget);

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('削除する'));
    await tester.pumpAndSettle();

    expect(find.text('該当する授業科目がありません'), findsOneWidget);
  });
}
