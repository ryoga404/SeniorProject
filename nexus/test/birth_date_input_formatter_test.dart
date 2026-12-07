import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/birth_date_input_formatter.dart';

void main() {
  // 今日を 2026年10月9日 に固定して、範囲の端を確かめる
  final today = DateTime(2026, 10, 9);
  final formatter = BirthDateInputFormatter(today: () => today);

  /// [from] の状態で [to] を入力したときの結果（範囲外なら [from] のまま）
  String type(String from, String to) {
    final result = formatter.formatEditUpdate(
      TextEditingValue(text: from),
      TextEditingValue(text: to),
    );
    return result.text;
  }

  group('生年月日の入力フォーマッター', () {
    test('年（最初の4桁）は 1800〜今年 の範囲だけ入力できる', () {
      expect(type('', '1'), '1');
      expect(type('', '2'), '2');
      // 0, 3〜9 から始まる年は、1800〜2026 に入らない
      expect(type('', '0'), '');
      expect(type('', '3'), '');
      expect(type('', '9'), '');
      // 18 → 1800年代、17 → 範囲外
      expect(type('1', '18'), '18');
      expect(type('1', '17'), '1');
      expect(type('', '1799'), '');
      expect(type('180', '1800'), '1800');
      // 今年まで。来年は入らない
      expect(type('202', '2026'), '2026');
      expect(type('202', '2027'), '202');
    });

    test('月（次の2桁）は 01〜12 の範囲だけ入力できる', () {
      expect(type('2005', '20050'), '20050');
      expect(type('2005', '20051'), '20051');
      expect(type('2005', '20052'), '2005');
      expect(type('20050', '200500'), '20050');
      expect(type('20051', '200512'), '200512');
      expect(type('20051', '200513'), '20051');
    });

    test('日（最後の2桁）は 01〜その月の末日 の範囲だけ入力できる', () {
      expect(type('200504', '2005043'), '2005043');
      expect(type('200504', '2005044'), '200504');
      expect(type('2005043', '20050430'), '20050430');
      expect(type('2005043', '20050431'), '2005043'); // 4月は30日まで
      expect(type('200505', '2005053'), '2005053');
      expect(type('2005053', '20050531'), '20050531'); // 5月は31日まである
      expect(type('200504', '2005040'), '2005040'); // 0 から始まる日はある
      expect(type('2005040', '20050400'), '2005040'); // 00日はない
    });

    test('うるう年の2月29日は入るが、平年は入らない', () {
      expect(type('2004022', '20040229'), '20040229');
      expect(type('2005022', '20050229'), '2005022');
    });

    test('未来の日付は入力できない（今年は今月まで、今月は今日まで）', () {
      // 今年の11月・12月は未来
      expect(type('20261', '202611'), '20261');
      expect(type('20261', '202610'), '202610');
      // 今月の10日は未来、9日まで
      expect(type('2026101', '20261010'), '2026101');
      expect(type('2026100', '20261009'), '20261009');
      expect(type('2026100', '20261010'), '2026100');
    });

    test('9桁以上と、数字以外は入力できない', () {
      expect(type('20050401', '200504011'), '20050401');
      expect(type('2005', '2005a'), '2005');
    });

    test('貼り付けた値が範囲外のときは、直前の入力のまま', () {
      expect(type('', '20261231'), '');
      expect(type('', '18000101'), '18000101');
      expect(type('', '17991231'), '');
    });

    test('isValidPrefix は空文字を許す', () {
      expect(BirthDateInputFormatter.isValidPrefix('', today), isTrue);
    });
  });
}
