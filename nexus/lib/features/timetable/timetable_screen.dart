import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../school_class/class_repository.dart';
import '../school_class/school_class.dart';
import '../subject/subject_repository.dart';
import 'timetable_dialogs.dart';
import 'timetable_entry.dart';
import 'timetable_repository.dart';
import 'timetable_viewer.dart';

/// マス（クラス × 日付 × 時限）のキー。テストでマスを探すのに使う。
Key timetableCellKey(String classId, DateTime date, int period) {
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return ValueKey('cell_${classId}_${date.year}$m${d}_$period');
}

/// 時間割画面。クラスごとにタブで切り替える。
///
/// タブになるのは、クラス機能で登録済みのクラスだけ。時間割の画面からクラスを
/// 追加・削除することはできない。表示中の週の年度（4月始まり）のクラスが並び、
/// 週を送って年度が変わると、その年度のクラスに切り替わる。
///
/// グリッドは左右スワイプ（または ‹ › ボタン）で前後の週に移動でき、曜日の上に
/// その週の日付が出る。授業は日付ごとに登録でき、週ごとに内容が違ってよい。
///
/// 各タブは曜日 × 時限のグリッド。
/// - 閲覧: 授業の入っているマスをタップすると、詳細をポップアップで表示する
/// - 編集: マスをタップすると、その授業を登録・更新・削除できる
///
/// [canEdit] が false のときは編集モードへの切り替え自体を出さない（閲覧のみ）。
/// [viewer] が全員対象でないときは、初期状態で自分に関連するクラスのタブだけを表示し、
/// 「自分に関連のみ」を外すと全クラスを見られる。
class TimetableScreen extends StatefulWidget {
  const TimetableScreen({
    super.key,
    required this.repository,
    required this.classRepository,
    required this.subjectRepository,
    this.canEdit = true,
    this.viewer = const TimetableViewer.everyone(),
    this.initialClassId,
  });

  final TimetableRepository repository;

  /// 時間割を作れるクラス（クラス機能で登録済みのもの）の取得元
  final ClassRepository classRepository;

  /// 時間割に入れられる科目（科目機能で登録済みのもの）の取得元
  final SubjectRepository subjectRepository;

  /// 登録・編集・削除を許可するか（現段階では全員 true）
  final bool canEdit;

  /// 時間割を見る人（学生・教員）。ロール対応までは全クラス対象
  final TimetableViewer viewer;

