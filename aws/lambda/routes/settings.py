"""Settings routes (ApiAcademicConfigStore, ApiTimetablePeriodConfigStore & ApiAttendanceConfigStore)."""

from __future__ import annotations

import json
from typing import Any

import db
from errors import ApiError
from routes.common import is_admin

ACADEMIC_CONFIG_KEY = "academic_config"
TIMETABLE_CONFIG_KEY = "timetable_config"
ATTENDANCE_CONFIG_KEY = "attendance_config"
MAX_ACADEMIC_TERMS = 6
MAX_ACADEMIC_GRADES = 12
COMMON_GRADE_LABEL = "共通"
MAX_TIMETABLE_PERIODS = 8
MIN_ATTENDANCE_RULE_COUNT = 1
MAX_ATTENDANCE_RULE_COUNT = 99
MIN_ATTENDANCE_NOTICE_LIMIT_MINUTES = 0
MAX_ATTENDANCE_NOTICE_LIMIT_MINUTES = 180
DEFAULT_ATTENDANCE_CONFIG: dict[str, int] = {
    "lateEarlyPerShortage": 3,
    "shortagePerAbsence": 3,
    "lateLimitMinutes": 30,
    "earlyLeaveLimitMinutes": 30,
}
DEFAULT_TIMETABLE_PERIODS: tuple[dict[str, int], ...] = (
    {"period": 1, "startMinute": 540, "endMinute": 630},
    {"period": 2, "startMinute": 640, "endMinute": 730},
    {"period": 3, "startMinute": 780, "endMinute": 870},
    {"period": 4, "startMinute": 880, "endMinute": 970},
    {"period": 5, "startMinute": 980, "endMinute": 1070},
)


def _parse_academic_config(body: dict[str, Any]) -> dict[str, Any]:
    raw_terms = body.get("terms")
    raw_grades = body.get("grades")
    if not isinstance(raw_terms, list):
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期の一覧（terms）が不正です")
    if not raw_terms:
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期を1つ以上登録してください")
    if len(raw_terms) > MAX_ACADEMIC_TERMS:
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", f"学期は{MAX_ACADEMIC_TERMS}個まで登録できます")

    terms: list[dict[str, str]] = []
    seen_ids: set[str] = set()
    seen_labels: set[str] = set()
    for item in raw_terms:
        if not isinstance(item, dict):
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期の形式が不正です")
        raw_id = item.get("id")
        raw_label = item.get("label")
        if not isinstance(raw_id, str) or not isinstance(raw_label, str):
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期のキーと名前は文字列で入力してください")
        tid = raw_id.strip()
        label = raw_label.strip()
        if not tid:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期のキーが空です")
        if tid in seen_ids:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期のキーが重複しています")
        if not label:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学期の名前を入力してください")
        if label in seen_labels:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", f"「{label}」が重複しています")
        seen_ids.add(tid)
        seen_labels.add(label)
        terms.append({"id": tid, "label": label})

    if not isinstance(raw_grades, dict):
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学年の設定（grades）が不正です")
    raw_grade_labels = raw_grades.get("labels")
    if not isinstance(raw_grade_labels, list):
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学年名の一覧（grades.labels）が不正です")
    if not raw_grade_labels:
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学年を1つ以上登録してください")
    if len(raw_grade_labels) > MAX_ACADEMIC_GRADES:
        raise ApiError(400, "INVALID_ACADEMIC_CONFIG", f"学年は{MAX_ACADEMIC_GRADES}個まで登録できます")

    grade_labels: list[str] = []
    seen_grade_names: set[str] = {COMMON_GRADE_LABEL}
    for raw_label in raw_grade_labels:
        if not isinstance(raw_label, str):
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学年の名前は文字列で入力してください")
        name = raw_label.strip()
        if not name:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", "学年の名前を入力してください")
        if name in seen_grade_names:
            raise ApiError(400, "INVALID_ACADEMIC_CONFIG", f"学年の名前「{name}」が重複しています")
        seen_grade_names.add(name)
        grade_labels.append(name)

    return {
        "terms": terms,
        "grades": {
            "count": len(grade_labels),
            "labels": grade_labels,
        },
    }


