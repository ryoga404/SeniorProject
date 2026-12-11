"""DynamoDB signaling bridge from private VPC ApiLambdaFunction to non-VPC CallWsFunction."""

from __future__ import annotations

import json
import os
import secrets
import time
import uuid
from typing import Any

import boto3

from errors import ApiError

_ddb_client = None
_TICKET_TTL_SECONDS = 60
_EVENT_TTL_SECONDS = 300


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
