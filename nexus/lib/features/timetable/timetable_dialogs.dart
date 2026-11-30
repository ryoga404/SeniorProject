import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../subject/subject.dart';
import '../subject/subject_repository.dart';
import 'timetable_entry.dart';
import 'timetable_repository.dart';

/// コマの表示名（例: 10月5日（月） 1限）
String timetableSlotLabel(DateTime date, int period) {
  final day = TimetableDay.values[date.weekday - 1];
  return '${date.month}月${date.day}日（${day.label}） $period限';
}

/// 閲覧用ポップアップ。登録済みの授業情報を表示する。
Future<void> showTimetableDetailDialog(
  BuildContext context,
  TimetableEntry entry,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(timetableSlotLabel(entry.date, entry.period)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entry.isExam) const _ExamBadge(),
            _InfoRow(label: '科目名', value: entry.subjectName),
            _InfoRow(label: '担当教員', value: entry.teacher),
            _InfoRow(label: '教室', value: entry.room),
            _InfoRow(label: '連絡事項', value: entry.notice),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

/// 日付の表示名（例: 10月5日（月））
String timetableDateLabel(DateTime date) {
  final day = TimetableDay.values[date.weekday - 1];
  return '${date.month}月${date.day}日（${day.label}）';
}

/// 行事の閲覧用ポップアップ。登録済みの行事名とメモを表示する。
Future<void> showTimetableEventDetailDialog(
  BuildContext context,
  TimetableEvent event,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('${timetableDateLabel(event.date)}の行事'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow(label: '行事名', value: event.title),
            _InfoRow(label: 'メモ', value: event.note),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

/// 登録・編集ダイアログで、授業を保存できたときに呼ばれる処理。
///
/// [entry] は保存した内容、[previous] は保存前の内容（新規登録なら null）。
/// 通知の作成など、保存のあとに続けてやることに使う。ここで例外が起きても保存は取り消されない。
typedef TimetableSavedCallback = Future<void> Function(
  TimetableEntry entry,
  TimetableEntry? previous,
);

/// 時間割の担当教員に選べる役割。教員（事務）・教員（広報）は授業を持たないので含めない
const Set<UserRole> kTimetableTeacherRoles = {
  UserRole.seniorTeacher,
  UserRole.teacher,
  UserRole.careerTeacher,
};

/// 登録・編集用ダイアログ。[initial] があれば編集（削除も可能）、なければ新規登録。
///
/// 科目は、[subjectRepository]（科目機能）に登録済みのものから選ぶ。自由入力はできない。
/// 担当教員も、[loadTeachers]（DBのユーザー）の教員（[kTimetableTeacherRoles]）から選ぶ。
/// [loadTeachers] を渡さないときだけ、担当教員は自由入力になる。
///
/// 保存または削除に成功したら `true` を返して閉じる。
/// 保存（追加・更新）に成功したときだけ [onSaved] を呼ぶ（削除では呼ばない）。
Future<bool?> showTimetableEditDialog(
  BuildContext context, {
  required TimetableRepository repository,
  required SubjectRepository subjectRepository,
  required String classId,
  required DateTime date,
  required int period,
  TimetableEntry? initial,
  TimetableSavedCallback? onSaved,
  Future<List<AppUser>> Function()? loadTeachers,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _TimetableEditDialog(
      repository: repository,
      subjectRepository: subjectRepository,
      classId: classId,
      date: date,
      period: period,
      initial: initial,
      onSaved: onSaved,
      loadTeachers: loadTeachers,
    ),
  );
}

/// 行事の登録・編集ダイアログで、行事を保存できたときに呼ばれる処理。
///
/// [event] は保存した内容（題名・メモの前後の空白を取り除いたもの）、[previous] は保存前の内容（新規登録なら null）。
/// 通知の作成などに使う。ここで例外が起きても保存は取り消されない。
typedef TimetableEventSavedCallback = Future<void> Function(
  TimetableEvent event,
  TimetableEvent? previous,
);

/// 行事の登録・編集ダイアログ。[initial] があれば編集（削除も可能）、なければ新規登録。
///
/// 行事はクラス × 日付に1件。項目は行事名（必須）とメモ（任意）。
///
/// 保存または削除に成功したら `true` を返して閉じる。
/// 保存（追加・更新）に成功したときだけ [onSaved] を呼ぶ（削除では呼ばない）。
Future<bool?> showTimetableEventEditDialog(
  BuildContext context, {
  required TimetableRepository repository,
  required String classId,
  required DateTime date,
  TimetableEvent? initial,
  TimetableEventSavedCallback? onSaved,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _TimetableEventEditDialog(
      repository: repository,
      classId: classId,
      date: date,
      initial: initial,
      onSaved: onSaved,
    ),
  );
}

/// 科目試験のコマを示す赤系のバッジ
class _ExamBadge extends StatelessWidget {
  const _ExamBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.assignment_outlined,
                  size: 16, color: scheme.onErrorContainer),
              const SizedBox(width: 4),
              Text(
                '科目試験',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text(
            value.isEmpty ? '—' : value,
            style: theme.textTheme.bodyLarge,
          ),
        ],
      ),
    );
  }
}

