"""Subject routes (SubjectRepository)."""

from __future__ import annotations

from typing import Any

import db
from errors import ApiError
from routes.common import is_staff

MAX_SUBJECT_TEACHERS = 3
MAX_SUBJECT_CREDITS = 99


def _parse_credits(raw: Any) -> int | None:
    if raw is None:
        return None
    if isinstance(raw, bool):
        raise ApiError(400, "SUBJECT_ERROR", f"単位数は1〜{MAX_SUBJECT_CREDITS}の整数で入力してください")
    try:
        value = int(raw)
    except (TypeError, ValueError) as exc:
        raise ApiError(400, "SUBJECT_ERROR", f"単位数は1〜{MAX_SUBJECT_CREDITS}の整数で入力してください") from exc
    if isinstance(raw, float) and not raw.is_integer():
        raise ApiError(400, "SUBJECT_ERROR", f"単位数は1〜{MAX_SUBJECT_CREDITS}の整数で入力してください")
    if value < 1 or value > MAX_SUBJECT_CREDITS:
        raise ApiError(400, "SUBJECT_ERROR", f"単位数は1〜{MAX_SUBJECT_CREDITS}の整数で入力してください")
    return value


def _subject_json(row: dict[str, Any]) -> dict[str, Any]:
    teachers = [
        row[k]
        for k in ("teacher_number1", "teacher_number2", "teacher_number3")
        if row.get(k) is not None
    ]
    return {
        "id": row["subject_id"],
        "name": row["name"],
        "term": row["term"],
        "grade": int(row["grade"]),
        "department": row.get("department") or "",
        "absenceLimit": int(row["absence_limit"]) if row.get("absence_limit") is not None else None,
        "credits": int(row["credits"]) if row.get("credits") is not None else None,
        "teacherNumbers": teachers,
    }


def _check_teachers(numbers: list[str], tx_id: str | None = None) -> None:
    if len(numbers) > MAX_SUBJECT_TEACHERS:
        raise ApiError(400, "SUBJECT_ERROR", f"担当教員は{MAX_SUBJECT_TEACHERS}人までです")
    if len(set(numbers)) != len(numbers):
        raise ApiError(400, "SUBJECT_ERROR", "同じ教員を重複して登録できません")
    for num in numbers:
        row = db.query_one("SELECT teacher_number FROM teachers WHERE teacher_number = :num LIMIT 1", {"num": num}, tx_id=tx_id)
        if not row:
            raise ApiError(400, "SUBJECT_ERROR", f"教員番号「{num}」の教員は登録されていません")


def _course_id_for(department: str, tx_id: str | None = None) -> str | None:
    if not department:
        return None
    row = db.query_one("SELECT course_id FROM courses WHERE name = :name LIMIT 1", {"name": department}, tx_id=tx_id)
    return row["course_id"] if row else None


def handle(method: str, path: str, body: dict[str, Any], query: dict[str, str], caller: dict[str, Any] | None) -> tuple[int, Any] | None:
    if path == "/subjects/departments" and method == "GET":
        rows = db.query("SELECT DISTINCT department FROM subjects WHERE department <> '' ORDER BY department ASC")
        return 200, {"departments": [r["department"] for r in rows]}

    if path == "/subjects" and method == "GET":
        rows = db.query("SELECT * FROM subjects ORDER BY grade ASC, term ASC, subject_id ASC")
        return 200, {"subjects": [_subject_json(r) for r in rows]}

    if path == "/subjects" and method == "POST":
        assert caller is not None
        if not is_staff(caller["role"]):
            raise ApiError(403, "SUBJECT_ERROR", "科目を登録する権限がありません")
        sid = str(body.get("id") or "").strip()
        name = str(body.get("name") or "").strip()
        term = str(body.get("term") or "term1").strip() or "term1"
        grade = int(body.get("grade") or 0)
        department = str(body.get("department") or "")
        absence_limit = body.get("absenceLimit")
        credits = _parse_credits(body.get("credits"))
        teachers = [str(t) for t in (body.get("teacherNumbers") or [])]

        with db.transaction() as tx:
            if db.query_one("SELECT subject_id FROM subjects WHERE subject_id = :id LIMIT 1", {"id": sid}, tx_id=tx):
                raise ApiError(409, "DUPLICATE_SUBJECT", f"科目ID「{sid}」は既に存在します", {"subjectId": sid})
            _check_teachers(teachers, tx_id=tx)
            course_id = _course_id_for(department, tx_id=tx)
            db.execute(
                """
                INSERT INTO subjects (
                  subject_id, name, course_id, term, grade, department,
                  absence_limit, credits, teacher_number1, teacher_number2, teacher_number3
                ) VALUES (
                  :id, :name, :cid, :term, :grade, :dept,
                  :alim, :credits, :t1, :t2, :t3
                )
                """,
                {
                    "id": sid,
                    "name": name,
                    "cid": course_id,
                    "term": term,
                    "grade": grade,
                    "dept": department,
                    "alim": int(absence_limit) if absence_limit is not None else None,
                    "credits": credits,
                    "t1": teachers[0] if len(teachers) > 0 else None,
                    "t2": teachers[1] if len(teachers) > 1 else None,
                    "t3": teachers[2] if len(teachers) > 2 else None,
                },
                tx_id=tx,
            )
        return 201, {"ok": True}

    if path.startswith("/subjects/"):
        sid = path.split("/", 2)[2]
        if method == "GET":
            row = db.query_one("SELECT * FROM subjects WHERE subject_id = :id LIMIT 1", {"id": sid})
            return 200, {"subject": _subject_json(row) if row else None}

        assert caller is not None
        if not is_staff(caller["role"]):
            raise ApiError(403, "SUBJECT_ERROR", "科目を操作する権限がありません")

        if method == "PUT":
            name = str(body.get("name") or "").strip()
            term = str(body.get("term") or "term1").strip() or "term1"
            grade = int(body.get("grade") or 0)
            department = str(body.get("department") or "")
            absence_limit = body.get("absenceLimit")
            credits = _parse_credits(body.get("credits"))
            teachers = [str(t) for t in (body.get("teacherNumbers") or [])]

            with db.transaction() as tx:
                _check_teachers(teachers, tx_id=tx)
                course_id = _course_id_for(department, tx_id=tx)
                updated = db.execute(
                    """
                    UPDATE subjects SET
                      name = :name, course_id = :cid, term = :term, grade = :grade,
                      department = :dept, absence_limit = :alim, credits = :credits,
                      teacher_number1 = :t1, teacher_number2 = :t2, teacher_number3 = :t3
                    WHERE subject_id = :id
                    """,
                    {
                        "id": sid,
                        "name": name,
                        "cid": course_id,
                        "term": term,
                        "grade": grade,
                        "dept": department,
                        "alim": int(absence_limit) if absence_limit is not None else None,
                        "credits": credits,
                        "t1": teachers[0] if len(teachers) > 0 else None,
                        "t2": teachers[1] if len(teachers) > 1 else None,
                        "t3": teachers[2] if len(teachers) > 2 else None,
                    },
                    tx_id=tx,
                )
                if updated == 0:
                    raise ApiError(404, "SUBJECT_NOT_FOUND", f"科目「{sid}」が見つかりません", {"subjectId": sid})
            return 200, {"ok": True}

        if method == "DELETE":
            deleted = db.execute("DELETE FROM subjects WHERE subject_id = :id", {"id": sid})
            if deleted == 0:
                raise ApiError(404, "SUBJECT_NOT_FOUND", f"科目「{sid}」が見つかりません", {"subjectId": sid})
            return 200, {"ok": True}

    return None
