import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import '../records/attendance_rules.dart';
import '../records/grade_scale.dart';
import '../application/application_repository.dart';
import '../application/approval_route_settings_view.dart';
import '../auth/auth_repository.dart';
import '../auth/password_confirmation_screen.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'academic_config.dart';
import 'academic_settings_view.dart';
import 'app_feature.dart';
import 'attendance_settings.dart';
import 'chat_settings.dart';
import 'feature_settings.dart';
import 'grade_settings.dart';
import 'timetable_settings_view.dart';
import 'theme_color_settings.dart';
import '../timetable/timetable_period_config.dart';

/// テスト用のキー
const Key kSettingsTabsKey = ValueKey('settings_tabs');
const Key kAttendanceLateEarlyDownKey = ValueKey('attendance_late_early_down');
const Key kAttendanceLateEarlyUpKey = ValueKey('attendance_late_early_up');
const Key kAttendanceLateEarlyValueKey = ValueKey(
  'attendance_late_early_value',
);
const Key kAttendanceShortageDownKey = ValueKey('attendance_shortage_down');
const Key kAttendanceShortageUpKey = ValueKey('attendance_shortage_up');
const Key kAttendanceShortageValueKey = ValueKey('attendance_shortage_value');
const Key kAttendanceLateLimitDownKey = ValueKey('attendance_late_limit_down');
const Key kAttendanceLateLimitUpKey = ValueKey('attendance_late_limit_up');
const Key kAttendanceLateLimitValueKey = ValueKey(
  'attendance_late_limit_value',
);
const Key kAttendanceEarlyLeaveLimitDownKey = ValueKey(
  'attendance_early_leave_limit_down',
);
const Key kAttendanceEarlyLeaveLimitUpKey = ValueKey(
  'attendance_early_leave_limit_up',
);
const Key kAttendanceEarlyLeaveLimitValueKey = ValueKey(
  'attendance_early_leave_limit_value',
);
const Key kAttendanceSettingsSaveKey = ValueKey('attendance_settings_save');

/// 成績設定の各行・段階数のキー
const Key kGradeCountDownKey = ValueKey('grade_count_down');
const Key kGradeCountUpKey = ValueKey('grade_count_up');
const Key kGradeCountValueKey = ValueKey('grade_count_value');
const Key kGradeSettingsSaveKey = ValueKey('grade_settings_save');
Key gradeValueKey(int index) => ValueKey('grade_value_$index');
Key gradeDownKey(int index) => ValueKey('grade_down_$index');
Key gradeUpKey(int index) => ValueKey('grade_up_$index');
Key gradeLabelFieldKey(int index) => ValueKey('grade_label_$index');
Key gradeDeleteKey(int index) => ValueKey('grade_delete_$index');

/// 設定の項目。サイドバーの「設定」アコーディオンの中に並べ、選んだ項目だけを表示する
enum SettingsSection {
  features('機能追加'),
  attendance('出席設定'),
  grade('成績設定'),
  academic('学期・学年'),
  timetable('時間割'),
  approval('承認ルート'),
  chat('チャット'),
  themeColor('テーマカラー'),
  textSize('文字の大きさ');

  const SettingsSection(this.label);

  /// サイドバーやタイトルに出す名前
  final String label;
}