class _TimetableEditDialog extends StatefulWidget {
  const _TimetableEditDialog({
    required this.repository,
    required this.subjectRepository,
    required this.classId,
    required this.date,
    required this.period,
    this.initial,
    this.onSaved,
    this.loadTeachers,
  });

  final TimetableRepository repository;
  final SubjectRepository subjectRepository;
  final String classId;
  final DateTime date;
  final int period;
  final TimetableEntry? initial;
  final TimetableSavedCallback? onSaved;
  final Future<List<AppUser>> Function()? loadTeachers;

  @override
  State<_TimetableEditDialog> createState() => _TimetableEditDialogState();
}

class _TimetableEditDialogState extends State<_TimetableEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _teacherController;
  late final TextEditingController _roomController;
  late final TextEditingController _noticeController;
  late bool _isExam;

  /// 選択できる科目（科目機能に登録済みのもの）。読み込み中は null
  List<Subject>? _subjects;

  /// 選択中の科目ID。未選択なら null
  String? _subjectId;

  /// 選択できる担当教員（DBの教員のうち事務・広報以外）。読み込み中は null。
  /// 教員の取得元が無いときは使わない（自由入力）
  List<AppUser>? _teachers;

  /// 選択中の担当教員のユーザーID（選んだ順、最大 [kMaxSubjectTeachers] 人）。未選択なら空
  List<String> _teacherIds = [];

  /// 担当教員をユーザーが手で変えたか。変えたあとは、科目を選び直しても担当教員を上書きしない
  bool _teachersTouched = false;

  /// 担当教員を、選んだ科目の担当教員から自動で入れた状態か（案内の表示に使う）
  bool _teachersAutoFilled = false;

  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _teacherController = TextEditingController(text: initial?.teacher ?? '');
    _roomController = TextEditingController(text: initial?.room ?? '');
    _noticeController = TextEditingController(text: initial?.notice ?? '');
    _isExam = initial?.isExam ?? false;
    _loadSubjects();
    if (widget.loadTeachers != null) _loadTeachers();
  }

  Future<void> _loadTeachers() async {
    List<AppUser> users;
    try {
      users = await widget.loadTeachers!();
    } catch (_) {
      users = const [];
    }
    if (!mounted) return;
    final teachers = [
      for (final u in users)
        if (kTimetableTeacherRoles.contains(u.role)) u,
    ];
    setState(() {
      _teachers = teachers;
      // 編集時、登録されている教員名（「、」などで複数）が今の教員の中に無いものは外し、選び直させる
      _teacherIds = _idsForNames(teachers, widget.initial?.teacher ?? '');
    });
  }

  /// 担当教員欄の文字列（「山田太郎、佐藤花子」のように複数名のことがある）から、一致する教員のユーザーIDを順に返す
  static List<String> _idsForNames(List<AppUser> teachers, String names) {
    String normalize(String value) => value.replaceAll(RegExp(r'\s+'), '');
    final ids = <String>[];
    for (final name in names.split(RegExp(r'[、,，/／・]+'))) {
      final key = normalize(name);
      if (key.isEmpty) continue;
      for (final t in teachers) {
        if (normalize(t.displayName) == key && !ids.contains(t.id)) {
          ids.add(t.id);
          break;
        }
      }
    }
    return ids.take(kMaxSubjectTeachers).toList();
  }

  /// 科目を選んだとき、その科目に登録された担当教員を担当教員欄に入れる。
  /// ユーザーが担当教員を手で変えているときや、教員の取得元が無いとき、
  /// 科目に担当教員が未登録であるときは何もしない（これまでの担当教員を消さない）。
  void _applySubjectTeachers(List<Subject> subjects) {
    final teachers = _teachers;
    if (teachers == null || _teachersTouched) return;
    final subject = subjects.where((s) => s.id == _subjectId).firstOrNull;
    if (subject == null) return;
    final ids = <String>[];
    for (final number in subject.teacherNumbers) {
      for (final t in teachers) {
        if (t.number == number && !ids.contains(t.id)) {
          ids.add(t.id);
          break;
        }
      }
    }
    if (ids.isEmpty) return;
    _teacherIds = ids.take(kMaxSubjectTeachers).toList();
    _teachersAutoFilled = true;
  }

  Widget _buildTeacherField(ThemeData theme) {
    // 教員の取得元が無いときは、従来どおり自由入力
    if (widget.loadTeachers == null) {
      return TextFormField(
        controller: _teacherController,
        decoration: const InputDecoration(
          labelText: '担当教員',
          border: OutlineInputBorder(),
        ),
        textInputAction: TextInputAction.next,
      );
    }
    final teachers = _teachers;
    if (teachers == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LinearProgressIndicator(),
      );
    }
    final byId = {for (final t in teachers) t.id: t};
    final selected = [
      for (final id in _teacherIds)
        if (byId[id] != null) byId[id]!,
    ];
    final candidates = [
      for (final t in teachers)
        if (!_teacherIds.contains(t.id)) t,
    ];
    final canAdd =
        !_busy && selected.length < kMaxSubjectTeachers && candidates.isNotEmpty;
    return FormField<List<String>>(
      key: const ValueKey('teacher_field'),
      validator: (_) => selected.isEmpty ? '担当教員を選択してください' : null,
      builder: (state) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '担当教員（最大$kMaxSubjectTeachers人）',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final t in selected)
                InputChip(
                  key: ValueKey('teacher_chip_${t.id}'),
                  label: Text(t.displayName),
                  deleteButtonTooltipMessage: '${t.displayName}を外す',
                  onDeleted: _busy
                      ? null
                      : () => setState(() {
                            _teacherIds.remove(t.id);
                            _teachersTouched = true;
                            _teachersAutoFilled = false;
                          }),
                ),
              PopupMenuButton<String>(
                key: const ValueKey('teacher_add'),
                enabled: canAdd,
                tooltip: '教員を追加',
                onSelected: (id) => setState(() {
                  _teacherIds.add(id);
                  _teachersTouched = true;
                  _teachersAutoFilled = false;
                }),
                itemBuilder: (_) => [
                  for (final t in candidates)
                    PopupMenuItem<String>(
                      value: t.id,
                      child: Text('${t.displayName}  ・${t.role.label}'),
                    ),
                ],
                child: const Chip(
                  avatar: Icon(Icons.add, size: 18),
                  label: Text('教員を追加'),
                ),
              ),
            ],
          ),
          if (_teachersAutoFilled)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '科目に登録された担当教員を入れました。変更もできます',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          if (state.hasError)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                state.errorText!,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ),
          if (teachers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '選べる教員がいません\nユーザー作成で教員を登録すると選べます',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _loadSubjects() async {
    final subjects = await widget.subjectRepository.search(const SubjectQuery());
    if (!mounted) return;
    setState(() {
      _subjects = subjects;
      // 編集時、登録されている科目が消されていたら未選択に戻して選び直させる
      final initialId = widget.initial?.subjectId;
      _subjectId = subjects.any((s) => s.id == initialId) ? initialId : null;
    });
  }

  Widget _buildSubjectField(ThemeData theme) {
    final subjects = _subjects;
    if (subjects == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LinearProgressIndicator(),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: const ValueKey('subject_field'),
          initialValue: _subjectId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: '科目',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final s in subjects)
              DropdownMenuItem<String>(
                value: s.id,
                child: Text(
                  '${s.name}（${s.id}）',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _busy || subjects.isEmpty
              ? null
              : (id) => setState(() {
                    _subjectId = id;
                    _applySubjectTeachers(subjects);
                  }),
          validator: (v) => v == null ? '科目を選択してください' : null,
        ),
        if (subjects.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '登録済みの科目がありません\nホームの「科目」で科目を登録すると選べます',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _teacherController.dispose();
    _roomController.dispose();
    _noticeController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final subject = _subjects?.where((s) => s.id == _subjectId).firstOrNull;
    if (subject == null) return;

    // 担当教員は、取得元があるときは選んだ教員の名前、無いときは入力した文字
    final String teacher;
    if (widget.loadTeachers != null) {
      final byId = {for (final t in _teachers ?? const <AppUser>[]) t.id: t};
      final picked = [
        for (final id in _teacherIds)
          if (byId[id] != null) byId[id]!,
      ];
      if (picked.isEmpty) return;
      // 複数の場合は「山田太郎、佐藤花子」のように「、」でつなぐ（TimetableViewer が名前を分けて判定する形）
      teacher = picked.map((t) => t.displayName).join('、');
    } else {
      teacher = _teacherController.text.trim();
    }

    final entry = TimetableEntry(
      classId: widget.classId,
      date: widget.date,
      period: widget.period,
      subjectId: subject.id,
      subjectName: subject.name,
      teacher: teacher,
      room: _roomController.text.trim(),
      notice: _noticeController.text.trim(),
      isExam: _isExam,
    );

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.save(entry);
      await _runOnSaved(entry);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TimetableRepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// 保存後の処理（通知の作成など）を行う。失敗しても、保存は成功させる
  Future<void> _runOnSaved(TimetableEntry entry) async {
    try {
      await widget.onSaved?.call(entry, widget.initial);
    } catch (e, stack) {
      debugPrint('[時間割] 保存後の処理に失敗: $e\n$stack');
    }
  }

  Future<void> _delete() async {
    if (_busy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('授業の削除'),
        content: Text(
          '${timetableSlotLabel(widget.date, widget.period)}の'
          '「${widget.initial?.subjectName ?? ''}」を削除しますか？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository
          .delete(widget.classId, widget.date, widget.period);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TimetableRepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(timetableSlotLabel(widget.date, widget.period)),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildSubjectField(theme),
              const SizedBox(height: 12),
              _buildTeacherField(theme),
              const SizedBox(height: 12),
              TextFormField(
                controller: _roomController,
                decoration: const InputDecoration(
                  labelText: '教室',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _noticeController,
                decoration: const InputDecoration(
                  labelText: '連絡事項',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                minLines: 3,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const ValueKey('exam_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('科目試験'),
                subtitle: const Text('オンにすると時間割で赤い色で表示されます'),
                value: _isExam,
                activeThumbColor: theme.colorScheme.error,
                onChanged: _busy ? null : (v) => setState(() => _isExam = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_isEdit)
          TextButton(
            onPressed: _busy ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
            child: const Text('削除'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_isEdit ? '更新する' : '登録する'),
        ),
      ],
    );
  }
}

class _TimetableEventEditDialog extends StatefulWidget {
  const _TimetableEventEditDialog({
    required this.repository,
    required this.classId,
    required this.date,
    this.initial,
    this.onSaved,
  });

  final TimetableRepository repository;
  final String classId;
  final DateTime date;
  final TimetableEvent? initial;
  final TimetableEventSavedCallback? onSaved;

  @override
  State<_TimetableEventEditDialog> createState() =>
      _TimetableEventEditDialogState();
}

class _TimetableEventEditDialogState extends State<_TimetableEventEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _noteController;

  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _titleController = TextEditingController(text: initial?.title ?? '');
    _noteController = TextEditingController(text: initial?.note ?? '');
  }

  @override
  void dispose() {
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 前後の空白を取り除いた内容で保存し、通知にも同じ内容を渡す
      final event = validatedTimetableEvent(
        TimetableEvent(
          classId: widget.classId,
          date: timetableDateOnly(widget.date),
          title: _titleController.text,
          note: _noteController.text,
        ),
      );
      await widget.repository.saveEvent(event);
      await _runOnSaved(event);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TimetableRepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// 保存後の処理（通知の作成など）を行う。失敗しても、保存は成功させる
  Future<void> _runOnSaved(TimetableEvent event) async {
    try {
      await widget.onSaved?.call(event, widget.initial);
    } catch (e, stack) {
      debugPrint('[時間割] 行事の保存後の処理に失敗: $e\n$stack');
    }
  }

  Future<void> _delete() async {
    if (_busy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('行事の削除'),
        content: Text(
          '${timetableDateLabel(widget.date)}の'
          '「${widget.initial?.title ?? ''}」を削除しますか？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.deleteEvent(widget.classId, widget.date);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TimetableRepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('${timetableDateLabel(widget.date)}の行事'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('event_title_field'),
                controller: _titleController,
                autofocus: true,
                maxLength: kMaxTimetableEventTitleLength,
                decoration: const InputDecoration(
                  labelText: '行事名',
                  hintText: '例: 遠足、健康診断、文化祭',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? '行事名を入力してください' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('event_note_field'),
                controller: _noteController,
                maxLength: kMaxTimetableEventNoteLength,
                decoration: const InputDecoration(
                  labelText: 'メモ（任意）',
                  hintText: '集合時間・持ち物など',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                minLines: 3,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_isEdit)
          TextButton(
            onPressed: _busy ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
            child: const Text('削除'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_isEdit ? '更新する' : '登録する'),
        ),
      ],
    );
  }
}
