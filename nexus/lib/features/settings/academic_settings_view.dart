import 'package:flutter/material.dart';

import 'academic_config.dart';

/// テスト用のキー
const Key kAcademicSaveKey = ValueKey('academic_save');
const Key kAcademicResetKey = ValueKey('academic_reset');
const Key kAcademicTermAddKey = ValueKey('academic_term_add');
const Key kAcademicGradeDownKey = ValueKey('academic_grade_down');
const Key kAcademicGradeUpKey = ValueKey('academic_grade_up');
const Key kAcademicGradeCountKey = ValueKey('academic_grade_count');
Key academicTermFieldKey(int index) => ValueKey('academic_term_field_$index');
Key academicTermDeleteKey(int index) => ValueKey('academic_term_delete_$index');
Key academicGradeFieldKey(int index) => ValueKey('academic_grade_field_$index');

/// 学期の名前のひな形（塾の夏期・冬期講習など）
const List<List<String>> kTermPresets = [
  ['前期', '後期'],
  ['夏期', '冬期'],
  ['1学期', '2学期', '3学期'],
  ['春期', '夏期', '秋期', '冬期'],
];

/// 学年の名前のひな形
const List<List<String>> kGradePresets = [
  ['初級', '中級', '上級'],
  ['小1', '小2', '小3', '小4', '小5', '小6', '中1', '中2', '中3'],
];

class _TermDraft {
  _TermDraft({required this.id, required String label})
      : controller = TextEditingController(text: label);

  final String id;
  final TextEditingController controller;
}

/// 設定画面の「学期・学年」タブ（管理者用）。
///
/// 学期（前期・後期、夏期・冬期など）の追加・削除・並べ替え・名前の変更と、
/// 学年の数・名前を編集して保存する。保存すると、科目・成績・成績表などの表示に使われる。
class AcademicSettingsView extends StatefulWidget {
  const AcademicSettingsView({
    super.key,
    required this.settings,
    this.loadUsedTermIds,
    this.loadMaxUsedGrade,
  });

  final AcademicSettings settings;

  /// 科目で使われている学期の値を返す。渡すと、使われている学期は削除できない
  final Future<Set<String>> Function()? loadUsedTermIds;

  /// 科目で使われている学年の最大を返す。渡すと、それより学年の数を減らせない
  final Future<int> Function()? loadMaxUsedGrade;

  @override
  State<AcademicSettingsView> createState() => _AcademicSettingsViewState();
}

