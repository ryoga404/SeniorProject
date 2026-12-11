"""FCM HTTP v1 high-priority data-only sender for CallWsFunction (non-VPC).

Uses pure-Python `rsa` + stdlib `urllib.request` so the Lambda package stays tiny
and deploys identically from macOS or Linux without native C wheels.
"""

from __future__ import annotations

import base64
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

import boto3
from botocore.exceptions import ClientError

_FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
_DEFAULT_TOKEN_URI = "https://oauth2.googleapis.com/token"
_UNCONFIGURED_RETRY_SECONDS = 300

_ssm_client = None
_cached_sa: dict[str, str] | None = None
_sa_missing_until: float = 0.0
_cached_access_token: str | None = None
_access_token_exp: float = 0.0


def clear_cache() -> None:
    global _cached_sa, _sa_missing_until, _cached_access_token, _access_token_exp
    _cached_sa = None
    _sa_missing_until = 0.0
    _cached_access_token = None
    _access_token_exp = 0.0


def _region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "ap-southeast-2"


def _ssm():
    global _ssm_client
    if _ssm_client is None:
        _ssm_client = boto3.client("ssm", region_name=_region())
    return _ssm_client


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _read_der_element(data: bytes, offset: int) -> tuple[int, bytes, int]:
    """Reads one ASN.1 DER TLV element, returning (tag, value_bytes, next_offset)."""
    tag = data[offset]
    offset += 1
    length = data[offset]
    offset += 1
    if length & 0x80:
        num_bytes = length & 0x7F
        length = int.from_bytes(data[offset : offset + num_bytes], "big")
        offset += num_bytes
    value = data[offset : offset + length]
    return tag, value, offset + length


def _pem_to_pkcs1_der(pem: str) -> bytes:
    """Converts either PKCS#1 or PKCS#8 RSA private key PEM into PKCS#1 DER bytes."""
    lines = [
        line.strip()
        for line in pem.strip().splitlines()
        if line.strip() and not line.strip().startswith("-----")
    ]
    raw_der = base64.b64decode("".join(lines))
    if "BEGIN RSA PRIVATE KEY" in pem:
        return raw_der

    # PKCS#8 PrivateKeyInfo ::= SEQUENCE { INTEGER(0), AlgorithmIdentifier, OCTET STRING(pkcs1_der) }
    tag, seq_body, _ = _read_der_element(raw_der, 0)
    if tag != 0x30:
        raise ValueError("Invalid PKCS#8 DER: expected SEQUENCE")
    _, _, pos = _read_der_element(seq_body, 0)  # version INTEGER
    _, _, pos = _read_der_element(seq_body, pos)  # algorithm SEQUENCE
    octet_tag, pkcs1_der, _ = _read_der_element(seq_body, pos)
    if octet_tag != 0x04:
        raise ValueError("Invalid PKCS#8 DER: expected OCTET STRING")
    return pkcs1_der


def _sign_rs256_jwt(client_email: str, private_key_pem: str, token_uri: str, now: int) -> str:
    import rsa  # type: ignore[import-untyped]

    header = {"alg": "RS256", "typ": "JWT"}
    payload = {
        "iss": client_email,
        "scope": _FCM_SCOPE,
        "aud": token_uri,
        "iat": now,
        "exp": now + 3600,
    }
    signing_input = (
        f"{_b64url(json.dumps(header, separators=(',', ':')).encode('utf-8'))}."
        f"{_b64url(json.dumps(payload, separators=(',', ':')).encode('utf-8'))}"
    )
    pkcs1_der = _pem_to_pkcs1_der(private_key_pem)
    priv_key = rsa.PrivateKey.load_pkcs1(pkcs1_der, format="DER")
    sig = rsa.sign(signing_input.encode("ascii"), priv_key, "SHA-256")
    return f"{signing_input}.{_b64url(sig)}"


