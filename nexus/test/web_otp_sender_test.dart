import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/web_otp_sender.dart';

void main() {
  final endpoint = Uri.parse('http://127.0.0.1:8000/send-otp');

  test('宛先とコードを、APIキー付きでサーバーにPOSTする', () async {
    late http.Request received;
    final sender = WebOtpSender(
      endpoint: endpoint,
      apiKey: 'test-key',
      client: MockClient((request) async {
        received = request;
        return http.Response('{"ok":true}', 200);
      }),
    );

    await sender.send(to: 'taro@example.com', code: '123456');

    expect(received.method, 'POST');
    expect(received.url, endpoint);
    expect(received.headers['X-API-Key'], 'test-key');
    expect(jsonDecode(received.body), {
      'to': 'taro@example.com',
      'code': '123456',
    });
  });

  test('サーバーに接続できなければ、起動を促すメッセージの OtpSendException', () async {
    final sender = WebOtpSender(
      endpoint: endpoint,
      apiKey: 'test-key',
      client: MockClient(
        (_) async => throw http.ClientException('Failed to fetch'),
      ),
    );

    await expectLater(
      sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(
        isA<OtpSendException>().having(
          (e) => e.message,
          'message',
          contains('send_otp_server.py'),
        ),
      ),
    );
  });

  test('サーバーが 502 を返したら、Gmail への送信失敗というメッセージ', () async {
    final sender = WebOtpSender(
      endpoint: endpoint,
      apiKey: 'test-key',
      client: MockClient(
        (_) async => http.Response('{"error":"send failed"}', 502),
      ),
    );

    await expectLater(
      sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(
        isA<OtpSendException>()
            .having((e) => e.message, 'message', contains('Gmail')),
      ),
    );
  });

  test('サーバーがエラーを返したら OtpSendException', () async {
    final sender = WebOtpSender(
      endpoint: endpoint,
      apiKey: 'wrong-key',
      client: MockClient(
        (_) async => http.Response('{"error":"invalid api key"}', 401),
      ),
    );

    expect(
      () => sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(isA<OtpSendException>()),
    );
  });

  test('サーバーに接続できなければ OtpSendException', () async {
    final sender = WebOtpSender(
      endpoint: endpoint,
      apiKey: 'test-key',
      client: MockClient(
        (_) async => throw http.ClientException('接続できません'),
      ),
    );

    expect(
      () => sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(isA<OtpSendException>()),
    );
  });
}
