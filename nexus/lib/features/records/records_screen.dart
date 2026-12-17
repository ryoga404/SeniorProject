import 'package:flutter/material.dart';

import '../application/application_mono.dart';
import '../auth/user.dart';
import '../subject/subject.dart';
import '../subject/subject_repository.dart';
import '../class_room/local_file_service.dart';
import '../school_class/course.dart';
import '../school_class/school_class.dart';
import '../settings/academic_config.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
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
    this.loadProfile,
    this.loadClasses,
    this.loadCourses,
  });

  /// 成績表（PDF）を保存する端末側の窓口。省略すると PDF のボタンは出さない
  final LocalFileService? fileService;

  /// 成績表のヘッダーに出す、本人の個人情報（氏名・生年月日・所属学科）を返す。
  /// 省略すると、ログイン中のユーザーの氏名・学籍番号だけを出す
  final Future<UserProfile> Function(String userId)? loadProfile;

  /// 本人が所属するクラスを返す。成績表のクラス名と、出欠を学年ごとに数えるために使う。
  /// 省略するとクラス名は「-」で、出欠は科目の学年で数える
  final Future<List<SchoolClass>> Function()? loadClasses;

  /// 学科の一覧を返す。所属学科の名前を出すために使う。省略すると学科名は「-」
  final Future<List<Course>> Function()? loadCourses;

  /// 成績設定の換算表（段階・評価名・基準点）。評価の表示と成績表に使う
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
  String? _selectedTerm;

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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: classId,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'クラスID'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: studentId,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '学生ユーザーID'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: subjectId,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '科目ID'),
                ),
                const SizedBox(height: 12),
                if (isGrade)
                  DropdownButton<String>(
                    value: term,
                    isExpanded: true,
                    items: [
                      for (final item in kGradeTerms)
                        DropdownMenuItem(
                          value: item,
                          child: Text(
                            gradeTermLabel(item),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => term = value ?? term),
                  )
                else ...[
                  TextField(
                    controller: period,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: '時限'),
                    keyboardType: TextInputType.number,
                  ),
                  const SizedBox(height: 12),
                  DropdownButton<AttendanceStatus>(
                    value: status,
                    isExpanded: true,
                    items: [
                      for (final item in AttendanceStatus.values)
                        DropdownMenuItem(
                          value: item,
                          child: Text(item.label),
                        ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => status = value ?? status),
                  ),
                ],
                if (isGrade) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: score,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: '点数（0〜100）'),
                    keyboardType: TextInputType.number,
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: '備考'),
                ),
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
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final tabBar = TabBar(
      controller: _tabs,
      tabs: const [Tab(text: '出席'), Tab(text: '成績')],
    );
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : TabBarView(
                controller: _tabs,
                children: [_attendanceView(), _gradesView()],
              );
    final p = MonoPalette.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: shellEmbedded
          ? null
          : AppBar(title: const Text('出席・成績'), bottom: tabBar),
      body: shellEmbedded
          ? Column(
              children: [
                Material(color: p.surface, child: tabBar),
                Expanded(child: body),
              ],
            )
          : body,
    );
  }

  Widget _attendanceView() {
    // 学生本人の画面では自分の記録だけなので、科目ごとに換算して数える
    final bySubject = <String, List<AttendanceRecord>>{};
    for (final record in _attendance) {
      bySubject.putIfAbsent(record.subjectId, () => []).add(record);
    }
    final compact = isCompactViewport(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + (_canEdit ? 88 : 24);
    final entries = bySubject.entries.toList()
      ..sort((a, b) => _subjectLabel(a.key).compareTo(_subjectLabel(b.key)));

    var blockedCount = 0;
    var warningCount = 0;
    for (final entry in entries) {
      final subject = _subjectsById[entry.key];
      final tally = AttendanceTally.of(entry.value, widget.rules);
      if (isEvaluationBlocked(subject, tally)) {
        blockedCount++;
      } else {
        final limit = subject?.absenceLimit;
        if (limit != null && limit >= 1 && tally.convertedAbsences >= limit * 0.7) {
          warningCount++;
        }
      }
    }

    return Stack(
      children: [
        RefreshIndicator(
          color: MonoPalette.of(context).ink,
          onRefresh: _load,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 16,
              12,
              compact ? 12 : 16,
              bottomPad,
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (entries.isEmpty)
                const _EmptyRecordsCard(
                  icon: Icons.event_available_outlined,
                  message: '出席の記録はまだありません',
                )
              else ...[
                _AttendanceSummaryCard(
                  subjectCount: entries.length,
                  recordCount: _attendance.length,
                  blockedCount: blockedCount,
                  warningCount: warningCount,
                  rules: widget.rules,
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < entries.length; i++) ...[
                  _AttendanceSubjectCard(
                    subjectName: _subjectLabel(entries[i].key),
                    subject: _subjectsById[entries[i].key],
                    tally: AttendanceTally.of(entries[i].value, widget.rules),
                    onTap: () => _showSubjectAttendanceHistory(
                      _subjectLabel(entries[i].key),
                      entries[i].value,
                    ),
                  ),
                  if (i < entries.length - 1) const SizedBox(height: 10),
                ],
              ],
            ],
          ),
        ),
        if (_canEdit) _addButton(_addAttendance),
      ],
    );
  }

  Future<void> _showSubjectAttendanceHistory(
    String subjectName,
    List<AttendanceRecord> records,
  ) async {
    final sorted = List<AttendanceRecord>.from(records)
      ..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        return byDate != 0 ? byDate : b.period.compareTo(a.period);
      });
    await showDialog<void>(
      context: context,
      builder: (context) {
        final p = MonoPalette.of(context);
        return AlertDialog(
          title: Text('$subjectName の出欠履歴'),
          content: SizedBox(
            width: 420,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: sorted.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: p.line),
              itemBuilder: (context, index) {
                final r = sorted[index];
                final dateText =
                    '${r.date.year}/${r.date.month}/${r.date.day} ・ ${r.period == 0 ? 'HR' : '${r.period}限'}';
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    dateText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  subtitle: r.note.isEmpty
                      ? null
                      : Text(
                          r.note,
                          style: TextStyle(fontSize: 12, color: p.grey),
                        ),
                  trailing: _StatusPill(
                    label: r.status.label,
                    emphasized: r.status == AttendanceStatus.absent ||
                        r.status == AttendanceStatus.shortage,
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        );
      },
    );
  }

  /// 成績表のヘッダーに出す学生の情報を集める。取得できない項目は空にして（PDFでは「-」）、
  /// PDFの作成自体は止めない
  Future<GradeReportStudent> _loadReportStudent(List<SchoolClass> classes) async {
    final user = widget.user;
    var name = user.displayName;
    String? birthDate;
    String? department;

    final profileLoader = widget.loadProfile;
    if (profileLoader != null) {
      try {
        final profile = await profileLoader(user.id);
        name = profile.fullName;
        birthDate = profile.birthDateLabel;
        final courseNames = <String, String>{};
        final coursesLoader = widget.loadCourses;
        if (coursesLoader != null && profile.courseIds.isNotEmpty) {
          for (final course in await coursesLoader()) {
            courseNames[course.id] = course.name;
          }
        }
        // 所属学科（登録順。複数あれば「・」でつなぐ）
        final names = [
          for (final id in profile.courseIds)
            if (courseNames[id] != null) courseNames[id]!,
        ];
        if (names.isNotEmpty) department = names.join('・');
      } catch (_) {
        // 個人情報を取得できないときは、氏名・学籍番号だけを出す
      }
    }

    // クラスは今年度のもの。今年度のクラスが無ければ、いちばん新しい年度のもの
    String? className;
    if (classes.isNotEmpty) {
      final thisYear = currentSchoolYear();
      var target = classes.where((c) => c.year == thisYear).toList();
      if (target.isEmpty) {
        final latest = classes.map((c) => c.year).reduce((a, b) => a > b ? a : b);
        target = classes.where((c) => c.year == latest).toList();
      }
      className = target.map((c) => c.name).join('・');
    }

    return GradeReportStudent(
      name: name,
      number: user.number,
      department: department,
      birthDate: birthDate,
      className: className,
    );
  }

  /// 自分の成績表（学年・科目・単位・評価と、学年ごとの出欠の合計）をPDFにして保存する（学生本人の画面）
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
        subjects: _subjectsById,
      );

      var classes = const <SchoolClass>[];
      final classesLoader = widget.loadClasses;
      if (classesLoader != null) {
        try {
          classes = await classesLoader();
        } catch (_) {
          // クラスを取得できないときは、クラス名なし・科目の学年で出欠を数える
        }
      }
      final student = await _loadReportStudent(classes);
      final attendance = buildGradeReportAttendance(
        records: _attendance.where((r) => r.studentId == widget.user.id),
        rules: widget.rules,
        classGrades: {for (final c in classes) c.id: c.grade},
        subjects: _subjectsById,
      );
      final AttendancePdfFonts fonts;
      try {
        fonts = await AttendancePdfFonts.load();
      } catch (_) {
        _snack('日本語フォントを取得できませんでした。インターネットに接続して、もう一度お試しください');
        return;
      }
      final bytes = await buildGradeReportPdf(
        student: student,
        rows: rows,
        attendance: attendance,
        fonts: fonts,
      );
      final saved = await service.saveFile(
        gradeReportPdfFileName(student.name),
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

  Widget _gradesView() {
    final compact = isCompactViewport(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + (_canEdit ? 88 : 24);
    final academic = AcademicSettings.current;
    final availableTerms = <String>{
      for (final g in _grades) academic.normalizeTermKey(g.term),
    }.toList()
      ..sort((a, b) => academic.termIndex(a).compareTo(academic.termIndex(b)));

    final selectedTerm = availableTerms.contains(_selectedTerm)
        ? _selectedTerm
        : null;
    final filtered = selectedTerm == null
        ? _grades
        : [
            for (final g in _grades)
              if (academic.normalizeTermKey(g.term) == selectedTerm) g,
          ];

    final grouped = <String, List<GradeRecord>>{};
    for (final g in filtered) {
      (grouped[academic.normalizeTermKey(g.term)] ??= []).add(g);
    }
    final orderedTerms = grouped.keys.toList()
      ..sort((a, b) => academic.termIndex(a).compareTo(academic.termIndex(b)));
    for (final list in grouped.values) {
      list.sort(
        (a, b) => _subjectLabel(a.subjectId).compareTo(_subjectLabel(b.subjectId)),
      );
    }

    final lowestLabel = widget.gradeScale.bands.last.label;
    var earnedCredits = 0;
    var hasCredits = false;
    var totalScore = 0;
    for (final g in filtered) {
      totalScore += g.score;
      final credits = _subjectsById[g.subjectId]?.credits;
      if (credits != null) {
        hasCredits = true;
        if (widget.gradeScale.evaluate(g.score) != lowestLabel) {
          earnedCredits += credits;
        }
      }
    }

    return Stack(
      children: [
        RefreshIndicator(
          color: MonoPalette.of(context).ink,
          onRefresh: _load,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 16,
              12,
              compact ? 12 : 16,
              bottomPad,
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (!_canEdit && widget.fileService != null ||
                  availableTerms.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (availableTerms.length > 1)
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              label: const Text('すべて'),
                              selected: selectedTerm == null,
                              onSelected: (_) =>
                                  setState(() => _selectedTerm = null),
                            ),
                            for (final term in availableTerms)
                              ChoiceChip(
                                label: Text(gradeTermLabel(term)),
                                selected: selectedTerm == term,
                                onSelected: (_) =>
                                    setState(() => _selectedTerm = term),
                              ),
                          ],
                        )
                      else
                        const SizedBox.shrink(),
                      if (!_canEdit && widget.fileService != null)
                        OutlinedButton.icon(
                          key: const ValueKey('grade_report_pdf_button'),
                          onPressed: _exporting ? null : _exportGradePdf,
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('成績表をPDFに'),
                        ),
                    ],
                  ),
                ),
              if (filtered.isEmpty)
                const _EmptyRecordsCard(
                  icon: Icons.assessment_outlined,
                  message: '成績はまだ登録されていません',
                )
              else ...[
                _GradeSummaryCard(
                  count: filtered.length,
                  averageScore: totalScore / filtered.length,
                  earnedCredits: hasCredits ? earnedCredits : null,
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < orderedTerms.length; i++) ...[
                  _GradeTermPanel(
                    termLabel: gradeTermLabel(orderedTerms[i]),
                    records: grouped[orderedTerms[i]]!,
                    subjectLabelOf: _subjectLabel,
                    creditsOf: (id) => _subjectsById[id]?.credits,
                    scale: widget.gradeScale,
                    showStudentId: _canEdit,
                  ),
                  if (i < orderedTerms.length - 1) const SizedBox(height: 12),
                ],
              ],
            ],
          ),
        ),
        if (_canEdit) _addButton(_addGrade),
      ],
    );
  }

  String _subjectLabel(String subjectId) =>
      subjectId == 'HR' ? 'HR' : (_subjectNames[subjectId] ?? subjectId);

  Widget _addButton(VoidCallback onPressed) => Positioned(
        right: 16,
        bottom: 16,
        child: SafeArea(
          top: false,
          child: FloatingActionButton.extended(
            onPressed: onPressed,
            icon: const Icon(Icons.add),
            label: const Text('登録'),
          ),
        ),
      );
}

