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

    group('住所の4列・生年月日', () {
      /// ひな形のヘッダーに、学生1人分の行をつけた CSV。[overrides] で列を差し替える
      String csv([Map<String, String> overrides = const {}]) {
        final values = <String, String>{
          kCsvLastName: '山田',
          kCsvFirstName: '太郎',
          kCsvLastKana: 'やまだ',
          kCsvFirstKana: 'たろう',
          kCsvNumber: 'S001',
          kCsvGender: '男性',
          kCsvBirthDate: '20050401',
          kCsvPostalCode: '3730000',
          kCsvPrefecture: '群馬県',
          kCsvCity: '太田市',
          kCsvAddressRest: 'あいう町1-2-3',
          kCsvPhone2: '09012345678',
          kCsvEmail: 'taro@example.com',
          ...overrides,
        };
        return '${kStudentCsvHeaders.join(',')}\r\n'
            '${kStudentCsvHeaders.map((h) => values[h] ?? '').join(',')}\r\n';
      }

      test('ひな形は住所を4列に分けていて、以前の「住所」1列は無い', () {
        expect(kStudentCsvHeaders, containsAll([
          kCsvPostalCode,
          kCsvPrefecture,
          kCsvCity,
          kCsvAddressRest,
        ]));
        expect(kStudentCsvHeaders, isNot(contains(kCsvAddress)));
      });

      test('4列は読み取るとき、1つの住所に合体する（DBの形は変えない）', () {
        final result = parseStudentCsv(csv());
        expect(result.fatalError, isNull);
        expect(result.rows.single.isValid, isTrue,
            reason: result.rows.single.error);
        expect(
          result.rows.single.user!.address,
          '〒373-0000 群馬県太田市あいう町1-2-3',
        );
      });

      test('表計算ソフトで先頭の0が消えた郵便番号（6桁）は、0を補って読む', () {
        final result = parseStudentCsv(csv({
          kCsvPostalCode: '600000',
          kCsvPrefecture: '北海道',
          kCsvCity: '札幌市中央区',
        }));
        expect(result.rows.single.isValid, isTrue,
            reason: result.rows.single.error);
        expect(result.rows.single.user!.address, startsWith('〒060-0000 北海道'));
      });

      test('都道府県が「群馬」のように短いとエラーになる', () {
        final result = parseStudentCsv(csv({kCsvPrefecture: '群馬'}));
        expect(result.rows.single.isValid, isFalse);
        expect(result.rows.single.error, contains('都道府県'));
      });

      test('郵便番号・市区町村・番地以降が空でもエラーになる', () {
        for (final entry in {
          kCsvPostalCode: '郵便番号',
          kCsvCity: '市区町村',
          kCsvAddressRest: '番地以降',
        }.entries) {
          final result = parseStudentCsv(csv({entry.key: ''}));
          expect(result.rows.single.isValid, isFalse, reason: entry.value);
          expect(result.rows.single.error, contains(entry.value));
        }
      });

      test('以前の「住所」1列だけの CSV も、そのまま住所として読める', () {
        final headers = [
          for (final h in kStudentCsvHeaders)
            if (h == kCsvPostalCode)
              kCsvAddress
            else if (h != kCsvPrefecture &&
                h != kCsvCity &&
                h != kCsvAddressRest)
              h,
        ];
        final values = <String, String>{
          kCsvLastName: '山田',
          kCsvFirstName: '太郎',
          kCsvLastKana: 'やまだ',
          kCsvFirstKana: 'たろう',
          kCsvNumber: 'S001',
          kCsvGender: '男性',
          kCsvBirthDate: '20050401',
          kCsvAddress: '群馬県太田市あいう町1-2-3',
          kCsvPhone2: '09012345678',
          kCsvEmail: 'taro@example.com',
        };
        final result = parseStudentCsv(
          '${headers.join(',')}\r\n${headers.map((h) => values[h] ?? '').join(',')}\r\n',
        );
        expect(result.rows.single.isValid, isTrue,
            reason: result.rows.single.error);
        expect(result.rows.single.user!.address, '群馬県太田市あいう町1-2-3');
      });

      test('生年月日は区切り形式も読めるが、未来と1800年より前はエラー', () {
        expect(parseStudentCsv(csv({kCsvBirthDate: '2005/4/1'})).validRows,
            hasLength(1));
        expect(
          parseStudentCsv(csv({kCsvBirthDate: '2005年4月1日'})).validRows,
          hasLength(1),
        );

        final nextYear = DateTime.now().year + 1;
        final future = parseStudentCsv(csv({kCsvBirthDate: '${nextYear}0101'}));
        expect(future.rows.single.isValid, isFalse);
        expect(future.rows.single.error, contains('未来'));

        final old = parseStudentCsv(csv({kCsvBirthDate: '17991231'}));
        expect(old.rows.single.isValid, isFalse);
      });
    });
  });
}
