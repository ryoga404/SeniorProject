"""ClassRoom routes (ClassRoomRepository — posts, replies, reactions, reads, members, files)."""

from __future__ import annotations

import uuid
from typing import Any

import auth_jwt
import db
import s3_media
from errors import ApiError
from routes.common import (
    ALLOWED_IMAGE_MIMES,
    CLASS_REACTION_EMOJIS,
    MAX_CLASS_FILE_BYTES,
    MAX_IMAGE_BYTES,
    MAX_POST_IMAGES,
    can_manage_classroom_content,
    decode_extra_grades,
    decode_post_tags,
    display_name_from_row,
    encode_post_tags,
    is_admin,
    is_staff,
    is_student,
    parse_path_int,
)


def _group_reactions(pairs: list[tuple[str, str]]) -> dict[str, list[str]]:
    grouped: dict[str, list[str]] = {}
    for emoji, user_id in pairs:
        grouped.setdefault(emoji, []).append(user_id)
    return {e: grouped[e] for e in CLASS_REACTION_EMOJIS if e in grouped}


def _visible_clause(role: str) -> str:
    if is_admin(role):
        return "TRUE"
    return (
        "(NOT EXISTS (SELECT 1 FROM class_post_recipients vr WHERE vr.post_id = p.post_id) "
        "OR p.author_id = :viewer_id "
        "OR EXISTS (SELECT 1 FROM class_post_recipients vr2 WHERE vr2.post_id = p.post_id AND vr2.user_id = :viewer_id))"
    )


def _require_class(class_id: str, tx_id: str | None = None) -> None:
    if not db.query_one("SELECT class_id FROM classes WHERE class_id = :cid LIMIT 1", {"cid": class_id}, tx_id=tx_id):
        raise ApiError(404, "CLASSROOM_CLASS_NOT_FOUND", f"クラス「{class_id}」が見つかりません", {"classId": class_id})


def _require_student_members(class_id: str, recipient_ids: list[str], tx_id: str | None = None) -> None:
    for uid in recipient_ids:
        row = db.query_one(
            """
            SELECT 1 FROM class_members cm
            JOIN users u ON u.user_id = cm.user_id
            WHERE cm.class_id = :cid AND cm.user_id = :uid AND u.role = 'student'
            LIMIT 1
            """,
            {"cid": class_id, "uid": uid},
            tx_id=tx_id,
        )
        if not row:
            raise ApiError(400, "INVALID_POST_RECIPIENT", "限定公開の対象はクラス所属の学生のみ指定できます")


