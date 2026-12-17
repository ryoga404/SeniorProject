"""AWS Lambda entrypoint for Nexus HTTP API (API Gateway v2.0 payload)."""

from __future__ import annotations

import base64
import datetime as dt
import json
import traceback
from typing import Any
from urllib.parse import unquote

import auth_jwt
import db
import livekit_token
import s3_media
from errors import ApiError
from routes import (
    application as application_routes,
    auth as auth_routes,
    call as call_routes,
    chat as chat_routes,
    class_room as class_room_routes,
    notification as notification_routes,
    records as records_routes,
    school_class as class_routes,
    settings as settings_routes,
    subject as subject_routes,
    timetable as timetable_routes,
)

_PUBLIC_ROUTES = {
    ("GET", "/health"),
    ("GET", "/institutions"),
    ("POST", "/institutions/verify"),
    ("GET", "/auth/status"),
    ("POST", "/auth/initial-admin"),
    ("POST", "/auth/login-destinations"),
    ("POST", "/auth/dev-login"),
    ("POST", "/auth/otp/issue"),
    ("POST", "/auth/otp/discard"),
    ("POST", "/auth/otp/verify"),
}

_ROUTERS = (
    auth_routes.handle,
    class_routes.handle,
    subject_routes.handle,
    timetable_routes.handle,
    class_room_routes.handle,
    notification_routes.handle,
    call_routes.handle,
    chat_routes.handle,
    application_routes.handle,
    records_routes.handle,
    settings_routes.handle,
)


def _response(status: int, payload: Any) -> dict[str, Any]:
    return {
        "statusCode": status,
        "headers": {
            "content-type": "application/json; charset=utf-8",
            "cache-control": "no-store",
        },
        "body": json.dumps(payload, ensure_ascii=False),
    }


def _parse_body(event: dict[str, Any]) -> dict[str, Any]:
    raw = event.get("body")
    if not raw:
        return {}
    if event.get("isBase64Encoded"):
        raw = base64.b64decode(raw).decode("utf-8")
    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ApiError(400, "INVALID_JSON", "Request body must be valid JSON") from exc
    if not isinstance(parsed, dict):
        raise ApiError(400, "INVALID_JSON", "Request body must be a JSON object")
    return parsed


def _authenticate(event: dict[str, Any]) -> dict[str, Any]:
    headers = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    auth_header = headers.get("authorization", "")
    if not auth_header.startswith("Bearer "):
        raise ApiError(401, "UNAUTHORIZED", "認証が必要です")
    token = auth_header[7:].strip()
    claims = auth_jwt.decode_jwt(token)
    uid = claims["sub"]
    # Verify latest role, institution status, enrollment status, and active session from DB
    row = db.query_one(
        """
        SELECT u.user_id, u.role, u.active_session_id, u.institution_code,
               i.enabled AS institution_enabled,
               sr.ended_on AS student_ended_on
        FROM users u
        LEFT JOIN institutions i ON i.institution_code = u.institution_code
        LEFT JOIN student_registrations sr ON sr.user_id = u.user_id
        WHERE u.user_id = :uid
        LIMIT 1
        """,
        {"uid": uid},
    )
    if not row:
        raise ApiError(401, "INVALID_CREDENTIALS", "ユーザーが存在しません")
    if row.get("institution_enabled") is False:
        raise ApiError(401, "INVALID_CREDENTIALS", "所属する教育機関が利用できません")
    today_jst = (auth_jwt.now_utc() + dt.timedelta(hours=9)).strftime("%Y-%m-%d")
    ended_on = str(row.get("student_ended_on") or "").strip()
    if ended_on and ended_on <= today_jst:
        raise ApiError(401, "ACCOUNT_INACTIVE", "このアカウントは利用できません")
    if row["role"] != "student":
        active_sid = row.get("active_session_id")
        if active_sid and claims.get("sid") != active_sid:
            raise ApiError(
                401,
                "SESSION_REPLACED",
                "別の端末でログインされたため、ログアウトしました",
            )
    return {
        "user_id": row["user_id"],
        "role": row["role"],
        "institution_code": row.get("institution_code"),
    }


