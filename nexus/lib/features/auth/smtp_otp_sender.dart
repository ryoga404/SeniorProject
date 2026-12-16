import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:mailer/mailer.dart';
import 'package:mailer/smtp_server.dart';

import 'auth_repository.dart';
import 'otp.dart';

/// 送信に使うGmailアドレスとアプリパスワード。コードには埋め込まず、起動時に渡す。
/// `--dart-define=SMTP_USER=... --dart-define=SMTP_PASSWORD=...`
/// 空のままのときは [SmtpOtpSender] を使わない（native_otp_sender_factory_io.dart を参照）。
const String kDemoSmtpUser = String.fromEnvironment('SMTP_USER');
const String kDemoSmtpPassword = String.fromEnvironment('SMTP_PASSWORD');

/// 送信用のGmailアドレスとアプリパスワードが、両方渡されているか
bool get isSmtpConfigured =>
    kDemoSmtpUser.trim().isNotEmpty && kDemoSmtpPassword.trim().isNotEmpty;

/// 【デモ用】`true`（既定）だと、TLS証明書の検証に失敗しても送る。
///
/// 学校・職場のネットワークやセキュリティソフトがTLS通信を差し替えていると、証明書の検証に失敗し
/// （`CERTIFICATE_VERIFY_FAILED`）、メールが送れなくなるため。
/// 本番では `--dart-define=SMTP_STRICT_TLS=true` で検証を有効にするか、サーバー経由にすること。
const bool kSmtpStrictTls = bool.fromEnvironment('SMTP_STRICT_TLS');

/// 認証コードのメールを、アプリからGmail（SMTP）へ直接送る実装。送信サーバーは不要。
///
/// アプリにパスワードが含まれるため、デモ用。製品では [HttpOtpSender] でサーバー経由にする。
class SmtpOtpSender implements OtpSender {
  SmtpOtpSender({
    this.user = kDemoSmtpUser,
    String password = kDemoSmtpPassword,
    this.fromName = 'NEXUS',
    this.strictTls = kSmtpStrictTls,
  }) : password = password.replaceAll(' ', '');

  final String user;
  final String password;
  final String fromName;

  /// TLS証明書を検証するか。false だと検証に失敗しても送る（デモ用）
  final bool strictTls;

  @override
  Future<void> send({required String to, required String code}) async {
    final message = Message()
      ..from = Address(user, fromName)
      ..recipients.add(to)
      ..subject = '【NEXUS】ログイン認証コード'
      ..text =
          'NEXUS のログイン認証コードです。\n\n'
          '    $code\n\n'
          '${kOtpLifetime.inMinutes}分以内にアプリに入力してください。\n'
          'このメールに心当たりがない場合は、何もせずに破棄してください。\n';

    try {
      await sendMail(
        message,
        SmtpServer(
          'smtp.gmail.com',
          port: 465,
          ssl: true,
          username: user,
          password: password,
          ignoreBadCertificate: !strictTls,
        ),
      ).timeout(const Duration(seconds: 30));
    } on TimeoutException catch (e) {
      debugPrint('[メール送信] Gmailへの接続がタイムアウトしました: $e');
      throw const OtpSendException();
    } on MailerException catch (e) {
      final reasons = e.problems.map((p) => '${p.code}: ${p.msg}').join(', ');
      debugPrint('[メール送信] Gmailが送信を拒否しました: ${e.message} $reasons');
      throw const OtpSendException();
    } catch (e) {
      // ネットワークに繋がっていない、など
      debugPrint('[メール送信] 送信に失敗しました: $e');
      throw const OtpSendException();
    }
  }
}

/// `mailer` の送信関数（このファイル内の `send` メソッドと名前がぶつからないよう別名にしている）
Future<SendReport> sendMail(Message message, SmtpServer server) =>
    send(message, server);
