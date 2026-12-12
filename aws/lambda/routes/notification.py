"""Notification routes (NotificationRepository)."""

from __future__ import annotations

import time
from typing import Any

import auth_jwt
import db
from errors import ApiError
from routes.common import parse_path_int

_VALID_NOTIFICATION_EVENTS = frozenset({
    "timetable_added",
    "timetable_updated",
    "chat_message",
    "chat_call",
    "class_post_created",
    "class_post_edited",
    "class_post_comment",
    "class_reply_reply",
    "class_reaction",
})


def _notif_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": int(row["notification_id"]),
        "userId": row["user_id"],
        "classId": row.get("class_id"),
        "refId": row.get("ref_id"),
        "kind": row["kind"],
        "title": row["title"],
        "body": row["body"],
        "createdAt": row["created_at"],
        "readAt": row.get("read_at"),
        "deliveredAt": row.get("delivered_at"),
        "isImportant": bool(row.get("is_important") or False),
    }


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if not path.startswith("/notifications"):
        return None
    assert caller is not None
    uid = caller["user_id"]

    if path == "/notifications/batch" and method == "POST":
        items = body.get("notifications") or []
        if not items:
            return 200, {"ok": True}
        now_ts = auth_jwt.now_iso()
        mgmt_no = f"nm-{int(time.time() * 1_000_000)}"
        param_sets = [
            {
                "mgmt": mgmt_no,
                "event_id": item["kind"] if item.get("kind") in _VALID_NOTIFICATION_EVENTS else None,
                "from_uid": item.get("fromUserId") or uid,
                "app_id": item.get("applicationId"),
                "uid": item["userId"],
                "cid": item.get("classId"),
                "ref_id": item.get("refId"),
                "kind": item["kind"],
                "title": item["title"],
                "body": item["body"],
                "created_at": now_ts,
                "is_important": bool(item.get("isImportant")),
            }
            for item in items
        ]
        db.batch_execute(
            """
            INSERT INTO notifications (
              management_no, event_id, from_user_id, application_id,
              user_id, class_id, ref_id, kind, title, body, created_at, is_important
            ) VALUES (
              :mgmt, :event_id, :from_uid, :app_id,
              :uid, :cid, :ref_id, :kind, :title, :body, CAST(:created_at AS TIMESTAMPTZ), :is_important
            )
            """,
            param_sets,
        )
        return 201, {"ok": True}

    if path == "/notifications" and method == "GET":
        limit = min(max(int(query.get("limit") or 100), 1), 500)
        rows = db.query(
            """
            SELECT n.*,
              (
                COALESCE(n.is_important, FALSE)
                OR EXISTS (
                  SELECT 1 FROM class_posts cp
                  WHERE cp.post_id::text = n.ref_id
                    AND n.kind IN (
                      'class_post_created',
                      'class_post_edited',
                      'class_post_comment',
                      'class_reply_reply',
                      'class_reaction'
                    )
                    AND 'important' = ANY(string_to_array(cp.tags, ','))
                )
              ) AS is_important
            FROM notifications n
            WHERE n.user_id = :uid
            ORDER BY n.created_at DESC, n.notification_id DESC
            LIMIT :lim
            """,
            {"uid": uid, "lim": limit},
        )
        return 200, {"notifications": [_notif_json(r) for r in rows]}

    if path == "/notifications/unread-count" and method == "GET":
        row = db.query_one(
            "SELECT COUNT(*) AS cnt FROM notifications WHERE user_id = :uid AND read_at IS NULL",
            {"uid": uid},
        )
        return 200, {"count": int((row or {}).get("cnt") or 0)}

    if path == "/notifications/undelivered" and method == "GET":
        rows = db.query(
            """
            SELECT * FROM notifications
            WHERE user_id = :uid AND delivered_at IS NULL
            ORDER BY notification_id ASC
            """,
            {"uid": uid},
        )
        return 200, {"notifications": [_notif_json(r) for r in rows]}

    if path == "/notifications/delivered" and method == "POST":
        ids = [int(i) for i in (body.get("ids") or [])]
        if not ids:
            return 200, {"ok": True}
        now_ts = auth_jwt.now_iso()
        placeholders = ", ".join(f":id_{idx}" for idx in range(len(ids)))
        params: dict[str, Any] = {"now": now_ts, "uid": uid}
        for idx, nid in enumerate(ids):
            params[f"id_{idx}"] = nid
        db.execute(
            f"""
            UPDATE notifications
            SET delivered_at = CAST(:now AS TIMESTAMPTZ)
            WHERE user_id = :uid AND delivered_at IS NULL AND notification_id IN ({placeholders})
            """,
            params,
        )
        return 200, {"ok": True}

    if path == "/notifications/read-all" and method == "POST":
        db.execute(
            "UPDATE notifications SET read_at = CAST(:now AS TIMESTAMPTZ) WHERE user_id = :uid AND read_at IS NULL",
            {"now": auth_jwt.now_iso(), "uid": uid},
        )
        return 200, {"ok": True}

    if path == "/notifications/read" and method == "DELETE":
        db.execute(
            """
            DELETE FROM notifications n
            WHERE n.user_id = :uid
              AND n.read_at IS NOT NULL
              AND NOT COALESCE(n.is_important, FALSE)
              AND NOT EXISTS (
                SELECT 1 FROM class_posts cp
                WHERE cp.post_id::text = n.ref_id
                  AND n.kind IN (
                    'class_post_created',
                    'class_post_edited',
                    'class_post_comment',
                    'class_reply_reply',
                    'class_reaction'
                  )
                  AND 'important' = ANY(string_to_array(cp.tags, ','))
              )
            """,
            {"uid": uid},
        )
        return 200, {"ok": True}

    if path == "/notifications/read-by-ref" and method == "POST":
        kind = str(body.get("kind") or "")
        ref_id = str(body.get("refId") or "")
        if not kind or not ref_id:
            raise ApiError(400, "INVALID_INPUT", "kind and refId are required")
        db.execute(
            """
            UPDATE notifications
            SET read_at = CAST(:now AS TIMESTAMPTZ)
            WHERE user_id = :uid AND kind = :kind AND ref_id = :ref AND read_at IS NULL
            """,
            {"now": auth_jwt.now_iso(), "uid": uid, "kind": kind, "ref": ref_id},
        )
        return 200, {"ok": True}

    parts = path.strip("/").split("/")
    if len(parts) == 2 and method == "DELETE":
        nid = parse_path_int(parts[1], "notificationId")
        db.execute(
            "DELETE FROM notifications WHERE notification_id = :nid AND user_id = :uid",
            {"nid": nid, "uid": uid},
        )
        return 200, {"ok": True}

    if len(parts) == 3 and parts[2] == "read" and method == "POST":
        nid = parse_path_int(parts[1], "notificationId")
        db.execute(
            """
            UPDATE notifications
            SET read_at = CAST(:now AS TIMESTAMPTZ)
            WHERE notification_id = :nid AND user_id = :uid AND read_at IS NULL
            """,
            {"now": auth_jwt.now_iso(), "nid": nid, "uid": uid},
        )
        return 200, {"ok": True}

    return None
