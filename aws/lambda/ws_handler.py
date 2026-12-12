"""Non-VPC Lambda handling API Gateway WebSocket routes and DynamoDB Stream fan-out.

Kept outside the VPC intentionally so it can call API Gateway Management API
(post_to_connection) with zero NAT Gateway or Interface VPC Endpoint cost,
and without ever waking Aurora Serverless v2 from 0 ACU.
"""

from __future__ import annotations

import json
import os
import time
from typing import Any

import boto3
from botocore.exceptions import ClientError

import livekit_admin
import push_dispatcher

_ddb_client = None
_apigw_client = None
_CONN_TTL_SECONDS = 2 * 3600


def _region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "ap-southeast-2"


def _ddb():
    global _ddb_client
    if _ddb_client is None:
        _ddb_client = boto3.client("dynamodb", region_name=_region())
    return _ddb_client


def _apigw(endpoint_url: str | None = None):
    global _apigw_client
    url = endpoint_url or (os.environ.get("WS_MANAGEMENT_ENDPOINT") or "").strip()
    if _apigw_client is None or getattr(_apigw_client, "_nexus_endpoint", None) != url:
        client = boto3.client(
            "apigatewaymanagementapi",
            region_name=_region(),
            endpoint_url=url,
        )
        try:
            setattr(client, "_nexus_endpoint", url)
        except Exception:
            pass
        _apigw_client = client
    return _apigw_client


def _table_name() -> str:
    return os.environ["WS_STATE_TABLE"]


def _handle_connect(event: dict[str, Any]) -> dict[str, Any]:
    conn_id = str((event.get("requestContext") or {}).get("connectionId") or "")
    qs = event.get("queryStringParameters") or {}
    ticket = str(qs.get("ticket") or "").strip()
    if not conn_id or not ticket:
        return {"statusCode": 401, "body": "Missing ticket"}

    table = _table_name()
    now = int(time.time())
    try:
        resp = _ddb().delete_item(
            TableName=table,
            Key={"pk": {"S": f"TICKET#{ticket}"}},
            ConditionExpression="attribute_exists(pk)",
            ReturnValues="ALL_OLD",
        )
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") == "ConditionalCheckFailedException":
            return {"statusCode": 401, "body": "Invalid or already used ticket"}
        raise

    old_item = resp.get("Attributes") or {}
    user_id = str((old_item.get("user_id") or {}).get("S") or "")
    expires_at = int((old_item.get("expires_at") or {}).get("N") or "0")
    if not user_id or (expires_at and expires_at < now):
        return {"statusCode": 401, "body": "Expired ticket"}

    _ddb().put_item(
        TableName=table,
        Item={
            "pk": {"S": f"CONN#{conn_id}"},
            "connection_id": {"S": conn_id},
            "user_id": {"S": user_id},
            "connected_at": {"N": str(now)},
            "expires_at": {"N": str(now + _CONN_TTL_SECONDS)},
        },
    )
    return {"statusCode": 200, "body": "Connected"}


def _handle_disconnect(event: dict[str, Any]) -> dict[str, Any]:
    conn_id = str((event.get("requestContext") or {}).get("connectionId") or "")
    if conn_id:
        _ddb().delete_item(
            TableName=_table_name(),
            Key={"pk": {"S": f"CONN#{conn_id}"}},
        )
    return {"statusCode": 200, "body": "Disconnected"}


def _handle_default(event: dict[str, Any]) -> dict[str, Any]:
    ctx = event.get("requestContext") or {}
    conn_id = str(ctx.get("connectionId") or "")
    raw_body = event.get("body") or "{}"
    try:
        msg = json.loads(raw_body) if isinstance(raw_body, str) else {}
    except json.JSONDecodeError:
        msg = {}

    action = str(msg.get("action") or "")
    if action == "ping" and conn_id:
        now = int(time.time())
        try:
            _ddb().update_item(
                TableName=_table_name(),
                Key={"pk": {"S": f"CONN#{conn_id}"}},
                UpdateExpression="SET expires_at = :exp",
                ConditionExpression="attribute_exists(pk)",
                ExpressionAttributeValues={":exp": {"N": str(now + _CONN_TTL_SECONDS)}},
            )
        except ClientError:
            pass
        domain = ctx.get("domainName")
        stage = ctx.get("stage")
        ep = f"https://{domain}/{stage}" if domain and stage else None
        _post_safe(conn_id, json.dumps({"type": "pong", "ts": now}).encode("utf-8"), endpoint_url=ep)
    return {"statusCode": 200, "body": "OK"}