/// 設定画面。
///
/// [section] を渡すと、その項目だけを表示する（サイドバーの「設定」アコーディオンから開くとき）。
/// 省略すると、下記のようにタブで切り替える。
///
/// 管理者には機能・出席・成績・学期/学年・時間割・承認ルートを出す。
/// 全ユーザーに端末内だけで保存するテーマカラー設定と文字の大きさの設定を出す。
/// - 機能追加: ホーム画面に出す機能ボタンを、機能ごとに有効／無効にする
/// - 学期・学年: 前期・後期、夏期・冬期などの学期と、学年の数・名前を自由に決める
/// - 出席設定: 「◯回の遅刻・早退で1欠課」「◯回の欠課で1欠席」の換算ルール（公欠は数えない）
/// - 承認ルート: 申請の種類ごとの承認の次数（1次・2次…）と、各次数を承認できるロール
///
/// 管理者以外には、そのロールで使える機能設定とテーマカラー設定を出す。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    this.attendanceSettings,
    this.gradeSettings,
    this.academicSettings,
    this.timetablePeriodSettings,
    this.chatSettings,
    this.themeColorSettings,
    this.loadUsedTermIds,
    this.loadMaxUsedGrade,
    this.applicationRepository,
    this.authRepository,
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

  final AuthRepository? authRepository;

  /// 承認ルートを保存する人（管理者）のユーザーID
  final String? approvalActorUserId;

  /// 機能の有効／無効の切り替えを出すか。学生は機能の切り替えをしないので false
  final bool showFeatureToggles;

  /// 機能の切り替えに出す機能を絞る。そのロールで使わない（サイドバーに出さない）機能は false を返す。
  /// 省略するとすべて出す
  final bool Function(AppFeature feature)? isFeatureVisible;

  /// 出席設定。渡したとき（管理者のとき）だけ「出席設定」タブを出す
  final AttendanceSettings? attendanceSettings;

  /// 成績設定（段階数・評価名・基準点）。渡したとき（管理者のとき）だけ「成績設定」タブを出す
  final GradeSettings? gradeSettings;

  /// 学期・学年の設定。渡したとき（管理者のとき）だけ「学期・学年」タブを出す
  final AcademicSettings? academicSettings;

  /// 時限数と各授業時間。管理者にだけ表示する
  final TimetablePeriodSettings? timetablePeriodSettings;

  /// 端末内だけで保存する、全ユーザー向けのテーマカラー設定
  final ThemeColorSettings? themeColorSettings;

  /// 端末内だけで保存する、全ユーザー向けのチャット送信キー設定
  final ChatSettings? chatSettings;

  /// 科目で使われている学期の値。渡すと、使われている学期は削除できない
  final Future<Set<String>> Function()? loadUsedTermIds;

  /// 科目で使われている学年の最大。渡すと、それより学年の数を減らせない
  final Future<int> Function()? loadMaxUsedGrade;

  @override
  Widget build(BuildContext context) {
    final attendance = attendanceSettings;
    final grade = gradeSettings;
    final academic = academicSettings;
    final timetable = timetablePeriodSettings;
    final chat = chatSettings;
    final themeColors = themeColorSettings;
    final approvalRepository = applicationRepository;
    final approvalActor = approvalActorUserId;
    final showApprovalRoute =
        approvalRepository != null && approvalActor != null;
    Future<bool> confirmAdminPassword() {
      final repository = authRepository;
      if (repository == null || approvalActor == null) {
        return Future<bool>.value(false);
      }
      return requestPasswordConfirmation(
        context,
        repository: repository,
        userId: approvalActor,
        message: '設定を保存するため、管理者パスワードを入力してください',
      );
    }

    final confirmBeforeAdminChange =
        approvalActor == null ? null : confirmAdminPassword;
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    if (attendance == null &&
        grade == null &&
        academic == null &&
        timetable == null &&
        chat == null &&
        themeColors == null &&
        !showApprovalRoute) {
      return Scaffold(
        appBar: shellEmbedded
            ? null
            : AppBar(
                title: Text(section == null ? '設定' : '設定 ・ ${section!.label}'),
              ),
        body: showFeatureToggles
            ? _FeatureSettingsView(
                settings: settings,
                isFeatureVisible: isFeatureVisible,
                confirmBeforeChange: confirmBeforeAdminChange,
              )
            : const MonoMessage('現在変更できる設定項目はありません'),
      );
    }
    final tabs = <(SettingsSection, Widget)>[
      if (showFeatureToggles)
        (
          SettingsSection.features,
          _FeatureSettingsView(
            settings: settings,
            isFeatureVisible: isFeatureVisible,
            confirmBeforeChange: confirmBeforeAdminChange,
          ),
        ),
      if (attendance != null)
        (
          SettingsSection.attendance,
          _AttendanceSettingsView(
            settings: attendance,
            confirmBeforeSave: confirmBeforeAdminChange,
          ),
        ),
      if (grade != null)
        (
          SettingsSection.grade,
          _GradeSettingsView(
            settings: grade,
            confirmBeforeChange: confirmBeforeAdminChange,
          ),
        ),
      if (academic != null)
        (
          SettingsSection.academic,
          AcademicSettingsView(
            settings: academic,
            loadUsedTermIds: loadUsedTermIds,
            loadMaxUsedGrade: loadMaxUsedGrade,
            onBeforeSave: confirmBeforeAdminChange,
          ),
        ),
      if (timetable != null)
        (
          SettingsSection.timetable,
          TimetableSettingsView(
            settings: timetable,
            onBeforeSave: confirmBeforeAdminChange,
          ),
        ),
      if (showApprovalRoute)
        (
          SettingsSection.approval,
          ApprovalRouteSettingsView(
            repository: approvalRepository,
            actorUserId: approvalActor,
            onBeforeSave: confirmBeforeAdminChange,
          ),
        ),
      if (chat != null)
        (
          SettingsSection.chat,
          _ChatSettingsView(settings: chat),
        ),
      if (themeColors != null)
        (
          SettingsSection.themeColor,
          _ThemeColorSettingsView(settings: themeColors),
        ),
      if (themeColors != null)
        (
          SettingsSection.textSize,
          _TextSizeSettingsView(settings: themeColors),
        ),
    ];
    // 項目を指定されたときは、その項目だけを表示する
    final selected = section;
    if (selected != null) {
      for (final tab in tabs) {
        if (tab.$1 == selected) {
          return Scaffold(
            appBar: shellEmbedded
                ? null
                : AppBar(title: Text('設定 ・ ${selected.label}')),
            body: tab.$2,
          );
        }
      }
    }
    final tabBar = TabBar(
      key: kSettingsTabsKey,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [for (final tab in tabs) Tab(text: tab.$1.label)],
    );
    final tabView = TabBarView(children: [for (final tab in tabs) tab.$2]);
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: shellEmbedded
            ? null
            : AppBar(title: const Text('設定'), bottom: tabBar),
        body: shellEmbedded
            ? Column(
                children: [
                  Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: tabBar,
                  ),
                  Expanded(child: tabView),
                ],
              )
            : tabView,
      ),
    );
  }
}

