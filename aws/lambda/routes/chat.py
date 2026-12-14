"""Chat routes (ChatRepository + consolidated /sync endpoint)."""

from __future__ import annotations

import uuid
from typing import Any

import auth_jwt
import db
import s3_media
from errors import ApiError
from routes.common import (
    ALLOWED_IMAGE_MIMES,
    MAX_CHAT_FILE_BYTES,
    MAX_CHAT_GROUP_MEMBERS,
    MAX_IMAGE_BYTES,
    MIN_CHAT_GROUP_MEMBERS_AFTER_REMOVAL,
    parse_path_int,
)


def _direct_room_id(u1: str, u2: str) -> str:
    pair = sorted([u1, u2])
    return f"D:{pair[0]}:{pair[1]}"


def _image_ext(mime: str) -> str:
    return {
        "image/png": "png",
        "image/jpeg": "jpg",
        "image/gif": "gif",
        "image/webp": "webp",
    }.get(mime, "img")


def _require_member(room_id: str, user_id: str, tx_id: str | None = None) -> None:
    row = db.query_one(
        "SELECT room_id FROM chat_room_members WHERE room_id = :rid AND user_id = :uid AND left_at IS NULL LIMIT 1",
        {"rid": room_id, "uid": user_id},
        tx_id=tx_id,
    )
    if not row:
        raise ApiError(403, "CHAT_ROOM_ACCESS", "このチャットルームにアクセスできません")


def _require_group_member(room_id: str, user_id: str, tx_id: str | None = None) -> dict[str, Any]:
    _require_member(room_id, user_id, tx_id=tx_id)
    room = db.query_one("SELECT * FROM chat_rooms WHERE room_id = :rid LIMIT 1", {"rid": room_id}, tx_id=tx_id)
    if not room or room["kind"] != "group":
        raise ApiError(403, "CHAT_ROOM_ACCESS", "このグループチャットにアクセスできません")
    return room


def _member_ids(room_id: str, tx_id: str | None = None) -> list[str]:
    rows = db.query(
        "SELECT user_id FROM chat_room_members WHERE room_id = :rid AND left_at IS NULL ORDER BY sort_order ASC",
        {"rid": room_id},
        tx_id=tx_id,
    )
    return [r["user_id"] for r in rows]


def _msg_json(row: dict[str, Any]) -> dict[str, Any]:
    deleted_at = row.get("deleted_at")
    deleted = deleted_at is not None
    return {
        "id": int(row["message_id"]),
        "roomId": row["room_id"],
        "senderId": row["sender_id"],
        "messageType": row.get("message_type") or "text",
        "body": "" if deleted else (row.get("body") or ""),
        "sentAt": row["sent_at"],
        "hasImage": False if deleted else bool(row.get("has_image")),
        "fileName": None if deleted else row.get("file_name"),
        "fileSize": 0 if deleted else int(row.get("file_size") or 0),
        "editedAt": row.get("edited_at"),
        "deletedAt": deleted_at,
    }