class _EmptyRecordsCard extends StatelessWidget {
  const _EmptyRecordsCard({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Column(
        children: [
          Icon(icon, size: 32, color: p.grey),
          const SizedBox(height: 8),
          Text(message, style: TextStyle(color: p.grey)),
        ],
      ),
    );
  }
}

class _AttendanceSummaryCard extends StatelessWidget {
  const _AttendanceSummaryCard({
    required this.subjectCount,
    required this.recordCount,
    required this.blockedCount,
    required this.warningCount,
    required this.rules,
  });

  final int subjectCount;
  final int recordCount;
  final int blockedCount;
  final int warningCount;
  final AttendanceRules rules;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final errorBg = p.isDark ? colors.errorContainer : colors.error;
    final errorFg = p.isDark ? colors.onErrorContainer : Colors.white;
    final warnBg = p.isDark ? const Color(0xFF432B12) : Colors.orange.shade800;
    final warnFg = p.isDark ? const Color(0xFFFCD34D) : Colors.white;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.event_available_outlined, size: 18, color: p.ink),
              Text(
                '出席状況',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: p.ink,
                ),
              ),
              _StatusPill(label: '$subjectCount科目 ・ $recordCount回'),
              if (blockedCount > 0)
                _StatusPill(
                  label: '評価不可 $blockedCount科目',
                  color: errorBg,
                  textColor: errorFg,
                ),
              if (warningCount > 0)
                _StatusPill(
                  label: '上限接近 $warningCount科目',
                  color: warnBg,
                  textColor: warnFg,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '遅刻・早退${rules.lateEarlyPerShortage}回で1欠課 / 欠課${rules.shortagePerAbsence}回で1欠席（タップで履歴を確認）',
            style: TextStyle(fontSize: 12, color: p.grey),
          ),
        ],
      ),
    );
  }
}

