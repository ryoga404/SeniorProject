import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/emailjs_otp_sender.dart';
import 'package:nexus/features/auth/otp.dart';

void main() {
  EmailJsOtpSender senderWith(http.Client client) => EmailJsOtpSender(
        serviceId: 'service_x',
        templateId: 'template_x',
        publicKey: 'pub_x',
        client: client,
        now: () => DateTime(2026, 10, 9, 13, 5),
      );

  test('EmailJS に、宛先とコードをテンプレートの値として POST する', () async {
    late http.Request received;
    final sender = senderWith(MockClient((request) async {
      received = request;
      return http.Response('OK', 200);
    }));

    await sender.send(to: 'taro@example.com', code: '123456');

    expect(received.method, 'POST');
    expect(received.url, EmailJsOtpSender.defaultEndpoint);
    final body = jsonDecode(received.body) as Map<String, dynamic>;
    expect(body['service_id'], 'service_x');
    expect(body['template_id'], 'template_x');
    expect(body['user_id'], 'pub_x');
    expect(body['template_params'], {
      'to_email': 'taro@example.com',
      'email': 'taro@example.com',
      'code': '123456',
      'passcode': '123456',
      'expires_minutes': kOtpLifetime.inMinutes,
      // 13:05 + 10分
      'time': '13:15',
      'app_name': 'NEXUS',
    });
  });

  test('EmailJS がエラーを返したら OtpSendException', () async {
    final sender = senderWith(
      MockClient((_) async => http.Response('The Public Key is invalid', 400)),
    );

    expect(
      () => sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(isA<OtpSendException>()),
    );
  });

  test('接続できなければ OtpSendException', () async {
    final sender = senderWith(
      MockClient((_) async => throw http.ClientException('接続できません')),
    );

    expect(
      () => sender.send(to: 'taro@example.com', code: '123456'),
      throwsA(isA<OtpSendException>()),
    );
  });
}