class _ChatSettingsView extends StatelessWidget {
  const _ChatSettingsView({required this.settings});

  final ChatSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Icon(
                Icons.chat_bubble_outline,
                color: theme.colorScheme.onSurface,
              ),
              const SizedBox(width: 10),
              Text('チャット送信キー', style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'PC・Web版でメッセージを送るキーを選びます。この設定はこの端末内だけに保存され、AWSには送信されません。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          RadioGroup<ChatSendKey>(
            groupValue: settings.sendKey,
            onChanged: (next) async {
              if (next == null) return;
              final saved = await settings.setSendKey(next);
              if (!saved && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('チャット設定を保存できませんでした')),
                );
              }
            },
            child: Column(
              children: [
                for (final option in ChatSendKey.values)
                  RadioListTile<ChatSendKey>(
                    key: ValueKey('chat_send_key_${option.name}'),
                    value: option,
                    title: Text(option.label),
                    subtitle: Text(option.description),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeColorSettingsView extends StatelessWidget {
  const _ThemeColorSettingsView({required this.settings});

  final ThemeColorSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Icon(Icons.palette_outlined, color: theme.colorScheme.onSurface),
              const SizedBox(width: 10),
              Text('テーマカラー', style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'テーマカラーと表示モードはこの端末内だけに保存され、AWSには送信されません。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            key: const ValueKey('theme_dark_mode_toggle'),
            contentPadding: EdgeInsets.zero,
            secondary: Icon(
              settings.isDarkMode ? Icons.dark_mode : Icons.light_mode,
            ),
            title: const Text('ダークモード'),
            subtitle: Text(settings.isDarkMode ? 'オン' : 'オフ'),
            value: settings.isDarkMode,
            onChanged: (value) async {
              final saved = await settings.setDarkMode(value);
              if (!saved && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('表示モードを保存できませんでした')),
                );
              }
            },
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final option in ThemeColorOption.values)
                Semantics(
                  button: true,
                  selected: settings.color == option,
                  label: option.label,
                  child: InkWell(
                    key: ValueKey('theme_color_${option.name}'),
                    customBorder: const CircleBorder(),
                    onTap: () async {
                      final saved = await settings.setColor(option);
                      if (!saved && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('テーマカラーを保存できませんでした')),
                        );
                      }
                    },
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: option.swatchColorFor(theme.brightness),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: settings.color == option
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.outlineVariant,
                          width: settings.color == option ? 2.5 : 1,
                        ),
                      ),
                      child: settings.color == option
                          ? Icon(
                              Icons.check,
                              color: theme.brightness == Brightness.dark
                                  ? Colors.white
                                  : theme.colorScheme.onSurface,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「文字の大きさ」: スライダーでアプリ全体の文字の倍率を変える。
/// ドラッグ中は見本だけが変わり、指を離すと全体に反映して保存する
class _TextSizeSettingsView extends StatefulWidget {
  const _TextSizeSettingsView({required this.settings});

  final ThemeColorSettings settings;

  @override
  State<_TextSizeSettingsView> createState() => _TextSizeSettingsViewState();
}

class _TextSizeSettingsViewState extends State<_TextSizeSettingsView> {
  /// ドラッグ中の倍率。操作していないときは null
  double? _draft;

  Future<void> _apply(double value) async {
    final saved = await widget.settings.setTextScale(value);
    if (!mounted) return;
    setState(() => _draft = null);
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('文字の大きさを保存できませんでした')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final applied = widget.settings.textScale;
        final value = _draft ?? applied;
        final percent = '${(value * 100).round()}%';
        // いまの画面の倍率から適用中の分を除いて、選んでいる倍率を掛け直す（見本用）
        final deviceScale =
            MediaQuery.textScalerOf(context).scale(14) / 14 / applied;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Icon(Icons.format_size, color: theme.colorScheme.onSurface),
                const SizedBox(width: 10),
                Text('文字の大きさ', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'この設定はこの端末内だけに保存され、AWSには送信されません。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Slider(
              key: const ValueKey('text_scale_slider'),
              min: kMinTextScale,
              max: kMaxTextScale,
              divisions: kTextScaleDivisions,
              value: value,
              label: percent,
              semanticFormatterCallback: (v) => '${(v * 100).round()}%',
              onChanged: (v) => setState(() => _draft = v),
              onChangeEnd: _apply,
            ),
            Text(percent, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(
              '見本：クラスルームの投稿や時間割の文字は、このくらいの大きさになります。',
              style: theme.textTheme.bodyMedium,
              textScaler: TextScaler.linear(deviceScale * value),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('text_scale_reset'),
                onPressed: applied == 1.0 ? null : () => _apply(1.0),
                child: const Text('標準に戻す'),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 「機能追加」: 機能ごとの有効／無効
class _FeatureSettingsView extends StatelessWidget {
  const _FeatureSettingsView({
    required this.settings,
    this.isFeatureVisible,
    this.confirmBeforeChange,
  });

  final FeatureSettings settings;
  final bool Function(AppFeature feature)? isFeatureVisible;
  final Future<bool> Function()? confirmBeforeChange;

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
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'オフにした機能は、ホーム画面のボタンが非表示になります',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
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
                  onChanged: (value) async {
                    final confirm = confirmBeforeChange;
                    if (confirm != null && !await confirm()) return;
                    settings.setEnabled(feature, value);
                  },
                ),
          ],
        );
      },
    );
  }
}

