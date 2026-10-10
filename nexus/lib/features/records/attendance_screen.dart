import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../class_room/class_room.dart';
import '../class_room/class_room_repository.dart';
import '../school_class/school_class.dart';
import '../subject/subject.dart';
import '../subject/subject_repository.dart';
import '../timetable/timetable_repository.dart';
import 'records.dart';
import 'records_repository.dart';

class AttendanceManagementScreen extends StatefulWidget {
  const AttendanceManagementScreen({
    super.key,
    required this.records,
    required this.classRooms,
    required this.subjects,
    required this.timetable,
    required this.user,
  });

  final AcademicRecordsRepository records;
  final ClassRoomRepository classRooms;
  final SubjectRepository subjects;
  final TimetableRepository timetable;
  final AppUser user;

  @override
  State<AttendanceManagementScreen> createState() =>
      _AttendanceManagementScreenState();
}

class _AttendanceManagementScreenState
    extends State<AttendanceManagementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<SchoolClass> _classes = const [];
  List<Subject> _subjects = const [];
  List<ClassMember> _students = const [];
  List<AttendanceRecord> _records = const [];
  SchoolClass? _class;
  String? _subjectId;
  DateTime _date = DateTime.now();
  bool _loading = true;

  static const _periods = ['HR', '1', '2', '3', '4', '5'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final classes = await widget.classRooms.accessibleClasses(
      query: const ClassQuery(),
      userId: widget.user.id,
      role: widget.user.role,
    );
    final allSubjects = await widget.subjects.search(const SubjectQuery());
    final timetableEntries = await widget.timetable.findAll();
    final assignedSubjectIds = timetableEntries
      .where((entry) => entry.teacher.contains(widget.user.displayName))
      .map((entry) => entry.subjectId)
      .toSet();
    final subjects = assignedSubjectIds.isEmpty
      ? allSubjects
      : [
        for (final subject in allSubjects)
          if (assignedSubjectIds.contains(subject.id)) subject,
        ];
    final records = await widget.records.attendance(
      userId: widget.user.id,
      role: widget.user.role,
    );
    if (!mounted) return;
    final selected = _class != null && classes.any((c) => c.id == _class!.id)
        ? classes.firstWhere((c) => c.id == _class!.id)
        : (classes.isEmpty ? null : classes.first);
    setState(() {
      _classes = classes;
      _subjects = subjects;
      _records = records;
      _class = selected;
      _subjectId = _subjectId == null ||
              _subjectId == 'HR' ||
              subjects.any((s) => s.id == _subjectId)
          ? _subjectId
          : null;
      _loading = false;
    });
    await _loadStudents();
  }

  Future<void> _loadStudents() async {
    final selected = _class;
    if (selected == null) return;
    final students = await widget.classRooms.members(selected.id);
    if (!mounted) return;
    setState(() {
      _students = [
        for (final member in students)
          if (member.role == UserRole.student) member,
      ];
    });
  }

  AttendanceRecord? _record(String studentId, String period) {
    final selected = _class;
    if (selected == null || _subjectId == null) return null;
    final periodNumber = period == 'HR' ? 0 : int.parse(period);
    for (final record in _records) {
      if (record.classId == selected.id &&
          record.studentId == studentId &&
          dateKey(record.date) == dateKey(_date) &&
          record.subjectId == _subjectId &&
          record.period == periodNumber) {
        return record;
      }
    }
    return null;
  }

  Future<void> _chooseStatus(String studentId, String period) async {
    if (_subjectId == null) return;
    final status = await showModalBottomSheet<AttendanceStatus>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final value in AttendanceStatus.values)
              ListTile(
                title: Text(value.label),
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (status == null || _class == null) return;
    final periodNumber = period == 'HR' ? 0 : int.parse(period);
    await widget.records.saveAttendance(
      record: AttendanceRecord(
        id: 0,
        classId: _class!.id,
        studentId: studentId,
        date: _date,
        subjectId: _subjectId!,
        period: periodNumber,
        status: status,
        recordedBy: widget.user.id,
      ),
      actorId: widget.user.id,
      actorRole: widget.user.role,
    );
    await _load();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: _date,
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('出席管理'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [Tab(text: '出席登録'), Tab(text: '科目別集計')],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [_registration(), _summary()],
            ),
    );
  }

  Widget _controls() => Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<SchoolClass>(
              value: _class,
              hint: const Text('クラス'),
              items: [
                for (final item in _classes)
                  DropdownMenuItem(value: item, child: Text(item.name)),
              ],
              onChanged: (value) async {
                setState(() => _class = value);
                await _loadStudents();
              },
            ),
            DropdownButton<String>(
              value: _subjectId,
              hint: const Text('HR／科目'),
              items: [
                const DropdownMenuItem(value: 'HR', child: Text('HR')),
                for (final item in _subjects)
                  DropdownMenuItem(
                    value: item.id,
                    child: Text('${item.name}（${item.id}）'),
                  ),
              ],
              onChanged: (value) => setState(() => _subjectId = value),
            ),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text(dateKey(_date)),
            ),
          ],
        ),
      );

  Widget _registration() {
    return Column(
      children: [
        _controls(),
        if (_subjectId == null)
          const Expanded(child: Center(child: Text('クラスと科目またはHRを選択してください')))
        else
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [
                  const DataColumn(label: Text('学生')),
                  for (final period in _periods)
                    DataColumn(label: Text(period)),
                ],
                rows: [
                  for (final student in _students)
                    DataRow(
                      cells: [
                        DataCell(Text(student.displayName)),
                        for (final period in _periods)
                          DataCell(
                            InkWell(
                              onTap: () => _chooseStatus(
                                student.userId,
                                period,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  _record(student.userId, period)?.status.label ??
                                      '未登録',
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _summary() {
    final subjectId = _subjectId;
    final counts = <String, Map<AttendanceStatus, int>>{};
    for (final record in _records) {
      if (subjectId != null && record.subjectId != subjectId) continue;
      final map = counts.putIfAbsent(record.studentId, () => {});
      map[record.status] = (map[record.status] ?? 0) + 1;
    }
    return Column(
      children: [
        _controls(),
        Expanded(
          child: ListView(
            children: [
              for (final student in _students)
                ListTile(
                  title: Text(student.displayName),
                  subtitle: Text(
                    [
                      for (final status in AttendanceStatus.values)
                        '${status.label}: ${counts[student.userId]?[status] ?? 0}回',
                    ].join('　'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
