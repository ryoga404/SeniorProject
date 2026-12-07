"""Settings routes (ApiAcademicConfigStore)."""

from __future__ import annotations

import json
from typing import Any

import db
from errors import ApiError
from routes.common import is_admin

ACADEMIC_CONFIG_KEY = "academic_config"
MAX_ACADEMIC_TERMS = 6
MAX_ACADEMIC_GRADES = 12
COMMON_GRADE_LABEL = "共通"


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


def handle(
    method: str,
    path: str,
    body: dict[str, Any],
    query: dict[str, str],
    caller: dict[str, Any] | None,
) -> tuple[int, Any] | None:
    if path != "/settings/academic":
        return None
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
