#!/usr/bin/env python3
"""NEXUS 認証コードのメール送信サーバー。

アプリ（Flutter）の `HttpOtpSender` から次のリクエストを受けて、認証コードのメールを送る。

    POST /send-otp
    X-API-Key: <OTP_API_KEY>
    Content-Type: application/json
    {"to": "user@example.com", "code": "123456"}

Gmail のパスワード（アプリパスワード）などの秘密は、このサーバーの環境変数だけが持つ。
アプリには入れない。アプリにはAPIキーしか入らず、それも取り出されうるので、
このサーバーは「宛先」と「6桁のコード」だけを受け取り、本文は固定でしか送らない。

標準ライブラリだけで動く（pip install は不要）。設定は `.env`（このファイルと同じフォルダ）か
環境変数で行う。設定項目は `.env.example` を参照。

    python3 send_otp_server.py
"""

import hmac
import json
import os
import re
import smtplib
import ssl
import sys
import threading
import time
from email.message import EmailMessage
from email.utils import formataddr
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# 同じ宛先に続けて送れる最短の間隔（秒）。アプリ側の再送間隔(30秒)より短くしておく
MIN_INTERVAL_PER_RECIPIENT = 10
MAX_BODY_BYTES = 1024
EMAIL_PATTERN = re.compile(r"^[^\s@]+@[^\s@]+\.[^\s@]+$")
CODE_PATTERN = re.compile(r"^[0-9]{6}$")
CODE_LIFETIME_MINUTES = 10  # アプリ側の kOtpLifetime と合わせる


def load_dotenv(path: Path) -> None:
    """`KEY=VALUE` 形式の .env を読み込む（すでにある環境変数は上書きしない）。"""
    if not path.is_file():
        return
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        value = value.strip().strip('"').strip("'")
        os.environ.setdefault(key.strip(), value)


load_dotenv(Path(__file__).resolve().parent / ".env")

# 【デモ用】開発・デモをすぐ動かすため、既定値をコードに埋め込んでいる。
# .env や環境変数で指定した場合は、そちらが優先される。
# 本番ではこの埋め込みを消して、アプリパスワードを再発行すること。
DEMO_OTP_API_KEY = "nexus-demo-key"
DEMO_SMTP_USER = "tech.ryoga.server@gmail.com"
DEMO_SMTP_PASSWORD = "icuj qyxe wlko tlsn"

API_KEY = os.environ.get("OTP_API_KEY", DEMO_OTP_API_KEY)
SMTP_HOST = os.environ.get("SMTP_HOST", "smtp.gmail.com")
# 既定は465（SSL直結）。Linux版アプリ（SmtpOtpSender）と同じ。587（STARTTLS）は、465で繋がらないときの予備
SMTP_PORT = int(os.environ.get("SMTP_PORT", "465"))
SMTP_USER = os.environ.get("SMTP_USER", DEMO_SMTP_USER)
# Gmail のアプリパスワードは、表示上スペース区切り(例: abcd efgh ijkl mnop)。スペースは除く
SMTP_PASSWORD = os.environ.get("SMTP_PASSWORD", DEMO_SMTP_PASSWORD).replace(" ", "")
MAIL_FROM = os.environ.get("MAIL_FROM", SMTP_USER)
MAIL_FROM_NAME = os.environ.get("MAIL_FROM_NAME", "NEXUS")
HOST = os.environ.get("HOST", "127.0.0.1")
PORT = int(os.environ.get("PORT", "8000"))

# 【デモ用】TLS証明書を検証するか。既定は検証しない（検証に失敗しても送る）。
# Linux版アプリ（SmtpOtpSender の SMTP_STRICT_TLS）と同じ既定にしてある。学校・職場のネットワークや
# セキュリティソフトがTLS通信を差し替えていると、検証に失敗して（CERTIFICATE_VERIFY_FAILED）
# メールが送れなくなるため。本番では SMTP_STRICT_TLS=true にして検証を有効にすること。
SMTP_STRICT_TLS = os.environ.get("SMTP_STRICT_TLS", "").strip().lower() in ("1", "true", "yes")

