import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../auth/user.dart';
import 'class_form_screen.dart';
import 'class_repository.dart';
import 'course.dart';
import 'school_class.dart';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('クラス')),
      floatingActionButton: widget.canCreate
          ? FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('クラスを作成'),
            )
          : null,
      body: Column(
        children: [
          if (widget.showFilters) ...[
            _buildFilters(),
            const Divider(height: 1),
          ],
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final maxGrade = _courses.fold<int>(0, (m, c) => math.max(m, c.years));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_years.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('全年度'),
                  selected: _query.year == null,
                  onSelected: (_) => _updateQuery(_query.withYear(null)),
                ),
                for (final year in _years)
                  ChoiceChip(
                    label: Text('$year年度'),
                    selected: _query.year == year,
                    onSelected: (_) => _updateQuery(_query.withYear(year)),
                  ),
              ],
            ),
          if (_courses.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('全学科'),
                  selected: _query.courseId == null,
                  onSelected: (_) => _updateQuery(_query.withCourseId(null)),
                ),
                for (final course in _courses)
                  ChoiceChip(
                    label: Text(course.name),
                    selected: _query.courseId == course.id,
                    onSelected: (_) =>
                        _updateQuery(_query.withCourseId(course.id)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('全学年'),
                  selected: _query.grade == null,
                  onSelected: (_) => _updateQuery(_query.withGrade(null)),
                ),
                for (var g = 1; g <= maxGrade; g++)
                  ChoiceChip(
                    label: Text('$g年'),
                    selected: _query.grade == g,
                    onSelected: (_) => _updateQuery(_query.withGrade(g)),
                  ),
              ],
            ),
          ],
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
      return Center(
        child: Text(filtered ? '該当するクラスがありません' : 'クラスがありません'),
      );
    }

    final courseNames = {for (final c in _courses) c.id: c.name};
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: _classes.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final schoolClass = _classes[index];
        final courseName =
            courseNames[schoolClass.courseId] ?? schoolClass.courseId;
        final roomBuilder = widget.roomBuilder;
        return ListTile(
          title: Text(schoolClass.name),
          subtitle: Text(
            '${schoolClass.year}年度 ・ $courseName ・ ${schoolClass.gradesLabel}',
          ),
          trailing: Text(schoolClass.id),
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