def _default_timetable_config() -> dict[str, Any]:
    return {"periods": [dict(item) for item in DEFAULT_TIMETABLE_PERIODS]}


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _parse_timetable_config(body: dict[str, Any]) -> dict[str, Any]:
    raw_periods = body.get("periods")
    if not isinstance(raw_periods, list):
        raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "時限の一覧（periods）が不正です")
    if not raw_periods or len(raw_periods) > MAX_TIMETABLE_PERIODS:
        raise ApiError(
            400,
            "INVALID_TIMETABLE_CONFIG",
            f"時限数は1〜{MAX_TIMETABLE_PERIODS}の範囲で設定してください",
        )

    periods: list[dict[str, int]] = []
    previous_end = 0
    for index, item in enumerate(raw_periods, start=1):
        if not isinstance(item, dict):
            raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "時限の形式が不正です")
        raw_period = item.get("period")
        start_minute = item.get("startMinute")
        end_minute = item.get("endMinute")
        if not _is_int(raw_period) or raw_period != index:
            raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "時限番号が連番ではありません")
        if not _is_int(start_minute) or not _is_int(end_minute):
            raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "各時限の開始・終了時刻を正しく設定してください")
        if start_minute < 0 or start_minute >= 1440 or end_minute <= start_minute or end_minute > 1440:
            raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "各時限の開始・終了時刻を正しく設定してください")
        if start_minute < previous_end:
            raise ApiError(400, "INVALID_TIMETABLE_CONFIG", "時限の時間帯が重ならないように設定してください")
        previous_end = end_minute
        periods.append(
            {
                "period": index,
                "startMinute": start_minute,
                "endMinute": end_minute,
            }
        )

    return {"periods": periods}


def load_timetable_config(tx_id: str | None = None) -> dict[str, Any]:
    row = db.query_one(
        "SELECT value FROM app_config WHERE key = :key LIMIT 1",
        {"key": TIMETABLE_CONFIG_KEY},
        tx_id=tx_id,
    )
    if not row or not row.get("value"):
        return _default_timetable_config()
    try:
        parsed = json.loads(row["value"])
    except (TypeError, json.JSONDecodeError):
        return _default_timetable_config()
    if not isinstance(parsed, dict):
        return _default_timetable_config()
    try:
        return _parse_timetable_config(parsed)
    except ApiError:
        return _default_timetable_config()


def get_timetable_period_count(tx_id: str | None = None) -> int:
    return len(load_timetable_config(tx_id=tx_id)["periods"])


def _default_attendance_config() -> dict[str, int]:
    return dict(DEFAULT_ATTENDANCE_CONFIG)


def _parse_attendance_config(body: dict[str, Any]) -> dict[str, int]:
    late_early = body.get("lateEarlyPerShortage")
    shortage = body.get("shortagePerAbsence")
    late_limit = body.get("lateLimitMinutes")
    early_limit = body.get("earlyLeaveLimitMinutes")

    if (
        not _is_int(late_early)
        or late_early < MIN_ATTENDANCE_RULE_COUNT
        or late_early > MAX_ATTENDANCE_RULE_COUNT
    ):
        raise ApiError(
            400,
            "INVALID_ATTENDANCE_CONFIG",
            f"遅刻・早退の換算回数は{MIN_ATTENDANCE_RULE_COUNT}〜{MAX_ATTENDANCE_RULE_COUNT}の整数で設定してください",
        )
    if (
        not _is_int(shortage)
        or shortage < MIN_ATTENDANCE_RULE_COUNT
        or shortage > MAX_ATTENDANCE_RULE_COUNT
    ):
        raise ApiError(
            400,
            "INVALID_ATTENDANCE_CONFIG",
            f"欠課の換算回数は{MIN_ATTENDANCE_RULE_COUNT}〜{MAX_ATTENDANCE_RULE_COUNT}の整数で設定してください",
        )
    if (
        not _is_int(late_limit)
        or late_limit < MIN_ATTENDANCE_NOTICE_LIMIT_MINUTES
        or late_limit > MAX_ATTENDANCE_NOTICE_LIMIT_MINUTES
    ):
        raise ApiError(
            400,
            "INVALID_ATTENDANCE_CONFIG",
            f"遅刻の上限時間は{MIN_ATTENDANCE_NOTICE_LIMIT_MINUTES}〜{MAX_ATTENDANCE_NOTICE_LIMIT_MINUTES}分の整数で設定してください",
        )
    if (
        not _is_int(early_limit)
        or early_limit < MIN_ATTENDANCE_NOTICE_LIMIT_MINUTES
        or early_limit > MAX_ATTENDANCE_NOTICE_LIMIT_MINUTES
    ):
        raise ApiError(
            400,
            "INVALID_ATTENDANCE_CONFIG",
            f"早退の上限時間は{MIN_ATTENDANCE_NOTICE_LIMIT_MINUTES}〜{MAX_ATTENDANCE_NOTICE_LIMIT_MINUTES}分の整数で設定してください",
        )

    return {
        "lateEarlyPerShortage": late_early,
        "shortagePerAbsence": shortage,
        "lateLimitMinutes": late_limit,
        "earlyLeaveLimitMinutes": early_limit,
    }


