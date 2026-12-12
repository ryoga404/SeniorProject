"""LiveKit HS256 JWT token generation using Python stdlib only (no NAT / external HTTP calls)."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import time
from typing import Any

import db
from errors import ApiError

_DEFAULT_TOKEN_TTL_SECONDS = 2 * 3600
_DEFAULT_EMPTY_TIMEOUT_SECONDS = 30
_DEFAULT_DEPARTURE_TIMEOUT_SECONDS = 20
_cached_config: tuple[str, str, str] | None = None


def clear_cache() -> None:
    global _cached_config
    _cached_config = None


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def get_livekit_config() -> tuple[str, str, str]:
    """Returns (livekit_url, api_key, api_secret) from env vars or Aurora app_config."""
    global _cached_config
    if _cached_config is not None:
        return _cached_config

    env_url = (os.environ.get("LIVEKIT_URL") or "").strip()
    env_key = (os.environ.get("LIVEKIT_API_KEY") or "").strip()
    env_secret = (os.environ.get("LIVEKIT_API_SECRET") or "").strip()
    if env_url and env_key and env_secret:
        _cached_config = (env_url, env_key, env_secret)
        return _cached_config

    rows = db.query(
        "SELECT key, value FROM app_config WHERE key IN ('livekit_url', 'livekit_api_key', 'livekit_api_secret')"
    )
    found = {str(r["key"]): str(r["value"]).strip() for r in rows if r.get("value")}
    url = env_url or found.get("livekit_url", "")
    key = env_key or found.get("livekit_api_key", "")
    secret = env_secret or found.get("livekit_api_secret", "")
    if not (url and key and secret):
        raise ApiError(
            503,
            "CALL_SERVICE_UNCONFIGURED",
            "通話サーバー（LiveKit）の設定がまだ完了していません",
        )
    _cached_config = (url, key, secret)
    return _cached_config


def save_livekit_config(url: str, api_key: str, api_secret: str) -> None:
    """Stores LiveKit credentials in Aurora app_config (called via IAM-only _adminAction)."""
    db.execute(
        """
        CREATE TABLE IF NOT EXISTS app_config (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL,
          updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        )
        """
    )
    entries = (
        ("livekit_url", url.strip()),
        ("livekit_api_key", api_key.strip()),
        ("livekit_api_secret", api_secret.strip()),
    )
    with db.transaction() as tx:
        for k, v in entries:
            db.execute(
                """
                INSERT INTO app_config (key, value, updated_at)
                VALUES (:k, :v, NOW())
                ON CONFLICT (key) DO UPDATE
                  SET value = EXCLUDED.value, updated_at = NOW()
                """,
                {"k": k, "v": v},
                tx_id=tx,
            )
    clear_cache()


def create_access_token(
    *,
    room_name: str,
    identity: str,
    display_name: str,
    ttl_seconds: int = _DEFAULT_TOKEN_TTL_SECONDS,
    metadata: str = "",
    empty_timeout_seconds: int = _DEFAULT_EMPTY_TIMEOUT_SECONDS,
    departure_timeout_seconds: int = _DEFAULT_DEPARTURE_TIMEOUT_SECONDS,
) -> tuple[str, str]:
    """Mints a LiveKit room join JWT locally using HS256 and returns (livekit_url, jwt)."""
    url, api_key, api_secret = get_livekit_config()
    now = int(time.time())
    header = {"alg": "HS256", "typ": "JWT"}
    payload: dict[str, Any] = {
        "iss": api_key,
        "sub": identity,
        "name": display_name or identity,
        "nbf": now - 10,
        "exp": now + max(60, int(ttl_seconds)),
        "video": {
            "roomJoin": True,
            "room": room_name,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
        },
        "roomConfig": {
            "emptyTimeout": max(1, int(empty_timeout_seconds)),
            "departureTimeout": max(1, int(departure_timeout_seconds)),
        },
    }
    if metadata:
        payload["metadata"] = metadata

    h_b64 = _b64url(json.dumps(header, separators=(",", ":")).encode("utf-8"))
    p_b64 = _b64url(json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))
    signing_input = f"{h_b64}.{p_b64}".encode("ascii")
    sig = hmac.new(api_secret.encode("utf-8"), signing_input, hashlib.sha256).digest()
    token = f"{h_b64}.{p_b64}.{_b64url(sig)}"
    return url, token
