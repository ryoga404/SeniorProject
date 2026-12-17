import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'class_form_screen.dart';
import 'class_repository.dart';
import 'course.dart';
import 'school_class.dart';

/// テスト用のキー
const Key kClassCreateButtonKey = ValueKey('class_create_button');
const Key kClassFilterButtonKey = ValueKey('class_filter_button');
Key classTileKey(String classId) => ValueKey('class_tile_$classId');

/// クラスの一覧画面。年度・学科・学年の抽出（ポップアップ）と、作成画面への入口を持つ。
///
/// [roomBuilder] を渡すと、クラスをタップしてそのクラスのクラスルームを開ける。
class ClassListScreen extends StatefulWidget {
  const ClassListScreen({
    super.key,
    required this.repository,
    this.roomBuilder,
    this.searchOverride,
    this.canCreate = true,
    this.showFilters = true,
    this.createdBy,
    this.creatorRole,
  });

  final ClassRepository repository;
  final Future<List<SchoolClass>> Function(ClassQuery query)? searchOverride;
  final bool canCreate;

  /// 抽出（年度・学科・学年）のボタンを出すか。学生には出さない
  final bool showFilters;
  final String? createdBy;
  final UserRole? creatorRole;

  /// クラスのクラスルーム画面を作る。省略するとタップしても何も開かない。
  /// 第3引数は学科名（分からなければ null）
  final Widget Function(BuildContext context, SchoolClass schoolClass,
      String? courseName)? roomBuilder;

  @override
  State<ClassListScreen> createState() => _ClassListScreenState();
}

class _ClassListScreenState extends State<ClassListScreen> {
  ClassQuery _query = const ClassQuery();
  List<SchoolClass> _classes = const [];
  List<Course> _courses = const [];
  List<int> _years = const [];
  bool _loading = true;

  /// 連続操作時に古い結果で上書きしないための通し番号
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final requestId = ++_requestId;

    final courses = await widget.repository.courses();
    final years = await widget.repository.years();
    var query = _query;
    // 絞り込み中の年度・学科が無くなっていたら解除する
    if (query.year != null && !years.contains(query.year)) {
      query = query.withYear(null);
    }
    if (query.courseId != null && !courses.any((c) => c.id == query.courseId)) {
      query = query.withCourseId(null);
    }
    final classes = widget.searchOverride == null
        ? await widget.repository.search(query)
        : await widget.searchOverride!(query);

