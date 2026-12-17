import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/user.dart';
import '../class_room/class_room.dart';
import '../class_room/class_room_repository.dart';
import '../class_room/local_file_service.dart';
import '../school_class/class_repository.dart';
import '../school_class/course.dart' show kMixedCourseId;
import '../school_class/school_class.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import '../subject/subject.dart';
import '../subject/subject_repository.dart';
import '../timetable/timetable_entry.dart';
import '../timetable/timetable_repository.dart';
import 'attendance_pdf.dart';
import 'attendance_rules.dart';
import 'attendance_sheet.dart';
import 'grade_report_pdf.dart';
import 'grade_scale.dart';
import 'records.dart';
import 'records_repository.dart';

/// 出席を「未登録」に戻す選択肢を示す目印
const Object _kClearAttendance = Object();

class _AttendanceColumn {
  const _AttendanceColumn._({
    required this.period,
    required this.subjectId,
    required this.subjectName,
    this.entry,
  });

  const _AttendanceColumn.hr()
    : this._(period: 0, subjectId: 'HR', subjectName: 'HR');

  const _AttendanceColumn.lesson({
    required int period,
    required String subjectId,
    required String subjectName,
    required TimetableEntry entry,
  }) : this._(
         period: period,
         subjectId: subjectId,
         subjectName: subjectName,
         entry: entry,
       );

  final int period;
  final String subjectId;
  final String subjectName;
  final TimetableEntry? entry;
}

class AttendanceManagementScreen extends StatefulWidget {
  const AttendanceManagementScreen({
    super.key,
    required this.records,
    required this.classRooms,
    required this.subjects,
    required this.timetable,
    required this.user,
    this.rules = const AttendanceRules(),
    this.fileService = const FilePickerLocalFileService(),
    this.classRepository,
    this.gradeScale = const GradeScale(),
    this.loadProfile,
  });

  /// 成績設定の換算表（◯点以上が秀・優・良・可）。成績の評価の表示と、成績表（PDF）に使う
  final GradeScale gradeScale;

  /// 成績表のヘッダーに出す、学生の個人情報（氏名・学籍番号・生年月日・所属学科）を返す。
  /// 省略すると、クラスの名簿にある氏名とクラス名だけを出す
  final Future<UserProfile> Function(String userId)? loadProfile;

  /// 学科名を調べるための、クラス・学科の保存先。渡すと、クラスを選んだときの科目を
  /// 「そのクラスの学年・学科の科目（学科が共通の科目を含む）」に絞る。省略すると学年だけで絞る
  final ClassRepository? classRepository;

  /// 出席設定の換算ルール（遅刻・早退→欠課、欠課→欠席）。集計・評価不可の判定・PDFに使う
  final AttendanceRules rules;

  /// 出席簿のPDFを保存する端末側の窓口
  final LocalFileService fileService;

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

  /// 科目ID→科目名（担当で絞らない全科目。成績表に出す科目名用）
  Map<String, String> _allSubjectNames = const {};

  /// 科目ID→科目（担当で絞らない全科目。成績表の学年・単位用）
  Map<String, Subject> _allSubjectsById = const {};

  /// 学科ID→学科名（クラスの学科の科目を絞り込むため）
  Map<String, String> _courseNames = const {};
  List<ClassMember> _students = const [];
  List<ClassMember> _classMembers = const [];
  List<AttendanceRecord> _records = const [];
  List<TimetableEntry> _timetableEntries = const [];
  SchoolClass? _class;
  String? _subjectId;
  DateTime _date = DateTime.now();
  bool _loading = true;

  /// 出席簿のPDFを作成・保存中（二重操作を防ぐ）
  bool _exporting = false;

