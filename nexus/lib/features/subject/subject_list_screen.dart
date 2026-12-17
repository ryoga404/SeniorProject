import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../shell/mono_list_widgets.dart';
import 'subject.dart';
import 'subject_csv.dart';
import 'subject_detail_screen.dart';
import 'subject_form_screen.dart';
import 'subject_repository.dart';

/// 授業科目の一覧画面。検索・抽出（ポップアップ）・CSV出力・作成/確認への入口を持つ。
class SubjectListScreen extends StatefulWidget {
  const SubjectListScreen({
    super.key,
    required this.repository,
    this.canManage = true,
    this.showId = true,
    this.loadDepartments,
    this.loadTeachers,
    this.embedded = false,
  });

  /// 担当教員に選べるユーザー（教員だけを使う）を返す。省略すると担当教員の欄は出ない
  final Future<List<AppUser>> Function()? loadTeachers;

  final SubjectRepository repository;

  /// true のときは、「学科・科目」画面のタブの中に置くので、上部バー（AppBar）は出さない
  final bool embedded;

  /// 科目の作成・編集で選べる学科名（存在する学科。「共通」は自動で加わる）を返す。省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  /// 科目の作成・編集・削除ができるか。学生は false（閲覧と検索だけ）
  final bool canManage;

  final bool showId;

  @override
  State<SubjectListScreen> createState() => _SubjectListScreenState();
}

/// 抽出ポップアップで選んだ条件。null の項目は絞り込まない
class _SubjectFilter {
  const _SubjectFilter({this.term, this.grade, this.department});

  final Term? term;
  final int? grade;
  final String? department;
}

class _SubjectListScreenState extends State<SubjectListScreen> {
  SubjectQuery _query = const SubjectQuery();
  List<Subject> _subjects = const [];
  List<String> _departments = const [];
  bool _loading = true;

  /// 連続入力時に古い検索結果で上書きしないための通し番号
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  int get _filterCount =>
      (_query.term != null ? 1 : 0) +
      (_query.grade != null ? 1 : 0) +
      (_query.department != null ? 1 : 0);

  Future<void> _reload() async {
    final requestId = ++_requestId;

    final departments = await widget.repository.departments();
    var query = _query;
    // 絞り込み中の学科が削除などで無くなっていたら解除する
    if (query.department != null && !departments.contains(query.department)) {
      query = query.withDepartment(null);
    }
    final subjects = await widget.repository.search(query);

    if (!mounted || requestId != _requestId) return;
    setState(() {
      _query = query;
      _departments = departments;
      _subjects = subjects;
      _loading = false;
    });
  }

  void _updateQuery(SubjectQuery query) {
    setState(() => _query = query);
    _reload();
  }

  /// 抽出のポップアップを開き、適用された条件で一覧を絞り込む
  Future<void> _openFilter() async {
    final result = await showMonoDialog<_SubjectFilter>(
      context: context,
      builder: (context) => _SubjectFilterDialog(
        departments: _departments,
        initial: _SubjectFilter(
          term: _query.term,
          grade: _query.grade,
          department: _query.department,
        ),
      ),
    );
    if (result == null || !mounted) return;
    _updateQuery(SubjectQuery(
      keyword: _query.keyword,
      term: result.term,
      grade: result.grade,
      department: result.department,
    ));
  }