def _load_posts(filter_sql: str, params: dict[str, Any]) -> list[dict[str, Any]]:
    post_rows = db.query(
        f"SELECT p.* FROM class_posts p WHERE {filter_sql} ORDER BY p.created_at DESC, p.post_id DESC",
        params,
    )
    if not post_rows:
        return []

    reply_rows = db.query(
        f"""
        SELECT r.* FROM class_post_replies r
        JOIN class_posts p ON p.post_id = r.post_id
        WHERE {filter_sql}
        ORDER BY r.created_at ASC, r.reply_id ASC
        """,
        params,
    )
    image_rows = db.query(
        f"""
        SELECT i.image_id, i.post_id FROM class_post_images i
        JOIN class_posts p ON p.post_id = i.post_id
        WHERE {filter_sql}
        ORDER BY i.sort_order ASC, i.image_id ASC
        """,
        params,
    )
    post_react_rows = db.query(
        f"""
        SELECT x.post_id, x.emoji, x.user_id FROM class_post_reactions x
        JOIN class_posts p ON p.post_id = x.post_id
        WHERE {filter_sql}
        ORDER BY x.created_at ASC
        """,
        params,
    )
    reply_react_rows = db.query(
        f"""
        SELECT x.reply_id, x.emoji, x.user_id FROM class_reply_reactions x
        JOIN class_post_replies r ON r.reply_id = x.reply_id
        JOIN class_posts p ON p.post_id = r.post_id
        WHERE {filter_sql}
        ORDER BY x.created_at ASC
        """,
        params,
    )
    recipient_rows = db.query(
        f"""
        SELECT x.post_id, x.user_id FROM class_post_recipients x
        JOIN class_posts p ON p.post_id = x.post_id
        WHERE {filter_sql}
        ORDER BY x.sort_order ASC
        """,
        params,
    )

    recipients_by_post: dict[int, list[str]] = {}
    for r in recipient_rows:
        recipients_by_post.setdefault(int(r["post_id"]), []).append(r["user_id"])

    images_by_post: dict[int, list[int]] = {}
    for r in image_rows:
        images_by_post.setdefault(int(r["post_id"]), []).append(int(r["image_id"]))

    post_reacts: dict[int, list[tuple[str, str]]] = {}
    for r in post_react_rows:
        post_reacts.setdefault(int(r["post_id"]), []).append((r["emoji"], r["user_id"]))

    reply_reacts: dict[int, list[tuple[str, str]]] = {}
    for r in reply_react_rows:
        reply_reacts.setdefault(int(r["reply_id"]), []).append((r["emoji"], r["user_id"]))

    replies_by_post: dict[int, list[dict[str, Any]]] = {}
    for r in reply_rows:
        rid = int(r["reply_id"])
        pid = int(r["post_id"])
        replies_by_post.setdefault(pid, []).append({
            "id": rid,
            "postId": pid,
            "authorId": r["author_id"],
            "authorRole": r["author_role"],
            "author": r["author"],
            "body": r["body"],
            "createdAt": r["created_at"],
            "parentReplyId": int(r["parent_reply_id"]) if r.get("parent_reply_id") is not None else None,
            "reactions": _group_reactions(reply_reacts.get(rid, [])),
        })

    out: list[dict[str, Any]] = []
    for r in post_rows:
        pid = int(r["post_id"])
        out.append({
            "id": pid,
            "classId": r["class_id"],
            "authorId": r["author_id"],
            "authorRole": r["author_role"],
            "author": r["author"],
            "title": r.get("title") or "",
            "body": r["body"],
            "createdAt": r["created_at"],
            "editedAt": r.get("edited_at"),
            "tags": decode_post_tags(r.get("tags")),
            "imageIds": images_by_post.get(pid, []),
            "reactions": _group_reactions(post_reacts.get(pid, [])),
            "replies": replies_by_post.get(pid, []),
            "recipientIds": recipients_by_post.get(pid, []),
        })
    return out


def _post_digest_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "className": row["class_name"],
        "post": {
            "id": int(row["post_id"]),
            "classId": row["class_id"],
            "authorId": row["author_id"],
            "authorRole": row["author_role"],
            "author": row["author"],
            "title": row.get("title") or "",
            "body": row["body"],
            "createdAt": row["created_at"],
            "editedAt": row.get("edited_at"),
            "tags": decode_post_tags(row.get("tags")),
            "imageIds": [],
            "reactions": {},
            "replies": [],
            "recipientIds": [],
        },
    }


def _file_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": int(row["file_id"]),
        "classId": row["class_id"],
        "uploaderId": row["uploader_id"],
        "uploaderRole": row["uploader_role"],
        "name": row["name"],
        "size": int(row["size"]),
        "uploader": row["uploader"],
        "uploadedAt": row["uploaded_at"],
    }


