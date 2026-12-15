"""Shared domain rules, role permissions, and normalizers matching Flutter models."""

from __future__ import annotations

import re
import time
import uuid
from typing import Any

from errors import ApiError

ROLE_LEVEL: dict[str, int] = {
    "admin": 1000,
    "teacher_senior": 490,
    "teacher": 460,
    "teacher_career": 430,
    "teacher_clerk": 400,
    "teacher_publicity": 370,
    "student": 200,
}

TEACHER_ROLES = frozenset({
    "teacher_senior",
    "teacher",
    "teacher_career",
    "teacher_clerk",
    "teacher_publicity",
})

CREATABLE_ROLES: dict[str, frozenset[str]] = {
    "admin": TEACHER_ROLES | {"student", "admin"},
    "teacher_senior": frozenset({"teacher", "teacher_career", "teacher_clerk", "teacher_publicity"}),
    "teacher": frozenset({"student"}),
    "teacher_career": frozenset(),
    "teacher_clerk": frozenset(),
    "teacher_publicity": frozenset(),
    "student": frozenset(),
}

ALLOWED_IMAGE_MIMES = frozenset({"image/png", "image/jpeg", "image/gif", "image/webp"})
MAX_IMAGE_BYTES = 5 * 1024 * 1024
MAX_CHAT_FILE_BYTES = 20 * 1024 * 1024
MAX_CLASS_FILE_BYTES = 50 * 1024 * 1024
MAX_POST_IMAGES = 4
MAX_CHAT_GROUP_MEMBERS = 50
MIN_CHAT_GROUP_MEMBERS_AFTER_REMOVAL = 2
CLASS_REACTION_EMOJIS = ("👍", "❤️", "😊", "🎉", "👀")
CLASS_POST_TAGS = ("important", "deadline")
MAX_ADMIN_USERS = 3


def is_admin(role: str) -> bool:
    return role == "admin"


def is_student(role: str) -> bool:
    return role == "student"


def is_teacher(role: str) -> bool:
    return role in TEACHER_ROLES


def is_staff(role: str) -> bool:
    return role != "student"


def can_create_role(creator_role: str, target_role: str) -> bool:
    return target_role in CREATABLE_ROLES.get(creator_role, frozenset())


def can_change_role(actor_role: str, current_role: str, target_role: str) -> bool:
    if current_role not in ROLE_LEVEL or target_role not in ROLE_LEVEL:
        return False
    if current_role == "student" or target_role == "student":
        return False
    actor_level = ROLE_LEVEL.get(actor_role, 0)
    return (
        actor_level > ROLE_LEVEL[current_role]
        and actor_level > ROLE_LEVEL[target_role]
    )


def can_manage_class(created_by: str | None, actor_id: str | None, actor_role: str | None) -> bool:
    if actor_role is None:
        return True
    if is_admin(actor_role):
        return True
    if not is_teacher(actor_role):
        return False
    return created_by is None or created_by == actor_id


def can_manage_classroom_content(
    owner_id: str,
    owner_role: str,
    actor_id: str,
    actor_role: str,
) -> bool:
    if not owner_id:
        return False
    if owner_id == actor_id:
        return True
    return ROLE_LEVEL.get(actor_role, 0) > ROLE_LEVEL.get(owner_role, 0)


def mask_email(email: str) -> str:
    parts = email.split("@", 1)
    if len(parts) != 2:
        return "***"
    local, domain = parts
    if len(local) <= 2:
        masked_local = local[:1] + "***"
    else:
        masked_local = local[:2] + "***" + local[-1]
    return f"{masked_local}@{domain}"


def normalize_kana(value: str) -> str:
    """Convert katakana to hiragana and strip whitespace."""
    out: list[str] = []
    for ch in value.strip():
        code = ord(ch)
        if 0x30A1 <= code <= 0x30F6:
            out.append(chr(code - 0x60))
        else:
            out.append(ch)
    return "".join(out)


def normalize_phone(value: str) -> str:
    return re.sub(r"[-\sー−]", "", value.strip())


def encode_extra_grades(grades: list[int]) -> str:
    unique = sorted({int(g) for g in grades})
    return ",".join(str(g) for g in unique)


def decode_extra_grades(value: str | None) -> list[int]:
    if not value or not value.strip():
        return []
    result: list[int] = []
    for part in value.split(","):
        part = part.strip()
        if part.isdigit():
            result.append(int(part))
    return sorted(result)


def encode_post_tags(tags: list[str]) -> str:
    present = set(tags)
    return ",".join(t for t in CLASS_POST_TAGS if t in present)


def decode_post_tags(value: str | None) -> list[str]:
    if not value:
        return []
    present = {p.strip() for p in value.split(",") if p.strip()}
    return [t for t in CLASS_POST_TAGS if t in present]


def new_id(prefix: str) -> str:
    return f"{prefix}-{int(time.time() * 1_000_000)}-{uuid.uuid4().hex[:6]}"


def display_name_from_row(row: dict[str, Any]) -> str:
    s_last = row.get("student_last_name") or row.get("s_last")
    s_first = row.get("student_first_name") or row.get("s_first")
    if s_last is not None and s_first is not None:
        return f"{s_last} {s_first}".strip()
    t_last = row.get("teacher_last_name") or row.get("t_last")
    t_first = row.get("teacher_first_name") or row.get("t_first")
    if t_last is not None and t_first is not None:
        return f"{t_last} {t_first}".strip()
    return str(row.get("email") or "")


def require_str(body: dict[str, Any], key: str, allow_empty: bool = False) -> str:
    val = body.get(key)
    if not isinstance(val, str):
        raise ApiError(400, "INVALID_INPUT", f"'{key}' must be a string")
    if not allow_empty and not val.strip():
        raise ApiError(400, "INVALID_INPUT", f"'{key}' is required")
    return val


def parse_path_int(raw: str, name: str = "id") -> int:
    try:
        return int(raw)
    except (TypeError, ValueError) as exc:
        raise ApiError(400, "INVALID_INPUT", f"'{name}' must be an integer") from exc
