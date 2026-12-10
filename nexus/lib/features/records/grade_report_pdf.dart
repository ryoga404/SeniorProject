import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../settings/academic_config.dart';
import '../subject/subject.dart';
import 'attendance_pdf.dart' show AttendancePdfFonts;
import 'attendance_rules.dart';
import 'grade_scale.dart';
import 'records.dart';

/// 成績表のヘッダーに出す学生の情報
class GradeReportStudent {
  const GradeReportStudent({
    required this.name,
    this.number,
    this.department,
    this.birthDate,
    this.className,
  });

  /// 氏名
  final String name;

  /// 学籍番号
  final String? number;

  /// 学科名
  final String? department;

  /// 生年月日の表示（例: 2005年4月1日）
  final String? birthDate;

  /// クラス名
  final String? className;
}

/// 個人の成績表の1行（学年・科目・単位・評価）。学年の名前は設定したもの（1年・初級など）
class GradeReportRow {
  const GradeReportRow({
    required this.term,
    required this.subjectName,
    required this.evaluation,
    this.grade = kCommonGrade,
    this.credits,
  });

  /// 学期（前期・後期）。表には出さず、並び順にだけ使う
  final String term;
  final String subjectName;

  /// 評価（成績設定の換算表による表示。例: 秀・優・良・可・不可、5・4・3・2・1 など）
  final String evaluation;

  /// 科目の学年（1〜[kMaxGrade]、共通は [kCommonGrade]）
  final int grade;

  /// 単位数。科目に登録されていなければ null（表では「-」）
  final int? credits;
}

/// 学年ごとの出欠の集計（成績表のフッターに出す）
class GradeReportAttendance {
  const GradeReportAttendance({
    required this.grade,
    required this.shortage,
    required this.lateEarly,
    required this.convertedAbsences,
  });

  /// 学年（1〜[kMaxGrade]、どの学年にも決められないものは [kCommonGrade]）
  final int grade;

  /// 欠課合計（記録された欠課の回数）
  final int shortage;

  /// 遅早合計（遅刻と早退を合わせた回数）
  final int lateEarly;

  /// 換算欠席日数（出席設定の換算ルールで数えた日数。公欠は含まない）
  final double convertedAbsences;
}

/// 学年の並び順。1年→…→最大学年の順で、共通は最後（学年の数は設定で変わるので、十分大きい値にする）
int _gradeOrder(int grade) => grade == kCommonGrade ? 1 << 30 : grade;

/// [grades] から成績表の行を作る。学年 → 学期の順（[kGradeTerms]）→ 科目名の順に並べ、
/// 点数は成績設定の換算表 [scale] で評価する。点数そのものは載せない。
///
/// [subjectNames] は科目ID→科目名。見つからない科目はIDをそのまま出す。
/// [subjects]（科目ID→科目）があれば、学年と単位数も科目から引く（見つからなければ共通・単位なし）
List<GradeReportRow> buildGradeReportRows({
  required Iterable<GradeRecord> grades,
  required Map<String, String> subjectNames,
  required GradeScale scale,
  Map<String, Subject> subjects = const {},
}) {
  // 旧データの「前期」も新しいキーも、設定した学期の順に並べる
  int termOrder(String term) => AcademicSettings.current.termIndex(term);

  final rows = [
    for (final grade in grades)
      GradeReportRow(
        term: grade.term,
        subjectName: subjectNames[grade.subjectId] ?? grade.subjectId,
        evaluation: scale.evaluate(grade.score),
        grade: subjects[grade.subjectId]?.grade ?? kCommonGrade,
        credits: subjects[grade.subjectId]?.credits,
      ),
  ];
  rows.sort((a, b) {
    final byGrade = _gradeOrder(a.grade).compareTo(_gradeOrder(b.grade));
    if (byGrade != 0) return byGrade;
    final byTerm = termOrder(a.term).compareTo(termOrder(b.term));
    return byTerm != 0 ? byTerm : a.subjectName.compareTo(b.subjectName);
  });
  return rows;
}

/// [records] を学年ごとに数えて、成績表のフッターに出す集計を作る（学年の順。記録のない学年は出さない）。
///
/// 記録の学年は、その記録のクラスの学年（[classGrades]：クラスID→学年）を先に使い、
/// 無ければ科目の学年（[subjects]）、それも決められなければ [kCommonGrade] にする。
/// 数え方は出席簿と同じ（[rules] の換算ルール）
List<GradeReportAttendance> buildGradeReportAttendance({
  required Iterable<AttendanceRecord> records,
  required AttendanceRules rules,
  Map<String, int> classGrades = const {},
  Map<String, Subject> subjects = const {},
}) {
  int gradeOf(AttendanceRecord record) {
    final byClass = classGrades[record.classId];
    if (byClass != null && byClass >= 1) return byClass;
    return subjects[record.subjectId]?.grade ?? kCommonGrade;
  }

  final byGrade = <int, List<AttendanceRecord>>{};
  for (final record in records) {
    byGrade.putIfAbsent(gradeOf(record), () => []).add(record);
  }
  final grades = byGrade.keys.toList()
    ..sort((a, b) => _gradeOrder(a).compareTo(_gradeOrder(b)));
  return [
    for (final grade in grades)
      () {
        final tally = AttendanceTally.of(byGrade[grade]!, rules);
        return GradeReportAttendance(
          grade: grade,
          shortage: tally.shortage,
          lateEarly: tally.late + tally.earlyLeave,
          convertedAbsences: tally.convertedAbsences,
        );
      }(),
  ];
}

