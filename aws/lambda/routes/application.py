"""Student Application & multi-step approval routes (ApplicationRepository)."""

from __future__ import annotations

import datetime as dt
import re
import time
from typing import Any

import auth_jwt
import db
from errors import ApiError
from routes import settings as settings_routes
from routes.common import ROLE_LEVEL, is_admin, is_student

_ATTENDANCE_NOTICE_TYPES = frozenset({"absence", "late", "early_leave"})
_STUDENT_STATUS_APP_TYPES = frozenset({"leave_of_absence", "return_to_school", "withdrawal"})
_AUTO_FINAL_COMMENT = "教員（上位）による最終承認（他に上位教員不在のため自動確定）"
_MAX_ABSENCE_SYNC_DAYS = 30
_MAX_RECORD_NOTE_LENGTH = 500
_TIME_RE = re.compile(r"^(\d{1,2}):(\d{2})(?::\d{2})?$")
_FULLWIDTH_DIGITS = str.maketrans("０１２３４５６７８９", "0123456789")

_DETAIL_SPECS: dict[str, tuple[str, dict[str, str], dict[str, Any]]] = {
    "absence": (
        "attendance_notices",
        {"absenceDate": "target_date", "reason": "reason_detail"},
        {"notice_kind": "absence"},
    ),
    "late": (
        "attendance_notices",
        {"lateDate": "target_date", "lateArrival": "notice_time", "reason": "reason_detail"},
        {"notice_kind": "late"},
    ),
    "early_leave": (
        "attendance_notices",
        {"earlyLeaveDate": "target_date", "earlyLeaveTime": "notice_time", "reason": "reason_detail"},
        {"notice_kind": "early_leave"},
    ),
    "classroom": (
        "classroom_requests",
        {"classroomId": "classroom_id", "usageDate": "usage_date", "purpose": "activity"},
        {},
    ),
    "certificate": (
        "certificate_requests",
        {"jobNumber": "job_number", "companyName": "company_name", "requiredDocuments": "notes"},
        {},
    ),
    "commuting_pass": (
        "student_discount_requests",
        {
            "ticketType": "ticket_type",
            "route": "route",
            "periodStart": "period_start",
            "periodEnd": "period_end",
            "ticketCount": "ticket_count",
            "purpose": "purpose",
        },
        {},
    ),
    "company_event": (
        "company_event_requests",
        {
            "jobNumber": "job_number",
            "companyName": "company_name",
            "desiredJob": "desired_job",
            "purpose": "desired_content",
            "implementationDate": "event_date",
            "documents": "documents",
            "notes": "notes",
        },
        {},
    ),
    "bicycle": ("bicycle_registrations", {}, {}),
    "name_tag": ("name_tag_reissue_requests", {}, {}),
}

_DETAIL_TABLES = (
    "attendance_notices",
    "classroom_requests",
    "certificate_requests",
    "student_discount_requests",
    "company_event_requests",
    "bicycle_registrations",
    "name_tag_reissue_requests",
    "application_extra_fields",
)


_DATE_RE = re.compile(r"^(\d{4})-(\d{2})-(\d{2})$")


def _is_real_date(value: str) -> bool:
    match = _DATE_RE.match(value)
    if not match:
        return False
    year, month, day = int(match.group(1)), int(match.group(2)), int(match.group(3))
    if not (2000 <= year <= 2100):
        return False
    try:
        dt.date(year, month, day)
        return True
    except ValueError:
        return False


def _parse_slot_int(value: Any) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        stripped = value.strip()
        if stripped.lstrip("-").isdigit():
            return int(stripped)
    return None


def _slot_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "classroomId": row["classroom_id"],
        "usageDate": row["usage_date"],
        "startMinute": int(row["start_minute"]),
        "endMinute": int(row["end_minute"]),
    }


def _slots_overlap(a: dict[str, Any], b: dict[str, Any]) -> bool:
    return (
        a["classroom_id"] == b["classroom_id"]
        and a["usage_date"] == b["usage_date"]
        and a["start_minute"] < b["end_minute"]
        and a["end_minute"] > b["start_minute"]
    )


def _minute(payload: dict[str, str], minute_key: str, hour_key: str) -> int | None:
    raw_min = payload.get(minute_key)
    if raw_min is not None and str(raw_min).strip().lstrip("-").isdigit():
        return int(raw_min)
    raw_hr = payload.get(hour_key)
    if raw_hr is not None and str(raw_hr).strip().lstrip("-").isdigit():
        return int(raw_hr) * 60
    return None


def _write_details(tx_id: str, app_id: str, app_type: str, payload: dict[str, str]) -> None:
    for tbl in _DETAIL_TABLES:
        db.execute(f"DELETE FROM {tbl} WHERE application_id = :id", {"id": app_id}, tx_id=tx_id)

    used: set[str] = set()
    spec = _DETAIL_SPECS.get(app_type)
    if spec is not None:
        table, columns, fixed = spec
        row: dict[str, Any] = {"application_id": app_id, **fixed}
        for key, col in columns.items():
            if key in payload and payload[key] is not None:
                row[col] = payload[key]
                used.add(key)
        if app_type == "classroom":
            start = _minute(payload, "startMinute", "startHour")
            end = _minute(payload, "endMinute", "endHour")
            if start is not None:
                row["start_minute"] = start
            if end is not None:
                row["end_minute"] = end
            used.update({"startMinute", "endMinute"})

        cols = list(row.keys())
        col_sql = ", ".join(cols)
        val_sql = ", ".join(f":{c}" for c in cols)
        db.execute(f"INSERT INTO {table} ({col_sql}) VALUES ({val_sql})", row, tx_id=tx_id)

    for k, v in payload.items():
        if k in used:
            continue
        db.execute(
            """
            INSERT INTO application_extra_fields (application_id, field_key, field_value)
            VALUES (:id, :k, :v)
            """,
            {"id": app_id, "k": k, "v": str(v)},
            tx_id=tx_id,
        )


