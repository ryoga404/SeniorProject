import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart' show PdfGoogleFonts;

import 'attendance_rules.dart' show formatAbsenceDays;
import 'attendance_sheet.dart';
import 'records.dart' show dateKey;

/// PDFに使う日本語フォント（標準のフォントには日本語が入っていないため必要）。
class AttendancePdfFonts {
  const AttendancePdfFonts({required this.regular, required this.bold});

  final pw.Font regular;
  final pw.Font bold;

  /// アプリに同梱するフォント（オフラインでもPDFを出せる。置き方は assets/fonts/README.md）
  static const String bundledRegularAsset = 'assets/fonts/NotoSansJP-Regular.ttf';
  static const String bundledBoldAsset = 'assets/fonts/NotoSansJP-Bold.ttf';

  /// 読み込み済みのフォント（成功したときだけ記憶する。失敗は次回もやり直す）
  static Future<AttendancePdfFonts>? _cached;

  /// 日本語フォントを読み込む。同梱フォント（[bundledRegularAsset] / [bundledBoldAsset]）を先に使い、
  /// 無ければ Noto Sans JP をネットから取得する（初回はインターネット接続が必要）。
  /// どちらもできなければ例外を投げるので、呼び出し側でメッセージを出す
  static Future<AttendancePdfFonts> load() {
    final cached = _cached ??= _loadUncached();
    // 失敗した結果を記憶しない（オンラインに戻ったあとに再試行できるように）
    cached.then<void>((_) {}, onError: (Object _) {
      if (identical(_cached, cached)) _cached = null;
    });
    return cached;
  }

  static Future<AttendancePdfFonts> _loadUncached() async {
    try {
      final regular = await rootBundle.load(bundledRegularAsset);
      final bold = await rootBundle.load(bundledBoldAsset);
      return AttendancePdfFonts(
        regular: pw.Font.ttf(regular),
        bold: pw.Font.ttf(bold),
      );
    } catch (_) {
      // 同梱していない。ネットから取得する
    }
    final regular = await PdfGoogleFonts.notoSansJPRegular();
    final bold = await PdfGoogleFonts.notoSansJPBold();
    return AttendancePdfFonts(regular: regular, bold: bold);
  }
}

/// PDFの1つの表に並べる開講日の最大数（超えると表を縦に分ける）
const int kPdfDatesPerTable = 24;

/// 出席簿のファイル名（例: 出席簿_IS1A_情報処理.pdf）。ファイル名に使えない文字は「_」にする
String attendancePdfFileName(String className, String subjectName) {
  String safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  return '出席簿_${safe(className)}_${safe(subjectName)}.pdf';
}

/// 出席簿をPDFにする（A4横。学生が縦、開講日が横、いちばん右に各合計）。
///
/// 開講日が [kPdfDatesPerTable] を超えるときは表を縦に分け、各合計は最後の表の右端に出す。
/// 学生が多いときは次のページに続ける
Future<Uint8List> buildAttendancePdf(
  AttendanceSheet sheet, {
  required AttendancePdfFonts fonts,
  DateTime? now,
}) async {
  final printedAt = now ?? DateTime.now();
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    title: '出席簿 ${sheet.title}',
  );

  const fontSize = 8.0;

  // 開講日が多いときは、1枚の幅に収まる日数ごとに表を縦に分ける。
  // 各表の左は学生、各合計は最後の表のいちばん右に出す
  final dateChunks = <List<DateTime>>[];
  for (var i = 0; i < sheet.dates.length; i += kPdfDatesPerTable) {
    final end = i + kPdfDatesPerTable;
    dateChunks.add(
      sheet.dates.sublist(i, end > sheet.dates.length ? sheet.dates.length : end),
    );
  }
  if (dateChunks.isEmpty) dateChunks.add(const []);

  pw.Widget tableFor(List<DateTime> dates, {required bool last}) {
    final headers = <String>[
      '学生',
      for (final d in dates) '${d.month}/${d.day}',
      if (last) ...['出席\n合計', '欠席\n合計', '欠課\n合計', '遅早\n合計', '換算欠席\n日数'],
    ];
    final data = <List<String>>[
      for (final row in sheet.rows)
        [
          row.student.name,
          for (final d in dates)
            (row.byDate[dateKey(d)] ?? const []).map(attendanceStatusMark).join(),
          if (last) ...[
            '${row.presentTotal}',
            '${row.absentTotal}',
            '${row.shortageTotal}',
            '${row.lateEarlyTotal}',
            formatAbsenceDays(row.convertedAbsences),
          ],
        ],
    ];
    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: data,
      headerStyle: pw.TextStyle(font: fonts.bold, fontSize: fontSize),
      cellStyle: const pw.TextStyle(fontSize: fontSize),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
      cellAlignment: pw.Alignment.center,
      cellAlignments: {0: pw.Alignment.centerLeft},
      border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.4),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      columnWidths: {0: const pw.FixedColumnWidth(90)},
    );
  }

  final rules = sheet.rules;
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            '出席簿  ${sheet.title}',
            style: pw.TextStyle(font: fonts.bold, fontSize: 14),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            '遅刻・早退${rules.lateEarlyPerShortage}回で1欠課、'
            '欠課${rules.shortagePerAbsence}回で1欠席、換算欠席は小数第2位まで（公欠は数えない）　'
            '出力日 ${printedAt.year}/${printedAt.month}/${printedAt.day}',
            style: const pw.TextStyle(fontSize: 8),
          ),
          pw.SizedBox(height: 6),
        ],
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          '出=出席 欠=欠席 課=欠課 遅=遅刻 早=早退 公=公欠　'
          '${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 7),
        ),
      ),
      build: (context) => [
        if (sheet.rows.isEmpty)
          pw.Text('所属している学生がいません')
        else
          for (var i = 0; i < dateChunks.length; i++) ...[
            if (i > 0) pw.SizedBox(height: 12),
            tableFor(dateChunks[i], last: i == dateChunks.length - 1),
          ],
      ],
    ),
  );
  return doc.save();
}
