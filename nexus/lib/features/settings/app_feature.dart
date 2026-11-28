import 'package:flutter/material.dart';

/// ホーム画面にボタンとして並ぶ機能。
///
/// 機能を増やすときは、ここに値を足して、ホーム画面の遷移先（HomeScreen._screenFor）を
/// 追加する。設定画面の有効／無効トグルは自動で増える。
/// 宣言順がそのままホーム画面・設定画面での並び順になる。
enum AppFeature {
  timetable(label: '時間割', icon: Icons.calendar_month_outlined),
  subject(label: '科目', icon: Icons.menu_book_outlined),
  schoolClass(label: 'クラス', icon: Icons.groups_outlined),
  course(label: '学科', icon: Icons.school_outlined),
  applications(label: '各種申請', icon: Icons.description_outlined),
  academicRecords(label: '出席・成績', icon: Icons.assessment_outlined);

  const AppFeature({required this.label, required this.icon});

  final String label;
  final IconData icon;
}