  Future<void> _create() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => Theme(
          data: monoFormTheme(Theme.of(context)),
          child: SubjectFormScreen(
            repository: widget.repository,
            loadDepartments: widget.loadDepartments,
            loadTeachers: widget.loadTeachers,
          ),
        ),
      ),
    );
    if (!mounted) return;
    _reload();
  }

  Future<void> _openDetail(Subject subject) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Theme(
          data: monoFormTheme(Theme.of(context)),
          child: SubjectDetailScreen(
            repository: widget.repository,
            subjectId: subject.id,
            canManage: widget.canManage,
            showId: widget.showId,
            loadDepartments: widget.loadDepartments,
            loadTeachers: widget.loadTeachers,
          ),
        ),
      ),
    );
    if (!mounted) return;
    _reload();
  }

  /// 表示中（検索結果）の科目をCSVとしてクリップボードにコピーする
  Future<void> _exportCsv() async {
    if (_subjects.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('出力する科目がありません')));
      return;
    }
    await Clipboard.setData(ClipboardData(text: subjectsToCsv(_subjects)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${_subjects.length}件をCSV形式でクリップボードにコピーしました')),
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
                title: const Text('授業科目'),
                backgroundColor: Theme.of(context).colorScheme.surface,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
              ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: MonoPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildToolbar(),
                if (_filterCount > 0) _buildActiveFilters(),
                const Divider(height: 1),
                if (!_loading && _subjects.isNotEmpty) _buildColumnHeader(),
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
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 420),
            child: TextField(
              key: const ValueKey('subject_search'),
              decoration: InputDecoration(
                hintText: widget.showId ? '科目ID・科目名・学科名で検索' : '科目名・学科名で検索',
                prefixIcon: Icon(Icons.search, size: 20),
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: (value) => _updateQuery(_query.withKeyword(value)),
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('subject_filter_button'),
            style: kMonoCompactOutlined,
            onPressed: _openFilter,
            icon: const Icon(Icons.tune, size: 18),
            label: Text(_filterCount > 0 ? '抽出（$_filterCount）' : '抽出'),
          ),
          IconButton(
            tooltip: 'CSV出力（クリップボードにコピー）',
            icon: Icon(
              Icons.file_download_outlined,
              color: MonoPalette.of(context).ink,
            ),
            onPressed: _exportCsv,
          ),
          if (widget.canManage)
            FilledButton.icon(
              style: kMonoCompactFilled,
              onPressed: _create,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('科目を作成'),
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_query.term != null)
            chip('学期: ${_query.term!.label}',
                () => _updateQuery(_query.withTerm(null))),
          if (_query.grade != null)
            chip('学年: ${subjectGradeLabel(_query.grade!)}',
                () => _updateQuery(_query.withGrade(null))),
          if (_query.department != null)
            chip('学科: ${_query.department}',
                () => _updateQuery(_query.withDepartment(null))),
          TextButton(
            onPressed: () => _updateQuery(SubjectQuery(keyword: _query.keyword)),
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

  Widget _buildColumnHeader() {
    final colStyle = monoColumnStyleOf(context);
    return MonoColumnHeader(
      children: [
        Expanded(flex: 3, child: Text('科目名', style: colStyle)),
        if (widget.showId)
          SizedBox(width: 96, child: Text('科目ID', style: colStyle)),
        Expanded(flex: 2, child: Text('学科', style: colStyle)),
        SizedBox(width: 64, child: Text('学年', style: colStyle)),
        SizedBox(width: 72, child: Text('学期', style: colStyle)),
        SizedBox(width: 48, child: Text('単位', style: colStyle)),
      ],
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_subjects.isEmpty) {
      return const MonoMessage('該当する授業科目がありません');
    }
    return ListView.separated(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _subjects.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) => _buildRow(_subjects[index]),
    );
  }

  Widget _buildRow(Subject subject) {
    final p = MonoPalette.of(context);
    final credits = subject.credits == null ? '—' : '${subject.credits}';
    return InkWell(
      onTap: () => _openDetail(subject),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= kMonoWideBreakpoint;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: wide
                ? Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          subject.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: p.ink,
                          ),
                        ),
                      ),
                      if (widget.showId) SizedBox(
                        width: 96,
                        child: Text(
                          subject.id,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.grey),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          subject.department,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Text(subjectGradeLabel(subject.grade)),
                      ),
                      SizedBox(width: 72, child: Text(subject.term.label)),
                      SizedBox(width: 48, child: Text(credits)),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              subject.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${subject.department} ・ ${subjectGradeLabel(subject.grade)} ・ ${subject.term.label}'
                              '${subject.credits == null ? '' : ' ・ ${subject.credits}単位'}',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (widget.showId) ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 96),
                        child: Text(
                          subject.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.grey),
                        ),
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// 抽出のポップアップ。学期・学年・学科を選んで「適用」で一覧に反映する
class _SubjectFilterDialog extends StatefulWidget {
  const _SubjectFilterDialog({
    required this.departments,
    required this.initial,
  });

  final List<String> departments;
  final _SubjectFilter initial;

  @override
  State<_SubjectFilterDialog> createState() => _SubjectFilterDialogState();
}

class _SubjectFilterDialogState extends State<_SubjectFilterDialog> {
  late Term? _term = widget.initial.term;
  late int? _grade = widget.initial.grade;
  late String? _department = widget.initial.department;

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
    final departments = widget.departments;
    return AlertDialog(
      title: const Text('抽出'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _section('学期', [
                _choice(
                  label: 'すべて',
                  selected: _term == null,
                  onTap: () => setState(() => _term = null),
                ),
                for (final term in Term.values)
                  _choice(
                    label: term.label,
                    selected: _term == term,
                    onTap: () => setState(() => _term = term),
                  ),
              ]),
              _section('学年', [
                _choice(
                  label: 'すべて',
                  selected: _grade == null,
                  onTap: () => setState(() => _grade = null),
                ),
                for (var g = kCommonGrade; g <= subjectGradeCount; g++)
                  _choice(
                    label: subjectGradeLabel(g),
                    selected: _grade == g,
                    onTap: () => setState(() => _grade = g),
                  ),
              ]),
              if (departments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Builder(
                    builder: (context) {
                      final p = MonoPalette.of(context);
                      return DropdownButtonFormField<String?>(
                        key: ValueKey('subject_filter_dept_$_department'),
                        initialValue: _department,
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
                      for (final department in departments)
                        DropdownMenuItem<String?>(
                          value: department,
                          child: Text(department),
                        ),
                    ],
                    onChanged: (value) => setState(() => _department = value),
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
            _term = null;
            _grade = null;
            _department = null;
          }),
          child: const Text('リセット'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            _SubjectFilter(
              term: _term,
              grade: _grade,
              department: _department,
            ),
          ),
          child: const Text('適用'),
        ),
      ],
    );
  }
}