    if (!mounted || requestId != _requestId) return;
    setState(() {
      _query = query;
      _courses = courses;
      _years = years;
      _classes = classes;
      _loading = false;
    });
  }

  void _updateQuery(ClassQuery query) {
    setState(() => _query = query);
    _reload();
  }

  Future<void> _create() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ClassFormScreen(
          repository: widget.repository,
          createdBy: widget.createdBy,
          creatorRole: widget.creatorRole,
        ),
      ),
    );
    if (!mounted) return;
    _reload();
  }

  /// 抽出できる条件があるか（年度か学科が1つも無ければ、ボタンを出さない）
  bool get _canFilter =>
      widget.showFilters && (_years.isNotEmpty || _courses.isNotEmpty);

  int get _filterCount =>
      (_query.year != null ? 1 : 0) +
      (_query.courseId != null ? 1 : 0) +
      (_query.grade != null ? 1 : 0);

  /// 抽出のポップアップを開き、適用された条件で一覧を絞り込む
  Future<void> _openFilter() async {
    final result = await showMonoDialog<ClassQuery>(
      context: context,
      builder: (context) => _ClassFilterDialog(
        years: _years,
        courses: _courses,
        initial: _query,
      ),
    );
    if (result == null || !mounted) return;
    _updateQuery(result);
  }

  @override
  Widget build(BuildContext context) {
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final compact = isCompactViewport(context);
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final p = MonoPalette.of(context);
          return Scaffold(
            backgroundColor: p.bg,
            appBar: shellEmbedded ? null : AppBar(title: const Text('クラス')),
            body: SafeArea(
              top: false,
              child: Padding(
                padding: compact
                    ? const EdgeInsets.fromLTRB(8, 8, 8, 8)
                    : const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: MonoPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildToolbar(),
                      if (widget.showFilters && _filterCount > 0)
                        _buildActiveFilters(),
                      const Divider(height: 1),
                      Expanded(child: _buildList()),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildToolbar() {
    final p = MonoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      // 狭い画面では、ボタンを次の行に折り返す
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'クラス一覧',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: p.ink,
                ),
              ),
              const SizedBox(width: 10),
              if (!_loading)
                Text(
                  '${_classes.length}件',
                  style: TextStyle(fontSize: 13, color: p.grey),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_canFilter)
                OutlinedButton.icon(
                  key: kClassFilterButtonKey,
                  style: kMonoCompactOutlined,
                  onPressed: _openFilter,
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(
                    _filterCount > 0 ? '抽出（$_filterCount）' : '抽出',
                  ),
                ),
              if (widget.canCreate)
                FilledButton.icon(
                  key: kClassCreateButtonKey,
                  style: kMonoCompactFilled,
                  onPressed: _create,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('クラスを作成'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 抽出中の条件。×で1つずつ外せる
  Widget _buildActiveFilters() {
    final p = MonoPalette.of(context);
    Widget chip(String label, VoidCallback onDeleted) => InputChip(
          label: Text(label),
          onDeleted: onDeleted,
          visualDensity: VisualDensity.compact,
          backgroundColor: p.soft,
          side: BorderSide(color: p.line),
          labelStyle: TextStyle(fontSize: 12, color: p.ink),
          deleteIconColor: p.grey,
        );

    final courseNames = {for (final c in _courses) c.id: c.name};
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_query.year != null)
            chip('年度: ${_query.year}年度',
                () => _updateQuery(_query.withYear(null))),
          if (_query.courseId != null)
            chip('学科: ${courseNames[_query.courseId] ?? _query.courseId}',
                () => _updateQuery(_query.withCourseId(null))),
          if (_query.grade != null)
            chip('学年: ${_query.grade}年',
                () => _updateQuery(_query.withGrade(null))),
          TextButton(
            onPressed: () => _updateQuery(const ClassQuery()),
            style: TextButton.styleFrom(
              foregroundColor: p.grey,
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('解除'),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_classes.isEmpty) {
      final filtered = _query.year != null ||
          _query.courseId != null ||
          _query.grade != null;
      return MonoMessage(filtered ? '該当するクラスがありません' : 'クラスがありません');
    }

    final p = MonoPalette.of(context);
    final courseNames = {for (final c in _courses) c.id: c.name};
    return ListView.separated(
      itemCount: _classes.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final schoolClass = _classes[index];
        final courseName =
            courseNames[schoolClass.courseId] ?? schoolClass.courseId;
        final roomBuilder = widget.roomBuilder;
        return ListTile(
          key: classTileKey(schoolClass.id),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          title: Text(
            schoolClass.name,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          subtitle: Text(
            '${schoolClass.year}年度 ・ $courseName ・ ${schoolClass.gradesLabel}',
            style: TextStyle(fontSize: 12, color: p.grey),
          ),
          trailing: roomBuilder == null
              ? null
              : Icon(Icons.chevron_right, color: p.grey),
          onTap: roomBuilder == null
              ? null
              : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (context) =>
                          roomBuilder(context, schoolClass, courseName),
                    ),
                  ),
        );
      },
    );
  }
}

/// 抽出のポップアップ。年度・学科・学年を選んで「適用」で一覧に反映する
class _ClassFilterDialog extends StatefulWidget {
  const _ClassFilterDialog({
    required this.years,
    required this.courses,
    required this.initial,
  });

  final List<int> years;
  final List<Course> courses;
  final ClassQuery initial;

  @override
  State<_ClassFilterDialog> createState() => _ClassFilterDialogState();
}

class _ClassFilterDialogState extends State<_ClassFilterDialog> {
  late int? _year = widget.initial.year;
  late String? _courseId = widget.initial.courseId;
  late int? _grade = widget.initial.grade;

  Widget _choice({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = MonoPalette.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
      backgroundColor: p.soft,
      selectedColor: p.ink,
      side: BorderSide(color: selected ? p.ink : p.line),
      labelStyle: TextStyle(
        fontSize: 13,
        color: selected ? p.onInk : p.ink,
      ),
    );
  }

  Widget _section(String title, List<Widget> chips) {
    final p = MonoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: p.grey,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final courses = widget.courses;
    final maxGrade = courses.fold<int>(0, (m, c) => math.max(m, c.years));
    return AlertDialog(
      title: const Text('抽出'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.years.isNotEmpty)
                _section('年度', [
                  _choice(
                    label: 'すべて',
                    selected: _year == null,
                    onTap: () => setState(() => _year = null),
                  ),
                  for (final year in widget.years)
                    _choice(
                      label: '$year年度',
                      selected: _year == year,
                      onTap: () => setState(() => _year = year),
                    ),
                ]),
              if (maxGrade > 0)
                _section('学年', [
                  _choice(
                    label: 'すべて',
                    selected: _grade == null,
                    onTap: () => setState(() => _grade = null),
                  ),
                  for (var g = 1; g <= maxGrade; g++)
                    _choice(
                      label: '$g年',
                      selected: _grade == g,
                      onTap: () => setState(() => _grade = g),
                    ),
                ]),
              if (courses.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Builder(
                    builder: (context) {
                      final p = MonoPalette.of(context);
                      return DropdownButtonFormField<String?>(
                        // 「リセット」で表示も「すべて」に戻るよう、値ごとに作り直す
                        key: ValueKey('class_filter_course_$_courseId'),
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
                    decoration: const InputDecoration(
                      labelText: '学科',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('すべて'),
                      ),
                      for (final course in courses)
                        DropdownMenuItem<String?>(
                          value: course.id,
                          child: Text(course.name),
                        ),
                    ],
                    onChanged: (value) => setState(() => _courseId = value),
                  );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() {
            _year = null;
            _courseId = null;
            _grade = null;
          }),
          child: const Text('リセット'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            ClassQuery(year: _year, courseId: _courseId, grade: _grade),
          ),
          child: const Text('適用'),
        ),
      ],
    );
  }
}
