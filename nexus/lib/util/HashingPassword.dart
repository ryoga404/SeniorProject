import 'dart:convert';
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
}