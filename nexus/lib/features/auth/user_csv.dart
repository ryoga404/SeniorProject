import 'dart:convert';
import 'dart:typed_data';

import 'address_parts.dart';
import 'auth_repository.dart';
import 'user.dart';

/// 一括登録に使うCSVの大きさ・行数の上限
const int kMaxStudentCsvBytes = 2 * 1024 * 1024;
const int kMaxStudentCsvRows = 1000;

/// ヘッダー（列名）。ユーザー作成画面（単一ユーザー）の入力項目の名前に合わせ、
/// 必須の列には「必須」、空でよい列には「任意」と列名の中に書いてある。
const String kCsvLastName = '姓（必須）';
const String kCsvFirstName = '名（必須）';
const String kCsvLastKana = 'せい（必須・ふりがな・自動入力、編集可）';
const String kCsvFirstKana = 'めい（必須・ふりがな・自動入力、編集可）';
const String kCsvNumber = '学籍番号（必須）';
const String kCsvGender = '性別（必須）';
const String kCsvBirthDate = '生年月日（必須・8桁・例: 20050401）';

/// 住所は「郵便番号・都道府県・市区町村・番地以降」の4列に分ける。読み取りのときに1つの住所に合体させる
/// （郵便番号から住所を自動で入れるのはアプリの画面だけ。CSVではどの列も自分で記入する）
const String kCsvPostalCode = '郵便番号（必須・数字7桁・例: 3730000）';
const String kCsvPrefecture = '都道府県（必須）';
const String kCsvCity = '市区町村（必須）';
const String kCsvAddressRest = '番地以降の住所（必須・建物名を含む）';

/// 以前のひな形の「住所」1列。今のひな形には無いが、古いCSVを読めるように残している（この列だけのときはそのまま住所にする）
const String kCsvAddress = '住所（必須・住民票に登録されている所在地）';
const String kCsvPhone1 = '電話番号①（固定電話・任意）';
const String kCsvPhone2 = '電話番号②（必須・携帯電話）';
const String kCsvEmail = 'メールアドレス（必須・ログインID・認証コードの送り先）';
const String kCsvSchoolEmail1 = 'メールアドレス（任意）';
const String kCsvSchoolEmail2 = 'メールアドレス２（任意）';
const String kCsvContactEmail = '予備メールアドレス（個人・任意）';

/// 学生の一括登録CSVのヘッダー（この順に並べたテンプレートを出す）。
///
/// 必須でない列は [kStudentCsvOptionalHeaders]。列の並び順は自由で、ヘッダーの名前で読み取る。
const List<String> kStudentCsvHeaders = [
  kCsvLastName,
  kCsvFirstName,
  kCsvLastKana,
  kCsvFirstKana,
  kCsvNumber,
  kCsvGender,
  kCsvBirthDate,
  kCsvPostalCode,
  kCsvPrefecture,
  kCsvCity,
  kCsvAddressRest,
  kCsvPhone1,
  kCsvPhone2,
  kCsvEmail,
  kCsvSchoolEmail1,
  kCsvSchoolEmail2,
  kCsvContactEmail,
];

/// 空でもよい列（電話番号①は固定電話、学校配布メール・連絡用メールは任意）
const Set<String> kStudentCsvOptionalHeaders = {
  kCsvPhone1,
  kCsvSchoolEmail1,
  kCsvSchoolEmail2,
  kCsvContactEmail,
};

