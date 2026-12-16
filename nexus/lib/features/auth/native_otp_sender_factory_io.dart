import 'package:flutter/foundation.dart' show debugPrint;

import 'auth_repository.dart' show OtpSendException;
import 'http_otp_sender.dart';
import 'otp.dart';
import 'smtp_otp_sender.dart';

OtpSender createNativeOtpSender({
  required String endpoint,
  required String apiKey,
}) {
  if (endpoint.isNotEmpty) {
    return HttpOtpSender(endpoint: Uri.parse(endpoint), apiKey: apiKey);
  }
  if (isSmtpConfigured) return SmtpOtpSender();
  // Gmail の送信設定がないとき。黙ってコードをログに出す送信（本番で危険）にはせず、
  // 送信を失敗させて、ログイン画面に送信失敗として出す
  debugPrint(
    '[メール送信] SMTP の設定がありません。起動時に '
    '--dart-define=SMTP_USER=... --dart-define=SMTP_PASSWORD=... を指定するか、'
    'OTP_ENDPOINT（サーバー経由）、開発用なら OTP_DEBUG=true を指定してください',
  );
  return const _UnconfiguredOtpSender();
}

/// 送信の設定がないときの送信役。必ず失敗させる
class _UnconfiguredOtpSender implements OtpSender {
  const _UnconfiguredOtpSender();

  @override
  Future<void> send({required String to, required String code}) async {
    throw const OtpSendException();
  }
}
