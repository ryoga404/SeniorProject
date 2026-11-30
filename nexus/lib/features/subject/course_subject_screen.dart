import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../school_class/class_repository.dart';
import '../school_class/course_list_screen.dart';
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
    this.loadDepartments,
    this.loadTeachers,
  });

  /// 科目の担当教員に選べるユーザー（教員だけを使う）を返す。省略すると担当教員の欄は出ない
  final Future<List<AppUser>> Function()? loadTeachers;

  final ClassRepository classRepository;
  final SubjectRepository subjectRepository;

  /// 学科・科目の追加・修正・削除ができるか。学生は false（閲覧だけ）
  final bool canManage;

  /// 科目の作成・編集で選べる学科名を返す。省略すると自由入力
  final Future<List<String>> Function()? loadDepartments;

  @override
  State<CourseSubjectScreen> createState() => _CourseSubjectScreenState();
}

class _CourseSubjectScreenState extends State<CourseSubjectScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() {
      // 指で動かしている途中ではなく、切り替えが決まってから画面を替える
      if (!_tabs.indexIsChanging && mounted) setState(() {});
    });

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('学科・科目'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(key: kCourseSubjectCourseTabKey, text: '学科'),
            Tab(key: kCourseSubjectSubjectTabKey, text: '授業科目'),
          ],
        ),
      ),
      body: _tabs.index == 0
          ? CourseListScreen(
              key: const ValueKey('course_subject_course'),
              repository: widget.classRepository,
              canManage: widget.canManage,
              embedded: true,
            )
          : SubjectListScreen(
              key: const ValueKey('course_subject_subject'),
              repository: widget.subjectRepository,
              canManage: widget.canManage,
              loadDepartments: widget.loadDepartments,
              loadTeachers: widget.loadTeachers,
              embedded: true,
            ),
    );
  }
}
