import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'auth_repository.dart';
import 'otp.dart';

/// Web（ブラウザ）用。自分のサーバーを使わず、EmailJS（ブラウザから直接呼べるメール送信サービス）で
/// 認証コードのメールを送る実装。
///
/// ブラウザは SMTP を開けないので、Linux 版のようにアプリから Gmail へ直接は送れない。
/// 代わりに EmailJS に依頼する。EmailJS 側に Gmail を連携（OAuth）しておけば、
/// アプリにはパスワードが入らない。アプリに入るのは公開しても良い設計の「Public Key」だけ。
///
/// 準備の手順は `server/README.md` の「EmailJS（サーバーなし）」を参照。
class EmailJsOtpSender implements OtpSender {
  EmailJsOtpSender({
    required this.serviceId,
    required this.templateId,
    required this.publicKey,
    this.appName = 'NEXUS',
    Uri? endpoint,
    http.Client? client,
    DateTime Function()? now,
  })  : endpoint = endpoint ?? defaultEndpoint,
        _client = client ?? http.Client(),
        now = now ?? DateTime.now;

  static final Uri defaultEndpoint =
      Uri.parse('https://api.emailjs.com/api/v1.0/email/send');

  final String serviceId;
  final String templateId;
  final String publicKey;
  final String appName;
  final Uri endpoint;
  final http.Client _client;

  /// 現在時刻（テスト用）
  final DateTime Function() now;

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Future<void> send({required String to, required String code}) async {
    try {
      final response = await _client
          .post(
            endpoint,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'service_id': serviceId,
              'template_id': templateId,
              'user_id': publicKey,
              // テンプレートの {{to_email}} {{code}} などに入る値。
              // EmailJS の「One-Time Password」テンプレートの変数名
              // （{{email}} {{passcode}} {{time}}）でもそのまま使えるよう、両方の名前で渡す
              'template_params': {
                'to_email': to,
                'email': to,
                'code': code,
                'passcode': code,
                'expires_minutes': kOtpLifetime.inMinutes,
                // 有効期限の時刻（例: 13:45）
                'time': _clock(now().add(kOtpLifetime)),
                'app_name': appName,
              },
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        debugPrint(
          '[メール送信] EmailJS がエラーを返しました: '
          '${response.statusCode} ${response.body}',
        );
        throw OtpSendException(_reasonFor(response.statusCode));
      }
    } on OtpSendException {
      rethrow;
    } catch (e) {
      debugPrint('[メール送信] EmailJS に接続できませんでした: $e');
      throw const OtpSendException(
        'EmailJS に接続できません。ネットワーク接続を確認してください',
      );
    }
  }

  static String _reasonFor(int status) {
    switch (status) {
      case 400:
      case 401:
      case 403:
      case 404:
        return 'EmailJS の設定（Service ID / Template ID / Public Key）を確認してください';
      case 429:
        return 'EmailJS の送信制限に達しました。少し待ってからやり直してください';
      default:
        return 'EmailJS がエラーを返しました（$status）';
    }
  }
}