/// 「出席設定」: 換算ルールおよび遅刻・早退の自動反映上限時間（分）
class _AttendanceSettingsView extends StatefulWidget {
  const _AttendanceSettingsView({
    required this.settings,
    this.confirmBeforeSave,
  });

  final AttendanceSettings settings;
  final Future<bool> Function()? confirmBeforeSave;

  @override
  State<_AttendanceSettingsView> createState() =>
      _AttendanceSettingsViewState();
}

class _AttendanceSettingsViewState extends State<_AttendanceSettingsView> {
  late AttendanceRules _draft;
  late AttendanceRules _saved;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draft = widget.settings.rules;
    _saved = widget.settings.rules;
    widget.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted || _saving || _draft != _saved) return;
    setState(() {
      _draft = widget.settings.rules;
      _saved = widget.settings.rules;
    });
  }

  Future<void> _save() async {
    final confirm = widget.confirmBeforeSave;
    if (confirm != null && !await confirm()) return;
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.settings.save(_draft);
      _saved = widget.settings.rules;
      _draft = _saved;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('出席設定を保存しました')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = '保存できませんでした: $error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editMinutes({
    required String title,
    required int current,
    required ValueChanged<int> onChanged,
  }) async {
    final controller = TextEditingController(text: '$current');
    String? dialogError;
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText:
                  '分数（$kMinAttendanceNoticeLimitMinutes〜$kMaxAttendanceNoticeLimitMinutes）',
              suffixText: '分',
              errorText: dialogError,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(controller.text.trim());
                if (parsed == null ||
                    parsed < kMinAttendanceNoticeLimitMinutes ||
                    parsed > kMaxAttendanceNoticeLimitMinutes) {
                  setDialogState(
                    () => dialogError =
                        '$kMinAttendanceNoticeLimitMinutes〜$kMaxAttendanceNoticeLimitMinutesの整数で入力してください',
                  );
                  return;
                }
                Navigator.of(context).pop(parsed);
              },
              child: const Text('決定'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (selected != null && mounted) {
      onChanged(selected);
    }
  }

  static String _formatClock(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  String _exampleSummary(AttendanceRules rules) {
    const start = 9 * 60; // 09:00
    const end = 10 * 60 + 30; // 10:30
    final latePart = rules.lateLimitMinutes == 0
        ? '09:01以降の入室は欠課'
        : rules.lateLimitMinutes >= end - start - 1
        ? '09:01〜10:29の入室は遅刻・10:30以降は欠課'
        : '09:01〜${_formatClock(start + rules.lateLimitMinutes)}の入室は遅刻・'
            '${_formatClock(start + rules.lateLimitMinutes + 1)}以降は欠課';
    final earlyPart = rules.earlyLeaveLimitMinutes == 0
        ? '10:29以前の退室は欠課'
        : rules.earlyLeaveLimitMinutes >= end - start - 1
        ? '09:01〜10:29の退室は早退・09:00以前は欠課'
        : '${_formatClock(end - rules.earlyLeaveLimitMinutes)}〜10:29の退室は早退・'
            '${_formatClock(end - rules.earlyLeaveLimitMinutes - 1)}以前は欠課';
    return '例（1限 09:00〜10:30 の場合）: $latePart、$earlyPartとして反映されます。';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rules = _draft;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        0,
        8,
        0,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            '換算ルール',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '出席の集計と、科目ごとの「評価不可」の判定に使います',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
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
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _draft = _draft.copyWith(lateEarlyPerShortage: value);
            _error = null;
          }),
        ),
        _RuleRow(
          before: '欠課',
          after: '1欠席',
          value: rules.shortagePerAbsence,
          valueKey: kAttendanceShortageValueKey,
          downKey: kAttendanceShortageDownKey,
          upKey: kAttendanceShortageUpKey,
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _draft = _draft.copyWith(shortagePerAbsence: value);
            _error = null;
          }),
        ),
        const Divider(height: 32),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            '届け出の自動反映ルール',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '遅刻届・早退届の承認時に、時間割設定の各授業時間と照合して出席管理へ自動反映する基準を設定します。数値をタップすると1分単位で直接入力できます。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _MinuteLimitRow(
          title: '遅刻の上限（授業開始から）',
          description: rules.lateLimitMinutes == 0
              ? '授業開始を1分でも過ぎた入室は欠課'
              : '授業開始から ${rules.lateLimitMinutes} 分までの入室は遅刻、それ以上は欠課',
          minutes: rules.lateLimitMinutes,
          valueKey: kAttendanceLateLimitValueKey,
          downKey: kAttendanceLateLimitDownKey,
          upKey: kAttendanceLateLimitUpKey,
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _draft = _draft.copyWith(lateLimitMinutes: value);
            _error = null;
          }),
          onTapValue: () => _editMinutes(
            title: '遅刻の上限（授業開始から）',
            current: rules.lateLimitMinutes,
            onChanged: (value) => setState(() {
              _draft = _draft.copyWith(lateLimitMinutes: value);
              _error = null;
            }),
          ),
        ),
        _MinuteLimitRow(
          title: '早退の上限（授業終了より）',
          description: rules.earlyLeaveLimitMinutes == 0
              ? '授業終了より前の退室はすべて欠課'
              : '授業終了より ${rules.earlyLeaveLimitMinutes} 分前以降の退室は早退、それ以上は欠課',
          minutes: rules.earlyLeaveLimitMinutes,
          valueKey: kAttendanceEarlyLeaveLimitValueKey,
          downKey: kAttendanceEarlyLeaveLimitDownKey,
          upKey: kAttendanceEarlyLeaveLimitUpKey,
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _draft = _draft.copyWith(earlyLeaveLimitMinutes: value);
            _error = null;
          }),
          onTapValue: () => _editMinutes(
            title: '早退の上限（授業終了より）',
            current: rules.earlyLeaveLimitMinutes,
            onChanged: (value) => setState(() {
              _draft = _draft.copyWith(earlyLeaveLimitMinutes: value);
              _error = null;
            }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            _exampleSummary(rules),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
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
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: FilledButton(
            key: kAttendanceSettingsSaveKey,
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '出席設定を保存'),
          ),
        ),
      ],
    );
  }
}

