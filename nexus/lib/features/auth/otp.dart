import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;

/// 認証コードの桁数
const int kOtpLength = 6;

/// 認証コードの有効期間
const Duration kOtpLifetime = Duration(minutes: 10);

/// 1つのコードで間違えてよい回数。超えるとそのコードは使えなくなる
const int kOtpMaxAttempts = 5;

/// 未使用のコードがあるとき、次のコードを発行できるまでの間隔（再送の連打防止）
const Duration kOtpResendInterval = Duration(seconds: 30);

/// 認証コード（数字 [kOtpLength] 桁）を作る。推測されないよう安全な乱数を使う
String generateOtpCode() {
  final random = Random.secure();
  return List.generate(kOtpLength, (_) => random.nextInt(10)).join();
}

/// 発行した認証コードと、その送り先のメールアドレス
class IssuedCode {
  const IssuedCode({required this.code, required this.to});

  final String code;
  final String to;
}

/// 認証コードをメールで送る窓口。
///
/// 実際のメール送信は、Gmailのパスワードなどの秘密を持つサーバー（`server/`）が行う。
/// アプリには秘密を入れないため、アプリは [HttpOtpSender] でそのサーバーに依頼するだけにする。
abstract class OtpSender {
  Future<void> send({required String to, required String code});
}

/// 開発用。メールは送らず、コードをデバッグコンソールに出すだけ。
///
/// サーバーを使わずに動作確認するときの既定。製品では使わない。
class DebugOtpSender implements OtpSender {
  const DebugOtpSender();

  @override
  Future<void> send({required String to, required String code}) async {
    debugPrint('[開発用] 認証コード $code → $to');
  }
}
