/// OTP（認証コード）によるログインを有効にするか。起動時に
/// `--dart-define=OTP_ENABLED=true` を付けたときだけ有効になる（既定はオフ）。
const bool kOtpEnabled = bool.fromEnvironment('OTP_ENABLED');

/// 開発時だけ true にするメールアドレスのみログイン設定。
///
/// true（既定）だとOTP送信・認証コード入力を省略し、メールアドレスだけでログインできる。
/// `OTP_ENABLED=true` を付けて起動すると false になり、OTPを送信してコード入力が必要になる。
/// 本番ビルドでは必ず `OTP_ENABLED=true` を付けること。
const bool kEmailOnlyLoginForDevelopment = !kOtpEnabled;