class _GradeBandDraft {
  _GradeBandDraft({required String label, required this.minScore})
    : controller = TextEditingController(text: label);

  final TextEditingController controller;
  int minScore;
}

/// 「成績設定」: 段階数・評価名（秀優良可不可 / 54321 など）・基準点を自由に設定する
class _GradeSettingsView extends StatefulWidget {
  const _GradeSettingsView({
    required this.settings,
    this.confirmBeforeChange,
  });

  final GradeSettings settings;
  final Future<bool> Function()? confirmBeforeChange;

  @override
  State<_GradeSettingsView> createState() => _GradeSettingsViewState();
}

class _GradeSettingsViewState extends State<_GradeSettingsView> {
  late List<_GradeBandDraft> _drafts;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _drafts = [];
    _loadFrom(widget.settings.scale);
    widget.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    _disposeDrafts();
    super.dispose();
  }

  void _disposeDrafts() {
    for (final draft in _drafts) {
      draft.controller.dispose();
    }
  }

  void _loadFrom(GradeScale scale) {
    _disposeDrafts();
    _drafts = [
      for (final band in scale.bands)
        _GradeBandDraft(label: band.label, minScore: band.minScore),
    ];
  }

  void _onSettingsChanged() {
    if (!mounted || _dirty) return;
    setState(() => _loadFrom(widget.settings.scale));
  }

  bool get _dirty => _draftScale().normalized() != widget.settings.scale;

  GradeScale _draftScale() => GradeScale(
    bands: [
      for (var i = 0; i < _drafts.length; i++)
        GradeBand(
          label: _drafts[i].controller.text,
          minScore: i == _drafts.length - 1 ? 0 : _drafts[i].minScore,
        ),
    ],
  );

  Future<void> _save() async {
    if (_saving) return;
    final candidate = _draftScale().normalized();
    if (candidate.validate() != null || !_dirty) return;
    final confirm = widget.confirmBeforeChange;
    if (confirm != null && !await confirm()) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      widget.settings.setScale(candidate);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('成績設定を保存しました')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _applyScale(GradeScale next) {
    setState(() => _loadFrom(next));
  }

  void _setLevelCount(int nextCount) {
    _applyScale(_draftScale().withLevelCount(nextCount));
  }

  void _removeAt(int index) {
    _applyScale(_draftScale().removeBandAt(index));
  }

  void _setThreshold(int index, int value) {
    final updated = _draftScale().withThreshold(index, value);
    setState(() {
      _drafts[index].minScore = updated.bands[index].minScore;
    });
  }

  Future<void> _editThresholdDialog(int index, int min, int max) async {
    final label = _drafts[index].controller.text.trim();
    final title = label.isEmpty ? '基準点の入力' : '「$label」の基準点';
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _ThresholdEditDialog(
        title: title,
        initialValue: _drafts[index].minScore,
        min: min,
        max: max,
      ),
    );
    if (!mounted || result == null) return;
    _setThreshold(index, result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = _draftScale();
    final problem = draft.validate();
    final canDelete = _drafts.length > kMinGradeLevelCount;
    final sectionStyle = theme.textTheme.titleSmall?.copyWith(
      color: theme.colorScheme.primary,
    );
    final noteStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final activeScale = _draftScale().normalized();
        final summaryParts = [
          for (var i = 0; i < activeScale.bands.length - 1; i++)
            '${activeScale.bands[i].label} ${activeScale.bands[i].minScore}点以上',
          '${activeScale.bands.last.label} ${activeScale.lowestThreshold}点未満',
        ];

        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            0,
            8,
            0,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('評価段階数', style: sectionStyle),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '段階数（$kMinGradeLevelCount〜$kMaxGradeLevelCount段階）や'
                '評価名（秀・優・良・可・不可、5・4・3・2・1、合格・不合格など）を自由に変えられます',
                style: noteStyle,
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  IconButton.outlined(
                    key: kGradeCountDownKey,
                    tooltip: '段階を減らす',
                    icon: const Icon(Icons.remove),
                    onPressed: _drafts.length > kMinGradeLevelCount
                        ? () => _setLevelCount(_drafts.length - 1)
                        : null,
                  ),
                  SizedBox(
                    width: 48,
                    child: Text(
                      '${_drafts.length}',
                      key: kGradeCountValueKey,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  IconButton.outlined(
                    key: kGradeCountUpKey,
                    tooltip: '段階を増やす',
                    icon: const Icon(Icons.add),
                    onPressed: _drafts.length < kMaxGradeLevelCount
                        ? () => _setLevelCount(_drafts.length + 1)
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text('段階評価', style: theme.textTheme.bodyLarge),
                  ),
                ],
              ),
            ),
            const Divider(height: 28),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('評価の基準点と評価名', style: sectionStyle),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '点数が◯点以上のとき、その評価になります（数値をタップして直接入力もできます）。'
                '上の評価ほど高い点数になるよう、前後の評価の点数の間で変えられます',
                style: noteStyle,
              ),
            ),
            const SizedBox(height: 8),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '$problem（修正するまで前回の有効な設定が使われます）',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            for (var i = 0; i < _drafts.length - 1; i++)
              _GradeUpperRow(
                index: i,
                controller: _drafts[i].controller,
                value: _drafts[i].minScore,
                min: draft.minAllowedFor(i),
                max: draft.maxAllowedFor(i),
                onThresholdChanged: (v) => _setThreshold(i, v),
                onThresholdTap: () => _editThresholdDialog(
                  i,
                  draft.minAllowedFor(i),
                  draft.maxAllowedFor(i),
                ),
                onLabelChanged: (_) {
                  setState(() {});
                },
                onDelete: canDelete ? () => _removeAt(i) : null,
              ),
            _GradeLowestRow(
              index: _drafts.length - 1,
              threshold: draft.lowestThreshold,
              controller: _drafts.last.controller,
              onLabelChanged: (_) {
                setState(() {});
              },
              onDelete: canDelete ? () => _removeAt(_drafts.length - 1) : null,
            ),
            const Divider(height: 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '現在の設定: ${summaryParts.join(' / ')}。\n'
                '個人の成績表（PDF）や成績一覧の「評価」にこの基準が使われます。',
                style: noteStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                key: kGradeSettingsSaveKey,
                onPressed: _saving || !_dirty || problem != null ? null : _save,
                child: Text(_saving ? '保存中…' : '成績設定を保存'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ThresholdEditDialog extends StatefulWidget {
  const _ThresholdEditDialog({
    required this.title,
    required this.initialValue,
    required this.min,
    required this.max,
  });

  final String title;
  final int initialValue;
  final int min;
  final int max;

  @override
  State<_ThresholdEditDialog> createState() => _ThresholdEditDialogState();
}

class _ThresholdEditDialogState extends State<_ThresholdEditDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.initialValue}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(int.tryParse(_controller.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: '${widget.min}〜${widget.max} 点',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(onPressed: _submit, child: const Text('決定')),
      ],
    );
  }
}

