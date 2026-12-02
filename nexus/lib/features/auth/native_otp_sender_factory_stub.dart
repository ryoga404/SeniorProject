import 'otp.dart';

OtpSender createNativeOtpSender({
  required String endpoint,
  required String apiKey,
}) {
  throw UnsupportedError('Native OTP sender is not supported on Web.');
}