def _read_details(app_id: str, app_type: str, tx_id: str | None = None) -> dict[str, str]:
    payload: dict[str, str] = {}
    extras = db.query(
        "SELECT field_key, field_value FROM application_extra_fields WHERE application_id = :id ORDER BY sort_order ASC",
        {"id": app_id},
        tx_id=tx_id,
    )
    for r in extras:
        payload[r["field_key"]] = r["field_value"]

    spec = _DETAIL_SPECS.get(app_type)
    if not spec:
        return payload
    table, columns, _ = spec
    row = db.query_one(f"SELECT * FROM {table} WHERE application_id = :id LIMIT 1", {"id": app_id}, tx_id=tx_id)
    if not row:
        return payload
    for key, col in columns.items():
        val = row.get(col)
        if val is not None:
            payload[key] = str(val)
    if app_type == "classroom":
        if row.get("start_minute") is not None:
            payload["startMinute"] = str(row["start_minute"])
        if row.get("end_minute") is not None:
            payload["endMinute"] = str(row["end_minute"])
    return payload


def _hydrate_application(row: dict[str, Any], tx_id: str | None = None) -> dict[str, Any]:
    app_id = row["application_id"]
    app_type = row["type_id"]
    revision = int(row["revision"])
    status = row["status"]
    approved_steps = int(row["approved_steps"])

    payload = _read_details(app_id, app_type, tx_id=tx_id)
    review = db.query_one(
        """
        SELECT actor_user_id, recorded_at, comment
        FROM application_history
        WHERE application_id = :id AND revision = :rev AND action IN ('approve', 'reject')
        ORDER BY history_id DESC LIMIT 1
        """,
        {"id": app_id, "rev": revision},
        tx_id=tx_id,
    )

    next_roles: list[str] | None = None
    if status == "pending":
        role_rows = db.query(
            """
            SELECT role_id FROM approval_route_steps
            WHERE type_id = :t AND route_version = :v AND step = :s
            """,
            {"t": app_type, "v": int(row["route_version"]), "s": approved_steps + 1},
            tx_id=tx_id,
        )
        next_roles = [r["role_id"] for r in role_rows]

    approvals = db.query(
        "SELECT approver_user_id FROM application_approvals WHERE application_id = :id ORDER BY step ASC",
        {"id": app_id},
        tx_id=tx_id,
    )

    return {
        "id": app_id,
        "applicantUserId": row["applicant_user_id"],
        "type": app_type,
        "payload": payload,
        "status": status,
        "submittedAt": row.get("submitted_at") or row["created_at"],
        "updatedAt": row["updated_at"],
        "reviewerUserId": review["actor_user_id"] if review else None,
        "reviewedAt": review["recorded_at"] if review else None,
        "rejectionReason": (review.get("comment") or "") if (status == "rejected" and review) else "",
        "approvedSteps": approved_steps,
        "requiredSteps": int(row["required_steps"]),
        "revision": revision,
        "nextStepRoleIds": next_roles,
        "approverUserIds": [a["approver_user_id"] for a in approvals],
    }


def _ensure_classroom_slot(tx_id: str, payload: dict[str, str], app_id: str) -> None:
    classroom_id = payload.get("classroomId")
    if classroom_id is None:
        return
    usage_date = payload.get("usageDate") or ""
    start = _minute(payload, "startMinute", "startHour")
    end = _minute(payload, "endMinute", "endHour")
    if not _is_real_date(usage_date) or start is None or end is None or start < 0 or end > 24 * 60 or end <= start:
        raise ApiError(400, "APPLICATION_PERMISSION", "教室使用日時と時間帯を正しく入力してください")
    room = db.query_one(
        "SELECT classroom_id FROM application_classrooms WHERE classroom_id = :cid AND enabled = TRUE LIMIT 1",
        {"cid": classroom_id},
        tx_id=tx_id,
    )
    if not room:
        raise ApiError(400, "APPLICATION_PERMISSION", "利用できる教室を選択してください")
    blocked = db.query_one(
        """
        SELECT 1 FROM classroom_blocked_slots
        WHERE classroom_id = :cid AND usage_date = :ud
          AND start_minute < :end_m AND end_minute > :start_m
        LIMIT 1
        """,
        {"cid": classroom_id, "ud": usage_date, "end_m": end, "start_m": start},
        tx_id=tx_id,
    )
    if blocked:
        raise ApiError(409, "APPLICATION_PERMISSION", "指定した教室の時間帯は使用禁止に設定されています")
    conflict = db.query_one(
        """
        SELECT 1 FROM classroom_requests c
        JOIN applications a ON a.application_id = c.application_id
        WHERE a.type_id = 'classroom' AND a.status = 'approved'
          AND a.application_id <> :aid AND c.classroom_id = :cid AND c.usage_date = :ud
          AND c.start_minute < :end_m AND c.end_minute > :start_m
        LIMIT 1
        """,
        {"aid": app_id, "cid": classroom_id, "ud": usage_date, "end_m": end, "start_m": start},
        tx_id=tx_id,
    )
    if conflict:
        raise ApiError(409, "APPLICATION_PERMISSION", "指定した教室の時間帯は予約済みです")


def _can_edit(status: str) -> bool:
    return status in ("draft", "pending", "rejected")


def _parse_hhmm_minutes(value: str | None) -> int | None:
    if not value:
        return None
    match = _TIME_RE.match(str(value).strip())
    if not match:
        return None
    hour, minute = int(match.group(1)), int(match.group(2))
    if not (0 <= hour <= 23 and 0 <= minute <= 59):
        return None
    return hour * 60 + minute


def _parse_absence_days(raw: str | None) -> int:
    if not raw:
        return 1
    normalized = str(raw).translate(_FULLWIDTH_DIGITS)
    match = re.search(r"(\d+)", normalized)
    if not match:
        return 1
    days = int(match.group(1))
    if days < 1:
        return 1
    return min(days, _MAX_ABSENCE_SYNC_DAYS)


def _is_cancelled_notice(notice: str | None) -> bool:
    if not notice:
        return False
    for line in str(notice).splitlines():
        trimmed = line.strip()
        if trimmed == "【状態:休講】" or trimmed.startswith("休講"):
            return True
    return False


