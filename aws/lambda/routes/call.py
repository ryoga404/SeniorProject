"""Chat voice & video call routes (1-on-1 & group calls via LiveKit + WebSocket signaling)."""

from __future__ import annotations

import time
import uuid
from typing import Any

import auth_jwt
import db
import livekit_token
import ws_signaling
from errors import ApiError
from routes.chat import _member_ids, _require_member

_VALID_CALL_KINDS = frozenset({"audio", "video"})
_STALE_PARTICIPANT_SECONDS = 90


def _display_name(user_id: str, tx_id: str | None = None) -> str:
    row = db.query_one(
        """
        SELECT COALESCE(NULLIF(TRIM(u.display_name), ''),
               NULLIF(TRIM(COALESCE(s.last_name, '') || ' ' || COALESCE(s.first_name, '')), ''),
               NULLIF(TRIM(COALESCE(t.last_name, '') || ' ' || COALESCE(t.first_name, '')), ''),
               u.email, u.user_id) AS name
        FROM users u
        LEFT JOIN students s ON s.user_id = u.user_id
        LEFT JOIN teachers t ON t.user_id = u.user_id
        WHERE u.user_id = :uid
        LIMIT 1
        """,
        {"uid": user_id},
        tx_id=tx_id,
    )
    return str((row or {}).get("name") or user_id)


def _format_duration(started_at: Any, ended_at: Any) -> str:
    try:
        start_dt = auth_jwt.parse_iso(str(started_at))
        end_dt = auth_jwt.parse_iso(str(ended_at))
        secs = max(0, int((end_dt - start_dt).total_seconds()))
    except Exception:
        return "00:00"
    mins, rem = divmod(secs, 60)
    hours, mins = divmod(mins, 60)
    if hours > 0:
        return f"{hours}:{mins:02d}:{rem:02d}"
    return f"{mins:02d}:{rem:02d}"


def _insert_system_message(room_id: str, sender_id: str, body: str, now_ts: str, tx_id: str | None = None) -> None:
    row = db.query_one(
        """
        INSERT INTO chat_messages (room_id, sender_id, message_type, body, sent_at)
        VALUES (:rid, :uid, 'system', :body, CAST(:now AS TIMESTAMPTZ))
        RETURNING message_id
        """,
        {"rid": room_id, "uid": sender_id, "body": body, "now": now_ts},
        tx_id=tx_id,
    )
    if row:
        mid = int(row["message_id"])
        db.execute(
            """
            UPDATE chat_rooms
            SET last_message_id = :mid, last_message_at = CAST(:now AS TIMESTAMPTZ)
            WHERE room_id = :rid
            """,
            {"rid": room_id, "mid": mid, "now": now_ts},
            tx_id=tx_id,
        )
        db.execute(
            """
            UPDATE chat_room_members
            SET last_read_message_id = GREATEST(last_read_message_id, :mid)
            WHERE room_id = :rid AND user_id = :uid AND left_at IS NULL
            """,
            {"rid": room_id, "uid": sender_id, "mid": mid},
            tx_id=tx_id,
        )


def _create_call_notifications(
    *,
    room: dict[str, Any],
    caller_id: str,
    caller_name: str,
    recipients: list[str],
    kind: str,
    now_ts: str,
    tx_id: str | None = None,
) -> None:
    if not recipients:
        return
    kind_label = "ビデオ通話" if kind == "video" else "音声通話"
    is_group = room.get("kind") == "group"
    room_name = str(room.get("name") or "")
    title = room_name if is_group and room_name else caller_name
    body = f"{caller_name}が{kind_label}を開始しました" if is_group else f"{kind_label}の着信がありました"
    mgmt_no = f"nm-{int(time.time() * 1_000_000)}"
    for recipient_id in recipients:
        db.execute(
            """
            INSERT INTO notifications (
              management_no, event_id, from_user_id,
              user_id, ref_id, kind, title, body, created_at
            ) VALUES (
              :mgmt, 'chat_call', :from_uid,
              :uid, :ref_id, 'chat_call', :title, :body, CAST(:created_at AS TIMESTAMPTZ)
            )
            """,
            {
                "mgmt": mgmt_no,
                "from_uid": caller_id,
                "uid": recipient_id,
                "ref_id": room["room_id"],
                "title": title,
                "body": body,
                "created_at": now_ts,
            },
            tx_id=tx_id,
        )


