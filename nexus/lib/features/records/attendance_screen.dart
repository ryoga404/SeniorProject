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

/// 出席を「未登録」に戻す選択肢を示す目印
const Object _kClearAttendance = Object();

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
  late final TabController _tabs = TabController(length: 3, vsync: this);
  List<GradeRecord> _grades = const [];
  String _term = kGradeTerms.first;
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
    final grades = await widget.records.grades(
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
      _grades = grades;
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
    final registered = _record(studentId, period) != null;
    final choice = await showModalBottomSheet<Object>(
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
            // 登録済みのときだけ、「未登録」に戻す選択肢を出す
            if (registered)
              ListTile(
                leading: const Icon(Icons.undo),
                title: const Text('未登録に戻す'),
                onTap: () => Navigator.pop(context, _kClearAttendance),
              ),
          ],
        ),
      ),
    );
    if (choice == null || _class == null) return;
    final periodNumber = period == 'HR' ? 0 : int.parse(period);
    if (choice == _kClearAttendance) {
      await widget.records.deleteAttendance(
        classId: _class!.id,
        studentId: studentId,
        date: _date,
        subjectId: _subjectId!,
        period: periodNumber,
        actorRole: widget.user.role,
      );
      await _load();
      return;
    }
    final status = choice as AttendanceStatus;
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

  /// 選択中のクラス・科目・日付で、指定した時限の「未登録」の学生をまとめて「出席」にする。
  /// 登録済み（欠席など）の学生は上書きしない。
  Future<void> _markAllPresent(String period) async {
    final selected = _class;
    final subjectId = _subjectId;
    if (selected == null || subjectId == null) return;
    final periodNumber = period == 'HR' ? 0 : int.parse(period);
    var count = 0;
    for (final student in _students) {
      if (_record(student.userId, period) != null) continue;
      await widget.records.saveAttendance(
        record: AttendanceRecord(
          id: 0,
          classId: selected.id,
          studentId: student.userId,
          date: _date,
          subjectId: subjectId,
          period: periodNumber,
          status: AttendanceStatus.present,
          recordedBy: widget.user.id,
        ),
        actorId: widget.user.id,
        actorRole: widget.user.role,
      );
      count++;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(count == 0 ? '未登録の学生はいません' : '$count人を出席にしました')),
    );
    await _load();
  }

  GradeRecord? _grade(String studentId) {
    final selected = _class;
    final subjectId = _subjectId;
    if (selected == null || subjectId == null || subjectId == 'HR') return null;
    for (final grade in _grades) {
      if (grade.classId == selected.id &&
          grade.studentId == studentId &&
          grade.subjectId == subjectId &&
          grade.term == _term) {
        return grade;
      }
    }
    return null;
  }

  /// 点数（0〜100）を入力して成績を保存する
  Future<void> _editGrade(ClassMember student) async {
    final selected = _class;
    final subjectId = _subjectId;
    if (selected == null || subjectId == null || subjectId == 'HR') return;
    final current = _grade(student.userId);
    final scoreController = TextEditingController(text: current?.score.toString() ?? '');
    final noteController = TextEditingController(text: current?.note ?? '');
    final result = await showDialog<GradeRecord>(
      context: context,
      builder: (context) {
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('${student.displayName} の成績（$_term）'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: scoreController,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '点数（0〜100）',
                    errorText: error,
                  ),
                ),
                TextField(
                  controller: noteController,
                  decoration: const InputDecoration(labelText: '備考'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed: () {
                  final score = int.tryParse(scoreController.text.trim());
                  if (score == null || score < 0 || score > 100) {
                    setDialogState(() => error = '0〜100の整数を入力してください');
                    return;
                  }
                  Navigator.pop(
                    context,
                    GradeRecord(
                      id: 0,
                      classId: selected.id,
                      studentId: student.userId,
                      subjectId: subjectId,
                      term: _term,
                      score: score,
                      recordedBy: widget.user.id,
                      note: noteController.text.trim(),
                    ),
                  );
                },
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    scoreController.dispose();
    noteController.dispose();
    if (result == null) return;
    await widget.records.saveGrade(
      record: result,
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
          tabs: const [
            Tab(text: '出席登録'),
            Tab(text: '科目別集計'),
            Tab(text: '成績入力'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [_registration(), _summary(), _gradeEntry()],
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
                  // 見出しを押すと、その時限の未登録の学生をまとめて「出席」にする
                  for (final period in _periods)
                    DataColumn(
                      label: Tooltip(
                        message: '未登録の学生をまとめて出席にする',
                        child: TextButton(
                          onPressed: () => _markAllPresent(period),
                          child: Text('$period 一括出席'),
                        ),
                      ),
                    ),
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

  Widget _gradeEntry() {
    final subjectId = _subjectId;
    final ready = _class != null && subjectId != null && subjectId != 'HR';
    return Column(
      children: [
        _controls(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<String>(
              segments: [
                for (final term in kGradeTerms)
                  ButtonSegment<String>(value: term, label: Text(term)),
              ],
              selected: {_term},
              onSelectionChanged: (selection) =>
                  setState(() => _term = selection.first),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (!ready)
          const Expanded(
            child: Center(child: Text('クラスと科目を選択してください（HRは成績の対象外です）')),
          )
        else
          Expanded(
            child: ListView(
              children: [
                for (final student in _students)
                  ListTile(
                    title: Text(student.displayName),
                    subtitle: Text(_grade(student.userId)?.note ?? ''),
                    trailing: Text(
                      _grade(student.userId) == null
                          ? '未入力'
                          : '${_grade(student.userId)!.score}点',
                    ),
                    onTap: () => _editGrade(student),
                  ),
              ],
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
