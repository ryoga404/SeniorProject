import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../shell/mono_list_widgets.dart';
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
    this.showId = true,
    this.embedded = false,
  });

  final ClassRepository repository;

  /// 学科の追加・修正・削除を許可するか
  final bool canManage;

  final bool showId;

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
    final ok = await showMonoDialog<bool>(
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
    return showMonoDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('学科の確認'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.showId) MonoInfoRow(label: '学科ID', value: course.id),
                MonoInfoRow(label: '学科名', value: course.name),
                MonoInfoRow(label: '修業年限', value: '${course.years}年'),
                MonoInfoRow(label: 'クラス数', value: '$count'),
              ],
            ),
          ),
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
    return Theme(
      data: monoFormTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        appBar: widget.embedded
            ? null
            : AppBar(
                title: const Text('学科'),
                backgroundColor: Theme.of(context).colorScheme.surface,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
              ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: isCompactViewport(context)
                ? const EdgeInsets.fromLTRB(8, 8, 8, 8)
                : const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: MonoPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildToolbar(),
                  const Divider(height: 1),
                  if (!_loading && _error == null && _courses.isNotEmpty)
                    _buildColumnHeader(),
                  Expanded(child: _buildList()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
                '学科一覧',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: MonoPalette.of(context).ink,
                ),
              ),
              const SizedBox(width: 10),
              if (!_loading && _error == null)
                Text(
                  '${_courses.length}件',
                  style: TextStyle(
                    fontSize: 13,
                    color: MonoPalette.of(context).grey,
                  ),
                ),
            ],
          ),
          if (widget.canManage)
            FilledButton.icon(
              key: kCourseAddButtonKey,
              style: kMonoCompactFilled,
              onPressed: _add,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('学科を追加'),
            ),
        ],
      ),
    );
  }

  Widget _buildColumnHeader() {
    final colStyle = monoColumnStyleOf(context);
    return MonoColumnHeader(
      children: [
        Expanded(child: Text('学科名', style: colStyle)),
        if (widget.showId)
          SizedBox(width: 120, child: Text('学科ID', style: colStyle)),
        SizedBox(width: 88, child: Text('修業年限', style: colStyle)),
        SizedBox(width: 72, child: Text('クラス数', style: colStyle)),
        SizedBox(width: widget.canManage ? 48 : 0),
      ],
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) return MonoMessage(_error!);
    if (_courses.isEmpty) {
      return MonoMessage(
        widget.canManage ? '学科がありません\n「学科を追加」から登録できます' : '学科がありません',
      );
    }
    return ListView.separated(
      itemCount: _courses.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) => _buildRow(_courses[index]),
    );
  }

  Widget _buildRow(Course course) {
    final p = MonoPalette.of(context);
    final count = _classCounts[course.id] ?? 0;
    final delete = widget.canManage
        ? IconButton(
            key: courseDeleteKey(course.id),
            tooltip: '削除',
            icon: Icon(Icons.delete_outline, color: p.grey),
            onPressed: () => _delete(course),
          )
        : null;

    return InkWell(
      key: courseTileKey(course.id),
      onTap: () => widget.canManage ? _edit(course) : _showDetail(course),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= kMonoWideBreakpoint;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: wide
                ? Row(
                    children: [
                      Expanded(
                        child: Text(
                          course.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: p.ink,
                          ),
                        ),
                      ),
                      if (widget.showId)
                        SizedBox(
                          width: 120,
                          child: Text(course.id, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.grey)),
                        ),
                      SizedBox(width: 88, child: Text('${course.years}年制')),
                      SizedBox(width: 72, child: Text('$count件')),
                      SizedBox(
                        width: widget.canManage ? 48 : 0,
                        child: delete,
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              course.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${widget.showId ? '学科ID: ${course.id} ・ ' : ''}${course.years}年制 ・ クラス$count件',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (delete != null) delete,
                    ],
                  ),
          );
        },
      ),
    );
  }
}
