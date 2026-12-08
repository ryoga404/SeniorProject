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
  });

  final ApplicationRepository repository;
  final String creatorUserId;

  /// 教室の登録・無効化ができるか。学生は false（空き状況の閲覧のみ）
  final bool canManage;

  @override
  State<ClassroomStatusScreen> createState() => _ClassroomStatusScreenState();
}

class _ClassroomStatusScreenState extends State<ClassroomStatusScreen> {
  static const _weekRange = 520;
  static const _firstHour = 8;
  static const _lastHour = 20;
  final PageController _weekController = PageController(
    initialPage: _weekRange,
  );
  List<ApplicationClassroom> _classrooms = const [];
  List<StudentApplication> _approved = const [];
  bool _loading = true;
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
    super.dispose();
  }

  Future<void> _load() async {
    final classrooms = await widget.repository.classrooms();
    final applications = await widget.repository.find();
    if (!mounted) return;
    setState(() {
      _classrooms = classrooms;
      _approved = [
        for (final application in applications)
          if (application.status == ApplicationStatus.approved &&
              application.type == 'classroom')
            application,
      ];
      _selectedClassroomId ??= classrooms.isEmpty ? null : classrooms.first.id;
      _loading = false;
    });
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

  StudentApplication? _applicationAt(DateTime date, int hour) {
    final classroomId = _selectedClassroomId;
    if (classroomId == null) return null;
    for (final application in _approved) {
      final payload = application.payload;
      final start = _startMinute(payload);
      final end = _endMinute(payload);
      if (payload['classroomId'] == classroomId &&
          payload['usageDate'] == _dateKey(date) &&
          start != null &&
          end != null &&
          hour * 60 < end &&
          (hour + 1) * 60 > start) {
        return application;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: kAppInk));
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
      child: Wrap(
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
                onPressed: _load,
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
    );
  }

  Widget _buildWeekGrid() {
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const FixedColumnWidth(112),
          border: TableBorder.all(color: kAppLine),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: kAppSoft),
              children: [
                const SizedBox(
                  width: 56,
                  height: 44,
                  child: Center(child: Text('時間')),
                ),
                for (var day = 0; day < 7; day++)
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: Text(
                        _dayLabel(_weekStart.add(Duration(days: day))),
                      ),
                    ),
                  ),
              ],
            ),
            for (var hour = _firstHour; hour < _lastHour; hour++)
              TableRow(
                children: [
                  SizedBox(height: 56, child: Center(child: Text('$hour:00'))),
                  for (var day = 0; day < 7; day++)
                    _buildCell(_weekStart.add(Duration(days: day)), hour),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCell(DateTime date, int hour) {
    final application = _applicationAt(date, hour);
    if (application == null) return const SizedBox(height: 56);
    return Container(
      height: 56,
      margin: const EdgeInsets.all(2),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: kAppInk,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        application.payload['applicantName'] ?? '使用中',
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Colors.white),
      ),
    );
  }

  DateTime _monday(DateTime date) =>
      DateTime(date.year, date.month, date.day - (date.weekday - 1));

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _weekLabel(DateTime monday) =>
      '${monday.month}/${monday.day} - ${monday.add(const Duration(days: 6)).month}/${monday.add(const Duration(days: 6)).day}';

  String _dayLabel(DateTime date) =>
      '${date.month}/${date.day}\n${const ['月', '火', '水', '木', '金', '土', '日'][0 + date.weekday - 1]}';

  int? _startMinute(Map<String, String> payload) {
    final minute = int.tryParse(payload['startMinute'] ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['startHour'] ?? '');
    return hour == null ? null : hour * 60;
  }

  int? _endMinute(Map<String, String> payload) {
    final minute = int.tryParse(payload['endMinute'] ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['endHour'] ?? '');
    return hour == null ? null : hour * 60;
  }
}
