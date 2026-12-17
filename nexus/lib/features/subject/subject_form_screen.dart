import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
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
    this.loadDepartments,
    this.loadTeachers,
  });

  final SubjectRepository repository;
  final Subject? initial;

  /// 担当教員に選べるユーザー（教員だけを使う）を返す。渡すと、担当教員を最大
  /// [kMaxSubjectTeachers] 人まで選べる。省略すると担当教員の欄は出さない
  final Future<List<AppUser>> Function()? loadTeachers;

  /// 登録されている学科名を返す。渡すと、学科名は「存在する学科＋共通」から選ぶ。
  /// 省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  @override
  State<SubjectFormScreen> createState() => _SubjectFormScreenState();
}

class _SubjectFormScreenState extends State<SubjectFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _idController;
  late final TextEditingController _nameController;
  late final TextEditingController _departmentController;
  late final TextEditingController _absenceLimitController;
  late final TextEditingController _creditsController;
  late Term _term;
  late int _grade;

  /// 学科名の選択肢（存在する学科＋共通）。読み込み中・自由入力のときは null
  List<String>? _departmentOptions;
  String? _department;

  /// 選べる教員（教員番号のある教員）。読み込み前・欄を出さないときは null
  List<AppUser>? _teachers;

  /// 担当教員の選択（教員番号。未選択は null）。[kMaxSubjectTeachers] 枠
  late List<String?> _teacherSlots;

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
    _absenceLimitController = TextEditingController(
      text: initial?.absenceLimit?.toString() ?? '',
    );
    _creditsController = TextEditingController(
      text: initial?.credits?.toString() ?? '',
    );
    // 新規は設定した学期の1番目。編集では今の学期
    _term = initial?.term ?? Term.values.first;
    _grade = initial?.grade ?? 1;
    _department = initial?.department;
    _teacherSlots = [
      for (var i = 0; i < kMaxSubjectTeachers; i++)
        i < (initial?.teacherNumbers.length ?? 0)
            ? initial!.teacherNumbers[i]
            : null,
    ];
    _loadDepartmentOptions();
    _loadTeacherOptions();
  }

  Future<void> _loadTeacherOptions() async {
    final loader = widget.loadTeachers;
    if (loader == null) return;
    List<AppUser> users;
    try {
      users = await loader();
    } catch (_) {
      users = const [];
    }
    if (!mounted) return;
    setState(() {
      _teachers = [
        for (final u in users)
          if (u.role.isTeacher && (u.number ?? '').isNotEmpty) u,
      ];
    });
  }

  /// 担当教員の選択肢（教員番号）。[slot] 以外の枠で選んだ教員は除く（重複させない）。
  /// 退職などで一覧に無い教員が選ばれているときも、その番号のまま選べるようにする
  List<DropdownMenuItem<String>> _teacherItems(int slot) {
    final teachers = _teachers ?? const <AppUser>[];
    final taken = {
      for (var i = 0; i < _teacherSlots.length; i++)
        if (i != slot && _teacherSlots[i] != null) _teacherSlots[i]!,
    };
    final current = _teacherSlots[slot];
    return [
      for (final t in teachers)
        if (!taken.contains(t.number))
          DropdownMenuItem(
            value: t.number!,
            child: Text('${t.displayName}（${t.number}）'),
          ),
      if (current != null && !teachers.any((t) => t.number == current))
        DropdownMenuItem(value: current, child: Text(current)),
    ];
  }

  Future<void> _loadDepartmentOptions() async {
    final loader = widget.loadDepartments;
    if (loader == null) return;
    List<String> names;
    try {
      names = await loader();
    } catch (_) {
      names = const [];
    }
    if (!mounted) return;
    final options = <String>[
      for (final name in names)
        if (name != kCommonDepartment) name,
      kCommonDepartment,
    ];
    // 編集中の科目の学科が、削除された学科などで選択肢に無いときも、そのまま選べるようにする
    final current = _department;
    if (current != null && current.isNotEmpty && !options.contains(current)) {
      options.insert(0, current);
    }
    setState(() => _departmentOptions = options);
  }

  @override
  void dispose() {
    _idController.dispose();
    _nameController.dispose();
    _departmentController.dispose();
    _absenceLimitController.dispose();
    _creditsController.dispose();
    super.dispose();
  }

  /// 学期の選択肢。設定から外れた学期を持つ既存の科目も、その学期のまま保存できるように加える
  List<Term> _termChoices() {
    final terms = Term.values;
    return terms.contains(_term) ? terms : [...terms, _term];
  }

  /// 学年の選択肢の最大。設定した学年の数より大きい学年を持つ既存の科目も、そのまま選べる
  int _maxGradeChoice() =>
      _grade > subjectGradeCount ? _grade : subjectGradeCount;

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
      department: _departmentOptions != null
          ? (_department ?? '')
          : _departmentController.text.trim(),
      // 空欄なら「評価不可にはしない」
      absenceLimit: int.tryParse(_absenceLimitController.text.trim()),
      // 空欄なら単位は未登録（成績表には「-」と出る）
      credits: int.tryParse(_creditsController.text.trim()),
      // 担当教員の欄を出していないときは、編集前の担当をそのまま残す
      teacherNumbers: widget.loadTeachers == null
          ? (widget.initial?.teacherNumbers ?? const [])
          : [
              for (final number in _teacherSlots)
                if (number != null) number,
            ],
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
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
              if (widget.loadDepartments != null)
                DropdownButtonFormField<String>(
                  key: const ValueKey('subject_department'),
                  value: _departmentOptions?.contains(_department) == true
                      ? _department
                      : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: '学科名',
                    helperText: '登録されている学科か「$kCommonDepartment」から選びます',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    for (final name in _departmentOptions ?? const <String>[])
                      DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => setState(() => _department = value),
                  validator: (v) => _required(v, '学科名'),
                )
              else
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
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final term in _termChoices())
                    Builder(
                      builder: (context) {
                        final p = MonoPalette.of(context);
                        return ChoiceChip(
                          label: Text(term.label),
                          selected: _term == term,
                          showCheckmark: false,
                          selectedColor: p.ink,
                          backgroundColor: p.soft,
                          side: BorderSide(
                            color: _term == term ? p.ink : p.line,
                          ),
                          labelStyle: TextStyle(
                            color: _term == term ? p.onInk : p.ink,
                            fontWeight: _term == term ? FontWeight.w600 : null,
                          ),
                          onSelected: (_) => setState(() => _term = term),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text('学年', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in [
                    kCommonGrade,
                    for (var i = 1; i <= _maxGradeChoice(); i++) i,
                  ])
                    Builder(
                      builder: (context) {
                        final p = MonoPalette.of(context);
                        return ChoiceChip(
                          label: Text(subjectGradeLabel(g)),
                          selected: _grade == g,
                          showCheckmark: false,
                          selectedColor: p.ink,
                          backgroundColor: p.soft,
                          side: BorderSide(
                            color: _grade == g ? p.ink : p.line,
                          ),
                          labelStyle: TextStyle(
                            color: _grade == g ? p.onInk : p.ink,
                            fontWeight: _grade == g ? FontWeight.w600 : null,
                          ),
                          onSelected: (_) => setState(() => _grade = g),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 24),
              TextFormField(
                key: const ValueKey('subject_absence_limit'),
                controller: _absenceLimitController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                ],
                decoration: const InputDecoration(
                  labelText: '評価不可になる欠席日数（任意）',
                  helperText: '欠席がこの日数に達した学生は、この科目の評価を不可にします。'
                      '空欄なら評価不可にはしません。公欠は欠席に数えません',
                  helperMaxLines: 3,
                  suffixText: '日',
                  border: OutlineInputBorder(),
                ),
                validator: (v) {
                  final text = (v ?? '').trim();
                  if (text.isEmpty) return null;
                  final n = int.tryParse(text);
                  if (n == null || n < 1 || n > kMaxSubjectAbsenceLimit) {
                    return '1〜$kMaxSubjectAbsenceLimitの整数で入力してください';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 24),
              TextFormField(
                key: const ValueKey('subject_credits'),
                controller: _creditsController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                ],
                decoration: const InputDecoration(
                  labelText: '単位数（任意）',
                  helperText: '成績表に出す単位数です。空欄なら成績表には「-」と出ます',
                  helperMaxLines: 2,
                  suffixText: '単位',
                  border: OutlineInputBorder(),
                ),
                validator: (v) {
                  final text = (v ?? '').trim();
                  if (text.isEmpty) return null;
                  final n = int.tryParse(text);
                  if (n == null || n < 1 || n > kMaxSubjectCredits) {
                    return '1〜$kMaxSubjectCreditsの整数で入力してください';
                  }
                  return null;
                },
              ),
              if (widget.loadTeachers != null) ...[
                const SizedBox(height: 24),
                Text(
                  '担当教員（最大$kMaxSubjectTeachers人）',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < kMaxSubjectTeachers; i++) ...[
                  DropdownButtonFormField<String>(
                    // 「選択を外す」で表示も戻るよう、選択が変わったら作り直す
                    key: ValueKey('subject_teacher_${i + 1}_${_teacherSlots[i]}'),
                    value: _teacherSlots[i],
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: '担当教員${i + 1}',
                      border: const OutlineInputBorder(),
                    ),
                    items: _teacherItems(i),
                    onChanged: (value) =>
                        setState(() => _teacherSlots[i] = value),
                  ),
                  if (_teacherSlots[i] != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            setState(() => _teacherSlots[i] = null),
                        child: const Text('選択を外す'),
                      ),
                    ),
                  const SizedBox(height: 12),
                ],
              ],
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
