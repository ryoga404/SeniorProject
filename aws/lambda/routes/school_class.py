"""Course & SchoolClass routes (ClassRepository)."""

from __future__ import annotations

from typing import Any

import db
from errors import ApiError
from routes.common import (
    can_manage_class,
    decode_extra_grades,
    encode_extra_grades,
    is_staff,
    is_teacher,
)

_BLOCKING_TABLES = (
    "timetable_entries",
    "class_posts",
    "class_files",
    "attendance_records",
    "grade_records",
)


def _course_json(row: dict[str, Any]) -> dict[str, Any]:
    return {"id": row["course_id"], "name": row["name"], "years": int(row["years"])}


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
    if path == "/courses" and method == "GET":
        rows = db.query("SELECT course_id, name, years FROM courses ORDER BY course_id ASC")
        return 200, {"courses": [_course_json(r) for r in rows]}

    if path == "/courses" and method == "POST":
        assert caller is not None
        if not is_staff(caller["role"]):
            raise ApiError(403, "CLASS_CREATION_PERMISSION", "学科を登録する権限がありません")
        cid = str(body.get("id") or "").strip()
        name = str(body.get("name") or "").strip()
        years = int(body.get("years") or 0)
        if not cid or not name or years < 1:
            raise ApiError(400, "INVALID_INPUT", "学科の入力が不正です")
        with db.transaction() as tx:
            if db.query_one("SELECT course_id FROM courses WHERE course_id = :id LIMIT 1", {"id": cid}, tx_id=tx):
                raise ApiError(409, "DUPLICATE_COURSE", f"学科ID「{cid}」は既に存在します", {"courseId": cid})
            db.execute(
                "INSERT INTO courses (course_id, name, years) VALUES (:id, :name, :years)",
                {"id": cid, "name": name, "years": years},
                tx_id=tx,
            )
        return 201, {"ok": True}

    if path.startswith("/courses/"):
        assert caller is not None
        cid = path.split("/", 2)[2]
        if method == "PUT":
            if not is_staff(caller["role"]):
                raise ApiError(403, "CLASS_EDIT_PERMISSION", "学科を更新する権限がありません")
            name = str(body.get("name") or "").strip()
            years = int(body.get("years") or 0)
            if not name or years < 1:
                raise ApiError(400, "INVALID_INPUT", "学科の入力が不正です")
            with db.transaction() as tx:
                if not db.query_one("SELECT course_id FROM courses WHERE course_id = :id LIMIT 1", {"id": cid}, tx_id=tx):
                    raise ApiError(404, "COURSE_NOT_FOUND", f"学科「{cid}」が見つかりません", {"courseId": cid})
                class_rows = db.query(
                    "SELECT grade, extra_grades FROM classes WHERE course_id = :id",
                    {"id": cid},
                    tx_id=tx,
                )
                max_grade = max(
                    (max([int(r["grade"]), *decode_extra_grades(r.get("extra_grades"))]) for r in class_rows),
                    default=0,
                )
                if years < max_grade:
                    raise ApiError(
                        409,
                        "COURSE_YEARS_CONFLICT",
                        f"既存クラスに{max_grade}年が存在するため修業年限を短縮できません",
                        {"course": {"id": cid, "name": name, "years": years}, "maxGrade": max_grade},
                    )
                db.execute(
                    "UPDATE courses SET name = :name, years = :years WHERE course_id = :id",
                    {"id": cid, "name": name, "years": years},
                    tx_id=tx,
                )
            return 200, {"ok": True}

        if method == "DELETE":
            if not is_staff(caller["role"]):
                raise ApiError(403, "CLASS_EDIT_PERMISSION", "学科を削除する権限がありません")
            with db.transaction() as tx:
                row = db.query_one("SELECT course_id, name, years FROM courses WHERE course_id = :id LIMIT 1", {"id": cid}, tx_id=tx)
                if not row:
                    raise ApiError(404, "COURSE_NOT_FOUND", f"学科「{cid}」が見つかりません", {"courseId": cid})
                used = db.query_one("SELECT class_id FROM classes WHERE course_id = :id LIMIT 1", {"id": cid}, tx_id=tx)
                if used:
                    raise ApiError(
                        409,
                        "COURSE_IN_USE",
                        f"学科「{row['name']}」はクラスで使用中のため削除できません",
                        {"course": _course_json(row)},
                    )
                db.execute("DELETE FROM courses WHERE course_id = :id", {"id": cid}, tx_id=tx)
            return 200, {"ok": True}

    if path == "/classes/years" and method == "GET":
        rows = db.query("SELECT DISTINCT school_year FROM classes ORDER BY school_year DESC")
        return 200, {"years": [int(r["school_year"]) for r in rows]}

    if path == "/classes" and method == "GET":
        clauses: list[str] = []
        params: dict[str, Any] = {}
        if query.get("year"):
            clauses.append("school_year = :year")
            params["year"] = int(query["year"])
        if query.get("courseId"):
            clauses.append("course_id = :cid")
            params["cid"] = query["courseId"]
        if query.get("grade"):
            g = int(query["grade"])
            clauses.append("(grade = :grade OR (',' || extra_grades || ',') LIKE :grade_pat)")
            params["grade"] = g
            params["grade_pat"] = f"%,{g},%"
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        rows = db.query(
            f"SELECT * FROM classes {where} ORDER BY school_year DESC, grade ASC, course_id ASC, name ASC",
            params,
        )
        return 200, {"classes": [_class_json(r) for r in rows]}

    if path == "/classes" and method == "POST":
        assert caller is not None
        if not is_teacher(caller["role"]) and caller["role"] != "admin":
            raise ApiError(403, "CLASS_CREATION_PERMISSION", "クラスを作成できるのは教員のみです")
        cid = str(body.get("id") or "").strip()
        year = int(body.get("year") or 0)
        course_id = str(body.get("courseId") or "").strip()
        grade = int(body.get("grade") or 0)
        name = str(body.get("name") or "").strip()
        extra_grades = [int(g) for g in (body.get("extraGrades") or []) if int(g) != grade]
        all_grades = sorted({grade, *extra_grades})

        with db.transaction() as tx:
            course_row = db.query_one("SELECT course_id, name, years FROM courses WHERE course_id = :id LIMIT 1", {"id": course_id}, tx_id=tx)
            if not course_row:
                raise ApiError(404, "COURSE_NOT_FOUND", f"学科「{course_id}」が見つかりません", {"courseId": course_id})
            course = _course_json(course_row)
            if any(g < 1 or g > course["years"] for g in all_grades):
                raise ApiError(400, "INVALID_GRADE", "学年が学科の修業年限を超えています", {"course": course})

            if db.query_one("SELECT class_id FROM classes WHERE class_id = :id LIMIT 1", {"id": cid}, tx_id=tx):
                raise ApiError(409, "DUPLICATE_CLASS", f"クラスID「{cid}」は既に存在します", {"classId": cid})

            if db.query_one(
                "SELECT class_id FROM classes WHERE school_year = :y AND course_id = :c AND grade = :g AND name = :n LIMIT 1",
                {"y": year, "c": course_id, "g": grade, "n": name},
                tx_id=tx,
            ):
                raise ApiError(
                    409,
                    "DUPLICATE_CLASS_NAME",
                    "同じ年度・学科・学年・クラス名が既に存在します",
                    {"schoolClass": {"id": cid, "year": year, "courseId": course_id, "grade": grade, "name": name}},
                )

            db.execute(
                """
                INSERT INTO classes (class_id, school_year, course_id, grade, name, created_by, extra_grades)
                VALUES (:id, :y, :c, :g, :n, :cb, :eg)
                """,
                {
                    "id": cid,
                    "y": year,
                    "c": course_id,
                    "g": grade,
                    "n": name,
                    "cb": caller["user_id"],
                    "eg": encode_extra_grades(extra_grades),
                },
                tx_id=tx,
            )
        return 201, {"ok": True}

    if path.startswith("/classes/"):
        parts = path.strip("/").split("/")
        if len(parts) == 2:
            class_id = parts[1]
            if method == "GET":
                row = db.query_one("SELECT * FROM classes WHERE class_id = :id LIMIT 1", {"id": class_id})
                return 200, {"schoolClass": _class_json(row) if row else None}

            assert caller is not None
            if method == "PUT":
                grade = int(body.get("grade") or 0)
                name = str(body.get("name") or "").strip()
                extra_grades = [int(g) for g in (body.get("extraGrades") or []) if int(g) != grade]
                all_grades = sorted({grade, *extra_grades})
                with db.transaction() as tx:
                    current = db.query_one("SELECT * FROM classes WHERE class_id = :id LIMIT 1", {"id": class_id}, tx_id=tx)
                    if not current:
                        raise ApiError(404, "CLASS_NOT_FOUND", f"クラス「{class_id}」が見つかりません", {"classId": class_id})
                    if not can_manage_class(current.get("created_by"), caller["user_id"], caller["role"]):
                        raise ApiError(403, "CLASS_EDIT_PERMISSION", "このクラスを編集する権限がありません")
                    course_row = db.query_one(
                        "SELECT course_id, name, years FROM courses WHERE course_id = :id LIMIT 1",
                        {"id": current["course_id"]},
                        tx_id=tx,
                    )
                    if course_row:
                        course = _course_json(course_row)
                        if any(g < 1 or g > course["years"] for g in all_grades):
                            raise ApiError(400, "INVALID_GRADE", "学年が学科の修業年限を超えています", {"course": course})

                    if db.query_one(
                        """
                        SELECT class_id FROM classes
                        WHERE school_year = :y AND course_id = :c AND grade = :g AND name = :n AND class_id <> :id
                        LIMIT 1
                        """,
                        {"y": int(current["school_year"]), "c": current["course_id"], "g": grade, "n": name, "id": class_id},
                        tx_id=tx,
                    ):
                        raise ApiError(
                            409,
                            "DUPLICATE_CLASS_NAME",
                            "同じクラス名が既に存在します",
                            {
                                "schoolClass": {
                                    "id": class_id,
                                    "year": int(current["school_year"]),
                                    "courseId": current["course_id"],
                                    "grade": grade,
                                    "name": name,
                                }
                            },
                        )

                    db.execute(
                        "UPDATE classes SET grade = :g, extra_grades = :eg, name = :n WHERE class_id = :id",
                        {"g": grade, "eg": encode_extra_grades(extra_grades), "n": name, "id": class_id},
                        tx_id=tx,
                    )
                return 200, {"ok": True}

            if method == "DELETE":
                with db.transaction() as tx:
                    current = db.query_one("SELECT * FROM classes WHERE class_id = :id LIMIT 1", {"id": class_id}, tx_id=tx)
                    if not current:
                        raise ApiError(404, "CLASS_NOT_FOUND", f"クラス「{class_id}」が見つかりません", {"classId": class_id})
                    if not can_manage_class(current.get("created_by"), caller["user_id"], caller["role"]):
                        raise ApiError(403, "CLASS_EDIT_PERMISSION", "このクラスを削除する権限がありません")
                    for tbl in _BLOCKING_TABLES:
                        used = db.query_one(f"SELECT class_id FROM {tbl} WHERE class_id = :id LIMIT 1", {"id": class_id}, tx_id=tx)
                        if used:
                            raise ApiError(409, "CLASS_IN_USE", "関連データがあるためクラスを削除できません")
                    db.execute("DELETE FROM classes WHERE class_id = :id", {"id": class_id}, tx_id=tx)
                return 200, {"ok": True}

    return None
