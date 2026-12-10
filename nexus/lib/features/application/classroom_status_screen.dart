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
  });

  final ApplicationRepository repository;
  final String creatorUserId;

  /// 教室の登録・無効化ができるか。学生は false（空き状況の閲覧のみ）
  final bool canManage;
  final bool canManageBlockedSlots;

  @override
  State<ClassroomStatusScreen> createState() => _ClassroomStatusScreenState();
}

class _ClassroomStatusScreenState extends State<ClassroomStatusScreen> {
  static const _weekRange = 520;
  static const _defaultFirstHour = 8;
  static const _lastHour = 24;
  static const _timeColumnWidth = 56.0;
  static const _dayColumnWidth = 112.0;
  static const _headerHeight = 44.0;
  static const _hourRowHeight = 56.0;
  static const _timeLabelHeight = 20.0;
  static const _gridWidth = _timeColumnWidth + 7 * _dayColumnWidth;
  final PageController _weekController = PageController(
    initialPage: _weekRange,
  );
  final ScrollController _hourScrollController = ScrollController(
    initialScrollOffset:
        _defaultFirstHour * _hourRowHeight - _timeLabelHeight / 2,
  );
  List<ApplicationClassroom> _classrooms = const [];
  ClassroomUsage _usage = const ClassroomUsage();
  bool _loading = true;
  bool _savingBlockedSlots = false;
  String? _loadError;
  int _weekPage = _weekRange;
  String? _selectedClassroomId;