/// 成績表のファイル名（例: 成績表_山田_太郎.pdf）。ファイル名に使えない文字は「_」にする
String gradeReportPdfFileName(String studentName) {
  final safe = studentName.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  return '成績表_$safe.pdf';
}

/// 値が無いときの表示
const String _kBlank = '-';

String _orBlank(String? value) =>
    value == null || value.trim().isEmpty ? _kBlank : value.trim();

/// 個人の成績表をPDFにする（A4縦）。
///
/// - ヘッダー: 学籍番号・氏名・学科・生年月日・クラス
/// - ボディ（表）: 学年・科目・単位・評価
/// - フッター: 学年ごとの欠課合計・遅早合計・換算欠席日数（[attendance]）
///
/// 成績が1件も無いときは、その旨を出す
Future<Uint8List> buildGradeReportPdf({
  required GradeReportStudent student,
  required List<GradeReportRow> rows,
  List<GradeReportAttendance> attendance = const [],
  required AttendancePdfFonts fonts,
  DateTime? now,
}) async {
  final printedAt = now ?? DateTime.now();
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    title: '成績表 ${student.name}',
  );

  final border = pw.TableBorder.all(color: PdfColors.grey600, width: 0.5);
  const headerDecoration = pw.BoxDecoration(color: PdfColors.grey300);

  pw.Widget infoTable() => pw.TableHelper.fromTextArray(
    headers: const ['学籍番号', '氏名', '学科', '生年月日', 'クラス'],
    data: [
      [
        _orBlank(student.number),
        student.name,
        _orBlank(student.department),
        _orBlank(student.birthDate),
        _orBlank(student.className),
      ],
    ],
    headerStyle: pw.TextStyle(font: fonts.bold, fontSize: 9),
    cellStyle: const pw.TextStyle(fontSize: 11),
    headerDecoration: headerDecoration,
    cellAlignment: pw.Alignment.center,
    border: border,
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
    columnWidths: {
      0: const pw.FlexColumnWidth(2),
      1: const pw.FlexColumnWidth(2.5),
      2: const pw.FlexColumnWidth(3),
      3: const pw.FlexColumnWidth(2.5),
      4: const pw.FlexColumnWidth(2),
    },
  );

  pw.Widget attendanceTable() {
    if (attendance.isEmpty) {
      return pw.Text(
        '出欠の記録はありません',
        style: const pw.TextStyle(fontSize: 9),
      );
    }
    return pw.TableHelper.fromTextArray(
      headers: const ['学年', '欠課合計', '遅早合計', '換算欠席日数'],
      data: [
        for (final item in attendance)
          [
            subjectGradeLabel(item.grade),
            '${item.shortage}',
            '${item.lateEarly}',
            formatAbsenceDays(item.convertedAbsences),
          ],
      ],
      headerStyle: pw.TextStyle(font: fonts.bold, fontSize: 9),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: headerDecoration,
      cellAlignment: pw.Alignment.center,
      border: border,
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
    );
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                '成績表',
                style: pw.TextStyle(font: fonts.bold, fontSize: 20),
              ),
              pw.Text(
                '出力日 ${printedAt.year}/${printedAt.month}/${printedAt.day}',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          infoTable(),
          pw.SizedBox(height: 12),
        ],
      ),
      footer: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(height: 8),
          attendanceTable(),
          pw.SizedBox(height: 4),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ),
        ],
      ),
      build: (context) => [
        if (rows.isEmpty)
          pw.Text('成績が登録されていません')
        else
          pw.TableHelper.fromTextArray(
            headers: const ['学年', '科目', '単位', '評価'],
            data: [
              for (final row in rows)
                [
                  subjectGradeLabel(row.grade),
                  row.subjectName,
                  row.credits?.toString() ?? _kBlank,
                  row.evaluation,
                ],
            ],
            headerStyle: pw.TextStyle(font: fonts.bold, fontSize: 11),
            cellStyle: const pw.TextStyle(fontSize: 11),
            headerDecoration: headerDecoration,
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.center,
              3: pw.Alignment.center,
            },
            border: border,
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            columnWidths: {
              0: const pw.FixedColumnWidth(60),
              1: const pw.FlexColumnWidth(),
              2: const pw.FixedColumnWidth(55),
              3: const pw.FixedColumnWidth(70),
            },
          ),
      ],
    ),
  );
  return doc.save();
}
