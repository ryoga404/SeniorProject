import 'package:flutter/material.dart';

import '../shell/mono_list_widgets.dart';
import 'application.dart';
import 'application_mono.dart';
import 'application_repository.dart';

class ClassroomStatusScreen extends StatefulWidget {
  const ClassroomStatusScreen({
    super.key,
    required this.repository,
    required this.creatorUserId,
    this.canManage = true,
    this.canManageBlockedSlots = false,
    this.bottomInset = 0,
  });

  final ApplicationRepository repository;
  final String creatorUserId;

  /// 教室の登録・無効化ができるか。学生は false（空き状況の閲覧のみ）
  final bool canManage;
  final bool canManageBlockedSlots;

  /// 下部の FAB 等と重ならないように確保する余白
  final double bottomInset;

  @override
  State<ClassroomStatusScreen> createState() => _ClassroomStatusScreenState();
}

class _ClassroomStatusScreenState extends State<ClassroomStatusScreen> {
  static const _weekRange = 520;
  static const _defaultFirstHour = 8;
  static const _lastHour = 24;
  static const _timeColumnWidth = 56.0;
  static const _dayColumnWidth = 104.0;
  static const _headerHeight = 48.0;
  static const _hourRowHeight = 56.0;
  static const _timeLabelHeight = 20.0;
  static const _daysWidth = 7 * _dayColumnWidth;
  final PageController _weekController = PageController(
    initialPage: _weekRange,
  );
  /// ページごとの縦 ScrollController（PageView スワイプ中に複数ページで単一コントローラを共有するクラッシュを防ぐ）
  final Map<int, ScrollController> _pageScrollControllers = {};
  List<ApplicationClassroom> _classrooms = const [];
  ClassroomUsage _usage = const ClassroomUsage();
  bool _loading = true;
  bool _savingBlockedSlots = false;
  String? _loadError;
  int _weekPage = _weekRange;
  String? _selectedClassroomId;

  ScrollController _scrollControllerFor(int page) {
    return _pageScrollControllers.putIfAbsent(
      page,
      () => ScrollController(
        initialScrollOffset:
            _defaultFirstHour * _hourRowHeight - _timeLabelHeight / 2,
      ),
    );
  }

  DateTime _weekStartFor(int page) =>
      _monday(DateTime.now()).add(Duration(days: (page - _weekRange) * 7));

