"""Auth & user management routes (AuthRepository)."""

from __future__ import annotations

import datetime as dt
import os
import re
import secrets
from typing import Any

import auth_jwt
import db
import s3_media
from errors import ApiError
from routes.common import (
    MAX_IMAGE_BYTES,
    MAX_ADMIN_USERS,
    ROLE_LEVEL,
    can_change_role,
    can_create_role,
    is_admin,
    is_student,
    is_teacher,
    mask_email,
    new_id,
    normalize_kana,
    normalize_phone,
)

OTP_LIFETIME = dt.timedelta(minutes=10)
OTP_RESEND_INTERVAL = dt.timedelta(seconds=30)
OTP_MAX_ATTEMPTS = 5
_INSTITUTION_CODE_RE = re.compile(r"^[A-Z0-9]+$")

_ENROLLMENT_STATUS_EXPR = """
CASE
  WHEN u.role <> 'student' THEN NULL
  WHEN sr.ended_on IS NOT NULL AND sr.ended_on <= :today_jst THEN COALESCE(sr.end_reason, 'withdrawn')
  ELSE COALESCE(
    (
      SELECT ssh.status
      FROM student_status_history ssh
      WHERE ssh.user_id = u.user_id
        AND ssh.start_date <= :today_jst
        AND (ssh.end_date IS NULL OR ssh.end_date > :today_jst)
      ORDER BY ssh.start_date DESC
      LIMIT 1
    ),
    'enrolled'
  )
END
"""


def _today_jst() -> str:
    return (auth_jwt.now_utc() + dt.timedelta(hours=9)).strftime("%Y-%m-%d")


def _normalize_institution_code(raw: Any) -> str:
    code = str(raw or "").strip().upper()
    if not code or not _INSTITUTION_CODE_RE.match(code):
        raise ApiError(400, "INVALID_USER_INPUT", "教育機関コードを入力してください")
    return code


def _require_active_institution(raw_code: Any, tx_id: str | None = None) -> dict[str, Any]:
    code = _normalize_institution_code(raw_code)
    row = db.query_one(
        """
        SELECT institution_code, name
        FROM institutions
        WHERE institution_code = :code AND enabled = TRUE
        LIMIT 1
        """,
        {"code": code},
        tx_id=tx_id,
    )
    if not row:
        raise ApiError(404, "INSTITUTION_NOT_FOUND", "教育機関コードを確認してください")
    return row


def _load_app_user(user_row: dict[str, Any], tx_id: str | None = None) -> dict[str, Any]:
    uid = user_row["user_id"]
    email = user_row["email"]
    role = user_row["role"]
    inst_code = user_row.get("institution_code")
    inst_name = user_row.get("institution_name")
    if is_admin(role):
        name = str(user_row.get("display_name") or "").strip() or email
        return {
            "id": uid,
            "email": email,
            "role": role,
            "displayName": name,
            "number": None,
            "institutionCode": inst_code,
            "institutionName": inst_name,
            "enrollmentStatus": None,
        }

    if is_student(role):
        row = db.query_one(
            "SELECT last_name, first_name, student_number FROM students WHERE user_id = :uid LIMIT 1",
            {"uid": uid},
            tx_id=tx_id,
        )
        if not row:
            raise ApiError(401, "INVALID_CREDENTIALS", "ログインできません")
        return {
            "id": uid,
            "email": email,
            "role": role,
            "displayName": f"{row['last_name']} {row['first_name']}",
            "number": row["student_number"],
            "institutionCode": inst_code,
            "institutionName": inst_name,
            "enrollmentStatus": user_row.get("enrollment_status") or "enrolled",
        }

    row = db.query_one(
        "SELECT last_name, first_name, teacher_number FROM teachers WHERE user_id = :uid LIMIT 1",
        {"uid": uid},
        tx_id=tx_id,
    )
    if not row:
        raise ApiError(401, "INVALID_CREDENTIALS", "ログインできません")
    return {
        "id": uid,
        "email": email,
        "role": role,
        "displayName": f"{row['last_name']} {row['first_name']}",
        "number": row["teacher_number"],
        "institutionCode": inst_code,
        "institutionName": inst_name,
        "enrollmentStatus": None,
    }


def _user_by_email(
    email: str,
    institution_code: str | None = None,
    tx_id: str | None = None,
) -> dict[str, Any] | None:
    params: dict[str, Any] = {"email": email.strip(), "today_jst": _today_jst()}
    inst_filter = ""
    if institution_code is not None:
        inst_filter = "AND u.institution_code = :inst"
        params["inst"] = institution_code
    return db.query_one(
        f"""
        SELECT u.user_id, u.email, u.password_hash, u.role, u.created_at, u.display_name,
               u.institution_code, i.name AS institution_name,
               ({_ENROLLMENT_STATUS_EXPR}) AS enrollment_status
        FROM user_emails e
        JOIN users u ON u.user_id = e.user_id
        JOIN institutions i ON i.institution_code = u.institution_code
        LEFT JOIN student_registrations sr ON sr.user_id = u.user_id
        WHERE e.email = :email
          AND i.enabled = TRUE
          AND (sr.ended_on IS NULL OR sr.ended_on > :today_jst)
          {inst_filter}
        LIMIT 1
        """,
        params,
        tx_id=tx_id,
    )


