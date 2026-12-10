import 'package:flutter/material.dart';

import '../school_class/class_repository.dart';
import '../school_class/course.dart';
import '../shell/mono_list_widgets.dart';

/// 画面をテストで探すためのキー
const Key kStudentCoursePickerKey = ValueKey('student_course_picker');
const Key kStudentCourseFieldKey = ValueKey('student_course_field');
const Key kStudentCourseSearchKey = ValueKey('student_course_search');
const Key kStudentCourseDoneKey = ValueKey('student_course_done');

/// 選んだ学科の表示（取り消しボタンつき）を探すキー
Key studentCourseChipKey(String courseId) =>
    ValueKey('student_course_chip_$courseId');

/// ダイアログの中の、学科の行を探すキー
Key studentCourseOptionKey(String courseId) =>
    ValueKey('student_course_option_$courseId');

/// 学生の所属学科を選ぶ部品（複数選択できる）。
///
/// 選択ボックスの形で、押すと学科の一覧（検索つき）がダイアログで開き、チェックして「完了」で確定する。
/// 学科が増えても画面が長くならない。選んだ学科は選択ボックスの下に、選んだ順の番号つきで並ぶ。
/// 選んだ順の ID が [onChanged] で返り、先頭が「主となる学科」になる（サーバーでも登録順で保存する）。
/// 学科は任意なので、1つも選ばなくてもよい。
///
/// [selected] は呼び出し側が持つ（選択の状態はここでは持たない）。
class StudentCoursePicker extends StatefulWidget {
  const StudentCoursePicker({
    super.key,
    required this.classRepository,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final ClassRepository classRepository;

  /// 選択中の学科ID（選んだ順）
  final List<String> selected;

  /// 選択が変わったとき、新しい学科IDのリスト（選んだ順）を渡す
  final ValueChanged<List<String>> onChanged;

  final bool enabled;

  @override
  State<StudentCoursePicker> createState() => _StudentCoursePickerState();
}

class _StudentCoursePickerState extends State<StudentCoursePicker> {
  late Future<List<Course>> _courses;

  @override
  void initState() {
    super.initState();
    _courses = widget.classRepository.courses();
  }

  void _reload() {
    setState(() => _courses = widget.classRepository.courses());
  }

  Future<void> _open(List<Course> courses) async {
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) =>
          _CoursePickerDialog(courses: courses, initial: widget.selected),
    );
    if (result != null) widget.onChanged(result);
  }

  void _remove(String courseId) {
    widget.onChanged([...widget.selected]..remove(courseId));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: kStudentCoursePickerKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<List<Course>>(
          future: _courses,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      '学科を読み込めませんでした',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                  TextButton(onPressed: _reload, child: const Text('再試行')),
                ],
              );
            }
            final courses = snapshot.data ?? const <Course>[];
            if (courses.isEmpty) {
              return InputDecorator(
                decoration: const InputDecoration(labelText: '所属学科（任意）'),
                child: Text(
                  '学科が登録されていません',
                  style: TextStyle(color: theme.hintColor),
                ),
              );
            }
            final byId = {for (final c in courses) c.id: c};
            final names = [
              for (final id in widget.selected)
                if (byId[id] != null) byId[id]!.name,
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  key: kStudentCourseFieldKey,
                  borderRadius: BorderRadius.circular(10),
                  onTap: widget.enabled ? () => _open(courses) : null,
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '所属学科（任意・複数選択可）',
                      suffixIcon: Icon(Icons.arrow_drop_down),
                    ),
                    child: Text(
                      names.isEmpty ? '選択してください' : '${names.length}件選択中',
                      style: names.isEmpty
                          ? TextStyle(color: theme.hintColor)
                          : null,
                    ),
                  ),
                ),
                if (widget.selected.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < widget.selected.length; i++)
                        Chip(
                          key: studentCourseChipKey(widget.selected[i]),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 220),
                            child: Text(
                              '${i + 1}. ${byId[widget.selected[i]]?.name ?? widget.selected[i]}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onDeleted: widget.enabled
                              ? () => _remove(widget.selected[i])
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '1番が主となる学科です',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 学科を検索して、チェックで選ぶダイアログ。チェックした順に並び、「完了」で選んだ順の ID を返す
class _CoursePickerDialog extends StatefulWidget {
  const _CoursePickerDialog({required this.courses, required this.initial});

  final List<Course> courses;
  final List<String> initial;

  @override
  State<_CoursePickerDialog> createState() => _CoursePickerDialogState();
}

class _CoursePickerDialogState extends State<_CoursePickerDialog> {
  late final List<String> _selected = [...widget.initial];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim();
    final visible = [
      for (final c in widget.courses)
        if (query.isEmpty || c.name.contains(query) || c.id.contains(query)) c,
    ];
    return ResponsiveMonoDialog(
      title: const Text('所属学科を選択'),
      desktopWidth: 420,
      desktopMaxHeight: 380,
      body: Column(
        children: [
          TextField(
            key: kStudentCourseSearchKey,
            onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(
              hintText: '学科名で検索',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: visible.isEmpty
                ? const Center(child: Text('該当する学科がありません'))
                : ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      for (final course in visible)
                        CheckboxListTile(
                          key: studentCourseOptionKey(course.id),
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: Text(course.name),
                          value: _selected.contains(course.id),
                          onChanged: (checked) => setState(() {
                            if (checked == true) {
                              if (!_selected.contains(course.id)) {
                                _selected.add(course.id);
                              }
                            } else {
                              _selected.remove(course.id);
                            }
                          }),
                        ),
                    ],
                  ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: kStudentCourseDoneKey,
          style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
          onPressed: () => Navigator.pop(context, _selected),
          child: Text(_selected.isEmpty ? '完了' : '完了（${_selected.length}件）'),
        ),
      ],
    );
  }
}
