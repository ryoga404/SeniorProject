import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/mono_form_theme.dart';
import 'package:nexus/features/settings/theme_color_settings.dart';
import 'package:nexus/features/shell/mobile_more_menu.dart';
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
}
