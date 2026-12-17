import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../shell/mono_list_widgets.dart';
import 'class_repository.dart';
import 'course.dart';
import 'school_class.dart';

/// クラスの作成・編集フォーム。
///
/// 入力項目は クラスID・年度・学科・学年・クラス名。
/// 学科は、登録済みの学科と「学科混合」のプルダウンから選ぶ（その場での追加はできない）。
/// 学年は選んだ学科の修業年限までしか選べない。
///
/// [initial] を渡すと編集になり、クラスID・年度・学科は変えられず、名前と学年だけ変更できる。
/// 編集では [createdBy]（操作するユーザーID）と [creatorRole]（その役割）を、編集権限の判定に使う。
/// 保存に成功すると `true` を返して閉じる。
class ClassFormScreen extends StatefulWidget {
  const ClassFormScreen({
    super.key,
    required this.repository,
    this.createdBy,
    this.creatorRole,
    this.initial,
  });

  final ClassRepository repository;
  final String? createdBy;
  final UserRole? creatorRole;

  /// 編集するクラス。null なら新規作成
  final SchoolClass? initial;

  @override
  State<ClassFormScreen> createState() => _ClassFormScreenState();
}

class _ClassFormScreenState extends State<ClassFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _idController = TextEditingController();
  final _yearController =
      TextEditingController(text: '${currentSchoolYear()}');
  final _nameController = TextEditingController();

  List<Course> _courses = const [];
  bool _loading = true;
  String? _courseId;
  int _grade = 1;

  /// 「学科混合」のときだけ使う、複数選択した学年
  Set<int> _mixedGrades = {1};

  bool get _isMixed => _courseId == kMixedCourseId;

  /// 学科を追加した直後など、プログラム側で選択を変えたときにドロップダウンを作り直す番号
  int _courseFieldVersion = 0;

  bool _saving = false;
  String? _idError;
  String? _nameError;

  /// プルダウンに出す学科。登録済みの学科に、「学科混合」（まだ登録されていなければ仮のもの）を加える。
  /// 「学科混合」の修業年限は、登録済みの学科の最大（最低4年）
  List<Course> get _courseOptions {
    if (_courses.any((c) => c.id == kMixedCourseId)) return _courses;
    final years = _courses.fold<int>(4, (m, c) => c.years > m ? c.years : m);
    return [
      ..._courses,
      Course(id: kMixedCourseId, name: kMixedCourseName, years: years),
    ];
  }

  Course? get _course =>
      _courseOptions.where((c) => c.id == _courseId).firstOrNull;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _idController.text = initial.id;
      _yearController.text = '${initial.year}';
      _nameController.text = initial.name;
      _courseId = initial.courseId;
      _grade = initial.grade;
      _mixedGrades = initial.grades.toSet();
    }
    _loadCourses();
  }

  @override
  void dispose() {
    _idController.dispose();
    _yearController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// [select] を渡すと、読み込み後にその学科を選ぶ
  Future<void> _loadCourses({String? select}) async {
    final courses = await widget.repository.courses();
    if (!mounted) return;
    setState(() {
      _courses = courses;
      _loading = false;
      if (select != null) {
        _courseId = select;
        _courseFieldVersion++;
      }
      _grade = _gradeWithinCourse(_grade);
    });
  }

  /// 選んでいる学科の修業年限を超えないように学年を直す
  int _gradeWithinCourse(int grade) {
    final years = _course?.years;
    if (years == null) return grade;
    return grade > years ? years : grade;
  }

  String? _required(String? value, String label) {
    if (value == null || value.trim().isEmpty) return '$labelを入力してください';
    return null;
  }

  String? _validateYear(String? value) {
    final year = int.tryParse((value ?? '').trim());
    if (year == null || year < kMinSchoolYear || year > kMaxSchoolYear) {
      return '年度は$kMinSchoolYear〜$kMaxSchoolYearの西暦で入力してください';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final course = _course;
    if (course == null) return;

    final schoolClass = SchoolClass(
      id: _idController.text.trim(),
      year: int.parse(_yearController.text.trim()),
      courseId: course.id,
      // 学科混合は複数の学年を選べる。いちばん小さい学年を代表にして、残りを追加の学年にする
      grade: _isMixed ? _mixedGrades.reduce((a, b) => a < b ? a : b) : _grade,
      extraGrades: _isMixed
          ? (_mixedGrades.toList()..sort()).skip(1).toList()
          : const [],
      name: _nameController.text.trim(),
    );

    setState(() {
      _saving = true;
      _idError = null;
      _nameError = null;
    });

    try {
      // 「学科混合」を初めて選んだときは、学科として登録してから使う
      if (!_isEdit &&
          course.id == kMixedCourseId &&
          !_courses.any((c) => c.id == kMixedCourseId)) {
        try {
          await widget.repository.addCourse(course);
        } on DuplicateCourseException {
          // すでにある（別の画面で登録された）ならそのまま使う
        }
      }
      if (_isEdit) {
        await widget.repository.update(
          schoolClass,
          actorId: widget.createdBy,
          actorRole: widget.creatorRole,
        );
      } else {
        await widget.repository.create(
          schoolClass,
          createdBy: widget.createdBy,
          creatorRole: widget.creatorRole,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DuplicateClassException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _idError = e.message;
      });
      _formKey.currentState?.validate();
    } on DuplicateClassNameException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _nameError = e.message;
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
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Scaffold(
        appBar: AppBar(title: Text(_isEdit ? 'クラスの編集' : 'クラスの作成')),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: _buildForm(),
                  ),
                ),
        ),
      ),
    );
  }

  /// 枠の中に項目をまとめる区切り（ユーザー作成画面と同じ見た目）
  Widget _section(String title, List<Widget> children) {
    final p = MonoPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: p.ink,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            children[i],
          ],
        ],
      ),
    );
  }

  Widget _buildForm() {
    final p = MonoPalette.of(context);
    final muted = TextStyle(fontSize: 12, color: p.grey);
    final stackIdYear = MediaQuery.sizeOf(context).width < 440;
    final idField = TextFormField(
      key: const ValueKey('class_id'),
      controller: _idController,
      enabled: !_isEdit,
      decoration: const InputDecoration(labelText: 'クラスID'),
      textInputAction: TextInputAction.next,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      onChanged: (_) {
        if (_idError != null) setState(() => _idError = null);
      },
      validator: (v) => _idError ?? _required(v, 'クラスID'),
    );
    final yearField = TextFormField(
      key: const ValueKey('class_year'),
      controller: _yearController,
      enabled: !_isEdit,
      decoration: const InputDecoration(labelText: '年度（西暦）'),
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      textInputAction: TextInputAction.next,
      validator: _validateYear,
    );

    return Form(
      key: _formKey,
      // 項目が少ないので、確実に全部構築されるよう Column をスクロールさせる
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _section('クラス情報', [
              if (stackIdYear) ...[
                idField,
                yearField,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: idField),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: yearField),
                  ],
                ),
              TextFormField(
                key: const ValueKey('class_name'),
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'クラス名'),
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
                validator: (v) => _nameError ?? _required(v, 'クラス名'),
              ),
              if (_isEdit)
                Text('クラスID・年度・学科は作成後に変更できません', style: muted),
            ]),
            _section('学科・学年', [
              _buildCourseField(muted),
              _buildGradeField(muted),
            ]),
            const SizedBox(height: 4),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_isEdit ? '保存する' : '登録する'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCourseField(TextStyle muted) {
    final p = MonoPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('class_course_$_courseFieldVersion'),
          initialValue: _courseId,
          isExpanded: true,
          dropdownColor: p.isDark ? p.elevated : p.surface,
          borderRadius: BorderRadius.circular(10),
          focusColor: Colors.transparent,
          icon: Icon(Icons.expand_more, color: p.grey),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: p.ink,
          ),
          decoration: const InputDecoration(labelText: '学科'),
          items: [
            for (final course in _courseOptions)
              DropdownMenuItem<String>(
                value: course.id,
                child: Text(
                  '${course.name}（${course.id}）',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _isEdit
              ? null
              : (value) => setState(() {
                    _courseId = value;
                    _grade = _gradeWithinCourse(_grade);
                  }),
          validator: (value) => value == null ? '学科を選んでください' : null,
        ),
        if (_courses.where((c) => c.id != kMixedCourseId).isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'まだ学科がありません。学科機能で学科を登録してください（「学科混合」は選べます）',
              style: muted,
            ),
          ),
      ],
    );
  }

  Widget _buildGradeField(TextStyle muted) {
    final p = MonoPalette.of(context);
    final course = _course;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('学年', style: TextStyle(fontSize: 12, color: p.grey)),
        const SizedBox(height: 6),
        if (course == null)
          Text('学科を選ぶと学年を選べます', style: muted)
        else if (_isMixed)
          // 学科混合だけは、学年を複数選べる（少なくとも1つは選んだままにする）
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var g = 1; g <= course.years; g++)
                Builder(
                  builder: (context) {
                    final selected = _mixedGrades.contains(g);
                    return FilterChip(
                      label: Text('$g年'),
                      selected: selected,
                      showCheckmark: false,
                      selectedColor: p.ink,
                      backgroundColor: p.soft,
                      side: BorderSide(color: selected ? p.ink : p.line),
                      labelStyle: TextStyle(
                        color: selected ? p.onInk : p.ink,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                      onSelected: (value) {
                        setState(() {
                          final next = {
                            for (final x in _mixedGrades)
                              if (x <= course.years) x,
                          };
                          if (value) {
                            next.add(g);
                          } else if (next.length > 1) {
                            next.remove(g);
                          }
                          _mixedGrades = next;
                        });
                      },
                    );
                  },
                ),
            ],
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var g = 1; g <= course.years; g++)
                ChoiceChip(
                  label: Text('$g年'),
                  selected: _grade == g,
                  showCheckmark: false,
                  selectedColor: p.ink,
                  backgroundColor: p.soft,
                  side: BorderSide(color: _grade == g ? p.ink : p.line),
                  labelStyle: TextStyle(
                    color: _grade == g ? p.onInk : p.ink,
                    fontWeight: _grade == g ? FontWeight.w600 : null,
                  ),
                  onSelected: (_) => setState(() => _grade = g),
                ),
            ],
          ),
      ],
    );
  }
}
