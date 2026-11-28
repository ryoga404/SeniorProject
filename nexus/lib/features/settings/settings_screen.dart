import 'package:flutter/material.dart';

import '../records/attendance_rules.dart';
import 'app_feature.dart';
import 'attendance_settings.dart';
import 'feature_settings.dart';

/// テスト用のキー
const Key kSettingsTabsKey = ValueKey('settings_tabs');
const Key kAttendanceLateEarlyDownKey = ValueKey('attendance_late_early_down');
const Key kAttendanceLateEarlyUpKey = ValueKey('attendance_late_early_up');
const Key kAttendanceLateEarlyValueKey = ValueKey('attendance_late_early_value');
const Key kAttendanceShortageDownKey = ValueKey('attendance_shortage_down');
const Key kAttendanceShortageUpKey = ValueKey('attendance_shortage_up');
const Key kAttendanceShortageValueKey = ValueKey('attendance_shortage_value');

/// 設定画面。
///
/// 管理者には上部のタブで「機能追加」「出席設定」を出す。
/// - 機能追加: ホーム画面に出す機能ボタンを、機能ごとに有効／無効にする
/// - 出席設定: 「◯回の遅刻・早退で1欠課」「◯回の欠課で1欠席」の換算ルール（公欠は数えない）
///
/// 管理者以外（[attendanceSettings] を渡さない場合を含む）は、従来どおり機能の切り替えだけを出す。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    this.attendanceSettings,
    this.isFeatureVisible,
    this.showFeatureToggles = true,
  });

  final FeatureSettings settings;

  /// 機能の有効／無効の切り替えを出すか。学生は機能の切り替えをしないので false（白紙の設定画面になる）
  final bool showFeatureToggles;

  /// 機能の切り替えに出す機能を絞る。そのロールで使わない（サイドバーに出さない）機能は false を返す。
  /// 省略するとすべて出す
  final bool Function(AppFeature feature)? isFeatureVisible;

  /// 出席設定。渡したとき（管理者のとき）だけ「出席設定」タブを出す
  final AttendanceSettings? attendanceSettings;

  @override
  Widget build(BuildContext context) {
    final attendance = attendanceSettings;
    if (attendance == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('設定')),
        body: showFeatureToggles
            ? _FeatureSettingsView(
                settings: settings,
                isFeatureVisible: isFeatureVisible,
              )
            : const SizedBox.expand(),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('設定'),
          bottom: const TabBar(
            key: kSettingsTabsKey,
            tabs: [
              Tab(text: '機能追加'),
              Tab(text: '出席設定'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _FeatureSettingsView(
              settings: settings,
              isFeatureVisible: isFeatureVisible,
            ),
            _AttendanceSettingsView(settings: attendance),
          ],
        ),
      ),
    );
  }
}

/// 「機能追加」: 機能ごとの有効／無効
class _FeatureSettingsView extends StatelessWidget {
  const _FeatureSettingsView({required this.settings, this.isFeatureVisible});

  final FeatureSettings settings;
  final bool Function(AppFeature feature)? isFeatureVisible;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                '機能',
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'オフにした機能は、ホーム画面のボタンが非表示になります',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
            for (final feature in AppFeature.values)
              if (isFeatureVisible?.call(feature) ?? true)
              SwitchListTile(
                key: ValueKey('feature_switch_${feature.name}'),
                secondary: Icon(feature.icon),
                title: Text(feature.label),
                value: settings.isEnabled(feature),
                onChanged: (value) => settings.setEnabled(feature, value),
              ),
          ],
        );
      },
    );
  }
}

/// 「出席設定」: 遅刻・早退→欠課、欠課→欠席の換算ルール
class _AttendanceSettingsView extends StatelessWidget {
  const _AttendanceSettingsView({required this.settings});

  final AttendanceSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final rules = settings.rules;
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '換算ルール',
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '出席の集計と、科目ごとの「評価不可」の判定に使います',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
            _RuleRow(
              before: '遅刻・早退',
              after: '1欠課',
              value: rules.lateEarlyPerShortage,
              valueKey: kAttendanceLateEarlyValueKey,
              downKey: kAttendanceLateEarlyDownKey,
              upKey: kAttendanceLateEarlyUpKey,
              onChanged: settings.setLateEarlyPerShortage,
            ),
            _RuleRow(
              before: '欠課',
              after: '1欠席',
              value: rules.shortagePerAbsence,
              valueKey: kAttendanceShortageValueKey,
              downKey: kAttendanceShortageDownKey,
              upKey: kAttendanceShortageUpKey,
              onChanged: settings.setShortagePerAbsence,
            ),
            const Divider(height: 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '現在の設定では、遅刻・早退が合わせて'
                '${rules.lateEarlyPerShortage}回で1欠課、'
                '欠課が${rules.shortagePerAbsence}回で1欠席になります'
                '（つまり遅刻・早退'
                '${rules.lateEarlyPerShortage * rules.shortagePerAbsence}回で'
                '1欠席）。',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '換算欠席日数は端数を切り捨てず、小数（第2位まで）で表示します。'
                '例: 遅刻・早退1回は 1 ÷ ${rules.lateEarlyPerShortage * rules.shortagePerAbsence} 日分です。\n'
                '公欠は欠席・欠課・遅刻・早退のどれにも数えません。\n'
                '各科目の「評価不可になる欠席日数」は、科目を作成した教員が'
                '科目の編集画面で設定します。',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 「◯回の{before}で{after}」の1行。回数を − ＋ で変える
class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.before,
    required this.after,
    required this.value,
    required this.valueKey,
    required this.downKey,
    required this.upKey,
    required this.onChanged,
  });

  final String before;
  final String after;
  final int value;
  final Key valueKey;
  final Key downKey;
  final Key upKey;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          IconButton.outlined(
            key: downKey,
            tooltip: '減らす',
            icon: const Icon(Icons.remove),
            onPressed: value > kMinAttendanceRuleCount
                ? () => onChanged(value - 1)
                : null,
          ),
          SizedBox(
            width: 56,
            child: Text(
              '$value',
              key: valueKey,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
          ),
          IconButton.outlined(
            key: upKey,
            tooltip: '増やす',
            icon: const Icon(Icons.add),
            onPressed: value < kMaxAttendanceRuleCount
                ? () => onChanged(value + 1)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '回の$beforeで$after',
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ],
      ),
    );
  }
}
