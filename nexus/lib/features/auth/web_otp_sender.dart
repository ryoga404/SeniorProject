import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'auth_repository.dart';
import 'otp.dart';

/// Web（ブラウザ）用。認証コードのメール送信を、メール送信サーバー（`server/`）に依頼する実装。
///
/// ブラウザは SMTP（生のTCP接続）を開けないため、Linux 版のようにアプリから Gmail へ
/// 直接送ることはできない。代わりに、`package:http`（ブラウザの fetch を使う）でサーバーを呼ぶ。
///
/// `dart:io` の `HttpClient` を使う [HttpOtpSender] はブラウザでは動かないので、別のクラスにしてある。
/// サーバー側でブラウザからのリクエストを許可（CORS）しておく必要がある。
class WebOtpSender implements OtpSender {
  WebOtpSender({
    required this.endpoint,
    required this.apiKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// 例: http://127.0.0.1:8000/send-otp
  final Uri endpoint;
  final String apiKey;
  final http.Client _client;

  @override
  Future<void> send({required String to, required String code}) async {
    try {
      final response = await _client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'X-API-Key': apiKey,
            },
            body: jsonEncode({'to': to, 'code': code}),
          )
          // メール送信（SMTP）に数秒かかることがあるので、余裕を持たせる
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        debugPrint(
          '[メール送信] サーバーがエラーを返しました: '
          '${response.statusCode} ${response.body}（$endpoint）',
        );
        throw OtpSendException(_reasonFor(response.statusCode));
      }
    } on OtpSendException {
      rethrow;
    } catch (e) {
      // 接続できない（サーバー未起動・URL違い・CORS で拒否された）、タイムアウトなど。
      // ブラウザは理由を詳しく教えてくれないので、考えられる原因をまとめて出す
      debugPrint(
        '[メール送信] サーバーに接続できませんでした: $e（$endpoint）\n'
        'server/send_otp_server.py を起動しているか、URL が合っているかを確認してください。',
      );
      throw const OtpSendException(
        'メール送信サーバーに接続できません。'
        'server/send_otp_server.py を起動しているか確認してください（または EmailJS を設定してください）',
      );
    }
  }

  /// サーバーが返したステータスから、画面に出す原因と対処を決める
  static String _reasonFor(int status) {
    switch (status) {
      case 401:
        return 'サーバーの API キーが違います（OTP_API_KEY）';
      case 429:
        return '続けて送信しすぎです。少し待ってからやり直してください';
      case 502:
        return 'サーバーから Gmail への送信に失敗しました。サーバーのログを確認してください';
      default:
        return 'サーバーがエラーを返しました（$status）';
    }
  }
}