def _class_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": row["class_id"],
        "year": int(row["school_year"]),
        "courseId": row["course_id"],
        "grade": int(row["grade"]),
        "name": row["name"],
        "createdBy": row.get("created_by"),
        "extraGrades": decode_extra_grades(row.get("extra_grades")),
    }


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if not path.startswith("/classroom"):
        return None
    assert caller is not None
    uid = caller["user_id"]
    role = caller["role"]

    # Accessible classes
    if path == "/classroom/accessible-classes" and method == "GET":
        clauses = ["(c.created_by = :uid OR cm.user_id = :uid)"]
        params: dict[str, Any] = {"uid": uid}
        if query.get("year"):
            clauses.append("c.school_year = :y")
            params["y"] = int(query["year"])
        if query.get("courseId"):
            clauses.append("c.course_id = :cid")
            params["cid"] = query["courseId"]
        if query.get("grade"):
            g = int(query["grade"])
            clauses.append("(c.grade = :g OR (',' || c.extra_grades || ',') LIKE :g_pat)")
            params["g"] = g
            params["g_pat"] = f"%,{g},%"
        rows = db.query(
            f"""
            SELECT DISTINCT c.*
            FROM classes c
            LEFT JOIN class_members cm ON cm.class_id = c.class_id
            WHERE {' AND '.join(clauses)}
            ORDER BY c.school_year DESC, c.grade ASC, c.course_id ASC, c.name ASC
            """,
            params,
        )
        return 200, {"classes": [_class_json(r) for r in rows]}

    # Digests (unread / tagged)
    if path in ("/classroom/posts/unread", "/classroom/posts/tagged") and method == "GET":
        limit = min(max(int(query.get("limit") or 20), 1), 200)
        vis = _visible_clause(role)
        params = {"uid": uid, "viewer_id": uid, "lim": limit}
        if path.endswith("/unread"):
            cond = (
                "p.author_id <> :uid AND NOT EXISTS "
                "(SELECT 1 FROM class_post_reads r WHERE r.post_id = p.post_id AND r.user_id = :uid)"
            )
        else:
            cond = "p.tags <> ''"
        rows = db.query(
            f"""
            SELECT p.*, c.name AS class_name FROM class_posts p
            JOIN classes c ON c.class_id = p.class_id
            WHERE (c.created_by = :uid OR EXISTS (SELECT 1 FROM class_members cm WHERE cm.class_id = p.class_id AND cm.user_id = :uid))
              AND ({cond}) AND ({vis})
            ORDER BY p.created_at DESC, p.post_id DESC
            LIMIT :lim
            """,
            params,
        )
        return 200, {"digests": [_post_digest_json(r) for r in rows]}

    # Reactions toggle
    if path == "/classroom/reactions/toggle" and method == "POST":
        target = str(body.get("target") or "")
        if target not in ("post", "reply"):
            raise ApiError(400, "INVALID_CLASSROOM_INPUT", "リアクション対象が不正です")
        target_id = parse_path_int(str(body.get("targetId") or ""), "targetId")
        emoji = str(body.get("emoji") or "")
        if emoji not in CLASS_REACTION_EMOJIS:
            raise ApiError(400, "INVALID_CLASSROOM_INPUT", "対応していないリアクション絵文字です")
        is_post = target == "post"
        t_table = "class_posts" if is_post else "class_post_replies"
        t_col = "post_id" if is_post else "reply_id"
        r_table = "class_post_reactions" if is_post else "class_reply_reactions"

        with db.transaction() as tx:
            if not db.query_one(f"SELECT {t_col} FROM {t_table} WHERE {t_col} = :tid LIMIT 1", {"tid": target_id}, tx_id=tx):
                code = "CLASS_POST_NOT_FOUND" if is_post else "CLASS_REPLY_NOT_FOUND"
                raise ApiError(404, code, "対象が見つかりません")
            removed = db.execute(
                f"DELETE FROM {r_table} WHERE {t_col} = :tid AND user_id = :uid AND emoji = :em",
                {"tid": target_id, "uid": uid, "em": emoji},
                tx_id=tx,
            )
            if removed > 0:
                return 200, {"added": False}
            db.execute(
                f"INSERT INTO {r_table} ({t_col}, user_id, emoji, created_at) VALUES (:tid, :uid, :em, CAST(:now AS TIMESTAMPTZ))",
                {"tid": target_id, "uid": uid, "em": emoji, "now": auth_jwt.now_iso()},
                tx_id=tx,
            )
            return 200, {"added": True}

    # Post images download
    if path.startswith("/classroom/post-images/") and method == "GET":
        parts = path.strip("/").split("/")
        if len(parts) != 3:
            return None
        image_id = parse_path_int(parts[2], "imageId")
        row = db.query_one("SELECT mime, s3_key FROM class_post_images WHERE image_id = :id LIMIT 1", {"id": image_id})
        if not row:
            return 200, {"image": None}
        return 200, {"image": {"mime": row["mime"], "downloadUrl": s3_media.presign_get(row["s3_key"])}}

    # Post-specific endpoints: /classroom/posts/{postId}[/replies|/read|/reads]
    if path.startswith("/classroom/posts/"):
        parts = path.strip("/").split("/")
        post_id = parse_path_int(parts[2], "postId")

        if len(parts) == 5 and parts[3] == "images" and parts[4] == "presign" and method == "POST":
            cur_row = db.query_one("SELECT class_id, author_id FROM class_posts WHERE post_id = :pid LIMIT 1", {"pid": post_id})
            if not cur_row:
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            if cur_row["author_id"] != uid:
                raise ApiError(403, "CLASSROOM_PERMISSION", "自分の投稿だけ編集できます")
            mime = str(body.get("mime") or "")
            size = int(body.get("size") or 0)
            if mime not in ALLOWED_IMAGE_MIMES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "対応していない画像形式です")
            if size <= 0 or size > MAX_IMAGE_BYTES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "画像サイズが上限を超えています")
            ext = {"image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"}[mime]
            key = f"classroom/{cur_row['class_id']}/posts/{uuid.uuid4().hex}.{ext}"
            return 200, {"uploadUrl": s3_media.presign_put(key, mime), "s3Key": key}

        if len(parts) == 3 and method == "PUT":
            cur_row = db.query_one("SELECT * FROM class_posts WHERE post_id = :pid LIMIT 1", {"pid": post_id})
            if not cur_row:
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            if cur_row["author_id"] != uid:
                raise ApiError(403, "CLASSROOM_PERMISSION", "自分の投稿だけ編集できます")

            title = str(body.get("title") or "").strip()
            content = str(body.get("body") or "").strip()
            remove_ids = [int(i) for i in (body.get("removeImageIds") or [])]
            add_images = body.get("addImages") or []  # [{"s3Key", "mime"}]
            tags = body.get("tags")
            recipient_ids = body.get("recipientIds")

            existing_imgs = db.query("SELECT image_id, s3_key FROM class_post_images WHERE post_id = :pid", {"pid": post_id})
            existing_map = {int(r["image_id"]): r["s3_key"] for r in existing_imgs}
            removing = [iid for iid in existing_map if iid in remove_ids]
            remaining = len(existing_map) - len(removing)
            if remaining + len(add_images) > MAX_POST_IMAGES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", f"画像は最大{MAX_POST_IMAGES}枚までです")
            if not content and (remaining + len(add_images) == 0):
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "本文または画像を入力してください")

            for img in add_images:
                if img.get("mime") not in ALLOWED_IMAGE_MIMES:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "対応していない画像形式です")
                key = s3_media.validate_s3_key(str(img.get("s3Key") or ""), f"classroom/{cur_row['class_id']}/posts/")
                head = s3_media.head_object(key)
                if not head or int(head["ContentLength"]) > MAX_IMAGE_BYTES:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "画像ファイルが不正です")

            new_tags = encode_post_tags(tags) if tags is not None else cur_row.get("tags", "")
            norm_recipients: list[str] | None = None
            if recipient_ids is not None:
                norm_recipients = [] if is_student(role) else list(dict.fromkeys(str(r) for r in recipient_ids))
                if norm_recipients:
                    _require_student_members(cur_row["class_id"], norm_recipients)

            existing_recips = [
                r["user_id"]
                for r in db.query("SELECT user_id FROM class_post_recipients WHERE post_id = :pid", {"pid": post_id})
            ]
            recipients_changed = norm_recipients is not None and set(norm_recipients) != set(existing_recips)
            changed = (
                title != (cur_row.get("title") or "")
                or content != (cur_row.get("body") or "")
                or bool(removing)
                or bool(add_images)
                or new_tags != (cur_row.get("tags") or "")
                or recipients_changed
            )
            if not changed:
                posts = _load_posts("p.post_id = :pid", {"pid": post_id})
                return 200, {"post": posts[0]}

            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                db.execute(
                    """
                    UPDATE class_posts
                    SET title = :t, body = :b, edited_at = CAST(:now AS TIMESTAMPTZ), tags = :tags
                    WHERE post_id = :pid
                    """,
                    {"t": title, "b": content, "now": now_ts, "tags": new_tags, "pid": post_id},
                    tx_id=tx,
                )
                for iid in removing:
                    db.execute("DELETE FROM class_post_images WHERE image_id = :iid AND post_id = :pid", {"iid": iid, "pid": post_id}, tx_id=tx)
                if norm_recipients is not None:
                    db.execute("DELETE FROM class_post_recipients WHERE post_id = :pid", {"pid": post_id}, tx_id=tx)
                    for ruid in norm_recipients:
                        db.execute(
                            "INSERT INTO class_post_recipients (post_id, user_id) VALUES (:pid, :uid)",
                            {"pid": post_id, "uid": ruid},
                            tx_id=tx,
                        )
                if add_images:
                    max_row = db.query_one(
                        "SELECT COALESCE(MAX(sort_order), -1) AS mo FROM class_post_images WHERE post_id = :pid",
                        {"pid": post_id},
                        tx_id=tx,
                    )
                    order = int((max_row or {}).get("mo") if max_row else -1) + 1
                    for img in add_images:
                        db.execute(
                            """
                            INSERT INTO class_post_images (post_id, mime, s3_key, sort_order)
                            VALUES (:pid, :mime, :s3key, :so)
                            """,
                            {"pid": post_id, "mime": img["mime"], "s3key": img["s3Key"], "so": order},
                            tx_id=tx,
                        )
                        order += 1

            for iid in removing:
                s3_media.delete_object(existing_map.get(iid))
            posts = _load_posts("p.post_id = :pid", {"pid": post_id})
            return 200, {"post": posts[0]}

        if len(parts) == 3 and method == "DELETE":
            cur_row = db.query_one("SELECT author_id, author_role FROM class_posts WHERE post_id = :pid LIMIT 1", {"pid": post_id})
            if not cur_row:
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            if not can_manage_classroom_content(cur_row["author_id"], cur_row["author_role"], uid, role):
                raise ApiError(403, "CLASSROOM_PERMISSION", "この投稿を削除する権限がありません")
            imgs = db.query("SELECT s3_key FROM class_post_images WHERE post_id = :pid", {"pid": post_id})
            db.execute("DELETE FROM class_posts WHERE post_id = :pid", {"pid": post_id})
            for img in imgs:
                s3_media.delete_object(img["s3_key"])
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "replies" and method == "POST":
            if not db.query_one("SELECT post_id FROM class_posts WHERE post_id = :pid LIMIT 1", {"pid": post_id}):
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            author = str(body.get("author") or caller.get("displayName") or "").strip()
            content = str(body.get("body") or "").strip()
            parent_id = body.get("parentReplyId")
            if not content:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "返信内容を入力してください")
            if parent_id is not None:
                if not db.query_one(
                    "SELECT reply_id FROM class_post_replies WHERE reply_id = :rid AND post_id = :pid LIMIT 1",
                    {"rid": int(parent_id), "pid": post_id},
                ):
                    raise ApiError(404, "CLASS_REPLY_NOT_FOUND", "返信先コメントが見つかりません")
            now_ts = auth_jwt.now_iso()
            inserted = db.query_one(
                """
                INSERT INTO class_post_replies (post_id, author_id, author_role, author, body, created_at, parent_reply_id)
                VALUES (:pid, :aid, :arole, :author, :body, CAST(:now AS TIMESTAMPTZ), :prid)
                RETURNING *
                """,
                {
                    "pid": post_id,
                    "aid": uid,
                    "arole": role,
                    "author": author,
                    "body": content,
                    "now": now_ts,
                    "prid": int(parent_id) if parent_id is not None else None,
                },
            )
            assert inserted is not None
            return 201, {
                "reply": {
                    "id": int(inserted["reply_id"]),
                    "postId": post_id,
                    "authorId": uid,
                    "authorRole": role,
                    "author": author,
                    "body": content,
                    "createdAt": inserted["created_at"],
                    "parentReplyId": int(inserted["parent_reply_id"]) if inserted.get("parent_reply_id") is not None else None,
                    "reactions": {},
                }
            }

        if len(parts) == 4 and parts[3] == "read" and method == "POST":
            if not db.query_one("SELECT post_id FROM class_posts WHERE post_id = :pid LIMIT 1", {"pid": post_id}):
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            db.execute(
                """
                INSERT INTO class_post_reads (post_id, user_id, read_at)
                VALUES (:pid, :uid, CAST(:now AS TIMESTAMPTZ))
                ON CONFLICT (post_id, user_id) DO UPDATE SET read_at = EXCLUDED.read_at
                """,
                {"pid": post_id, "uid": uid, "now": auth_jwt.now_iso()},
            )
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "reads" and method == "GET":
            class_id = query.get("classId") or ""
            if not db.query_one(
                "SELECT post_id FROM class_posts WHERE post_id = :pid AND class_id = :cid LIMIT 1",
                {"pid": post_id, "cid": class_id},
            ):
                raise ApiError(404, "CLASS_POST_NOT_FOUND", "投稿が見つかりません")
            rows = db.query(
                """
                SELECT r.user_id, r.read_at, u.email,
                       s.last_name AS student_last_name, s.first_name AS student_first_name,
                       t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
                FROM class_post_reads r
                JOIN users u ON u.user_id = r.user_id
                LEFT JOIN students s ON s.user_id = u.user_id
                LEFT JOIN teachers t ON t.user_id = u.user_id
                WHERE r.post_id = :pid
                ORDER BY r.read_at ASC
                """,
                {"pid": post_id},
            )
            m_cnt = int((db.query_one("SELECT COUNT(*) AS cnt FROM class_members WHERE class_id = :cid", {"cid": class_id}) or {}).get("cnt") or 0)
            r_cnt = int((db.query_one("SELECT COUNT(*) AS cnt FROM class_post_recipients WHERE post_id = :pid", {"pid": post_id}) or {}).get("cnt") or 0)
            return 200, {
                "summary": {
                    "readers": [
                        {
                            "userId": r["user_id"],
                            "displayName": display_name_from_row(r),
                            "readAt": r["read_at"],
                        }
                        for r in rows
                    ],
                    "memberCount": r_cnt if r_cnt > 0 else m_cnt,
                }
            }

    # File-specific endpoints: /classroom/files/{fileId}
    if path.startswith("/classroom/files/"):
        parts = path.strip("/").split("/")
        if len(parts) != 3:
            return None
        file_id = parse_path_int(parts[2], "fileId")
        if method == "GET":
            row = db.query_one("SELECT s3_key FROM class_files WHERE file_id = :fid LIMIT 1", {"fid": file_id})
            if not row:
                raise ApiError(404, "CLASS_FILE_NOT_FOUND", "ファイルが見つかりません")
            return 200, {"downloadUrl": s3_media.presign_get(row["s3_key"])}

        if method == "DELETE":
            row = db.query_one("SELECT uploader_id, uploader_role, s3_key FROM class_files WHERE file_id = :fid LIMIT 1", {"fid": file_id})
            if not row:
                raise ApiError(404, "CLASS_FILE_NOT_FOUND", "ファイルが見つかりません")
            if not can_manage_classroom_content(row["uploader_id"], row["uploader_role"], uid, role):
                raise ApiError(403, "CLASSROOM_PERMISSION", "このファイルを削除する権限がありません")
            db.execute("DELETE FROM class_files WHERE file_id = :fid", {"fid": file_id})
            s3_media.delete_object(row["s3_key"])
            return 200, {"ok": True}

    # Class-scoped endpoints: /classroom/classes/{classId}/...
    if path.startswith("/classroom/classes/"):
        parts = path.strip("/").split("/")
        class_id = parts[2]

        if len(parts) == 4 and parts[3] == "posts":
            if method == "GET":
                vis = _visible_clause(role)
                posts = _load_posts(f"p.class_id = :cid AND ({vis})", {"cid": class_id, "viewer_id": uid})
                return 200, {"posts": posts}

            if method == "POST":
                author = str(body.get("author") or "").strip()
                title = str(body.get("title") or "").strip()
                content = str(body.get("body") or "").strip()
                images = body.get("images") or []
                tags = body.get("tags") or []
                raw_recipients = body.get("recipientIds") or []
                recipients = [] if is_student(role) else list(dict.fromkeys(str(r) for r in raw_recipients))
                if not author:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "投稿者名を入力してください")
                if not content and not images:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "本文または画像を入力してください")
                if len(images) > MAX_POST_IMAGES:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", f"画像は最大{MAX_POST_IMAGES}枚までです")
                for img in images:
                    if img.get("mime") not in ALLOWED_IMAGE_MIMES:
                        raise ApiError(400, "INVALID_CLASSROOM_INPUT", "対応していない画像形式です")
                    key = s3_media.validate_s3_key(str(img.get("s3Key") or ""), f"classroom/{class_id}/posts/")
                    head = s3_media.head_object(key)
                    if not head or int(head["ContentLength"]) > MAX_IMAGE_BYTES:
                        raise ApiError(400, "INVALID_CLASSROOM_INPUT", "画像ファイルが不正です")

                now_ts = auth_jwt.now_iso()
                with db.transaction() as tx:
                    _require_class(class_id, tx_id=tx)
                    _require_student_members(class_id, recipients, tx_id=tx)
                    inserted = db.query_one(
                        """
                        INSERT INTO class_posts (class_id, author_id, author_role, author, title, body, created_at, tags)
                        VALUES (:cid, :aid, :arole, :author, :title, :body, CAST(:now AS TIMESTAMPTZ), :tags)
                        RETURNING post_id
                        """,
                        {
                            "cid": class_id,
                            "aid": uid,
                            "arole": role,
                            "author": author,
                            "title": title,
                            "body": content,
                            "now": now_ts,
                            "tags": encode_post_tags(tags),
                        },
                        tx_id=tx,
                    )
                    assert inserted is not None
                    post_id = int(inserted["post_id"])
                    for idx, img in enumerate(images):
                        db.execute(
                            """
                            INSERT INTO class_post_images (post_id, mime, s3_key, sort_order)
                            VALUES (:pid, :mime, :s3key, :so)
                            """,
                            {"pid": post_id, "mime": img["mime"], "s3key": img["s3Key"], "so": idx},
                            tx_id=tx,
                        )
                    for ruid in recipients:
                        db.execute(
                            "INSERT INTO class_post_recipients (post_id, user_id) VALUES (:pid, :uid)",
                            {"pid": post_id, "uid": ruid},
                            tx_id=tx,
                        )
                posts = _load_posts("p.post_id = :pid", {"pid": post_id})
                return 201, {"post": posts[0]}

        if len(parts) == 5 and parts[3] == "posts" and parts[4] == "read-all" and method == "POST":
            vis = _visible_clause(role)
            db.execute(
                f"""
                INSERT INTO class_post_reads (post_id, user_id, read_at)
                SELECT p.post_id, :uid, CAST(:now AS TIMESTAMPTZ)
                FROM class_posts p
                WHERE p.class_id = :cid AND p.author_id <> :uid AND ({vis})
                ON CONFLICT (post_id, user_id) DO NOTHING
                """,
                {"uid": uid, "viewer_id": uid, "now": auth_jwt.now_iso(), "cid": class_id},
            )
            return 200, {"ok": True}

        if len(parts) == 5 and parts[3] == "post-images" and parts[4] == "presign" and method == "POST":
            _require_class(class_id)
            mime = str(body.get("mime") or "")
            size = int(body.get("size") or 0)
            if mime not in ALLOWED_IMAGE_MIMES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "対応していない画像形式です")
            if size <= 0 or size > MAX_IMAGE_BYTES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "画像サイズが上限を超えています")
            ext = {"image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"}[mime]
            key = f"classroom/{class_id}/posts/{uuid.uuid4().hex}.{ext}"
            return 200, {"uploadUrl": s3_media.presign_put(key, mime), "s3Key": key}

        if len(parts) == 4 and parts[3] == "members":
            if method == "GET":
                rows = db.query(
                    """
                    SELECT cm.class_id, cm.user_id, u.role, u.email,
                           s.last_name AS student_last_name, s.first_name AS student_first_name,
                           t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
                    FROM class_members cm
                    JOIN users u ON u.user_id = cm.user_id
                    LEFT JOIN students s ON s.user_id = u.user_id
                    LEFT JOIN teachers t ON t.user_id = u.user_id
                    WHERE cm.class_id = :cid
                    ORDER BY u.role ASC, cm.user_id ASC
                    """,
                    {"cid": class_id},
                )
                return 200, {
                    "members": [
                        {
                            "classId": r["class_id"],
                            "userId": r["user_id"],
                            "role": r["role"],
                            "displayName": display_name_from_row(r),
                        }
                        for r in rows
                    ]
                }

            if method == "POST":
                if not is_staff(role):
                    raise ApiError(403, "CLASSROOM_PERMISSION", "メンバーを追加する権限がありません")
                target_uid = str(body.get("userId") or "").strip()
                _require_class(class_id)
                db.execute(
                    """
                    INSERT INTO class_members (class_id, user_id, added_at)
                    VALUES (:cid, :uid, CAST(:now AS TIMESTAMPTZ))
                    ON CONFLICT (class_id, user_id) DO UPDATE SET added_at = EXCLUDED.added_at
                    """,
                    {"cid": class_id, "uid": target_uid, "now": auth_jwt.now_iso()},
                )
                return 201, {"ok": True}

        if len(parts) == 5 and parts[3] == "members" and parts[4] == "invite" and method == "POST":
            if not is_staff(role):
                raise ApiError(403, "CLASSROOM_PERMISSION", "メンバーを招待する権限がありません")
            email = str(body.get("email") or "").strip()
            _require_class(class_id)
            row = db.query_one(
                """
                SELECT u.user_id, u.role, u.email,
                       s.last_name AS student_last_name, s.first_name AS student_first_name,
                       t.last_name AS teacher_last_name, t.first_name AS teacher_first_name
                FROM user_emails e
                JOIN users u ON u.user_id = e.user_id
                LEFT JOIN students s ON s.user_id = u.user_id
                LEFT JOIN teachers t ON t.user_id = u.user_id
                WHERE e.email = :email
                LIMIT 1
                """,
                {"email": email},
            )
            if not row:
                raise ApiError(404, "CLASSROOM_USER_NOT_FOUND", f"メールアドレス「{email}」のユーザーが見つかりません", {"email": email})
            db.execute(
                """
                INSERT INTO class_members (class_id, user_id, added_at)
                VALUES (:cid, :uid, CAST(:now AS TIMESTAMPTZ))
                ON CONFLICT (class_id, user_id) DO UPDATE SET added_at = EXCLUDED.added_at
                """,
                {"cid": class_id, "uid": row["user_id"], "now": auth_jwt.now_iso()},
            )
            return 200, {
                "member": {
                    "classId": class_id,
                    "userId": row["user_id"],
                    "role": row["role"],
                    "displayName": display_name_from_row(row),
                }
            }

        if len(parts) == 5 and parts[3] == "members" and method == "DELETE":
            if not is_staff(role):
                raise ApiError(403, "CLASSROOM_PERMISSION", "メンバーを削除する権限がありません")
            target_uid = parts[4]
            db.execute("DELETE FROM class_members WHERE class_id = :cid AND user_id = :uid", {"cid": class_id, "uid": target_uid})
            return 200, {"ok": True}

        if len(parts) == 4 and parts[3] == "files":
            if method == "GET":
                q = (query.get("query") or "").strip().lower()
                sort = query.get("sort") or "newest"
                order_map = {
                    "newest": "uploaded_at DESC, file_id DESC",
                    "oldest": "uploaded_at ASC, file_id ASC",
                    "nameAscending": "LOWER(name) ASC, file_id DESC",
                    "nameDescending": "LOWER(name) DESC, file_id DESC",
                    "sizeAscending": "size ASC, file_id DESC",
                    "sizeDescending": "size DESC, file_id DESC",
                }
                order_sql = order_map.get(sort, "uploaded_at DESC, file_id DESC")
                params = {"cid": class_id}
                where = "class_id = :cid"
                if q:
                    where += " AND LOWER(name) LIKE :q"
                    params["q"] = f"%{q}%"
                rows = db.query(f"SELECT * FROM class_files WHERE {where} ORDER BY {order_sql}", params)
                return 200, {"files": [_file_json(r) for r in rows]}

            if method == "POST":
                name = str(body.get("name") or "").strip()
                uploader = str(body.get("uploader") or "").strip()
                key = s3_media.validate_s3_key(str(body.get("s3Key") or ""), f"classroom/{class_id}/files/")
                if not name or not uploader:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "ファイル名とアップロード者名を入力してください")
                head = s3_media.head_object(key)
                if not head:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "アップロードされたファイルが見つかりません")
                size = int(head["ContentLength"])
                if size <= 0 or size > MAX_CLASS_FILE_BYTES:
                    raise ApiError(400, "INVALID_CLASSROOM_INPUT", "ファイルサイズが上限（50MB）を超えています")
                now_ts = auth_jwt.now_iso()
                with db.transaction() as tx:
                    _require_class(class_id, tx_id=tx)
                    inserted = db.query_one(
                        """
                        INSERT INTO class_files (class_id, uploader_id, uploader_role, name, size, s3_key, uploader, uploaded_at)
                        VALUES (:cid, :uid, :urole, :name, :size, :s3key, :uploader, CAST(:now AS TIMESTAMPTZ))
                        RETURNING *
                        """,
                        {
                            "cid": class_id,
                            "uid": uid,
                            "urole": role,
                            "name": name,
                            "size": size,
                            "s3key": key,
                            "uploader": uploader,
                            "now": now_ts,
                        },
                        tx_id=tx,
                    )
                assert inserted is not None
                return 201, {"file": _file_json(inserted)}

        if len(parts) == 5 and parts[3] == "files" and parts[4] == "presign" and method == "POST":
            _require_class(class_id)
            size = int(body.get("size") or 0)
            if size <= 0 or size > MAX_CLASS_FILE_BYTES:
                raise ApiError(400, "INVALID_CLASSROOM_INPUT", "ファイルサイズが上限（50MB）を超えています")
            key = f"classroom/{class_id}/files/{uuid.uuid4().hex}"
            return 200, {"uploadUrl": s3_media.presign_put(key, "application/octet-stream"), "s3Key": key}

    return None
