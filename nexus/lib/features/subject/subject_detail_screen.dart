import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import 'subject.dart';
import 'subject_form_screen.dart';
import 'subject_repository.dart';

/// 授業科目の確認画面。編集・削除への入口も兼ねる。
class SubjectDetailScreen extends StatefulWidget {
  const SubjectDetailScreen({
    super.key,
    required this.repository,
    required this.subjectId,
    this.canManage = true,
    this.showId = true,
    this.loadDepartments,
    this.loadTeachers,
  });

  final SubjectRepository repository;
  final String subjectId;

  /// 担当教員の名前の表示と、編集フォームの選択肢に使うユーザー一覧。省略すると教員番号だけを表示し、
  /// 編集フォームに担当教員の欄は出さない
  final Future<List<AppUser>> Function()? loadTeachers;

  /// 編集フォームの学科名の選択肢（存在する学科）を返す。省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  /// 編集・削除ボタンを出すか。学生は false
  final bool canManage;
  final bool showId;

  @override
  State<SubjectDetailScreen> createState() => _SubjectDetailScreenState();
}

class _SubjectDetailScreenState extends State<SubjectDetailScreen> {
  Subject? _subject;

  /// 教員番号 → 表示名（名前が引けた教員だけ）
  Map<String, String> _teacherNames = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Subject? subject;
    try {
      subject = await widget.repository.findById(widget.subjectId);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _subject = null;
        _loading = false;
      });
      return;
    }
    var names = <String, String>{};
    final loader = widget.loadTeachers;
    if (loader != null && subject != null && subject.teacherNumbers.isNotEmpty) {
      try {
        for (final u in await loader()) {
          final number = u.number;
          if (number != null) names[number] = u.displayName;
        }
      } catch (_) {
        // 名前を引けなければ教員番号だけを表示する
        names = {};
      }
    }
    if (!mounted) return;
    setState(() {
      _subject = subject;
      _teacherNames = names;
      _loading = false;
    });
  }

  Future<void> _edit() async {
    final subject = _subject;
    if (subject == null) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (routeContext) => Theme(
          data: monoFormTheme(Theme.of(routeContext)),
          child: SubjectFormScreen(
            repository: widget.repository,
            initial: subject,
            loadDepartments: widget.loadDepartments,
            loadTeachers: widget.loadTeachers,
          ),
        ),
      ),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _delete() async {
    final subject = _subject;
    if (subject == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('授業科目の削除'),
        content: Text('「${subject.name}」を削除しますか？\nこの操作は元に戻せません。'),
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
    if (confirmed != true) return;

    try {
      await widget.repository.delete(subject.id);
    } on SubjectRepositoryException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('「${subject.name}」を削除しました')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final subject = _subject;

    return Scaffold(
      appBar: AppBar(
        title: const Text('授業科目の確認'),
        actions: [
          if (subject != null && widget.canManage) ...[
            IconButton(
              tooltip: '編集',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _edit,
            ),
            IconButton(
              tooltip: '削除',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : subject == null
              ? const Center(child: Text('この科目は存在しません'))
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  children: [
                    if (widget.showId) _InfoRow(label: '科目ID', value: subject.id),
                    _InfoRow(label: '科目名', value: subject.name),
                    _InfoRow(label: '学科名', value: subject.department),
                    _InfoRow(label: '学期', value: subject.term.label),
                    _InfoRow(
                        label: '学年', value: subjectGradeLabel(subject.grade)),
                    _InfoRow(
                      label: '単位',
                      value: subject.credits == null
                          ? '未登録'
                          : '${subject.credits}単位',
                    ),
                    _InfoRow(
                      label: '担当教員',
                      value: subject.teacherNumbers.isEmpty
                          ? '未登録'
                          : subject.teacherNumbers
                              .map((n) => _teacherNames[n] == null
                                  ? n
                                  : '${_teacherNames[n]}（$n）')
                              .join('\n'),
                    ),
                    _InfoRow(
                      label: '評価不可',
                      value: subject.absenceLimit == null
                          ? '設定なし'
                          : '欠席${subject.absenceLimit}日で評価不可',
                    ),
                  ],
                ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(value, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
  }
}