  /// 最初に開くクラスのタブ（クラスルームから開くときに指定する）。
  /// 今週の年度に無いクラスや、絞り込みで非表示のクラスのときは先頭のタブを開く。
  final String? initialClassId;

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen>
    with TickerProviderStateMixin {
  static const double _periodColumnWidth = 28;
  static const double _headerHeight = 48;
  static const double _minRowHeight = 76;
  static const double _gridPadding = 8;

  /// 登録済みの全クラス（全年度）
  List<SchoolClass> _allClasses = const [];
  Map<String, String> _courseNames = const {};
  Map<(String, DateTime, int), TimetableEntry> _entries = const {};
  bool _loading = true;
  bool _editMode = false;
  bool _onlyMine = true;

  TabController? _tabController;
  List<String> _tabIds = const [];
  List<SchoolClass> _tabClasses = const [];
  String? _selectedClassId;

  /// 今週から前後に移動できる週数（520週 ≒ 10年）
  static const int _weekRange = 520;

  /// 週送りのページ。_weekRange が今週
  final PageController _weekController = PageController(initialPage: _weekRange);
  int _weekPage = _weekRange;

  bool get _editing => widget.canEdit && _editMode;

  /// 「自分に関連のみ」が効いているか
  bool get _filtering => !widget.viewer.isEveryone && _onlyMine;

  /// 表示中の週の年度。週の月曜日で決める
  int get _weekYear => currentSchoolYear(
        timetableDateOf(_weekReference(_weekPage), TimetableDay.monday),
      );

  /// 表示中の週の年度に登録されているクラス
  List<SchoolClass> get _yearClasses => [
        for (final c in _allClasses)
          if (c.year == _weekYear) c,
      ];

  List<SchoolClass> get _visibleClasses {
    final classes = _yearClasses;
    if (!_filtering) return classes;
    return [
      for (final c in classes)
        if (widget.viewer.isRelatedTo(
          c,
          _entries.values.where((e) => e.classId == c.id),
        ))
          c,
    ];
  }

  @override
  void initState() {
    super.initState();
    _selectedClassId = widget.initialClassId;
    _load();
  }

  @override
  void didUpdateWidget(covariant TimetableScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewer, widget.viewer)) {
      setState(_syncTabs);
    }
  }

  @override
  void dispose() {
    _tabController?.dispose();
    _weekController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final classes = await widget.classRepository.search(const ClassQuery());
    final courses = await widget.classRepository.courses();
    final all = await widget.repository.findAll();
    if (!mounted) return;
    setState(() {
      _allClasses = classes;
      _courseNames = {for (final c in courses) c.id: c.name};
      _entries = {
        for (final e in all) (e.classId, timetableDateOnly(e.date), e.period): e,
      };
      _loading = false;
      _syncTabs();
    });
  }

  /// 表示するクラスが変わったら、TabController を作り直す（setState の中で呼ぶ）
  void _syncTabs() {
    final classes = _visibleClasses;
    final ids = [for (final c in classes) c.id];
    // TabBar の見出しは、TabController を作ったときのクラスから作る（本数を必ず一致させる）
    _tabClasses = classes;
    if (listEquals(ids, _tabIds)) return;

    final old = _tabController;
    _tabIds = ids;

    if (ids.isEmpty) {
      _tabController = null;
      _selectedClassId = null;
    } else {
      // 選択中のクラスが残っていればそのタブを保つ。なければ先頭
      final index = math.max(0, ids.indexOf(_selectedClassId ?? ''));
      final controller = TabController(
        length: ids.length,
        vsync: this,
        initialIndex: index,
      )..addListener(_onTabChanged);
      _tabController = controller;
      _selectedClassId = ids[index];
    }

    // 古い controller は、TabBar が新しい方に差し替わった後で破棄する
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _onTabChanged() {
    final controller = _tabController;
    if (controller == null) return;
    final id = _tabIds[controller.index];
    if (id != _selectedClassId) setState(() => _selectedClassId = id);
  }

  Future<void> _onCellTap(String classId, DateTime date, int period) async {
    final entry = _entries[(classId, date, period)];

    if (_editing) {
      final changed = await showTimetableEditDialog(
        context,
        repository: widget.repository,
        subjectRepository: widget.subjectRepository,
        classId: classId,
        date: date,
        period: period,
        initial: entry,
      );
      if (changed == true && mounted) await _load();
      return;
    }

    if (entry != null) {
      await showTimetableDetailDialog(context, entry);
    }
  }

  /// 表示中の週に、前の週の授業をコピーする。既に授業があるマスは上書きしない。
  Future<void> _copyPreviousWeek() async {
    final classId = _selectedClassId;
    if (classId == null) return;
    final reference = _weekReference(_weekPage);

    var copied = 0;
    try {
      for (final day in TimetableDay.values) {
        final to = timetableDateOf(reference, day);
        final from = DateTime(to.year, to.month, to.day - 7);
        for (var period = 1; period <= kPeriodCount; period++) {
          final source = _entries[(classId, from, period)];
          if (source == null || _entries.containsKey((classId, to, period))) {
            continue;
          }
          await widget.repository.save(source.withDate(to));
          copied++;
        }
      }
    } on TimetableRepositoryException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          copied == 0 ? 'コピーできる授業がありませんでした' : '$copied件をコピーしました',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _tabController;

    return Scaffold(
      appBar: AppBar(title: const Text('時間割')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (widget.canEdit) _buildModeSwitch(),
                if (!widget.viewer.isEveryone) _buildMineFilter(),
                if (_editing && controller != null) _buildEditActions(),
                if (controller != null)
                  TabBar(
                    controller: controller,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: [for (final c in _tabClasses) _buildTab(c)],
                  ),
                const Divider(height: 1),
                // クラスが無い年度でも、週は送れるようにしておく
                _buildWeekBar(),
                Expanded(child: _buildWeekPager()),
              ],
            ),
    );
  }

  Tab _buildTab(SchoolClass c) {
    final courseName = _courseNames[c.courseId] ?? c.courseId;
    return Tab(text: '$courseName ${c.name}');
  }

  Widget _buildEmpty() {
    final String message;
    if (_yearClasses.isEmpty) {
      message = '$_weekYear年度のクラスがありません\n'
          'ホームの「クラス」で作成すると、時間割を登録できます';
    } else if (_filtering) {
      message = '自分に関連する時間割がありません\n「自分に関連のみ」を外すと全クラスを表示します';
    } else {
      message = '表示できる時間割がありません';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }

  Widget _buildModeSwitch() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment<bool>(
                value: false,
                label: Text('閲覧'),
                icon: Icon(Icons.visibility_outlined),
              ),
              ButtonSegment<bool>(
                value: true,
                label: Text('編集'),
                icon: Icon(Icons.edit_outlined),
              ),
            ],
            selected: {_editMode},
            onSelectionChanged: (selection) =>
                setState(() => _editMode = selection.first),
          ),
          if (_editMode) ...[
            const SizedBox(height: 6),
            Text(
              'マスをタップして授業を登録・編集できます',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMineFilter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilterChip(
          label: const Text('自分に関連のみ'),
          selected: _onlyMine,
          onSelected: (value) => setState(() {
            _onlyMine = value;
            _syncTabs();
          }),
        ),
      ),
    );
  }

  /// 編集モードの操作。クラスの追加・削除は「クラス」機能で行うので、ここには出さない。
  Widget _buildEditActions() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _copyPreviousWeek,
          icon: const Icon(Icons.content_copy_outlined),
          label: const Text('前の週をコピー'),
        ),
      ),
    );
  }

  /// [page] 週目に表示する週の基準日（その週のどこかの日）
  DateTime _weekReference(int page) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + 7 * (page - _weekRange));
  }

  void _goToWeek(int page) {
    if (page < 0 || page > _weekRange * 2) return;
    _weekController.animateToPage(
      page,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  /// 表示中の週の年月と、前週・次週・今日へのボタン
  Widget _buildWeekBar() {
    final theme = Theme.of(context);
    final reference = _weekReference(_weekPage);
    final label = timetableWeekLabel(
      timetableDateOf(reference, TimetableDay.monday),
      timetableDateOf(reference, TimetableDay.sunday),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: '前の週',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => _goToWeek(_weekPage - 1),
          ),
          Expanded(
            child: Center(
              child: Text(label, style: theme.textTheme.titleSmall),
            ),
          ),
          TextButton(
            onPressed:
                _weekPage == _weekRange ? null : () => _goToWeek(_weekRange),
            child: const Text('今日'),
          ),
          IconButton(
            tooltip: '次の週',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => _goToWeek(_weekPage + 1),
          ),
        ],
      ),
    );
  }

  /// 左右スワイプで週を送るグリッド。選択中のクラスの時間割を表示する。
  /// 週が変わって年度が変わると、その年度のクラスのタブに切り替わる。
  Widget _buildWeekPager() {
    return PageView.builder(
      controller: _weekController,
      itemCount: _weekRange * 2 + 1,
      onPageChanged: (page) => setState(() {
        _weekPage = page;
        _syncTabs();
      }),
      itemBuilder: (context, page) {
        final classId = _selectedClassId;
        if (classId == null) return _buildEmpty();
        return _buildGrid(classId, _weekReference(page));
      },
    );
  }

  /// 曜日の見出し。曜日の上にその週の日付を出し、今日の列は強調する
  Widget _buildDayHeader(
    TimetableDay day,
    DateTime weekReference,
    DateTime today,
  ) {
    final theme = Theme.of(context);
    final date = timetableDateOf(weekReference, day);
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    final color = isToday ? theme.colorScheme.primary : null;
    final weight = isToday ? FontWeight.bold : null;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '${date.month}/${date.day}',
          style: theme.textTheme.labelSmall
              ?.copyWith(color: color, fontWeight: weight),
        ),
        Text(
          day.label,
          style: theme.textTheme.titleSmall
              ?.copyWith(color: color, fontWeight: weight),
        ),
      ],
    );
  }

  Widget _buildGrid(String classId, DateTime weekReference) {
    final theme = Theme.of(context);
    final today = DateTime.now();
    final dates = [
      for (final day in TimetableDay.values) timetableDateOf(weekReference, day),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // 画面に余裕があれば縦に引き伸ばし、足りなければスクロールさせる
        final fitted =
            (constraints.maxHeight - _headerHeight - _gridPadding * 2) /
                kPeriodCount;
        final rowHeight = math.max(_minRowHeight, fitted);

        return SingleChildScrollView(
          padding: const EdgeInsets.all(_gridPadding),
          child: Column(
            children: [
              SizedBox(
                height: _headerHeight,
                child: Row(
                  children: [
                    const SizedBox(width: _periodColumnWidth),
                    for (final day in TimetableDay.values)
                      Expanded(child: _buildDayHeader(day, weekReference, today)),
                  ],
                ),
              ),
              for (var period = 1; period <= kPeriodCount; period++)
                SizedBox(
                  height: rowHeight,
                  child: Row(
                    children: [
                      SizedBox(
                        width: _periodColumnWidth,
                        child: Center(
                          child: Text(
                            '$period',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                      ),
                      for (final date in dates)
                        Expanded(
                          child: _TimetableCell(
                            key: timetableCellKey(classId, date, period),
                            entry: _entries[(classId, date, period)],
                            editing: _editing,
                            onTap: () => _onCellTap(classId, date, period),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _TimetableCell extends StatelessWidget {
  const _TimetableCell({
    super.key,
    required this.entry,
    required this.editing,
    required this.onTap,
  });

  final TimetableEntry? entry;
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entry = this.entry;
    final filled = entry != null;
    // 科目試験は赤系、通常の授業は青系（テーマのプライマリ色）
    final isExam = entry?.isExam ?? false;
    final background = isExam ? scheme.errorContainer : scheme.primaryContainer;
    final foreground =
        isExam ? scheme.onErrorContainer : scheme.onPrimaryContainer;

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: filled ? background : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(
            color: isExam ? scheme.error : scheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // 閲覧時は空きマスに反応しない
          onTap: (filled || editing) ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: filled
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          entry.subjectName,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: foreground,
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.room,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: foreground,
                              ),
                            ),
                          ),
                          if (entry.notice.isNotEmpty)
                            Icon(
                              Icons.campaign_outlined,
                              size: 12,
                              color: foreground,
                            ),
                        ],
                      ),
                    ],
                  )
                : editing
                    ? Center(
                        child: Icon(
                          Icons.add,
                          size: 16,
                          color: scheme.outline,
                        ),
                      )
                    : null,
          ),
        ),
      ),
    );
  }
}
