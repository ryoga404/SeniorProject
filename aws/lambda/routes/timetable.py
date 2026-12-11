"""Timetable routes (TimetableRepository)."""

from __future__ import annotations

from typing import Any

import db
from errors import ApiError
from routes import settings as settings_routes
from routes.common import is_staff, is_student

MAX_PERIOD = settings_routes.MAX_TIMETABLE_PERIODS


def _parse_period_int(value: Any) -> int:
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        stripped = value.strip()
        if stripped.lstrip("-").isdigit():
            return int(stripped)
    return 0


def _entry_json(row: dict[str, Any], *, is_personal: bool = False) -> dict[str, Any]:
    return {
        "classId": row["class_id"],
        "date": row["date"],
        "period": int(row["period"]),
        "subjectId": row["subject_id"],
        "subjectName": row["subject_name"],
        "teacher": row.get("teacher") or "",
        "room": row.get("room") or "",
        "notice": row.get("notice") or "",
        "isExam": bool(row.get("is_exam")),
        "isPersonal": is_personal,
    }


def _event_json(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "classId": row["class_id"],
        "date": row["date"],
        "title": row["title"],
        "note": row.get("note") or "",
    }


def _entry_filter(query: dict[str, str]) -> tuple[list[str], dict[str, Any]]:
    clauses: list[str] = []
    params: dict[str, Any] = {}
    if query.get("classId"):
        clauses.append("class_id = :cid")
        params["cid"] = query["classId"]
    if query.get("from"):
        clauses.append("date >= :from_d")
        params["from_d"] = query["from"]
    if query.get("to"):
        clauses.append("date <= :to_d")
        params["to_d"] = query["to"]
    if query.get("date"):
        clauses.append("date = :exact_d")
        params["exact_d"] = query["date"]
    if query.get("period"):
        clauses.append("period = :period")
        params["period"] = int(query["period"])
    return clauses, params


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if path == "/timetable/entries":
        if method == "GET":
            clauses, params = _entry_filter(query)
            where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
            shared_rows = db.query(
                f"SELECT * FROM timetable_entries {where} ORDER BY class_id ASC, date ASC, period ASC",
                params,
            )
            if caller is not None and is_student(caller["role"]):
                personal_clauses = ["student_id = :uid", *clauses]
                personal_params = {"uid": caller["user_id"], **params}
                personal_rows = db.query(
                    f"SELECT * FROM student_timetable_entries WHERE {' AND '.join(personal_clauses)} "
                    "ORDER BY class_id ASC, date ASC, period ASC",
                    personal_params,
                )
                merged: dict[tuple[str, str, int], dict[str, Any]] = {}
                for row in personal_rows:
                    item = _entry_json(row, is_personal=True)
                    merged[(item["classId"], item["date"], item["period"])] = item
                for row in shared_rows:
                    item = _entry_json(row, is_personal=False)
                    merged[(item["classId"], item["date"], item["period"])] = item
                entries = [merged[k] for k in sorted(merged.keys())]
                return 200, {"entries": entries}
            return 200, {"entries": [_entry_json(r, is_personal=False) for r in shared_rows]}

        assert caller is not None
        student_mode = is_student(caller["role"])
        if not student_mode and not is_staff(caller["role"]):
            raise ApiError(403, "FORBIDDEN", "時間割を編集する権限がありません")

        if method == "PUT":
            period = _parse_period_int(body.get("period"))
            if period < 1 or period > MAX_PERIOD:
                raise ApiError(400, "INVALID_TIMETABLE_PERIOD", f"時限が不正です: {period}", {"period": period})
            class_id = str(body.get("classId") or "").strip()
            date = str(body.get("date") or "").strip()
            subject_id = str(body.get("subjectId") or "").strip()
            subject_name = str(body.get("subjectName") or "").strip()
            teacher = str(body.get("teacher") or "")
            room = str(body.get("room") or "")
            notice = str(body.get("notice") or "")
            is_exam = bool(body.get("isExam", False))

            with db.transaction() as tx:
                period_count = settings_routes.get_timetable_period_count(tx_id=tx)
                if period > period_count:
                    raise ApiError(
                        400,
                        "INVALID_TIMETABLE_PERIOD",
                        f"時限は1〜{period_count}の範囲で指定してください（指定値: {period}）",
                        {"period": period, "periodCount": period_count},
                    )
                if not db.query_one("SELECT subject_id FROM subjects WHERE subject_id = :sid LIMIT 1", {"sid": subject_id}, tx_id=tx):
                    raise ApiError(404, "TIMETABLE_SUBJECT_NOT_FOUND", f"科目「{subject_id}」が見つかりません", {"subjectId": subject_id})
                if not db.query_one("SELECT class_id FROM classes WHERE class_id = :cid LIMIT 1", {"cid": class_id}, tx_id=tx):
                    raise ApiError(404, "TIMETABLE_CLASS_NOT_FOUND", f"クラス「{class_id}」が見つかりません", {"classId": class_id})
                if student_mode:
                    if db.query_one(
                        "SELECT 1 FROM timetable_entries WHERE class_id = :cid AND date = :d AND period = :p LIMIT 1",
                        {"cid": class_id, "d": date, "p": period},
                        tx_id=tx,
                    ):
                        raise ApiError(409, "TIMETABLE_CELL_LOCKED", "教員が設定したコマは編集できません")
                    db.execute(
                        """
                        INSERT INTO student_timetable_entries (
                          student_id, class_id, date, period, subject_id, subject_name, teacher, room, notice, is_exam
                        ) VALUES (
                          :uid, :cid, :d, :p, :sid, :sname, :teacher, :room, :notice, :exam
                        )
                        ON CONFLICT (student_id, class_id, date, period) DO UPDATE SET
                          subject_id = EXCLUDED.subject_id,
                          subject_name = EXCLUDED.subject_name,
                          teacher = EXCLUDED.teacher,
                          room = EXCLUDED.room,
                          notice = EXCLUDED.notice,
                          is_exam = EXCLUDED.is_exam
                        """,
                        {
                            "uid": caller["user_id"],
                            "cid": class_id,
                            "d": date,
                            "p": period,
                            "sid": subject_id,
                            "sname": subject_name,
                            "teacher": teacher,
                            "room": room,
                            "notice": notice,
                            "exam": is_exam,
                        },
                        tx_id=tx,
                    )
                else:
                    db.execute(
                        """
                        INSERT INTO timetable_entries (
                          class_id, date, period, subject_id, subject_name, teacher, room, notice, is_exam
                        ) VALUES (
                          :cid, :d, :p, :sid, :sname, :teacher, :room, :notice, :exam
                        )
                        ON CONFLICT (class_id, date, period) DO UPDATE SET
                          subject_id = EXCLUDED.subject_id,
                          subject_name = EXCLUDED.subject_name,
                          teacher = EXCLUDED.teacher,
                          room = EXCLUDED.room,
                          notice = EXCLUDED.notice,
                          is_exam = EXCLUDED.is_exam
                        """,
                        {
                            "cid": class_id,
                            "d": date,
                            "p": period,
                            "sid": subject_id,
                            "sname": subject_name,
                            "teacher": teacher,
                            "room": room,
                            "notice": notice,
                            "exam": is_exam,
                        },
                        tx_id=tx,
                    )
            return 200, {"ok": True}

        if method == "DELETE":
            class_id = query.get("classId") or ""
            date = query.get("date") or ""
            period = int(query.get("period") or 0)
            if student_mode:
                with db.transaction() as tx:
                    if db.query_one(
                        "SELECT 1 FROM timetable_entries WHERE class_id = :cid AND date = :d AND period = :p LIMIT 1",
                        {"cid": class_id, "d": date, "p": period},
                        tx_id=tx,
                    ):
                        raise ApiError(409, "TIMETABLE_CELL_LOCKED", "教員が設定したコマは編集できません")
                    deleted = db.execute(
                        "DELETE FROM student_timetable_entries WHERE student_id = :uid AND class_id = :cid AND date = :d AND period = :p",
                        {"uid": caller["user_id"], "cid": class_id, "d": date, "p": period},
                        tx_id=tx,
                    )
                    if deleted == 0:
                        raise ApiError(404, "TIMETABLE_ENTRY_NOT_FOUND", "時間割が見つかりません", {"date": date, "period": period})
                return 200, {"ok": True}
            deleted = db.execute(
                "DELETE FROM timetable_entries WHERE class_id = :cid AND date = :d AND period = :p",
                {"cid": class_id, "d": date, "p": period},
            )
            if deleted == 0:
                raise ApiError(404, "TIMETABLE_ENTRY_NOT_FOUND", "時間割が見つかりません", {"date": date, "period": period})
            return 200, {"ok": True}

    if path == "/timetable/events":
        if method == "GET":
            clauses = []
            params = {}
            if query.get("classId"):
                clauses.append("class_id = :cid")
                params["cid"] = query["classId"]
            if query.get("from"):
                clauses.append("date >= :from_d")
                params["from_d"] = query["from"]
            if query.get("to"):
                clauses.append("date <= :to_d")
                params["to_d"] = query["to"]
            where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
            rows = db.query(f"SELECT * FROM timetable_events {where} ORDER BY class_id ASC, date ASC", params)
            return 200, {"events": [_event_json(r) for r in rows]}

        assert caller is not None
        if not is_staff(caller["role"]):
            raise ApiError(403, "FORBIDDEN", "行事を編集する権限がありません")

        if method == "PUT":
            class_id = str(body.get("classId") or "").strip()
            date = str(body.get("date") or "").strip()
            title = str(body.get("title") or "").strip()
            note = str(body.get("note") or "").strip()
            if not title or len(title) > 60 or len(note) > 500:
                raise ApiError(400, "INVALID_TIMETABLE_EVENT", "行事名またはメモが不正です")
            with db.transaction() as tx:
                if not db.query_one("SELECT class_id FROM classes WHERE class_id = :cid LIMIT 1", {"cid": class_id}, tx_id=tx):
                    raise ApiError(404, "TIMETABLE_CLASS_NOT_FOUND", f"クラス「{class_id}」が見つかりません", {"classId": class_id})
                db.execute(
                    """
                    INSERT INTO timetable_events (class_id, date, title, note)
                    VALUES (:cid, :d, :t, :n)
                    ON CONFLICT (class_id, date) DO UPDATE SET
                      title = EXCLUDED.title,
                      note = EXCLUDED.note
                    """,
                    {"cid": class_id, "d": date, "t": title, "n": note},
                    tx_id=tx,
                )
            return 200, {"ok": True}

        if method == "DELETE":
            class_id = query.get("classId") or ""
            date = query.get("date") or ""
            deleted = db.execute(
                "DELETE FROM timetable_events WHERE class_id = :cid AND date = :d",
                {"cid": class_id, "d": date},
            )
            if deleted == 0:
                raise ApiError(404, "TIMETABLE_EVENT_NOT_FOUND", "行事が見つかりません", {"date": date})
            return 200, {"ok": True}

    return None
