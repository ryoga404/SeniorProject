import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'attendance_pdf.dart' show AttendancePdfFonts;
import 'grade_scale.dart';
import 'records.dart';

/// 個人の成績表の1行（科目名・評価）
class GradeReportRow {
  const GradeReportRow({
    required this.term,
    required this.subjectName,
    required this.evaluation,
  });

  /// 学期（前期・後期）
  final String term;
  final String subjectName;

  /// 評価（秀・優・良・可・不可）
  final String evaluation;
}

/// [grades] から成績表の行を作る。学期の順（[kGradeTerms]）→ 科目名の順に並べ、
/// 点数は成績設定の換算表 [scale] で評価（秀〜不可）にする。点数そのものは載せない。
///
/// [subjectNames] は科目ID→科目名。見つからない科目はIDをそのまま出す
List<GradeReportRow> buildGradeReportRows({
  required Iterable<GradeRecord> grades,
  required Map<String, String> subjectNames,
  required GradeScale scale,
}) {
  int termOrder(String term) {
    final index = kGradeTerms.indexOf(term);
    return index < 0 ? kGradeTerms.length : index;
  }

  final rows = [
    for (final grade in grades)
      GradeReportRow(
        term: grade.term,
        subjectName: subjectNames[grade.subjectId] ?? grade.subjectId,
        evaluation: scale.evaluate(grade.score),
      ),
  ];
  rows.sort((a, b) {
    final byTerm = termOrder(a.term).compareTo(termOrder(b.term));
    return byTerm != 0 ? byTerm : a.subjectName.compareTo(b.subjectName);
  });
  return rows;
}

/// 成績表のファイル名（例: 成績表_山田_太郎.pdf）。ファイル名に使えない文字は「_」にする
String gradeReportPdfFileName(String studentName) {
  final safe = studentName.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  return '成績表_$safe.pdf';
}

/// 個人の成績表をPDFにする（A4縦。科目名と評価の一覧）。
///
/// 見出しに氏名（あれば学籍番号・クラス名）を出し、表は 学期・科目名・評価 の3列。
/// 成績が1件も無いときは、その旨を出す
Future<Uint8List> buildGradeReportPdf({
  required String studentName,
  String? studentNumber,
  String? className,
  required List<GradeReportRow> rows,
  required AttendancePdfFonts fonts,
  DateTime? now,
}) async {
  final printedAt = now ?? DateTime.now();
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    title: '成績表 $studentName',
  );

  final detail = [
    if (studentNumber != null && studentNumber.isNotEmpty) '学籍番号 $studentNumber',
    if (className != null && className.isNotEmpty) className,
  ].join('　');

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            '成績表',
            style: pw.TextStyle(font: fonts.bold, fontSize: 20),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            studentName,
            style: pw.TextStyle(font: fonts.bold, fontSize: 14),
          ),
          if (detail.isNotEmpty)
            pw.Text(detail, style: const pw.TextStyle(fontSize: 10)),
          pw.SizedBox(height: 4),
          pw.Text(
            '出力日 ${printedAt.year}/${printedAt.month}/${printedAt.day}',
            style: const pw.TextStyle(fontSize: 9),
          ),
          pw.SizedBox(height: 12),
        ],
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          '${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 8),
        ),
      ),
      build: (context) => [
        if (rows.isEmpty)
          pw.Text('成績が登録されていません')
        else
          pw.TableHelper.fromTextArray(
            headers: const ['学期', '科目名', '評価'],
            data: [
              for (final row in rows) [row.term, row.subjectName, row.evaluation],
            ],
            headerStyle: pw.TextStyle(font: fonts.bold, fontSize: 11),
            cellStyle: const pw.TextStyle(fontSize: 11),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.center,
            },
            border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.5),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            columnWidths: {
              0: const pw.FixedColumnWidth(60),
              1: const pw.FlexColumnWidth(),
              2: const pw.FixedColumnWidth(70),
            },
          ),
      ],
    ),
  );
  return doc.save();
}
