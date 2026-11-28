import 'attendance_rules.dart';
import 'records.dart';

/// 出席簿に載せる学生1人
class AttendanceSheetStudent {
  const AttendanceSheetStudent({required this.id, required this.name});

  final String id;
  final String name;
}

/// 出席簿の1行（学生1人）。日付ごとの出欠と、いちばん右の合計の列に出す集計を持つ。
class AttendanceSheetRow {
  const AttendanceSheetRow({
    required this.student,
    required this.byDate,
    required this.tally,
  });

  final AttendanceSheetStudent student;

  /// 日付（[dateKey]）→ その日の出欠（時限の順）。その日に記録が無ければキーが無い
  final Map<String, List<AttendanceStatus>> byDate;

  /// 出席設定の換算ルールで数えた集計
  final AttendanceTally tally;

  /// 出席合計（出席と記録された回数）
  int get presentTotal => tally.present;

  /// 欠席合計（欠席と記録された回数。欠課からの換算は含まない）
  int get absentTotal => tally.absent;

  /// 欠課合計（欠課と記録された回数。遅刻・早退からの換算は含まない）
  int get shortageTotal => tally.shortage;

  /// 遅早合計（遅刻と早退を合わせた回数）
  int get lateEarlyTotal => tally.late + tally.earlyLeave;

  /// 換算欠席日数（欠席に、欠課・遅刻・早退を出席設定で換算した分を足した日数。公欠は含まない）
  double get convertedAbsences => tally.convertedAbsences;
}

/// 科目の出席簿。縦軸が所属学生、横軸が開講日付。
///
/// 最後の列には、出席合計・欠席合計・欠課合計・遅早合計・換算欠席日数を出す（[AttendanceSheetRow]）。
class AttendanceSheet {
  const AttendanceSheet({
    required this.title,
    required this.dates,
    required this.rows,
    required this.rules,
  });

  /// 見出し（例: 「IS1A ・ 情報処理」）
  final String title;

  /// 開講日（古い順）
  final List<DateTime> dates;

  /// 学生ごとの行（渡された学生の順）
  final List<AttendanceSheetRow> rows;
  final AttendanceRules rules;
}

/// 出欠1回分を、表のマスに入れる1文字にする。公欠は「公」（欠席には数えない）
String attendanceStatusMark(AttendanceStatus status) => switch (status) {
      AttendanceStatus.present => '出',
      AttendanceStatus.absent => '欠',
      AttendanceStatus.shortage => '課',
      AttendanceStatus.late => '遅',
      AttendanceStatus.earlyLeave => '早',
      AttendanceStatus.excused => '公',
    };

/// 出席簿を作る。
///
/// - 開講日: [scheduledDates]（時間割に入っている、その科目の授業の日）と、出欠が記録された日を合わせる。
///   同じ日は1つにまとめる
/// - 出欠: [classId]・[subjectId] の記録だけを使う。同じ日に複数の時限があれば、時限の順に並べる
/// - 集計は [rules] の換算ルールで数える（公欠は欠席・欠課・遅刻・早退のどれにも数えない）
AttendanceSheet buildAttendanceSheet({
  required String title,
  required String classId,
  required String subjectId,
  required List<AttendanceSheetStudent> students,
  required Iterable<AttendanceRecord> records,
  required Iterable<DateTime> scheduledDates,
  required AttendanceRules rules,
}) {
  final studentIds = {for (final s in students) s.id};
  final relevant = [
    for (final record in records)
      if (record.classId == classId &&
          record.subjectId == subjectId &&
          studentIds.contains(record.studentId))
        record,
  ]..sort((a, b) => a.period.compareTo(b.period));

  final dateByKey = <String, DateTime>{};
  for (final date in [...scheduledDates, ...relevant.map((r) => r.date)]) {
    final day = DateTime(date.year, date.month, date.day);
    dateByKey.putIfAbsent(dateKey(day), () => day);
  }
  final dates = dateByKey.values.toList()..sort();

  final rows = <AttendanceSheetRow>[];
  for (final student in students) {
    final mine = [
      for (final record in relevant)
        if (record.studentId == student.id) record,
    ];
    final byDate = <String, List<AttendanceStatus>>{};
    for (final record in mine) {
      byDate.putIfAbsent(dateKey(record.date), () => []).add(record.status);
    }
    rows.add(
      AttendanceSheetRow(
        student: student,
        byDate: byDate,
        tally: AttendanceTally.of(mine, rules),
      ),
    );
  }
  return AttendanceSheet(title: title, dates: dates, rows: rows, rules: rules);
}