def _post_safe(conn_id: str, data: bytes, endpoint_url: str | None = None) -> bool:
    try:
        _apigw(endpoint_url).post_to_connection(ConnectionId=conn_id, Data=data)
        return True
    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code", "")
        status = exc.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
        if code == "GoneException" or status == 410:
            try:
                _ddb().delete_item(
                    TableName=_table_name(),
                    Key={"pk": {"S": f"CONN#{conn_id}"}},
                )
            except Exception:
                pass
            return False
        print(f"[ws_handler] post_to_connection failed for {conn_id}: {exc}")
        return False


def _connections_for_user(user_id: str) -> list[str]:
    resp = _ddb().query(
        TableName=_table_name(),
        IndexName="user_id-index",
        KeyConditionExpression="user_id = :uid AND begins_with(pk, :prefix)",
        ExpressionAttributeValues={
            ":uid": {"S": user_id},
            ":prefix": {"S": "CONN#"},
        },
    )
    conns: list[str] = []
    for item in resp.get("Items") or []:
        cid = str((item.get("connection_id") or {}).get("S") or "")
        if not cid:
            pk = str((item.get("pk") or {}).get("S") or "")
            if pk.startswith("CONN#"):
                cid = pk[5:]
        if cid:
            conns.append(cid)
    return conns


def _push_registrations_for_user(user_id: str) -> list[dict[str, str]]:
    resp = _ddb().query(
        TableName=_table_name(),
        IndexName="user_id-index",
        KeyConditionExpression="user_id = :uid AND begins_with(pk, :prefix)",
        ExpressionAttributeValues={
            ":uid": {"S": user_id},
            ":prefix": {"S": "PUSH#"},
        },
    )
    regs: list[dict[str, str]] = []
    for item in resp.get("Items") or []:
        pk = str((item.get("pk") or {}).get("S") or "")
        token = str((item.get("token") or {}).get("S") or "")
        platform = str((item.get("platform") or {}).get("S") or "")
        token_type = str((item.get("token_type") or {}).get("S") or "")
        environment = str((item.get("environment") or {}).get("S") or "production")
        app_id = str((item.get("app_id") or {}).get("S") or "")
        if pk and token and token_type:
            regs.append(
                {
                    "pk": pk,
                    "token": token,
                    "platform": platform,
                    "token_type": token_type,
                    "environment": environment,
                    "app_id": app_id,
                }
            )
    return regs


def _handle_stream(event: dict[str, Any]) -> dict[str, Any]:
    delivered = 0
    push_delivered = 0
    for record in event.get("Records") or []:
        if record.get("eventName") != "INSERT":
            continue
        new_image = (record.get("dynamodb") or {}).get("NewImage") or {}
        targets = (new_image.get("target_user_ids") or {}).get("SS") or []
        payload_json = str((new_image.get("payload_json") or {}).get("S") or "")
        if not targets or not payload_json:
            continue
        data = payload_json.encode("utf-8")
        seen_conns: set[str] = set()
        seen_push_pks: set[str] = set()
        push_regs: list[dict[str, str]] = []
        for uid in targets:
            for cid in _connections_for_user(uid):
                if cid in seen_conns:
                    continue
                seen_conns.add(cid)
                if _post_safe(cid, data):
                    delivered += 1
            for reg in _push_registrations_for_user(uid):
                pk = reg["pk"]
                if pk in seen_push_pks:
                    continue
                seen_push_pks.add(pk)
                push_regs.append(reg)

        try:
            envelope = json.loads(payload_json)
        except json.JSONDecodeError:
            envelope = None

        if isinstance(envelope, dict):
            ev_type = str(envelope.get("type") or "")
            if ev_type == "call.ended":
                ended_call_id = str(envelope.get("callId") or "").strip()
                if ended_call_id:
                    livekit_admin.delete_room_best_effort(ended_call_id)
            if push_regs:
                sent_count, invalid_pks = push_dispatcher.dispatch_call_event(
                    envelope,
                    push_regs,
                )
                push_delivered += sent_count
                print(
                    f"[ws_handler] event={ev_type} targets={len(targets)} "
                    f"ws={delivered} push={sent_count}/{len(push_regs)} invalid={len(invalid_pks)}"
                )
                for pk in invalid_pks:
                    try:
                        _ddb().delete_item(
                            TableName=_table_name(),
                            Key={"pk": {"S": pk}},
                        )
                    except Exception:
                        pass
    return {"delivered": delivered, "pushDelivered": push_delivered}


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    if isinstance(event, dict) and "Records" in event:
        return _handle_stream(event)

    route_key = str((event.get("requestContext") or {}).get("routeKey") or "$default")
    if route_key == "$connect":
        return _handle_connect(event)
    if route_key == "$disconnect":
        return _handle_disconnect(event)
    return _handle_default(event)
