import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/records/grade_scale.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/settings/feature_settings.dart';
import 'package:nexus/features/settings/grade_settings.dart';
import 'package:nexus/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('GradeScale', () {
    test('既定の5段階評価（秀・優・良・可・不可）の境界値', () {
      const scale = GradeScale();
      expect(scale.levelCount, 5);
      expect(scale.evaluate(100), '秀');
      expect(scale.evaluate(90), '秀');
      expect(scale.evaluate(89), '優');
      expect(scale.evaluate(80), '優');
      expect(scale.evaluate(79), '良');
      expect(scale.evaluate(70), '良');
      expect(scale.evaluate(69), '可');
      expect(scale.evaluate(60), '可');
      expect(scale.evaluate(59), '不可');
      expect(scale.evaluate(0), '不可');
    });

    test('5・4・3・2・1 や 2段階・3段階・4段階など任意の段階数で評価できる', () {
      const fiveNumbers = GradeScale(
        bands: [
          GradeBand(label: '5', minScore: 90),
          GradeBand(label: '4', minScore: 80),
          GradeBand(label: '3', minScore: 70),
          GradeBand(label: '2', minScore: 60),
          GradeBand(label: '1', minScore: 0),
        ],
      );
      expect(fiveNumbers.evaluate(95), '5');
      expect(fiveNumbers.evaluate(85), '4');
      expect(fiveNumbers.evaluate(75), '3');
      expect(fiveNumbers.evaluate(65), '2');
      expect(fiveNumbers.evaluate(55), '1');

      const threeLevels = GradeScale(
        bands: [
          GradeBand(label: '優', minScore: 80),
          GradeBand(label: '良', minScore: 60),
          GradeBand(label: '可', minScore: 0),
        ],
      );
      expect(threeLevels.evaluate(80), '優');
      expect(threeLevels.evaluate(60), '良');
      expect(threeLevels.evaluate(59), '可');

      const twoLevels = GradeScale(
        bands: [
          GradeBand(label: '合格', minScore: 60),
          GradeBand(label: '不合格', minScore: 0),
        ],
      );
      expect(twoLevels.evaluate(60), '合格');
      expect(twoLevels.evaluate(59), '不合格');
    });

    test('段階数の増減と削除で基準点の順序が保たれる', () {
      const base = GradeScale();
      final six = base.withLevelCount(6);
      expect(six.levelCount, 6);
      expect(six.validate(), isNull);
      expect(six.bands[4].minScore, 50);
      expect(six.bands.last.label, '不可');

      final ten = base.withLevelCount(kMaxGradeLevelCount);
      expect(ten.levelCount, kMaxGradeLevelCount);
      expect(ten.validate(), isNull);

      final two = base.withLevelCount(kMinGradeLevelCount);
      expect(two.levelCount, 2);
      expect(two.validate(), isNull);
      expect(two.bands.first.label, '秀');
      expect(two.bands.last.label, '不可');

      // 最下位を削除しても新しい最下位の minScore が 0 になり有効のまま
      final droppedLast = base.removeBandAt(4);
      expect(droppedLast.levelCount, 4);
      expect(droppedLast.bands.last, const GradeBand(label: '可', minScore: 0));
      expect(droppedLast.validate(), isNull);
    });

    test('基準点の変更は前後の段階の範囲内に収まる', () {
      const base = GradeScale();
      // 優(80)を秀(90)以上にしようとしても 89 に収まる
      expect(base.withThreshold(1, 95).bands[1].minScore, 89);
      // 優(80)を良(70)以下にしようとしても 71 に収まる
      expect(base.withThreshold(1, 65).bands[1].minScore, 71);
    });

    test('重複名や空の評価名・不正な順序を検証で弾く', () {
      const emptyLabel = GradeScale(
        bands: [
          GradeBand(label: '  ', minScore: 60),
          GradeBand(label: '不可', minScore: 0),
        ],
      );
      expect(emptyLabel.validate(), isNotNull);

      const duplicate = GradeScale(
        bands: [
          GradeBand(label: 'A', minScore: 80),
          GradeBand(label: 'A', minScore: 0),
        ],
      );
      expect(duplicate.validate(), isNotNull);

      const badOrder = GradeScale(
        bands: [
          GradeBand(label: 'A', minScore: 70),
          GradeBand(label: 'B', minScore: 80),
          GradeBand(label: 'C', minScore: 0),
        ],
      );
      expect(badOrder.validate(), isNotNull);
    });
  });

  group('GradeSettings 永続化', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('保存が無いときは既定の5段階（秀・優・良・可・不可）', () async {
      final settings = await GradeSettings.load();
      expect(settings.scale, const GradeScale());
    });

    test('54321 や 3段階など任意の評価設定を保存して再読込できる', () async {
      final first = await GradeSettings.load();
      const custom = GradeScale(
        bands: [
          GradeBand(label: '5', minScore: 85),
          GradeBand(label: '4', minScore: 70),
          GradeBand(label: '3', minScore: 55),
          GradeBand(label: '2', minScore: 40),
          GradeBand(label: '1', minScore: 0),
        ],
      );
      first.setScale(custom);

      final second = await GradeSettings.load();
      expect(second.scale, custom);

      const threeLevel = GradeScale(
        bands: [
          GradeBand(label: 'S', minScore: 85),
          GradeBand(label: 'A', minScore: 60),
          GradeBand(label: 'B', minScore: 0),
        ],
      );
      second.setScale(threeLevel);

      final third = await GradeSettings.load();
      expect(third.scale, threeLevel);
    });

    test('旧形式の基準点キー（秀・優・良・可）から自動で引き継ぐ', () async {
      SharedPreferences.setMockInitialValues({
        GradeSettings.shuKey: 95,
        GradeSettings.yuKey: 85,
        GradeSettings.ryoKey: 75,
        GradeSettings.kaKey: 65,
      });

      final settings = await GradeSettings.load();
      expect(settings.scale.bands.map((b) => b.label), ['秀', '優', '良', '可', '不可']);
      expect(settings.scale.bands.map((b) => b.minScore), [95, 85, 75, 65, 0]);
    });
  });

  group('成績設定画面 UI', () {
    Widget buildScreen(GradeSettings gradeSettings) => MaterialApp(
          home: SettingsScreen(
            settings: FeatureSettings(),
            gradeSettings: gradeSettings,
            academicSettings: AcademicSettings(),
            section: SettingsSection.grade,
          ),
        );

    testWidgets('5・4・3・2・1 や 2段階（合格・不合格）へ編集して設定できる', (tester) async {
      final settings = GradeSettings();
      await tester.pumpWidget(buildScreen(settings));

      const labels = ['5', '4', '3', '2', '1'];
      for (var i = 0; i < labels.length; i++) {
        await tester.enterText(find.byKey(gradeLabelFieldKey(i)), labels[i]);
      }
      await tester.pump();

      expect(settings.scale.evaluate(90), '5');
      expect(settings.scale.evaluate(59), '1');
      final listFinder = find.byType(ListView);
      await tester.drag(listFinder, const Offset(0, -400));
      await tester.pump();
      expect(
        find.textContaining(
          '5 90点以上 / 4 80点以上 / 3 70点以上 / 2 60点以上 / 1 60点未満',
        ),
        findsOneWidget,
      );

      await tester.drag(listFinder, const Offset(0, 400));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(kGradeCountDownKey));
        await tester.pump();
      }
      await tester.enterText(find.byKey(gradeLabelFieldKey(0)), '合格');
      await tester.enterText(find.byKey(gradeLabelFieldKey(1)), '不合格');
      await tester.pump();

      expect(settings.scale.levelCount, 2);
      expect(settings.scale.evaluate(90), '合格');
      expect(settings.scale.evaluate(89), '不合格');
      expect(tester.widget<Text>(find.byKey(kGradeCountValueKey)).data, '2');
    });

    testWidgets('段階数の増減・評価名の編集・基準点の直接入力・行削除ができる', (tester) async {
      final settings = GradeSettings();
      await tester.pumpWidget(buildScreen(settings));

      // 5段階 → 3段階へ減らす
      await tester.tap(find.byKey(kGradeCountDownKey));
      await tester.pump();
      await tester.tap(find.byKey(kGradeCountDownKey));
      await tester.pump();

      expect(settings.scale.levelCount, 3);
      expect(find.byKey(gradeLabelFieldKey(2)), findsOneWidget);
      expect(find.byKey(gradeLabelFieldKey(3)), findsNothing);

      // 評価名を自由に入力（3・2・1）
      await tester.enterText(find.byKey(gradeLabelFieldKey(0)), '3');
      await tester.enterText(find.byKey(gradeLabelFieldKey(1)), '2');
      await tester.enterText(find.byKey(gradeLabelFieldKey(2)), '1');
      await tester.pump();

      // 0番目の基準点を 90 → 89 に下げる
      await tester.tap(find.byKey(gradeDownKey(0)));
      await tester.pump();

      expect(settings.scale.bands, const [
        GradeBand(label: '3', minScore: 89),
        GradeBand(label: '2', minScore: 80),
        GradeBand(label: '1', minScore: 0),
      ]);
      expect(settings.scale.evaluate(89), '3');
      expect(settings.scale.evaluate(79), '1');

      // 基準点をタップしてダイアログから 85 を直接入力
      await tester.tap(find.byKey(gradeValueKey(0)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '85');
      await tester.tap(find.text('決定'));
      await tester.pumpAndSettle();
      expect(settings.scale.bands.first.minScore, 85);

      // 真ん中の行を削除して2段階（3・1）にする
      await tester.tap(find.byKey(gradeDeleteKey(1)));
      await tester.pump();
      expect(settings.scale.bands, const [
        GradeBand(label: '3', minScore: 85),
        GradeBand(label: '1', minScore: 0),
      ]);
    });

    testWidgets('評価名が重複・空の間はエラーを表示し、有効な設定を壊さない', (tester) async {
      final settings = GradeSettings();
      await tester.pumpWidget(buildScreen(settings));

      await tester.enterText(find.byKey(gradeLabelFieldKey(0)), '');
      await tester.pump();

      expect(find.textContaining('評価名を入力してください'), findsOneWidget);
      expect(settings.scale.bands.first.label, '秀');

      await tester.enterText(find.byKey(gradeLabelFieldKey(0)), '優');
      await tester.pump();

      expect(find.textContaining('評価名「優」が重複しています'), findsOneWidget);
      expect(settings.scale.bands.first.label, '秀');

      await tester.enterText(find.byKey(gradeLabelFieldKey(0)), 'S');
      await tester.pump();

      expect(settings.scale.bands.first.label, 'S');
    });
  });
}