# ブラウザ（Web版アプリ）からの呼び出しを許可する送信元（Origin）。
# 既定は localhost / 127.0.0.1（任意のポート）だけ。ほかの送信元を許可するときは、
# カンマ区切りで CORS_ALLOWED_ORIGINS に指定する（例: https://nexus.example.com）。
# これはブラウザが守る仕組みで、curl などブラウザ以外の呼び出しは API キーで守る。
LOCAL_ORIGIN_PATTERN = re.compile(r"^https?://(localhost|127\.0\.0\.1)(:[0-9]+)?$")
EXTRA_ALLOWED_ORIGINS = {
    origin.strip()
    for origin in os.environ.get("CORS_ALLOWED_ORIGINS", "").split(",")
    if origin.strip()
}

_last_sent: dict[str, float] = {}
_last_sent_lock = threading.Lock()


def build_message(to: str, code: str) -> EmailMessage:
    message = EmailMessage()
    message["Subject"] = "【NEXUS】ログイン認証コード"
    message["From"] = formataddr((MAIL_FROM_NAME, MAIL_FROM))
    message["To"] = to
    message.set_content(
        f"NEXUS のログイン認証コードです。\n\n"
        f"    {code}\n\n"
        f"{CODE_LIFETIME_MINUTES}分以内にアプリに入力してください。\n"
        f"このメールに心当たりがない場合は、何もせずに破棄してください。\n"
    )
    return message


def make_ssl_context() -> ssl.SSLContext:
    context = ssl.create_default_context()
    if not SMTP_STRICT_TLS:
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
    return context


def send_via_port(message: EmailMessage, port: int) -> None:
    context = make_ssl_context()
    if port == 465:
        with smtplib.SMTP_SSL(SMTP_HOST, port, timeout=20, context=context) as smtp:
            smtp.login(SMTP_USER, SMTP_PASSWORD)
            smtp.send_message(message)
        return
    with smtplib.SMTP(SMTP_HOST, port, timeout=20) as smtp:
        smtp.starttls(context=context)
        smtp.login(SMTP_USER, SMTP_PASSWORD)
        smtp.send_message(message)


def send_mail(message: EmailMessage) -> None:
    """設定したポートで送る。接続できなかったときだけ、もう一方のポート（465 / 587）を試す。

    認証エラーや宛先の拒否は、ポートを変えても直らないので、そのまま呼び出し元に投げる。
    """
    ports = [SMTP_PORT] + [p for p in (465, 587) if p != SMTP_PORT]
    last_error: Exception | None = None
    for port in ports:
        try:
            send_via_port(message, port)
            return
        except (OSError, smtplib.SMTPConnectError, smtplib.SMTPServerDisconnected) as e:
            log(f"ポート{port}でGmailに接続できませんでした: {type(e).__name__}: {e}")
            last_error = e
    assert last_error is not None
    raise last_error


def too_soon(to: str) -> bool:
    now = time.monotonic()
    key = to.lower()
    with _last_sent_lock:
        last = _last_sent.get(key)
        if last is not None and now - last < MIN_INTERVAL_PER_RECIPIENT:
            return True
        _last_sent[key] = now
        # 古い記録を捨てる（メモリが増え続けないように）
        for k in [k for k, t in _last_sent.items() if now - t > 3600]:
            del _last_sent[k]
    return False


def forget_recent(to: str) -> None:
    """送信に失敗した宛先の間隔制限を解除する（送れていないのに、すぐにやり直せないようにしない）。"""
    with _last_sent_lock:
        _last_sent.pop(to.lower(), None)


