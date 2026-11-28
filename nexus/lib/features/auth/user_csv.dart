import 'dart:convert';
import 'dart:typed_data';

import 'auth_repository.dart';
import 'user.dart';

/// 一括登録に使うCSVの大きさ・行数の上限
const int kMaxStudentCsvBytes = 2 * 1024 * 1024;
const int kMaxStudentCsvRows = 1000;

/// 学生の一括登録CSVのヘッダー（この順に並べたテンプレートを出す）。
///
/// 必須でない列は [kStudentCsvOptionalHeaders]。列の並び順は自由で、ヘッダーの名前で読み取る。
const List<String> kStudentCsvHeaders = [
  '姓',
  '名',
  'せい',
  'めい',
  '学籍番号',
  '性別',
  '生年月日',
  '住所',
  '電話番号1',
  '電話番号2',
  'メールアドレス',
  '学校配布メール1',
  '学校配布メール2',
  '連絡用メール',
];

/// 空でもよい列（電話番号1は固定電話、学校配布メール・連絡用メールは任意）
const Set<String> kStudentCsvOptionalHeaders = {
  '電話番号1',
  '学校配布メール1',
  '学校配布メール2',
  '連絡用メール',
};

/// ヘッダーの別名（画面の項目名のままでも読めるように）
const Map<String, String> _headerAliases = {
  '電話番号①': '電話番号1',
  '電話番号②': '電話番号2',
  '学校配布メールアドレス①': '学校配布メール1',
  '学校配布メールアドレス②': '学校配布メール2',
  '連絡用メールアドレス': '連絡用メール',
  '姓（ふりがな）': 'せい',
  '名（ふりがな）': 'めい',
};

/// CSVの1行（学生1人）の読み取り結果。[user] か [error] のどちらかが入る
class StudentCsvRow {
  const StudentCsvRow.valid({required this.line, required NewUser this.user})
      : error = null;

  const StudentCsvRow.invalid({required this.line, required String this.error})
      : user = null;

  /// ファイル内の行番号（ヘッダーが1行目）
  final int line;

  final NewUser? user;
  final String? error;

  bool get isValid => user != null;

  /// 画面に出す名前（読み取れなければ行番号）
  String get label => user == null ? '$line行目' : '${user!.lastName} ${user!.firstName}';
}

/// CSV全体の読み取り結果。ファイルそのものが読めないときは [fatalError]
class StudentCsvResult {
  const StudentCsvResult({this.rows = const [], this.fatalError});

  final List<StudentCsvRow> rows;
  final String? fatalError;

  List<StudentCsvRow> get validRows => [
        for (final row in rows)
          if (row.isValid) row,
      ];

  List<StudentCsvRow> get errorRows => [
        for (final row in rows)
          if (!row.isValid) row,
      ];
}

/// ひな形のCSV（ヘッダーだけ。Excel で文字化けしないよう BOM 付きの UTF-8）。
///
/// 見本の行は入れない（消し忘れたまま登録されないように）
Uint8List studentCsvTemplateBytes() =>
    Uint8List.fromList(utf8.encode('﻿${kStudentCsvHeaders.join(',')}\r\n'));

/// 選んだファイルの中身を読む。大きすぎる・UTF-8 でないときは [StudentCsvResult.fatalError]
StudentCsvResult parseStudentCsvBytes(Uint8List bytes) {
  if (bytes.length > kMaxStudentCsvBytes) {
    return StudentCsvResult(
      fatalError:
          'ファイルが大きすぎます（${kMaxStudentCsvBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return const StudentCsvResult(
      fatalError: '文字コードを読み取れません。UTF-8のCSVとして保存し直してください',
    );
  }
  return parseStudentCsv(text);
}