class _AcademicSettingsViewState extends State<AcademicSettingsView> {
  late List<_TermDraft> _terms;
  late List<TextEditingController> _grades;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _terms = [];
    _grades = [];
    _loadFrom(widget.settings.config);
    widget.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    _disposeDrafts();
    super.dispose();
  }

  void _disposeDrafts() {
    for (final t in _terms) {
      t.controller.dispose();
    }
    for (final c in _grades) {
      c.dispose();
    }
  }

  void _loadFrom(AcademicConfig config) {
    _disposeDrafts();
    _terms = [
      for (final t in config.terms) _TermDraft(id: t.id, label: t.label),
    ];
    _grades = [
      for (final label in config.gradeLabels) TextEditingController(text: label),
    ];
  }

  /// サーバーの設定を読み込み直したときなど。編集中でなければ、画面にも反映する
  void _onSettingsChanged() {
    if (!mounted || _saving || _dirty) return;
    setState(() => _loadFrom(widget.settings.config));
  }

  AcademicConfig _draft() => AcademicConfig(
        terms: [
          for (final t in _terms)
            AcademicTerm(id: t.id, label: t.controller.text.trim()),
        ],
        gradeLabels: [for (final c in _grades) c.text.trim()],
      );

  bool get _dirty => _draft() != widget.settings.config;

  /// まだ使われていない学期のキー（term1・term2…の続き）
  String _newTermId(Iterable<String> taken) {
    var max = 0;
    final pattern = RegExp(r'^term(\d+)$');
    for (final id in [
      ...taken,
      ..._terms.map((t) => t.id),
      ...widget.settings.config.termIds,
    ]) {
      final match = pattern.firstMatch(id);
      if (match != null) {
        final n = int.parse(match.group(1)!);
        if (n > max) max = n;
      }
    }
    return 'term${max + 1}';
  }

  void _addTerm() {
    if (_terms.length >= kMaxAcademicTerms) return;
    setState(() {
      _terms.add(_TermDraft(id: _newTermId(const []), label: ''));
    });
  }

  void _deleteTerm(int index) {
    if (_terms.length <= 1) return;
    setState(() {
      _terms.removeAt(index).controller.dispose();
    });
  }

  void _reorderTerm(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      _terms.insert(newIndex, _terms.removeAt(oldIndex));
    });
  }

  /// ひな形を、今の学期に上から順に当てはめる（足りなければ増やし、余れば減らす）。
  /// 上から順にキーを引き継ぐので、保存済みの科目は、同じ順番の学期に付いたままになる
  void _applyTermPreset(List<String> labels) {
    setState(() {
      final next = <_TermDraft>[];
      for (var i = 0; i < labels.length; i++) {
        if (i < _terms.length) {
          _terms[i].controller.text = labels[i];
          next.add(_terms[i]);
        } else {
          next.add(_TermDraft(
            id: _newTermId(next.map((t) => t.id)),
            label: labels[i],
          ));
        }
      }
      for (var i = labels.length; i < _terms.length; i++) {
        _terms[i].controller.dispose();
      }
      _terms = next;
    });
  }

  void _setGradeCount(int count) {
    final next = count.clamp(1, kMaxAcademicGrades);
    if (next == _grades.length) return;
    setState(() {
      while (_grades.length < next) {
        _grades.add(TextEditingController(text: '${_grades.length + 1}年'));
      }
      while (_grades.length > next) {
        _grades.removeLast().dispose();
      }
    });
  }

  void _applyGradePreset(List<String> labels) {
    setState(() {
      while (_grades.length < labels.length) {
        _grades.add(TextEditingController());
      }
      while (_grades.length > labels.length) {
        _grades.removeLast().dispose();
      }
      for (var i = 0; i < labels.length; i++) {
        _grades[i].text = labels[i];
      }
    });
  }

  void _applyNumberedGrades() {
    setState(() {
      for (var i = 0; i < _grades.length; i++) {
        _grades[i].text = '${i + 1}年';
      }
    });
  }

  void _reset() {
    setState(() => _loadFrom(widget.settings.config));
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    if (_saving) return;
    final next = _draft();
    if (next.validate() != null) return;
    final original = widget.settings.config;
    setState(() => _saving = true);
    try {
      // 科目で使われている学期・学年は、消したり減らしたりできない（科目が宙に浮くため）
      final removed = {for (final t in original.terms) t.id}
        ..removeAll(next.termIds);
      final loadUsed = widget.loadUsedTermIds;
      if (removed.isNotEmpty && loadUsed != null) {
        Set<String> used;
        try {
          used = {
            for (final raw in await loadUsed()) original.normalizeTermKey(raw),
          };
        } catch (_) {
          used = {};
        }
        final blocked = removed.intersection(used);
        if (blocked.isNotEmpty) {
          _showMessage(
            '科目で使われている学期は削除できません: '
            '${blocked.map(original.termLabel).join('・')}。'
            '先にその科目の学期を変更してください',
          );
          return;
        }
      }
      final loadMaxGrade = widget.loadMaxUsedGrade;
      if (next.gradeCount < original.gradeCount && loadMaxGrade != null) {
        int maxUsed;
        try {
          maxUsed = await loadMaxGrade();
        } catch (_) {
          maxUsed = 0;
        }
        if (maxUsed > next.gradeCount) {
          _showMessage(
            '${original.gradeLabel(maxUsed)}の科目があるため、学年は'
            '$maxUsed個より減らせません',
          );
          return;
        }
      }
      final result = await widget.settings.save(next);
      if (!mounted) return;
      _showMessage(
        result == AcademicSaveResult.saved
            ? '保存しました。全員の画面に反映されます'
            : 'サーバーに保存できなかったため、この端末だけに反映しました。'
                '他の端末には反映されません',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = _draft();
    final problem = draft.validate();
    final dirty = draft != widget.settings.config;
    final sectionStyle =
        theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary);
    final noteStyle = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return Column(
      children: [
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
        Text('学期', style: sectionStyle),
        const SizedBox(height: 4),
        Text(
          '科目の開講学期や成績の学期に使います。前期・後期、夏期・冬期、1〜3学期など、'
          '${kMaxAcademicTerms}個まで自由に決められます。ドラッグで並べ替えられます。'
          '名前を変えると、保存済みの科目・成績の表示も新しい名前になります',
          style: noteStyle,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final preset in kTermPresets)
              ActionChip(
                label: Text(preset.join('・')),
                onPressed: () => _applyTermPreset(preset),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: _reorderTerm,
          children: [
            for (var i = 0; i < _terms.length; i++)
              Padding(
                key: ValueKey('academic_term_row_${_terms[i].id}'),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: const SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(child: Icon(Icons.drag_handle)),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        key: academicTermFieldKey(i),
                        controller: _terms[i].controller,
                        decoration: InputDecoration(
                          labelText: '学期${i + 1}',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    IconButton(
                      key: academicTermDeleteKey(i),
                      tooltip: '削除',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _terms.length > 1 ? () => _deleteTerm(i) : null,
                    ),
                  ],
                ),
              ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: kAcademicTermAddKey,
            onPressed: _terms.length < kMaxAcademicTerms ? _addTerm : null,
            icon: const Icon(Icons.add),
            label: const Text('学期を追加'),
          ),
        ),
        const Divider(height: 40),
        Text('学年', style: sectionStyle),
        const SizedBox(height: 4),
        Text(
          '学年の数と名前を決めます（最大$kMaxAcademicGrades個）。'
          '「共通」はどの学年の科目にも使え、いつでも選べます。'
          '名前は「1年」「初級」「小1」など自由に付けられます',
          style: noteStyle,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton.outlined(
              key: kAcademicGradeDownKey,
              tooltip: '減らす',
              icon: const Icon(Icons.remove),
              onPressed:
                  _grades.length > 1 ? () => _setGradeCount(_grades.length - 1) : null,
            ),
            SizedBox(
              width: 56,
              child: Text(
                '${_grades.length}',
                key: kAcademicGradeCountKey,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
            ),
            IconButton.outlined(
              key: kAcademicGradeUpKey,
              tooltip: '増やす',
              icon: const Icon(Icons.add),
              onPressed: _grades.length < kMaxAcademicGrades
                  ? () => _setGradeCount(_grades.length + 1)
                  : null,
            ),
            const SizedBox(width: 12),
            Flexible(child: Text('学年', style: theme.textTheme.bodyLarge)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ActionChip(
              label: const Text('1年・2年…'),
              onPressed: _applyNumberedGrades,
            ),
            for (final preset in kGradePresets)
              ActionChip(
                label: Text(preset.length > 4
                    ? '${preset.first}〜${preset.last}'
                    : preset.join('・')),
                onPressed: () => _applyGradePreset(preset),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _grades.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: TextField(
              key: academicGradeFieldKey(i),
              controller: _grades[i],
              decoration: InputDecoration(
                labelText: '学年${i + 1}の名前',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          '科目で使われている学期は削除できません。学年の数も、科目がある学年より少なくはできません。',
          style: noteStyle,
        ),
      ],
          ),
        ),
        Material(
          color: Colors.white,
          child: SafeArea(
            top: false,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: theme.dividerColor),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (problem != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        problem,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.error),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          key: kAcademicSaveKey,
                          onPressed:
                              dirty && problem == null && !_saving ? _save : null,
                          child: Text(_saving ? '保存中…' : '保存する'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        key: kAcademicResetKey,
                        onPressed: dirty && !_saving ? _reset : null,
                        child: const Text('元に戻す'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
