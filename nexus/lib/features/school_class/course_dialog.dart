import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../shell/mono_list_widgets.dart';
import 'class_repository.dart';
import 'course.dart';

/// 学科を追加・編集するダイアログ。成功すると、その [Course] を返して閉じる。
/// キャンセルしたときは null。
///
/// [initial] を渡すと編集になり、学科IDは変えられず、学科名と修業年限だけ変更できる。
Future<Course?> showCourseDialog(
  BuildContext context, {
  required ClassRepository repository,
  Course? initial,
}) {
  return showMonoDialog<Course>(
    context: context,
    builder: (context) => _CourseDialog(repository: repository, initial: initial),
  );
}

class _CourseDialog extends StatefulWidget {
  const _CourseDialog({required this.repository, this.initial});

  final ClassRepository repository;
  final Course? initial;

  @override
  State<_CourseDialog> createState() => _CourseDialogState();
}

class _CourseDialogState extends State<_CourseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _idController = TextEditingController();
  final _nameController = TextEditingController();
  final _yearsController = TextEditingController();

  bool _saving = false;
  String? _idError;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _idController.text = initial.id;
      _nameController.text = initial.name;
      _yearsController.text = '${initial.years}';
    }
  }

  @override
  void dispose() {
    _idController.dispose();
    _nameController.dispose();
    _yearsController.dispose();
    super.dispose();
  }

  String? _required(String? value, String label) {
    if (value == null || value.trim().isEmpty) return '$labelを入力してください';
    return null;
  }

  String? _validateYears(String? value) {
    final years = int.tryParse((value ?? '').trim());
    if (years == null || years < 1 || years > kMaxCourseYears) {
      return '修業年限は1〜$kMaxCourseYears年で入力してください';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final course = Course(
      id: _idController.text.trim(),
      name: _nameController.text.trim(),
      years: int.parse(_yearsController.text.trim()),
    );

    setState(() {
      _saving = true;
      _idError = null;
    });

    try {
      if (_isEdit) {
        await widget.repository.updateCourse(course);
      } else {
        await widget.repository.addCourse(course);
      }
      if (!mounted) return;
      Navigator.of(context).pop(course);
    } on DuplicateCourseException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _idError = e.message;
      });
      _formKey.currentState?.validate();
    } on ClassRepositoryException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = e.message;
      });
    }
  }

  String? _submitError;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEdit ? '学科の編集' : '学科の追加'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('course_id'),
                  controller: _idController,
                  enabled: !_isEdit,
                  decoration: const InputDecoration(
                    labelText: '学科ID',
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  onChanged: (_) {
                    if (_idError != null || _submitError != null) {
                      setState(() {
                        _idError = null;
                        _submitError = null;
                      });
                    }
                  },
                  validator: (v) => _idError ?? _required(v, '学科ID'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('course_name'),
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: '学科名',
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  validator: (v) => _required(v, '学科名'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('course_years'),
                  controller: _yearsController,
                  decoration: const InputDecoration(
                    labelText: '修業年限（年）',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _saving ? null : _save(),
                  validator: _validateYears,
                ),
                if (_submitError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _submitError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_isEdit ? '保存する' : '追加する'),
        ),
      ],
    );
  }
}
