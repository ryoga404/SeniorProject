#!/usr/bin/env bash
# Web版を、メール送信サーバーと一緒に起動する（サーバーの起動し忘れを防ぐ）。
#
#   ./scripts/run_web.sh            # サーバー + Chrome（ポート 8080）
#
# Ctrl+C で終了すると、サーバーも止まる。
# EmailJS を使うなら、このスクリプトではなく README の手順で flutter run を直接実行する。
set -euo pipefail

cd "$(dirname "$0")/.."

python3 server/send_otp_server.py &
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true' EXIT INT TERM

# サーバーが応答するまで最大10秒待つ
for _ in $(seq 1 20); do
  if curl -fsS http://127.0.0.1:8000/health >/dev/null 2>&1; then
    break
  fi
  if ! kill -0 "$server_pid" 2>/dev/null; then
    echo "メール送信サーバーが起動できませんでした（上のログを確認してください）" >&2
    exit 1
  fi
  sleep 0.5
done

flutter run -d chrome --web-port=8080 "$@"
