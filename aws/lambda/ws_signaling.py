"""DynamoDB signaling bridge from private VPC ApiLambdaFunction to non-VPC CallWsFunction."""

from __future__ import annotations

import hashlib
import json
import os
import secrets
import time
import uuid
from typing import Any

import boto3
from botocore.exceptions import ClientError

from errors import ApiError

_ddb_client = None
_TICKET_TTL_SECONDS = 60
_EVENT_TTL_SECONDS = 300
_PUSH_TOKEN_TTL_SECONDS = 30 * 86400
_VALID_PLATFORMS = {"android", "ios"}
_VALID_TOKEN_TYPES = {"fcm", "apns_voip"}
_VALID_ENVIRONMENTS = {"production", "sandbox"}


def _region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "ap-southeast-2"


def _client():
    global _ddb_client
    if _ddb_client is None:
        _ddb_client = boto3.client("dynamodb", region_name=_region())
    return _ddb_client


def ws_api_url() -> str:
    return (os.environ.get("WS_API_URL") or "").strip()


def issue_ws_ticket(user_id: str) -> dict[str, Any]:
    """Creates a single-use 60s WebSocket ticket in WsStateTable via DynamoDB Gateway Endpoint."""
    table = (os.environ.get("WS_STATE_TABLE") or "").strip()
    url = ws_api_url()
    if not table or not url:
        raise ApiError(
            503,
            "WS_SIGNALING_UNCONFIGURED",
            "リアルタイム着信サーバーが設定されていません",
        )
    ticket = secrets.token_hex(24)
    now = int(time.time())
    _client().put_item(
        TableName=table,
        Item={
            "pk": {"S": f"TICKET#{ticket}"},
            "user_id": {"S": user_id},
            "created_at": {"N": str(now)},
            "expires_at": {"N": str(now + _TICKET_TTL_SECONDS)},
        },
    )
    return {
        "ticket": ticket,
        "wsUrl": url,
        "expiresIn": _TICKET_TTL_SECONDS,
    }


def _push_pk(platform: str, token_type: str, token: str) -> str:
    digest = hashlib.sha256(token.encode("utf-8")).hexdigest()[:32]
    return f"PUSH#{platform}#{token_type}#{digest}"


def register_push_token(
    *,
    user_id: str,
    token: str,
    platform: str,
    token_type: str,
    environment: str = "production",
    app_id: str = "",
) -> dict[str, Any]:
    """Stores an Android FCM or iOS APNs VoIP device push token in WsStateTable."""
    table = (os.environ.get("WS_STATE_TABLE") or "").strip()
    if not table:
        raise ApiError(
            503,
            "WS_SIGNALING_UNCONFIGURED",
            "プッシュ着信サーバーが設定されていません",
        )
    clean_token = token.strip()
    clean_platform = platform.strip().lower()
    clean_type = token_type.strip().lower()
    clean_env = (environment or "production").strip().lower()
    clean_app_id = app_id.strip()

    if not clean_token or len(clean_token) > 4096:
        raise ApiError(400, "INVALID_PUSH_TOKEN", "プッシュトークンが不正です")
    if clean_platform not in _VALID_PLATFORMS:
        raise ApiError(400, "INVALID_PUSH_PLATFORM", "platform は android または ios を指定してください")
    if clean_type not in _VALID_TOKEN_TYPES:
        raise ApiError(400, "INVALID_PUSH_TOKEN_TYPE", "tokenType は fcm または apns_voip を指定してください")
    if clean_env not in _VALID_ENVIRONMENTS:
        clean_env = "production"

    now = int(time.time())
    pk = _push_pk(clean_platform, clean_type, clean_token)
    item: dict[str, Any] = {
        "pk": {"S": pk},
        "user_id": {"S": user_id},
        "token": {"S": clean_token},
        "platform": {"S": clean_platform},
        "token_type": {"S": clean_type},
        "environment": {"S": clean_env},
        "updated_at": {"N": str(now)},
        "expires_at": {"N": str(now + _PUSH_TOKEN_TTL_SECONDS)},
    }
    if clean_app_id:
        item["app_id"] = {"S": clean_app_id}
    _client().put_item(TableName=table, Item=item)
    return {"registered": True, "platform": clean_platform, "tokenType": clean_type}


def unregister_push_token(
    *,
    user_id: str,
    token: str,
    platform: str,
    token_type: str,
) -> dict[str, Any]:
    """Removes a device push token owned by user_id from WsStateTable."""
    table = (os.environ.get("WS_STATE_TABLE") or "").strip()
    clean_token = token.strip()
    clean_platform = platform.strip().lower()
    clean_type = token_type.strip().lower()
    if not table or not clean_token or clean_platform not in _VALID_PLATFORMS or clean_type not in _VALID_TOKEN_TYPES:
        return {"unregistered": False}
    pk = _push_pk(clean_platform, clean_type, clean_token)
    try:
        _client().delete_item(
            TableName=table,
            Key={"pk": {"S": pk}},
            ConditionExpression="user_id = :uid",
            ExpressionAttributeValues={":uid": {"S": user_id}},
        )
        return {"unregistered": True}
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") == "ConditionalCheckFailedException":
            return {"unregistered": False}
        raise


def publish_call_event(
    *,
    event_type: str,
    target_user_ids: list[str],
    payload: dict[str, Any],
) -> None:
    """Writes a short-lived signaling event to CallEventsTable (triggers CallWsFunction via Stream)."""
    table = (os.environ.get("CALL_EVENTS_TABLE") or "").strip()
    unique_targets = [uid for uid in dict.fromkeys(target_user_ids) if uid]
    if not table or not unique_targets:
        return
    now = int(time.time())
    event_id = f"ev:{now}:{uuid.uuid4().hex[:12]}"
    envelope = {"type": event_type, **payload}
    try:
        _client().put_item(
            TableName=table,
            Item={
                "event_id": {"S": event_id},
                "event_type": {"S": event_type},
                "target_user_ids": {"SS": unique_targets},
                "payload_json": {"S": json.dumps(envelope, ensure_ascii=False)},
                "created_at": {"N": str(now)},
                "expires_at": {"N": str(now + _EVENT_TTL_SECONDS)},
            },
        )
    except Exception as exc:
        # Call creation / join should still succeed even if signaling delivery fails transiently
        print(f"[ws_signaling] Failed to publish {event_type}: {exc}")