/// 学生の一括登録CSVを読み、1行ずつ入力チェックする。
///
/// 1行目はヘッダー（列の順番は自由）。登録できるのは学生だけなので、役割の列はない。
/// 入力チェックは、画面から1人ずつ作るときと同じ（[validateNewUser]）。
/// ファイルの中で、メールアドレス・学籍番号が重なっている行はエラーにする
/// （すでに登録されているものとの重複は、登録するときに分かる）
StudentCsvResult parseStudentCsv(String source) {
  final text = source.startsWith('﻿') ? source.substring(1) : source;
  final records = _parseCsv(text);
  if (records.isEmpty) {
    return const StudentCsvResult(fatalError: 'CSVが空です');
  }

  // ヘッダー → 列の位置
  final columns = <String, int>{};
  final header = records.first.cells;
  for (var i = 0; i < header.length; i++) {
    final raw = header[i].trim();
    final name = _headerAliases[raw] ?? raw;
    if (kStudentCsvHeaders.contains(name)) columns.putIfAbsent(name, () => i);
  }
  final missing = [
    for (final name in kStudentCsvHeaders)
      if (!kStudentCsvOptionalHeaders.contains(name) && !columns.containsKey(name))
        name,
  ];
  if (missing.isNotEmpty) {
    return StudentCsvResult(
      fatalError: '1行目のヘッダーに次の列がありません: ${missing.join('・')}',
    );
  }

  final body = records.skip(1).toList();
  if (body.isEmpty) {
    return const StudentCsvResult(fatalError: '学生のデータがありません（ヘッダーだけです）');
  }
  if (body.length > kMaxStudentCsvRows) {
    return StudentCsvResult(
      fatalError: '一度に登録できるのは$kMaxStudentCsvRows人までです（${body.length}行あります）',
    );
  }

  String cell(List<String> cells, String name) {
    final index = columns[name];
    if (index == null || index >= cells.length) return '';
    return cells[index].trim();
  }

  final seenEmails = <String, int>{};
  final seenNumbers = <String, int>{};
  final rows = <StudentCsvRow>[];

  for (final record in body) {
    final c = record.cells;
    final gender = switch (cell(c, '性別')) {
      '男' => '男性',
      '女' => '女性',
      final other => other,
    };
    final user = NewUser(
      role: UserRole.student,
      email: cell(c, 'メールアドレス'),
      lastName: cell(c, '姓'),
      firstName: cell(c, '名'),
      lastNameKana: cell(c, 'せい'),
      firstNameKana: cell(c, 'めい'),
      number: cell(c, '学籍番号'),
      gender: gender,
      // 2005/04/01・2005-04-01 のような書き方でも読めるよう、数字だけにする
      birthDate: cell(c, '生年月日').replaceAll(RegExp(r'[^0-9]'), ''),
      address: cell(c, '住所'),
      phone1: cell(c, '電話番号1'),
      phone2: cell(c, '電話番号2'),
      schoolEmail1: cell(c, '学校配布メール1'),
      schoolEmail2: cell(c, '学校配布メール2'),
      contactEmail: cell(c, '連絡用メール'),
    );

    String? error;
    try {
      validateNewUser(user);
    } on InvalidUserInputException catch (e) {
      error = e.message;
    }
    if (error == null) {
      final emailKey = user.email.trim().toLowerCase();
      final numberKey = user.number.trim();
      final emailLine = seenEmails[emailKey];
      final numberLine = seenNumbers[numberKey];
      if (emailLine != null) {
        error = 'メールアドレスが$emailLine行目と重複しています';
      } else if (numberLine != null) {
        error = '学籍番号が$numberLine行目と重複しています';
      } else {
        seenEmails[emailKey] = record.line;
        seenNumbers[numberKey] = record.line;
      }
    }
    rows.add(
      error == null
          ? StudentCsvRow.valid(line: record.line, user: user)
          : StudentCsvRow.invalid(line: record.line, error: error),
    );
  }
  return StudentCsvResult(rows: rows);
}

/// CSV（RFC 4180）を、行ごとの列に分ける。ダブルクォートで囲んだ中のカンマ・改行・`""` に対応する。
///
/// 空行は捨てるが、行番号（1始まり。ヘッダーが1行目）は元のファイルのまま持つ
List<({int line, List<String> cells})> _parseCsv(String text) {
  final records = <({int line, List<String> cells})>[];
  var cells = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var line = 1;
  var recordLine = 1;

  void endRecord() {
    cells.add(field.toString());
    field.clear();
    if (cells.any((c) => c.trim().isNotEmpty)) {
      records.add((line: recordLine, cells: cells));
    }
    cells = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        if (ch == '\n') line++;
        field.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      cells.add(field.toString());
      field.clear();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRecord();
      line++;
      recordLine = line;
    } else {
      field.write(ch);
    }
  }
  // 最後の行に改行が無いとき
  if (field.isNotEmpty || cells.isNotEmpty) endRecord();
  return records;
}
