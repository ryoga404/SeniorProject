# メール送信サーバー

ログインの認証コードをメールで送るためのサーバーです。Gmail のアプリパスワードなどの秘密は
このサーバーだけが持ち、アプリには入れません。標準ライブラリだけで動きます（Python 3.9 以上）。

## 起動

```sh
cd server
cp .env.example .env      # OTP_API_KEY / SMTP_USER / SMTP_PASSWORD を入れる
python3 send_otp_server.py
```

動作確認（自分宛てに届けば成功）:

```sh
curl -X POST http://127.0.0.1:8000/send-otp \
  -H "Content-Type: application/json" -H "X-API-Key: <OTP_API_KEY>" \
  -d '{"to":"you@example.com","code":"123456"}'
```

## アプリの起動

サーバーを先に起動してから、同じ API キーを渡してアプリを起動します。

```sh
flutter run -d linux --dart-define=OTP_API_KEY=<OTP_API_KEY>
```

| 設定 | 既定 | 用途 |
| --- | --- | --- |
| `OTP_API_KEY` | （なし・必須） | サーバーの `OTP_API_KEY` と同じ値 |
| `OTP_ENDPOINT` | `http://127.0.0.1:8000/send-otp` | サーバーのURL。Androidエミュレーターは `http://10.0.2.2:8000/send-otp` |
| `OTP_DEBUG` | `false` | `true` にすると、メールを送らずコードをコンソールに出す（開発用） |

メールが届かないときは、まずこのサーバーのコンソールと、アプリ側のコンソール（`[メール送信]` で始まる行）を
確認してください。
