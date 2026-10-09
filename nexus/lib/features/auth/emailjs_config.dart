/// Web 版でサーバーを使わずにメールを送る EmailJS の設定。
///
/// 3つとも入れると、Web 版は EmailJS 経由でメールを送る（サーバーの起動は不要）。
/// 空のままだと、従来どおり `server/send_otp_server.py` 経由になる。
///
/// 取得の手順は `server/README.md` の「EmailJS（サーバーなし）」を参照。
/// 値は、ここの `defaultValue` に直接書くか、`--dart-define=EMAILJS_SERVICE_ID=...` などで渡す。
///
/// Public Key はブラウザに見える値（公開して良い設計）。Gmail のパスワードは含まれない。
/// 本番では EmailJS の管理画面で、送信元ドメインの制限をかけること。
const String kEmailJsServiceId = String.fromEnvironment(
  'EMAILJS_SERVICE_ID',
  defaultValue: 'service_xsqv5ho', // 例: service_abc1234
);
const String kEmailJsTemplateId = String.fromEnvironment(
  'EMAILJS_TEMPLATE_ID',
  defaultValue: 'template_h8c5wlz', // 例: template_abc1234
);
const String kEmailJsPublicKey = String.fromEnvironment(
  'EMAILJS_PUBLIC_KEY',
  defaultValue: 'aKr0Lj8oe1U9ADgJH', // 例: AbCdEfGhIjKlMnOp
);

/// 3つとも設定されているか
bool get isEmailJsConfigured =>
    kEmailJsServiceId.isNotEmpty &&
    kEmailJsTemplateId.isNotEmpty &&
    kEmailJsPublicKey.isNotEmpty;
