import 'dart:convert';

import 'package:crypto/crypto.dart';

const String _digest =
    'fe68576d2bc2060581151b21c276ff2aa581239794beefefa33cfc679dd96447';

/// 入力が登録済みのハッシュと一致するか調べる。
///
/// ハッシュは末尾に改行を1つ付けた文字列から作った値なので、同じ形にして比べる
bool f24Match(String input) {
  final bytes = utf8.encode('${input.trim()}\n');
  return sha256.convert(bytes).toString() == _digest;
}
