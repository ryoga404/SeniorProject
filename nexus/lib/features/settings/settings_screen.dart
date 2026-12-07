import 'package:flutter/material.dart';

import '../records/attendance_rules.dart';
import '../records/grade_scale.dart';
import '../application/application_repository.dart';
import '../application/approval_route_settings_view.dart';
import 'academic_config.dart';
import 'academic_settings_view.dart';
import 'app_feature.dart';
import 'attendance_settings.dart';
import 'feature_settings.dart';
import 'grade_settings.dart';

/// テスト用のキー
const Key kSettingsTabsKey = ValueKey('settings_tabs');
const Key kAttendanceLateEarlyDownKey = ValueKey('attendance_late_early_down');
const Key kAttendanceLateEarlyUpKey = ValueKey('attendance_late_early_up');
const Key kAttendanceLateEarlyValueKey = ValueKey('attendance_late_early_value');
const Key kAttendanceShortageDownKey = ValueKey('attendance_shortage_down');
const Key kAttendanceShortageUpKey = ValueKey('attendance_shortage_up');
const Key kAttendanceShortageValueKey = ValueKey('attendance_shortage_value');

/// 成績設定の各行のキー（`grade_value_shu` / `grade_down_shu` / `grade_up_shu` など）
Key gradeValueKey(GradeLevel level) => ValueKey('grade_value_${level.name}');
Key gradeDownKey(GradeLevel level) => ValueKey('grade_down_${level.name}');
Key gradeUpKey(GradeLevel level) => ValueKey('grade_up_${level.name}');

/// 設定の項目。サイドバーの「設定」アコーディオンの中に並べ、選んだ項目だけを表示する
enum SettingsSection {
  features('機能追加'),
  attendance('出席設定'),
  grade('成績設定'),
  academic('学期・学年'),
  approval('承認ルート');

  const SettingsSection(this.label);

  /// サイドバーやタイトルに出す名前
  final String label;
}

/// 設定画面。
///
/// [section] を渡すと、その項目だけを表示する（サイドバーの「設定」アコーディオンから開くとき）。
/// 省略すると、下記のようにタブで切り替える。
///
/// 管理者には上部のタブで「機能追加」「出席設定」「成績設定」「学期・学年」「承認ルート」を出す。
/// - 機能追加: ホーム画面に出す機能ボタンを、機能ごとに有効／無効にする
/// - 学期・学年: 前期・後期、夏期・冬期などの学期と、学年の数・名前を自由に決める
/// - 出席設定: 「◯回の遅刻・早退で1欠課」「◯回の欠課で1欠席」の換算ルール（公欠は数えない）
/// - 承認ルート: 申請の種類ごとの承認の次数（1次・2次…）と、各次数を承認できるロール
///
/// 管理者以外（[attendanceSettings] を渡さない場合を含む）は、従来どおり機能の切り替えだけを出す。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    this.attendanceSettings,
    this.gradeSettings,
    this.academicSettings,
    this.loadUsedTermIds,
    this.loadMaxUsedGrade,
    this.applicationRepository,
    this.approvalActorUserId,
    this.isFeatureVisible,
    this.showFeatureToggles = true,
    this.section,
  });

  /// 渡すと、この項目だけを表示する（タブは出さない）。このロールで使えない項目を渡したときは、タブ表示になる
  final SettingsSection? section;

  final FeatureSettings settings;

  /// 承認ルートの保存先。[approvalActorUserId] と両方渡したとき（管理者のとき）だけ「承認ルート」タブを出す
  final ApplicationRepository? applicationRepository;

  /// 承認ルートを保存する人（管理者）のユーザーID
  final String? approvalActorUserId;

  /// 機能の有効／無効の切り替えを出すか。学生は機能の切り替えをしないので false（白紙の設定画面になる）
  final bool showFeatureToggles;

  /// 機能の切り替えに出す機能を絞る。そのロールで使わない（サイドバーに出さない）機能は false を返す。
  /// 省略するとすべて出す
  final bool Function(AppFeature feature)? isFeatureVisible;

  /// 出席設定。渡したとき（管理者のとき）だけ「出席設定」タブを出す
  final AttendanceSettings? attendanceSettings;

  /// 成績設定（秀・優・良・可の点数）。渡したとき（管理者のとき）だけ「成績設定」タブを出す
  final GradeSettings? gradeSettings;

  /// 学期・学年の設定。渡したとき（管理者のとき）だけ「学期・学年」タブを出す
  final AcademicSettings? academicSettings;

  /// 科目で使われている学期の値。渡すと、使われている学期は削除できない
  final Future<Set<String>> Function()? loadUsedTermIds;

  /// 科目で使われている学年の最大。渡すと、それより学年の数を減らせない
  final Future<int> Function()? loadMaxUsedGrade;

  @override
  Widget build(BuildContext context) {
    final attendance = attendanceSettings;
    final grade = gradeSettings;
    final academic = academicSettings;
    final approvalRepository = applicationRepository;
    final approvalActor = approvalActorUserId;
    final showApprovalRoute = approvalRepository != null && approvalActor != null;
    if (attendance == null &&
        grade == null &&
        academic == null &&
        !showApprovalRoute) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            section == null ? '設定' : '設定 ・ ${section!.label}',
          ),
        ),
        body: showFeatureToggles
            ? _FeatureSettingsView(
                settings: settings,
                isFeatureVisible: isFeatureVisible,
              )
            : const SizedBox.expand(),
      );
    }
    final tabs = <(SettingsSection, Widget)>[
      (
        SettingsSection.features,
        _FeatureSettingsView(
          settings: settings,
          isFeatureVisible: isFeatureVisible,
        ),
      ),
      if (attendance != null)
        (
          SettingsSection.attendance,
          _AttendanceSettingsView(settings: attendance),
        ),
      if (grade != null)
        (SettingsSection.grade, _GradeSettingsView(settings: grade)),
      if (academic != null)
        (
          SettingsSection.academic,
          AcademicSettingsView(
            settings: academic,
            loadUsedTermIds: loadUsedTermIds,
            loadMaxUsedGrade: loadMaxUsedGrade,
          ),
        ),
      if (showApprovalRoute)
        (
          SettingsSection.approval,
          ApprovalRouteSettingsView(
            repository: approvalRepository!,
            actorUserId: approvalActor!,
          ),
        ),
    ];
    // 項目を指定されたときは、その項目だけを表示する
    final selected = section;
    if (selected != null) {
      for (final tab in tabs) {
        if (tab.$1 == selected) {
          return Scaffold(
            appBar: AppBar(title: Text('設定 ・ ${selected.label}')),
            body: tab.$2,
          );
        }
      }
    }
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('設定'),
          bottom: TabBar(
            key: kSettingsTabsKey,
            tabs: [for (final tab in tabs) Tab(text: tab.$1.label)],
          ),
        ),
        body: TabBarView(children: [for (final tab in tabs) tab.$2]),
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

