import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../shell/mono_list_widgets.dart';
import 'class_form_screen.dart';
import 'class_repository.dart';
import 'course.dart';
import 'school_class.dart';

/// テスト用のキー
const Key kClassCreateButtonKey = ValueKey('class_create_button');
Key classTileKey(String classId) => ValueKey('class_tile_$classId');

/// クラスの一覧画面。年度・学科・学年で絞り込め、作成画面への入口を持つ。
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

  /// 上部の絞り込み（年度・学科・学年）を出すか。学生には出さない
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

  bool get _hasFilterRows => _years.isNotEmpty || _courses.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: kMonoBackground,
        appBar: AppBar(title: const Text('クラス')),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: MonoPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildToolbar(),
                if (widget.showFilters && _hasFilterRows) ...[
                  const Divider(height: 1),
                  _buildFilters(),
                ],
                const Divider(height: 1),
                Expanded(child: _buildList()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          const Text(
            'クラス一覧',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: kMonoInk,
            ),
          ),
          const SizedBox(width: 10),
          if (!_loading)
            Text(
              '${_classes.length}件',
              style: const TextStyle(fontSize: 13, color: kMonoGrey),
            ),
          const Spacer(),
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
    );
  }

  /// 絞り込みの選択肢。選んでいるものは黒地に白文字
  Widget _choice({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
      backgroundColor: Colors.white,
      selectedColor: kMonoInk,
      side: BorderSide(color: selected ? kMonoInk : kMonoLine),
      labelStyle: TextStyle(
        fontSize: 13,
        color: selected ? Colors.white : kMonoInk,
      ),
    );
  }

  Widget _filterRow(String label, List<Widget> chips) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 44,
          child: Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(label, style: kMonoColumnStyle),
          ),
        ),
        Expanded(child: Wrap(spacing: 8, runSpacing: 8, children: chips)),
      ],
    );
  }

  Widget _buildFilters() {
    final maxGrade = _courses.fold<int>(0, (m, c) => math.max(m, c.years));

    final rows = <Widget>[
      if (_years.isNotEmpty)
        _filterRow('年度', [
          _choice(
            label: '全年度',
            selected: _query.year == null,
            onTap: () => _updateQuery(_query.withYear(null)),
          ),
          for (final year in _years)
            _choice(
              label: '$year年度',
              selected: _query.year == year,
              onTap: () => _updateQuery(_query.withYear(year)),
            ),
        ]),
      if (_courses.isNotEmpty) ...[
        _filterRow('学科', [
          _choice(
            label: '全学科',
            selected: _query.courseId == null,
            onTap: () => _updateQuery(_query.withCourseId(null)),
          ),
          for (final course in _courses)
            _choice(
              label: course.name,
              selected: _query.courseId == course.id,
              onTap: () => _updateQuery(_query.withCourseId(course.id)),
            ),
        ]),
        _filterRow('学年', [
          _choice(
            label: '全学年',
            selected: _query.grade == null,
            onTap: () => _updateQuery(_query.withGrade(null)),
          ),
          for (var g = 1; g <= maxGrade; g++)
            _choice(
              label: '$g年',
              selected: _query.grade == g,
              onTap: () => _updateQuery(_query.withGrade(g)),
            ),
        ]),
      ],
    ];

    // 小さな画面で条件が多くても、一覧を押しつぶさないよう高さに上限をつける
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              rows[i],
            ],
          ],
        ),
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
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: kMonoInk,
            ),
          ),
          subtitle: Text(
            '${schoolClass.year}年度 ・ $courseName ・ ${schoolClass.gradesLabel}',
            style: const TextStyle(fontSize: 12, color: kMonoGrey),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: kMonoSoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  schoolClass.id,
                  style: const TextStyle(fontSize: 12, color: kMonoGrey),
                ),
              ),
              if (roomBuilder != null) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, color: kMonoGrey),
              ],
            ],
          ),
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