def _load_service_account() -> dict[str, str] | None:
    global _cached_sa, _sa_missing_until
    if _cached_sa is not None:
        return _cached_sa
    now = time.time()
    if now < _sa_missing_until:
        return None

    inline = (os.environ.get("FCM_SERVICE_ACCOUNT_JSON") or "").strip()
    raw_json = inline
    if not raw_json:
        param_name = (os.environ.get("FCM_SERVICE_ACCOUNT_PARAM") or "").strip()
        if not param_name:
            _sa_missing_until = now + _UNCONFIGURED_RETRY_SECONDS
            return None
        try:
            resp = _ssm().get_parameter(Name=param_name, WithDecryption=True)
            raw_json = str((resp.get("Parameter") or {}).get("Value") or "").strip()
        except ClientError as exc:
            code = exc.response.get("Error", {}).get("Code", "")
            if code in ("ParameterNotFound", "AccessDeniedException"):
                _sa_missing_until = now + _UNCONFIGURED_RETRY_SECONDS
                return None
            print(f"[fcm_sender] Failed to read SSM parameter {param_name}: {exc}")
            _sa_missing_until = now + 60
            return None

    try:
        parsed = json.loads(raw_json)
        project_id = str(parsed.get("project_id") or "").strip()
        client_email = str(parsed.get("client_email") or "").strip()
        private_key = str(parsed.get("private_key") or "").strip()
        token_uri = str(parsed.get("token_uri") or _DEFAULT_TOKEN_URI).strip()
        if not (project_id and client_email and private_key):
            raise ValueError("Missing required Firebase service account fields")
        _cached_sa = {
            "project_id": project_id,
            "client_email": client_email,
            "private_key": private_key,
            "token_uri": token_uri,
        }
        return _cached_sa
    except Exception as exc:
        print(f"[fcm_sender] Invalid Firebase service account JSON: {exc}")
        _sa_missing_until = now + _UNCONFIGURED_RETRY_SECONDS
        return None


def _http_post_json(url: str, headers: dict[str, str], body: bytes, timeout: int = 8) -> tuple[int, str]:
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return int(resp.status), resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        return int(exc.code), err_body


def _get_access_token(sa: dict[str, str]) -> str:
    global _cached_access_token, _access_token_exp
    now = time.time()
    if _cached_access_token and now < _access_token_exp - 300:
        return _cached_access_token

    assertion = _sign_rs256_jwt(
        client_email=sa["client_email"],
        private_key_pem=sa["private_key"],
        token_uri=sa["token_uri"],
        now=int(now),
    )
    form = urllib.parse.urlencode(
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": assertion,
        }
    ).encode("utf-8")
    status, body = _http_post_json(
        sa["token_uri"],
        {"Content-Type": "application/x-www-form-urlencoded"},
        form,
    )
    if status != 200:
        raise RuntimeError(f"Google OAuth2 token exchange failed ({status}): {body}")
    parsed = json.loads(body)
    token = str(parsed.get("access_token") or "")
    expires_in = int(parsed.get("expires_in") or 3600)
    if not token:
        raise RuntimeError("Google OAuth2 response missing access_token")
    _cached_access_token = token
    _access_token_exp = now + expires_in
    return token


def _is_invalid_token_error(status: int, body: str) -> bool:
    if status == 404:
        return True
    try:
        parsed = json.loads(body)
        err = parsed.get("error") or {}
        for detail in err.get("details") or []:
            if detail.get("errorCode") in ("UNREGISTERED", "SENDER_ID_MISMATCH"):
                return True
        msg = str(err.get("message") or "").lower()
        if status == 400 and "registration token" in msg:
            return True
    except Exception:
        pass
    return False


def send_call_push(
    *,
    token: str,
    data: dict[str, str],
    ttl_seconds: int = 45,
) -> str:
    """Sends a high-priority data-only FCM message.

    Returns one of: 'sent', 'invalid_token', 'skipped', 'error'.
    """
    sa = _load_service_account()
    if sa is None:
        return "skipped"

    try:
        access_token = _get_access_token(sa)
        url = f"https://fcm.googleapis.com/v1/projects/{sa['project_id']}/messages:send"
        payload = {
            "message": {
                "token": token,
                "data": {str(k): str(v) for k, v in data.items()},
                "android": {
                    "priority": "HIGH",
                    "ttl": f"{max(1, ttl_seconds)}s",
                },
            }
        }
        status, body = _http_post_json(
            url,
            {
                "Authorization": f"Bearer {access_token}",
                "Content-Type": "application/json; charset=utf-8",
            },
            json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        )
        if 200 <= status < 300:
            return "sent"
        if _is_invalid_token_error(status, body):
            return "invalid_token"
        print(f"[fcm_sender] FCM send failed ({status}): {body}")
        return "error"
    except Exception as exc:
        print(f"[fcm_sender] Unexpected error sending FCM push: {exc}")
        return "error"