  DateTime get _weekStart => _weekStartFor(_weekPage);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _weekController.dispose();
    for (final controller in _pageScrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final classrooms = await widget.repository.classrooms();
      final usage = await widget.repository.classroomUsage();
      if (!mounted) return;
      setState(() {
        _classrooms = classrooms;
        _usage = usage;
        _selectedClassroomId ??= classrooms.isEmpty ? null : classrooms.first.id;
        _loadError = null;
        _loading = false;
      });
    } on ApplicationPermissionException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _toggleBlockedHour(DateTime date, int hour) async {
    final classroomId = _selectedClassroomId;
    if (!widget.canManageBlockedSlots || classroomId == null) return;
    final slot = ClassroomTimeSlot(
      classroomId: classroomId,
      usageDate: _dateKey(date),
      startMinute: hour * 60,
      endMinute: (hour + 1) * 60,
    );
    if (_usage.approvedSlots.any(slot.overlaps)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('承認済みの利用時間には設定できません')));
      return;
    }

    final existing = _usage.blockedSlots.any(
      (blocked) =>
          blocked.classroomId == slot.classroomId &&
          blocked.usageDate == slot.usageDate &&
          blocked.startMinute == slot.startMinute &&
          blocked.endMinute == slot.endMinute,
    );
    final nextSlots = existing
        ? _usage.blockedSlots.where((blocked) {
            return blocked.classroomId != slot.classroomId ||
                blocked.usageDate != slot.usageDate ||
                blocked.startMinute != slot.startMinute ||
                blocked.endMinute != slot.endMinute;
          }).toList()
        : [..._usage.blockedSlots, slot];

    setState(() => _savingBlockedSlots = true);
    try {
      await widget.repository.saveClassroomBlockedSlots(
        slots: nextSlots,
        actorUserId: widget.creatorUserId,
      );
      await _load();
    } on ApplicationPermissionException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _savingBlockedSlots = false);
    }
  }

  Future<void> _reloadAndShowCurrentTime() async {
    await _load();
    final controller = _pageScrollControllers[_weekPage];
    if (!mounted || controller == null || !controller.hasClients) return;
    final target =
        (DateTime.now().hour * _hourRowHeight - _timeLabelHeight / 2)
            .clamp(0.0, controller.position.maxScrollExtent);
    await controller.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _addClassroom() async {
    final controller = TextEditingController();
    final name = await showMonoDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('利用可能教室を登録'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: kMaxApplicationClassroomNameLength,
          decoration: const InputDecoration(labelText: '教室名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('登録'),
          ),
        ],
      ),
    );
    if (name == null || !mounted) return;
    try {
      final classroom = await widget.repository.addClassroom(
        name: name,
        createdBy: widget.creatorUserId,
      );
      await _load();
      if (mounted) setState(() => _selectedClassroomId = classroom.id);
    } on ApplicationPermissionException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  /// 選択中の教室を無効化する（確認後）。承認済みの予約は残る
  Future<void> _disableSelected() async {
    final id = _selectedClassroomId;
    if (id == null) return;
    final name = _classrooms.firstWhere((c) => c.id == id).name;
    final ok = await showMonoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('教室の無効化'),
        content: Text('「$name」を無効にしますか？\n以後、申請フォームに出なくなります（承認済みの予約は残ります）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('無効にする'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.repository.disableClassroom(id);
      setState(() => _selectedClassroomId = null);
      await _load();
    } on ApplicationPermissionException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: p.ink));
    }
    if (_loadError != null) {
      return Center(child: Text(_loadError!));
    }
    final compact = isCompactViewport(context);
    return Theme(
      data: monoDialogTheme(Theme.of(context)),
      child: Padding(
        padding: compact
            ? const EdgeInsets.fromLTRB(8, 4, 8, 8)
            : const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: MonoPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(),
              Divider(height: 1, color: p.line),
              Expanded(
                child: _classrooms.isEmpty
                    ? const MonoMessage('利用可能な教室がありません')
                    : PageView.builder(
                        controller: _weekController,
                        physics: compact
                            ? const NeverScrollableScrollPhysics()
                            : null,
                        onPageChanged: (page) =>
                            setState(() => _weekPage = page),
                        itemBuilder: (_, page) => _buildWeekGrid(page),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    final p = MonoPalette.of(context);
    final compact = isCompactViewport(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 12,
        vertical: compact ? 6 : 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: compact ? 340 : 480,
                ),
                child: Row(
                  mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    Icon(Icons.meeting_room_outlined, color: p.ink),
                    const SizedBox(width: 6),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 100),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedClassroomId,
                            isExpanded: true,
                            dropdownColor: p.isDark ? p.elevated : p.surface,
                            hint: const Text('教室'),
                            borderRadius: BorderRadius.circular(10),
                            items: [
                              for (final classroom in _classrooms)
                                DropdownMenuItem(
                                  value: classroom.id,
                                  child: Text(
                                    classroom.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) =>
                                setState(() => _selectedClassroomId = value),
                          ),
                        ),
                      ),
                    ),
                    if (widget.canManage) ...[
                      IconButton(
                        tooltip: '教室を登録',
                        onPressed: _addClassroom,
                        icon: const Icon(Icons.add_business_outlined),
                      ),
                      IconButton(
                        tooltip: '選択中の教室を無効にする',
                        onPressed: _selectedClassroomId == null
                            ? null
                            : _disableSelected,
                        icon: const Icon(Icons.domain_disabled_outlined),
                      ),
                    ],
                    IconButton(
                      key: const ValueKey('classroom_status_reload'),
                      tooltip: '再読み込み',
                      onPressed: _reloadAndShowCurrentTime,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '前の週',
                    onPressed: () => _weekController.previousPage(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                    ),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    _weekLabel(_weekStart),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: p.ink,
                    ),
                  ),
                  IconButton(
                    tooltip: '次の週',
                    onPressed: () => _weekController.nextPage(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                    ),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: p.soft,
                      border: Border.all(color: p.line),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '承認済み（利用者名非表示）',
                    style: TextStyle(fontSize: 12, color: p.grey),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: p.soft,
                      border: Border.all(color: p.ink),
                    ),
                    child: Icon(Icons.block, size: 10, color: p.ink),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.canManageBlockedSlots
                        ? '使用禁止（空きマスタップで切替）'
                        : '使用禁止',
                    style: TextStyle(fontSize: 12, color: p.grey),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWeekGrid(int page) {
    final weekStart = _weekStartFor(page);
    final hourController = _scrollControllerFor(page);
    final totalHeight = _lastHour * _hourRowHeight + widget.bottomInset;

    return _StickyTimeWeekGrid(
      page: page,
      isCurrentPage: page == _weekPage,
      hourController: hourController,
      timeColumnWidth: _timeColumnWidth,
      dayColumnWidth: _dayColumnWidth,
      daysWidth: _daysWidth,
      headerHeight: _headerHeight,
      totalHeight: totalHeight,
      hourRowHeight: _hourRowHeight,
      timeLabelHeight: _timeLabelHeight,
      lastHour: _lastHour,
      daysHeader: _buildDaysHeader(weekStart),
      daysBody: SizedBox(
        width: _daysWidth,
        height: totalHeight,
        child: Stack(
          children: [
            _buildDaysRows(),
            ..._buildGridActions(weekStart),
            ..._buildReservationCells(weekStart),
            ..._buildBlockedCells(weekStart),
          ],
        ),
      ),
    );
  }

  Widget _buildDaysHeader(DateTime weekStart) {
    final p = MonoPalette.of(context);
    return Table(
      defaultColumnWidth: const FixedColumnWidth(_dayColumnWidth),
      border: TableBorder(
        top: BorderSide(color: p.line),
        right: BorderSide(color: p.line),
        bottom: BorderSide(color: p.line),
        verticalInside: BorderSide(color: p.line),
      ),
      children: [
        TableRow(
          decoration: BoxDecoration(color: p.soft),
          children: [
            for (var day = 0; day < 7; day++)
              SizedBox(
                height: _headerHeight,
                child: Center(
                  child: Text(
                    _dayLabel(weekStart.add(Duration(days: day))),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, height: 1.25, color: p.ink),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDaysRows() {
    final p = MonoPalette.of(context);
    return Stack(
      children: [
        Table(
          defaultColumnWidth: const FixedColumnWidth(_dayColumnWidth),
          border: TableBorder(
            right: BorderSide(color: p.line),
            bottom: BorderSide(color: p.line),
            verticalInside: BorderSide(color: p.line),
          ),
          children: [
            for (var hour = 0; hour < _lastHour; hour++)
              TableRow(
                children: [
                  for (var day = 0; day < 7; day++)
                    const SizedBox(height: _hourRowHeight),
                ],
              ),
          ],
        ),
        for (var hour = 0; hour < _lastHour; hour++)
          Positioned(
            top: hour * _hourRowHeight,
            left: 0,
            right: 0,
            height: 1,
            child: ColoredBox(color: p.line),
          ),
      ],
    );
  }

  List<Widget> _buildGridActions(DateTime weekStart) {
    final classroomId = _selectedClassroomId;
    if (!widget.canManageBlockedSlots ||
        classroomId == null ||
        _savingBlockedSlots) {
      return const [];
    }

    return [
      for (var day = 0; day < 7; day++)
        for (var hour = 0; hour < _lastHour; hour++)
          if (!_usage.approvedSlots.any(
                ClassroomTimeSlot(
                  classroomId: classroomId,
                  usageDate: _dateKey(weekStart.add(Duration(days: day))),
                  startMinute: hour * 60,
                  endMinute: (hour + 1) * 60,
                ).overlaps,
              ) &&
              !_usage.blockedSlots.any(
                ClassroomTimeSlot(
                  classroomId: classroomId,
                  usageDate: _dateKey(weekStart.add(Duration(days: day))),
                  startMinute: hour * 60,
                  endMinute: (hour + 1) * 60,
                ).overlaps,
              ))
            Positioned(
              left: day * _dayColumnWidth,
              top: hour * _hourRowHeight,
              width: _dayColumnWidth,
              height: _hourRowHeight,
              child: GestureDetector(
                key: ValueKey(
                  'classroom_block_candidate_${_dateKey(weekStart.add(Duration(days: day)))}_$hour',
                ),
                behavior: HitTestBehavior.opaque,
                onTap: () => _toggleBlockedHour(
                  weekStart.add(Duration(days: day)),
                  hour,
                ),
                child: const SizedBox.expand(),
              ),
            ),
    ];
  }

  List<Widget> _buildReservationCells(DateTime weekStart) {
    final classroomId = _selectedClassroomId;
    if (classroomId == null) return const [];

    final cells = <Widget>[];
    for (var day = 0; day < 7; day++) {
      final date = weekStart.add(Duration(days: day));
      final dateKey = _dateKey(date);
      for (final slot in _usage.approvedSlots) {
        if (slot.classroomId != classroomId || slot.usageDate != dateKey) {
          continue;
        }
        final start = slot.startMinute;
        final end = slot.endMinute;

        final firstHour = start ~/ 60;
        final lastHour = (end + 59) ~/ 60;
        final clippedStart = firstHour < 0 ? 0 : firstHour;
        final clippedEnd = lastHour > _lastHour ? _lastHour : lastHour;
        if (clippedStart >= clippedEnd) continue;

        final p = MonoPalette.of(context);
        cells.add(
          Positioned(
            left: day * _dayColumnWidth,
            top: clippedStart * _hourRowHeight,
            width: _dayColumnWidth,
            height: (clippedEnd - clippedStart) * _hourRowHeight,
            child: Semantics(
              label: '使用中',
              child: Container(
                key: ValueKey('classroom_approved_${_slotKey(slot)}'),
                margin: const EdgeInsets.all(2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.soft,
                  border: Border.all(color: p.line),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '使用中',
                  style: TextStyle(fontSize: 11, color: p.grey),
                ),
              ),
            ),
          ),
        );
      }
    }
    return cells;
  }

  List<Widget> _buildBlockedCells(DateTime weekStart) {
    final classroomId = _selectedClassroomId;
    if (classroomId == null) return const [];

    final cells = <Widget>[];
    for (var day = 0; day < 7; day++) {
      final date = weekStart.add(Duration(days: day));
      final dateKey = _dateKey(date);
      for (final slot in _usage.blockedSlots) {
        if (slot.classroomId != classroomId || slot.usageDate != dateKey) {
          continue;
        }
        final firstHour = slot.startMinute ~/ 60;
        final lastHour = (slot.endMinute + 59) ~/ 60;
        final clippedStart = firstHour < 0 ? 0 : firstHour;
        final clippedEnd = lastHour > _lastHour ? _lastHour : lastHour;
        if (clippedStart >= clippedEnd) continue;
        final p = MonoPalette.of(context);
        cells.add(
          Positioned(
            left: day * _dayColumnWidth,
            top: clippedStart * _hourRowHeight,
            width: _dayColumnWidth,
            height: (clippedEnd - clippedStart) * _hourRowHeight,
            child: GestureDetector(
              key: ValueKey('classroom_blocked_${_slotKey(slot)}'),
              onTap: widget.canManageBlockedSlots && !_savingBlockedSlots
                  ? () => _toggleBlockedHour(date, firstHour)
                  : null,
              child: Semantics(
                label: '使用禁止',
                child: Container(
                  margin: const EdgeInsets.all(2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.soft,
                    border: Border.all(color: p.ink, width: 1.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.block, size: 13, color: p.ink),
                      const SizedBox(width: 3),
                      Text(
                        '禁止',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }
    return cells;
  }

  String _slotKey(ClassroomTimeSlot slot) =>
      '${slot.classroomId}_${slot.usageDate}_${slot.startMinute}_${slot.endMinute}';

  DateTime _monday(DateTime date) =>
      DateTime(date.year, date.month, date.day - (date.weekday - 1));

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _weekLabel(DateTime monday) =>
      '${monday.month}/${monday.day} - ${monday.add(const Duration(days: 6)).month}/${monday.add(const Duration(days: 6)).day}';

  String _dayLabel(DateTime date) =>
      '${date.month}/${date.day}\n${const ['月', '火', '水', '木', '金', '土', '日'][0 + date.weekday - 1]}';
}

/// 左端の時刻列を固定したまま、曜日列だけを横スクロールできる週間グリッド。
/// 縦スクロールは時刻列と曜日列を1つの [SingleChildScrollView] で包むことで完全に同期する。
class _StickyTimeWeekGrid extends StatefulWidget {
  const _StickyTimeWeekGrid({
    required this.page,
    required this.isCurrentPage,
    required this.hourController,
    required this.timeColumnWidth,
    required this.dayColumnWidth,
    required this.daysWidth,
    required this.headerHeight,
    required this.totalHeight,
    required this.hourRowHeight,
    required this.timeLabelHeight,
    required this.lastHour,
    required this.daysHeader,
    required this.daysBody,
  });

  final int page;
  final bool isCurrentPage;
  final ScrollController hourController;
  final double timeColumnWidth;
  final double dayColumnWidth;
  final double daysWidth;
  final double headerHeight;
  final double totalHeight;
  final double hourRowHeight;
  final double timeLabelHeight;
  final int lastHour;
  final Widget daysHeader;
  final Widget daysBody;

  @override
  State<_StickyTimeWeekGrid> createState() => _StickyTimeWeekGridState();
}

class _StickyTimeWeekGridState extends State<_StickyTimeWeekGrid> {
  final ScrollController _headerHorizontal = ScrollController();
  final ScrollController _bodyHorizontal = ScrollController();
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _headerHorizontal.addListener(() => _sync(_headerHorizontal, _bodyHorizontal));
    _bodyHorizontal.addListener(() => _sync(_bodyHorizontal, _headerHorizontal));
  }

  void _sync(ScrollController source, ScrollController target) {
    if (_syncing || !target.hasClients) return;
    _syncing = true;
    target.jumpTo(
      source.offset.clamp(0.0, target.position.maxScrollExtent),
    );
    _syncing = false;
  }

  @override
  void dispose() {
    _headerHorizontal.dispose();
    _bodyHorizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Column(
      children: [
        Row(
          children: [
            Container(
              width: widget.timeColumnWidth,
              height: widget.headerHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.soft,
                border: Border(
                  top: BorderSide(color: p.line),
                  left: BorderSide(color: p.line),
                  right: BorderSide(color: p.line),
                  bottom: BorderSide(color: p.line),
                ),
              ),
              child: Text('時間', style: TextStyle(fontSize: 12, color: p.ink)),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _headerHorizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: widget.daysWidth,
                  child: widget.daysHeader,
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            key: widget.isCurrentPage
                ? const ValueKey('classroom_hour_scroll')
                : null,
            controller: widget.hourController,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: widget.timeColumnWidth,
                  height: widget.totalHeight,
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border(
                      left: BorderSide(color: p.line),
                      right: BorderSide(color: p.line),
                    ),
                  ),
                  child: Stack(
                    children: [
                      for (var hour = 1; hour < widget.lastHour; hour++)
                        Positioned(
                          top: hour * widget.hourRowHeight -
                              widget.timeLabelHeight / 2,
                          left: 0,
                          width: widget.timeColumnWidth,
                          height: widget.timeLabelHeight,
                          child: Center(
                            child: Text(
                              '$hour:00',
                              style: TextStyle(fontSize: 12, color: p.grey),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _bodyHorizontal,
                    scrollDirection: Axis.horizontal,
                    child: widget.daysBody,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
