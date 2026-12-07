import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/postal_code_lookup.dart';

void main() {
  group('郵便番号の町域の整形', () {
    test('ふつうの町域はそのまま使う', () {
      expect(cleanPostalTown('大里原町'), '大里原町');
      expect(cleanPostalTown(' 大里原町 '), '大里原町');
    });

    test('「以下に掲載がない場合」は町域なし', () {
      expect(cleanPostalTown('以下に掲載がない場合'), '');
      expect(cleanPostalTown(''), '');
      expect(cleanPostalTown('その他'), '');
    });

    test('括弧つきの注釈は、括弧から先を取り除く', () {
      expect(cleanPostalTown('大手町（次のビルを除く）'), '大手町');
      expect(cleanPostalTown('丸の内(１～５丁目)'), '丸の内');
      // 括弧の中だけの注釈は町域なし
      expect(cleanPostalTown('（その他）'), '');
    });

    test('住所として使えないもの（「除く」「、」区切りの複数）は町域なし', () {
      expect(cleanPostalTown('○○の次に番地がくる場合'), '○○の次に番地がくる場合');
      expect(cleanPostalTown('大字〇〇を除く'), '');
      expect(cleanPostalTown('一丁目、二丁目'), '');
    });

    test('市区町村欄に入れる文字列は、市区町村 + 町域', () {
      const address = PostalAddress(
        prefecture: '福岡県',
        city: '北九州市門司区',
        town: '大里原町',
      );
      expect(address.cityAndTown, '北九州市門司区大里原町');
      // 町域が無いときは市区町村だけ
      const noTown = PostalAddress(prefecture: '福岡県', city: '北九州市門司区');
      expect(noTown.cityAndTown, '北九州市門司区');
    });
  });
}
