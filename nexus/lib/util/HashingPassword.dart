import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// パスワードのハッシュ化処理を行うユーティリティクラス
abstract class HashingPassword {
  /// 指定されたパスワード文字列をSHA-256形式の16進数文字列（小文字64文字）にハッシュ化します。
  ///
  /// [password] ハッシュ化対象のパスワード文字列
  /// 戻り値: SHA-256ハッシュ文字列
  static String hashSha256(String password) {
    final bytes = utf8.encode(password);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  /// ストレッチングの回数（総当たりを遅くするため、SHA-256 を繰り返す）
  static const int _iterations = 10000;

  /// ソルト付きでパスワードをハッシュ化し、保存用の文字列 `ソルト:ハッシュ` を返す。
  ///
  /// 同じパスワードでもソルトが毎回変わるので、保存値は毎回違う。
  /// 確認は [verify] を使う。
  static String hashForStorage(String password, {String? salt}) {
    final usedSalt = salt ?? _newSalt();
    return '$usedSalt:${_stretch(password, usedSalt)}';
  }

  /// [password] が、[hashForStorage] で作った保存値 [stored] と一致するか
  static bool verify(String password, String stored) {
    final separator = stored.indexOf(':');
    if (separator <= 0) return false;
    final salt = stored.substring(0, separator);
    final expected = stored.substring(separator + 1);
    final actual = _stretch(password, salt);
    // 一致するまでの時間で差が出ないよう、全体を比べる
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String _stretch(String password, String salt) {
    var digest = sha256.convert(utf8.encode('$salt:$password'));
    for (var i = 1; i < _iterations; i++) {
      digest = sha256.convert([...digest.bytes, ...utf8.encode(salt)]);
    }
    return digest.toString();
  }

  static String _newSalt() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
