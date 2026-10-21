import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/settings/app_feature.dart';
import 'package:nexus/features/settings/display_settings.dart';
import 'package:nexus/features/settings/lite_mode.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/subject/subject_sample_data.dart';
import 'package:nexus/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpApp(WidgetTester tester, DisplaySettings display) async {
  // 機能の一覧が画面に収まるよう、広めの画面にする
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    NexusApp(
      subjectRepository: InMemorySubjectRepository(seed: sampleSubjects),
      displaySettings: display,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('DisplaySettings', () {
    test('省略すると通常表示で始まる', () {
      expect(DisplaySettings().liteMode, isFalse);
    });

    test('変更すると通知され、同じ値なら通知しない', () {
      final settings = DisplaySettings();
      var notified = 0;
      settings.addListener(() => notified++);

      settings.setLiteMode(true);
      settings.setLiteMode(true);
      expect(notified, 1);

      settings.setLiteMode(false);
      expect(notified, 2);
    });

    test('端末に保存され、次回起動時に復元される', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();

      final settings = DisplaySettings.fromPreferences(preferences);
      expect(settings.liteMode, isFalse);

      settings.setLiteMode(true);
      await Future<void>.delayed(Duration.zero);

      expect(DisplaySettings.fromPreferences(preferences).liteMode, isTrue);
    });
  });

  group('buildAppTheme', () {
    test('軽量版は波紋と影をなくす', () {
      final lite = buildAppTheme(lite: true);
      final normal = buildAppTheme(lite: false);

      expect(lite.splashFactory, NoSplash.splashFactory);
      expect(lite.shadowColor, Colors.transparent);
      expect(normal.shadowColor, isNot(Colors.transparent));
    });
  });

  group('ホーム画面', () {
    testWidgets('通常表示は大きなボタン、軽量モードは文字だけの一覧になる', (tester) async {
      await _pumpApp(tester, DisplaySettings());
      expect(find.byType(ListTile), findsNothing);
      for (final feature in AppFeature.values) {
        expect(find.text(feature.label), findsOneWidget);
      }

      await _pumpApp(tester, DisplaySettings(liteMode: true));
      expect(find.byType(ListTile), findsNWidgets(AppFeature.values.length));
      for (final feature in AppFeature.values) {
        expect(find.byKey(ValueKey('home_item_${feature.name}')), findsOneWidget);
      }
    });

    testWidgets('設定画面のスイッチで、開いたまま軽量モードに切り替わる', (tester) async {
      final display = DisplaySettings();
      await _pumpApp(tester, display);
      expect(find.byType(ListTile), findsNothing);

      await tester.tap(find.text('設定'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lite_mode_switch')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lite_mode_switch')));
      await tester.pumpAndSettle();

      // 切り替えても設定画面は閉じない
      expect(display.liteMode, isTrue);
      expect(find.byKey(const ValueKey('lite_mode_switch')), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNWidgets(AppFeature.values.length));
    });

    testWidgets('機能を開くと、軽量モードでも一覧から画面を開ける', (tester) async {
      await _pumpApp(tester, DisplaySettings(liteMode: true));

      await tester.tap(find.byKey(ValueKey('home_item_${AppFeature.subject.name}')));
      await tester.pumpAndSettle();

      expect(find.text('プログラミング基礎'), findsOneWidget);
    });
  });
}
