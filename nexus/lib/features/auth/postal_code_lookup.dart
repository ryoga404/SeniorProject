import 'dart:convert';

import 'package:http/http.dart' as http;

/// 郵便番号から引いた住所（市区町村と、あれば町域）
class PostalAddress {
  const PostalAddress({
    required this.prefecture,
    required this.city,
    this.town = '',
  });

  final String prefecture;

  /// 市区町村（例: 北九州市門司区）
  final String city;

  /// 町域（例: 大里原町）。「以下に掲載がない場合」や、ビル名などの注釈（括弧以降）は取り除かれる
  final String town;

  /// 市区町村欄に入れる文字列（市区町村 + 町域）
  String get cityAndTown => '$city$town';
}

/// 郵便番号APIの町域を、住所に入れられる形に整える。
///
/// - 「以下に掲載がない場合」は町域を持たないという意味なので空にする
/// - 「大字の…（次のビルを除く）」のような括弧つきの注釈は、括弧から先を取り除く
/// - 「○○の道を除く」「その他」のような、住所として使えないものも空にする
String cleanPostalTown(String raw) {
  var town = raw.trim();
  if (town.contains('以下に掲載がない場合') || town == 'その他') return '';
  final paren = town.indexOf(RegExp(r'[（(]'));
  if (paren >= 0) town = town.substring(0, paren).trim();
  if (town.contains('除く') || town.contains('不明') || town.contains('、')) return '';
  return town;
}

/// 郵便番号から住所を引く窓口。画面は、これを差し替えてテストできる
abstract class PostalCodeLookup {
  /// 数字7桁の郵便番号の住所を返す。該当がなければ null、通信などに失敗したら例外を投げる
  Future<PostalAddress?> find(String postalCode);
}

/// 郵便番号検索API「zipcloud」（https://zipcloud.ibsnet.co.jp/）で引く
class ZipCloudPostalCodeLookup implements PostalCodeLookup {
  ZipCloudPostalCodeLookup({http.Client? client}) : _client = client;

  final http.Client? _client;

  @override
  Future<PostalAddress?> find(String postalCode) async {
    final client = _client ?? http.Client();
    try {
      final response = await client.get(
        Uri.https('zipcloud.ibsnet.co.jp', '/api/search', {
          'zipcode': postalCode,
        }),
      );
      if (response.statusCode != 200) {
        throw StateError('郵便番号の検索に失敗しました（${response.statusCode}）');
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['status'] != 200) {
        throw StateError('郵便番号の検索に失敗しました');
      }
      final results = body['results'];
      if (results is! List || results.isEmpty) return null;
      final first = results.first;
      if (first is! Map) return null;
      final prefecture = '${first['address1'] ?? ''}';
      final city = '${first['address2'] ?? ''}';
      final town = cleanPostalTown('${first['address3'] ?? ''}');
      if (prefecture.isEmpty) return null;
      return PostalAddress(prefecture: prefecture, city: city, town: town);
    } finally {
      if (_client == null) client.close();
    }
  }
}