def _active_participant_ids(call_id: str, tx_id: str | None = None) -> list[str]:
    rows = db.query(
        f"""
        SELECT user_id FROM chat_call_participants
        WHERE call_id = :cid
          AND left_at IS NULL
          AND last_seen_at >= NOW() - INTERVAL '{_STALE_PARTICIPANT_SECONDS} seconds'
        ORDER BY joined_at ASC
        """,
        {"cid": call_id},
        tx_id=tx_id,
    )
    return [str(r["user_id"]) for r in rows]


def _prune_stale_call_if_empty(
    call: dict[str, Any],
    room_members: list[str],
    now_ts: str,
    tx_id: str | None = None,
) -> tuple[dict[str, Any] | None, list[str], bool]:
    """Closes a call whose participants have all gone stale; returns (active_call_or_none, participants, was_closed)."""
    cid = str(call["call_id"])
    participants = _active_participant_ids(cid, tx_id=tx_id)
    if participants:
        return call, participants, False

    # Mark stale participants left and close the call cleanly
    db.execute(
        """
        UPDATE chat_call_participants
        SET left_at = COALESCE(left_at, CAST(:now AS TIMESTAMPTZ))
        WHERE call_id = :cid AND left_at IS NULL
        """,
        {"cid": cid, "now": now_ts},
        tx_id=tx_id,
    )
    db.execute(
        """
        UPDATE chat_calls
        SET status = 'ended', ended_at = CAST(:now AS TIMESTAMPTZ), ended_reason = COALESCE(ended_reason, 'timeout')
        WHERE call_id = :cid AND status = 'active'
        """,
        {"cid": cid, "now": now_ts},
        tx_id=tx_id,
    )
    return None, [], True


def _call_json(call: dict[str, Any], room: dict[str, Any], participant_ids: list[str], started_by_name: str) -> dict[str, Any]:
    return {
        "callId": str(call["call_id"]),
        "roomId": str(call["room_id"]),
        "kind": str(call["kind"]),
        "status": str(call["status"]),
        "startedBy": str(call["started_by"]),
        "startedByName": started_by_name,
        "startedAt": call["started_at"],
        "endedAt": call.get("ended_at"),
        "endedReason": call.get("ended_reason"),
        "participantIds": participant_ids,
        "roomKind": str(room.get("kind") or "direct"),
        "roomName": str(room.get("name") or ""),
    }


def _load_room(room_id: str, tx_id: str | None = None) -> dict[str, Any]:
    room = db.query_one("SELECT * FROM chat_rooms WHERE room_id = :rid LIMIT 1", {"rid": room_id}, tx_id=tx_id)
    if not room:
        raise ApiError(403, "CHAT_ROOM_ACCESS", "このチャットルームにアクセスできません")
    return room