  DateTime get _weekStart =>
      _monday(DateTime.now()).add(Duration(days: (_weekPage - _weekRange) * 7));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _weekController.dispose();
    _hourScrollController.dispose();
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
    if (!mounted || !_hourScrollController.hasClients) return;
    await _hourScrollController.animateTo(
      DateTime.now().hour * _hourRowHeight - _timeLabelHeight / 2,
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
    controller.dispose();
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
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: kAppInk));
    }
    if (_loadError != null) {
      return Center(child: Text(_loadError!));
    }
    return Theme(
      data: monoDialogTheme(Theme.of(context)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: MonoPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(),
              const Divider(height: 1, color: kAppLine),
              Expanded(
                child: _classrooms.isEmpty
                    ? const MonoMessage('利用可能な教室がありません')
                    : PageView.builder(
                        controller: _weekController,
                        onPageChanged: (page) =>
                            setState(() => _weekPage = page),
                        itemBuilder: (_, _) => _buildWeekGrid(),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    // 狭い画面では、週の切り替えが下の段に折り返す
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.meeting_room_outlined, color: kAppInk),
                  const SizedBox(width: 8),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedClassroomId,
                      hint: const Text('教室'),
                      borderRadius: BorderRadius.circular(10),
                      items: [
                        for (final classroom in _classrooms)
                          DropdownMenuItem(
                            value: classroom.id,
                            child: Text(classroom.name),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => _selectedClassroomId = value),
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
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: kAppInk,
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
            spacing: 6,
            runSpacing: 2,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: kAppSoft,
                  border: Border.all(color: kAppLine),
                ),
              ),
              const Text(
                '承認済み・使用禁止（利用者名は非表示）',
                style: TextStyle(fontSize: 12, color: kAppGrey),
              ),
              if (widget.canManageBlockedSlots)
                const Text(
                  '空きマスをタップして禁止枠を設定・解除',
                  style: TextStyle(fontSize: 12, color: kAppGrey),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWeekGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: _gridWidth,
            height: constraints.maxHeight,
            child: Column(
              children: [
                _buildGridHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('classroom_hour_scroll'),
                    controller: _hourScrollController,
                    child: SizedBox(
                      width: _gridWidth,
                      height: _lastHour * _hourRowHeight,
                      child: Stack(
                        children: [
                          _buildHourRows(),
                          ..._buildGridActions(),
                          ..._buildTimeLabels(),
                          ..._buildReservationCells(),
                          ..._buildBlockedCells(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildGridHeader() {
    return Table(
      defaultColumnWidth: const FixedColumnWidth(_dayColumnWidth),
      columnWidths: const {0: FixedColumnWidth(_timeColumnWidth)},
      border: const TableBorder(
        top: BorderSide(color: kAppLine),
        left: BorderSide(color: kAppLine),
        right: BorderSide(color: kAppLine),
        bottom: BorderSide(color: kAppLine),
        verticalInside: BorderSide(color: kAppLine),
      ),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: kAppSoft),
          children: [
            const SizedBox(
              height: _headerHeight,
              child: Center(child: Text('時間')),
            ),
            for (var day = 0; day < 7; day++)
              SizedBox(
                height: _headerHeight,
                child: Center(
                  child: Text(_dayLabel(_weekStart.add(Duration(days: day)))),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildHourRows() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Table(
          defaultColumnWidth: const FixedColumnWidth(_dayColumnWidth),
          columnWidths: const {0: FixedColumnWidth(_timeColumnWidth)},
          border: const TableBorder(
            left: BorderSide(color: kAppLine),
            right: BorderSide(color: kAppLine),
            bottom: BorderSide(color: kAppLine),
            verticalInside: BorderSide(color: kAppLine),
          ),
          children: [
            for (var hour = 0; hour < _lastHour; hour++)
              TableRow(
                children: [
                  const SizedBox(height: _hourRowHeight),
                  for (var day = 0; day < 7; day++)
                    const SizedBox(height: _hourRowHeight),
                ],
              ),
          ],
        ),
        for (var hour = 0; hour < _lastHour; hour++)
          Positioned(
            top: hour * _hourRowHeight,
            left: _timeColumnWidth,
            right: 0,
            height: 1,
            child: const ColoredBox(color: kAppLine),
          ),
      ],
    );
  }

  List<Widget> _buildTimeLabels() => [
    for (var hour = 1; hour < _lastHour; hour++)
      Positioned(
        top: hour * _hourRowHeight - _timeLabelHeight / 2,
        left: 0,
        width: _timeColumnWidth,
        height: _timeLabelHeight,
        child: Center(child: Text('$hour:00')),
      ),
  ];

  List<Widget> _buildGridActions() {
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
                  usageDate: _dateKey(_weekStart.add(Duration(days: day))),
                  startMinute: hour * 60,
                  endMinute: (hour + 1) * 60,
                ).overlaps,
              ) &&
              !_usage.blockedSlots.any(
                ClassroomTimeSlot(
                  classroomId: classroomId,
                  usageDate: _dateKey(_weekStart.add(Duration(days: day))),
                  startMinute: hour * 60,
                  endMinute: (hour + 1) * 60,
                ).overlaps,
              ))
            Positioned(
              left: _timeColumnWidth + day * _dayColumnWidth,
              top: hour * _hourRowHeight,
              width: _dayColumnWidth,
              height: _hourRowHeight,
              child: GestureDetector(
                key: ValueKey(
                  'classroom_block_candidate_${_dateKey(_weekStart.add(Duration(days: day)))}_$hour',
                ),
                behavior: HitTestBehavior.opaque,
                onTap: () => _toggleBlockedHour(
                  _weekStart.add(Duration(days: day)),
                  hour,
                ),
                child: const SizedBox.expand(),
              ),
            ),
    ];
  }

  List<Widget> _buildReservationCells() {
    final classroomId = _selectedClassroomId;
    if (classroomId == null) return const [];

    final cells = <Widget>[];
    for (var day = 0; day < 7; day++) {
      final date = _weekStart.add(Duration(days: day));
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

        cells.add(
          Positioned(
            left: _timeColumnWidth + day * _dayColumnWidth,
            top: clippedStart * _hourRowHeight,
            width: _dayColumnWidth,
            height: (clippedEnd - clippedStart) * _hourRowHeight,
            child: Semantics(
              label: '使用中',
              child: Container(
                key: ValueKey('classroom_approved_${_slotKey(slot)}'),
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: kAppSoft,
                  border: Border.all(color: kAppLine),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        );
      }
    }
    return cells;
  }

  List<Widget> _buildBlockedCells() {
    final classroomId = _selectedClassroomId;
    if (classroomId == null) return const [];

    final cells = <Widget>[];
    for (var day = 0; day < 7; day++) {
      final date = _weekStart.add(Duration(days: day));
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
        cells.add(
          Positioned(
            left: _timeColumnWidth + day * _dayColumnWidth,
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
                  decoration: BoxDecoration(
                    color: kAppSoft,
                    border: Border.all(color: kAppLine),
                    borderRadius: BorderRadius.circular(8),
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
