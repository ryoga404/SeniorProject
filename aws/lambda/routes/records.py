"""Attendance & Grade routes (AcademicRecordsRepository)."""

from __future__ import annotations

from typing import Any

import db
from errors import ApiError
from routes.common import is_student, is_teacher, parse_path_int

_VALID_ATTENDANCE_STATUSES = frozenset({
    "present",
    "absent",
    "shortage",
    "late",
    "earlyLeave",
    "excused",
})

_LEGACY_TERM_ALIASES: dict[str, tuple[str, ...]] = {
    "term1": ("term1", "firstHalf", "前期"),
    "term2": ("term2", "secondHalf", "後期"),
}
_ALIAS_TO_CANONICAL_TERM: dict[str, str] = {
    alias: canonical
    for canonical, aliases in _LEGACY_TERM_ALIASES.items()
    for alias in aliases
}


def _require_staff(caller: dict[str, Any]) -> None:
    if is_student(caller["role"]):
        raise ApiError(403, "RECORDS_PERMISSION_DENIED", "出欠・成績を編集する権限がありません")


def _require_attendance_permission(
    caller: dict[str, Any],
    class_id: str,
    student_id: str,
    date: str,
    subject_id: str,
    period: int,
) -> None:
    if not is_teacher(caller["role"]):
        raise ApiError(403, "RECORDS_PERMISSION_DENIED", "この出席を登録・変更する権限がありません")
    if not db.query_one(
        """
        SELECT 1 FROM class_members cm
        JOIN users u ON u.user_id = cm.user_id
        WHERE cm.class_id = :cid AND cm.user_id = :sid AND u.role = 'student'
        LIMIT 1
        """,
        {"cid": class_id, "sid": student_id},
    ):
        raise ApiError(403, "RECORDS_PERMISSION_DENIED", "この学生の出席を登録・変更する権限がありません")

    if period == 0:
        if subject_id != "HR":
            raise ApiError(400, "INVALID_INPUT", "HRの時限には科目ID「HR」を指定してください")
        allowed = db.query_one(
            """
            SELECT 1
            FROM classes c
            LEFT JOIN class_members cm
              ON cm.class_id = c.class_id AND cm.user_id = :uid
            WHERE c.class_id = :cid
              AND (c.created_by = :uid OR cm.user_id = :uid)
            LIMIT 1
            """,
            {"cid": class_id, "uid": caller["user_id"]},
        )
    else:
        if subject_id == "HR":
            raise ApiError(400, "INVALID_INPUT", "HR以外の時限には担当科目を指定してください")
        allowed = db.query_one(
            """
            SELECT 1
            FROM timetable_entries te
            JOIN subjects s ON s.subject_id = te.subject_id
            JOIN teachers t ON t.user_id = :uid
            WHERE te.class_id = :cid AND te.date = :d
              AND te.period = :p AND te.subject_id = :sub
              AND t.teacher_number IN (
                s.teacher_number1, s.teacher_number2, s.teacher_number3
              )
            LIMIT 1
            """,
            {
                "uid": caller["user_id"],
                "cid": class_id,
                "d": date,
                "p": period,
                "sub": subject_id,
            },
        )
    if not allowed:
        raise ApiError(403, "RECORDS_PERMISSION_DENIED", "この出席を登録・変更する権限がありません")


def _attendance_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": int(row["attendance_id"]),
        "classId": row["class_id"],
        "studentId": row["student_id"],
        "date": row["date"],
        "subjectId": row["subject_id"],
        "period": int(row["period"]),
        "status": row["status"],
        "note": row.get("note") or "",
        "recordedBy": row["recorded_by"],
    }


