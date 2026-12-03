"""JWT (HS256) and Dart-compatible password/OTP hashing (zero third-party deps)."""

from __future__ import annotations

import base64
import datetime as dt
import hashlib
import hmac
import json
import os
import secrets
import time
from typing import Any

from errors import ApiError

_HASH_ITERATIONS = 10000
_JWT_TTL_SECONDS = 7 * 24 * 3600  # 7 days for demo convenience
_cached_jwt_secret: bytes | None = None


def now_utc() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def now_iso() -> str:
    return now_utc().isoformat().replace("+00:00", "Z")


def parse_iso(value: str) -> dt.datetime:
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    parsed = dt.datetime.fromisoformat(text)
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=dt.timezone.utc)
    return parsed


def _stretch(password: str, salt: str) -> str:
    """Matches nexus/lib/util/HashingPassword.dart byte-for-byte."""
    salt_bytes = salt.encode("utf-8")
    digest = hashlib.sha256(f"{salt}:{password}".encode("utf-8")).digest()
    for _ in range(1, _HASH_ITERATIONS):
        digest = hashlib.sha256(digest + salt_bytes).digest()
    return digest.hex()


def hash_for_storage(password: str, salt: str | None = None) -> str:
    used_salt = salt if salt is not None else secrets.token_hex(16)
    return f"{used_salt}:{_stretch(password, used_salt)}"


def verify_password(password: str, stored: str) -> bool:
    if ":" not in stored:
        return False
    salt, expected = stored.split(":", 1)
    if not salt or not expected:
        return False
    actual = _stretch(password, salt)
    return hmac.compare_digest(actual, expected)


def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64url_decode(data: str) -> bytes:
    padding = "=" * (-len(data) % 4)
    return base64.urlsafe_b64decode(data + padding)


def _get_jwt_secret() -> bytes:
    global _cached_jwt_secret
    if _cached_jwt_secret is not None:
        return _cached_jwt_secret

    direct = os.environ.get("JWT_SECRET_VALUE")
    if direct:
        _cached_jwt_secret = direct.encode("utf-8")
        return _cached_jwt_secret

    # Read JWT signing key from Aurora app_config table (no NAT Gateway / Secrets Manager needed).
    import db

    db.execute(
        """
        CREATE TABLE IF NOT EXISTS app_config (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL,
          updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        )
        """
    )
    row = db.query_one("SELECT value FROM app_config WHERE key = 'jwt_secret' LIMIT 1")
    if row and row.get("value"):
        _cached_jwt_secret = str(row["value"]).encode("utf-8")
        return _cached_jwt_secret

    generated = secrets.token_urlsafe(48)
    db.execute(
        """
        INSERT INTO app_config (key, value)
        VALUES ('jwt_secret', :val)
        ON CONFLICT (key) DO NOTHING
        """,
        {"val": generated},
    )
    row = db.query_one("SELECT value FROM app_config WHERE key = 'jwt_secret' LIMIT 1")
    secret_str = str((row or {}).get("value") or generated)
    _cached_jwt_secret = secret_str.encode("utf-8")
    return _cached_jwt_secret


def encode_jwt(
    user_id: str,
    role: str,
    ttl_seconds: int = _JWT_TTL_SECONDS,
    session_id: str | None = None,
) -> str:
    now = int(time.time())
    header = {"alg": "HS256", "typ": "JWT"}
    payload: dict[str, Any] = {
        "sub": user_id,
        "role": role,
        "iat": now,
        "exp": now + ttl_seconds,
    }
    if session_id:
        payload["sid"] = session_id
    h_b64 = _b64url_encode(json.dumps(header, separators=(",", ":")).encode("utf-8"))
    p_b64 = _b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    signing_input = f"{h_b64}.{p_b64}".encode("ascii")
    sig = hmac.new(_get_jwt_secret(), signing_input, hashlib.sha256).digest()
    return f"{h_b64}.{p_b64}.{_b64url_encode(sig)}"


def decode_jwt(token: str) -> dict[str, Any]:
    parts = token.split(".")
    if len(parts) != 3:
        raise ApiError(401, "UNAUTHORIZED", "Invalid token format")
    h_b64, p_b64, s_b64 = parts
    signing_input = f"{h_b64}.{p_b64}".encode("ascii")
    expected_sig = hmac.new(_get_jwt_secret(), signing_input, hashlib.sha256).digest()
    try:
        actual_sig = _b64url_decode(s_b64)
        payload = json.loads(_b64url_decode(p_b64).decode("utf-8"))
    except Exception as exc:
        raise ApiError(401, "UNAUTHORIZED", "Malformed token") from exc

    if not hmac.compare_digest(actual_sig, expected_sig):
        raise ApiError(401, "UNAUTHORIZED", "Invalid token signature")
    if int(payload.get("exp", 0)) < int(time.time()):
        raise ApiError(401, "TOKEN_EXPIRED", "Token expired")
    if not payload.get("sub"):
        raise ApiError(401, "UNAUTHORIZED", "Token missing subject")
    return payload
