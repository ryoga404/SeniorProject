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
  return SmtpOtpSender();
}