def _grade_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": int(row["grade_id"]),
        "classId": row["class_id"],
        "studentId": row["student_id"],
        "subjectId": row["subject_id"],
        "term": row["term"],
        "score": int(row["score"]),
        "note": row.get("note") or "",
        "recordedBy": row["recorded_by"],
    }


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if not path.startswith("/records"):
        return None
    assert caller is not None

    if path == "/records/attendance":
        if method == "GET":
            if is_student(caller["role"]):
                rows = db.query(
                    """
                    SELECT * FROM attendance_records
                    WHERE student_id = :uid
                    ORDER BY date DESC, period ASC, attendance_id DESC
                    """,
                    {"uid": caller["user_id"]},
                )
            else:
                rows = db.query(
                    "SELECT * FROM attendance_records ORDER BY date DESC, period ASC, attendance_id DESC"
                )
            return 200, {"records": [_attendance_json(r) for r in rows]}

        if method == "PUT":
            _require_staff(caller)
            cid = str(body.get("classId") or "").strip()
            sid = str(body.get("studentId") or "").strip()
            d = str(body.get("date") or "").strip()
            sub = str(body.get("subjectId") or "").strip()
            status = str(body.get("status") or "").strip()
            period = parse_path_int(str(body.get("period") if body.get("period") is not None else ""), "period")
            if not cid or not sid or not d or not sub or period < 0:
                raise ApiError(400, "INVALID_INPUT", "出欠レコードの入力が不正です")
            if status not in _VALID_ATTENDANCE_STATUSES:
                raise ApiError(400, "INVALID_INPUT", f"出欠ステータスが不正です: {status}")
            _require_attendance_permission(caller, cid, sid, d, sub, period)
            db.execute(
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
                """,
                {
                    "cid": cid,
                    "sid": sid,
                    "d": d,
                    "sub": sub,
                    "p": period,
                    "st": status,
                    "note": str(body.get("note") or ""),
                    "rec": caller["user_id"],
                },
            )
            return 200, {"ok": True}

        if method == "DELETE":
            _require_staff(caller)
            cid = str(query.get("classId") or "").strip()
            sid = str(query.get("studentId") or "").strip()
            d = str(query.get("date") or "").strip()
            sub = str(query.get("subjectId") or "").strip()
            period = parse_path_int(str(query.get("period") or ""), "period")
            if not cid or not sid or not d or not sub or period < 0:
                raise ApiError(400, "INVALID_INPUT", "削除対象の出欠キーが不足しています")
            _require_attendance_permission(caller, cid, sid, d, sub, period)
            db.execute(
                """
                DELETE FROM attendance_records
                WHERE class_id = :cid AND student_id = :sid AND date = :d
                  AND subject_id = :sub AND period = :p
                """,
                {
                    "cid": cid,
                    "sid": sid,
                    "d": d,
                    "sub": sub,
                    "p": period,
                },
            )
            return 200, {"ok": True}

    if path == "/records/grades":
        if method == "GET":
            if is_student(caller["role"]):
                rows = db.query(
                    """
                    SELECT * FROM grade_records
                    WHERE student_id = :uid
                    ORDER BY subject_id ASC, term ASC
                    """,
                    {"uid": caller["user_id"]},
                )
            else:
                rows = db.query("SELECT * FROM grade_records ORDER BY subject_id ASC, term ASC")
            return 200, {"records": [_grade_json(r) for r in rows]}

        if method == "PUT":
            _require_staff(caller)
            cid = str(body.get("classId") or "").strip()
            sid = str(body.get("studentId") or "").strip()
            sub = str(body.get("subjectId") or "").strip()
            term = str(body.get("term") or "").strip()
            score = parse_path_int(str(body.get("score") if body.get("score") is not None else ""), "score")
            if not cid or not sid or not sub or not term:
                raise ApiError(400, "INVALID_INPUT", "成績レコードの入力が不正です")
            if score < 0 or score > 100:
                raise ApiError(400, "INVALID_INPUT", "点数は0〜100の範囲で入力してください")
            canonical_term = _ALIAS_TO_CANONICAL_TERM.get(term, term)
            legacy_aliases = [
                alias
                for alias in _LEGACY_TERM_ALIASES.get(canonical_term, ())
                if alias != canonical_term
            ]
            with db.transaction() as tx:
                if legacy_aliases:
                    placeholders = ", ".join(f":la{i}" for i in range(len(legacy_aliases)))
                    del_params: dict[str, Any] = {
                        "cid": cid,
                        "sid": sid,
                        "sub": sub,
                    }
                    for i, alias in enumerate(legacy_aliases):
                        del_params[f"la{i}"] = alias
                    db.execute(
                        f"""
                        DELETE FROM grade_records
                        WHERE class_id = :cid AND student_id = :sid AND subject_id = :sub
                          AND term IN ({placeholders})
                        """,
                        del_params,
                        tx_id=tx,
                    )
                db.execute(
                    """
                    INSERT INTO grade_records (
                      class_id, student_id, subject_id, term, score, note, recorded_by
                    ) VALUES (
                      :cid, :sid, :sub, :term, :score, :note, :rec
                    )
                    ON CONFLICT (class_id, student_id, subject_id, term) DO UPDATE SET
                      score = EXCLUDED.score,
                      note = EXCLUDED.note,
                      recorded_by = EXCLUDED.recorded_by
                    """,
                    {
                        "cid": cid,
                        "sid": sid,
                        "sub": sub,
                        "term": canonical_term,
                        "score": score,
                        "note": str(body.get("note") or ""),
                        "rec": caller["user_id"],
                    },
                    tx_id=tx,
                )
            return 200, {"ok": True}

    return None
