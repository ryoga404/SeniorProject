import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import 'auth_repository.dart';
import 'otp.dart';

/// 認証コードのメール送信を、メール送信サーバー（`server/`）に依頼する実装。
///
/// Gmailのパスワードなどの秘密はサーバーだけが持つ。アプリが持つのは、サーバーを呼ぶための
/// [apiKey] のみ（これもアプリに含まれるため、サーバーは固定の本文でしか送れない作りにしてある）。
class HttpOtpSender implements OtpSender {
  HttpOtpSender({required this.endpoint, required this.apiKey});

  /// 例: http://127.0.0.1:8000/send-otp
  final Uri endpoint;
  final String apiKey;

  @override
  Future<void> send({required String to, required String code}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(endpoint);
      request.headers.contentType = ContentType.json;
      request.headers.set('X-API-Key', apiKey);
      request.add(utf8.encode(jsonEncode({'to': to, 'code': code})));
      // メール送信（SMTP）に数秒かかることがあるので、余裕を持たせる
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        debugPrint(
          '[メール送信] サーバーがエラーを返しました: '
          '${response.statusCode} $body（$endpoint）',
        );
        throw const OtpSendException();
      }
    } on OtpSendException {
      rethrow;
    } catch (e) {
      // 接続できない（サーバー未起動・URL違い）、タイムアウトなど
      debugPrint('[メール送信] サーバーに接続できませんでした: $e（$endpoint）');
      throw const OtpSendException();
    } finally {
      client.close();
    }
  }
}