def _classify_late_period(
    arrival_min: int,
    start_min: int,
    end_min: int,
    late_limit_min: int,
) -> str | None:
    if arrival_min <= start_min:
        return None
    if arrival_min < end_min and arrival_min - start_min <= late_limit_min:
        return "late"
    return "shortage"


def _classify_early_leave_period(
    leave_min: int,
    start_min: int,
    end_min: int,
    early_limit_min: int,
) -> str | None:
    if leave_min >= end_min:
        return None
    if leave_min > start_min and end_min - leave_min <= early_limit_min:
        return "earlyLeave"
    return "shortage"


def _build_attendance_note(app_type: str, payload: dict[str, str]) -> str:
    reason = str(payload.get("reason") or "").strip()
    if app_type == "absence":
        prefix = "欠席届承認"
    elif app_type == "late":
        arrival = str(payload.get("lateArrival") or "").strip()
        prefix = f"遅刻届承認（入室 {arrival}）" if arrival else "遅刻届承認"
    else:
        leave = str(payload.get("earlyLeaveTime") or "").strip()
        prefix = f"早退届承認（退室 {leave}）" if leave else "早退届承認"
    full = f"{prefix}: {reason}" if reason else prefix
    return full[:_MAX_RECORD_NOTE_LENGTH]


def _sync_attendance_for_approved_notice(
    tx_id: str,
    row: dict[str, Any],
    approver_user_id: str,
) -> dict[str, Any]:
    app_type = str(row.get("type_id") or "")
    if app_type not in _ATTENDANCE_NOTICE_TYPES:
        return {"updatedCount": 0}

    app_id = str(row["application_id"])
    student_id = str(row["applicant_user_id"])
    payload = _read_details(app_id, app_type, tx_id=tx_id)

    if app_type == "absence":
        target_date = str(payload.get("absenceDate") or "").strip()
        if not _is_real_date(target_date):
            return {"updatedCount": 0}
        days = _parse_absence_days(payload.get("absenceDays"))
        start_d = dt.date.fromisoformat(target_date)
        target_dates = [(start_d + dt.timedelta(days=i)).isoformat() for i in range(days)]
        notice_min: int | None = None
    elif app_type == "late":
        target_date = str(payload.get("lateDate") or "").strip()
        notice_min = _parse_hhmm_minutes(payload.get("lateArrival"))
        if not _is_real_date(target_date) or notice_min is None:
            return {"updatedCount": 0}
        target_dates = [target_date]
    else:
        target_date = str(payload.get("earlyLeaveDate") or "").strip()
        notice_min = _parse_hhmm_minutes(payload.get("earlyLeaveTime"))
        if not _is_real_date(target_date) or notice_min is None:
            return {"updatedCount": 0}
        target_dates = [target_date]

    class_rows = db.query(
        """
        SELECT class_id FROM class_members
        WHERE user_id = :uid
        ORDER BY added_at ASC, class_id ASC
        """,
        {"uid": student_id},
        tx_id=tx_id,
    )
    class_ids = list(dict.fromkeys(str(r["class_id"]) for r in class_rows if r.get("class_id")))
    if not class_ids and row.get("class_id"):
        class_ids = [str(row["class_id"])]
    if not class_ids:
        return {"updatedCount": 0}

    timetable_config = settings_routes.load_timetable_config(tx_id=tx_id)
    attendance_config = settings_routes.load_attendance_config(tx_id=tx_id)
    period_bounds: dict[int, tuple[int, int]] = {
        int(p["period"]): (int(p["startMinute"]), int(p["endMinute"]))
        for p in timetable_config["periods"]
    }
    late_limit_min = int(attendance_config["lateLimitMinutes"])
    early_limit_min = int(attendance_config["earlyLeaveLimitMinutes"])
    note = _build_attendance_note(app_type, payload)

    hr_status = (
        "absent"
        if app_type == "absence"
        else ("late" if app_type == "late" else "earlyLeave")
    )

    updates: list[tuple[str, str, int, str, str]] = []
    for cid in class_ids:
        for date_str in target_dates:
            updates.append((cid, date_str, 0, "HR", hr_status))
            entries = db.query(
                """
                SELECT period, subject_id, notice
                FROM timetable_entries
                WHERE class_id = :cid AND date = :d
                ORDER BY period ASC
                """,
                {"cid": cid, "d": date_str},
                tx_id=tx_id,
            )
            for entry in entries:
                period = int(entry["period"])
                bounds = period_bounds.get(period)
                if bounds is None or _is_cancelled_notice(entry.get("notice")):
                    continue
                subject_id = str(entry.get("subject_id") or "").strip()
                if not subject_id or subject_id == "HR":
                    continue
                if app_type == "absence":
                    status: str | None = "absent"
                elif app_type == "late":
                    assert notice_min is not None
                    status = _classify_late_period(notice_min, bounds[0], bounds[1], late_limit_min)
                else:
                    assert notice_min is not None
                    status = _classify_early_leave_period(notice_min, bounds[0], bounds[1], early_limit_min)
                if status is not None:
                    updates.append((cid, date_str, period, subject_id, status))

    updated_count = 0
    for cid, date_str, period, subject_id, status in updates:
        affected = db.execute(
            """
            INSERT INTO attendance_records (
              class_id, student_id, date, subject_id, period, status, note, recorded_by
            ) VALUES (
              :cid, :sid, :d, :sub, :p, :st, :note, :rec
            )
            ON CONFLICT (class_id, student_id, date, subject_id, period) DO UPDATE SET
              status = EXCLUDED.status,
              note = EXCLUDED.note,
              recorded_by = EXCLUDED.recorded_by
            WHERE attendance_records.status <> 'excused'
            """,
            {
                "cid": cid,
                "sid": student_id,
                "d": date_str,
                "sub": subject_id,
                "p": period,
                "st": status,
                "note": note,
                "rec": approver_user_id,
            },
            tx_id=tx_id,
        )
        updated_count += int(affected or 0)

    return {"updatedCount": updated_count}


def _today_jst() -> str:
    return (auth_jwt.now_utc() + dt.timedelta(hours=9)).strftime("%Y-%m-%d")


