import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/mono_form_theme.dart';
import 'package:nexus/features/home/home_dashboard.dart';
import 'package:nexus/features/settings/theme_color_settings.dart';
import 'package:nexus/features/shell/mobile_more_menu.dart';
import 'package:nexus/features/shell/mono_list_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('テーマカラーは端末の設定に保存される', () async {
    final settings = await ThemeColorSettings.load();

    expect(settings.color, ThemeColorOption.blue);
    expect(await settings.setColor(ThemeColorOption.orange), isTrue);

    final restored = await ThemeColorSettings.load();
    expect(restored.color, ThemeColorOption.orange);
  });

  test('モノトーン画面の選択色はテーマカラーに追従する', () {
    final selectionColor = ThemeColorOption.green.color;
    final base = ThemeData().copyWith(
      colorScheme: ThemeData().colorScheme.copyWith(
        secondaryContainer: selectionColor,
      ),
    );

    final theme = monoFormTheme(base);

    expect(theme.colorScheme.primaryContainer, selectionColor);
    expect(theme.navigationBarTheme.indicatorColor, selectionColor);
  });

  testWidgets('スマホの「その他」メニューの各ボタンにテーマカラーを使う', (tester) async {
    final selectionColor = ThemeColorOption.yellow.color;
    final base = ThemeData().copyWith(
      colorScheme: ThemeData().colorScheme.copyWith(
        secondaryContainer: selectionColor,
      ),
    );
    const firstItemKey = ValueKey('more_first');
    const selectedItemKey = ValueKey('more_selected');

    await tester.pumpWidget(
      MaterialApp(
        theme: base,
        home: Scaffold(
          body: MobileMoreMenu(
            open: true,
            onClose: () {},
            sections: [
              MoreMenuSection(
                title: '設定',
                items: [
                  MoreMenuItem(
                    itemKey: firstItemKey,
                    label: '設定A',
                    icon: Icons.settings,
                    onTap: () {},
                  ),
                  MoreMenuItem(
                    itemKey: selectedItemKey,
                    label: '設定B',
                    icon: Icons.palette,
                    selected: true,
                    onTap: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final itemKey in [firstItemKey, selectedItemKey]) {
      final tile = find.byKey(itemKey);
      final tileContainer = tester.widget<Container>(
        find.descendant(of: tile, matching: find.byType(Container)).first,
      );
      expect((tileContainer.decoration as BoxDecoration).color, selectionColor);
    }
  });

  test('ダークモード時の monoFormTheme はニュートラルな暗いモノトーン配色を使う', () {
    const option = ThemeColorOption.blue;
    final base = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: ColorScheme.dark(
        secondaryContainer: option.darkColor,
        onSecondaryContainer: option.darkOnColor,
      ),
    );

    final theme = monoFormTheme(base);

    expect(theme.scaffoldBackgroundColor, kDarkMonoBackground);
    expect(theme.colorScheme.surface, kDarkMonoSurface);
    expect(theme.colorScheme.onSurface, kDarkMonoInk);
    expect(theme.colorScheme.primaryContainer, option.darkColor);
    expect(theme.colorScheme.onPrimaryContainer, option.darkOnColor);
  });

  testWidgets('ダークモード時のホームカード・モノトーン見出し・スマホメニューが白のままにならない', (tester) async {
    const option = ThemeColorOption.green;
    final darkTheme = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: ColorScheme.dark(
        secondaryContainer: option.darkColor,
        onSecondaryContainer: option.darkOnColor,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        themeMode: ThemeMode.dark,
        darkTheme: darkTheme,
        home: Scaffold(
          body: ListView(
            children: const [
              HomeDashboard(todayEntries: [], showTimetable: true),
              MonoColumnHeader(children: [Text('見出し')]),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cardMaterials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(HomeDashboard),
        matching: find.byType(Material),
      ),
    );
    expect(cardMaterials, isNotEmpty);
    for (final material in cardMaterials) {
      expect(material.color, isNot(Colors.white));
    }

    final headerContainer = tester.widget<Container>(
      find.descendant(
        of: find.byType(MonoColumnHeader),
        matching: find.byType(Container),
      ),
    );
    expect(headerContainer.color, kDarkMonoSoft);

    await tester.pumpWidget(
      MaterialApp(
        themeMode: ThemeMode.dark,
        darkTheme: darkTheme,
        home: Scaffold(
          body: MobileMoreMenu(
            open: true,
            onClose: () {},
            sections: [
              MoreMenuSection(
                title: '設定',
                items: [
                  MoreMenuItem(
                    label: 'テーマカラー',
                    icon: Icons.palette_outlined,
                    selected: true,
                    onTap: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final sheet = tester.widget<Material>(find.byKey(kMobileMoreMenuKey));
    expect(sheet.color, kDarkMonoSurface);
  });
}
