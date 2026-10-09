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

## Web（ブラウザ）版アプリから使う

### EmailJS（サーバーなし）

Web 版でこのサーバーを動かさずにメールを送る方法です。ブラウザから直接呼べるメール送信サービス
[EmailJS](https://www.emailjs.com/) に送信を依頼します。Gmail は EmailJS 側で連携（OAuth）するので、アプリにパスワードは入りません。

1. EmailJS にサインアップし、**Email Services** で Gmail を追加して **Service ID** を控える
2. **Email Templates** でテンプレートを作り、**Template ID** を控える。宛先（To Email）に `{{to_email}}`、
   件名や本文に次の変数を使う。例:
   - 件名: `【{{app_name}}】ログイン認証コード`
   - 本文: `認証コード: {{code}}（{{expires_minutes}}分以内にアプリに入力してください）`
3. **Account** ページで **Public Key** を控える
4. `lib/features/auth/emailjs_config.dart` の `defaultValue` に3つを貼り付けて、アプリを起動する
   （サーバーの起動は不要。IDE から普通に実行できる）

   `--dart-define=EMAILJS_SERVICE_ID=...` などで渡すこともできる。

```sh
flutter run -d chrome --web-port=8080 \
  --dart-define=EMAILJS_SERVICE_ID=service_xxxxxxx \
  --dart-define=EMAILJS_TEMPLATE_ID=template_xxxxxxx \
  --dart-define=EMAILJS_PUBLIC_KEY=xxxxxxxxxxxxxxxx
```

注意: Public Key はブラウザに見える値です（公開してよい設計）。第三者に使われて送信枠を消費されないよう、
本番では EmailJS の管理画面で送信元ドメインの制限などを設定してください。無料枠には月間の送信数の上限があります。

### このサーバー経由

サーバーとアプリをまとめて起動するスクリプトがあります（起動し忘れ防止。Ctrl+C で両方止まる）。

```sh
chmod +x scripts/run_web.sh   # 初回のみ
./scripts/run_web.sh
```

手動で起動する場合は次のとおり。

ブラウザは SMTP（生のTCP接続）を開けないため、Web 版は Linux 版のように Gmail へ直接送れず、
**必ずこのサーバー経由**で送ります。サーバーを先に起動してから、アプリを起動してください。

```sh
# 1つ目のターミナル
cd server && python3 send_otp_server.py

# 2つ目のターミナル
flutter run -d chrome --web-port=8080
```

- 送信先のURLの既定は `http://127.0.0.1:8000/send-otp`。変えるときは `--dart-define=OTP_ENDPOINT=...`
- APIキーを `.env` で変えている場合は、`--dart-define=OTP_API_KEY=...` も同じ値にする
- ブラウザからの呼び出し（CORS）は、既定で `localhost` / `127.0.0.1`（任意のポート）だけ許可。
  ほかのURLで公開するときは、`.env` の `CORS_ALLOWED_ORIGINS` にカンマ区切りで指定する
  （例: `CORS_ALLOWED_ORIGINS=https://nexus.example.com`）
- サーバーが動いていないと、ログイン画面に「認証コードを送信できませんでした」と出る

### Web版でメールが届かないとき

Linux 版はアプリから Gmail へ直接送り、Web 版はこのサーバー経由で送るため、送信の経路が違います。
次の順に、**サーバーを動かしているターミナル**と**ブラウザのコンソール（F12）**の `[メール送信]` の行を見ます。

| サーバーのログ | 原因 | 対処 |
| --- | --- | --- |
| 何も出ない（リクエスト自体が来ていない） | サーバー未起動、URL違い、CORS で拒否 | サーバーを起動。`curl http://127.0.0.1:8000/health` が `{"ok": true}` を返すか確認。Chrome のポートは任意でよいが、`localhost` / `127.0.0.1` 以外のアドレスで開いているなら `CORS_ALLOWED_ORIGINS` に追加 |
| `SSLCertVerificationError` / `CERTIFICATE_VERIFY_FAILED` | ネットワークがTLSを差し替えている | 現在の既定では検証を無効にしているので、このエラーは出ないはず（`SMTP_STRICT_TLS=true` のときだけ出る） |
| `ポート465でGmailに接続できませんでした` / `ポート587で...`（両方出る） | Gmail（smtp.gmail.com）に繋がらない | ネットワーク・VPN・ファイヤウォールを確認 |
| `SMTP認証に失敗しました` | Gmail のアプリパスワードが間違い・失効 | `.env` の `SMTP_USER` / `SMTP_PASSWORD` を確認（Linux 版は `--dart-define` と埋め込みの既定値を使うので、別のパスワードになっていることがある） |
| `認証コードを送信しました` が出ているのに届かない | 迷惑メールフォルダ、宛先違い | 迷惑メールを確認。Web 版はブラウザ内（IndexedDB）の別の DB を使うので、登録したメールアドレスが Linux 版と違うこともある |

設定は `.env`（`.env.example` 参照）で変えられます。`SMTP_STRICT_TLS` は既定で無効です。これは Linux 版アプリと同じ動作です。
本番では `SMTP_STRICT_TLS=true` を設定してください。
