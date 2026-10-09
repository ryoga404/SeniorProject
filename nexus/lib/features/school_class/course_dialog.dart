import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'class_repository.dart';
import 'course.dart';

/// 学科を追加するダイアログ。追加に成功すると、その [Course] を返して閉じる。
/// キャンセルしたときは null。
Future<Course?> showCourseDialog(
  BuildContext context, {
  required ClassRepository repository,
}) {
  return showDialog<Course>(
    context: context,
    builder: (context) => _CourseDialog(repository: repository),
  );
}

class _CourseDialog extends StatefulWidget {
  const _CourseDialog({required this.repository});

  final ClassRepository repository;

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
      await widget.repository.addCourse(course);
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
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('学科の追加'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('course_id'),
                controller: _idController,
                decoration: const InputDecoration(
                  labelText: '学科ID',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
                onChanged: (_) {
                  if (_idError != null) setState(() => _idError = null);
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
                validator: _validateYears,
              ),
            ],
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
          child: const Text('追加する'),
        ),
      ],
    );
  }
}
