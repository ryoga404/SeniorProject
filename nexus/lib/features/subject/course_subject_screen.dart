import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../school_class/class_repository.dart';
import '../school_class/course_list_screen.dart';
import '../shell/app_shell.dart';
import 'subject_list_screen.dart';
import 'subject_repository.dart';

/// テスト用のキー
const Key kCourseSubjectCourseTabKey = ValueKey('course_subject_tab_course');
const Key kCourseSubjectSubjectTabKey = ValueKey('course_subject_tab_subject');

/// 学科と授業科目をひとつにまとめた画面。上部のタブで「学科」と「授業科目」を切り替える。
///
/// 中身は、それぞれの一覧画面（[CourseListScreen]・[SubjectListScreen]）をそのまま使う。
/// タブを切り替えるたびに作り直して読み込み直すので、学科を追加・削除したあとに「授業科目」を開くと、
/// 学科の絞り込みや選択肢にも反映される。
class CourseSubjectScreen extends StatefulWidget {
  const CourseSubjectScreen({
    super.key,
    required this.classRepository,
    required this.subjectRepository,
    this.canManage = true,
    this.showIds = true,
    this.loadDepartments,
    this.loadTeachers,
  });

  /// 科目の担当教員に選べるユーザー（教員だけを使う）を返す。省略すると担当教員の欄は出ない
  final Future<List<AppUser>> Function()? loadTeachers;

  final ClassRepository classRepository;
  final SubjectRepository subjectRepository;

  /// 学科・科目の追加・修正・削除ができるか。学生は false（閲覧だけ）
  final bool canManage;

  /// 学生には内部識別子（学科ID・科目ID）を表示しない。
  final bool showIds;

  /// 科目の作成・編集で選べる学科名を返す。省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  @override
  State<CourseSubjectScreen> createState() => _CourseSubjectScreenState();
}

class _CourseSubjectScreenState extends State<CourseSubjectScreen> {
  /// 0: 学科、1: 授業科目
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    return Theme(
      data: monoFormTheme(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: SafeArea(
            top: !shellEmbedded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(context, shellEmbedded: shellEmbedded),
                Expanded(
                  child: _index == 0
                      ? CourseListScreen(
                          key: const ValueKey('course_subject_course'),
                          repository: widget.classRepository,
                          canManage: widget.canManage,
                          showId: widget.showIds,
                          embedded: true,
                        )
                      : SubjectListScreen(
                          key: const ValueKey('course_subject_subject'),
                          repository: widget.subjectRepository,
                          canManage: widget.canManage,
                          showId: widget.showIds,
                          loadDepartments: widget.loadDepartments,
                          loadTeachers: widget.loadTeachers,
                          embedded: true,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, {bool shellEmbedded = false}) {
    final p = MonoPalette.of(context);
    final canPop = Navigator.of(context).canPop();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, shellEmbedded ? 4 : 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!shellEmbedded) ...[
            Row(
              children: [
                if (canPop)
                  IconButton(
                    tooltip: '戻る',
                    icon: Icon(Icons.arrow_back, color: p.ink),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                Expanded(
                  child: Text(
                    '学科・科目',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: p.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              _TabLabel(
                key: kCourseSubjectCourseTabKey,
                text: '学科',
                selected: _index == 0,
                onTap: () => setState(() => _index = 0),
              ),
              const SizedBox(width: 8),
              _TabLabel(
                key: kCourseSubjectSubjectTabKey,
                text: '授業科目',
                selected: _index == 1,
                onTap: () => setState(() => _index = 1),
              ),
            ],
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}

/// 下線で選択中を示すだけの、飾りのないタブ
class _TabLabel extends StatelessWidget {
  const _TabLabel({
    super.key,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? p.ink : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? p.ink : p.grey,
            ),
          ),
        ),
      ),
    );
  }
}
