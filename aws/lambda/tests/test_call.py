"""Unit & contract tests for LiveKit token minting, call HTTP routes, and WebSocket signaling Lambda."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import pathlib
import sys
import time
import types
import unittest
from contextlib import contextmanager
from typing import Any
from unittest import mock

TESTS_DIR = pathlib.Path(__file__).resolve().parent
LAMBDA_DIR = TESTS_DIR.parent
VENDOR_DIR = LAMBDA_DIR / "_vendor"
WS_VENDOR_DIR = LAMBDA_DIR / "_vendor_ws"
for p in (str(TESTS_DIR), str(LAMBDA_DIR), str(VENDOR_DIR), str(WS_VENDOR_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

os.environ.setdefault("JWT_SECRET_VALUE", "test-secret-key-for-unit-tests-only-1234567890")
os.environ.setdefault("MEDIA_BUCKET", "test-media-bucket")
os.environ.setdefault("AWS_REGION", "ap-southeast-2")
os.environ.setdefault("WS_STATE_TABLE", "nexus-test-ws-state")
os.environ.setdefault("CALL_EVENTS_TABLE", "nexus-test-call-events")
os.environ.setdefault("WS_API_URL", "wss://example.execute-api.ap-southeast-2.amazonaws.com/prod")
os.environ.setdefault("WS_MANAGEMENT_ENDPOINT", "https://example.execute-api.ap-southeast-2.amazonaws.com/prod")

# Reuse test_routes's boto3/botocore shim so unittest discovery order never breaks S3 tests.
import test_routes  # noqa: E402, F401
from botocore.exceptions import ClientError  # noqa: E402

import auth_jwt  # noqa: E402
import db  # noqa: E402
import handler  # noqa: E402
import livekit_token  # noqa: E402
import ws_handler  # noqa: E402
import ws_signaling  # noqa: E402
from routes import call as call_routes  # noqa: E402


def _b64url_decode(segment: str) -> bytes:
    pad = "=" * (-len(segment) % 4)
    return base64.urlsafe_b64decode(segment + pad)


class _FakeDynamoDb:
    """Minimal in-memory DynamoDB emulator supporting WsStateTable and CallEventsTable."""

    def __init__(self) -> None:
        self.items: dict[str, dict[str, dict[str, Any]]] = {}

    def put_item(self, *, TableName: str, Item: dict[str, Any]) -> dict[str, Any]:
        table = self.items.setdefault(TableName, {})
        key = (Item.get("pk") or Item.get("event_id") or {}).get("S")
        assert key is not None
        table[key] = Item
        return {}

    def delete_item(
        self,
        *,
        TableName: str,
        Key: dict[str, Any],
        ConditionExpression: str | None = None,
        ExpressionAttributeValues: dict[str, Any] | None = None,
        ReturnValues: str | None = None,
    ) -> dict[str, Any]:
        table = self.items.setdefault(TableName, {})
        key = (Key.get("pk") or Key.get("event_id") or {}).get("S")
        assert key is not None
        if ConditionExpression and "attribute_exists" in ConditionExpression and key not in table:
            raise ClientError({"Error": {"Code": "ConditionalCheckFailedException"}}, "DeleteItem")
        if ConditionExpression and "user_id = :uid" in ConditionExpression:
            expected_uid = (ExpressionAttributeValues or {}).get(":uid", {}).get("S")
            existing = table.get(key)
            if not existing or (existing.get("user_id") or {}).get("S") != expected_uid:
                raise ClientError({"Error": {"Code": "ConditionalCheckFailedException"}}, "DeleteItem")
        old = table.pop(key, None)
        return {"Attributes": old} if ReturnValues == "ALL_OLD" and old else {}

    def update_item(
        self,
        *,
        TableName: str,
        Key: dict[str, Any],
        UpdateExpression: str,
        ConditionExpression: str | None = None,
        ExpressionAttributeValues: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        table = self.items.setdefault(TableName, {})
        key = Key["pk"]["S"]
        if ConditionExpression and "attribute_exists" in ConditionExpression and key not in table:
            raise ClientError({"Error": {"Code": "ConditionalCheckFailedException"}}, "UpdateItem")
        if ExpressionAttributeValues and ":exp" in ExpressionAttributeValues:
            table[key]["expires_at"] = ExpressionAttributeValues[":exp"]
        return {}

    def query(
        self,
        *,
        TableName: str,
        IndexName: str,
        KeyConditionExpression: str,
        ExpressionAttributeValues: dict[str, Any],
    ) -> dict[str, Any]:
        table = self.items.setdefault(TableName, {})
        uid = ExpressionAttributeValues[":uid"]["S"]
        prefix = ExpressionAttributeValues.get(":prefix", {}).get("S", "")
        matched = [
            item
            for pk, item in table.items()
            if (item.get("user_id") or {}).get("S") == uid and pk.startswith(prefix)
        ]
        return {"Items": matched}


class _FakeApiGwManagement:
    def __init__(self, gone_cids: set[str] | None = None) -> None:
        self.sent: list[tuple[str, dict[str, Any]]] = []
        self.gone_cids = gone_cids or set()

    def post_to_connection(self, *, ConnectionId: str, Data: bytes) -> dict[str, Any]:
        if ConnectionId in self.gone_cids:
            raise ClientError(
                {"Error": {"Code": "GoneException"}, "ResponseMetadata": {"HTTPStatusCode": 410}},
                "PostToConnection",
            )
        self.sent.append((ConnectionId, json.loads(Data.decode("utf-8"))))
        return {}


class _FakeCallDb:
    """In-memory stand-in for Aurora tables used by routes/call.py."""

    def __init__(self) -> None:
        self.users = {
            "u1": "田中 太郎",
            "u2": "佐藤 花子",
            "u3": "鈴木 次郎",
        }
        self.rooms = {
            "D:u1:u2": {"room_id": "D:u1:u2", "kind": "direct", "name": ""},
            "grp:team1": {"room_id": "grp:team1", "kind": "group", "name": "卒研チーム"},
        }
        self.members = {
            "D:u1:u2": ["u1", "u2"],
            "grp:team1": ["u1", "u2", "u3"],
        }
        self.calls: dict[str, dict[str, Any]] = {}
        self.participants: dict[tuple[str, str], dict[str, Any]] = {}
        self.messages: list[dict[str, Any]] = []
        self.notifications: list[dict[str, Any]] = []
        self._msg_seq = 100

    @contextmanager
    def transaction(self):
        yield "tx-call"

    def query_one(self, sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
        rows = self.query(sql, params, tx_id=tx_id)
        return rows[0] if rows else None

    def query(self, sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
        params = params or {}
        norm = " ".join(sql.split())

        if "FROM chat_room_members WHERE room_id = :rid AND user_id = :uid" in norm:
            rid, uid = params["rid"], params["uid"]
            return [{"room_id": rid}] if uid in self.members.get(rid, []) else []

        if "SELECT user_id FROM chat_room_members WHERE room_id = :rid" in norm:
            return [{"user_id": u} for u in self.members.get(params["rid"], [])]

        if "SELECT * FROM chat_rooms WHERE room_id = :rid" in norm:
            r = self.rooms.get(params["rid"])
            return [r] if r else []

        if "FROM users u" in norm and "WHERE u.user_id = :uid" in norm:
            uid = params["uid"]
            return [{"name": self.users.get(uid, uid)}]

        if "FROM chat_calls c" in norm and "JOIN chat_rooms r" in norm:
            uid = params["uid"]
            res = []
            for call in self.calls.values():
                if call["status"] == "active" and uid in self.members.get(call["room_id"], []):
                    room = self.rooms[call["room_id"]]
                    res.append({**call, "room_kind": room["kind"], "room_name": room["name"]})
            return res

        if "SELECT * FROM chat_calls WHERE room_id = :rid AND status = 'active'" in norm:
            for call in self.calls.values():
                if call["room_id"] == params["rid"] and call["status"] == "active":
                    return [call]
            return []

        if "SELECT call_id FROM chat_calls WHERE room_id = :rid AND status = 'active'" in norm:
            for call in self.calls.values():
                if call["room_id"] == params["rid"] and call["status"] == "active":
                    return [{"call_id": call["call_id"]}]
            return []

        if "SELECT * FROM chat_calls WHERE call_id = :cid" in norm:
            c = self.calls.get(params["cid"])
            return [c] if c else []

        if "SELECT user_id FROM chat_call_participants" in norm:
            cid = params["cid"]
            return [
                {"user_id": p["user_id"]}
                for (c, _), p in self.participants.items()
                if c == cid and p["left_at"] is None
            ]

        if "SELECT COUNT(*) AS cnt FROM chat_call_participants WHERE call_id = :cid" in norm:
            cid = params["cid"]
            cnt = sum(1 for (c, _) in self.participants if c == cid)
            return [{"cnt": cnt}]

        if "INSERT INTO chat_messages" in norm:
            self._msg_seq += 1
            self.messages.append(
                {
                    "message_id": self._msg_seq,
                    "room_id": params["rid"],
                    "sender_id": params["uid"],
                    "message_type": "system",
                    "body": params["body"],
                    "sent_at": params["now"],
                }
            )
            return [{"message_id": self._msg_seq}]

        return []

    def execute(self, sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
        params = params or {}
        norm = " ".join(sql.split())

        if "INSERT INTO chat_calls" in norm:
            cid = params["cid"]
            self.calls[cid] = {
                "call_id": cid,
                "room_id": params["rid"],
                "kind": params["kind"],
                "status": "active",
                "started_by": params["uid"],
                "started_at": params["now"],
                "ended_at": None,
                "ended_reason": None,
            }
            return 1

        if "INSERT INTO chat_call_participants" in norm:
            cid, uid = params["cid"], params["uid"]
            self.participants[(cid, uid)] = {
                "call_id": cid,
                "user_id": uid,
                "joined_at": params["now"],
                "left_at": None,
                "last_seen_at": params["now"],
            }
            return 1

        if "UPDATE chat_call_participants SET left_at = CAST(:now AS TIMESTAMPTZ)" in norm:
            key = (params["cid"], params["uid"])
            if key in self.participants and self.participants[key]["left_at"] is None:
                self.participants[key]["left_at"] = params["now"]
            return 1

        if "UPDATE chat_call_participants SET left_at = COALESCE(left_at" in norm:
            for (cid, _), p in self.participants.items():
                if cid == params["cid"] and p["left_at"] is None:
                    p["left_at"] = params["now"]
            return 1

        if "UPDATE chat_call_participants SET last_seen_at" in norm:
            key = (params["cid"], params["uid"])
            if key in self.participants:
                self.participants[key]["last_seen_at"] = params["now"]
            return 1

        if "UPDATE chat_calls SET status = 'ended'" in norm:
            c = self.calls.get(params["cid"])
            if c and c["status"] == "active":
                c["status"] = "ended"
                c["ended_at"] = params["now"]
                c["ended_reason"] = params.get("reason") or ("declined" if "'declined'" in norm else "timeout")
            return 1

        if "INSERT INTO notifications" in norm:
            self.notifications.append(dict(params))
            return 1

        return 1


class LiveKitTokenTests(unittest.TestCase):
    def setUp(self) -> None:
        livekit_token.clear_cache()

    def tearDown(self) -> None:
        livekit_token.clear_cache()

    def test_mints_valid_hs256_jwt_from_env(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "LIVEKIT_URL": "wss://nexus-demo.livekit.cloud",
                "LIVEKIT_API_KEY": "APIkey123",
                "LIVEKIT_API_SECRET": "super-secret-livekit-key",
            },
        ):
            url, token = livekit_token.create_access_token(
                room_name="call:abc123",
                identity="u1",
                display_name="田中 太郎",
                ttl_seconds=3600,
            )

        self.assertEqual(url, "wss://nexus-demo.livekit.cloud")
        parts = token.split(".")
        self.assertEqual(len(parts), 3)

        header = json.loads(_b64url_decode(parts[0]).decode("utf-8"))
        payload = json.loads(_b64url_decode(parts[1]).decode("utf-8"))
        self.assertEqual(header, {"alg": "HS256", "typ": "JWT"})
        self.assertEqual(payload["iss"], "APIkey123")
        self.assertEqual(payload["sub"], "u1")
        self.assertEqual(payload["name"], "田中 太郎")
        self.assertEqual(payload["video"]["room"], "call:abc123")
        self.assertTrue(payload["video"]["roomJoin"])
        self.assertEqual(
            payload["roomConfig"],
            {"emptyTimeout": 30, "departureTimeout": 20},
        )

        expected_sig = hmac.new(
            b"super-secret-livekit-key",
            f"{parts[0]}.{parts[1]}".encode("ascii"),
            hashlib.sha256,
        ).digest()
        self.assertEqual(_b64url_decode(parts[2]), expected_sig)


class CallRoutesTests(unittest.TestCase):
    def setUp(self) -> None:
        livekit_token.clear_cache()
        self.fake_db = _FakeCallDb()
        self.fake_ddb = _FakeDynamoDb()
        self.env_patch = mock.patch.dict(
            os.environ,
            {
                "LIVEKIT_URL": "wss://nexus-demo.livekit.cloud",
                "LIVEKIT_API_KEY": "APIkey123",
                "LIVEKIT_API_SECRET": "super-secret-livekit-key",
                "WS_STATE_TABLE": "nexus-test-ws-state",
                "CALL_EVENTS_TABLE": "nexus-test-call-events",
                "WS_API_URL": "wss://ws.example.com/prod",
            },
        )
        self.env_patch.start()
        self.db_patches = [
            mock.patch.object(db, "query", side_effect=self.fake_db.query),
            mock.patch.object(db, "query_one", side_effect=self.fake_db.query_one),
            mock.patch.object(db, "execute", side_effect=self.fake_db.execute),
            mock.patch.object(db, "transaction", side_effect=self.fake_db.transaction),
            mock.patch.object(ws_signaling, "_client", return_value=self.fake_ddb),
        ]
        for p in self.db_patches:
            p.start()

    def tearDown(self) -> None:
        for p in self.db_patches:
            p.stop()
        self.env_patch.stop()
        livekit_token.clear_cache()

    def test_ws_ticket_issued_and_written_to_ddb(self) -> None:
        status, body = call_routes.handle("POST", "/chat/ws-ticket", {}, {}, {"user_id": "u1", "role": "student"})  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body["wsUrl"], "wss://ws.example.com/prod")
        self.assertIn(f"TICKET#{body['ticket']}", self.fake_ddb.items["nexus-test-ws-state"])

    def test_non_member_rejected_with_403(self) -> None:
        with self.assertRaises(handler.ApiError) as ctx:
            call_routes.handle(
                "POST",
                "/chat/rooms/D:u1:u2/call/join",
                {"kind": "audio"},
                {},
                {"user_id": "u3", "role": "student"},
            )
        self.assertEqual(ctx.exception.status_code, 403)

    def test_group_call_lifecycle_and_signaling_events(self) -> None:
        # u1 starts group video call
        st1, res1 = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/grp:team1/call/join",
            {"kind": "video"},
            {},
            {"user_id": "u1", "role": "student"},
        )
        self.assertEqual(st1, 200)
        self.assertTrue(res1["startedNew"])
        self.assertEqual(res1["call"]["kind"], "video")
        self.assertEqual(res1["call"]["participantIds"], ["u1"])
        self.assertEqual(len(self.fake_db.notifications), 2)

        # Signaling event targets u2 and u3 (not caller u1)
        events = list(self.fake_ddb.items["nexus-test-call-events"].values())
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["event_type"]["S"], "call.incoming")
        self.assertEqual(set(events[0]["target_user_ids"]["SS"]), {"u2", "u3"})

        # u3 declines in group call -> call stays active!
        st_dec, res_dec = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/grp:team1/call/decline",
            {},
            {},
            {"user_id": "u3", "role": "student"},
        )
        self.assertEqual(st_dec, 200)
        self.assertFalse(res_dec["ended"])

        # u2 joins the same active call
        st2, res2 = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/grp:team1/call/join",
            {"kind": "audio"},
            {},
            {"user_id": "u2", "role": "student"},
        )
        self.assertEqual(st2, 200)
        self.assertFalse(res2["startedNew"])
        self.assertEqual(res2["call"]["callId"], res1["call"]["callId"])
        self.assertEqual(res2["call"]["participantIds"], ["u1", "u2"])

        # Active calls listing shows the ongoing call for u3 too
        st_act, res_act = call_routes.handle(  # type: ignore[misc]
            "GET",
            "/chat/calls/active",
            {},
            {},
            {"user_id": "u3", "role": "student"},
        )
        self.assertEqual(st_act, 200)
        self.assertEqual(len(res_act["calls"]), 1)

        # u1 leaves -> call still active (u2 remains)
        st_l1, res_l1 = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/grp:team1/call/leave",
            {},
            {},
            {"user_id": "u1", "role": "student"},
        )
        self.assertEqual(st_l1, 200)
        self.assertFalse(res_l1["ended"])

        # u2 leaves -> last participant leaves, call ends and emits call.ended
        st_l2, res_l2 = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/grp:team1/call/leave",
            {},
            {},
            {"user_id": "u2", "role": "student"},
        )
        self.assertEqual(st_l2, 200)
        self.assertTrue(res_l2["ended"])
        event_types = [e["event_type"]["S"] for e in self.fake_ddb.items["nexus-test-call-events"].values()]
        self.assertIn("call.ended", event_types)
        self.assertTrue(any("通話が終了しました" in m["body"] for m in self.fake_db.messages))

    def test_direct_call_decline_ends_call_immediately(self) -> None:
        call_routes.handle(
            "POST",
            "/chat/rooms/D:u1:u2/call/join",
            {"kind": "audio"},
            {},
            {"user_id": "u1", "role": "student"},
        )
        st, res = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/D:u1:u2/call/decline",
            {},
            {},
            {"user_id": "u2", "role": "student"},
        )
        self.assertEqual(st, 200)
        self.assertTrue(res["ended"])
        event_types = [e["event_type"]["S"] for e in self.fake_ddb.items["nexus-test-call-events"].values()]
        self.assertIn("call.declined", event_types)
        self.assertIn("call.ended", event_types)

    def test_direct_call_leave_by_either_party_ends_call_immediately(self) -> None:
        # u1 starts 1-on-1 call, u2 joins, then u2 leaves -> call ends for both immediately
        call_routes.handle(
            "POST",
            "/chat/rooms/D:u1:u2/call/join",
            {"kind": "audio"},
            {},
            {"user_id": "u1", "role": "student"},
        )
        call_routes.handle(
            "POST",
            "/chat/rooms/D:u1:u2/call/join",
            {"kind": "audio"},
            {},
            {"user_id": "u2", "role": "student"},
        )
        st, res = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/D:u1:u2/call/leave",
            {},
            {},
            {"user_id": "u2", "role": "student"},
        )
        self.assertEqual(st, 200)
        self.assertTrue(res["ended"])
        ended_events = [
            json.loads(e["payload_json"]["S"])
            for e in self.fake_ddb.items["nexus-test-call-events"].values()
            if e["event_type"]["S"] == "call.ended"
        ]
        self.assertEqual(len(ended_events), 1)
        self.assertEqual(ended_events[0]["reason"], "completed")
        self.assertEqual(ended_events[0]["endedBy"], "u2")

    def test_join_pruning_stale_call_emits_call_ended_for_old_call(self) -> None:
        # Seed an active call whose participants have all gone stale (none in participants map)
        self.fake_db.calls["call:stale_old"] = {
            "call_id": "call:stale_old",
            "room_id": "D:u1:u2",
            "kind": "audio",
            "status": "active",
            "started_by": "u1",
            "started_at": "2026-12-12T00:00:00Z",
            "ended_at": None,
            "ended_reason": None,
        }
        st, res = call_routes.handle(  # type: ignore[misc]
            "POST",
            "/chat/rooms/D:u1:u2/call/join",
            {"kind": "audio"},
            {},
            {"user_id": "u1", "role": "student"},
        )
        self.assertEqual(st, 200)
        self.assertTrue(res["startedNew"])
        self.assertNotEqual(res["call"]["callId"], "call:stale_old")
        ended_events = [
            json.loads(e["payload_json"]["S"])
            for e in self.fake_ddb.items["nexus-test-call-events"].values()
            if e["event_type"]["S"] == "call.ended"
        ]
        self.assertEqual(len(ended_events), 1)
        self.assertEqual(ended_events[0]["callId"], "call:stale_old")
        self.assertEqual(ended_events[0]["reason"], "timeout")


class WsHandlerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.fake_ddb = _FakeDynamoDb()
        self.fake_apigw = _FakeApiGwManagement(gone_cids={"cid-stale"})
        self.patches = [
            mock.patch.object(ws_handler, "_ddb", return_value=self.fake_ddb),
            mock.patch.object(ws_handler, "_apigw", return_value=self.fake_apigw),
            mock.patch.dict(
                os.environ,
                {
                    "WS_STATE_TABLE": "nexus-test-ws-state",
                    "WS_MANAGEMENT_ENDPOINT": "https://ws.example.com/prod",
                },
            ),
        ]
        for p in self.patches:
            p.start()

    def tearDown(self) -> None:
        for p in self.patches:
            p.stop()

    def test_connect_consumes_single_use_ticket_and_rejects_replay(self) -> None:
        self.fake_ddb.put_item(
            TableName="nexus-test-ws-state",
            Item={
                "pk": {"S": "TICKET#tok123"},
                "user_id": {"S": "u2"},
                "expires_at": {"N": str(int(time.time()) + 60)},
            },
        )
        connect_event = {
            "requestContext": {"routeKey": "$connect", "connectionId": "cid-1"},
            "queryStringParameters": {"ticket": "tok123"},
        }
        r1 = ws_handler.lambda_handler(connect_event, None)
        self.assertEqual(r1["statusCode"], 200)
        self.assertIn("CONN#cid-1", self.fake_ddb.items["nexus-test-ws-state"])

        # Reusing the same ticket must fail with 401
        r2 = ws_handler.lambda_handler(connect_event, None)
        self.assertEqual(r2["statusCode"], 401)

    def test_stream_fanout_delivers_and_cleans_gone_connections(self) -> None:
        now = int(time.time())
        for cid in ("cid-live", "cid-stale"):
            self.fake_ddb.put_item(
                TableName="nexus-test-ws-state",
                Item={
                    "pk": {"S": f"CONN#{cid}"},
                    "connection_id": {"S": cid},
                    "user_id": {"S": "u2"},
                    "expires_at": {"N": str(now + 3600)},
                },
            )
        stream_event = {
            "Records": [
                {
                    "eventName": "INSERT",
                    "dynamodb": {
                        "NewImage": {
                            "target_user_ids": {"SS": ["u2"]},
                            "payload_json": {"S": json.dumps({"type": "call.incoming", "roomId": "D:u1:u2"})},
                        }
                    },
                }
            ]
        }
        result = ws_handler.lambda_handler(stream_event, None)
        self.assertEqual(result["delivered"], 1)
        self.assertEqual(len(self.fake_apigw.sent), 1)
        self.assertEqual(self.fake_apigw.sent[0][0], "cid-live")
        # Stale 410 connection must be deleted automatically
        self.assertNotIn("CONN#cid-stale", self.fake_ddb.items["nexus-test-ws-state"])
        self.assertIn("CONN#cid-live", self.fake_ddb.items["nexus-test-ws-state"])

    def test_ping_refreshes_ttl_and_replies_pong(self) -> None:
        self.fake_ddb.put_item(
            TableName="nexus-test-ws-state",
            Item={
                "pk": {"S": "CONN#cid-1"},
                "connection_id": {"S": "cid-1"},
                "user_id": {"S": "u2"},
                "expires_at": {"N": "100"},
            },
        )
        res = ws_handler.lambda_handler(
            {
                "requestContext": {"routeKey": "$default", "connectionId": "cid-1"},
                "body": json.dumps({"action": "ping"}),
            },
            None,
        )
        self.assertEqual(res["statusCode"], 200)
        self.assertEqual(self.fake_apigw.sent[0][1]["type"], "pong")
        new_exp = int(self.fake_ddb.items["nexus-test-ws-state"]["CONN#cid-1"]["expires_at"]["N"])
        self.assertGreater(new_exp, int(time.time()))

    def test_register_and_unregister_push_tokens_for_android_and_ios(self) -> None:
        with mock.patch.object(ws_signaling, "_ddb_client", self.fake_ddb):
            with mock.patch.dict(os.environ, {"WS_STATE_TABLE": "nexus-test-ws-state"}):
                status, res = call_routes.handle(
                    "POST",
                    "/chat/push-tokens",
                    {
                        "token": "fcm-tok-1",
                        "platform": "android",
                        "tokenType": "fcm",
                        "appId": "com.kcsk.nexus",
                    },
                    {},
                    {"user_id": "u2"},
                )
                self.assertEqual(status, 200)
                self.assertTrue(res["registered"])

                status_ios, res_ios = call_routes.handle(
                    "POST",
                    "/chat/push-tokens",
                    {
                        "token": "apns-voip-tok-1",
                        "platform": "ios",
                        "tokenType": "apns_voip",
                        "environment": "sandbox",
                        "appId": "com.kcsk.nexus",
                    },
                    {},
                    {"user_id": "u2"},
                )
                self.assertEqual(status_ios, 200)
                self.assertEqual(res_ios["tokenType"], "apns_voip")

                # Another user must not be able to delete u2's token
                _, other_del = call_routes.handle(
                    "DELETE",
                    "/chat/push-tokens",
                    {"token": "fcm-tok-1", "platform": "android", "tokenType": "fcm"},
                    {},
                    {"user_id": "u1"},
                )
                self.assertFalse(other_del["unregistered"])

                # Owner can unregister
                _, own_del = call_routes.handle(
                    "DELETE",
                    "/chat/push-tokens",
                    {"token": "fcm-tok-1", "platform": "android", "tokenType": "fcm"},
                    {},
                    {"user_id": "u2"},
                )
                self.assertTrue(own_del["unregistered"])

    def test_stream_dispatches_fcm_push_and_deletes_unregistered_tokens(self) -> None:
        import fcm_sender

        now = int(time.time())
        self.fake_ddb.put_item(
            TableName="nexus-test-ws-state",
            Item={
                "pk": {"S": "PUSH#android#fcm#live"},
                "user_id": {"S": "u2"},
                "token": {"S": "tok-live"},
                "platform": {"S": "android"},
                "token_type": {"S": "fcm"},
                "environment": {"S": "production"},
                "expires_at": {"N": str(now + 3600)},
            },
        )
        self.fake_ddb.put_item(
            TableName="nexus-test-ws-state",
            Item={
                "pk": {"S": "PUSH#android#fcm#dead"},
                "user_id": {"S": "u2"},
                "token": {"S": "tok-dead"},
                "platform": {"S": "android"},
                "token_type": {"S": "fcm"},
                "environment": {"S": "production"},
                "expires_at": {"N": str(now + 3600)},
            },
        )
        self.fake_ddb.put_item(
            TableName="nexus-test-ws-state",
            Item={
                "pk": {"S": "PUSH#ios#apns_voip#future"},
                "user_id": {"S": "u2"},
                "token": {"S": "tok-ios"},
                "platform": {"S": "ios"},
                "token_type": {"S": "apns_voip"},
                "environment": {"S": "production"},
                "app_id": {"S": "com.kcsk.nexus"},
                "expires_at": {"N": str(now + 3600)},
            },
        )
        sent_payloads: list[tuple[str, dict[str, str]]] = []

        def fake_send(*, token: str, data: dict[str, str], ttl_seconds: int = 45) -> str:
            sent_payloads.append((token, data))
            return "sent" if token == "tok-live" else "invalid_token"

        stream_event = {
            "Records": [
                {
                    "eventName": "INSERT",
                    "dynamodb": {
                        "NewImage": {
                            "target_user_ids": {"SS": ["u2"]},
                            "payload_json": {
                                "S": json.dumps(
                                    {
                                        "type": "call.incoming",
                                        "call": {
                                            "callId": "call:1",
                                            "roomId": "D:u1:u2",
                                            "kind": "audio",
                                            "startedBy": "u1",
                                            "startedByName": "田中 太郎",
                                            "roomKind": "direct",
                                            "roomName": "",
                                        },
                                    }
                                )
                            },
                        }
                    },
                }
            ]
        }
        with mock.patch.object(fcm_sender, "send_call_push", side_effect=fake_send):
            result = ws_handler.lambda_handler(stream_event, None)

        self.assertEqual(result["pushDelivered"], 1)
        self.assertEqual(len(sent_payloads), 2)
        self.assertEqual(sent_payloads[0][1]["type"], "call.incoming")
        self.assertEqual(sent_payloads[0][1]["startedByName"], "田中 太郎")
        self.assertNotIn("PUSH#android#fcm#dead", self.fake_ddb.items["nexus-test-ws-state"])
        self.assertIn("PUSH#android#fcm#live", self.fake_ddb.items["nexus-test-ws-state"])
        self.assertIn("PUSH#ios#apns_voip#future", self.fake_ddb.items["nexus-test-ws-state"])

    def test_fcm_sender_signs_valid_rs256_jwt_from_pkcs8_pem(self) -> None:
        import fcm_sender
        import rsa

        def _der_len(n: int) -> bytes:
            if n < 0x80:
                return bytes([n])
            b = n.to_bytes((n.bit_length() + 7) // 8, "big")
            return bytes([0x80 | len(b)]) + b

        pub, priv = rsa.newkeys(1024)
        pkcs1_der = priv.save_pkcs1(format="DER")
        # Wrap PKCS#1 inside PKCS#8 PrivateKeyInfo DER
        version = b"\x02\x01\x00"
        alg_id = b"\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00"
        octet = b"\x04" + _der_len(len(pkcs1_der)) + pkcs1_der
        body = version + alg_id + octet
        pkcs8_der = b"\x30" + _der_len(len(body)) + body
        pkcs8_pem = (
            "-----BEGIN PRIVATE KEY-----\n"
            + base64.b64encode(pkcs8_der).decode("ascii")
            + "\n-----END PRIVATE KEY-----\n"
        )

        token = fcm_sender._sign_rs256_jwt(
            client_email="test@example.iam.gserviceaccount.com",
            private_key_pem=pkcs8_pem,
            token_uri="https://oauth2.googleapis.com/token",
            now=1700000000,
        )
        parts = token.split(".")
        self.assertEqual(len(parts), 3)
        sig = _b64url_decode(parts[2])
        self.assertEqual(
            rsa.verify(f"{parts[0]}.{parts[1]}".encode("ascii"), sig, pub),
            "SHA-256",
        )

    def test_stream_call_ended_invokes_livekit_delete_room(self) -> None:
        import livekit_admin

        stream_event = {
            "Records": [
                {
                    "eventName": "INSERT",
                    "dynamodb": {
                        "NewImage": {
                            "target_user_ids": {"SS": ["u1", "u2"]},
                            "payload_json": {
                                "S": json.dumps(
                                    {
                                        "type": "call.ended",
                                        "callId": "call:ended123",
                                        "roomId": "D:u1:u2",
                                        "reason": "completed",
                                    }
                                )
                            },
                        }
                    },
                }
            ]
        }
        with mock.patch.object(livekit_admin, "delete_room_best_effort", return_value=True) as mock_del:
            ws_handler.lambda_handler(stream_event, None)
        mock_del.assert_called_once_with("call:ended123")


class LiveKitAdminTests(unittest.TestCase):
    def setUp(self) -> None:
        import livekit_admin

        livekit_admin.clear_cache()

    def tearDown(self) -> None:
        import livekit_admin

        livekit_admin.clear_cache()

    def test_delete_room_posts_twirp_request_with_room_create_jwt(self) -> None:
        import livekit_admin

        captured: list[Any] = []

        class _FakeResp:
            status = 200

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def fake_urlopen(req, timeout=None):
            captured.append((req, timeout))
            return _FakeResp()

        fake_ssm = mock.MagicMock()
        fake_ssm.get_parameter.return_value = {
            "Parameter": {
                "Value": json.dumps(
                    {
                        "url": "wss://nexus-demo.livekit.cloud",
                        "apiKey": "APIkey123",
                        "apiSecret": "super-secret-livekit-key",
                    }
                )
            }
        }
        with mock.patch.dict(os.environ, {"LIVEKIT_CONFIG_PARAM": "/nexus/livekit/config"}, clear=False), \
             mock.patch.object(livekit_admin, "_ssm", return_value=fake_ssm), \
             mock.patch("urllib.request.urlopen", side_effect=fake_urlopen):
            ok = livekit_admin.delete_room_best_effort("call:room42")

        self.assertTrue(ok)
        self.assertEqual(len(captured), 1)
        req, timeout = captured[0]
        self.assertEqual(req.full_url, "https://nexus-demo.livekit.cloud/twirp/livekit.RoomService/DeleteRoom")
        self.assertEqual(json.loads(req.data.decode("utf-8")), {"room": "call:room42"})
        auth_header = req.get_header("Authorization")
        self.assertTrue(auth_header.startswith("Bearer "))
        parts = auth_header.split(" ", 1)[1].split(".")
        payload = json.loads(_b64url_decode(parts[1]).decode("utf-8"))
        self.assertTrue(payload["video"]["roomCreate"])
        self.assertTrue(payload["video"]["roomAdmin"])
        self.assertEqual(payload["video"]["room"], "call:room42")

    def test_delete_room_handles_404_and_missing_config_gracefully(self) -> None:
        import urllib.error
        import livekit_admin

        with mock.patch.dict(
            os.environ,
            {
                "LIVEKIT_URL": "wss://nexus-demo.livekit.cloud",
                "LIVEKIT_API_KEY": "APIkey123",
                "LIVEKIT_API_SECRET": "super-secret-livekit-key",
            },
            clear=False,
        ), mock.patch(
            "urllib.request.urlopen",
            side_effect=urllib.error.HTTPError("https://x", 404, "Not Found", {}, None),  # type: ignore[arg-type]
        ):
            self.assertTrue(livekit_admin.delete_room_best_effort("call:already-gone"))

        livekit_admin.clear_cache()
        with mock.patch.dict(
            os.environ,
            {"LIVEKIT_URL": "", "LIVEKIT_API_KEY": "", "LIVEKIT_API_SECRET": "", "LIVEKIT_CONFIG_PARAM": ""},
            clear=False,
        ):
            self.assertFalse(livekit_admin.delete_room_best_effort("call:unconfigured"))

    def test_handler_admin_get_livekit_config(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "LIVEKIT_URL": "wss://nexus-demo.livekit.cloud",
                "LIVEKIT_API_KEY": "APIkey123",
                "LIVEKIT_API_SECRET": "super-secret-livekit-key",
            },
            clear=False,
        ), mock.patch.object(db, "close_conn"):
            livekit_token.clear_cache()
            res = handler.lambda_handler({"_adminAction": "get_livekit_config"}, None)
        self.assertTrue(res["ok"])
        self.assertEqual(res["url"], "wss://nexus-demo.livekit.cloud")
        self.assertEqual(res["apiKey"], "APIkey123")


if __name__ == "__main__":
    unittest.main()