def load_attendance_config(tx_id: str | None = None) -> dict[str, int]:
    row = db.query_one(
        "SELECT value FROM app_config WHERE key = :key LIMIT 1",
        {"key": ATTENDANCE_CONFIG_KEY},
        tx_id=tx_id,
    )
    if not row or not row.get("value"):
        return _default_attendance_config()
    try:
        parsed = json.loads(row["value"])
    except (TypeError, json.JSONDecodeError):
        return _default_attendance_config()
    if not isinstance(parsed, dict):
        return _default_attendance_config()
    merged = {**_default_attendance_config(), **parsed}
    try:
        return _parse_attendance_config(merged)
    except ApiError:
        return _default_attendance_config()


def handle(
    method: str,
    path: str,
    body: dict[str, Any],
    query: dict[str, str],
    caller: dict[str, Any] | None,
) -> tuple[int, Any] | None:
    if path == "/settings/academic":
        assert caller is not None

        if method == "GET":
            row = db.query_one(
                "SELECT value FROM app_config WHERE key = :key LIMIT 1",
                {"key": ACADEMIC_CONFIG_KEY},
            )
            if not row or not row.get("value"):
                raise ApiError(404, "ACADEMIC_CONFIG_NOT_FOUND", "学期・学年の設定がまだ保存されていません")
            try:
                parsed = json.loads(row["value"])
            except (TypeError, json.JSONDecodeError) as exc:
                raise ApiError(404, "ACADEMIC_CONFIG_NOT_FOUND", "学期・学年の設定がまだ保存されていません") from exc
            if not isinstance(parsed, dict):
                raise ApiError(404, "ACADEMIC_CONFIG_NOT_FOUND", "学期・学年の設定がまだ保存されていません")
            return 200, parsed

        if method == "PUT":
            if not is_admin(caller["role"]):
                raise ApiError(403, "SETTINGS_PERMISSION_DENIED", "学期・学年の設定を変更できるのは管理者のみです")
            normalized = _parse_academic_config(body)
            encoded = json.dumps(normalized, ensure_ascii=False)
            db.execute(
                """
                INSERT INTO app_config (key, value, updated_at)
                VALUES (:key, :val, NOW())
                ON CONFLICT (key) DO UPDATE
                  SET value = EXCLUDED.value, updated_at = NOW()
                """,
                {"key": ACADEMIC_CONFIG_KEY, "val": encoded},
            )
            return 200, {"ok": True, **normalized}

        return None

    if path == "/settings/timetable":
        assert caller is not None

        if method == "GET":
            return 200, load_timetable_config()

        if method == "PUT":
            if not is_admin(caller["role"]):
                raise ApiError(403, "SETTINGS_PERMISSION_DENIED", "時間割の設定を変更できるのは管理者のみです")
            normalized = _parse_timetable_config(body)
            encoded = json.dumps(normalized, ensure_ascii=False)
            db.execute(
                """
                INSERT INTO app_config (key, value, updated_at)
                VALUES (:key, :val, NOW())
                ON CONFLICT (key) DO UPDATE
                  SET value = EXCLUDED.value, updated_at = NOW()
                """,
                {"key": TIMETABLE_CONFIG_KEY, "val": encoded},
            )
            return 200, {"ok": True, **normalized}

        return None

    if path == "/settings/attendance":
        assert caller is not None

        if method == "GET":
            return 200, load_attendance_config()

        if method == "PUT":
            if not is_admin(caller["role"]):
                raise ApiError(403, "SETTINGS_PERMISSION_DENIED", "出席設定を変更できるのは管理者のみです")
            normalized = _parse_attendance_config(body)
            encoded = json.dumps(normalized, ensure_ascii=False)
            db.execute(
                """
                INSERT INTO app_config (key, value, updated_at)
                VALUES (:key, :val, NOW())
                ON CONFLICT (key) DO UPDATE
                  SET value = EXCLUDED.value, updated_at = NOW()
                """,
                {"key": ATTENDANCE_CONFIG_KEY, "val": encoded},
            )
            return 200, {"ok": True, **normalized}

        return None

    return None
