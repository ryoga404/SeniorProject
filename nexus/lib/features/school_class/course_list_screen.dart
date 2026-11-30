import 'package:flutter/material.dart';

import 'class_repository.dart';
import 'course.dart';
import 'course_dialog.dart';
import 'school_class.dart';

/// テスト用のキー
const Key kCourseAddButtonKey = ValueKey('course_add_button');
Key courseTileKey(String courseId) => ValueKey('course_tile_$courseId');
Key courseDeleteKey(String courseId) => ValueKey('course_delete_$courseId');

/// 学科の一覧画面。学科の確認・修正・削除ができる。
///
/// [canManage] が false のとき（学生など）は、確認だけできる（追加・修正・削除のボタンは出さない）。
/// 修正は学科名と修業年限だけ（学科IDは変えられない）。
/// クラスがある学科は削除できず、修業年限も既存クラスの学年より小さくはできない
/// （どちらも [ClassRepository] が断り、理由を画面に出す）。
class CourseListScreen extends StatefulWidget {
  const CourseListScreen({
    super.key,
    required this.repository,
    this.canManage = true,
    this.embedded = false,
  });

  final ClassRepository repository;

  /// 学科の追加・修正・削除を許可するか
  final bool canManage;

  /// true のときは、「学科・科目」画面のタブの中に置くので、この画面の上部バー（AppBar）は出さない
  final bool embedded;

  @override
  State<CourseListScreen> createState() => _CourseListScreenState();
}

class _CourseListScreenState extends State<CourseListScreen> {
  List<Course> _courses = const [];

  /// 学科ID → その学科のクラス数
  Map<String, int> _classCounts = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final courses = await widget.repository.courses();
      final counts = <String, int>{};
      for (final course in courses) {
        final classes = await widget.repository.search(
          const ClassQuery().withCourseId(course.id),
        );
        counts[course.id] = classes.length;
      }
      if (!mounted) return;
      setState(() {
        _courses = courses;
        _classCounts = counts;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '学科を読み込めませんでした';
      });
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _add() async {
    final added = await showCourseDialog(
      context,
      repository: widget.repository,
    );
    if (added == null || !mounted) return;
    await _reload();
    _showMessage('学科「${added.name}」を追加しました');
  }

  Future<void> _edit(Course course) async {
    final edited = await showCourseDialog(
      context,
      repository: widget.repository,
      initial: course,
    );
    if (edited == null || !mounted) return;
    await _reload();
    _showMessage('学科「${edited.name}」を保存しました');
  }

  Future<void> _delete(Course course) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('学科の削除'),
        content: Text('学科「${course.name}」を削除しますか？\nこの操作は取り消せません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.repository.deleteCourse(course.id);
      if (!mounted) return;
      await _reload();
      _showMessage('学科「${course.name}」を削除しました');
    } on ClassRepositoryException catch (e) {
      // クラスがある学科など、削除できない理由をそのまま出す
      _showMessage(e.message);
    }
  }

  /// 管理できない人向けの、学科の確認だけのダイアログ
  Future<void> _showDetail(Course course) {
    final count = _classCounts[course.id] ?? 0;
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('学科の確認'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('学科ID: ${course.id}'),
            const SizedBox(height: 8),
            Text('学科名: ${course.name}'),
            const SizedBox(height: 8),
            Text('修業年限: ${course.years}年'),
            const SizedBox(height: 8),
            Text('クラス数: $count'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('学科')),
      floatingActionButton: widget.canManage
          ? FloatingActionButton.extended(
              key: kCourseAddButtonKey,
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('学科を追加'),
            )
          : null,
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!));
    if (_courses.isEmpty) {
      return Center(
        child: Text(widget.canManage ? '学科がありません\n「学科を追加」から登録できます' : '学科がありません',
            textAlign: TextAlign.center),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: _courses.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final course = _courses[index];
        final count = _classCounts[course.id] ?? 0;
        return ListTile(
          key: courseTileKey(course.id),
          title: Text(course.name),
          subtitle: Text('学科ID: ${course.id} ・ ${course.years}年制 ・ クラス$count件'),
          trailing: widget.canManage
              ? IconButton(
                  key: courseDeleteKey(course.id),
                  tooltip: '削除',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(course),
                )
              : null,
          onTap: () => widget.canManage ? _edit(course) : _showDetail(course),
        );
      },
    );
  }
}
