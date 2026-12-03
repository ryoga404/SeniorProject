import 'package:flutter/material.dart';

import '../school_class/class_repository.dart';
import '../school_class/course.dart';

/// 画面をテストで探すためのキー
const Key kStudentCoursePickerKey = ValueKey('student_course_picker');

Key studentCourseChipKey(String courseId) =>
    ValueKey('student_course_chip_$courseId');

/// 学生の所属学科を選ぶ部品（複数選択できる）。
///
/// 登録されている学科をチップで並べ、押すたびに選択・解除する。選んだ順に並んだ ID が
/// [onChanged] で返り、先頭が「主となる学科」になる（サーバーでも登録順で保存する）。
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

  void _toggle(String courseId) {
    final next = [...widget.selected];
    if (!next.remove(courseId)) next.add(courseId);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: kStudentCoursePickerKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('所属学科（任意・複数選択可）', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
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
              return Text(
                '学科が登録されていません',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              );
            }
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final course in courses)
                  FilterChip(
                    key: studentCourseChipKey(course.id),
                    label: Text(_label(course)),
                    selected: widget.selected.contains(course.id),
                    onSelected: widget.enabled
                        ? (_) => _toggle(course.id)
                        : null,
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 4),
        Text(
          '選んだ順に登録され、最初に選んだ学科が主となる学科です',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// 選択中のチップには、選んだ順の番号を付ける（1番が主となる学科）
  String _label(Course course) {
    final index = widget.selected.indexOf(course.id);
    return index < 0 ? course.name : '${index + 1}. ${course.name}';
  }
}
