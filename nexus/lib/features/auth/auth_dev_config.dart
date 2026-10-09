/// 開発時だけ true にするメールアドレスのみログイン設定。
///
/// true にするとOTP送信・認証コード入力を省略する。本番ビルドでは必ず false にすること。
const bool kEmailOnlyLoginForDevelopment = true;