class Handler(BaseHTTPRequestHandler):
    server_version = "NexusOtp/1.0"

    def _allowed_origin(self) -> str:
        """リクエストの Origin が許可したものならその値、そうでなければ空文字。"""
        origin = self.headers.get("Origin", "")
        if origin and (LOCAL_ORIGIN_PATTERN.match(origin) or origin in EXTRA_ALLOWED_ORIGINS):
            return origin
        return ""

    def _send_cors_headers(self) -> None:
        origin = self._allowed_origin()
        if not origin:
            return
        self.send_header("Access-Control-Allow-Origin", origin)
        self.send_header("Vary", "Origin")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-API-Key")
        self.send_header("Access-Control-Max-Age", "600")

    def _reply(self, status: HTTPStatus, body: dict) -> None:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self._send_cors_headers()
        self.end_headers()
        self.wfile.write(data)

    def do_OPTIONS(self) -> None:  # noqa: N802
        # ブラウザが POST の前に送る確認（プリフライト）。許可しない Origin には CORS ヘッダーを付けない
        self.send_response(HTTPStatus.NO_CONTENT)
        self._send_cors_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/health":
            self._reply(HTTPStatus.OK, {"ok": True})
        else:
            self._reply(HTTPStatus.NOT_FOUND, {"error": "not found"})

    def do_POST(self) -> None:  # noqa: N802
        if self.path != "/send-otp":
            self._reply(HTTPStatus.NOT_FOUND, {"error": "not found"})
            return

        given = self.headers.get("X-API-Key", "")
        if not API_KEY or not hmac.compare_digest(given.encode(), API_KEY.encode()):
            self._reply(HTTPStatus.UNAUTHORIZED, {"error": "invalid api key"})
            return

        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length <= 0 or length > MAX_BODY_BYTES:
            self._reply(HTTPStatus.BAD_REQUEST, {"error": "invalid body size"})
            return

        try:
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            to = str(payload["to"]).strip()
            code = str(payload["code"]).strip()
        except (ValueError, KeyError, TypeError):
            self._reply(HTTPStatus.BAD_REQUEST, {"error": "invalid json"})
            return

        if len(to) > 254 or not EMAIL_PATTERN.match(to) or not CODE_PATTERN.match(code):
            self._reply(HTTPStatus.BAD_REQUEST, {"error": "invalid to or code"})
            return

        if too_soon(to):
            self._reply(HTTPStatus.TOO_MANY_REQUESTS, {"error": "too many requests"})
            return

        try:
            send_mail(build_message(to, code))
        except smtplib.SMTPAuthenticationError as e:
            log(f"SMTP認証に失敗しました（SMTP_USER / SMTP_PASSWORD を確認）: {e}")
            forget_recent(to)
            self._reply(HTTPStatus.BAD_GATEWAY, {"error": "smtp authentication failed"})
            return
        except (smtplib.SMTPException, OSError) as e:
            log(f"メール送信に失敗しました: {type(e).__name__}: {e}")
            forget_recent(to)
            # 原因の種類（例外の名前）だけ返す。Web版は画面に出せないので、ブラウザのコンソールで分かるように
            self._reply(
                HTTPStatus.BAD_GATEWAY,
                {"error": "send failed", "reason": type(e).__name__},
            )
            return

        log(f"認証コードを送信しました → {to}")  # コードそのものはログに残さない
        self._reply(HTTPStatus.OK, {"ok": True})

    def log_message(self, format: str, *args) -> None:  # noqa: A002
        pass  # 標準のアクセスログは出さない（自前の log を使う）


def log(text: str) -> None:
    print(f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] {text}", flush=True)


def main() -> int:
    missing = [
        name
        for name, value in [
            ("OTP_API_KEY", API_KEY),
            ("SMTP_USER", SMTP_USER),
            ("SMTP_PASSWORD", SMTP_PASSWORD),
        ]
        if not value
    ]
    if missing:
        print(
            "設定が足りません: " + ", ".join(missing) + "\n"
            ".env.example を .env にコピーして、値を入れてください。",
            file=sys.stderr,
        )
        return 1

    server = ThreadingHTTPServer((HOST, PORT), Handler)
    log(f"メール送信サーバーを起動しました http://{HOST}:{PORT}/send-otp")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