def _extract_emails(role: str, data: dict[str, Any]) -> list[tuple[str, str]]:
    """Returns ordered list of (kind, address) matching NewUser.emails / UpdateUserData.emails."""
    candidates: list[tuple[str, str]] = []
    login_email = str(data.get("email") or "").strip()
    if login_email:
        candidates.append(("login", login_email))
    if not is_admin(role):
        s1 = str(data.get("schoolEmail1") or "").strip()
        s2 = str(data.get("schoolEmail2") or "").strip()
        contact = str(data.get("contactEmail") or "").strip()
        if s1:
            candidates.append(("school1", s1))
        if is_student(role) and s2:
            candidates.append(("school2", s2))
        if contact:
            candidates.append(("contact", contact))

    seen: set[str] = set()
    out: list[tuple[str, str]] = []
    for kind, addr in candidates:
        low = addr.lower()
        if low not in seen:
            seen.add(low)
            out.append((kind, addr))
    return out


def _validate_emails(emails: list[tuple[str, str]]) -> None:
    if not emails:
        raise ApiError(400, "INVALID_USER_INPUT", "メールアドレスを1つ以上入力してください")
    seen: set[str] = set()
    for _, addr in emails:
        low = addr.lower()
        if "@" not in addr or low in seen:
            raise ApiError(400, "INVALID_USER_INPUT", f"メールアドレスが不正または重複しています: {addr}")
        seen.add(low)


def _normalize_course_ids(raw: Any) -> list[str]:
    if raw is None:
        return []
    if not isinstance(raw, list):
        raise ApiError(400, "INVALID_USER_INPUT", "所属学科の形式が不正です")
    seen: set[str] = set()
    out: list[str] = []
    for item in raw:
        cid = str(item or "").strip()
        if cid and cid not in seen:
            seen.add(cid)
            out.append(cid)
    return out


def _replace_student_courses(uid: str, course_ids: list[str], tx_id: str) -> None:
    for cid in course_ids:
        exists = db.query_one(
            "SELECT course_id FROM courses WHERE course_id = :cid LIMIT 1",
            {"cid": cid},
            tx_id=tx_id,
        )
        if not exists:
            raise ApiError(400, "INVALID_USER_INPUT", f"学科「{cid}」は登録されていません")
    db.execute("DELETE FROM student_courses WHERE user_id = :uid", {"uid": uid}, tx_id=tx_id)
    for idx, cid in enumerate(course_ids):
        db.execute(
            """
            INSERT INTO student_courses (user_id, course_id, sort_order)
            VALUES (:uid, :cid, :so)
            """,
            {"uid": uid, "cid": cid, "so": idx},
            tx_id=tx_id,
        )


def _load_student_course_ids(uid: str, tx_id: str | None = None) -> list[str]:
    rows = db.query(
        """
        SELECT course_id FROM student_courses
        WHERE user_id = :uid
        ORDER BY sort_order ASC, course_id ASC
        """,
        {"uid": uid},
        tx_id=tx_id,
    )
    return [r["course_id"] for r in rows]


