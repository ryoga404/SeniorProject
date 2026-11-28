import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/user_csv.dart';

void main() {
  group('学生の一括登録CSV', () {
    test('ひな形は BOM 付きの UTF-8 で、ヘッダーだけ（見本の行は無い）', () {
      final bytes = studentCsvTemplateBytes();
      expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
      final text = utf8.decode(bytes.skip(3).toList());
      expect(text.trim(), kStudentCsvHeaders.join(','));
      // ひな形をそのまま読んでも、学生のデータが無いので登録されない
      final result = parseStudentCsvBytes(bytes);
      expect(result.fatalError, isNotNull);
      expect(result.validRows, isEmpty);
    });

    test('空のCSVは読めない', () {
      expect(parseStudentCsv('').fatalError, isNotNull);
      expect(parseStudentCsv('\r\n\r\n').fatalError, isNotNull);
    });

    test('必須の列が無いヘッダーは、足りない列を教える', () {
      final result = parseStudentCsv('姓,名\r\n山田,太郎\r\n');
      expect(result.fatalError, contains('せい'));
      expect(result.fatalError, contains('学籍番号'));
      expect(result.fatalError, contains('メールアドレス'));
      expect(result.rows, isEmpty);
    });

    test('UTF-8 でないファイルは、文字コードのエラーにする', () {
      final result = parseStudentCsvBytes(Uint8List.fromList([0xFF, 0xFE, 0xFD]));
      expect(result.fatalError, contains('UTF-8'));
    });

    test('大きすぎるファイルは読まない', () {
      final result = parseStudentCsvBytes(Uint8List(kMaxStudentCsvBytes + 1));
      expect(result.fatalError, contains('大きすぎます'));
    });

    test('中身が足りない行は、行番号つきのエラーになり、登録の対象にならない', () {
      final header = kStudentCsvHeaders.join(',');
      // 空行は飛ばすが、行番号は元のファイルのまま（ヘッダーが1行目）
      final result = parseStudentCsv('$header\r\n\r\n山田,,,,,,,,,,,,,\r\n');
      expect(result.fatalError, isNull);
      expect(result.rows, hasLength(1));
      expect(result.rows.single.isValid, isFalse);
      expect(result.rows.single.line, 3);
      expect(result.rows.single.error, isNotEmpty);
      expect(result.validRows, isEmpty);
      expect(result.errorRows, hasLength(1));
    });

    test('ダブルクォートで囲んだ改行を含む欄があっても、次の行の番号がずれない', () {
      final header = kStudentCsvHeaders.join(',');
      final result = parseStudentCsv('$header\n"山田\n太郎",,,,,,,,,,,,,\n鈴木,,,,,,,,,,,,,\n');
      expect(result.rows.map((r) => r.line), [2, 4]);
    });

    test('ヘッダーは別名（画面の項目名）でも読める。列の順番は自由', () {
      final result = parseStudentCsv(
        'メールアドレス,電話番号②,住所,生年月日,性別,学籍番号,めい,せい,名,姓\r\n'
        ',,,,,,,,,\r\n'
        'a@example.com,,,,,,,,,\r\n',
      );
      // 列が全部そろっているので、ファイル全体のエラーにはならず、行ごとのエラーになる
      expect(result.fatalError, isNull);
      expect(result.rows, hasLength(1));
      expect(result.rows.single.isValid, isFalse);
    });
  });
}