Widget _gradeLabelField({
  required Key key,
  required TextEditingController controller,
  required ValueChanged<String> onChanged,
}) {
  return TextField(
    key: key,
    controller: controller,
    decoration: const InputDecoration(
      labelText: '評価名',
      border: OutlineInputBorder(),
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    ),
    onChanged: onChanged,
  );
}

class _GradeUpperRow extends StatelessWidget {
  const _GradeUpperRow({
    required this.index,
    required this.controller,
    required this.value,
    required this.min,
    required this.max,
    required this.onThresholdChanged,
    required this.onThresholdTap,
    required this.onLabelChanged,
    this.onDelete,
  });

  final int index;
  final TextEditingController controller;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onThresholdChanged;
  final VoidCallback onThresholdTap;
  final ValueChanged<String> onLabelChanged;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 520;
    final stepper = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.outlined(
          key: gradeDownKey(index),
          tooltip: '減らす',
          icon: const Icon(Icons.remove),
          onPressed: value > min ? () => onThresholdChanged(value - 1) : null,
        ),
        InkWell(
          onTap: onThresholdTap,
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 52,
            height: 44,
            child: Center(
              child: Text(
                '$value',
                key: gradeValueKey(index),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
        ),
        IconButton.outlined(
          key: gradeUpKey(index),
          tooltip: '増やす',
          icon: const Icon(Icons.add),
          onPressed: value < max ? () => onThresholdChanged(value + 1) : null,
        ),
        const SizedBox(width: 6),
        Text('点以上', style: theme.textTheme.bodyMedium),
      ],
    );
    final deleteBtn = IconButton(
      key: gradeDeleteKey(index),
      tooltip: '削除',
      icon: const Icon(Icons.delete_outline),
      onPressed: onDelete,
    );
    final labelField = _gradeLabelField(
      key: gradeLabelFieldKey(index),
      controller: controller,
      onChanged: onLabelChanged,
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: stepper),
                    deleteBtn,
                  ],
                ),
                const SizedBox(height: 8),
                labelField,
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          stepper,
          const SizedBox(width: 8),
          Expanded(child: labelField),
          deleteBtn,
        ],
      ),
    );
  }
}

