import 'package:flutter/material.dart';

/// ホーム画面にボタンとして並ぶ機能。
///
/// 機能を増やすときは、ここに値を足して、ホーム画面の遷移先（HomeScreen._screenFor）を
/// 追加する。設定画面（機能追加）の有効／無効トグルは自動で増える。
/// 宣言順がそのままホーム画面・設定画面での並び順になる。
///
/// [userCreate]（ユーザー作成）は、ユーザーを作れるロール（管理者・教員（上位）・教員（通常））にだけ
/// 機能追加の切り替えに出る（HomeScreen._featureVisibleTo）。
enum AppFeature {
  timetable(label: '時間割', icon: Icons.calendar_month_outlined),
  subject(label: '学科・科目', icon: Icons.menu_book_outlined),
  schoolClass(label: 'クラス', icon: Icons.groups_outlined),
  applications(label: '各種申請', icon: Icons.description_outlined),
  academicRecords(label: '出席・成績', icon: Icons.assessment_outlined),
  userCreate(label: 'ユーザー作成', icon: Icons.person_add_outlined);

  const AppFeature({required this.label, required this.icon});

  final String label;
  final IconData icon;
}