class _AttendanceSubjectCard extends StatelessWidget {
  const _AttendanceSubjectCard({
    required this.subjectName,
    required this.subject,
    required this.tally,
    required this.onTap,
  });

  final String subjectName;
  final Subject? subject;
  final AttendanceTally tally;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final errorColor = colors.error;
    final errorBg = p.isDark ? colors.errorContainer : colors.error;
    final errorFg = p.isDark ? colors.onErrorContainer : Colors.white;
    final warnBg = p.isDark ? const Color(0xFF432B12) : Colors.orange.shade800;
    final warnFg = p.isDark ? const Color(0xFFFCD34D) : Colors.white;
    final warnBar = p.isDark ? const Color(0xFFF59E0B) : Colors.orange.shade800;
    final limit = subject?.absenceLimit;
    final hasLimit = limit != null && limit >= 1;
    final blocked = isEvaluationBlocked(subject, tally);
    final warning = !blocked && hasLimit && tally.convertedAbsences >= limit * 0.7;
    final remaining = hasLimit
        ? (limit - tally.convertedAbsences).clamp(0, limit.toDouble()).toDouble()
        : 0.0;
    final ratio = hasLimit
        ? (tally.convertedAbsences / limit).clamp(0.0, 1.0)
        : 0.0;

    final statusPill = blocked
        ? _StatusPill(
            label: '評価不可',
            color: errorBg,
            textColor: errorFg,
          )
        : warning
            ? _StatusPill(
                label: '残り ${formatAbsenceDays(remaining)}日',
                color: warnBg,
                textColor: warnFg,
              )
            : hasLimit
                ? _StatusPill(label: '残り ${formatAbsenceDays(remaining)}日')
                : _StatusPill(
                    label: '換算欠席 ${formatAbsenceDays(tally.convertedAbsences)}日',
                  );

    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: blocked ? errorColor : p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      subjectName,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: p.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  statusPill,
                ],
              ),
              if (hasLimit) ...[
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '換算欠席 ${formatAbsenceDays(tally.convertedAbsences)}日 / 上限 $limit日',
                      style: TextStyle(
                        fontSize: 12,
                        color: blocked ? errorColor : p.grey,
                        fontWeight: blocked ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    Text(
                      '${(ratio * 100).round()}%',
                      style: TextStyle(fontSize: 12, color: p.grey),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    backgroundColor: p.soft,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      blocked
                          ? errorColor
                          : warning
                              ? warnBar
                              : p.ink,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _StatusPill(label: '出席 ${tally.present}'),
                  _StatusPill(
                    label: '欠席 ${tally.absent}',
                    emphasized: tally.absent > 0,
                  ),
                  _StatusPill(
                    label: '欠課 ${tally.shortage}',
                    emphasized: tally.shortage > 0,
                  ),
                  _StatusPill(
                    label: '遅刻 ${tally.late}',
                    emphasized: tally.late > 0,
                  ),
                  _StatusPill(
                    label: '早退 ${tally.earlyLeave}',
                    emphasized: tally.earlyLeave > 0,
                  ),
                  if (tally.excused > 0)
                    _StatusPill(label: '公欠 ${tally.excused}'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GradeSummaryCard extends StatelessWidget {
  const _GradeSummaryCard({
    required this.count,
    required this.averageScore,
    this.earnedCredits,
  });

  final int count;
  final double averageScore;
  final int? earnedCredits;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Row(
        children: [
          Expanded(child: _MetricTile(label: '登録科目', value: '$count件')),
          Expanded(
            child: _MetricTile(
              label: '平均点',
              value: '${averageScore.toStringAsFixed(1)}点',
            ),
          ),
          if (earnedCredits != null)
            Expanded(
              child: _MetricTile(label: '修得見込単位', value: '$earnedCredits単位'),
            ),
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: p.grey)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            color: p.ink,
          ),
        ),
      ],
    );
  }
}