  String get _activeGradeTerm =>
      kGradeTerms.contains(_term) ? _term : kGradeTerms.first;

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
    final courseNames = <String, String>{};
    final classRepository = widget.classRepository;
    if (classRepository != null) {
      for (final course in await classRepository.courses()) {
        courseNames[course.id] = course.name;
      }
    }
    if (!mounted) return;
    final selected = _class != null && classes.any((c) => c.id == _class!.id)
        ? classes.firstWhere((c) => c.id == _class!.id)
        : (classes.isEmpty ? null : classes.first);
    setState(() {
      _classes = classes;
      _subjects = subjects;
      _allSubjectNames = {for (final s in allSubjects) s.id: s.name};
      _allSubjectsById = {for (final s in allSubjects) s.id: s};
      _courseNames = courseNames;
      _records = records;
      _timetableEntries = timetableEntries;
      _grades = grades;
      _class = selected;
      _loading = false;
    });
    _keepSubjectIfAvailable();
    await _loadStudents();
  }

  /// 選んでいるクラスの学年・学科の科目（学科が共通の科目と、学年が共通の科目を含む）。
  /// クラスが未選択なら、担当している科目すべて。HR は科目ではないので、ここには含めない
  List<Subject> get _classSubjects {
    final selected = _class;
    if (selected == null) return _subjects;
    // 学科混合のクラスは、学科では絞らない（学年だけで絞る）
    final courseName = selected.courseId == kMixedCourseId
        ? null
        : _courseNames[selected.courseId];
    return [
      for (final s in _subjects)
        if ((selected.grades.contains(s.grade) || s.grade == kCommonGrade) &&
            (courseName == null ||
                s.department == courseName ||
                s.department == kCommonDepartment))
          s,
    ];
  }

  List<Subject> get _gradeSubjects => [
    for (final subject in _classSubjects)
      if (sameGradeTerm(subject.term.name, _activeGradeTerm)) subject,
  ];

  String? get _gradeSubjectId {
    final id = _subjectId;
    if (id == null || !_gradeSubjects.any((subject) => subject.id == id)) {
      return null;
    }
    return id;
  }

  /// クラスを変えたとき、選んでいた科目がそのクラスの科目に無ければ選択を外す（HR はそのまま）
  void _keepSubjectIfAvailable() {
    final id = _subjectId;
    if (id == null || id == 'HR') return;
    if (_classSubjects.any((s) => s.id == id)) return;
    setState(() => _subjectId = null);
  }

  Future<void> _loadStudents() async {
    final selected = _class;
    if (selected == null) {
      if (mounted) {
        setState(() {
          _classMembers = const [];
          _students = const [];
        });
      }
      return;
    }
    final students = await widget.classRooms.members(selected.id);
    if (!mounted || selected.id != _class?.id) return;
    setState(() {
      _classMembers = students;
      _students = [
        for (final member in students)
          if (member.role == UserRole.student) member,
      ];
    });
  }

  /// 選んでいる科目（HR・未選択なら null）
  Subject? get _subject {
    final id = _subjectId;
    if (id == null || id == 'HR') return null;
    for (final s in _classSubjects) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// [studentId] の、選択中の科目（未選択なら全科目）の出席の集計
  AttendanceTally _tally(String studentId) {
    final subjectId = _subjectId;
    return AttendanceTally.of(
      _records.where(
        (r) =>
            r.studentId == studentId &&
            (subjectId == null || r.subjectId == subjectId),
      ),
      widget.rules,
    );
  }

  /// 欠席が科目の「評価不可になる欠席日数」に達しているか（HR・未選択は false）
  bool _isBlocked(String studentId) =>
      isEvaluationBlocked(_subject, _tally(studentId));

  AttendanceRecord? _record(String studentId, _AttendanceColumn column) {
    final selected = _class;
    if (selected == null) return null;
    for (final record in _records) {
      if (record.classId == selected.id &&
          record.studentId == studentId &&
          dateKey(record.date) == dateKey(_date) &&
          record.subjectId == column.subjectId &&
          record.period == column.period) {
        return record;
      }
    }
    return null;
  }

  bool _canRecordAttendance(_AttendanceColumn column) {
    if (!widget.user.role.isTeacher) return false;
    if (column.period == 0) {
      final selected = _class;
      return column.subjectId == 'HR' &&
          (selected?.createdBy == widget.user.id ||
              _classMembers.any(
                (member) =>
                    member.classId == selected?.id &&
                    member.userId == widget.user.id &&
                    member.role.isTeacher,
              ));
    }
    final entry = column.entry;
    final teacherNumber = widget.user.number;
    if (entry == null || teacherNumber == null) return false;
    return _allSubjectsById[entry.subjectId]?.teacherNumbers.contains(
          teacherNumber,
        ) ??
        false;
  }

  List<_AttendanceColumn> get _registrationColumns {
    final selected = _class;
    if (selected == null) return const [];
    final entries =
        _timetableEntries
            .where(
              (entry) =>
                  entry.classId == selected.id &&
                  dateKey(entry.date) == dateKey(_date),
            )
            .toList()
          ..sort((a, b) => a.period.compareTo(b.period));
    return [
      const _AttendanceColumn.hr(),
      for (final entry in entries)
        _AttendanceColumn.lesson(
          period: entry.period,
          subjectId: entry.subjectId,
          subjectName: entry.subjectName,
          entry: entry,
        ),
    ];
  }

  Future<void> _chooseStatus(String studentId, _AttendanceColumn column) async {
    if (!_canRecordAttendance(column)) return;
    final registered = _record(studentId, column) != null;
    final choice = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: SingleChildScrollView(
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
        ),
      ),
    );
    final selected = _class;
    if (choice == null || selected == null) return;
    try {
      if (choice == _kClearAttendance) {
        await widget.records.deleteAttendance(
          classId: selected.id,
          studentId: studentId,
          date: _date,
          subjectId: column.subjectId,
          period: column.period,
          actorRole: widget.user.role,
        );
      } else {
        final status = choice as AttendanceStatus;
        await widget.records.saveAttendance(
          record: AttendanceRecord(
            id: 0,
            classId: selected.id,
            studentId: studentId,
            date: _date,
            subjectId: column.subjectId,
            period: column.period,
            status: status,
            recordedBy: widget.user.id,
          ),
          actorId: widget.user.id,
          actorRole: widget.user.role,
        );
      }
      await _load();
    } on RecordsPermissionException {
      _snack('この出席を登録・変更する権限がありません');
    }
  }

  /// 選択中のクラス・日付で、指定した時間割の「未登録」の学生をまとめて「出席」にする。
  /// 登録済み（欠席など）の学生は上書きしない。
  Future<void> _markAllPresent(_AttendanceColumn column) async {
    final selected = _class;
    if (selected == null || !_canRecordAttendance(column)) return;
    var count = 0;
    try {
      for (final student in _students) {
        if (_record(student.userId, column) != null) continue;
        await widget.records.saveAttendance(
          record: AttendanceRecord(
            id: 0,
            classId: selected.id,
            studentId: student.userId,
            date: _date,
            subjectId: column.subjectId,
            period: column.period,
            status: AttendanceStatus.present,
            recordedBy: widget.user.id,
          ),
          actorId: widget.user.id,
          actorRole: widget.user.role,
        );
        count++;
      }
    } on RecordsPermissionException {
      _snack('この出席を登録する権限がありません');
      await _load();
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(count == 0 ? '未登録の学生はいません' : '$count人を出席にしました')),
    );
    await _load();
  }

  GradeRecord? _grade(String studentId) {
    final selected = _class;
    final subjectId = _gradeSubjectId;
    if (selected == null || subjectId == null) return null;
    for (final grade in _grades) {
      if (grade.classId == selected.id &&
          grade.studentId == studentId &&
          grade.subjectId == subjectId &&
          sameGradeTerm(grade.term, _activeGradeTerm)) {
        return grade;
      }
    }
    return null;
  }

  /// 点数（0〜100）を入力して成績を保存する
  Future<void> _editGrade(ClassMember student) async {
    final selected = _class;
    final subjectId = _gradeSubjectId;
    if (selected == null || subjectId == null) return;
    if (_isBlocked(student.userId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${student.displayName} は欠席が${_subject?.absenceLimit}日に達したため、この科目は評価不可です',
          ),
        ),
      );
      return;
    }
    final current = _grade(student.userId);
    final scoreController = TextEditingController(text: current?.score.toString() ?? '');
    final noteController = TextEditingController(text: current?.note ?? '');
    final result = await showDialog<GradeRecord>(
      context: context,
      builder: (context) {
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            scrollable: true,
            title: Text(
              '${student.displayName} の成績（${gradeTermLabel(_activeGradeTerm)}）',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: scoreController,
                  autofocus: !isCompactViewport(context),
                  textInputAction: TextInputAction.next,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '点数（0〜100）',
                    errorText: error,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteController,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(kMaxRecordNoteLength),
                  ],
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
                      term: _activeGradeTerm,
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
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final compact = isCompactViewport(context);
    final tabBar = TabBar(
      controller: _tabs,
      tabs: const [
        Tab(text: '出席登録'),
        Tab(text: '科目別集計'),
        Tab(text: '成績入力'),
      ],
    );
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : TabBarView(
            controller: _tabs,
            physics: compact ? const NeverScrollableScrollPhysics() : null,
            children: [_registration(), _summary(), _gradeEntry()],
          );
    return Scaffold(
      appBar: shellEmbedded
          ? null
          : AppBar(title: const Text('出席管理'), bottom: tabBar),
      body: shellEmbedded
          ? Column(
              children: [
                Material(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Theme.of(context).colorScheme.surfaceContainer
                      : Colors.white,
                  child: tabBar,
                ),
                Expanded(child: body),
              ],
            )
          : body,
    );
  }

  Widget _constrainedDropdown({
    required double maxWidth,
    required Widget child,
  }) =>
      ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      );

  Widget _controls() {
    final maxDropdown = (MediaQuery.sizeOf(context).width - 32).clamp(160.0, 320.0);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _constrainedDropdown(
            maxWidth: maxDropdown,
            child: DropdownButton<SchoolClass>(
              value: _class,
              isExpanded: isCompactViewport(context),
              hint: const Text('クラス'),
              items: [
                for (final item in _classes)
                  DropdownMenuItem(
                    value: item,
                    child: Text(item.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) async {
                setState(() => _class = value);
                _keepSubjectIfAvailable();
                await _loadStudents();
              },
            ),
          ),
          _constrainedDropdown(
            maxWidth: maxDropdown,
            child: DropdownButton<String>(
              value: _subjectId,
              isExpanded: isCompactViewport(context),
              hint: const Text('HR／科目'),
              items: [
                const DropdownMenuItem(value: 'HR', child: Text('HR')),
                for (final item in _classSubjects)
                  DropdownMenuItem(
                    value: item.id,
                    child: Text(
                      '${item.name}（${item.id}）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _subjectId = value),
            ),
          ),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(dateKey(_date)),
          ),
        ],
      ),
    );
  }

  Widget _registrationControls() {
    final maxDropdown = (MediaQuery.sizeOf(context).width - 32).clamp(160.0, 280.0);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _constrainedDropdown(
            maxWidth: maxDropdown,
            child: DropdownButton<SchoolClass>(
              value: _class,
              isExpanded: isCompactViewport(context),
              hint: const Text('クラス'),
              items: [
                for (final item in _classes)
                  DropdownMenuItem(
                    value: item,
                    child: Text(item.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) async {
                setState(() => _class = value);
                _keepSubjectIfAvailable();
                await _loadStudents();
              },
            ),
          ),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(dateKey(_date)),
          ),
        ],
      ),
    );
  }

  Widget _registration() {
    final columns = _registrationColumns;
    final compact = isCompactViewport(context);
    return Column(
      children: [
        _registrationControls(),
        if (_class == null)
          const Expanded(child: Center(child: Text('クラスを選択してください')))
        else if (_students.isEmpty)
          const Expanded(child: Center(child: Text('所属学生がいません')))
        else if (compact)
          Expanded(
            child: _buildCompactAttendanceTable(columns),
          )
        else
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 104,
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 64,
                  horizontalMargin: 12,
                  columnSpacing: 16,
                  columns: [
                    const DataColumn(
                      label: SizedBox(
                        width: 120,
                        child: Text('学生', textAlign: TextAlign.center),
                      ),
                    ),
                    for (final column in columns)
                      DataColumn(
                        label: SizedBox(
                          width: 132,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                column.period == 0
                                    ? 'HR'
                                    : '${column.period}限\n${column.subjectName}',
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              TextButton(
                                onPressed: _canRecordAttendance(column)
                                    ? () => _markAllPresent(column)
                                    : null,
                                child: const Text('一括出席'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  rows: [
                    for (final student in _students)
                      DataRow(
                        cells: [
                          DataCell(
                            SizedBox(
                              width: 120,
                              child: Text(
                                student.displayName.replaceAll(
                                  RegExp(r'\s+'),
                                  '',
                                ),
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          for (final column in columns)
                            DataCell(
                              SizedBox(
                                width: 132,
                                child: InkWell(
                                  onTap: _canRecordAttendance(column)
                                      ? () => _chooseStatus(
                                            student.userId,
                                            column,
                                          )
                                      : null,
                                  child: Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        _record(
                                              student.userId,
                                              column,
                                            )?.status.label ??
                                            '未登録',
                                      ),
                                    ),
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
          ),
      ],
    );
  }

  /// スマホ向け出席登録表: 左端の「学生」列を固定し、時限列のみ横スクロール・全体は縦スクロール可能
  Widget _buildCompactAttendanceTable(List<_AttendanceColumn> columns) {
    const double nameWidth = 104;
    const double colWidth = 112;
    const double headerHeight = 96;
    const double rowHeight = 56;
    final dividerColor = Theme.of(context).dividerColor;

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 固定の学生名列
          Container(
            width: nameWidth,
            decoration: BoxDecoration(
              border: Border(right: BorderSide(color: dividerColor)),
            ),
            child: Column(
              children: [
                Container(
                  height: headerHeight,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: dividerColor)),
                  ),
                  child: const Text(
                    '学生',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                for (final student in _students)
                  Container(
                    height: rowHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: dividerColor)),
                    ),
                    child: Text(
                      student.displayName.replaceAll(RegExp(r'\s+'), ''),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          // 横スクロール可能な時限列
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: headerHeight,
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: dividerColor)),
                    ),
                    child: Row(
                      children: [
                        for (final column in columns)
                          SizedBox(
                            width: colWidth,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  column.period == 0
                                      ? 'HR'
                                      : '${column.period}限\n${column.subjectName}',
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed: _canRecordAttendance(column)
                                      ? () => _markAllPresent(column)
                                      : null,
                                  child: const Text(
                                    '一括出席',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final student in _students)
                    Container(
                      height: rowHeight,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: dividerColor)),
                      ),
                      child: Row(
                        children: [
                          for (final column in columns)
                            SizedBox(
                              width: colWidth,
                              height: rowHeight,
                              child: InkWell(
                                onTap: _canRecordAttendance(column)
                                    ? () => _chooseStatus(
                                          student.userId,
                                          column,
                                        )
                                    : null,
                                child: Center(
                                  child: Text(
                                    _record(
                                          student.userId,
                                          column,
                                        )?.status.label ??
                                        '未登録',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _gradeEntry() {
    final subjectId = _gradeSubjectId;
    final ready = _class != null && subjectId != null;
    return Column(
      children: [
        _gradeControls(),
        if (!ready)
          const Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'クラスと科目を選択してください（HRは成績の対象外です）',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          )
        else
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
              children: [
                for (final student in _students)
                  Builder(
                    builder: (context) {
                      final blocked = _isBlocked(student.userId);
                      final grade = _grade(student.userId);
                      final note = grade?.note ?? '';
                      return ListTile(
                        title: Text(student.displayName),
                        subtitle: blocked
                            ? Text(
                                '換算欠席${formatAbsenceDays(_tally(student.userId).convertedAbsences)}日（${_subject?.absenceLimit}日で評価不可）',
                              )
                            : (note.isEmpty
                                ? null
                                : Text(
                                    note,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  )),
                        trailing: blocked
                            ? Text(
                                '評価不可',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                  fontWeight: FontWeight.bold,
                                ),
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    grade == null
                                        ? '未入力'
                                        : '${grade.score}点'
                                            '（${widget.gradeScale.evaluate(grade.score)}）',
                                  ),
                                  IconButton(
                                    key: ValueKey(
                                      'grade_pdf_${student.userId}',
                                    ),
                                    tooltip: '成績表をPDFに',
                                    icon: const Icon(
                                      Icons.picture_as_pdf_outlined,
                                    ),
                                    onPressed: _exporting
                                        ? null
                                        : () => _exportGradePdf(student),
                                  ),
                                ],
                              ),
                        onTap: () => _editGrade(student),
                      );
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _gradeControls() {
    final maxDropdown = (MediaQuery.sizeOf(context).width - 32).clamp(160.0, 320.0);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _constrainedDropdown(
            maxWidth: maxDropdown,
            child: DropdownButton<SchoolClass>(
              value: _class,
              isExpanded: isCompactViewport(context),
              hint: const Text('クラス'),
              items: [
                for (final item in _classes)
                  DropdownMenuItem(
                    value: item,
                    child: Text(item.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) async {
                setState(() => _class = value);
                _keepSubjectIfAvailable();
                await _loadStudents();
              },
            ),
          ),
          _constrainedDropdown(
            maxWidth: maxDropdown,
            child: DropdownButton<String>(
              key: const ValueKey('grade_subject_dropdown'),
              value: _gradeSubjectId,
              isExpanded: isCompactViewport(context),
              hint: const Text('科目'),
              items: [
                for (final subject in _gradeSubjects)
                  DropdownMenuItem(
                    value: subject.id,
                    child: Text(
                      '${subject.name}（${subject.id}）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _subjectId = value),
            ),
          ),
          DropdownButton<String>(
            key: const ValueKey('grade_term_dropdown'),
            value: _activeGradeTerm,
            items: [
              for (final term in kGradeTerms)
                DropdownMenuItem(
                  value: term,
                  child: Text(gradeTermLabel(term)),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _term = value;
                if (!_classSubjects.any(
                  (subject) =>
                      subject.id == _subjectId &&
                      sameGradeTerm(subject.term.name, value),
                )) {
                  _subjectId = null;
                }
              });
            },
          ),
        ],
      ),
    );
  }

  /// 選択中のクラス・科目の出席簿をPDFにして保存する。
  /// 所属学生が縦、開講日が横、いちばん右に各合計を出す
  Future<void> _exportPdf() async {
    final selected = _class;
    final subjectId = _subjectId;
    if (selected == null || subjectId == null) {
      _snack('クラスと科目（またはHR）を選択してください');
      return;
    }
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final subjectName = subjectId == 'HR' ? 'HR' : (_subject?.name ?? subjectId);
      // 開講日は、時間割に入っているその科目の授業の日（HRは時間割に無いので、出欠が記録された日）
      final scheduled = subjectId == 'HR'
          ? const <DateTime>[]
          : [
              for (final e in await widget.timetable.findAll())
                if (e.classId == selected.id && e.subjectId == subjectId) e.date,
            ];
      final sheet = buildAttendanceSheet(
        title: '${selected.name} ・ $subjectName',
        classId: selected.id,
        subjectId: subjectId,
        students: [
          for (final s in _students)
            AttendanceSheetStudent(id: s.userId, name: s.displayName),
        ],
        records: _records,
        scheduledDates: scheduled,
        rules: widget.rules,
      );
      final AttendancePdfFonts fonts;
      try {
        fonts = await AttendancePdfFonts.load();
      } catch (_) {
        _snack('日本語フォントを取得できませんでした。インターネットに接続して、もう一度お試しください');
        return;
      }
      final bytes = await buildAttendancePdf(sheet, fonts: fonts);
      final saved = await widget.fileService.saveFile(
        attendancePdfFileName(selected.name, subjectName),
        bytes,
      );
      if (saved) _snack('出席簿をPDFとして保存しました');
    } catch (_) {
      _snack('PDFを作成できませんでした');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 所属学科の名前。学科名を引けない・未登録のときは null（成績表では「-」）
  String? _departmentLabel(List<String> courseIds) {
    final names = [
      for (final id in courseIds)
        if (_courseNames[id] != null) _courseNames[id]!,
    ];
    return names.isEmpty ? null : names.join('・');
  }

  /// [student] 個人の成績表（学年・科目・単位・評価と、学年ごとの出欠の合計）をPDFにして保存する。
  /// 選択中のクラスで登録されている全科目・全学期が対象。評価は成績設定の基準点で決める
  Future<void> _exportGradePdf(ClassMember student) async {
    final selected = _class;
    if (selected == null) {
      _snack('クラスを選択してください');
      return;
    }
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = buildGradeReportRows(
        grades: [
          for (final g in _grades)
            if (g.classId == selected.id && g.studentId == student.userId) g,
        ],
        subjectNames: _allSubjectNames,
        scale: widget.gradeScale,
        subjects: _allSubjectsById,
      );
      final attendance = buildGradeReportAttendance(
        records: _records.where((r) => r.studentId == student.userId),
        rules: widget.rules,
        classGrades: {for (final c in _classes) c.id: c.grade},
        subjects: _allSubjectsById,
      );
      var info = GradeReportStudent(
        name: student.displayName,
        className: selected.name,
      );
      final profileLoader = widget.loadProfile;
      if (profileLoader != null) {
        try {
          final profile = await profileLoader(student.userId);
          info = GradeReportStudent(
            name: profile.fullName,
            number: profile.user.number,
            birthDate: profile.birthDateLabel,
            // 所属学科（登録順。複数あれば「・」でつなぐ）
            department: _departmentLabel(profile.courseIds),
            className: selected.name,
          );
        } catch (_) {
          // 個人情報を取得できないときは、氏名とクラス名だけを出す
        }
      }
      final AttendancePdfFonts fonts;
      try {
        fonts = await AttendancePdfFonts.load();
      } catch (_) {
        _snack('日本語フォントを取得できませんでした。インターネットに接続して、もう一度お試しください');
        return;
      }
      final bytes = await buildGradeReportPdf(
        student: info,
        rows: rows,
        attendance: attendance,
        fonts: fonts,
      );
      final saved = await widget.fileService.saveFile(
        gradeReportPdfFileName(student.displayName),
        bytes,
      );
      if (saved) _snack('${student.displayName} の成績表をPDFとして保存しました');
    } catch (_) {
      _snack('PDFを作成できませんでした');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _summary() {
    final scheme = Theme.of(context).colorScheme;
    final compact = isCompactViewport(context);
    final noteText = Text(
      '換算欠席は出席設定で換算した日数で、小数も出ます（遅刻・早退${widget.rules.lateEarlyPerShortage}回で1欠課、'
      '欠課${widget.rules.shortagePerAbsence}回で1欠席。公欠は数えません）',
      style: Theme.of(context).textTheme.bodySmall,
    );
    final pdfButton = OutlinedButton.icon(
      key: const ValueKey('attendance_pdf_button'),
      onPressed: _exporting ? null : _exportPdf,
      icon: _exporting
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.picture_as_pdf_outlined),
      label: const Text('出席簿をPDFに'),
    );
    return Column(
      children: [
        _controls(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    noteText,
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: pdfButton),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: noteText),
                    const SizedBox(width: 8),
                    pdfButton,
                  ],
                ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
            children: [
              for (final student in _students)
                ListTile(
                  title: Text(student.displayName),
                  subtitle: Text(attendanceTallyLabel(_tally(student.userId))),
                  trailing: _isBlocked(student.userId)
                      ? Text(
                          '評価不可',
                          style: TextStyle(
                            color: scheme.error,
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