class _GradeLowestRow extends StatelessWidget {
  const _GradeLowestRow({
    required this.index,
    required this.threshold,
    required this.controller,
    required this.onLabelChanged,
    this.onDelete,
  });

  final int index;
  final int threshold;
  final TextEditingController controller;
  final ValueChanged<String> onLabelChanged;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 520;
    final labelField = _gradeLabelField(
      key: gradeLabelFieldKey(index),
      controller: controller,
      onChanged: onLabelChanged,
    );
    final deleteBtn = IconButton(
      key: gradeDeleteKey(index),
      tooltip: '削除',
      icon: const Icon(Icons.delete_outline),
      onPressed: onDelete,
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$threshold点未満は',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    deleteBtn,
                  ],
                ),
                const SizedBox(height: 8),
                labelField,
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 174,
            child: Text(
              '$threshold点未満は',
              textAlign: TextAlign.right,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: labelField),
          deleteBtn,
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
    this.enabled = true,
  });

  final String before;
  final String after;
  final int value;
  final Key valueKey;
  final Key downKey;
  final Key upKey;
  final ValueChanged<int> onChanged;
  final bool enabled;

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
            onPressed: enabled && value > kMinAttendanceRuleCount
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
            onPressed: enabled && value < kMaxAttendanceRuleCount
                ? () => onChanged(value + 1)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text('回の$beforeで$after', style: theme.textTheme.bodyLarge),
          ),
        ],
      ),
    );
  }
}