def handle(
    method: str,
    path: str,
    body: dict[str, Any],
    query: dict[str, str],
    caller: dict[str, Any] | None,
) -> tuple[int, Any] | None:
    if not path.startswith("/chat"):
        return None
    assert caller is not None
    uid = caller["user_id"]

    if path == "/chat/ws-ticket" and method == "POST":
        return 200, ws_signaling.issue_ws_ticket(uid)

    if path == "/chat/push-tokens" and method == "POST":
        return 200, ws_signaling.register_push_token(
            user_id=uid,
            token=str(body.get("token") or ""),
            platform=str(body.get("platform") or ""),
            token_type=str(body.get("tokenType") or body.get("token_type") or ""),
            environment=str(body.get("environment") or "production"),
            app_id=str(body.get("appId") or body.get("app_id") or ""),
        )

    if path == "/chat/push-tokens" and method == "DELETE":
        return 200, ws_signaling.unregister_push_token(
            user_id=uid,
            token=str(body.get("token") or query.get("token") or ""),
            platform=str(body.get("platform") or query.get("platform") or ""),
            token_type=str(
                body.get("tokenType")
                or body.get("token_type")
                or query.get("tokenType")
                or ""
            ),
        )

    if path == "/chat/calls/active" and method == "GET":
        now_ts = auth_jwt.now_iso()
        rows = db.query(
            """
            SELECT c.*, r.kind AS room_kind, r.name AS room_name
            FROM chat_calls c
            JOIN chat_rooms r ON r.room_id = c.room_id
            JOIN chat_room_members m
              ON m.room_id = c.room_id AND m.user_id = :uid AND m.left_at IS NULL
            WHERE c.status = 'active'
            ORDER BY c.started_at DESC
            """,
            {"uid": uid},
        )
        active_list: list[dict[str, Any]] = []
        closed_events: list[tuple[str, str, list[str]]] = []
        for row in rows:
            rid = str(row["room_id"])
            members = _member_ids(rid)
            live_call, participants, closed = _prune_stale_call_if_empty(row, members, now_ts)
            if closed:
                closed_events.append((str(row["call_id"]), rid, members))
                continue
            assert live_call is not None
            room_stub = {"room_id": rid, "kind": row.get("room_kind") or "direct", "name": row.get("room_name") or ""}
            starter_name = _display_name(str(live_call["started_by"]))
            active_list.append(_call_json(live_call, room_stub, participants, starter_name))
        for cid, rid, members in closed_events:
            ws_signaling.publish_call_event(
                event_type="call.ended",
                target_user_ids=members,
                payload={"callId": cid, "roomId": rid, "reason": "timeout"},
            )
        return 200, {"calls": active_list}

    parts = [p for p in path.split("/") if p]
    # /chat/rooms/{roomId}/call[/{action}]
    if len(parts) not in (4, 5) or parts[0] != "chat" or parts[1] != "rooms" or parts[3] != "call":
        return None

    room_id = parts[2]
    action = parts[4] if len(parts) == 5 else None

    if action is None and method == "GET":
        _require_member(room_id, uid)
        room = _load_room(room_id)
        members = _member_ids(room_id)
        now_ts = auth_jwt.now_iso()
        call = db.query_one(
            "SELECT * FROM chat_calls WHERE room_id = :rid AND status = 'active' LIMIT 1",
            {"rid": room_id},
        )
        if not call:
            return 200, {"activeCall": None}
        live_call, participants, closed = _prune_stale_call_if_empty(call, members, now_ts)
        if closed or not live_call:
            ws_signaling.publish_call_event(
                event_type="call.ended",
                target_user_ids=members,
                payload={"callId": str(call["call_id"]), "roomId": room_id, "reason": "timeout"},
            )
            return 200, {"activeCall": None}
        starter_name = _display_name(str(live_call["started_by"]))
        return 200, {"activeCall": _call_json(live_call, room, participants, starter_name)}

    if action == "join" and method == "POST":
        raw_kind = str(body.get("kind") or "audio").strip().lower()
        if raw_kind not in _VALID_CALL_KINDS:
            raise ApiError(400, "INVALID_CALL_KIND", "通話種別は audio または video を指定してください")
        now_ts = auth_jwt.now_iso()
        started_new = False
        stale_closed_call_id: str | None = None
        with db.transaction() as tx:
            _require_member(room_id, uid, tx_id=tx)
            room = _load_room(room_id, tx_id=tx)
            members = _member_ids(room_id, tx_id=tx)
            caller_name = _display_name(uid, tx_id=tx)

            existing = db.query_one(
                "SELECT * FROM chat_calls WHERE room_id = :rid AND status = 'active' LIMIT 1",
                {"rid": room_id},
                tx_id=tx,
            )
            if existing:
                old_cid = str(existing["call_id"])
                existing, _, was_closed = _prune_stale_call_if_empty(existing, members, now_ts, tx_id=tx)
                if was_closed:
                    stale_closed_call_id = old_cid

            if existing is None:
                call_id = f"call:{uuid.uuid4().hex[:16]}"
                db.execute(
                    """
                    INSERT INTO chat_calls (call_id, room_id, kind, status, started_by, started_at)
                    VALUES (:cid, :rid, :kind, 'active', :uid, CAST(:now AS TIMESTAMPTZ))
                    """,
                    {"cid": call_id, "rid": room_id, "kind": raw_kind, "uid": uid, "now": now_ts},
                    tx_id=tx,
                )
                call_row = db.query_one(
                    "SELECT * FROM chat_calls WHERE call_id = :cid LIMIT 1",
                    {"cid": call_id},
                    tx_id=tx,
                )
                started_new = True
                kind_label = "ビデオ通話" if raw_kind == "video" else "音声通話"
                _insert_system_message(room_id, uid, f"{kind_label}を開始しました", now_ts, tx_id=tx)
                other_members = [m for m in members if m != uid]
                _create_call_notifications(
                    room=room,
                    caller_id=uid,
                    caller_name=caller_name,
                    recipients=other_members,
                    kind=raw_kind,
                    now_ts=now_ts,
                    tx_id=tx,
                )
            else:
                call_row = existing
                call_id = str(call_row["call_id"])

            db.execute(
                """
                INSERT INTO chat_call_participants (call_id, user_id, joined_at, left_at, last_seen_at)
                VALUES (:cid, :uid, CAST(:now AS TIMESTAMPTZ), NULL, CAST(:now AS TIMESTAMPTZ))
                ON CONFLICT (call_id, user_id) DO UPDATE
                  SET left_at = NULL, last_seen_at = CAST(:now AS TIMESTAMPTZ)
                """,
                {"cid": call_id, "uid": uid, "now": now_ts},
                tx_id=tx,
            )
            participants = _active_participant_ids(call_id, tx_id=tx)
            starter_name = caller_name if str(call_row["started_by"]) == uid else _display_name(str(call_row["started_by"]), tx_id=tx)

        assert call_row is not None
        livekit_url, token = livekit_token.create_access_token(
            room_name=call_id,
            identity=uid,
            display_name=caller_name,
        )
        call_payload = _call_json(call_row, room, participants, starter_name)

        if stale_closed_call_id:
            ws_signaling.publish_call_event(
                event_type="call.ended",
                target_user_ids=members,
                payload={"callId": stale_closed_call_id, "roomId": room_id, "reason": "timeout"},
            )

        if started_new:
            other_members = [m for m in members if m != uid]
            ws_signaling.publish_call_event(
                event_type="call.incoming",
                target_user_ids=other_members,
                payload={"call": call_payload},
            )
        else:
            ws_signaling.publish_call_event(
                event_type="call.updated",
                target_user_ids=members,
                payload={"call": call_payload},
            )

        return 200, {
            "call": call_payload,
            "livekitUrl": livekit_url,
            "token": token,
            "startedNew": started_new,
        }

    if action == "heartbeat" and method == "POST":
        _require_member(room_id, uid)
        now_ts = auth_jwt.now_iso()
        call = db.query_one(
            "SELECT call_id FROM chat_calls WHERE room_id = :rid AND status = 'active' LIMIT 1",
            {"rid": room_id},
        )
        if not call:
            return 200, {"active": False}
        db.execute(
            """
            UPDATE chat_call_participants
            SET last_seen_at = CAST(:now AS TIMESTAMPTZ)
            WHERE call_id = :cid AND user_id = :uid AND left_at IS NULL
            """,
            {"cid": call["call_id"], "uid": uid, "now": now_ts},
        )
        return 200, {"active": True}

    if action == "leave" and method == "POST":
        now_ts = auth_jwt.now_iso()
        ended = False
        call_id = ""
        call_payload: dict[str, Any] | None = None
        members: list[str] = []
        with db.transaction() as tx:
            _require_member(room_id, uid, tx_id=tx)
            room = _load_room(room_id, tx_id=tx)
            members = _member_ids(room_id, tx_id=tx)
            call = db.query_one(
                "SELECT * FROM chat_calls WHERE room_id = :rid AND status = 'active' LIMIT 1",
                {"rid": room_id},
                tx_id=tx,
            )
            if not call:
                return 200, {"ended": True}
            call_id = str(call["call_id"])
            db.execute(
                """
                UPDATE chat_call_participants
                SET left_at = CAST(:now AS TIMESTAMPTZ)
                WHERE call_id = :cid AND user_id = :uid AND left_at IS NULL
                """,
                {"cid": call_id, "uid": uid, "now": now_ts},
                tx_id=tx,
            )
            remaining = _active_participant_ids(call_id, tx_id=tx)
            joined_cnt_row = db.query_one(
                "SELECT COUNT(*) AS cnt FROM chat_call_participants WHERE call_id = :cid",
                {"cid": call_id},
                tx_id=tx,
            )
            total_joined = int((joined_cnt_row or {}).get("cnt") or 0)
            # In a 1-on-1 direct call, once both sides have joined, either side leaving ends the call immediately.
            direct_ended = room.get("kind") == "direct" and total_joined >= 2
            if not remaining or direct_ended:
                if remaining:
                    db.execute(
                        """
                        UPDATE chat_call_participants
                        SET left_at = COALESCE(left_at, CAST(:now AS TIMESTAMPTZ))
                        WHERE call_id = :cid AND left_at IS NULL
                        """,
                        {"cid": call_id, "now": now_ts},
                        tx_id=tx,
                    )
                reason = "completed" if total_joined >= 2 else "cancelled"
                db.execute(
                    """
                    UPDATE chat_calls
                    SET status = 'ended', ended_at = CAST(:now AS TIMESTAMPTZ), ended_reason = :reason
                    WHERE call_id = :cid AND status = 'active'
                    """,
                    {"cid": call_id, "now": now_ts, "reason": reason},
                    tx_id=tx,
                )
                if reason == "completed":
                    dur = _format_duration(call["started_at"], now_ts)
                    msg = f"通話が終了しました（{dur}）"
                else:
                    msg = "不在着信"
                _insert_system_message(room_id, uid, msg, now_ts, tx_id=tx)
                ended = True
            else:
                starter_name = _display_name(str(call["started_by"]), tx_id=tx)
                call_payload = _call_json(call, room, remaining, starter_name)

        if ended:
            ws_signaling.publish_call_event(
                event_type="call.ended",
                target_user_ids=members,
                payload={"callId": call_id, "roomId": room_id, "reason": reason, "endedBy": uid},
            )
        elif call_payload is not None:
            ws_signaling.publish_call_event(
                event_type="call.updated",
                target_user_ids=members,
                payload={"call": call_payload},
            )
        return 200, {"ended": ended}

    if action == "decline" and method == "POST":
        now_ts = auth_jwt.now_iso()
        ended_direct = False
        call_id = ""
        members: list[str] = []
        with db.transaction() as tx:
            _require_member(room_id, uid, tx_id=tx)
            room = _load_room(room_id, tx_id=tx)
            members = _member_ids(room_id, tx_id=tx)
            call = db.query_one(
                "SELECT * FROM chat_calls WHERE room_id = :rid AND status = 'active' LIMIT 1",
                {"rid": room_id},
                tx_id=tx,
            )
            if not call:
                return 200, {"ended": True}
            call_id = str(call["call_id"])
            # For 1-on-1 DM calls where callee hasn't joined yet, decline ends the call immediately
            if room.get("kind") == "direct":
                participants = _active_participant_ids(call_id, tx_id=tx)
                if uid not in participants:
                    db.execute(
                        """
                        UPDATE chat_call_participants
                        SET left_at = COALESCE(left_at, CAST(:now AS TIMESTAMPTZ))
                        WHERE call_id = :cid AND left_at IS NULL
                        """,
                        {"cid": call_id, "now": now_ts},
                        tx_id=tx,
                    )
                    db.execute(
                        """
                        UPDATE chat_calls
                        SET status = 'ended', ended_at = CAST(:now AS TIMESTAMPTZ), ended_reason = 'declined'
                        WHERE call_id = :cid AND status = 'active'
                        """,
                        {"cid": call_id, "now": now_ts},
                        tx_id=tx,
                    )
                    _insert_system_message(room_id, uid, "着信を拒否しました", now_ts, tx_id=tx)
                    ended_direct = True

        if ended_direct:
            ws_signaling.publish_call_event(
                event_type="call.declined",
                target_user_ids=members,
                payload={"callId": call_id, "roomId": room_id, "declinedBy": uid},
            )
            ws_signaling.publish_call_event(
                event_type="call.ended",
                target_user_ids=members,
                payload={"callId": call_id, "roomId": room_id, "reason": "declined"},
            )
        return 200, {"ended": ended_direct}

    return None