/// 「成績設定」: ◯点以上が 秀・優・良・可。可に届かない点数は不可
class _GradeSettingsView extends StatelessWidget {
  const _GradeSettingsView({required this.settings});

  final GradeSettings settings;

  static const _levels = [
    GradeLevel.shu,
    GradeLevel.yu,
    GradeLevel.ryo,
    GradeLevel.ka,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final scale = settings.scale;
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '評価の基準点',
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '点数が◯点以上のとき、その評価になります。'
                '上の評価ほど高い点数になるよう、前後の評価の点数の間で変えられます',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _levels.length; i++)
              _GradeRow(
                level: _levels[i],
                value: scale.thresholdOf(_levels[i]),
                // 上の評価の基準点より小さく、下の評価の基準点より大きい範囲で動かす
                min: i == _levels.length - 1
                    ? kMinGradeThreshold
                    : scale.thresholdOf(_levels[i + 1]) + 1,
                max: i == 0
                    ? kMaxGradeThreshold
                    : scale.thresholdOf(_levels[i - 1]) - 1,
                onChanged: (v) => settings.setThreshold(_levels[i], v),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                '${scale.ka}点未満は 不可',
                style: theme.textTheme.bodyLarge,
              ),
            ),
            const Divider(height: 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '現在の設定: 秀 ${scale.shu}点以上 / 優 ${scale.yu}点以上 / '
                '良 ${scale.ryo}点以上 / 可 ${scale.ka}点以上 / '
                '不可 ${scale.ka}点未満。\n'
                '個人の成績表（PDF）の「評価」にこの基準が使われます。',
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

class _GradeRow extends StatelessWidget {
  const _GradeRow({
    required this.level,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final GradeLevel level;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          IconButton.outlined(
            key: gradeDownKey(level),
            tooltip: '減らす',
            icon: const Icon(Icons.remove),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 64,
            child: Text(
              '$value',
              key: gradeValueKey(level),
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
          ),
          IconButton.outlined(
            key: gradeUpKey(level),
            tooltip: '増やす',
            icon: const Icon(Icons.add),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '点以上が ${level.label}',
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ],
      ),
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