def _create_user_internal(data: dict[str, Any], initial_setup: bool = False) -> dict[str, Any]:
    role = str(data.get("role") or "")
    if role not in ROLE_LEVEL:
        raise ApiError(400, "INVALID_USER_INPUT", "役割が不正です")

    emails = _extract_emails(role, data)
    _validate_emails(emails)
    primary_email = emails[0][1]
    password = str(data.get("password") or "")
    number = str(data.get("number") or "").strip()
    last_name = str(data.get("lastName") or "").strip()
    first_name = str(data.get("firstName") or "").strip()
    display_name = str(data.get("displayName") or "").strip()
    if is_admin(role) and len(display_name) > 50:
        raise ApiError(400, "INVALID_USER_INPUT", "管理者名は50文字以内で入力してください")
    if is_admin(role) and not display_name:
        display_name = primary_email

    if not is_student(role) and len(password) < 6:
        raise ApiError(400, "INVALID_USER_INPUT", "パスワードは6文字以上で入力してください")
    if not is_admin(role):
        if not last_name or not first_name:
            raise ApiError(400, "INVALID_USER_INPUT", "氏名を入力してください")
        if not number:
            raise ApiError(400, "INVALID_USER_INPUT", "学籍番号または教員番号を入力してください")

    uid = new_id("user")
    password_hash = "" if is_student(role) else auth_jwt.hash_for_storage(password)
    course_ids = _normalize_course_ids(data.get("courseIds")) if is_student(role) else []
    now_ts = auth_jwt.now_iso()

    with db.transaction() as tx:
        inst = _require_active_institution(data.get("institutionCode"), tx_id=tx)
        inst_code = str(inst["institution_code"])
        inst_name = str(inst["name"])

        if initial_setup:
            existing_any = db.query_one("SELECT user_id FROM users LIMIT 1", tx_id=tx)
            if existing_any:
                raise ApiError(409, "INITIAL_SETUP_ALREADY_DONE", "初期設定は完了しています")
        elif is_admin(role):
            # 同時作成時にも3人を超えないよう、管理者作成をトランザクション単位で直列化する。
            db.execute("SELECT pg_advisory_xact_lock(72901524031)", tx_id=tx)
            admin_count = db.query_one(
                "SELECT COUNT(*) AS count FROM users WHERE role = 'admin'",
                tx_id=tx,
            )
            if admin_count and int(admin_count["count"]) >= MAX_ADMIN_USERS:
                raise ApiError(
                    409,
                    "ADMIN_LIMIT_REACHED",
                    f"管理者は最大{MAX_ADMIN_USERS}人まで登録できます",
                )

        for _, addr in emails:
            same = db.query_one(
                "SELECT user_id FROM user_emails WHERE email = :email LIMIT 1",
                {"email": addr},
                tx_id=tx,
            )
            if same:
                raise ApiError(409, "DUPLICATE_EMAIL", f"メールアドレス「{addr}」は既に登録されています", {"email": addr})

        if not is_admin(role):
            tbl = "students" if is_student(role) else "teachers"
            col = "student_number" if is_student(role) else "teacher_number"
            same_num = db.query_one(
                f"SELECT user_id FROM {tbl} WHERE {col} = :num LIMIT 1",
                {"num": number},
                tx_id=tx,
            )
            if same_num:
                raise ApiError(409, "DUPLICATE_USER_NUMBER", f"番号「{number}」は既に登録されています", {"number": number})

        db.execute(
            """
            INSERT INTO users (user_id, email, password_hash, role, display_name, institution_code, created_at)
            VALUES (:uid, :email, :pw, :role, :display_name, :institution_code, CAST(:created_at AS TIMESTAMPTZ))
            """,
            {
                "uid": uid,
                "email": primary_email,
                "pw": password_hash,
                "role": role,
                "display_name": display_name if is_admin(role) else "",
                "institution_code": inst_code,
                "created_at": now_ts,
            },
            tx_id=tx,
        )

        for kind, addr in emails:
            db.execute(
                "INSERT INTO user_emails (email, user_id, kind) VALUES (:email, :uid, :kind)",
                {"email": addr, "uid": uid, "kind": kind},
                tx_id=tx,
            )

        if is_admin(role):
            db.execute(
                """
                INSERT INTO admin_masters (user_id, gender, address, birth_date, phone1, phone2)
                VALUES (:uid, :gender, :addr, :bd, :p1, :p2)
                """,
                {
                    "uid": uid,
                    "gender": str(data.get("gender") or ""),
                    "addr": str(data.get("address") or "").strip(),
                    "bd": str(data.get("birthDate") or "").strip() or None,
                    "p1": normalize_phone(str(data.get("phone1") or "")),
                    "p2": normalize_phone(str(data.get("phone2") or "")),
                },
                tx_id=tx,
            )
        elif is_student(role):
            db.execute(
                """
                INSERT INTO student_masters (
                  user_id, last_name, first_name, last_name_kana, first_name_kana,
                  gender, address, birth_date, school_email1, school_email2,
                  phone1, phone2, contact_email
                ) VALUES (
                  :uid, :ln, :fn, :lnk, :fnk,
                  :gender, :addr, :bd, :se1, :se2,
                  :p1, :p2, :ce
                )
                """,
                {
                    "uid": uid,
                    "ln": last_name,
                    "fn": first_name,
                    "lnk": normalize_kana(str(data.get("lastNameKana") or "")),
                    "fnk": normalize_kana(str(data.get("firstNameKana") or "")),
                    "gender": str(data.get("gender") or ""),
                    "addr": str(data.get("address") or "").strip(),
                    "bd": str(data.get("birthDate") or "").strip(),
                    "se1": str(data.get("schoolEmail1") or "").strip(),
                    "se2": str(data.get("schoolEmail2") or "").strip(),
                    "p1": normalize_phone(str(data.get("phone1") or "")),
                    "p2": normalize_phone(str(data.get("phone2") or "")),
                    "ce": str(data.get("contactEmail") or "").strip(),
                },
                tx_id=tx,
            )
            db.execute(
                """
                INSERT INTO students (user_id, last_name, first_name, student_number)
                VALUES (:uid, :ln, :fn, :num)
                """,
                {"uid": uid, "ln": last_name, "fn": first_name, "num": number},
                tx_id=tx,
            )
            if course_ids:
                _replace_student_courses(uid, course_ids, tx_id=tx)
        elif is_teacher(role):
            db.execute(
                """
                INSERT INTO teacher_masters (
                  user_id, last_name, first_name, last_name_kana, first_name_kana,
                  gender, address, birth_date, school_email1,
                  phone1, phone2, contact_email
                ) VALUES (
                  :uid, :ln, :fn, :lnk, :fnk,
                  :gender, :addr, :bd, :se1,
                  :p1, :p2, :ce
                )
                """,
                {
                    "uid": uid,
                    "ln": last_name,
                    "fn": first_name,
                    "lnk": normalize_kana(str(data.get("lastNameKana") or "")),
                    "fnk": normalize_kana(str(data.get("firstNameKana") or "")),
                    "gender": str(data.get("gender") or ""),
                    "addr": str(data.get("address") or "").strip(),
                    "bd": str(data.get("birthDate") or "").strip(),
                    "se1": str(data.get("schoolEmail1") or "").strip(),
                    "p1": normalize_phone(str(data.get("phone1") or "")),
                    "p2": normalize_phone(str(data.get("phone2") or "")),
                    "ce": str(data.get("contactEmail") or "").strip(),
                },
                tx_id=tx,
            )
            db.execute(
                """
                INSERT INTO teachers (user_id, last_name, first_name, teacher_number)
                VALUES (:uid, :ln, :fn, :num)
                """,
                {"uid": uid, "ln": last_name, "fn": first_name, "num": number},
                tx_id=tx,
            )

    return {
        "id": uid,
        "email": primary_email,
        "role": role,
        "displayName": display_name if is_admin(role) else f"{last_name} {first_name}",
        "number": None if is_admin(role) else number,
        "institutionCode": inst_code,
        "institutionName": inst_name,
        "enrollmentStatus": "enrolled" if is_student(role) else None,
    }