/// ヘッダーの別名。以前のひな形の短い列名や、注意書きを省いた項目名でも読めるように、
/// 正式な列名（画面の項目名）へ読み替える
const Map<String, String> _headerAliases = {
  '姓': kCsvLastName,
  '名': kCsvFirstName,
  '学籍番号': kCsvNumber,
  // 「必須」を付ける前のひな形（画面の項目名と同じ列名）
  'せい（ふりがな・自動入力、編集可）': kCsvLastKana,
  'めい（ふりがな・自動入力、編集可）': kCsvFirstKana,
  '生年月日（8桁・例: 20050401）': kCsvBirthDate,
  '住所（住民票に登録されている所在地）': kCsvAddress,
  '電話番号②（携帯電話）': kCsvPhone2,
  'メールアドレス（ログインID・認証コードの送り先）': kCsvEmail,
  'せい': kCsvLastKana,
  'めい': kCsvFirstKana,
  '性別': kCsvGender,
  '生年月日': kCsvBirthDate,
  '郵便番号': kCsvPostalCode,
  '都道府県': kCsvPrefecture,
  '市区町村': kCsvCity,
  '番地以降の住所': kCsvAddressRest,
  '番地以降': kCsvAddressRest,
  '住所': kCsvAddress,
  '電話番号1': kCsvPhone1,
  '電話番号2': kCsvPhone2,
  '電話番号①': kCsvPhone1,
  '電話番号②': kCsvPhone2,
  'メールアドレス': kCsvEmail,
  '学校配布メール1': kCsvSchoolEmail1,
  '学校配布メール2': kCsvSchoolEmail2,
  '学校配布メールアドレス①': kCsvSchoolEmail1,
  '学校配布メールアドレス①（Microsoft・任意）': kCsvSchoolEmail1,
  '学校配布メールアドレス②': kCsvSchoolEmail2,
  '学校配布メールアドレス②（Google・任意）': kCsvSchoolEmail2,
  '連絡用メール': kCsvContactEmail,
  '連絡用メールアドレス': kCsvContactEmail,
  '連絡用メールアドレス（個人・任意）': kCsvContactEmail,
  '姓（ふりがな）': kCsvLastKana,
  '名（ふりがな）': kCsvFirstKana,
};

/// 住所を分けた4列
const Set<String> _addressPartHeaders = {
  kCsvPostalCode,
  kCsvPrefecture,
  kCsvCity,
  kCsvAddressRest,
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
    if (kStudentCsvHeaders.contains(name) || name == kCsvAddress) {
      columns.putIfAbsent(name, () => i);
    }
  }
  // 住所は「住所」1列だけの古いひな形でも読める（4列のどれかがあるときは、新しい形として全部必要）
  final legacyAddress = columns.containsKey(kCsvAddress) &&
      !_addressPartHeaders.any(columns.containsKey);
  final missing = [
    for (final name in kStudentCsvHeaders)
      if (!kStudentCsvOptionalHeaders.contains(name) &&
          !columns.containsKey(name) &&
          !(legacyAddress && _addressPartHeaders.contains(name)))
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
    final gender = switch (cell(c, kCsvGender)) {
      '男' => '男性',
      '女' => '女性',
      final other => other,
    };
    // 住所: 4列を合体させる（古いひな形は、住所の列をそのまま使う）。正しくないときは、どの列かわかるエラーにする
    var address = '';
    String? addressError;
    if (legacyAddress) {
      address = cell(c, kCsvAddress);
    } else {
      try {
        address = composeAddress(
          postalCode: normalizeCsvPostalCode(cell(c, kCsvPostalCode)),
          prefecture: cell(c, kCsvPrefecture),
          city: cell(c, kCsvCity),
          rest: cell(c, kCsvAddressRest),
        );
      } on InvalidUserInputException catch (e) {
        addressError = e.message;
      }
    }
    final user = NewUser(
      role: UserRole.student,
      email: cell(c, kCsvEmail),
      lastName: cell(c, kCsvLastName),
      firstName: cell(c, kCsvFirstName),
      lastNameKana: cell(c, kCsvLastKana),
      firstNameKana: cell(c, kCsvFirstKana),
      number: cell(c, kCsvNumber),
      gender: gender,
      birthDate: normalizeCsvBirthDate(cell(c, kCsvBirthDate)),
      address: address,
      phone1: cell(c, kCsvPhone1),
      phone2: cell(c, kCsvPhone2),
      schoolEmail1: cell(c, kCsvSchoolEmail1),
      schoolEmail2: cell(c, kCsvSchoolEmail2),
      contactEmail: cell(c, kCsvContactEmail),
    );

    String? error = addressError;
    try {
      validateNewUser(user);
    } on InvalidUserInputException catch (e) {
      error ??= e.message;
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

/// 生年月日を 8 桁の数字（例: 20050401）にする。
///
/// `2005/04/01`・`2005-4-1`・`2005.4.1`・`2005年4月1日` のように、月・日が1桁でも読める。
/// 区切りが無いときは、数字だけをそのまま返す（桁数のチェックは入力チェックに任せる）
String normalizeCsvBirthDate(String raw) {
  final text = raw.trim();
  final match = RegExp(r'^(\d{4})\D+(\d{1,2})\D+(\d{1,2})\D*$').firstMatch(text);
  if (match != null) {
    return '${match.group(1)}${match.group(2)!.padLeft(2, '0')}'
        '${match.group(3)!.padLeft(2, '0')}';
  }
  return text.replaceAll(RegExp(r'[^0-9]'), '');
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
