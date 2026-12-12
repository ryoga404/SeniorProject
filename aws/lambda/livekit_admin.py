"""Best-effort LiveKit Server API (RoomService/DeleteRoom) caller for non-VPC CallWsFunction.

Uses Python stdlib (urllib + HMAC-SHA256 JWT) and SSM Parameter Store so ended calls
immediately terminate the LiveKit room and disconnect any orphaned participants
without waking Aurora or adding NAT Gateway / third-party dependency costs.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import time
import urllib.error
import urllib.request
from typing import Any

import boto3

_ssm_client = None
_cached_config: tuple[str, str, str] | None = None
_config_miss_until = 0.0
_CONFIG_MISS_COOLDOWN_SECONDS = 60.0
_REQUEST_TIMEOUT_SECONDS = 4.0


def clear_cache() -> None:
    global _cached_config, _config_miss_until
    _cached_config = None
    _config_miss_until = 0.0


def _region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "ap-southeast-2"


def _ssm():
    global _ssm_client
    if _ssm_client is None:
        _ssm_client = boto3.client("ssm", region_name=_region())
    return _ssm_client


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _http_base_url(raw_url: str) -> str:
    url = raw_url.strip().rstrip("/")
    if url.startswith("wss://"):
        return "https://" + url[6:]
    if url.startswith("ws://"):
        return "http://" + url[5:]
    return url


def _load_config() -> tuple[str, str, str] | None:
    global _cached_config, _config_miss_until
    if _cached_config is not None:
        return _cached_config

    env_url = (os.environ.get("LIVEKIT_URL") or "").strip()
    env_key = (os.environ.get("LIVEKIT_API_KEY") or "").strip()
    env_secret = (os.environ.get("LIVEKIT_API_SECRET") or "").strip()
    if env_url and env_key and env_secret:
        _cached_config = (_http_base_url(env_url), env_key, env_secret)
        return _cached_config

    now = time.monotonic()
    if now < _config_miss_until:
        return None

    param_name = (os.environ.get("LIVEKIT_CONFIG_PARAM") or "").strip()
    if not param_name:
        _config_miss_until = now + _CONFIG_MISS_COOLDOWN_SECONDS
        return None

    try:
        resp = _ssm().get_parameter(Name=param_name, WithDecryption=True)
        raw = str((resp.get("Parameter") or {}).get("Value") or "").strip()
        parsed = json.loads(raw)
        if not isinstance(parsed, dict):
            raise ValueError("LiveKit SSM config must be a JSON object")
        url = str(parsed.get("url") or parsed.get("livekitUrl") or parsed.get("livekit_url") or "").strip()
        key = str(parsed.get("apiKey") or parsed.get("api_key") or parsed.get("livekit_api_key") or "").strip()
        secret = str(parsed.get("apiSecret") or parsed.get("api_secret") or parsed.get("livekit_api_secret") or "").strip()
        if not (url and key and secret):
            raise ValueError("LiveKit SSM config missing url/apiKey/apiSecret")
        _cached_config = (_http_base_url(url), key, secret)
        return _cached_config
    except Exception as exc:
        _config_miss_until = now + _CONFIG_MISS_COOLDOWN_SECONDS
        print(f"[livekit_admin] LiveKit config unavailable ({param_name}): {exc}")
        return None


def create_admin_token(*, api_key: str, api_secret: str, room_name: str, ttl_seconds: int = 60) -> str:
    now = int(time.time())
    header = {"alg": "HS256", "typ": "JWT"}
    payload: dict[str, Any] = {
        "iss": api_key,
        "nbf": now - 10,
        "exp": now + max(30, int(ttl_seconds)),
        "video": {
            "roomCreate": True,
            "roomAdmin": True,
            "room": room_name,
        },
    }
    h_b64 = _b64url(json.dumps(header, separators=(",", ":")).encode("utf-8"))
    p_b64 = _b64url(json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))
    signing_input = f"{h_b64}.{p_b64}".encode("ascii")
    sig = hmac.new(api_secret.encode("utf-8"), signing_input, hashlib.sha256).digest()
    return f"{h_b64}.{p_b64}.{_b64url(sig)}"


def delete_room_best_effort(room_name: str) -> bool:
    """Calls LiveKit RoomService/DeleteRoom; returns True when deleted or already absent."""
    clean_room = room_name.strip()
    if not clean_room:
        return False

    cfg = _load_config()
    if cfg is None:
        return False

    http_base, api_key, api_secret = cfg
    token = create_admin_token(api_key=api_key, api_secret=api_secret, room_name=clean_room)
    endpoint = f"{http_base}/twirp/livekit.RoomService/DeleteRoom"
    body = json.dumps({"room": clean_room}, separators=(",", ":")).encode("utf-8")
    req = urllib.request.Request(
        endpoint,
        data=body,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=_REQUEST_TIMEOUT_SECONDS) as resp:
            status = getattr(resp, "status", 200)
            print(f"[livekit_admin] DeleteRoom room={clean_room} status={status}")
            return 200 <= int(status) < 300
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            print(f"[livekit_admin] DeleteRoom room={clean_room} already_gone=404")
            return True
        err_body = ""
        try:
            err_body = exc.read().decode("utf-8", "replace")[:200]
        except Exception:
            pass
        print(f"[livekit_admin] DeleteRoom failed room={clean_room} http={exc.code} body={err_body}")
        return False
    except Exception as exc:
        print(f"[livekit_admin] DeleteRoom error room={clean_room}: {exc}")
        return False
