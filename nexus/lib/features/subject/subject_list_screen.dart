import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/user.dart';
import 'subject.dart';
import 'subject_csv.dart';
import 'subject_detail_screen.dart';
import 'subject_form_screen.dart';
import 'subject_repository.dart';

/// 授業科目の一覧画面。検索・絞り込み・CSV出力・作成/確認への入口を持つ。
class SubjectListScreen extends StatefulWidget {
  const SubjectListScreen({
    super.key,
    required this.repository,
    this.canManage = true,
    this.loadDepartments,
    this.loadTeachers,
    this.embedded = false,
  });

  /// 担当教員に選べるユーザー（教員だけを使う）を返す。省略すると担当教員の欄は出ない
  final Future<List<AppUser>> Function()? loadTeachers;

  final SubjectRepository repository;

  /// true のときは、「学科・科目」画面のタブの中に置くので、上部バー（AppBar）は出さない。
  /// CSV出力ボタンは検索欄の横に移る
  final bool embedded;

  /// 科目の作成・編集で選べる学科名（存在する学科。「共通」は自動で加わる）を返す。省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  /// 科目の作成・編集・削除ができるか。学生は false（閲覧と検索だけ）
  final bool canManage;

  @override
  State<SubjectListScreen> createState() => _SubjectListScreenState();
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

  Future<void> _create() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SubjectFormScreen(
          repository: widget.repository,
          loadDepartments: widget.loadDepartments,
          loadTeachers: widget.loadTeachers,
        ),
      ),
    );
    if (!mounted) return;
    _reload();
  }

  Future<void> _openDetail(Subject subject) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SubjectDetailScreen(
          repository: widget.repository,
          subjectId: subject.id,
          canManage: widget.canManage,
          loadDepartments: widget.loadDepartments,
          loadTeachers: widget.loadTeachers,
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
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: const Text('授業科目'),
              actions: [
                IconButton(
                  tooltip: 'CSV出力（クリップボードにコピー）',
                  icon: const Icon(Icons.file_download_outlined),
                  onPressed: _exportCsv,
                ),
              ],
            ),
      floatingActionButton: widget.canManage
          ? FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('科目を作成'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: '科目ID・科目名・学科名で検索',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (value) =>
                        _updateQuery(_query.withKeyword(value)),
                  ),
                ),
                if (widget.embedded)
                  IconButton(
                    tooltip: 'CSV出力（クリップボードにコピー）',
                    icon: const Icon(Icons.file_download_outlined),
                    onPressed: _exportCsv,
                  ),
              ],
            ),
          ),
          _buildFilters(),
          const Divider(height: 1),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('全学期'),
                selected: _query.term == null,
                onSelected: (_) => _updateQuery(_query.withTerm(null)),
              ),
              for (final term in Term.values)
                ChoiceChip(
                  label: Text(term.label),
                  selected: _query.term == term,
                  onSelected: (_) => _updateQuery(_query.withTerm(term)),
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
              for (var g = kCommonGrade; g <= subjectGradeCount; g++)
                ChoiceChip(
                  label: Text(subjectGradeLabel(g)),
                  selected: _query.grade == g,
                  onSelected: (_) => _updateQuery(_query.withGrade(g)),
                ),
            ],
          ),
          if (_departments.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('全学科'),
                  selected: _query.department == null,
                  onSelected: (_) => _updateQuery(_query.withDepartment(null)),
                ),
                for (final department in _departments)
                  ChoiceChip(
                    label: Text(department),
                    selected: _query.department == department,
                    onSelected: (_) =>
                        _updateQuery(_query.withDepartment(department)),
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
    if (_subjects.isEmpty) {
      return const Center(child: Text('該当する授業科目がありません'));
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: _subjects.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final subject = _subjects[index];
        return ListTile(
          title: Text(subject.name),
          subtitle: Text(
            '${subject.department} ・ ${subjectGradeLabel(subject.grade)} ・ ${subject.term.label}'
            '${subject.credits == null ? '' : ' ・ ${subject.credits}単位'}',
          ),
          trailing: Text(subject.id),
          onTap: () => _openDetail(subject),
        );
      },
    );
  }
}