def _handle_admin_invoke(event: dict[str, Any]) -> dict[str, Any]:
    """Direct IAM-authenticated Lambda invoke hook for VPC-private DB/S3 operations.

    Never reachable through API Gateway (caller checks requestContext/httpMethod absence).
    """
    action = str(event.get("_adminAction") or "")
    if action == "set_jwt_secret":
        value = str(event.get("value") or "").strip()
        if not value:
            return {"ok": False, "error": "value is required"}
        db.execute(
            """
            CREATE TABLE IF NOT EXISTS app_config (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL,
              updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
            )
            """
        )
        db.execute(
            """
            INSERT INTO app_config (key, value, updated_at)
            VALUES ('jwt_secret', :val, NOW())
            ON CONFLICT (key) DO UPDATE
              SET value = EXCLUDED.value, updated_at = NOW()
            """,
            {"val": value},
        )
        auth_jwt._cached_jwt_secret = None
        return {"ok": True}

    if action == "run_sql":
        raw_stmts = event.get("statements")
        if isinstance(raw_stmts, list):
            statements = [str(s).strip() for s in raw_stmts if str(s).strip()]
        else:
            single = str(event.get("sql") or "").strip()
            statements = [single] if single else []
        if not statements:
            return {"ok": False, "error": "statements or sql is required"}
        with db.transaction() as tx_id:
            for stmt in statements:
                db.execute(stmt, tx_id=tx_id)
        return {"ok": True, "executed": len(statements)}

    if action == "s3_smoke_test":
        meta = s3_media.head_object("pending/vpc-endpoint-smoke-check")
        return {"ok": True, "exists": meta is not None}

    if action == "set_livekit_config":
        url = str(event.get("url") or "").strip()
        api_key = str(event.get("apiKey") or "").strip()
        api_secret = str(event.get("apiSecret") or "").strip()
        if not (url and api_key and api_secret):
            return {"ok": False, "error": "url, apiKey, and apiSecret are required"}
        livekit_token.save_livekit_config(url, api_key, api_secret)
        return {"ok": True}

    if action == "get_livekit_config":
        try:
            url, api_key, api_secret = livekit_token.get_livekit_config()
        except ApiError as err:
            return {"ok": False, "error": err.message}
        return {"ok": True, "url": url, "apiKey": api_key, "apiSecret": api_secret}

    return {"ok": False, "error": f"Unknown admin action: {action}"}


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    if (
        isinstance(event, dict)
        and "_adminAction" in event
        and "requestContext" not in event
        and "httpMethod" not in event
    ):
        try:
            return _handle_admin_invoke(event)
        finally:
            db.close_conn()

    http_ctx = (event.get("requestContext") or {}).get("http") or {}
    method = str(http_ctx.get("method") or event.get("httpMethod") or "GET").upper()
    raw_path = str(event.get("rawPath") or event.get("path") or "/")
    path = unquote(raw_path).rstrip("/") or "/"
    query = {k: str(v) for k, v in (event.get("queryStringParameters") or {}).items()}

    if method == "OPTIONS":
        return _response(204, {})

    try:
        if method == "GET" and path == "/health":
            db.query_one("SELECT 1 AS ok")
            return _response(200, {"ok": True})

        caller: dict[str, Any] | None = None
        if (method, path) not in _PUBLIC_ROUTES:
            caller = _authenticate(event)

        body = _parse_body(event) if method in ("POST", "PUT", "PATCH") else {}

        for router in _ROUTERS:
            res = router(method, path, body, query, caller)
            if res is not None:
                status, payload = res
                return _response(status, payload)

        raise ApiError(404, "NOT_FOUND", f"Route not found: {method} {path}")
    except ApiError as err:
        return _response(err.status_code, err.to_dict())
    except Exception as exc:
        traceback.print_exc()
        return _response(500, {"code": "INTERNAL_ERROR", "message": str(exc)})
    finally:
        db.close_conn()