def _room_info(room_id: str, user_id: str) -> dict[str, Any]:
    _require_member(room_id, user_id)
    room = db.query_one("SELECT * FROM chat_rooms WHERE room_id = :rid LIMIT 1", {"rid": room_id})
    if not room:
        raise ApiError(403, "CHAT_ROOM_ACCESS", "このチャットルームにアクセスできません")
    members = _member_ids(room_id)
    icon = db.query_one("SELECT updated_at FROM chat_room_icons WHERE room_id = :rid LIMIT 1", {"rid": room_id})
    return {
        "roomId": room_id,
        "kind": room["kind"],
        "memberIds": members,
        "name": room.get("name") or "",
        "createdBy": room.get("created_by"),
        "iconUpdatedAt": icon["updated_at"] if icon else None,
    }


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if not path.startswith("/chat"):
        return None
    assert caller is not None
    uid = caller["user_id"]

    if path == "/chat/presence/heartbeat" and method == "POST":
        db.execute(
            """
            INSERT INTO chat_user_presence (user_id, last_seen_at)
            VALUES (:uid, NOW())
            ON CONFLICT (user_id) DO UPDATE SET last_seen_at = EXCLUDED.last_seen_at
            """,
            {"uid": uid},
        )
        return 200, {"ok": True}

    if path == "/chat/presence/offline" and method == "POST":
        db.execute("DELETE FROM chat_user_presence WHERE user_id = :uid", {"uid": uid})
        return 200, {"ok": True}

    if path == "/chat/presence" and method == "GET":
        rows = db.query(
            """
            SELECT user_id FROM chat_user_presence
            WHERE last_seen_at >= NOW() - INTERVAL '90 seconds'
              AND user_id <> :uid
            """,
            {"uid": uid},
        )
        return 200, {"userIds": [row["user_id"] for row in rows]}

    if path == "/chat/unread-total" and method == "GET":
        row = db.query_one(
            """
            SELECT COUNT(*) AS cnt FROM chat_messages c
            JOIN chat_room_members m
              ON m.room_id = c.room_id AND m.user_id = :uid AND m.left_at IS NULL
            WHERE c.sender_id <> :uid AND c.message_id > m.last_read_message_id
              AND c.deleted_at IS NULL
            """,
            {"uid": uid},
        )
        return 200, {"count": int((row or {}).get("cnt") or 0)}

    if path == "/chat/rooms/direct" and method == "POST":
        partner_id = str(body.get("partnerId") or "").strip()
        if not partner_id or partner_id == uid:
            raise ApiError(400, "CHAT_WITH_SELF", "自分自身とはチャットできません")
        room_id = _direct_room_id(uid, partner_id)
        now_ts = auth_jwt.now_iso()
        with db.transaction() as tx:
            for target_id in (uid, partner_id):
                if not db.query_one("SELECT user_id FROM users WHERE user_id = :id LIMIT 1", {"id": target_id}, tx_id=tx):
                    raise ApiError(404, "CHAT_USER_NOT_FOUND", "ユーザーが見つかりません")
            db.execute(
                """
                INSERT INTO chat_rooms (room_id, kind, dm_key, created_at)
                VALUES (:rid, 'direct', :rid, CAST(:now AS TIMESTAMPTZ))
                ON CONFLICT (room_id) DO NOTHING
                """,
                {"rid": room_id, "now": now_ts},
                tx_id=tx,
            )
            for target_id in (uid, partner_id):
                db.execute(
                    """
                    INSERT INTO chat_room_members (room_id, user_id, role, joined_at, last_read_message_id)
                    VALUES (:rid, :uid, 'member', CAST(:now AS TIMESTAMPTZ), 0)
                    ON CONFLICT (room_id, user_id) DO NOTHING
                    """,
                    {"rid": room_id, "uid": target_id, "now": now_ts},
                    tx_id=tx,
                )
        return 200, {"roomId": room_id}

    if path == "/chat/rooms/group" and method == "POST":
        name = str(body.get("name") or "").strip()
        if not name or len(name) > 60:
            raise ApiError(400, "INVALID_CHAT_INPUT", "グループ名は1〜60文字で入力してください")
        raw_members = [str(m).strip() for m in (body.get("memberIds") or []) if str(m).strip()]
        members: list[str] = [uid]
        for m in raw_members:
            if m not in members:
                members.append(m)
        if len(members) < 3:
            raise ApiError(400, "INVALID_CHAT_INPUT", "グループチャットは3人以上で作成してください")
        if len(members) > MAX_CHAT_GROUP_MEMBERS:
            raise ApiError(400, "INVALID_CHAT_INPUT", f"グループの人数は{MAX_CHAT_GROUP_MEMBERS}人までです")

        room_id = f"grp:{uuid.uuid4().hex[:16]}"
        now_ts = auth_jwt.now_iso()
        with db.transaction() as tx:
            for mid in members:
                if not db.query_one("SELECT user_id FROM users WHERE user_id = :id LIMIT 1", {"id": mid}, tx_id=tx):
                    raise ApiError(404, "CHAT_USER_NOT_FOUND", "ユーザーが見つかりません")
            db.execute(
                """
                INSERT INTO chat_rooms (room_id, kind, name, created_by, created_at)
                VALUES (:rid, 'group', :name, :cb, CAST(:now AS TIMESTAMPTZ))
                """,
                {"rid": room_id, "name": name, "cb": uid, "now": now_ts},
                tx_id=tx,
            )
            for mid in members:
                db.execute(
                    """
                    INSERT INTO chat_room_members (room_id, user_id, role, joined_at, last_read_message_id)
                    VALUES (:rid, :uid, :role, CAST(:now AS TIMESTAMPTZ), 0)
                    """,
                    {"rid": room_id, "uid": mid, "role": "admin" if mid == uid else "member", "now": now_ts},
                    tx_id=tx,
                )
        return 201, {"roomId": room_id}

    if path == "/chat/rooms" and method == "GET":
        rows = db.query(
            """
            SELECT r.room_id AS room_id,
                   r.kind AS kind,
                   r.name AS name,
                   m.hidden_before_message_id AS hidden_before,
                   (SELECT updated_at FROM chat_room_icons WHERE room_id = r.room_id) AS icon_at,
                   (SELECT MAX(message_id) FROM chat_messages WHERE room_id = r.room_id) AS last_id,
                   (SELECT COUNT(*) FROM chat_messages c
                     WHERE c.room_id = r.room_id
                       AND c.message_id > m.last_read_message_id
                       AND c.sender_id <> m.user_id
                       AND c.deleted_at IS NULL) AS unread
            FROM chat_room_members m
            JOIN chat_rooms r ON r.room_id = m.room_id
            WHERE m.user_id = :uid AND m.left_at IS NULL
            ORDER BY last_id DESC NULLS LAST
            """,
            {"uid": uid},
        )
        # 一覧から消した会話は、それより新しいメッセージが届くまで出さない
        with_msgs = [
            r
            for r in rows
            if r.get("last_id") is not None
            and int(r["last_id"]) > int(r.get("hidden_before") or 0)
        ]
        if not with_msgs:
            return 200, {"rooms": []}

        last_ids = [int(r["last_id"]) for r in with_msgs]
        id_ph = ", ".join(f":mid_{i}" for i in range(len(last_ids)))
        id_params = {f"mid_{i}": mid for i, mid in enumerate(last_ids)}
        last_rows = db.query(f"SELECT * FROM chat_messages WHERE message_id IN ({id_ph})", id_params)
        last_by_id = {int(r["message_id"]): _msg_json(r) for r in last_rows}

        room_ids = [r["room_id"] for r in with_msgs]
        rid_ph = ", ".join(f":rid_{i}" for i in range(len(room_ids)))
        rid_params = {f"rid_{i}": rid for i, rid in enumerate(room_ids)}
        mem_rows = db.query(
            f"SELECT room_id, user_id FROM chat_room_members WHERE room_id IN ({rid_ph}) AND left_at IS NULL ORDER BY sort_order ASC",
            rid_params,
        )
        members_by_room: dict[str, list[str]] = {}
        for r in mem_rows:
            members_by_room.setdefault(r["room_id"], []).append(r["user_id"])

        summaries: list[dict[str, Any]] = []
        for r in with_msgs:
            rid = r["room_id"]
            members = members_by_room.get(rid, [])
            is_group = r["kind"] == "group"
            partner = "" if is_group else next((m for m in members if m != uid), "")
            summaries.append({
                "roomId": rid,
                "partnerId": partner,
                "lastMessage": last_by_id[int(r["last_id"])],
                "unreadCount": int(r["unread"]),
                "kind": r["kind"],
                "name": r.get("name") or "",
                "memberIds": members,
                "iconUpdatedAt": r.get("icon_at"),
            })
        return 200, {"rooms": summaries}

    # Message-level endpoints: /chat/messages/{id}[/image|/file]
    if path.startswith("/chat/messages/"):
        parts = path.strip("/").split("/")
        msg_id = parse_path_int(parts[2], "messageId")

        if len(parts) == 3 and method == "DELETE":
            s3_keys_to_delete: list[str] = []
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                row = db.query_one(
                    """
                    SELECT * FROM chat_messages
                    WHERE message_id = :mid AND sender_id = :uid
                    LIMIT 1
                    FOR UPDATE
                    """,
                    {"mid": msg_id, "uid": uid},
                    tx_id=tx,
                )
                if not row or row.get("deleted_at") is not None:
                    raise ApiError(
                        403,
                        "CHAT_WITHDRAW_NOT_ALLOWED",
                        "このメッセージは送信を取り消せません",
                    )
                _require_member(row["room_id"], uid, tx_id=tx)
                attachments = db.query(
                    """
                    SELECT s3_key, thumbnail_s3_key
                    FROM chat_attachments
                    WHERE message_id = :mid
                    """,
                    {"mid": msg_id},
                    tx_id=tx,
                )
                for attachment in attachments:
                    for key in (
                        attachment.get("s3_key"),
                        attachment.get("thumbnail_s3_key"),
                    ):
                        if key:
                            s3_keys_to_delete.append(key)
                db.execute(
                    """
                    UPDATE chat_messages
                    SET body = NULL, has_image = FALSE, file_name = NULL,
                        file_size = 0, deleted_at = CAST(:now AS TIMESTAMPTZ)
                    WHERE message_id = :mid
                    """,
                    {"now": now_ts, "mid": msg_id},
                    tx_id=tx,
                )
                db.execute(
                    "DELETE FROM chat_attachments WHERE message_id = :mid",
                    {"mid": msg_id},
                    tx_id=tx,
                )
                updated = db.query_one(
                    "SELECT * FROM chat_messages WHERE message_id = :mid LIMIT 1",
                    {"mid": msg_id},
                    tx_id=tx,
                )
            for key in s3_keys_to_delete:
                s3_media.delete_object(key)
            return 200, {"message": _msg_json(updated)}  # type: ignore[arg-type]

        if len(parts) == 3 and method == "PATCH":
            new_body = str(body.get("body") or "").strip()
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                row = db.query_one(
                    """
                    SELECT * FROM chat_messages
                    WHERE message_id = :mid AND sender_id = :uid
                      AND deleted_at IS NULL
                    LIMIT 1
                    FOR UPDATE
                    """,
                    {"mid": msg_id, "uid": uid},
                    tx_id=tx,
                )
                if not row:
                    raise ApiError(403, "CHAT_EDIT_NOT_ALLOWED", "このメッセージは編集できません")
                has_attachment = bool(row.get("has_image")) or bool(row.get("file_name"))
                if not new_body and not has_attachment:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "メッセージを入力してください")
                if len(new_body) > 2000:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "メッセージは2000文字以内で入力してください")
                if new_body == (row.get("body") or ""):
                    return 200, {"message": _msg_json(row)}
                db.execute(
                    """
                    UPDATE chat_messages SET body = :body,
                        edited_at = CAST(:now AS TIMESTAMPTZ)
                    WHERE message_id = :mid AND deleted_at IS NULL
                    """,
                    {"body": new_body, "now": now_ts, "mid": msg_id},
                    tx_id=tx,
                )
                updated = db.query_one("SELECT * FROM chat_messages WHERE message_id = :mid LIMIT 1", {"mid": msg_id}, tx_id=tx)
            return 200, {"message": _msg_json(updated)}  # type: ignore[arg-type]

        if len(parts) == 4 and parts[3] in ("image", "file") and method == "GET":
            owner = db.query_one("SELECT room_id, file_name FROM chat_messages WHERE message_id = :mid LIMIT 1", {"mid": msg_id})
            if not owner:
                raise ApiError(403, "CHAT_ROOM_ACCESS", "メッセージが見つかりません")
            _require_member(owner["room_id"], uid)
            if parts[3] == "image":
                att = db.query_one(
                    "SELECT mime, s3_key FROM chat_attachments WHERE message_id = :mid AND mime LIKE 'image/%' LIMIT 1",
                    {"mid": msg_id},
                )
                if not att:
                    return 200, {"image": None}
                return 200, {"image": {"mime": att["mime"], "downloadUrl": s3_media.presign_get(att["s3_key"])}}
            else:
                if not owner.get("file_name"):
                    return 200, {"file": None}
                att = db.query_one(
                    "SELECT file_name, s3_key FROM chat_attachments WHERE message_id = :mid AND mime NOT LIKE 'image/%' LIMIT 1",
                    {"mid": msg_id},
                )
                if not att:
                    return 200, {"file": None}
                return 200, {"file": {"name": owner["file_name"], "downloadUrl": s3_media.presign_get(att["s3_key"])}}

    # Room-level endpoints: /chat/rooms/{roomId}/...
    if path.startswith("/chat/rooms/"):
        parts = path.strip("/").split("/")
        room_id = parts[2]

        if len(parts) == 3 and method == "GET":
            return 200, {"room": _room_info(room_id, uid)}

        if len(parts) == 3 and method == "PATCH":
            name = str(body.get("name") or "").strip()
            if not name or len(name) > 60:
                raise ApiError(400, "INVALID_CHAT_INPUT", "グループ名は1〜60文字で入力してください")
            with db.transaction() as tx:
                _require_group_member(room_id, uid, tx_id=tx)
                db.execute("UPDATE chat_rooms SET name = :name WHERE room_id = :rid", {"name": name, "rid": room_id}, tx_id=tx)
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "sync" and method == "GET":
            info = _room_info(room_id, uid)
            after_id = int(query["afterId"]) if query.get("afterId") else None
            edited_after = query.get("editedAfter")
            limit = min(max(int(query.get("limit") or 200), 1), 500)
            if after_id is not None:
                msg_rows = db.query(
                    "SELECT * FROM chat_messages WHERE room_id = :rid AND message_id > :aid ORDER BY message_id ASC LIMIT :lim",
                    {"rid": room_id, "aid": after_id, "lim": limit},
                )
            else:
                msg_rows = list(
                    reversed(
                        db.query(
                            "SELECT * FROM chat_messages WHERE room_id = :rid ORDER BY message_id DESC LIMIT :lim",
                            {"rid": room_id, "lim": limit},
                        )
                    )
                )
            edited_rows = []
            if edited_after:
                edited_rows = db.query(
                    """
                    SELECT * FROM chat_messages
                    WHERE room_id = :rid
                      AND (edited_at > CAST(:ea AS TIMESTAMPTZ)
                           OR deleted_at > CAST(:ea AS TIMESTAMPTZ))
                    ORDER BY message_id ASC
                    """,
                    {"rid": room_id, "ea": edited_after},
                )
            return 200, {
                "room": info,
                "messages": [_msg_json(r) for r in msg_rows],
                "editedMessages": [_msg_json(r) for r in edited_rows],
            }

        if len(parts) == 4 and parts[3] == "messages":
            if method == "GET":
                _require_member(room_id, uid)
                limit = min(max(int(query.get("limit") or 200), 1), 500)
                if query.get("editedAfter"):
                    rows = db.query(
                        """
                        SELECT * FROM chat_messages
                        WHERE room_id = :rid
                          AND (edited_at > CAST(:ea AS TIMESTAMPTZ)
                               OR deleted_at > CAST(:ea AS TIMESTAMPTZ))
                        ORDER BY message_id ASC
                        """,
                        {"rid": room_id, "ea": query["editedAfter"]},
                    )
                    return 200, {"messages": [_msg_json(r) for r in rows]}
                if query.get("afterId"):
                    rows = db.query(
                        "SELECT * FROM chat_messages WHERE room_id = :rid AND message_id > :aid ORDER BY message_id ASC LIMIT :lim",
                        {"rid": room_id, "aid": int(query["afterId"]), "lim": limit},
                    )
                    return 200, {"messages": [_msg_json(r) for r in rows]}
                rows = list(
                    reversed(
                        db.query(
                            "SELECT * FROM chat_messages WHERE room_id = :rid ORDER BY message_id DESC LIMIT :lim",
                            {"rid": room_id, "lim": limit},
                        )
                    )
                )
                return 200, {"messages": [_msg_json(r) for r in rows]}

            if method == "POST":
                _require_member(room_id, uid)
                text = str(body.get("body") or "").strip()
                image_meta = body.get("image")  # {"s3Key", "mime", "size"}
                file_meta = body.get("file")    # {"s3Key", "name", "size"}
                if image_meta and file_meta:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "画像とファイルは同時に送れません")
                if not text and not image_meta and not file_meta:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "メッセージを入力してください")
                if len(text) > 2000:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "メッセージは2000文字以内で入力してください")

                att_key: str | None = None
                att_mime: str | None = None
                att_name: str | None = None
                att_size = 0
                if image_meta:
                    att_mime = str(image_meta.get("mime") or "")
                    if att_mime not in ALLOWED_IMAGE_MIMES:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "対応していない画像形式です")
                    att_key = s3_media.validate_s3_key(str(image_meta.get("s3Key") or ""), f"chat/{room_id}/")
                    head = s3_media.head_object(att_key)
                    if not head:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "アップロードされた画像が見つかりません")
                    att_size = int(head["ContentLength"])
                    if att_size <= 0 or att_size > MAX_IMAGE_BYTES:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "画像サイズが上限を超えています")
                    att_name = f"image.{_image_ext(att_mime)}"
                elif file_meta:
                    att_name = str(file_meta.get("name") or "").strip()
                    if not att_name:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "ファイル名を入力してください")
                    att_key = s3_media.validate_s3_key(str(file_meta.get("s3Key") or ""), f"chat/{room_id}/")
                    head = s3_media.head_object(att_key)
                    if not head:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "アップロードされたファイルが見つかりません")
                    att_size = int(head["ContentLength"])
                    if att_size <= 0 or att_size > MAX_CHAT_FILE_BYTES:
                        raise ApiError(400, "INVALID_CHAT_INPUT", "ファイルサイズが上限を超えています")
                    att_mime = "application/octet-stream"

                now_ts = auth_jwt.now_iso()
                with db.transaction() as tx:
                    _require_member(room_id, uid, tx_id=tx)
                    inserted = db.query_one(
                        """
                        INSERT INTO chat_messages (
                          room_id, sender_id, message_type, body, sent_at, has_image, file_name, file_size
                        ) VALUES (
                          :rid, :sid, :mtype, :body, CAST(:now AS TIMESTAMPTZ), :has_img, :fname, :fsize
                        )
                        RETURNING *
                        """,
                        {
                            "rid": room_id,
                            "sid": uid,
                            "mtype": "file" if (image_meta or file_meta) else "text",
                            "body": text if text else None,
                            "now": now_ts,
                            "has_img": bool(image_meta),
                            "fname": att_name if file_meta else None,
                            "fsize": att_size if file_meta else 0,
                        },
                        tx_id=tx,
                    )
                    assert inserted is not None
                    msg_id = int(inserted["message_id"])
                    if att_key and att_mime and att_name:
                        db.execute(
                            """
                            INSERT INTO chat_attachments (message_id, file_name, mime, size, s3_key, created_at)
                            VALUES (:mid, :fname, :mime, :size, :s3key, CAST(:now AS TIMESTAMPTZ))
                            """,
                            {
                                "mid": msg_id,
                                "fname": att_name,
                                "mime": att_mime,
                                "size": att_size,
                                "s3key": att_key,
                                "now": now_ts,
                            },
                            tx_id=tx,
                        )
                    db.execute(
                        "UPDATE chat_rooms SET last_message_id = :mid, last_message_at = CAST(:now AS TIMESTAMPTZ) WHERE room_id = :rid",
                        {"mid": msg_id, "now": now_ts, "rid": room_id},
                        tx_id=tx,
                    )
                    db.execute(
                        "UPDATE chat_room_members SET last_read_message_id = :mid WHERE room_id = :rid AND user_id = :uid",
                        {"mid": msg_id, "rid": room_id, "uid": uid},
                        tx_id=tx,
                    )
                return 201, {"message": _msg_json(inserted)}

        if len(parts) == 5 and parts[3] == "attachments" and parts[4] == "presign" and method == "POST":
            _require_member(room_id, uid)
            kind = str(body.get("kind") or "file")
            mime = str(body.get("mime") or "application/octet-stream")
            size = int(body.get("size") or 0)
            if kind == "image":
                if mime not in ALLOWED_IMAGE_MIMES:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "対応していない画像形式です")
                if size <= 0 or size > MAX_IMAGE_BYTES:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "画像サイズが上限を超えています")
                key = f"chat/{room_id}/img-{uuid.uuid4().hex}.{_image_ext(mime)}"
            else:
                if size <= 0 or size > MAX_CHAT_FILE_BYTES:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "ファイルサイズが上限を超えています")
                key = f"chat/{room_id}/file-{uuid.uuid4().hex}"
                mime = "application/octet-stream"
            return 200, {"uploadUrl": s3_media.presign_put(key, mime), "s3Key": key}

        if len(parts) == 4 and parts[3] == "read" and method == "POST":
            _require_member(room_id, uid)
            db.execute(
                """
                UPDATE chat_room_members
                SET last_read_message_id = (SELECT COALESCE(MAX(message_id), 0) FROM chat_messages WHERE room_id = :rid)
                WHERE room_id = :rid AND user_id = :uid
                  AND last_read_message_id < (SELECT COALESCE(MAX(message_id), 0) FROM chat_messages WHERE room_id = :rid)
                """,
                {"rid": room_id, "uid": uid},
            )
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "reads" and method == "GET":
            _require_member(room_id, uid)
            rows = db.query(
                """
                SELECT user_id, last_read_message_id
                FROM chat_room_members
                WHERE room_id = :rid AND left_at IS NULL
                ORDER BY sort_order ASC, joined_at ASC, user_id ASC
                """,
                {"rid": room_id},
            )
            return 200, {
                "reads": {
                    str(r["user_id"]): int(r.get("last_read_message_id") or 0)
                    for r in rows
                }
            }

        if len(parts) == 4 and parts[3] == "hide" and method == "POST":
            with db.transaction() as tx:
                _require_member(room_id, uid, tx_id=tx)
                latest_row = db.query_one(
                    "SELECT COALESCE(MAX(message_id), 0) AS latest FROM chat_messages WHERE room_id = :rid",
                    {"rid": room_id},
                    tx_id=tx,
                )
                latest = int((latest_row or {}).get("latest") or 0)
                db.execute(
                    """
                    UPDATE chat_room_members
                    SET hidden_before_message_id = GREATEST(hidden_before_message_id, :latest),
                        last_read_message_id = GREATEST(last_read_message_id, :latest)
                    WHERE room_id = :rid AND user_id = :uid AND left_at IS NULL
                    """,
                    {"latest": latest, "rid": room_id, "uid": uid},
                    tx_id=tx,
                )
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "members" and method == "POST":
            new_ids = [str(m).strip() for m in (body.get("memberIds") or []) if str(m).strip()]
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                _require_group_member(room_id, uid, tx_id=tx)
                existing = set(_member_ids(room_id, tx_id=tx))
                added = [m for m in dict.fromkeys(new_ids) if m not in existing]
                if not added:
                    return 200, {"ok": True}
                if len(existing) + len(added) > MAX_CHAT_GROUP_MEMBERS:
                    raise ApiError(400, "INVALID_CHAT_INPUT", f"グループの人数は{MAX_CHAT_GROUP_MEMBERS}人までです")
                for mid in added:
                    if not db.query_one("SELECT user_id FROM users WHERE user_id = :id LIMIT 1", {"id": mid}, tx_id=tx):
                        raise ApiError(404, "CHAT_USER_NOT_FOUND", "ユーザーが見つかりません")
                latest_row = db.query_one(
                    "SELECT COALESCE(MAX(message_id), 0) AS latest FROM chat_messages WHERE room_id = :rid",
                    {"rid": room_id},
                    tx_id=tx,
                )
                latest = int((latest_row or {}).get("latest") or 0)
                for mid in added:
                    db.execute(
                        """
                        INSERT INTO chat_room_members (
                          room_id, user_id, role, joined_at, left_at, last_read_message_id, hidden_before_message_id
                        )
                        VALUES (:rid, :uid, 'member', CAST(:now AS TIMESTAMPTZ), NULL, :latest, 0)
                        ON CONFLICT (room_id, user_id) DO UPDATE SET
                          role = 'member',
                          joined_at = EXCLUDED.joined_at,
                          left_at = NULL,
                          last_read_message_id = EXCLUDED.last_read_message_id,
                          hidden_before_message_id = 0,
                          sort_order = DEFAULT
                        """,
                        {"rid": room_id, "uid": mid, "now": now_ts, "latest": latest},
                        tx_id=tx,
                    )
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "leave" and method == "POST":
            now_ts = auth_jwt.now_iso()
            s3_keys_to_delete: list[str] = []
            with db.transaction() as tx:
                room = _require_group_member(room_id, uid, tx_id=tx)
                db.execute(
                    """
                    UPDATE chat_room_members
                    SET left_at = CAST(:now AS TIMESTAMPTZ), role = 'member'
                    WHERE room_id = :rid AND user_id = :uid AND left_at IS NULL
                    """,
                    {"now": now_ts, "rid": room_id, "uid": uid},
                    tx_id=tx,
                )
                remaining = _member_ids(room_id, tx_id=tx)
                if not remaining:
                    icon_row = db.query_one(
                        "SELECT s3_key FROM chat_room_icons WHERE room_id = :rid LIMIT 1",
                        {"rid": room_id},
                        tx_id=tx,
                    )
                    if icon_row and icon_row.get("s3_key"):
                        s3_keys_to_delete.append(icon_row["s3_key"])
                    att_rows = db.query(
                        """
                        SELECT a.s3_key FROM chat_attachments a
                        JOIN chat_messages m ON m.message_id = a.message_id
                        WHERE m.room_id = :rid
                        """,
                        {"rid": room_id},
                        tx_id=tx,
                    )
                    for row in att_rows:
                        if row.get("s3_key"):
                            s3_keys_to_delete.append(row["s3_key"])
                    db.execute("DELETE FROM chat_rooms WHERE room_id = :rid", {"rid": room_id}, tx_id=tx)
                elif room.get("created_by") == uid:
                    new_owner = remaining[0]
                    db.execute(
                        "UPDATE chat_rooms SET created_by = :owner WHERE room_id = :rid",
                        {"owner": new_owner, "rid": room_id},
                        tx_id=tx,
                    )
                    db.execute(
                        "UPDATE chat_room_members SET role = 'admin' WHERE room_id = :rid AND user_id = :owner",
                        {"owner": new_owner, "rid": room_id},
                        tx_id=tx,
                    )
            for key in s3_keys_to_delete:
                s3_media.delete_object(key)
            return 200, {"ok": True}

        if len(parts) == 5 and parts[3] == "members" and method == "DELETE":
            target_mid = parts[4]
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                room = _require_group_member(room_id, uid, tx_id=tx)
                creator = room.get("created_by")
                if creator != uid:
                    raise ApiError(403, "CHAT_GROUP_PERMISSION", "メンバーを外せるのはグループ作成者のみです")
                if target_mid == creator:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "グループを作成した人は外せません")
                ids = _member_ids(room_id, tx_id=tx)
                if target_mid not in ids:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "このユーザーはグループのメンバーではありません")
                if len(ids) - 1 < MIN_CHAT_GROUP_MEMBERS_AFTER_REMOVAL:
                    raise ApiError(400, "INVALID_CHAT_INPUT", f"グループには{MIN_CHAT_GROUP_MEMBERS_AFTER_REMOVAL}人以上が必要です")
                db.execute(
                    """
                    UPDATE chat_room_members
                    SET left_at = CAST(:now AS TIMESTAMPTZ)
                    WHERE room_id = :rid AND user_id = :mid AND left_at IS NULL
                    """,
                    {"now": now_ts, "rid": room_id, "mid": target_mid},
                    tx_id=tx,
                )
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "icon":
            if method == "GET":
                _require_group_member(room_id, uid)
                row = db.query_one("SELECT s3_key FROM chat_room_icons WHERE room_id = :rid LIMIT 1", {"rid": room_id})
                return 200, {"downloadUrl": s3_media.presign_get(row["s3_key"]) if row else None}

            if method == "PUT":
                _require_group_member(room_id, uid)
                key = s3_media.validate_s3_key(str(body.get("s3Key") or ""), f"icons/rooms/{room_id}")
                meta = s3_media.head_object(key)
                if not meta or int(meta.get("ContentLength", 0)) <= 0 or int(meta["ContentLength"]) > MAX_IMAGE_BYTES:
                    raise ApiError(400, "INVALID_CHAT_INPUT", "アップロードされた画像が不正です")
                db.execute(
                    """
                    INSERT INTO chat_room_icons (room_id, s3_key, updated_at)
                    VALUES (:rid, :key, CAST(:now AS TIMESTAMPTZ))
                    ON CONFLICT (room_id) DO UPDATE SET s3_key = EXCLUDED.s3_key, updated_at = EXCLUDED.updated_at
                    """,
                    {"rid": room_id, "key": key, "now": auth_jwt.now_iso()},
                )
                return 200, {"ok": True}

            if method == "DELETE":
                _require_group_member(room_id, uid)
                row = db.query_one("SELECT s3_key FROM chat_room_icons WHERE room_id = :rid LIMIT 1", {"rid": room_id})
                db.execute("DELETE FROM chat_room_icons WHERE room_id = :rid", {"rid": room_id})
                if row:
                    s3_media.delete_object(row["s3_key"])
                return 200, {"ok": True}

        if len(parts) == 5 and parts[3] == "icon" and parts[4] == "presign" and method == "POST":
            _require_group_member(room_id, uid)
            size = int(body.get("size") or 0)
            if size <= 0 or size > MAX_IMAGE_BYTES:
                raise ApiError(400, "INVALID_CHAT_INPUT", "画像サイズが不正です")
            key = f"icons/rooms/{room_id}.png"
            return 200, {"uploadUrl": s3_media.presign_put(key, "image/png"), "s3Key": key}

    return None
