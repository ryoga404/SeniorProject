import 'package:flutter/material.dart';

import 'subject.dart';
import 'subject_repository.dart';

/// 授業科目の作成・編集フォーム。
///
/// [initial] を渡すと編集モード（科目IDは変更不可）、省略すると新規作成モード。
/// 保存に成功すると `true` を返して閉じる。
class SubjectFormScreen extends StatefulWidget {
  const SubjectFormScreen({
    super.key,
    required this.repository,
    this.initial,
  });

  final SubjectRepository repository;
  final Subject? initial;

  @override
  State<SubjectFormScreen> createState() => _SubjectFormScreenState();
}

class _SubjectFormScreenState extends State<SubjectFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _idController;
  late final TextEditingController _nameController;
  late final TextEditingController _departmentController;
  late Term _term;
  late int _grade;

  bool _saving = false;
  String? _idError;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _idController = TextEditingController(text: initial?.id ?? '');
    _nameController = TextEditingController(text: initial?.name ?? '');
    _departmentController =
        TextEditingController(text: initial?.department ?? '');
    _term = initial?.term ?? Term.firstHalf;
    _grade = initial?.grade ?? 1;
  }

  @override
  void dispose() {
    _idController.dispose();
    _nameController.dispose();
    _departmentController.dispose();
    super.dispose();
  }

  String? _required(String? value, String label) {
    if (value == null || value.trim().isEmpty) return '$labelを入力してください';
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final subject = Subject(
      id: _idController.text.trim(),
      name: _nameController.text.trim(),
      term: _term,
      grade: _grade,
      department: _departmentController.text.trim(),
    );

    setState(() {
      _saving = true;
      _idError = null;
    });

    try {
      if (_isEdit) {
        await widget.repository.update(subject);
      } else {
        await widget.repository.create(subject);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DuplicateSubjectException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _idError = e.message;
      });
      _formKey.currentState?.validate();
    } on SubjectRepositoryException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? '授業科目の編集' : '授業科目の作成')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextFormField(
                controller: _idController,
                enabled: !_isEdit,
                decoration: InputDecoration(
                  labelText: '科目ID',
                  helperText: _isEdit ? '科目IDは変更できません' : null,
                  border: const OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                onChanged: (_) {
                  if (_idError != null) setState(() => _idError = null);
                },
                validator: (v) => _idError ?? _required(v, '科目ID'),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: '科目名',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
                validator: (v) => _required(v, '科目名'),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _departmentController,
                decoration: const InputDecoration(
                  labelText: '学科名',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.done,
                validator: (v) => _required(v, '学科名'),
              ),
              const SizedBox(height: 24),
              Text('学期', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<Term>(
                segments: [
                  for (final term in Term.values)
                    ButtonSegment<Term>(value: term, label: Text(term.label)),
                ],
                selected: {_term},
                onSelectionChanged: (selection) =>
                    setState(() => _term = selection.first),
              ),
              const SizedBox(height: 24),
              Text('学年', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: [
                  for (var g = 1; g <= kMaxGrade; g++)
                    ButtonSegment<int>(value: g, label: Text('$g年')),
                ],
                selected: {_grade},
                onSelectionChanged: (selection) =>
                    setState(() => _grade = selection.first),
              ),
              const SizedBox(height: 32),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_isEdit ? '更新する' : '登録する'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