def _get_student_enrollment_status(user_id: str, tx_id: str | None = None) -> tuple[str, bool]:
    """Returns (current_status, has_future_on_leave) for a student."""
    today_jst = _today_jst()
    reg = db.query_one(
        "SELECT ended_on, end_reason FROM student_registrations WHERE user_id = :uid LIMIT 1",
        {"uid": user_id},
        tx_id=tx_id,
    )
    if reg and reg.get("ended_on"):
        ended_on = str(reg["ended_on"]).strip()
        if ended_on and ended_on <= today_jst:
            return str(reg.get("end_reason") or "withdrawn"), False

    active = db.query_one(
        """
        SELECT status
        FROM student_status_history
        WHERE user_id = :uid
          AND start_date <= :today
          AND (end_date IS NULL OR end_date > :today)
        ORDER BY start_date DESC
        LIMIT 1
        """,
        {"uid": user_id, "today": today_jst},
        tx_id=tx_id,
    )
    current = str(active["status"]) if active and active.get("status") else "enrolled"

    future_leave = db.query_one(
        """
        SELECT 1 FROM student_status_history
        WHERE user_id = :uid AND status = 'on_leave' AND start_date > :today AND end_date IS NULL
        LIMIT 1
        """,
        {"uid": user_id, "today": today_jst},
        tx_id=tx_id,
    )
    return current, future_leave is not None


def _validate_student_status_application(
    tx_id: str,
    applicant_id: str,
    type_id: str,
    payload: dict[str, str],
) -> None:
    if type_id not in _STUDENT_STATUS_APP_TYPES:
        return
    reason = str(payload.get("reason") or "").strip()
    if not reason:
        raise ApiError(400, "APPLICATION_PERMISSION", "理由を入力してください")

    current_status, has_future_leave = _get_student_enrollment_status(applicant_id, tx_id=tx_id)
    if current_status in ("withdrawn", "graduated", "expelled", "transferred_out"):
        raise ApiError(409, "APPLICATION_PERMISSION", "在籍終了済みのアカウントは申請できません")

    if type_id == "leave_of_absence":
        start = str(payload.get("periodStart") or "").strip()
        end = str(payload.get("periodEnd") or "").strip()
        if not _is_real_date(start) or not _is_real_date(end) or end < start:
            raise ApiError(400, "APPLICATION_PERMISSION", "休学開始日と終了予定日を正しく入力してください")
        if current_status == "on_leave" or has_future_leave:
            raise ApiError(409, "APPLICATION_PERMISSION", "すでに休学中または休学予定のため休学届を提出できません")
    elif type_id == "return_to_school":
        ret_date = str(payload.get("returnDate") or "").strip()
        if not _is_real_date(ret_date):
            raise ApiError(400, "APPLICATION_PERMISSION", "復学希望日を正しく入力してください")
        if current_status != "on_leave" and not has_future_leave:
            raise ApiError(409, "APPLICATION_PERMISSION", "休学中の学生のみ復学届を提出できます")
    elif type_id == "withdrawal":
        w_date = str(payload.get("withdrawalDate") or "").strip()
        if not _is_real_date(w_date):
            raise ApiError(400, "APPLICATION_PERMISSION", "退学希望日を正しく入力してください")


