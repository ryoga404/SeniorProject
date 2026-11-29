import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../subject/subject.dart';
import '../subject/subject_repository.dart';
import '../class_room/local_file_service.dart';
import 'attendance_pdf.dart' show AttendancePdfFonts;
import 'attendance_rules.dart';
import 'grade_report_pdf.dart';
import 'grade_scale.dart';
import 'records.dart';
import 'records_repository.dart';

class AcademicRecordsScreen extends StatefulWidget {
  const AcademicRecordsScreen({
    super.key,
    required this.repository,
    required this.user,
    this.subjects,
    this.rules = const AttendanceRules(),
    this.fileService,
    this.gradeScale = const GradeScale(),
  });

  /// 成績表（PDF）を保存する端末側の窓口。省略すると PDF のボタンは出さない
  final LocalFileService? fileService;

  /// 成績設定の換算表（◯点以上が秀・優・良・可）。評価の表示と成績表に使う
  final GradeScale gradeScale;

  /// 出席設定の換算ルール（遅刻・早退→欠課、欠課→欠席）。出席の集計と、評価不可の判定に使う
  final AttendanceRules rules;

  final AcademicRecordsRepository repository;
  final AppUser user;

  /// 科目名を表示するための科目の保存先。省略すると科目IDをそのまま表示する
  final SubjectRepository? subjects;

  @override
  State<AcademicRecordsScreen> createState() => _AcademicRecordsScreenState();
}