class _GradeTermPanel extends StatelessWidget {
  const _GradeTermPanel({
    required this.termLabel,
    required this.records,
    required this.subjectLabelOf,
    required this.creditsOf,
    required this.scale,
    required this.showStudentId,
  });

  final String termLabel;
  final List<GradeRecord> records;
  final String Function(String subjectId) subjectLabelOf;
  final int? Function(String subjectId) creditsOf;
  final GradeScale scale;
  final bool showStudentId;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final lowestLabel = scale.bands.last.label;
    final errorBg = p.isDark ? colors.errorContainer : colors.error;
    final errorFg = p.isDark ? colors.onErrorContainer : Colors.white;
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                Text(
                  termLabel,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: p.ink,
                  ),
                ),
                const SizedBox(width: 8),
                _StatusPill(label: '${records.length}件'),
              ],
            ),
          ),
          Divider(height: 1, color: p.line),
          for (var i = 0; i < records.length; i++) ...[
            if (i > 0) Divider(height: 1, color: p.line),
            Builder(
              builder: (context) {
                final record = records[i];
                final evaluation = scale.evaluate(record.score);
                final isLowest = evaluation == lowestLabel;
                final credits = creditsOf(record.subjectId);
                final meta = [
                  if (credits != null) '$credits単位',
                  if (showStudentId) record.studentId,
                  if (record.note.isNotEmpty) record.note,
                ];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              subjectLabelOf(record.subjectId),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            if (meta.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                meta.join(' ・ '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.grey,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${record.score}点',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _StatusPill(
                        label: evaluation,
                        color: isLowest ? errorBg : p.ink,
                        textColor: isLowest ? errorFg : p.onInk,
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    this.color,
    this.textColor,
    this.emphasized = false,
  });

  final String label;
  final Color? color;
  final Color? textColor;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color ??
            (emphasized
                ? (p.isDark ? p.elevated : kAppInk.withValues(alpha: 0.08))
                : p.soft),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: color != null || emphasized ? FontWeight.w600 : FontWeight.w500,
          color: textColor ?? p.ink,
        ),
      ),
    );
  }
}