def _sync_student_status_for_approved_application(
    tx_id: str,
    app_row: dict[str, Any],
    payload: dict[str, str],
    now_ts: str,
) -> None:
    type_id = str(app_row.get("type_id") or "")
    if type_id not in _STUDENT_STATUS_APP_TYPES:
        return
    uid = str(app_row["applicant_user_id"])
    reason = str(payload.get("reason") or "").strip()

    if type_id == "leave_of_absence":
        eff = str(payload.get("periodStart") or "").strip() or _today_jst()
        db.execute(
            """
            UPDATE student_status_history
            SET end_date = :eff
            WHERE user_id = :uid AND end_date IS NULL AND start_date <> :eff
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            INSERT INTO student_status_history (user_id, status, start_date, end_date, event_id)
            VALUES (:uid, 'on_leave', :eff, NULL, 'leave')
            ON CONFLICT (user_id, start_date) DO UPDATE
              SET status = EXCLUDED.status, end_date = NULL, event_id = EXCLUDED.event_id
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id, note)
            VALUES (CAST(:now AS TIMESTAMPTZ), :eff, 'leave', :uid, :note)
            """,
            {"now": now_ts, "eff": eff, "uid": uid, "note": reason},
            tx_id=tx_id,
        )
        return

    if type_id == "return_to_school":
        eff = str(payload.get("returnDate") or "").strip() or _today_jst()
        db.execute(
            """
            UPDATE student_status_history
            SET end_date = :eff
            WHERE user_id = :uid AND end_date IS NULL AND start_date <> :eff
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            INSERT INTO student_status_history (user_id, status, start_date, end_date, event_id)
            VALUES (:uid, 'enrolled', :eff, NULL, 'return')
            ON CONFLICT (user_id, start_date) DO UPDATE
              SET status = EXCLUDED.status, end_date = NULL, event_id = EXCLUDED.event_id
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id, note)
            VALUES (CAST(:now AS TIMESTAMPTZ), :eff, 'return', :uid, :note)
            """,
            {"now": now_ts, "eff": eff, "uid": uid, "note": reason},
            tx_id=tx_id,
        )
        return

    if type_id == "withdrawal":
        eff = str(payload.get("withdrawalDate") or "").strip() or _today_jst()
        db.execute(
            """
            INSERT INTO student_registrations (user_id, entered_on, ended_on, end_reason)
            VALUES (:uid, :eff, :eff, 'withdrawn')
            ON CONFLICT (user_id) DO UPDATE
              SET ended_on = EXCLUDED.ended_on, end_reason = EXCLUDED.end_reason
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            UPDATE student_status_history
            SET end_date = :eff
            WHERE user_id = :uid AND end_date IS NULL
            """,
            {"uid": uid, "eff": eff},
            tx_id=tx_id,
        )
        db.execute(
            """
            INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id, note)
            VALUES (CAST(:now AS TIMESTAMPTZ), :eff, 'withdrawn', :uid, :note)
            """,
            {"now": now_ts, "eff": eff, "uid": uid, "note": reason},
            tx_id=tx_id,
        )


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if not path.startswith("/applications"):
        return None
    assert caller is not None

    # Classrooms master
    if path == "/applications/classrooms":
        if method == "GET":
            enabled_only = query.get("enabledOnly", "true").lower() != "false"
            where = "WHERE enabled = TRUE" if enabled_only else ""
            rows = db.query(f"SELECT classroom_id, name, enabled FROM application_classrooms {where} ORDER BY name ASC")
            return 200, {
                "classrooms": [
                    {"id": r["classroom_id"], "name": r["name"], "enabled": bool(r["enabled"])}
                    for r in rows
                ]
            }
        if method == "POST":
            if is_student(caller["role"]):
                raise ApiError(403, "APPLICATION_PERMISSION", "教師以上の権限が必要です")
            name = str(body.get("name") or "").strip()
            if not name:
                raise ApiError(400, "APPLICATION_PERMISSION", "教室名を入力してください")
            cid = f"classroom-{int(time.time() * 1_000_000)}"
            try:
                db.execute(
                    """
                    INSERT INTO application_classrooms (classroom_id, name, enabled, created_at, created_by)
                    VALUES (:id, :name, TRUE, CAST(:now AS TIMESTAMPTZ), :cb)
                    """,
                    {"id": cid, "name": name, "now": auth_jwt.now_iso(), "cb": caller["user_id"]},
                )
            except Exception as exc:
                if db.is_unique_violation(exc):
                    raise ApiError(409, "APPLICATION_PERMISSION", f"教室「{name}」は既に登録されています") from exc
                raise
            return 201, {"classroom": {"id": cid, "name": name, "enabled": True}}

    if path.startswith("/applications/classrooms/") and method == "DELETE":
        if is_student(caller["role"]):
            raise ApiError(403, "APPLICATION_PERMISSION", "教師以上の権限が必要です")
        cid = path.split("/", 3)[3]
        updated = db.execute("UPDATE application_classrooms SET enabled = FALSE WHERE classroom_id = :id", {"id": cid})
        if updated == 0:
            raise ApiError(404, "APPLICATION_PERMISSION", "教室が見つかりません")
        return 200, {"ok": True}

    # Anonymized classroom usage slots & admin blocked slots
    if path == "/applications/classroom-slots":
        if method == "GET":
            approved_rows = db.query(
                """
                SELECT c.classroom_id, c.usage_date, c.start_minute, c.end_minute
                FROM classroom_requests c
                JOIN applications a ON a.application_id = c.application_id
                WHERE a.type_id = 'classroom'
                  AND a.status = 'approved'
                  AND c.classroom_id IS NOT NULL
                  AND c.usage_date IS NOT NULL
                  AND c.start_minute IS NOT NULL
                  AND c.end_minute IS NOT NULL
                  AND c.end_minute > c.start_minute
                ORDER BY c.usage_date ASC, c.start_minute ASC, c.classroom_id ASC
                """
            )
            blocked_rows = db.query(
                """
                SELECT classroom_id, usage_date, start_minute, end_minute
                FROM classroom_blocked_slots
                ORDER BY usage_date ASC, start_minute ASC, classroom_id ASC
                """
            )
            return 200, {
                "approvedSlots": [_slot_json(r) for r in approved_rows],
                "blockedSlots": [_slot_json(r) for r in blocked_rows],
            }

        if method == "PUT":
            if not is_admin(caller["role"]):
                raise ApiError(403, "APPLICATION_PERMISSION", "使用禁止枠を変更できるのは管理者だけです")
            raw_slots = body.get("blockedSlots")
            if not isinstance(raw_slots, list):
                raise ApiError(400, "APPLICATION_PERMISSION", "使用禁止枠の形式が不正です")

            parsed_slots: list[dict[str, Any]] = []
            for item in raw_slots:
                if not isinstance(item, dict):
                    raise ApiError(400, "APPLICATION_PERMISSION", "使用禁止枠の形式が不正です")
                cid = str(item.get("classroomId") or "").strip()
                usage_date = str(item.get("usageDate") or "").strip()
                start = _parse_slot_int(item.get("startMinute"))
                end = _parse_slot_int(item.get("endMinute"))
                if (
                    not cid
                    or not _is_real_date(usage_date)
                    or start is None
                    or end is None
                    or start < 0
                    or end > 24 * 60
                    or end <= start
                ):
                    raise ApiError(400, "APPLICATION_PERMISSION", "教室使用日時と時間帯を正しく入力してください")
                parsed_slots.append({
                    "classroom_id": cid,
                    "usage_date": usage_date,
                    "start_minute": start,
                    "end_minute": end,
                })

            for idx, slot in enumerate(parsed_slots):
                for other in parsed_slots[idx + 1 :]:
                    if _slots_overlap(slot, other):
                        raise ApiError(400, "APPLICATION_PERMISSION", "使用禁止枠の時間帯が重複しています")

            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                for cid in dict.fromkeys(s["classroom_id"] for s in parsed_slots):
                    exists = db.query_one(
                        "SELECT classroom_id FROM application_classrooms WHERE classroom_id = :cid LIMIT 1",
                        {"cid": cid},
                        tx_id=tx,
                    )
                    if not exists:
                        raise ApiError(404, "APPLICATION_PERMISSION", "教室が見つかりません")

                for slot in parsed_slots:
                    conflict = db.query_one(
                        """
                        SELECT 1 FROM classroom_requests c
                        JOIN applications a ON a.application_id = c.application_id
                        WHERE a.type_id = 'classroom' AND a.status = 'approved'
                          AND c.classroom_id = :cid AND c.usage_date = :ud
                          AND c.start_minute < :end_m AND c.end_minute > :start_m
                        LIMIT 1
                        """,
                        {
                            "cid": slot["classroom_id"],
                            "ud": slot["usage_date"],
                            "end_m": slot["end_minute"],
                            "start_m": slot["start_minute"],
                        },
                        tx_id=tx,
                    )
                    if conflict:
                        raise ApiError(
                            409,
                            "APPLICATION_PERMISSION",
                            "承認済みの利用時間には使用禁止枠を設定できません",
                        )

                db.execute("DELETE FROM classroom_blocked_slots", tx_id=tx)
                for slot in parsed_slots:
                    db.execute(
                        """
                        INSERT INTO classroom_blocked_slots (
                          classroom_id, usage_date, start_minute, end_minute, created_at, created_by
                        ) VALUES (
                          :cid, :ud, :start_m, :end_m, CAST(:now AS TIMESTAMPTZ), :cb
                        )
                        """,
                        {
                            "cid": slot["classroom_id"],
                            "ud": slot["usage_date"],
                            "start_m": slot["start_minute"],
                            "end_m": slot["end_minute"],
                            "now": now_ts,
                            "cb": caller["user_id"],
                        },
                        tx_id=tx,
                    )
            return 200, {"ok": True}

    # Approval routes
    if path.startswith("/applications/routes/"):
        type_id = path.split("/", 3)[3]
        if method == "GET":
            t_row = db.query_one(
                "SELECT current_route_version FROM application_types WHERE type_id = :tid LIMIT 1",
                {"tid": type_id},
            )
            if not t_row:
                raise ApiError(404, "APPLICATION_PERMISSION", "申請種別が見つかりません")
            version = int(t_row["current_route_version"])
            step_rows = db.query(
                """
                SELECT step, role_id FROM approval_route_steps
                WHERE type_id = :tid AND route_version = :v
                ORDER BY step ASC, role_id ASC
                """,
                {"tid": type_id, "v": version},
            )
            by_step: dict[int, list[str]] = {}
            for r in step_rows:
                by_step.setdefault(int(r["step"]), []).append(r["role_id"])
            steps = [{"step": s, "roleIds": by_step[s]} for s in sorted(by_step.keys())]
            return 200, {"route": {"typeId": type_id, "version": version, "steps": steps}}

        if method == "PUT":
            if not is_admin(caller["role"]):
                raise ApiError(403, "APPLICATION_PERMISSION", "承認ルートを変更できるのは管理者だけです")
            step_roles: list[list[str]] = body.get("stepRoles") or []
            if not step_roles or any(not sr for sr in step_roles):
                raise ApiError(400, "APPLICATION_PERMISSION", "各承認次数に1つ以上のロールを設定してください")
            for sr in step_roles:
                for rid in sr:
                    if rid not in ROLE_LEVEL or rid == "student":
                        raise ApiError(400, "APPLICATION_PERMISSION", f"無効な承認ロールです: {rid}")
            today = auth_jwt.now_iso()[:10]
            with db.transaction() as tx:
                if not db.query_one("SELECT type_id FROM application_types WHERE type_id = :tid LIMIT 1", {"tid": type_id}, tx_id=tx):
                    raise ApiError(404, "APPLICATION_PERMISSION", "申請種別が見つかりません")
                latest = db.query_one(
                    "SELECT COALESCE(MAX(route_version), 0) AS ver FROM approval_route_versions WHERE type_id = :tid",
                    {"tid": type_id},
                    tx_id=tx,
                )
                version = int((latest or {}).get("ver") or 0) + 1
                db.execute(
                    """
                    INSERT INTO approval_route_versions (type_id, route_version, required_steps, effective_from)
                    VALUES (:tid, :v, :steps, :eff)
                    """,
                    {"tid": type_id, "v": version, "steps": len(step_roles), "eff": today},
                    tx_id=tx,
                )
                for idx, roles in enumerate(step_roles, start=1):
                    for rid in sorted(set(roles)):
                        db.execute(
                            """
                            INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope)
                            VALUES (:tid, :v, :step, :rid, 'ALL')
                            """,
                            {"tid": type_id, "v": version, "step": idx, "rid": rid},
                            tx_id=tx,
                        )
                db.execute(
                    "UPDATE application_types SET current_route_version = :v WHERE type_id = :tid",
                    {"v": version, "tid": type_id},
                    tx_id=tx,
                )
            return 200, {"ok": True}

    # Applications list / submit
    if path == "/applications":
        if method == "GET":
            clauses = ["status <> 'withdrawn'"]
            params: dict[str, Any] = {}
            applicant_filter = query.get("applicantUserId")
            if is_student(caller["role"]):
                applicant_filter = caller["user_id"]
            if applicant_filter:
                clauses.append("applicant_user_id = :uid")
                params["uid"] = applicant_filter
            if query.get("pendingOnly", "false").lower() == "true":
                clauses.append("status = 'pending'")
            rows = db.query(
                f"SELECT * FROM applications WHERE {' AND '.join(clauses)} ORDER BY updated_at DESC",
                params,
            )
            return 200, {"applications": [_hydrate_application(r) for r in rows]}

        if method == "POST":
            applicant_id = caller["user_id"]
            raw_type = str(body.get("type") or "other")
            raw_payload = body.get("payload") or {}
            payload = {str(k): str(v) for k, v in raw_payload.items()}
            app_id = body.get("applicationId") or f"application-{int(time.time() * 1_000_000)}"
            now_ts = auth_jwt.now_iso()

            with db.transaction() as tx:
                t_exists = db.query_one("SELECT type_id FROM application_types WHERE type_id = :t LIMIT 1", {"t": raw_type}, tx_id=tx)
                type_id = raw_type if t_exists else "other"

                existing = db.query_one("SELECT * FROM applications WHERE application_id = :id LIMIT 1", {"id": app_id}, tx_id=tx)
                route_row = db.query_one(
                    """
                    SELECT t.current_route_version AS ver, COALESCE(v.required_steps, 1) AS req
                    FROM application_types t
                    LEFT JOIN approval_route_versions v
                      ON v.type_id = t.type_id AND v.route_version = t.current_route_version
                    WHERE t.type_id = :t
                    """,
                    {"t": type_id},
                    tx_id=tx,
                )
                route_ver = int(route_row["ver"]) if route_row else 1
                req_steps = int(route_row["req"]) if route_row else 1

                if not existing:
                    _ensure_classroom_slot(tx, payload, app_id)
                    _validate_student_status_application(tx, applicant_id, type_id, payload)
                    cls_row = db.query_one(
                        "SELECT class_id FROM class_members WHERE user_id = :uid ORDER BY added_at ASC LIMIT 1",
                        {"uid": applicant_id},
                        tx_id=tx,
                    )
                    db.execute(
                        """
                        INSERT INTO applications (
                          application_id, type_id, applicant_user_id, class_id, status,
                          approved_steps, required_steps, route_version, revision,
                          created_at, submitted_at, updated_at
                        ) VALUES (
                          :id, :tid, :uid, :cid, 'pending',
                          0, :req, :rver, 1,
                          CAST(:now AS TIMESTAMPTZ), CAST(:now AS TIMESTAMPTZ), CAST(:now AS TIMESTAMPTZ)
                        )
                        """,
                        {
                            "id": app_id,
                            "tid": type_id,
                            "uid": applicant_id,
                            "cid": cls_row["class_id"] if cls_row else None,
                            "req": req_steps,
                            "rver": route_ver,
                            "now": now_ts,
                        },
                        tx_id=tx,
                    )
                    _write_details(tx, app_id, type_id, payload)
                    db.execute(
                        """
                        INSERT INTO application_history (
                          application_id, action, actor_user_id, step, revision, comment, recorded_at
                        ) VALUES (:id, 'submit', :uid, NULL, 1, '', CAST(:now AS TIMESTAMPTZ))
                        """,
                        {"id": app_id, "uid": applicant_id, "now": now_ts},
                        tx_id=tx,
                    )
                else:
                    if existing["applicant_user_id"] != applicant_id:
                        raise ApiError(403, "APPLICATION_PERMISSION", "本人の申請だけ編集できます")
                    if not _can_edit(existing["status"]):
                        raise ApiError(409, "APPLICATION_PERMISSION", "承認済みの申請は編集できません")
                    _ensure_classroom_slot(tx, payload, app_id)
                    _validate_student_status_application(tx, applicant_id, type_id, payload)
                    revision = int(existing["revision"]) + 1
                    db.execute("DELETE FROM application_approvals WHERE application_id = :id", {"id": app_id}, tx_id=tx)
                    db.execute(
                        """
                        UPDATE applications SET
                          type_id = :tid, status = 'pending', approved_steps = 0,
                          required_steps = :req, route_version = :rver, revision = :rev,
                          submitted_at = CAST(:now AS TIMESTAMPTZ), updated_at = CAST(:now AS TIMESTAMPTZ)
                        WHERE application_id = :id
                        """,
                        {"tid": type_id, "req": req_steps, "rver": route_ver, "rev": revision, "now": now_ts, "id": app_id},
                        tx_id=tx,
                    )
                    _write_details(tx, app_id, type_id, payload)
                    db.execute(
                        """
                        INSERT INTO application_history (
                          application_id, action, actor_user_id, step, revision, comment, recorded_at
                        ) VALUES (:id, 'edit', :uid, NULL, :rev, '', CAST(:now AS TIMESTAMPTZ))
                        """,
                        {"id": app_id, "uid": applicant_id, "rev": revision, "now": now_ts},
                        tx_id=tx,
                    )

            row = db.query_one("SELECT * FROM applications WHERE application_id = :id LIMIT 1", {"id": app_id})
            return 200, {"application": _hydrate_application(row)}  # type: ignore[arg-type]

    parts = path.strip("/").split("/")
    if len(parts) >= 2:
        app_id = parts[1]
        if len(parts) == 2 and method == "GET":
            row = db.query_one("SELECT * FROM applications WHERE application_id = :id LIMIT 1", {"id": app_id})
            if not row:
                return 200, {"application": None}
            if is_student(caller["role"]) and row["applicant_user_id"] != caller["user_id"]:
                raise ApiError(403, "APPLICATION_PERMISSION", "この申請を参照する権限がありません")
            return 200, {"application": _hydrate_application(row)}

        if len(parts) == 3 and parts[2] == "withdraw" and method == "POST":
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                row = db.query_one("SELECT * FROM applications WHERE application_id = :id LIMIT 1", {"id": app_id}, tx_id=tx)
                if not row:
                    raise ApiError(404, "APPLICATION_PERMISSION", "申請が見つかりません")
                if row["applicant_user_id"] != caller["user_id"]:
                    raise ApiError(403, "APPLICATION_PERMISSION", "本人の申請だけ取り下げられます")
                if not _can_edit(row["status"]):
                    raise ApiError(409, "APPLICATION_PERMISSION", "承認済みの申請は取り下げられません")
                db.execute(
                    "UPDATE applications SET status = 'withdrawn', updated_at = CAST(:now AS TIMESTAMPTZ) WHERE application_id = :id",
                    {"now": now_ts, "id": app_id},
                    tx_id=tx,
                )
                db.execute(
                    """
                    INSERT INTO application_history (
                      application_id, action, actor_user_id, step, revision, comment, recorded_at
                    ) VALUES (:id, 'withdraw', :uid, NULL, :rev, '', CAST(:now AS TIMESTAMPTZ))
                    """,
                    {"id": app_id, "uid": caller["user_id"], "rev": int(row["revision"]), "now": now_ts},
                    tx_id=tx,
                )
            return 200, {"ok": True}

        if len(parts) == 3 and parts[2] in ("approve", "reject") and method == "POST":
            is_approve = parts[2] == "approve"
            reason = str(body.get("reason") or "").strip()
            if is_student(caller["role"]):
                raise ApiError(403, "APPLICATION_PERMISSION", "教師以上の権限が必要です")
            now_ts = auth_jwt.now_iso()
            with db.transaction() as tx:
                row = db.query_one("SELECT * FROM applications WHERE application_id = :id LIMIT 1", {"id": app_id}, tx_id=tx)
                if not row or row["status"] != "pending":
                    raise ApiError(409, "APPLICATION_PERMISSION", "申請中の申請だけを審査できます")
                step = int(row["approved_steps"]) + 1
                revision = int(row["revision"])
                allowed = db.query_one(
                    """
                    SELECT role_id FROM approval_route_steps
                    WHERE type_id = :t AND route_version = :v AND step = :s AND role_id = :r
                    LIMIT 1
                    """,
                    {"t": row["type_id"], "v": int(row["route_version"]), "s": step, "r": caller["role"]},
                    tx_id=tx,
                )
                if not allowed:
                    raise ApiError(403, "APPLICATION_PERMISSION", "この種類の申請を審査する権限がありません")
                already = db.query_one(
                    "SELECT step FROM application_approvals WHERE application_id = :id AND approver_user_id = :uid LIMIT 1",
                    {"id": app_id, "uid": caller["user_id"]},
                    tx_id=tx,
                )
                if already:
                    raise ApiError(
                        409,
                        "APPLICATION_PERMISSION",
                        "この申請はすでにあなたが承認しています。次の次数は別の人が審査してください",
                    )
                attendance_sync: dict[str, Any] | None = None
                auto_completed = False
                final_step = step
                if is_approve:
                    if row["type_id"] == "classroom":
                        _ensure_classroom_slot(tx, _read_details(app_id, "classroom", tx_id=tx), app_id)
                    db.execute(
                        """
                        INSERT INTO application_approvals (
                          application_id, step, approver_user_id, approved_revision, approved_at, comment
                        ) VALUES (:id, :step, :uid, :rev, CAST(:now AS TIMESTAMPTZ), '')
                        """,
                        {"id": app_id, "step": step, "uid": caller["user_id"], "rev": revision, "now": now_ts},
                        tx_id=tx,
                    )
                    done = step >= int(row["required_steps"])

                    # 教員（上位）が1次承認した場合、同一機関内に他の教員（上位）がいなければ
                    # デッドロック防止のため次ステップ（教員（上位）が設定されている場合）も自動確定する。
                    if not done and caller["role"] == "teacher_senior":
                        next_step = step + 1
                        next_allowed = db.query_one(
                            """
                            SELECT role_id FROM approval_route_steps
                            WHERE type_id = :t AND route_version = :v AND step = :s AND role_id = 'teacher_senior'
                            LIMIT 1
                            """,
                            {"t": row["type_id"], "v": int(row["route_version"]), "s": next_step},
                            tx_id=tx,
                        )
                        if next_allowed:
                            caller_inst = str(caller.get("institution_code") or "").strip().upper()
                            if caller_inst:
                                other_seniors = db.query_one(
                                    """
                                    SELECT COUNT(*) AS cnt FROM users
                                    WHERE role = 'teacher_senior'
                                      AND user_id <> :uid
                                      AND institution_code = :inst
                                    """,
                                    {"uid": caller["user_id"], "inst": caller_inst},
                                    tx_id=tx,
                                )
                            else:
                                other_seniors = db.query_one(
                                    """
                                    SELECT COUNT(*) AS cnt FROM users
                                    WHERE role = 'teacher_senior' AND user_id <> :uid
                                    """,
                                    {"uid": caller["user_id"]},
                                    tx_id=tx,
                                )
                            if other_seniors is not None and int(other_seniors["cnt"]) == 0:
                                final_step = next_step
                                auto_completed = True
                                done = final_step >= int(row["required_steps"])

                    db.execute(
                        """
                        UPDATE applications
                        SET approved_steps = :step, status = :st, updated_at = CAST(:now AS TIMESTAMPTZ)
                        WHERE application_id = :id
                        """,
                        {"step": final_step, "st": "approved" if done else "pending", "now": now_ts, "id": app_id},
                        tx_id=tx,
                    )
                    if done:
                        if row["type_id"] in _ATTENDANCE_NOTICE_TYPES:
                            attendance_sync = _sync_attendance_for_approved_notice(tx, row, caller["user_id"])
                        elif row["type_id"] in _STUDENT_STATUS_APP_TYPES:
                            details = _read_details(app_id, row["type_id"], tx_id=tx)
                            _sync_student_status_for_approved_application(tx, row, details, now_ts)
                else:
                    db.execute(
                        "UPDATE applications SET status = 'rejected', updated_at = CAST(:now AS TIMESTAMPTZ) WHERE application_id = :id",
                        {"now": now_ts, "id": app_id},
                        tx_id=tx,
                    )
                db.execute(
                    """
                    INSERT INTO application_history (
                      application_id, action, actor_user_id, step, revision, comment, recorded_at
                    ) VALUES (:id, :act, :uid, :step, :rev, :cmt, CAST(:now AS TIMESTAMPTZ))
                    """,
                    {
                        "id": app_id,
                        "act": "approve" if is_approve else "reject",
                        "uid": caller["user_id"],
                        "step": step,
                        "rev": revision,
                        "cmt": "" if is_approve else reason,
                        "now": now_ts,
                    },
                    tx_id=tx,
                )
                if auto_completed:
                    db.execute(
                        """
                        INSERT INTO application_approvals (
                          application_id, step, approver_user_id, approved_revision, approved_at, comment
                        ) VALUES (:id, :step, :uid, :rev, CAST(:now AS TIMESTAMPTZ), :cmt)
                        """,
                        {
                            "id": app_id,
                            "step": final_step,
                            "uid": caller["user_id"],
                            "rev": revision,
                            "now": now_ts,
                            "cmt": _AUTO_FINAL_COMMENT,
                        },
                        tx_id=tx,
                    )
                    db.execute(
                        """
                        INSERT INTO application_history (
                          application_id, action, actor_user_id, step, revision, comment, recorded_at
                        ) VALUES (:id, 'approve', :uid, :step, :rev, :cmt, CAST(:now AS TIMESTAMPTZ))
                        """,
                        {
                            "id": app_id,
                            "uid": caller["user_id"],
                            "step": final_step,
                            "rev": revision,
                            "cmt": _AUTO_FINAL_COMMENT,
                            "now": now_ts,
                        },
                        tx_id=tx,
                    )
            resp: dict[str, Any] = {"ok": True}
            if attendance_sync is not None:
                resp["attendanceSync"] = attendance_sync
            if auto_completed:
                resp["autoCompleted"] = True
            return 200, resp

    return None