class _AcademicRecordsScreenState extends State<AcademicRecordsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<AttendanceRecord> _attendance = const [];
  List<GradeRecord> _grades = const [];

  /// 科目ID→科目名（表示用）。見つからない科目はIDをそのまま出す
  Map<String, String> _subjectNames = const {};

  /// 科目ID→科目（「評価不可になる欠席日数」の判定用）
  Map<String, Subject> _subjectsById = const {};
  bool _loading = true;
  String? _error;
  bool _exporting = false;

  bool get _canEdit => widget.user.role != UserRole.student;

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
    try {
      final attendance = await widget.repository.attendance(
        userId: widget.user.id,
        role: widget.user.role,
      );
      final grades = await widget.repository.grades(
        userId: widget.user.id,
        role: widget.user.role,
      );
      final subjectRepository = widget.subjects;
      final names = <String, String>{};
      final byId = <String, Subject>{};
      if (subjectRepository != null) {
        for (final subject in await subjectRepository.search(const SubjectQuery())) {
          names[subject.id] = subject.name;
          byId[subject.id] = subject;
        }
      }
      if (!mounted) return;
      setState(() {
        _subjectNames = names;
        _subjectsById = byId;
        _attendance = attendance;
        _grades = grades;
        _loading = false;
        _error = null;
      });
    } on RecordsPermissionException {
      if (mounted) setState(() => _error = '閲覧権限がありません');
    }
  }

  Future<void> _addAttendance() async {
    final input = await _showRecordForm(isGrade: false);
    if (input is! AttendanceRecord) return;
    await widget.repository.saveAttendance(
      record: input,
      actorId: widget.user.id,
      actorRole: widget.user.role,
    );
    if (mounted) await _load();
  }

  Future<void> _addGrade() async {
    final input = await _showRecordForm(isGrade: true);
    if (input is! GradeRecord) return;
    await widget.repository.saveGrade(
      record: input,
      actorId: widget.user.id,
      actorRole: widget.user.role,
    );
    if (mounted) await _load();
  }

  Future<Object?> _showRecordForm({required bool isGrade}) async {
    final classId = TextEditingController();
    final studentId = TextEditingController();
    final subjectId = TextEditingController();
    final period = TextEditingController(text: '1');
    final score = TextEditingController(text: '0');
    final note = TextEditingController();
    var status = AttendanceStatus.present;
    var term = kGradeTerms.first;
    final result = await showDialog<Object?>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isGrade ? '成績を登録' : '出席を登録'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: classId, decoration: const InputDecoration(labelText: 'クラスID')),
                TextField(controller: studentId, decoration: const InputDecoration(labelText: '学生ユーザーID')),
                TextField(controller: subjectId, decoration: const InputDecoration(labelText: '科目ID')),
                if (isGrade)
                  DropdownButton<String>(
                    value: term,
                    items: [for (final item in kGradeTerms) DropdownMenuItem(value: item, child: Text(item))],
                    onChanged: (value) => setDialogState(() => term = value ?? term),
                  )
                else ...[
                  TextField(controller: period, decoration: const InputDecoration(labelText: '時限'), keyboardType: TextInputType.number),
                  DropdownButton<AttendanceStatus>(
                    value: status,
                    items: [for (final item in AttendanceStatus.values) DropdownMenuItem(value: item, child: Text(item.label))],
                    onChanged: (value) => setDialogState(() => status = value ?? status),
                  ),
                ],
                if (isGrade)
                  TextField(controller: score, decoration: const InputDecoration(labelText: '点数（0〜100）'), keyboardType: TextInputType.number),
                TextField(controller: note, decoration: const InputDecoration(labelText: '備考')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            FilledButton(
              onPressed: () {
                if (isGrade) {
                  Navigator.pop(
                    context,
                    GradeRecord(
                      id: 0,
                      classId: classId.text.trim(),
                      studentId: studentId.text.trim(),
                      subjectId: subjectId.text.trim(),
                      term: term,
                      score: int.tryParse(score.text) ?? -1,
                      recordedBy: widget.user.id,
                      note: note.text.trim(),
                    ),
                  );
                } else {
                  Navigator.pop(
                    context,
                    AttendanceRecord(
                      id: 0,
                      classId: classId.text.trim(),
                      studentId: studentId.text.trim(),
                      date: DateTime.now(),
                      subjectId: subjectId.text.trim(),
                      period: int.tryParse(period.text) ?? 0,
                      status: status,
                      recordedBy: widget.user.id,
                      note: note.text.trim(),
                    ),
                  );
                }
              },
              child: const Text('登録'),
            ),
          ],
        ),
      ),
    );
    classId.dispose();
    studentId.dispose();
    subjectId.dispose();
    period.dispose();
    score.dispose();
    note.dispose();
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('出席・成績'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [Tab(text: '出席'), Tab(text: '成績')],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : TabBarView(
                  controller: _tabs,
                  children: [_attendanceView(), _gradesView()],
                ),
    );
  }

  Widget _attendanceView() {
    // 学生本人の画面では自分の記録だけなので、科目ごとに換算して数える
    final bySubject = <String, List<AttendanceRecord>>{};
    for (final record in _attendance) {
      bySubject.putIfAbsent(record.subjectId, () => []).add(record);
    }
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (!_canEdit)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('自分の出席記録のみ表示しています'),
              ),
            for (final entry in bySubject.entries)
              Builder(
                builder: (context) {
                  final tally = AttendanceTally.of(entry.value, widget.rules);
                  final blocked =
                      isEvaluationBlocked(_subjectsById[entry.key], tally);
                  return ListTile(
                    title: Text(_subjectLabel(entry.key)),
                    subtitle: Text(attendanceTallyLabel(tally)),
                    trailing: blocked
                        ? Text(
                            '評価不可',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.bold,
                            ),
                          )
                        : null,
                  );
                },
              ),
          ],
        ),
        if (_canEdit) _addButton(_addAttendance),
      ],
    );
  }

  /// 自分の成績表（科目名・評価）をPDFにして保存する（学生本人の画面）
  Future<void> _exportGradePdf() async {
    final service = widget.fileService;
    if (service == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = buildGradeReportRows(
        grades: _grades.where((g) => g.studentId == widget.user.id),
        subjectNames: {
          ..._subjectNames,
          'HR': 'HR',
        },
        scale: widget.gradeScale,
      );
      final AttendancePdfFonts fonts;
      try {
        fonts = await AttendancePdfFonts.load();
      } catch (_) {
        _snack('日本語フォントを取得できませんでした。インターネットに接続して、もう一度お試しください');
        return;
      }
      final bytes = await buildGradeReportPdf(
        studentName: widget.user.displayName,
        rows: rows,
        fonts: fonts,
      );
      final saved = await service.saveFile(
        gradeReportPdfFileName(widget.user.displayName),
        bytes,
      );
      if (saved) _snack('成績表をPDFとして保存しました');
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

  Widget _gradesView() => Stack(
        children: [
          Column(
            children: [
              if (!_canEdit && widget.fileService != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      key: const ValueKey('grade_report_pdf_button'),
                      onPressed: _exporting ? null : _exportGradePdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('成績表をPDFに'),
                    ),
                  ),
                ),
              Expanded(child: _gradeList()),
            ],
          ),
          if (_canEdit) _addButton(_addGrade),
        ],
      );

  Widget _gradeList() => ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: _grades.length,
            itemBuilder: (context, index) {
              final record = _grades[index];
              return ListTile(
                title: Text('${_subjectLabel(record.subjectId)} ・ ${record.term} ・ ${record.score}点（${widget.gradeScale.evaluate(record.score)}）'),
                // 学生本人の画面では自分の成績だけなので、ユーザーIDは出さない
                subtitle: _canEdit ? Text(record.studentId) : null,
                trailing: Text(record.note),
              );
            },
          );

  String _subjectLabel(String subjectId) =>
      subjectId == 'HR' ? 'HR' : (_subjectNames[subjectId] ?? subjectId);

  Widget _addButton(VoidCallback onPressed) => Positioned(
        right: 16,
        bottom: 16,
        child: FloatingActionButton.extended(
          onPressed: onPressed,
          icon: const Icon(Icons.add),
          label: const Text('登録'),
        ),
      );
}
