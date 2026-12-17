import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../shell/mono_list_widgets.dart';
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
  final notice = TimetableNotice.fromStored(entry.notice);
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
            _InfoRow(label: '連絡事項', value: notice.message),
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
/// 担当教員は手で選ばず、選んだ科目に登録された教員番号を [loadTeachers]（DBのユーザー）の
/// 教員（[kTimetableTeacherRoles]）と照らして自動で入れる。
/// [personal] が true なら、学生の自分用の登録であることを表示する。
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
  bool personal = false,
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
      personal: personal,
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

/// 科目試験のコマを示す青系のバッジ
class _ExamBadge extends StatelessWidget {
  const _ExamBadge();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF132D4F) : const Color(0xFFDCEBFF);
    final fg = dark ? const Color(0xFF93C5FD) : const Color(0xFF174EA6);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: dark ? Border.all(color: const Color(0xFF3B82F6)) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.assignment_outlined,
                size: 16,
                color: fg,
              ),
              const SizedBox(width: 4),
              Text(
                '科目試験',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: fg,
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
    this.personal = false,
  });

  final bool personal;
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
  late final TextEditingController _roomController;
  late final TextEditingController _noticeController;
  late bool _isExam;
  late bool _isCancelled;
  late bool _isClassroomChanged;

  /// 選択できる科目（科目機能に登録済みのもの）。読み込み中は null
  List<Subject>? _subjects;

  /// 選択中の科目ID。未選択なら null
  String? _subjectId;

  /// 授業を持つ教員（事務・広報以外）。読み込み中・取得できないときは null
  List<AppUser>? _teachers;

  /// 教員の読み込み中か。読み込み中は保存させない
  bool _loadingTeachers = false;

  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final notice = TimetableNotice.fromStored(initial?.notice ?? '');
    _roomController = TextEditingController(text: initial?.room ?? '');
    _noticeController = TextEditingController(text: notice.message);
    _isExam = initial?.isExam ?? false;
    _isCancelled = notice.isCancelled;
    _isClassroomChanged = notice.isClassroomChanged;
    _loadSubjects();
    if (widget.loadTeachers != null) _loadTeachers();
  }

  Future<void> _loadTeachers() async {
    _loadingTeachers = true;
    List<AppUser>? teachers;
    try {
      teachers = [
        for (final u in await widget.loadTeachers!())
          if (kTimetableTeacherRoles.contains(u.role)) u,
      ];
    } catch (_) {
      teachers = null;
    }
    if (!mounted) return;
    setState(() {
      _teachers = teachers;
      _loadingTeachers = false;
    });
  }

  /// 選択中の科目の担当教員名（複数は「、」区切り）。
  /// 教員を取得できないときは、科目を変えていなければ登録済みの名前を保つ
  String get _teacherText {
    final teachers = _teachers;
    if (teachers == null) {
      final initial = widget.initial;
      return initial != null && initial.subjectId == _subjectId
          ? initial.teacher
          : '';
    }
    final subject = _subjects?.where((s) => s.id == _subjectId).firstOrNull;
    if (subject == null) return '';
    return [
      for (final number in subject.teacherNumbers)
        ...teachers
            .where((t) => t.number == number)
            .take(1)
            .map((t) => t.displayName),
    ].join('、');
  }

  /// 担当教員の表示欄（科目から自動で決まるので、入力はできない）
  Widget _buildTeacherField() {
    if (_loadingTeachers) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LinearProgressIndicator(),
      );
    }
    final teacher = _teacherText;
    return InputDecorator(
      key: const ValueKey('teacher_field'),
      decoration: const InputDecoration(
        labelText: '担当教員',
        helperText: '科目から自動で入ります',
        border: OutlineInputBorder(),
      ),
      child: Text(teacher.isEmpty ? '—' : teacher),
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
              : (id) => setState(() => _subjectId = id),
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
    _roomController.dispose();
    _noticeController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _loadingTeachers) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final subject = _subjects?.where((s) => s.id == _subjectId).firstOrNull;
    if (subject == null) return;

    final room = _roomController.text.trim();
    final notice = _noticeController.text.trim();
    final roomChanged =
        widget.initial != null && widget.initial!.room.trim() != room;
    final updatedNotice = TimetableNotice(
      isCancelled: _isCancelled,
      isClassroomChanged: _isClassroomChanged || roomChanged,
      message: notice,
    ).storedValue;
    if (updatedNotice.length > kMaxTimetableNoticeLength) {
      setState(() {
        _error = '変更内容を表示するには、連絡事項を短くしてください';
      });
      return;
    }

    final entry = TimetableEntry(
      classId: widget.classId,
      date: widget.date,
      period: widget.period,
      subjectId: subject.id,
      subjectName: subject.name,
      teacher: _teacherText,
      room: room,
      notice: updatedNotice,
      isExam: _isExam,
      isPersonal: widget.personal,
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
        content: SingleChildScrollView(
          child: Text(
            '${timetableSlotLabel(widget.date, widget.period)}の'
            '「${widget.initial?.subjectName ?? ''}」を削除しますか？',
          ),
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
    return ResponsiveMonoDialog(
      title: Text(timetableSlotLabel(widget.date, widget.period)),
      scrollable: true,
      desktopWidth: 460,
      onClose: _busy ? null : () => Navigator.of(context).pop(false),
      body: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.personal)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'ここで登録した内容は、あなたにだけ表示されます',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            _buildSubjectField(theme),
            const SizedBox(height: 12),
            _buildTeacherField(),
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
            CheckboxListTile(
              key: const ValueKey('cancelled_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('休講'),
              value: _isCancelled,
              onChanged: _busy ? null : (value) => setState(() {
                _isCancelled = value ?? false;
              }),
            ),
            CheckboxListTile(
              key: const ValueKey('classroom_changed_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('教室変更'),
              value: _isClassroomChanged,
              onChanged: _busy ? null : (value) => setState(() {
                _isClassroomChanged = value ?? false;
              }),
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              key: const ValueKey('exam_switch'),
              contentPadding: EdgeInsets.zero,
              tileColor: Colors.transparent,
              selected: _isExam,
              selectedTileColor: theme.brightness == Brightness.dark
                  ? const Color(0xFF132D4F)
                  : const Color(0xFFDCEBFF),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: const Text('科目試験'),
              subtitle: const Text('青文字・青いマスで表示されます'),
              value: _isExam,
              activeThumbColor: theme.brightness == Brightness.dark
                  ? const Color(0xFF93C5FD)
                  : const Color(0xFF174EA6),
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
        content: SingleChildScrollView(
          child: Text(
            '${timetableDateLabel(widget.date)}の'
            '「${widget.initial?.title ?? ''}」を削除しますか？',
          ),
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
    final compact = isCompactViewport(context);
    return ResponsiveMonoDialog(
      title: Text('${timetableDateLabel(widget.date)}の行事'),
      scrollable: true,
      desktopWidth: 440,
      onClose: _busy ? null : () => Navigator.of(context).pop(false),
      body: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('event_title_field'),
              controller: _titleController,
              autofocus: !compact,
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