/// 遅刻・早退の上限分数（5分刻みボタン＋数値タップで1分単位入力）の1行
class _MinuteLimitRow extends StatelessWidget {
  const _MinuteLimitRow({
    required this.title,
    required this.description,
    required this.minutes,
    required this.valueKey,
    required this.downKey,
    required this.upKey,
    required this.onChanged,
    required this.onTapValue,
    this.enabled = true,
  });

  static const int _step = 5;

  final String title;
  final String description;
  final int minutes;
  final Key valueKey;
  final Key downKey;
  final Key upKey;
  final ValueChanged<int> onChanged;
  final VoidCallback onTapValue;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Row(
            children: [
              IconButton.outlined(
                key: downKey,
                tooltip: '$_step分減らす',
                icon: const Icon(Icons.remove),
                onPressed: enabled && minutes > kMinAttendanceNoticeLimitMinutes
                    ? () => onChanged(
                        (minutes - _step).clamp(
                          kMinAttendanceNoticeLimitMinutes,
                          kMaxAttendanceNoticeLimitMinutes,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 4),
              TextButton(
                key: valueKey,
                onPressed: enabled ? onTapValue : null,
                child: Text(
                  '$minutes分',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: 4),
              IconButton.outlined(
                key: upKey,
                tooltip: '$_step分増やす',
                icon: const Icon(Icons.add),
                onPressed: enabled && minutes < kMaxAttendanceNoticeLimitMinutes
                    ? () => onChanged(
                        (minutes + _step).clamp(
                          kMinAttendanceNoticeLimitMinutes,
                          kMaxAttendanceNoticeLimitMinutes,
                        ),
                      )
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
