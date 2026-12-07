import 'subject.dart';

/// 授業科目をCSV文字列に変換する（授業科目出力機能用）。
///
/// 1行目はヘッダー。カンマ・ダブルクォート・改行を含む値はRFC 4180に従ってエスケープする。
String subjectsToCsv(Iterable<Subject> subjects) {
  final rows = <List<String>>[
    ['科目ID', '科目名', '学期', '学年', '学科名', '単位'],
    for (final s in subjects)
      [
        s.id,
        s.name,
        s.term.label,
        s.isCommon ? '共通' : '${s.grade}',
        s.department,
        s.credits?.toString() ?? '',
      ],
  ];
  return rows.map((row) => row.map(_escape).join(',')).join('\r\n');
}

String _escape(String value) {
  // Prefix formula-like cells before CSV quoting so spreadsheets treat them as text.
  // Include leading whitespace and BOM, which some spreadsheet apps ignore.
  final safeValue = RegExp(r'^[\s\uFEFF]*[=+\-@]').hasMatch(value)
      ? "'$value"
      : value;
  if (RegExp(r'[",\r\n]').hasMatch(safeValue)) {
    return '"${safeValue.replaceAll('"', '""')}"';
  }
  return safeValue;
}
