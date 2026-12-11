import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/settings/attendance_settings.dart';
import 'package:nexus/features/settings/chat_settings.dart';
import 'package:nexus/features/settings/feature_settings.dart';
import 'package:nexus/features/settings/grade_settings.dart';
import 'package:nexus/features/settings/settings_screen.dart';
import 'package:nexus/features/settings/theme_color_settings.dart';
import 'package:nexus/features/shell/app_sidebar.dart';

/// 2つのアコーディオンを、どちらか1つだけ開くようにつないだ画面（ホーム画面と同じつなぎ方）
class _ExclusivePair extends StatefulWidget {
  const _ExclusivePair();

  @override
  State<_ExclusivePair> createState() => _ExclusivePairState();
}

class _ExclusivePairState extends State<_ExclusivePair> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Column(
        children: [
          SidebarAccordion(
            label: 'その他機能',
            expanded: _open == 'other',
            onExpandedChanged: (open) =>
                setState(() => _open = open ? 'other' : null),
            children: const [SidebarItem(label: '科目', compact: true)],
          ),
          SidebarAccordion(
            label: '設定',
            headerKey: const ValueKey('settings_header'),
            expanded: _open == 'settings',
            onExpandedChanged: (open) =>
                setState(() => _open = open ? 'settings' : null),
            children: const [SidebarItem(label: '出席設定', compact: true)],
          ),
        ],
      ),
    );
  }
}

void main() {
  group('サイドバーのアコーディオン', () {
    testWidgets('呼び出し側で開閉を管理しない場合は、これまでどおり自分で開閉する', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Material(
            child: SidebarAccordion(
              label: 'その他機能',
              children: [SidebarItem(label: '科目', compact: true)],
            ),
          ),
        ),
      );
      expect(find.text('科目'), findsNothing);

      await tester.tap(find.text('その他機能'));
      await tester.pumpAndSettle();
      expect(find.text('科目'), findsOneWidget);

      await tester.tap(find.text('その他機能'));
      await tester.pumpAndSettle();
      expect(find.text('科目'), findsNothing);
    });

    testWidgets('「その他機能」が開いていれば「設定」は閉じ、「設定」を開けば「その他機能」は閉じる',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: _ExclusivePair()));
      expect(find.text('科目'), findsNothing);
      expect(find.text('出席設定'), findsNothing);

      // その他機能を開く
      await tester.tap(find.text('その他機能'));
      await tester.pumpAndSettle();
      expect(find.text('科目'), findsOneWidget);
      expect(find.text('出席設定'), findsNothing);

      // 設定を開くと、その他機能は閉じる
      await tester.tap(find.byKey(const ValueKey('settings_header')));
      await tester.pumpAndSettle();
      expect(find.text('出席設定'), findsOneWidget);
      expect(find.text('科目'), findsNothing);

      // その他機能を開き直すと、設定は閉じる
      await tester.tap(find.text('その他機能'));
      await tester.pumpAndSettle();
      expect(find.text('科目'), findsOneWidget);
      expect(find.text('出席設定'), findsNothing);

      // 開いている方をもう一度押すと、どちらも閉じる
      await tester.tap(find.text('その他機能'));
      await tester.pumpAndSettle();
      expect(find.text('科目'), findsNothing);
      expect(find.text('出席設定'), findsNothing);
    });
  });

  group('設定画面の項目表示', () {
    SettingsScreen screen({SettingsSection? section}) => SettingsScreen(
          settings: FeatureSettings(),
          attendanceSettings: AttendanceSettings(),
          gradeSettings: GradeSettings(),
          academicSettings: AcademicSettings(),
          section: section,
        );

    testWidgets('項目を渡さないときは、これまでどおりタブで切り替える', (tester) async {
      await tester.pumpWidget(MaterialApp(home: screen()));
      expect(find.byKey(kSettingsTabsKey), findsOneWidget);
      for (final label in ['機能追加', '出席設定', '成績設定', '学期・学年']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('項目を渡すと、タブは出さずその項目だけを表示する', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: screen(section: SettingsSection.attendance)),
      );
      expect(find.byKey(kSettingsTabsKey), findsNothing);
      expect(find.text('設定 ・ 出席設定'), findsOneWidget);
      expect(find.byKey(kAttendanceLateEarlyValueKey), findsOneWidget);
    });

    testWidgets('成績設定・学期学年の項目も、それぞれだけが表示される', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: screen(section: SettingsSection.grade)),
      );
      expect(find.text('設定 ・ 成績設定'), findsOneWidget);
      expect(find.byKey(gradeValueKey(0)), findsOneWidget);
      expect(find.byKey(kAttendanceLateEarlyValueKey), findsNothing);

      await tester.pumpWidget(
        MaterialApp(home: screen(section: SettingsSection.academic)),
      );
      await tester.pumpAndSettle();
      expect(find.text('設定 ・ 学期・学年'), findsOneWidget);
      expect(find.text('学期を追加'), findsOneWidget);
    });

    test('項目の名前', () {
      expect(
        [for (final s in SettingsSection.values) s.label],
        ['機能追加', '出席設定', '成績設定', '学期・学年', '時間割', '承認ルート', 'チャット', 'テーマカラー'],
      );
    });

    testWidgets('全ユーザー向け設定としてチャット送信キーを切り替えられる', (tester) async {
      final chatSettings = ChatSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            settings: FeatureSettings(),
            chatSettings: chatSettings,
            showFeatureToggles: false,
            section: SettingsSection.chat,
          ),
        ),
      );

      expect(chatSettings.sendKey, ChatSendKey.shiftEnter);
      await tester.tap(find.byKey(const ValueKey('chat_send_key_enter')));
      await tester.pump();
      expect(chatSettings.sendKey, ChatSendKey.enter);

      await tester.tap(find.byKey(const ValueKey('chat_send_key_shiftEnter')));
      await tester.pump();
      expect(chatSettings.sendKey, ChatSendKey.shiftEnter);
    });

    testWidgets('テーマカラーはパレットの丸ボタンだけで選択できる', (tester) async {
      final settings = ThemeColorSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            settings: FeatureSettings(),
            themeColorSettings: settings,
            showFeatureToggles: false,
            section: SettingsSection.themeColor,
          ),
        ),
      );

      expect(find.byIcon(Icons.palette_outlined), findsOneWidget);
      expect(find.byKey(const ValueKey('theme_color_blue')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme_color_green')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme_color_yellow')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme_color_red')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme_color_orange')), findsOneWidget);
      expect(find.text('薄い青'), findsNothing);
      expect(find.text('薄い緑'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('theme_color_green')));
      await tester.pumpAndSettle();
      expect(settings.color, ThemeColorOption.green);
    });
  });
}