def _issue_session_token(user: dict[str, Any]) -> str:
    """Issue JWT for login. Non-student accounts allow only one active device at a time."""
    if not is_student(user["role"]):
        sid = secrets.token_urlsafe(24)
        db.execute(
            "UPDATE users SET active_session_id = :sid WHERE user_id = :uid",
            {"sid": sid, "uid": user["id"]},
        )
        return auth_jwt.encode_jwt(user["id"], user["role"], session_id=sid)
    return auth_jwt.encode_jwt(user["id"], user["role"])


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    # Public institution & auth endpoints
    if method == "GET" and path == "/institutions":
        rows = db.query(
            """
            SELECT institution_code, name
            FROM institutions
            WHERE enabled = TRUE
            ORDER BY sort_order ASC, institution_code ASC
            """
        )
        return 200, {
            "institutions": [
                {"code": r["institution_code"], "name": r["name"]}
                for r in rows
            ]
        }

    if method == "POST" and path == "/institutions/verify":
        inst = _require_active_institution(body.get("code"))
        return 200, {
            "institution": {
                "code": inst["institution_code"],
                "name": inst["name"],
            }
        }

    if method == "GET" and path == "/auth/status":
        row = db.query_one("SELECT user_id FROM users LIMIT 1")
        return 200, {"hasUsers": row is not None}

    if method == "POST" and path == "/auth/initial-admin":
        user = _create_user_internal(
            {
                "role": "admin",
                "email": body.get("email", ""),
                "password": body.get("password", ""),
                "displayName": body.get("displayName", ""),
                "gender": body.get("gender", ""),
                "address": body.get("address", ""),
                "birthDate": body.get("birthDate", ""),
                "phone1": body.get("phone1", ""),
                "phone2": body.get("phone2", ""),
                "institutionCode": body.get("institutionCode", ""),
            },
            initial_setup=True,
        )
        token = _issue_session_token(user)
        return 201, {"user": user, "token": token}

    if method == "POST" and path == "/auth/login-destinations":
        inst_code = _normalize_institution_code(body.get("institutionCode"))
        typed = str(body.get("email") or "").strip()
        user_row = _user_by_email(typed, institution_code=inst_code)
        if not user_row:
            raise ApiError(401, "INVALID_CREDENTIALS", "ログインできません")
        rows = db.query(
            "SELECT email, kind FROM user_emails WHERE user_id = :uid ORDER BY sort_order ASC",
            {"uid": user_row["user_id"]},
        )
        return 200, {
            "destinations": [
                {
                    "kind": r["kind"],
                    "masked": mask_email(r["email"]),
                    "matchesInput": r["email"].lower() == typed.lower(),
                }
                for r in rows
            ]
        }

    if method == "POST" and path == "/auth/dev-login":
        if os.environ.get("ALLOW_DEV_EMAIL_LOGIN", "false").lower() != "true":
            raise ApiError(403, "DEV_LOGIN_DISABLED", "開発用ログインは無効です")
        inst_code = _normalize_institution_code(body.get("institutionCode"))
        typed = str(body.get("email") or "").strip()
        user_row = _user_by_email(typed, institution_code=inst_code)
        if not user_row:
            raise ApiError(401, "INVALID_CREDENTIALS", "ログインできません")
        user = _load_app_user(user_row)
        token = _issue_session_token(user)
        return 200, {"user": user, "token": token}

    if method == "POST" and path == "/auth/otp/issue":
        inst_code = _normalize_institution_code(body.get("institutionCode"))
        typed = str(body.get("email") or "").strip()
        kind = str(body.get("kind") or "")
        user_row = _user_by_email(typed, institution_code=inst_code)
        if not user_row:
            return 200, {"issued": None}
        uid = user_row["user_id"]

        with db.transaction() as tx:
            target = db.query_one(
                "SELECT email FROM user_emails WHERE user_id = :uid AND kind = :kind LIMIT 1",
                {"uid": uid, "kind": kind},
                tx_id=tx,
            )
            if not target:
                raise ApiError(400, "INVALID_USER_INPUT", "選んだ送信先は登録されていません")

            now = auth_jwt.now_utc()
            pending = db.query_one(
                """
                SELECT issued_at FROM one_time_passwords
                WHERE user_id = :uid AND is_used = FALSE
                ORDER BY otp_id DESC LIMIT 1
                """,
                {"uid": uid},
                tx_id=tx,
            )
            if pending:
                issued_at = auth_jwt.parse_iso(str(pending["issued_at"]))
                wait = (issued_at + OTP_RESEND_INTERVAL) - now
                if wait > dt.timedelta(0):
                    secs = int(wait.total_seconds()) + 1
                    raise ApiError(429, "OTP_TOO_SOON", f"{secs}秒後に再送信してください", {"waitSeconds": secs})

            db.execute(
                "UPDATE one_time_passwords SET is_used = TRUE WHERE user_id = :uid AND is_used = FALSE",
                {"uid": uid},
                tx_id=tx,
            )
            code = f"{secrets.randbelow(1_000_000):06d}"
            expires_at = (now + OTP_LIFETIME).isoformat().replace("+00:00", "Z")
            now_iso = now.isoformat().replace("+00:00", "Z")
            db.execute(
                """
                INSERT INTO one_time_passwords (password, issued_at, expires_at, is_used, attempts, user_id)
                VALUES (:pw, CAST(:issued AS TIMESTAMPTZ), CAST(:exp AS TIMESTAMPTZ), FALSE, 0, :uid)
                """,
                {"pw": auth_jwt.hash_for_storage(code), "issued": now_iso, "exp": expires_at, "uid": uid},
                tx_id=tx,
            )
            return 200, {"issued": {"code": code, "to": target["email"]}}

    if method == "POST" and path == "/auth/otp/discard":
        inst_code = _normalize_institution_code(body.get("institutionCode"))
        typed = str(body.get("email") or "").strip()
        user_row = _user_by_email(typed, institution_code=inst_code)
        if user_row:
            db.execute(
                "UPDATE one_time_passwords SET is_used = TRUE WHERE user_id = :uid AND is_used = FALSE",
                {"uid": user_row["user_id"]},
            )
        return 200, {"ok": True}

    if method == "POST" and path == "/auth/otp/verify":
        inst_code = _normalize_institution_code(body.get("institutionCode"))
        typed = str(body.get("email") or "").strip()
        code = str(body.get("code") or "").strip()
        user_row = _user_by_email(typed, institution_code=inst_code)
        if not user_row:
            raise ApiError(401, "INVALID_LOGIN_CODE", "認証コードが正しくありません")
        uid = user_row["user_id"]

        ok = False
        with db.transaction() as tx:
            row = db.query_one(
                """
                SELECT otp_id, password, expires_at, attempts
                FROM one_time_passwords
                WHERE user_id = :uid AND is_used = FALSE
                ORDER BY otp_id DESC LIMIT 1
                """,
                {"uid": uid},
                tx_id=tx,
            )
            if row:
                otp_id = int(row["otp_id"])
                now = auth_jwt.now_utc()
                expires_at = auth_jwt.parse_iso(str(row["expires_at"]))
                if now > expires_at:
                    db.execute("UPDATE one_time_passwords SET is_used = TRUE WHERE otp_id = :id", {"id": otp_id}, tx_id=tx)
                elif auth_jwt.verify_password(code, str(row["password"])):
                    db.execute(
                        "UPDATE one_time_passwords SET is_used = TRUE, used_at = CAST(:now AS TIMESTAMPTZ) WHERE otp_id = :id",
                        {"now": now.isoformat().replace("+00:00", "Z"), "id": otp_id},
                        tx_id=tx,
                    )
                    ok = True
                else:
                    attempts = int(row["attempts"]) + 1
                    exhausted = attempts >= OTP_MAX_ATTEMPTS
                    db.execute(
                        "UPDATE one_time_passwords SET attempts = :att, is_used = :used WHERE otp_id = :id",
                        {"att": attempts, "used": exhausted, "id": otp_id},
                        tx_id=tx,
                    )

        if not ok:
            raise ApiError(401, "INVALID_LOGIN_CODE", "認証コードが正しくありません")
        user = _load_app_user(user_row)
        token = _issue_session_token(user)
        return 200, {"user": user, "token": token}

    # Authenticated endpoints below
    if path == "/auth/confirm-password" and method == "POST":
        assert caller is not None
        target_uid = caller["user_id"]
        password = str(body.get("password") or "")
        row = db.query_one("SELECT password_hash FROM users WHERE user_id = :uid LIMIT 1", {"uid": target_uid})
        matched = bool(row and auth_jwt.verify_password(password, str(row["password_hash"])))
        return 200, {"ok": matched}

    if path == "/users" and method == "GET":
        assert caller is not None
        today_jst = _today_jst()
        role_filter = query.get("role")
        if role_filter == "student":
            rows = db.query(
                f"""
                SELECT u.user_id, u.email, u.role, u.institution_code, i.name AS institution_name,
                       s.last_name, s.first_name, s.student_number,
                       ({_ENROLLMENT_STATUS_EXPR}) AS enrollment_status
                FROM students s
                JOIN users u ON u.user_id = s.user_id
                LEFT JOIN institutions i ON i.institution_code = u.institution_code
                LEFT JOIN student_registrations sr ON sr.user_id = u.user_id
                ORDER BY s.student_number ASC
                """,
                {"today_jst": today_jst},
            )
            return 200, {
                "users": [
                    {
                        "id": r["user_id"],
                        "email": r["email"],
                        "role": "student",
                        "displayName": f"{r['last_name']} {r['first_name']}",
                        "number": r["student_number"],
                        "institutionCode": r.get("institution_code"),
                        "institutionName": r.get("institution_name"),
                        "enrollmentStatus": r.get("enrollment_status") or "enrolled",
                    }
                    for r in rows
                ]
            }

        rows = db.query(
            f"""
            SELECT u.user_id, u.email, u.role, u.display_name,
                   u.institution_code, i.name AS institution_name,
                   s.last_name AS s_last, s.first_name AS s_first, s.student_number,
                   t.last_name AS t_last, t.first_name AS t_first, t.teacher_number,
                   ({_ENROLLMENT_STATUS_EXPR}) AS enrollment_status
            FROM users u
            LEFT JOIN institutions i ON i.institution_code = u.institution_code
            LEFT JOIN students s ON s.user_id = u.user_id
            LEFT JOIN teachers t ON t.user_id = u.user_id
            LEFT JOIN student_registrations sr ON sr.user_id = u.user_id
            ORDER BY u.created_at ASC
            """,
            {"today_jst": today_jst},
        )
        users: list[dict[str, Any]] = []
        for r in rows:
            role = r["role"]
            if is_admin(role):
                users.append({
                    "id": r["user_id"],
                    "email": r["email"],
                    "role": role,
                    "displayName": str(r.get("display_name") or "").strip() or r["email"],
                    "number": None,
                    "institutionCode": r.get("institution_code"),
                    "institutionName": r.get("institution_name"),
                    "enrollmentStatus": None,
                })
            elif is_student(role):
                users.append({
                    "id": r["user_id"],
                    "email": r["email"],
                    "role": role,
                    "displayName": f"{r.get('s_last') or ''} {r.get('s_first') or ''}".strip(),
                    "number": r.get("student_number"),
                    "institutionCode": r.get("institution_code"),
                    "institutionName": r.get("institution_name"),
                    "enrollmentStatus": r.get("enrollment_status") or "enrolled",
                })
            else:
                users.append({
                    "id": r["user_id"],
                    "email": r["email"],
                    "role": role,
                    "displayName": f"{r.get('t_last') or ''} {r.get('t_first') or ''}".strip(),
                    "number": r.get("teacher_number"),
                    "institutionCode": r.get("institution_code"),
                    "institutionName": r.get("institution_name"),
                    "enrollmentStatus": None,
                })
        users.sort(key=lambda u: (-ROLE_LEVEL.get(u["role"], 0), u["number"] or u["displayName"]))
        return 200, {"users": users}

    if path == "/users" and method == "POST":
        assert caller is not None
        target_role = str(body.get("role") or "")
        if not can_create_role(caller["role"], target_role):
            raise ApiError(
                403,
                "USER_PERMISSION_DENIED",
                "このロールのユーザーを作成する権限がありません",
                {"creatorRole": caller["role"], "targetRole": target_role},
            )
        caller_inst = str(caller.get("institution_code") or "").strip().upper()
        raw_inst = body.get("institutionCode")
        if raw_inst is not None and str(raw_inst).strip():
            target_inst = _normalize_institution_code(raw_inst)
            if not is_admin(caller["role"]) and target_inst != caller_inst:
                raise ApiError(403, "USER_PERMISSION_DENIED", "他の教育機関のユーザーは作成できません")
        else:
            target_inst = caller_inst
        user = _create_user_internal({**body, "institutionCode": target_inst}, initial_setup=False)
        return 201, {"user": user}

    if path.startswith("/users/"):
        assert caller is not None
        parts = path.strip("/").split("/")
        target_uid = parts[1]

        # PUT /users/{id}
        if len(parts) == 2 and method == "PUT":
            existing = db.query_one(
                "SELECT user_id, role, institution_code FROM users WHERE user_id = :uid LIMIT 1",
                {"uid": target_uid},
            )
            if not existing:
                raise ApiError(404, "INVALID_CREDENTIALS", "ユーザーが見つかりません")

            caller_inst = str(caller.get("institution_code") or "").strip().upper()
            existing_inst = str(existing.get("institution_code") or "").strip().upper()
            if not is_admin(caller["role"]) and caller_inst and existing_inst and existing_inst != caller_inst:
                raise ApiError(403, "USER_PERMISSION_DENIED", "他の教育機関のユーザーは更新できません")

            new_role = str(body.get("role") or "")
            if new_role not in ROLE_LEVEL:
                raise ApiError(400, "INVALID_USER_INPUT", "役割が不正です")
            role_changed = new_role != existing["role"]
            can_update_target = (
                can_change_role(caller["role"], existing["role"], new_role)
                if role_changed
                else is_admin(caller["role"])
                or can_create_role(caller["role"], existing["role"])
            )
            if not can_update_target:
                raise ApiError(
                    403,
                    "USER_PERMISSION_DENIED",
                    "このユーザーを更新する権限がありません",
                    {"creatorRole": caller["role"], "targetRole": new_role},
                )

            raw_inst = body.get("institutionCode")
            if raw_inst is not None and str(raw_inst).strip():
                target_inst_code = _normalize_institution_code(raw_inst)
                if not is_admin(caller["role"]) and target_inst_code != existing_inst:
                    raise ApiError(403, "USER_PERMISSION_DENIED", "教育機関を変更できるのは管理者のみです")
            else:
                target_inst_code = existing_inst

            emails = _extract_emails(new_role, body)
            _validate_emails(emails)
            primary_email = emails[0][1]
            number = str(body.get("number") or "").strip()
            last_name = str(body.get("lastName") or "").strip()
            first_name = str(body.get("firstName") or "").strip()
            password = str(body.get("password") or "")
            display_name = str(body.get("displayName") or "").strip()
            if not is_admin(new_role):
                if not last_name or not first_name:
                    raise ApiError(400, "INVALID_USER_INPUT", "氏名を入力してください")
                if not number:
                    raise ApiError(400, "INVALID_USER_INPUT", "学籍番号または教員番号を入力してください")
            elif not display_name or len(display_name) > 50:
                raise ApiError(400, "INVALID_USER_INPUT", "管理者名を1〜50文字で入力してください")
            if password and len(password) < 6:
                raise ApiError(400, "INVALID_USER_INPUT", "パスワードは6文字以上で入力してください")

            with db.transaction() as tx:
                inst = _require_active_institution(target_inst_code, tx_id=tx)
                inst_code = str(inst["institution_code"])
                inst_name = str(inst["name"])

                for _, addr in emails:
                    same = db.query_one(
                        "SELECT user_id FROM user_emails WHERE email = :email AND user_id <> :uid LIMIT 1",
                        {"email": addr, "uid": target_uid},
                        tx_id=tx,
                    )
                    if same:
                        raise ApiError(409, "DUPLICATE_EMAIL", f"メールアドレス「{addr}」は既に登録されています", {"email": addr})

                if not is_admin(new_role):
                    tbl = "students" if is_student(new_role) else "teachers"
                    col = "student_number" if is_student(new_role) else "teacher_number"
                    same_num = db.query_one(
                        f"SELECT user_id FROM {tbl} WHERE {col} = :num AND user_id <> :uid LIMIT 1",
                        {"num": number, "uid": target_uid},
                        tx_id=tx,
                    )
                    if same_num:
                        raise ApiError(409, "DUPLICATE_USER_NUMBER", f"番号「{number}」は既に登録されています", {"number": number})

                if password:
                    db.execute(
                        """
                        UPDATE users SET email = :email, role = :role, display_name = :display_name,
                          institution_code = :institution_code, password_hash = :pw WHERE user_id = :uid
                        """,
                        {
                            "email": primary_email,
                            "role": new_role,
                            "display_name": display_name if is_admin(new_role) else "",
                            "institution_code": inst_code,
                            "pw": auth_jwt.hash_for_storage(password),
                            "uid": target_uid,
                        },
                        tx_id=tx,
                    )
                else:
                    db.execute(
                        """
                        UPDATE users SET email = :email, role = :role, display_name = :display_name,
                          institution_code = :institution_code
                        WHERE user_id = :uid
                        """,
                        {
                            "email": primary_email,
                            "role": new_role,
                            "display_name": display_name if is_admin(new_role) else "",
                            "institution_code": inst_code,
                            "uid": target_uid,
                        },
                        tx_id=tx,
                    )

                db.execute("DELETE FROM user_emails WHERE user_id = :uid", {"uid": target_uid}, tx_id=tx)
                for kind, addr in emails:
                    db.execute(
                        "INSERT INTO user_emails (email, user_id, kind) VALUES (:email, :uid, :kind)",
                        {"email": addr, "uid": target_uid, "kind": kind},
                        tx_id=tx,
                    )

                if is_admin(new_role):
                    db.execute(
                        """
                        INSERT INTO admin_masters (user_id, gender, address, birth_date, phone1, phone2)
                        VALUES (:uid, :gender, :addr, :bd, :p1, :p2)
                        ON CONFLICT (user_id) DO UPDATE SET
                          gender = EXCLUDED.gender, address = EXCLUDED.address,
                          birth_date = EXCLUDED.birth_date, phone1 = EXCLUDED.phone1,
                          phone2 = EXCLUDED.phone2
                        """,
                        {
                            "uid": target_uid,
                            "gender": str(body.get("gender") or ""),
                            "addr": str(body.get("address") or "").strip(),
                            "bd": str(body.get("birthDate") or "").strip() or None,
                            "p1": normalize_phone(str(body.get("phone1") or "")),
                            "p2": normalize_phone(str(body.get("phone2") or "")),
                        },
                        tx_id=tx,
                    )
                elif is_student(new_role):
                    db.execute(
                        """
                        UPDATE student_masters SET
                          last_name = :ln, first_name = :fn,
                          last_name_kana = :lnk, first_name_kana = :fnk,
                          gender = :gender, address = :addr, birth_date = :bd,
                          school_email1 = :se1, school_email2 = :se2,
                          phone1 = :p1, phone2 = :p2, contact_email = :ce
                        WHERE user_id = :uid
                        """,
                        {
                            "uid": target_uid,
                            "ln": last_name,
                            "fn": first_name,
                            "lnk": normalize_kana(str(body.get("lastNameKana") or "")),
                            "fnk": normalize_kana(str(body.get("firstNameKana") or "")),
                            "gender": str(body.get("gender") or ""),
                            "addr": str(body.get("address") or "").strip(),
                            "bd": str(body.get("birthDate") or "").strip(),
                            "se1": str(body.get("schoolEmail1") or "").strip(),
                            "se2": str(body.get("schoolEmail2") or "").strip(),
                            "p1": normalize_phone(str(body.get("phone1") or "")),
                            "p2": normalize_phone(str(body.get("phone2") or "")),
                            "ce": str(body.get("contactEmail") or "").strip(),
                        },
                        tx_id=tx,
                    )
                    db.execute(
                        "UPDATE students SET last_name = :ln, first_name = :fn, student_number = :num WHERE user_id = :uid",
                        {"uid": target_uid, "ln": last_name, "fn": first_name, "num": number},
                        tx_id=tx,
                    )
                    if "courseIds" in body and body["courseIds"] is not None:
                        _replace_student_courses(target_uid, _normalize_course_ids(body["courseIds"]), tx_id=tx)
                elif is_teacher(new_role):
                    db.execute(
                        """
                        UPDATE teacher_masters SET
                          last_name = :ln, first_name = :fn,
                          last_name_kana = :lnk, first_name_kana = :fnk,
                          gender = :gender, address = :addr, birth_date = :bd,
                          school_email1 = :se1, phone1 = :p1, phone2 = :p2, contact_email = :ce
                        WHERE user_id = :uid
                        """,
                        {
                            "uid": target_uid,
                            "ln": last_name,
                            "fn": first_name,
                            "lnk": normalize_kana(str(body.get("lastNameKana") or "")),
                            "fnk": normalize_kana(str(body.get("firstNameKana") or "")),
                            "gender": str(body.get("gender") or ""),
                            "addr": str(body.get("address") or "").strip(),
                            "bd": str(body.get("birthDate") or "").strip(),
                            "se1": str(body.get("schoolEmail1") or "").strip(),
                            "p1": normalize_phone(str(body.get("phone1") or "")),
                            "p2": normalize_phone(str(body.get("phone2") or "")),
                            "ce": str(body.get("contactEmail") or "").strip(),
                        },
                        tx_id=tx,
                    )
                    db.execute(
                        "UPDATE teachers SET last_name = :ln, first_name = :fn, teacher_number = :num WHERE user_id = :uid",
                        {"uid": target_uid, "ln": last_name, "fn": first_name, "num": number},
                        tx_id=tx,
                    )

            return 200, {
                "user": {
                    "id": target_uid,
                    "email": primary_email,
                    "role": new_role,
                    "displayName": display_name if is_admin(new_role) else f"{last_name} {first_name}",
                    "number": None if is_admin(new_role) else number,
                    "institutionCode": inst_code,
                    "institutionName": inst_name,
                    "enrollmentStatus": "enrolled" if is_student(new_role) else None,
                }
            }

        # GET /users/{id}/profile
        if len(parts) == 3 and parts[2] == "profile" and method == "GET":
            user_row = db.query_one(
                f"""
                SELECT u.user_id, u.email, u.role, u.display_name,
                       u.institution_code, i.name AS institution_name,
                       ({_ENROLLMENT_STATUS_EXPR}) AS enrollment_status
                FROM users u
                LEFT JOIN institutions i ON i.institution_code = u.institution_code
                LEFT JOIN student_registrations sr ON sr.user_id = u.user_id
                WHERE u.user_id = :uid
                LIMIT 1
                """,
                {"uid": target_uid, "today_jst": _today_jst()},
            )
            if not user_row:
                raise ApiError(404, "INVALID_CREDENTIALS", "ユーザーが見つかりません")
            user = _load_app_user(user_row)
            email_rows = db.query(
                "SELECT kind, email FROM user_emails WHERE user_id = :uid ORDER BY sort_order ASC",
                {"uid": target_uid},
            )
            emails = [{"kind": r["kind"], "address": r["email"]} for r in email_rows]
            if is_admin(user["role"]):
                m = db.query_one(
                    "SELECT * FROM admin_masters WHERE user_id = :uid LIMIT 1",
                    {"uid": target_uid},
                ) or {}
                return 200, {
                    "profile": {
                        "user": user,
                        "gender": m.get("gender") or "",
                        "address": m.get("address") or "",
                        "birthDate": m.get("birth_date") or "",
                        "phone1": m.get("phone1") or "",
                        "phone2": m.get("phone2") or "",
                        "emails": emails,
                    }
                }

            tbl = "student_masters" if is_student(user["role"]) else "teacher_masters"
            m = db.query_one(f"SELECT * FROM {tbl} WHERE user_id = :uid LIMIT 1", {"uid": target_uid}) or {}
            course_ids = _load_student_course_ids(target_uid) if is_student(user["role"]) else []
            return 200, {
                "profile": {
                    "user": user,
                    "lastName": m.get("last_name") or "",
                    "firstName": m.get("first_name") or "",
                    "lastNameKana": m.get("last_name_kana") or "",
                    "firstNameKana": m.get("first_name_kana") or "",
                    "gender": m.get("gender") or "",
                    "address": m.get("address") or "",
                    "birthDate": m.get("birth_date") or "",
                    "phone1": m.get("phone1") or "",
                    "phone2": m.get("phone2") or "",
                    "courseIds": course_ids,
                    "emails": emails,
                }
            }

        # GET /users/{id}/icon
        if len(parts) == 3 and parts[2] == "icon" and method == "GET":
            row = db.query_one("SELECT s3_key FROM user_icons WHERE user_id = :uid LIMIT 1", {"uid": target_uid})
            if not row:
                return 200, {"downloadUrl": None}
            return 200, {"downloadUrl": s3_media.presign_get(row["s3_key"])}

        # POST /users/{id}/icon/presign
        if len(parts) == 4 and parts[2] == "icon" and parts[3] == "presign" and method == "POST":
            if caller["user_id"] != target_uid and not is_admin(caller["role"]):
                raise ApiError(403, "USER_PERMISSION_DENIED", "他ユーザーのアイコンは変更できません")
            size = int(body.get("size") or 0)
            if size <= 0 or size > MAX_IMAGE_BYTES:
                raise ApiError(400, "INVALID_USER_INPUT", "画像サイズが不正です")
            key = f"icons/users/{target_uid}.png"
            return 200, {"uploadUrl": s3_media.presign_put(key, "image/png"), "s3Key": key}

        # PUT /users/{id}/icon
        if len(parts) == 3 and parts[2] == "icon" and method == "PUT":
            if caller["user_id"] != target_uid and not is_admin(caller["role"]):
                raise ApiError(403, "USER_PERMISSION_DENIED", "他ユーザーのアイコンは変更できません")
            key = s3_media.validate_s3_key(str(body.get("s3Key") or ""), f"icons/users/{target_uid}")
            meta = s3_media.head_object(key)
            if not meta or int(meta.get("ContentLength", 0)) <= 0:
                raise ApiError(400, "INVALID_USER_INPUT", "アップロードされた画像が見つかりません")
            db.execute(
                """
                INSERT INTO user_icons (user_id, s3_key, updated_at)
                VALUES (:uid, :key, CAST(:now AS TIMESTAMPTZ))
                ON CONFLICT (user_id) DO UPDATE SET s3_key = EXCLUDED.s3_key, updated_at = EXCLUDED.updated_at
                """,
                {"uid": target_uid, "key": key, "now": auth_jwt.now_iso()},
            )
            return 200, {"ok": True}

        # DELETE /users/{id}/icon
        if len(parts) == 3 and parts[2] == "icon" and method == "DELETE":
            if caller["user_id"] != target_uid and not is_admin(caller["role"]):
                raise ApiError(403, "USER_PERMISSION_DENIED", "他ユーザーのアイコンは削除できません")
            row = db.query_one("SELECT s3_key FROM user_icons WHERE user_id = :uid LIMIT 1", {"uid": target_uid})
            db.execute("DELETE FROM user_icons WHERE user_id = :uid", {"uid": target_uid})
            if row:
                s3_media.delete_object(row["s3_key"])
            return 200, {"ok": True}

    return None
