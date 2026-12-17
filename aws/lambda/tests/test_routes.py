"""Comprehensive unit & contract tests for AWS Lambda handler, db, s3_media, and all 9 routes."""

from __future__ import annotations

import json
import os
import pathlib
import sys
import types
import unittest
from contextlib import contextmanager
from typing import Any
from unittest import mock

LAMBDA_DIR = pathlib.Path(__file__).resolve().parent.parent
VENDOR_DIR = LAMBDA_DIR / "_vendor"
for p in (str(LAMBDA_DIR), str(VENDOR_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

os.environ["JWT_SECRET_VALUE"] = "test-secret-key-for-unit-tests-only-1234567890"
os.environ["MEDIA_BUCKET"] = "test-media-bucket"
os.environ["AWS_REGION"] = "ap-southeast-2"
os.environ["ALLOW_DEV_EMAIL_LOGIN"] = "true"

# Provide minimal boto3/botocore shims when running unit tests outside AWS Lambda runtime.
_captured_boto_clients: list[tuple[tuple[Any, ...], dict[str, Any]]] = []
if "boto3" not in sys.modules:
    boto3_mod = types.ModuleType("boto3")

    class _FakeS3Client:
        def generate_presigned_url(self, op: str, Params: dict[str, Any], ExpiresIn: int = 300) -> str:
            bucket = Params["Bucket"]
            key = Params["Key"]
            return f"https://{bucket}.s3.ap-southeast-2.amazonaws.com/{key}?op={op}&exp={ExpiresIn}"

        def head_object(self, Bucket: str, Key: str) -> dict[str, Any]:
            return {"ContentLength": 1024}

        def delete_object(self, Bucket: str, Key: str) -> dict[str, Any]:
            return {}

    def _fake_client(*args: Any, **kwargs: Any) -> Any:
        _captured_boto_clients.append((args, kwargs))
        return _FakeS3Client()

    boto3_mod.client = _fake_client  # type: ignore[attr-defined]
    sys.modules["boto3"] = boto3_mod

if "botocore" not in sys.modules:
    botocore_mod = types.ModuleType("botocore")
    config_mod = types.ModuleType("botocore.config")
    exc_mod = types.ModuleType("botocore.exceptions")

    class _Config:
        def __init__(self, **kwargs: Any) -> None:
            self.kwargs = kwargs

    class _ClientError(Exception):
        def __init__(self, response: dict[str, Any], operation_name: str = "") -> None:
            super().__init__(str(response))
            self.response = response
            self.operation_name = operation_name

    config_mod.Config = _Config  # type: ignore[attr-defined]
    exc_mod.ClientError = _ClientError  # type: ignore[attr-defined]
    sys.modules["botocore"] = botocore_mod
    sys.modules["botocore.config"] = config_mod
    sys.modules["botocore.exceptions"] = exc_mod

import auth_jwt  # noqa: E402
import db  # noqa: E402
import handler  # noqa: E402
import pg8000.native as pg  # noqa: E402
import s3_media  # noqa: E402
from errors import ApiError  # noqa: E402
from routes import (  # noqa: E402
    application as application_routes,
    auth as auth_routes,
    chat as chat_routes,
    class_room as class_room_routes,
    notification as notification_routes,
    records as records_routes,
    school_class as school_class_routes,
    settings as settings_routes,
    subject as subject_routes,
    timetable as timetable_routes,
)


@contextmanager
def _fake_tx():
    yield "tx-test"


def _make_event(
    method: str,
    path: str,
    body: dict[str, Any] | str | None = None,
    query: dict[str, str] | None = None,
    token: str | None = None,
) -> dict[str, Any]:
    headers: dict[str, str] = {}
    if token:
        headers["authorization"] = f"Bearer {token}"
    raw_body = body if isinstance(body, str) else (json.dumps(body) if body is not None else None)
    return {
        "requestContext": {"http": {"method": method}},
        "rawPath": path,
        "queryStringParameters": query or {},
        "headers": headers,
        "body": raw_body,
    }


class S3MediaTest(unittest.TestCase):
    def setUp(self) -> None:
        s3_media._s3_client = None
        _captured_boto_clients.clear()

    def test_client_uses_regional_virtual_host_endpoint(self) -> None:
        url = s3_media.presign_put("chat/D:u1:u2/img-1.png", "image/png")
        self.assertIn("s3.ap-southeast-2.amazonaws.com", url)
        self.assertEqual(len(_captured_boto_clients), 1)
        args, kwargs = _captured_boto_clients[0]
        self.assertEqual(args, ("s3",))
        self.assertEqual(kwargs["region_name"], "ap-southeast-2")
        self.assertEqual(kwargs["endpoint_url"], "https://s3.ap-southeast-2.amazonaws.com")
        cfg = kwargs["config"]
        self.assertEqual(cfg.kwargs["signature_version"], "s3v4")
        self.assertEqual(cfg.kwargs["s3"], {"addressing_style": "virtual"})

    def test_validate_s3_key_blocks_traversal_and_prefix_mismatch(self) -> None:
        self.assertEqual(
            s3_media.validate_s3_key("chat/D:u1:u2/img-1.png", "chat/D:u1:u2/"),
            "chat/D:u1:u2/img-1.png",
        )
        for bad in ("", "../secret", "/etc/passwd", "chat/other/img.png", "chat/D:u1:u2/../x"):
            with self.assertRaises(ApiError) as ctx:
                s3_media.validate_s3_key(bad, "chat/D:u1:u2/")
            self.assertEqual(ctx.exception.status_code, 400)


class DbRetryLogicTest(unittest.TestCase):
    def test_transient_vs_constraint_errors(self) -> None:
        self.assertFalse(db._is_transient_error(pg.DatabaseError({"C": "23505", "M": "unique_violation"})))
        self.assertFalse(db._is_transient_error(pg.DatabaseError({"C": "23503", "M": "fk_violation"})))
        self.assertFalse(db._is_transient_error(pg.DatabaseError({"C": "42601", "M": "syntax_error"})))
        self.assertTrue(db._is_transient_error(pg.DatabaseError({"C": "08006", "M": "connection_failure"})))
        self.assertTrue(db._is_transient_error(pg.DatabaseError({"C": "57P03", "M": "cannot_connect_now"})))
        self.assertTrue(db._is_transient_error(OSError("broken pipe")))
        self.assertTrue(db._is_transient_error(TimeoutError("timed out")))
        self.assertTrue(db._is_transient_error(pg.InterfaceError("closed")))


class HandlerRoutingAndAuthTest(unittest.TestCase):
    def test_options_cors_and_unauthenticated_and_malformed_json(self) -> None:
        res_opt = handler.lambda_handler(_make_event("OPTIONS", "/users"), None)
        self.assertEqual(res_opt["statusCode"], 204)

        res_unauth = handler.lambda_handler(_make_event("GET", "/users"), None)
        self.assertEqual(res_unauth["statusCode"], 401)
        self.assertEqual(json.loads(res_unauth["body"])["code"], "UNAUTHORIZED")

        token = auth_jwt.encode_jwt("u-admin", "admin")
        with mock.patch.object(db, "query_one", return_value={"user_id": "u-admin", "role": "admin"}):
            res_bad_json = handler.lambda_handler(_make_event("POST", "/courses", body="{not-json", token=token), None)
            self.assertEqual(res_bad_json["statusCode"], 400)
            self.assertEqual(json.loads(res_bad_json["body"])["code"], "INVALID_JSON")

            res_404 = handler.lambda_handler(_make_event("GET", "/no-such-route", token=token), None)
            self.assertEqual(res_404["statusCode"], 404)

    def test_url_encoded_direct_room_path_dispatches_to_chat_presign(self) -> None:
        token = auth_jwt.encode_jwt("u1", "student")

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u1", "role": "student"}
            if "FROM chat_room_members" in sql:
                assert params is not None
                self.assertEqual(params["rid"], "D:u1:u2")
                return {"room_id": "D:u1:u2"}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_query_one):
            res = handler.lambda_handler(
                _make_event(
                    "POST",
                    "/chat/rooms/D%3Au1%3Au2/attachments/presign",
                    body={"kind": "image", "mime": "image/png", "size": 2048},
                    token=token,
                ),
                None,
            )
        self.assertEqual(res["statusCode"], 200)
        payload = json.loads(res["body"])
        self.assertTrue(payload["s3Key"].startswith("chat/D:u1:u2/img-"))
        self.assertIn("s3.ap-southeast-2.amazonaws.com", payload["uploadUrl"])

    def test_single_session_enforcement_for_non_students_only(self) -> None:
        # 1. Staff token with old sid is rejected with 401 SESSION_REPLACED
        old_token = auth_jwt.encode_jwt("u-teacher", "teacher", session_id="sid-old")
        new_token = auth_jwt.encode_jwt("u-teacher", "teacher", session_id="sid-new")
        with mock.patch.object(
            db,
            "query_one",
            return_value={"user_id": "u-teacher", "role": "teacher", "active_session_id": "sid-new"},
        ):
            res_old = handler.lambda_handler(_make_event("GET", "/courses", token=old_token), None)
            self.assertEqual(res_old["statusCode"], 401)
            body_old = json.loads(res_old["body"])
            self.assertEqual(body_old["code"], "SESSION_REPLACED")
            self.assertIn("別の端末", body_old["message"])

        with mock.patch.object(
            db,
            "query_one",
            return_value={"user_id": "u-teacher", "role": "teacher", "active_session_id": "sid-new"},
        ), mock.patch.object(db, "query", return_value=[]):
            res_new = handler.lambda_handler(_make_event("GET", "/courses", token=new_token), None)
            self.assertEqual(res_new["statusCode"], 200)

        # 2. Student tokens are allowed concurrently (never rejected by active_session_id)
        stu_token = auth_jwt.encode_jwt("u-stu", "student")
        with mock.patch.object(
            db,
            "query_one",
            return_value={"user_id": "u-stu", "role": "student", "active_session_id": "other-sid"},
        ), mock.patch.object(db, "query", return_value=[]):
            res_stu = handler.lambda_handler(_make_event("GET", "/courses", token=stu_token), None)
            self.assertEqual(res_stu["statusCode"], 200)

        # 3. dev-login issues sid & updates active_session_id for staff, but not for students
        exec_calls: list[tuple[str, dict[str, Any]]] = []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            exec_calls.append((sql, params or {}))
            return 1

        with mock.patch.object(
            db,
            "query_one",
            side_effect=[
                {"user_id": "u-admin", "email": "admin@example.com", "password_hash": "", "role": "admin", "institution_code": "EDCKCS01", "institution_name": "KCS北九州情報専門学校"},
            ],
        ), mock.patch.object(db, "execute", side_effect=fake_exec):
            status, body = auth_routes.handle("POST", "/auth/dev-login", {"email": "admin@example.com", "institutionCode": "EDCKCS01"}, {}, None)  # type: ignore[misc]
        self.assertEqual(status, 200)
        claims = auth_jwt.decode_jwt(body["token"])
        self.assertTrue(claims.get("sid"))
        self.assertEqual(len(exec_calls), 1)
        self.assertIn("active_session_id", exec_calls[0][0])
        self.assertEqual(exec_calls[0][1]["sid"], claims["sid"])

        exec_calls.clear()
        with mock.patch.object(
            db,
            "query_one",
            side_effect=[
                {"user_id": "u-stu", "email": "stu@example.com", "password_hash": "", "role": "student", "institution_code": "EDCKCS01", "institution_name": "KCS北九州情報専門学校"},
                {"last_name": "山田", "first_name": "太郎", "student_number": "S001"},
            ],
        ), mock.patch.object(db, "execute", side_effect=fake_exec):
            status, body = auth_routes.handle("POST", "/auth/dev-login", {"email": "stu@example.com", "institutionCode": "EDCKCS01"}, {}, None)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertNotIn("sid", auth_jwt.decode_jwt(body["token"]))
        self.assertEqual(exec_calls, [])


class AuthRoutesTest(unittest.TestCase):
    def test_initial_admin_forwards_display_name_and_basic_information(self) -> None:
        body = {
            "email": "admin@example.com",
            "password": "password1",
            "displayName": "管理者 太郎",
            "gender": "男性",
            "address": "東京都千代田区1-2-3",
            "birthDate": "19800102",
            "phone1": "0312345678",
            "phone2": "09012345678",
            "institutionCode": "EDCKCS01",
        }
        user = {
            "id": "u-admin",
            "email": body["email"],
            "role": "admin",
            "displayName": body["displayName"],
            "number": None,
            "institutionCode": "EDCKCS01",
            "institutionName": "KCS北九州情報専門学校",
        }
        with mock.patch.object(
            auth_routes, "_create_user_internal", return_value=user
        ) as create_user, mock.patch.object(
            auth_routes, "_issue_session_token", return_value="token"
        ):
            status, response = auth_routes.handle(
                "POST", "/auth/initial-admin", body, {}, None  # type: ignore[misc]
            )

        self.assertEqual(status, 201)
        self.assertEqual(response["user"]["displayName"], "管理者 太郎")
        self.assertEqual(response["token"], "token")
        create_user.assert_called_once_with(
            {"role": "admin", **body},
            initial_setup=True,
        )

    def test_admin_app_user_uses_registered_display_name(self) -> None:
        user = auth_routes._load_app_user(
            {
                "user_id": "u-admin",
                "email": "admin@example.com",
                "role": "admin",
                "display_name": "管理者 太郎",
            }
        )
        self.assertEqual(user["displayName"], "管理者 太郎")

    def test_create_admin_persists_name_and_basic_information(self) -> None:
        body = {
            "role": "admin",
            "email": "admin@example.com",
            "password": "password1",
            "displayName": "管理者 太郎",
            "gender": "男性",
            "address": "東京都千代田区1-2-3",
            "birthDate": "19800102",
            "phone1": "0312345678",
            "phone2": "09012345678",
            "institutionCode": "EDCKCS01",
        }

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), mock.patch.object(
            db, "query_one", side_effect=fake_query
        ), mock.patch.object(db, "execute") as execute:
            user = auth_routes._create_user_internal(body, initial_setup=True)

        self.assertEqual(user["displayName"], "管理者 太郎")
        self.assertEqual(user["institutionCode"], "EDCKCS01")
        statements = [call.args for call in execute.call_args_list]
        user_insert = next(args for args in statements if "INSERT INTO users" in args[0])
        admin_insert = next(
            args for args in statements if "INSERT INTO admin_masters" in args[0]
        )
        self.assertEqual(user_insert[1]["display_name"], "管理者 太郎")
        self.assertEqual(user_insert[1]["institution_code"], "EDCKCS01")
        self.assertEqual(admin_insert[1]["gender"], "男性")
        self.assertEqual(admin_insert[1]["addr"], "東京都千代田区1-2-3")
        self.assertEqual(admin_insert[1]["bd"], "19800102")
        self.assertEqual(admin_insert[1]["p2"], "09012345678")

    def test_teacher_cannot_modify_admin_by_downgrading_role(self) -> None:
        caller = {"user_id": "u-teacher", "role": "teacher"}
        with mock.patch.object(db, "query_one", return_value={"user_id": "u-admin", "role": "admin"}):
            with self.assertRaises(ApiError) as ctx:
                auth_routes.handle(
                    "PUT",
                    "/users/u-admin",
                    {
                        "role": "student",
                        "email": "hijack@example.com",
                        "lastName": "A",
                        "firstName": "B",
                        "number": "S999",
                    },
                    {},
                    caller,
                )
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertEqual(ctx.exception.code, "USER_PERMISSION_DENIED")

    def test_update_user_requires_name_and_number_for_student(self) -> None:
        caller = {"user_id": "u-admin", "role": "admin"}
        with mock.patch.object(db, "query_one", return_value={"user_id": "u-stu", "role": "student"}):
            with self.assertRaises(ApiError) as ctx:
                auth_routes.handle(
                    "PUT",
                    "/users/u-stu",
                    {"role": "student", "email": "stu@example.com", "lastName": "", "firstName": "Taro", "number": "S1"},
                    {},
                    caller,
                )
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertEqual(ctx.exception.code, "INVALID_USER_INPUT")

    def test_user_icon_permission_and_presign(self) -> None:
        caller = {"user_id": "u-stu1", "role": "student"}
        with self.assertRaises(ApiError) as ctx:
            auth_routes.handle("POST", "/users/u-stu2/icon/presign", {"size": 100}, {}, caller)
        self.assertEqual(ctx.exception.status_code, 403)

        status, body = auth_routes.handle("POST", "/users/u-stu1/icon/presign", {"size": 100}, {}, caller)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body["s3Key"], "icons/users/u-stu1.png")
        self.assertIn("s3.ap-southeast-2.amazonaws.com", body["uploadUrl"])

    def test_student_course_ids_create_update_and_profile(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin", "institution_code": "EDCKCS01"}

        # 1. POST /users saves ordered deduplicated courseIds
        exec_calls: list[tuple[str, dict[str, Any]]] = []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            exec_calls.append((sql, params or {}))
            return 1

        def fake_create_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "FROM courses" in sql:
                assert params is not None
                return {"course_id": params["cid"]} if params["cid"] in ("IS", "AI") else None
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_create_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, _ = auth_routes.handle(
                "POST",
                "/users",
                {
                    "role": "student",
                    "email": "s1@example.com",
                    "lastName": "山田",
                    "firstName": "太郎",
                    "number": "S001",
                    "courseIds": ["AI", "IS", "AI"],
                },
                {},
                admin,
            )  # type: ignore[misc]
        self.assertEqual(status, 201)
        course_inserts = [(p["cid"], p["so"]) for s, p in exec_calls if "INSERT INTO student_courses" in s]
        self.assertEqual(course_inserts, [("AI", 0), ("IS", 1)])

        # Unknown courseId returns 400 INVALID_USER_INPUT
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_create_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            with self.assertRaises(ApiError) as ctx_bad:
                auth_routes.handle(
                    "POST",
                    "/users",
                    {
                        "role": "student",
                        "email": "s2@example.com",
                        "lastName": "佐藤",
                        "firstName": "花子",
                        "number": "S002",
                        "courseIds": ["NO_SUCH_COURSE"],
                    },
                    {},
                    admin,
                )
        self.assertEqual(ctx_bad.exception.status_code, 400)
        self.assertEqual(ctx_bad.exception.code, "INVALID_USER_INPUT")

        # 2. PUT /users/{id} without courseIds preserves existing student_courses
        exec_calls.clear()

        def fake_update_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "FROM users WHERE user_id" in sql:
                return {"user_id": "u-stu", "role": "student", "institution_code": "EDCKCS01"}
            if "FROM courses" in sql:
                assert params is not None
                return {"course_id": params["cid"]}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_update_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, _ = auth_routes.handle(
                "PUT",
                "/users/u-stu",
                {"role": "student", "email": "s1@example.com", "lastName": "山田", "firstName": "太郎", "number": "S001"},
                {},
                admin,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertFalse(any("student_courses" in s for s, _ in exec_calls))

        # PUT /users/{id} with courseIds=[] clears student_courses
        exec_calls.clear()
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_update_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, _ = auth_routes.handle(
                "PUT",
                "/users/u-stu",
                {
                    "role": "student",
                    "email": "s1@example.com",
                    "lastName": "山田",
                    "firstName": "太郎",
                    "number": "S001",
                    "courseIds": [],
                },
                {},
                admin,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertTrue(any("DELETE FROM student_courses" in s for s, _ in exec_calls))
        self.assertFalse(any("INSERT INTO student_courses" in s for s, _ in exec_calls))

        # 3. GET /users/{id}/profile returns ordered courseIds for students
        def fake_profile_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u-stu", "email": "s1@example.com", "role": "student"}
            if "FROM students" in sql:
                return {"last_name": "山田", "first_name": "太郎", "student_number": "S001"}
            if "FROM student_masters" in sql:
                return {"last_name": "山田", "first_name": "太郎"}
            return None

        def fake_profile_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM user_emails" in sql:
                return [{"kind": "login", "email": "s1@example.com"}]
            if "FROM student_courses" in sql:
                return [{"course_id": "AI"}, {"course_id": "IS"}]
            return []

        with mock.patch.object(db, "query_one", side_effect=fake_profile_query_one), \
             mock.patch.object(db, "query", side_effect=fake_profile_query):
            status, body = auth_routes.handle("GET", "/users/u-stu/profile", {}, {}, admin)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body["profile"]["courseIds"], ["AI", "IS"])

    def test_create_additional_admin_enforces_limit_of_three(self) -> None:
        admin = {"user_id": "u-admin-1", "role": "admin", "institution_code": "EDCKCS01"}
        senior = {"user_id": "u-senior", "role": "teacher_senior", "institution_code": "EDCKCS01"}
        body = {
            "role": "admin",
            "email": "admin2@example.com",
            "password": "password1",
            "displayName": "管理者 二郎",
        }

        # 1. Non-admin cannot create admin
        with self.assertRaises(ApiError) as ctx_perm:
            auth_routes.handle("POST", "/users", body, {}, senior)
        self.assertEqual(ctx_perm.exception.status_code, 403)
        self.assertEqual(ctx_perm.exception.code, "USER_PERMISSION_DENIED")

        # 2. Admin can create another admin while total < 3 (acquires advisory lock)
        exec_calls: list[str] = []

        def fake_query_ok(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "COUNT(*) AS count FROM users WHERE role = 'admin'" in sql:
                return {"count": 2}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_ok), \
             mock.patch.object(db, "execute", side_effect=lambda sql, *args, **kwargs: exec_calls.append(sql) or 1):
            status, resp = auth_routes.handle("POST", "/users", body, {}, admin)  # type: ignore[misc]
        self.assertEqual(status, 201)
        self.assertEqual(resp["user"]["role"], "admin")
        self.assertEqual(resp["user"]["displayName"], "管理者 二郎")
        self.assertTrue(any("pg_advisory_xact_lock" in sql for sql in exec_calls))

        # 3. Admin creation fails with 409 ADMIN_LIMIT_REACHED when 3 admins already exist
        def fake_query_full(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "COUNT(*) AS count FROM users WHERE role = 'admin'" in sql:
                return {"count": 3}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_full), \
             mock.patch.object(db, "execute") as mock_exec:
            with self.assertRaises(ApiError) as ctx_limit:
                auth_routes.handle("POST", "/users", body, {}, admin)
        self.assertEqual(ctx_limit.exception.status_code, 409)
        self.assertEqual(ctx_limit.exception.code, "ADMIN_LIMIT_REACHED")
        self.assertFalse(any("INSERT INTO users" in call.args[0] for call in mock_exec.call_args_list))

    def test_update_user_role_change_permissions(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin", "institution_code": "EDCKCS01"}
        senior = {"user_id": "u-senior", "role": "teacher_senior", "institution_code": "EDCKCS01"}
        teacher = {"user_id": "u-teacher", "role": "teacher", "institution_code": "EDCKCS01"}

        # 1. Teacher can change role between subordinate teacher roles (teacher_clerk -> teacher_publicity)
        def fake_update_clerk(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "FROM users WHERE user_id" in sql:
                return {"user_id": "u-clerk", "role": "teacher_clerk", "institution_code": "EDCKCS01"}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_update_clerk), \
             mock.patch.object(db, "execute", return_value=1):
            status, resp = auth_routes.handle(
                "PUT",
                "/users/u-clerk",
                {
                    "role": "teacher_publicity",
                    "email": "clerk@example.com",
                    "lastName": "鈴木",
                    "firstName": "一郎",
                    "number": "T010",
                },
                {},
                teacher,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(resp["user"]["role"], "teacher_publicity")

        # 2. Denied role changes
        denied_cases = [
            (senior, "u-t", "teacher", "teacher_senior"),
            (admin, "u-t", "teacher", "admin"),
            (admin, "u-a", "admin", "teacher"),
            (admin, "u-s", "student", "teacher"),
            (admin, "u-t", "teacher", "student"),
        ]
        for actor, target_uid, cur_role, next_role in denied_cases:
            with mock.patch.object(db, "query_one", return_value={"user_id": target_uid, "role": cur_role, "institution_code": "EDCKCS01"}):
                with self.assertRaises(ApiError) as ctx:
                    auth_routes.handle(
                        "PUT",
                        f"/users/{target_uid}",
                        {
                            "role": next_role,
                            "email": "user@example.com",
                            "lastName": "山田",
                            "firstName": "花子",
                            "number": "U100",
                            "displayName": "管理者",
                        },
                        {},
                        actor,
                    )
            self.assertEqual(ctx.exception.status_code, 403, f"Expected 403 for {actor['role']}: {cur_role}->{next_role}")
            self.assertEqual(ctx.exception.code, "USER_PERMISSION_DENIED")

        # 3. Admin can update another admin without changing role
        def fake_update_admin(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            if "FROM users WHERE user_id" in sql:
                return {"user_id": "u-admin-2", "role": "admin", "institution_code": "EDCKCS01"}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_update_admin), \
             mock.patch.object(db, "execute", return_value=1):
            status, resp = auth_routes.handle(
                "PUT",
                "/users/u-admin-2",
                {
                    "role": "admin",
                    "email": "admin2@example.com",
                    "displayName": "管理者 二郎（更新）",
                },
                {},
                admin,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(resp["user"]["role"], "admin")
        self.assertEqual(resp["user"]["displayName"], "管理者 二郎（更新）")

    def test_public_institutions_list_and_verify(self) -> None:
        with mock.patch.object(
            db,
            "query",
            return_value=[
                {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"},
                {"institution_code": "EDCKCS02", "name": "KCS福岡情報専門学校"},
            ],
        ):
            res_list = handler.lambda_handler(_make_event("GET", "/institutions"), None)
        self.assertEqual(res_list["statusCode"], 200)
        self.assertEqual(
            json.loads(res_list["body"]),
            {
                "institutions": [
                    {"code": "EDCKCS01", "name": "KCS北九州情報専門学校"},
                    {"code": "EDCKCS02", "name": "KCS福岡情報専門学校"},
                ]
            },
        )

        def fake_verify_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            assert params is not None
            if params.get("code") == "EDCKCS01":
                return {"institution_code": "EDCKCS01", "name": "KCS北九州情報専門学校"}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_verify_query_one):
            res_ok = handler.lambda_handler(
                _make_event("POST", "/institutions/verify", body={"code": " edckcs01 "}),
                None,
            )
            self.assertEqual(res_ok["statusCode"], 200)
            self.assertEqual(
                json.loads(res_ok["body"]),
                {"institution": {"code": "EDCKCS01", "name": "KCS北九州情報専門学校"}},
            )

            res_missing = handler.lambda_handler(
                _make_event("POST", "/institutions/verify", body={"code": "UNKNOWN99"}),
                None,
            )
            self.assertEqual(res_missing["statusCode"], 404)
            self.assertEqual(json.loads(res_missing["body"])["code"], "INSTITUTION_NOT_FOUND")

            res_invalid = handler.lambda_handler(
                _make_event("POST", "/institutions/verify", body={"code": ""}),
                None,
            )
            self.assertEqual(res_invalid["statusCode"], 400)
            self.assertEqual(json.loads(res_invalid["body"])["code"], "INVALID_USER_INPUT")

    def test_cross_institution_login_is_rejected_without_enumeration(self) -> None:
        # Simulate user existing in EDCKCS01 only; queries for EDCKCS02 return None.
        def fake_user_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if params and params.get("inst") == "EDCKCS01":
                return {
                    "user_id": "u-1",
                    "email": "s1@example.com",
                    "password_hash": "",
                    "role": "student",
                    "institution_code": "EDCKCS01",
                    "institution_name": "KCS北九州情報専門学校",
                }
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_user_query):
            with self.assertRaises(ApiError) as ctx_dest:
                auth_routes.handle(
                    "POST",
                    "/auth/login-destinations",
                    {"email": "s1@example.com", "institutionCode": "EDCKCS02"},
                    {},
                    None,
                )
            self.assertEqual(ctx_dest.exception.status_code, 401)
            self.assertEqual(ctx_dest.exception.code, "INVALID_CREDENTIALS")

            status_issue, body_issue = auth_routes.handle(
                "POST",
                "/auth/otp/issue",
                {"email": "s1@example.com", "kind": "login", "institutionCode": "EDCKCS02"},
                {},
                None,
            )  # type: ignore[misc]
            self.assertEqual(status_issue, 200)
            self.assertIsNone(body_issue["issued"])

            status_discard, body_discard = auth_routes.handle(
                "POST",
                "/auth/otp/discard",
                {"email": "s1@example.com", "institutionCode": "EDCKCS02"},
                {},
                None,
            )  # type: ignore[misc]
            self.assertEqual(status_discard, 200)
            self.assertEqual(body_discard, {"ok": True})

            with self.assertRaises(ApiError) as ctx_verify:
                auth_routes.handle(
                    "POST",
                    "/auth/otp/verify",
                    {"email": "s1@example.com", "code": "123456", "institutionCode": "EDCKCS02"},
                    {},
                    None,
                )
            self.assertEqual(ctx_verify.exception.status_code, 401)
            self.assertEqual(ctx_verify.exception.code, "INVALID_LOGIN_CODE")

            with self.assertRaises(ApiError) as ctx_dev:
                auth_routes.handle(
                    "POST",
                    "/auth/dev-login",
                    {"email": "s1@example.com", "institutionCode": "EDCKCS02"},
                    {},
                    None,
                )
            self.assertEqual(ctx_dev.exception.status_code, 401)
            self.assertEqual(ctx_dev.exception.code, "INVALID_CREDENTIALS")

    def test_initial_admin_requires_valid_institution_code(self) -> None:
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None):
            with self.assertRaises(ApiError) as ctx_empty:
                auth_routes.handle(
                    "POST",
                    "/auth/initial-admin",
                    {"email": "a@example.com", "password": "password1", "institutionCode": ""},
                    {},
                    None,
                )
            self.assertEqual(ctx_empty.exception.status_code, 400)

            with self.assertRaises(ApiError) as ctx_missing:
                auth_routes.handle(
                    "POST",
                    "/auth/initial-admin",
                    {"email": "a@example.com", "password": "password1", "institutionCode": "NOPE01"},
                    {},
                    None,
                )
            self.assertEqual(ctx_missing.exception.status_code, 404)
            self.assertEqual(ctx_missing.exception.code, "INSTITUTION_NOT_FOUND")

    def test_user_creation_inherits_institution_and_blocks_cross_institution_for_non_admin(self) -> None:
        teacher = {"user_id": "u-t1", "role": "teacher", "institution_code": "EDCKCS01"}
        admin = {"user_id": "u-a1", "role": "admin", "institution_code": "EDCKCS01"}

        with self.assertRaises(ApiError) as ctx_cross:
            auth_routes.handle(
                "POST",
                "/users",
                {
                    "role": "student",
                    "email": "s1@example.com",
                    "lastName": "山田",
                    "firstName": "太郎",
                    "number": "S001",
                    "institutionCode": "EDCKCS02",
                },
                {},
                teacher,
            )
        self.assertEqual(ctx_cross.exception.status_code, 403)
        self.assertEqual(ctx_cross.exception.code, "USER_PERMISSION_DENIED")

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM institutions" in sql:
                code = (params or {}).get("code")
                return {"institution_code": code, "name": "KCS福岡情報専門学校"}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query), \
             mock.patch.object(db, "execute", return_value=1):
            status_t, resp_t = auth_routes.handle(
                "POST",
                "/users",
                {
                    "role": "student",
                    "email": "s1@example.com",
                    "lastName": "山田",
                    "firstName": "太郎",
                    "number": "S001",
                },
                {},
                teacher,
            )  # type: ignore[misc]
            self.assertEqual(status_t, 201)
            self.assertEqual(resp_t["user"]["institutionCode"], "EDCKCS01")

            status_a, resp_a = auth_routes.handle(
                "POST",
                "/users",
                {
                    "role": "student",
                    "email": "s2@example.com",
                    "lastName": "佐藤",
                    "firstName": "花子",
                    "number": "S002",
                    "institutionCode": "EDCKCS02",
                },
                {},
                admin,
            )  # type: ignore[misc]
            self.assertEqual(status_a, 201)
            self.assertEqual(resp_a["user"]["institutionCode"], "EDCKCS02")

    def test_authenticate_rejects_disabled_institution_token(self) -> None:
        token = auth_jwt.encode_jwt("u-stu", "student")
        with mock.patch.object(
            db,
            "query_one",
            return_value={
                "user_id": "u-stu",
                "role": "student",
                "active_session_id": None,
                "institution_code": "EDCKCS02",
                "institution_enabled": False,
            },
        ):
            res = handler.lambda_handler(_make_event("GET", "/courses", token=token), None)
        self.assertEqual(res["statusCode"], 401)
        self.assertEqual(json.loads(res["body"])["code"], "INVALID_CREDENTIALS")


class SchoolClassRoutesTest(unittest.TestCase):
    def test_update_course_rejects_invalid_years(self) -> None:
        caller = {"user_id": "u-admin", "role": "admin"}
        with self.assertRaises(ApiError) as ctx:
            school_class_routes.handle("PUT", "/courses/IS", {"name": "情報科", "years": 0}, {}, caller)
        self.assertEqual(ctx.exception.status_code, 400)

    def test_update_class_duplicate_name_includes_school_class_details(self) -> None:
        caller = {"user_id": "u-admin", "role": "admin"}
        responses = [
            {"class_id": "C1", "school_year": 2026, "course_id": "IS", "grade": 1, "name": "1A", "created_by": "u-admin"},
            {"course_id": "IS", "name": "情報科", "years": 3},
            {"class_id": "C2"},  # duplicate name match
        ]
        with mock.patch.object(db, "transaction", _fake_tx), mock.patch.object(db, "query_one", side_effect=responses):
            with self.assertRaises(ApiError) as ctx:
                school_class_routes.handle(
                    "PUT",
                    "/classes/C1",
                    {"grade": 1, "name": "1B", "extraGrades": []},
                    {},
                    caller,
                )
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertEqual(ctx.exception.code, "DUPLICATE_CLASS_NAME")
        self.assertIn("schoolClass", ctx.exception.details)
        self.assertEqual(ctx.exception.details["schoolClass"]["name"], "1B")


class SubjectAndTimetableRoutesTest(unittest.TestCase):
    def test_subject_rejects_more_than_three_teachers(self) -> None:
        caller = {"user_id": "u-admin", "role": "admin"}
        with mock.patch.object(db, "transaction", _fake_tx), mock.patch.object(db, "query_one", return_value=None):
            with self.assertRaises(ApiError) as ctx:
                subject_routes.handle(
                    "POST",
                    "/subjects",
                    {"id": "S1", "name": "数学", "term": "firstHalf", "grade": 1, "teacherNumbers": ["T1", "T2", "T3", "T4"]},
                    {},
                    caller,
                )
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertEqual(ctx.exception.code, "SUBJECT_ERROR")

    def test_subject_credits_create_update_get_and_validation(self) -> None:
        caller = {"user_id": "u-admin", "role": "admin"}
        exec_calls: list[tuple[str, dict[str, Any]]] = []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            exec_calls.append((sql, params or {}))
            return 1

        # 1. Create with valid credits
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, _ = subject_routes.handle(
                "POST",
                "/subjects",
                {"id": "NW", "name": "ネットワーク", "term": "firstHalf", "grade": 1, "credits": 2},
                {},
                caller,
            )  # type: ignore[misc]
        self.assertEqual(status, 201)
        self.assertEqual(exec_calls[0][1]["credits"], 2)

        # 2. Update clearing credits to None
        exec_calls.clear()
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, _ = subject_routes.handle(
                "PUT",
                "/subjects/NW",
                {"name": "ネットワーク", "term": "firstHalf", "grade": 1, "credits": None},
                {},
                caller,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertIsNone(exec_calls[0][1]["credits"])

        # 3. GET returns credits
        with mock.patch.object(
            db,
            "query",
            return_value=[
                {
                    "subject_id": "NW",
                    "name": "ネットワーク",
                    "term": "firstHalf",
                    "grade": 1,
                    "department": "情報システム科",
                    "absence_limit": 5,
                    "credits": 4,
                    "teacher_number1": None,
                    "teacher_number2": None,
                    "teacher_number3": None,
                }
            ],
        ):
            status, body = subject_routes.handle("GET", "/subjects", {}, {}, caller)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body["subjects"][0]["credits"], 4)

        # 4. Invalid credits rejected with 400 SUBJECT_ERROR
        for bad in (0, -1, 100, 1.5, True, "abc"):
            with self.assertRaises(ApiError) as ctx:
                subject_routes.handle(
                    "POST",
                    "/subjects",
                    {"id": "BAD", "name": "不正", "term": "firstHalf", "grade": 1, "credits": bad},
                    {},
                    caller,
                )
            self.assertEqual(ctx.exception.status_code, 400)
            self.assertEqual(ctx.exception.code, "SUBJECT_ERROR")

    def test_timetable_event_validation_error_code(self) -> None:
        caller = {"user_id": "u-teacher", "role": "teacher"}
        with self.assertRaises(ApiError) as ctx:
            timetable_routes.handle(
                "PUT",
                "/timetable/events",
                {"classId": "C1", "date": "2026-10-05", "title": "   ", "note": ""},
                {},
                caller,
            )
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertEqual(ctx.exception.code, "INVALID_TIMETABLE_EVENT")

    def test_timetable_invalid_period(self) -> None:
        caller = {"user_id": "u-teacher", "role": "teacher"}
        with self.assertRaises(ApiError) as ctx:
            timetable_routes.handle(
                "PUT",
                "/timetable/entries",
                {"classId": "C1", "date": "2026-10-05", "period": 9, "subjectId": "NW", "subjectName": "NW"},
                {},
                caller,
            )
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertEqual(ctx.exception.code, "INVALID_TIMETABLE_PERIOD")

    def test_timetable_period_validation_uses_configured_period_count(self) -> None:
        caller = {"user_id": "u-teacher", "role": "teacher"}
        stored_config: dict[str, str] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            p = params or {}
            if "FROM app_config" in sql:
                val = stored_config.get(p.get("key", ""))
                return {"value": val} if val is not None else None
            if "FROM subjects" in sql:
                return {"subject_id": p["sid"]}
            if "FROM classes" in sql:
                return {"class_id": p["cid"]}
            return None

        base_entry = {
            "classId": "C1",
            "date": "2026-10-05",
            "subjectId": "NW",
            "subjectName": "ネットワーク",
        }
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", return_value=1):
            # Default config (5 periods) rejects period 6 and reports periodCount=5
            with self.assertRaises(ApiError) as ctx_default:
                timetable_routes.handle("PUT", "/timetable/entries", {**base_entry, "period": 6}, {}, caller)
            self.assertEqual(ctx_default.exception.status_code, 400)
            self.assertEqual(ctx_default.exception.code, "INVALID_TIMETABLE_PERIOD")
            self.assertEqual(ctx_default.exception.details, {"period": 6, "periodCount": 5})

            # Configured 6 periods allows period 6 and rejects period 7 with periodCount=6
            stored_config[settings_routes.TIMETABLE_CONFIG_KEY] = json.dumps(
                {
                    "periods": [
                        *settings_routes.DEFAULT_TIMETABLE_PERIODS,
                        {"period": 6, "startMinute": 1080, "endMinute": 1170},
                    ]
                }
            )
            status, payload = timetable_routes.handle(
                "PUT", "/timetable/entries", {**base_entry, "period": 6}, {}, caller
            )  # type: ignore[misc]
            self.assertEqual(status, 200)
            self.assertEqual(payload, {"ok": True})

            with self.assertRaises(ApiError) as ctx_six:
                timetable_routes.handle("PUT", "/timetable/entries", {**base_entry, "period": 7}, {}, caller)
            self.assertEqual(ctx_six.exception.status_code, 400)
            self.assertEqual(ctx_six.exception.code, "INVALID_TIMETABLE_PERIOD")
            self.assertEqual(ctx_six.exception.details, {"period": 7, "periodCount": 6})

    def test_student_personal_timetable_crud_merge_and_lock(self) -> None:
        student = {"user_id": "u-stu1", "role": "student"}
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        shared: dict[tuple[str, str, int], dict[str, Any]] = {}
        personal: dict[tuple[str, str, str, int], dict[str, Any]] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            p = params or {}
            if "FROM subjects" in sql:
                return {"subject_id": p["sid"]}
            if "FROM classes" in sql:
                return {"class_id": p["cid"]}
            if "FROM timetable_entries" in sql:
                key = (p["cid"], p["d"], int(p["p"]))
                return {"?column?": 1} if key in shared else None
            return None

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            p = params or {}
            if "FROM student_timetable_entries" in sql:
                uid = p["uid"]
                return [row for (s_id, _, _, _), row in personal.items() if s_id == uid]
            if "FROM timetable_entries" in sql:
                return list(shared.values())
            return []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            p = params or {}
            if "INSERT INTO student_timetable_entries" in sql:
                personal[(p["uid"], p["cid"], p["d"], int(p["p"]))] = {
                    "student_id": p["uid"],
                    "class_id": p["cid"],
                    "date": p["d"],
                    "period": int(p["p"]),
                    "subject_id": p["sid"],
                    "subject_name": p["sname"],
                    "teacher": p["teacher"],
                    "room": p["room"],
                    "notice": p["notice"],
                    "is_exam": p["exam"],
                }
                return 1
            if "INSERT INTO timetable_entries" in sql:
                shared[(p["cid"], p["d"], int(p["p"]))] = {
                    "class_id": p["cid"],
                    "date": p["d"],
                    "period": int(p["p"]),
                    "subject_id": p["sid"],
                    "subject_name": p["sname"],
                    "teacher": p["teacher"],
                    "room": p["room"],
                    "notice": p["notice"],
                    "is_exam": p["exam"],
                }
                return 1
            if "DELETE FROM student_timetable_entries" in sql:
                removed = personal.pop((p["uid"], p["cid"], p["d"], int(p["p"])), None)
                return 1 if removed is not None else 0
            return 0

        entry_body = {
            "classId": "C1",
            "date": "2026-12-08",
            "period": 1,
            "subjectId": "NW",
            "subjectName": "ネットワーク",
            "room": "自分用",
        }
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "query", side_effect=fake_query), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            # 1. Student registers personal entry -> visible to self only (isPersonal=True)
            st, _ = timetable_routes.handle("PUT", "/timetable/entries", entry_body, {}, student)  # type: ignore[misc]
            self.assertEqual(st, 200)
            _, stu_get = timetable_routes.handle("GET", "/timetable/entries", {}, {}, student)  # type: ignore[misc]
            self.assertEqual(len(stu_get["entries"]), 1)
            self.assertTrue(stu_get["entries"][0]["isPersonal"])
            self.assertEqual(stu_get["entries"][0]["room"], "自分用")

            _, other_get = timetable_routes.handle("GET", "/timetable/entries", {}, {}, {"user_id": "u-stu2", "role": "student"})  # type: ignore[misc]
            self.assertEqual(other_get["entries"], [])
            _, staff_get = timetable_routes.handle("GET", "/timetable/entries", {}, {}, teacher)  # type: ignore[misc]
            self.assertEqual(staff_get["entries"], [])

            # 2. Student deletes own personal entry; deleting empty cell returns 404
            st_del, _ = timetable_routes.handle(
                "DELETE",
                "/timetable/entries",
                {},
                {"classId": "C1", "date": "2026-12-08", "period": "1"},
                student,
            )  # type: ignore[misc]
            self.assertEqual(st_del, 200)
            with self.assertRaises(ApiError) as ctx_404:
                timetable_routes.handle(
                    "DELETE",
                    "/timetable/entries",
                    {},
                    {"classId": "C1", "date": "2026-12-08", "period": "1"},
                    student,
                )
            self.assertEqual(ctx_404.exception.status_code, 404)
            self.assertEqual(ctx_404.exception.code, "TIMETABLE_ENTRY_NOT_FOUND")

            # 3. Student re-adds personal entry, then teacher overwrites same cell -> teacher entry wins and locks cell
            timetable_routes.handle("PUT", "/timetable/entries", entry_body, {}, student)
            timetable_routes.handle("PUT", "/timetable/entries", {**entry_body, "room": "A101"}, {}, teacher)

            _, merged_get = timetable_routes.handle("GET", "/timetable/entries", {}, {}, student)  # type: ignore[misc]
            self.assertEqual(len(merged_get["entries"]), 1)
            self.assertEqual(merged_get["entries"][0]["room"], "A101")
            self.assertFalse(merged_get["entries"][0]["isPersonal"])

            with self.assertRaises(ApiError) as ctx_put_lock:
                timetable_routes.handle("PUT", "/timetable/entries", {**entry_body, "room": "上書き"}, {}, student)
            self.assertEqual(ctx_put_lock.exception.status_code, 409)
            self.assertEqual(ctx_put_lock.exception.code, "TIMETABLE_CELL_LOCKED")

            with self.assertRaises(ApiError) as ctx_del_lock:
                timetable_routes.handle(
                    "DELETE",
                    "/timetable/entries",
                    {},
                    {"classId": "C1", "date": "2026-12-08", "period": "1"},
                    student,
                )
            self.assertEqual(ctx_del_lock.exception.status_code, 409)
            self.assertEqual(ctx_del_lock.exception.code, "TIMETABLE_CELL_LOCKED")


class ClassRoomRoutesTest(unittest.TestCase):
    def test_accessible_classes_grade_filter_includes_extra_grades(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        captured_sql: list[str] = []
        captured_params: list[dict[str, Any]] = []

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            captured_sql.append(sql)
            captured_params.append(params or {})
            return []

        with mock.patch.object(db, "query", side_effect=fake_query):
            status, payload = class_room_routes.handle("GET", "/classroom/accessible-classes", {}, {"grade": "2"}, caller)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(payload, {"classes": []})
        self.assertIn("extra_grades", captured_sql[0])
        self.assertEqual(captured_params[0]["g"], 2)
        self.assertEqual(captured_params[0]["g_pat"], "%,2,%")

    def test_reactions_rejects_invalid_target_and_non_int_paths_return_400(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        with self.assertRaises(ApiError) as ctx1:
            class_room_routes.handle(
                "POST",
                "/classroom/reactions/toggle",
                {"target": "invalid", "targetId": 1, "emoji": "👍"},
                {},
                caller,
            )
        self.assertEqual(ctx1.exception.status_code, 400)

        for bad_path in ("/classroom/posts/abc", "/classroom/files/not-an-int", "/classroom/post-images/xyz"):
            with self.assertRaises(ApiError) as ctx2:
                class_room_routes.handle("GET", bad_path, {}, {}, caller)
            self.assertEqual(ctx2.exception.status_code, 400)

    def test_noop_post_edit_does_not_update_edited_at(self) -> None:
        caller = {"user_id": "u1", "role": "teacher"}
        cur = {
            "post_id": 10,
            "class_id": "C1",
            "author_id": "u1",
            "author_role": "teacher",
            "author": "佐藤",
            "title": "連絡",
            "body": "本文",
            "created_at": "2026-10-01T00:00:00Z",
            "edited_at": None,
            "tags": "important",
        }

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM class_posts" in sql:
                return [cur]
            return []

        with mock.patch.object(db, "query_one", return_value=cur), \
             mock.patch.object(db, "query", side_effect=fake_query), \
             mock.patch.object(db, "execute") as mock_exec:
            status, payload = class_room_routes.handle(
                "PUT",
                "/classroom/posts/10",
                {"title": "連絡", "body": "本文", "tags": ["important"]},
                {},
                caller,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertIsNone(payload["post"]["editedAt"])
        mock_exec.assert_not_called()


class ChatAndNotificationRoutesTest(unittest.TestCase):
    def test_chat_withdrawal_clears_message_and_attachments_for_everyone(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        message = {
            "message_id": 7,
            "room_id": "D:u1:u2",
            "sender_id": "u1",
            "body": None,
            "sent_at": "2026-12-09T00:00:00Z",
            "has_image": False,
            "file_name": None,
            "file_size": 0,
            "edited_at": None,
            "deleted_at": "2026-12-09T00:01:00Z",
        }
        query_one_calls = 0
        executed: list[tuple[str, dict[str, Any] | None]] = []
        deleted_s3: list[str] = []

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            nonlocal query_one_calls
            query_one_calls += 1
            if "FROM chat_room_members" in sql:
                return {"room_id": "D:u1:u2"}
            if "SELECT * FROM chat_messages" in sql and "sender_id = :uid" in sql:
                return {**message, "deleted_at": None}
            return message

        def fake_execute(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            executed.append((sql, params))

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(
                 db,
                 "query",
                 return_value=[
                     {
                         "s3_key": "chat/D:u1:u2/image.png",
                         "thumbnail_s3_key": "chat/D:u1:u2/image-thumb.png",
                     }
                 ],
             ), \
             mock.patch.object(db, "execute", side_effect=fake_execute), \
             mock.patch.object(s3_media, "delete_object", side_effect=deleted_s3.append):
            status, payload = chat_routes.handle(
                "DELETE", "/chat/messages/7", {}, {}, caller
            )  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertTrue(payload["message"]["deletedAt"])
        self.assertFalse(payload["message"]["hasImage"])
        self.assertEqual(payload["message"]["body"], "")
        self.assertEqual(query_one_calls, 3)
        self.assertTrue(any("deleted_at = CAST(:now" in sql for sql, _ in executed))
        self.assertTrue(any("DELETE FROM chat_attachments" in sql for sql, _ in executed))
        self.assertEqual(
            deleted_s3,
            ["chat/D:u1:u2/image.png", "chat/D:u1:u2/image-thumb.png"],
        )

    def test_chat_withdrawal_rejects_another_users_message(self) -> None:
        caller = {"user_id": "u2", "role": "student"}
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None), \
             mock.patch.object(db, "execute") as execute:
            with self.assertRaises(ApiError) as ctx:
                chat_routes.handle("DELETE", "/chat/messages/7", {}, {}, caller)

        self.assertEqual(ctx.exception.code, "CHAT_WITHDRAW_NOT_ALLOWED")
        execute.assert_not_called()

    def test_chat_send_checks_membership_before_s3_head(self) -> None:
        caller = {"user_id": "outsider", "role": "student"}
        with mock.patch.object(db, "query_one", return_value=None), \
             mock.patch.object(s3_media, "head_object") as mock_head:
            with self.assertRaises(ApiError) as ctx:
                chat_routes.handle(
                    "POST",
                    "/chat/rooms/D:u1:u2/messages",
                    {"body": "", "image": {"s3Key": "chat/D:u1:u2/img-1.png", "mime": "image/png"}},
                    {},
                    caller,
                )
        self.assertEqual(ctx.exception.status_code, 403)
        mock_head.assert_not_called()

    def test_chat_and_notification_non_int_ids_return_400(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        with self.assertRaises(ApiError) as ctx1:
            chat_routes.handle("GET", "/chat/messages/abc/image", {}, {}, caller)
        self.assertEqual(ctx1.exception.status_code, 400)

        with self.assertRaises(ApiError) as ctx2:
            notification_routes.handle("POST", "/notifications/abc/read", {}, {}, caller)
        self.assertEqual(ctx2.exception.status_code, 400)

    def test_chat_leave_group_transfers_owner_or_deletes_empty_room(self) -> None:
        # 1. Direct room cannot be left
        direct_caller = {"user_id": "u1", "role": "student"}
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(
                 db,
                 "query_one",
                 side_effect=[{"room_id": "D:u1:u2"}, {"room_id": "D:u1:u2", "kind": "direct", "created_by": None}],
             ):
            with self.assertRaises(ApiError) as ctx:
                chat_routes.handle("POST", "/chat/rooms/D:u1:u2/leave", {}, {}, direct_caller)
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertEqual(ctx.exception.code, "CHAT_ROOM_ACCESS")

        # 2. Creator leaves -> transfers created_by and admin role to first remaining member
        executed_calls: list[tuple[str, dict[str, Any]]] = []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            executed_calls.append((sql, params or {}))
            return 1

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(
                 db,
                 "query_one",
                 side_effect=[{"room_id": "grp:1"}, {"room_id": "grp:1", "kind": "group", "created_by": "u1"}],
             ), \
             mock.patch.object(db, "query", return_value=[{"user_id": "u2"}, {"user_id": "u3"}]), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, body = chat_routes.handle("POST", "/chat/rooms/grp:1/leave", {}, {}, direct_caller)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body, {"ok": True})
        self.assertTrue(any("UPDATE chat_rooms SET created_by = :owner" in s and p["owner"] == "u2" for s, p in executed_calls))
        self.assertTrue(any("SET role = 'admin'" in s and p["owner"] == "u2" for s, p in executed_calls))

        # 3. Last member leaves -> deletes room and cleans up S3 icon + attachment keys
        executed_calls.clear()
        deleted_s3: list[str] = []

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM chat_room_members" in sql:
                return []
            if "FROM chat_attachments" in sql:
                return [{"s3_key": "chat/grp:1/img-1.png"}]
            return []

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(
                 db,
                 "query_one",
                 side_effect=[
                     {"room_id": "grp:1"},
                     {"room_id": "grp:1", "kind": "group", "created_by": "u2"},
                     {"s3_key": "icons/rooms/grp:1.png"},
                 ],
             ), \
             mock.patch.object(db, "query", side_effect=fake_query), \
             mock.patch.object(db, "execute", side_effect=fake_exec), \
             mock.patch.object(s3_media, "delete_object", side_effect=deleted_s3.append):
            status, body = chat_routes.handle("POST", "/chat/rooms/grp:1/leave", {}, {}, {"user_id": "u2", "role": "student"})  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body, {"ok": True})
        self.assertTrue(any("DELETE FROM chat_rooms" in s for s, _ in executed_calls))
        self.assertEqual(deleted_s3, ["icons/rooms/grp:1.png", "chat/grp:1/img-1.png"])

    def test_chat_hide_room_updates_hidden_and_read_cursor_and_rejects_non_member(self) -> None:
        caller = {"user_id": "u2", "role": "student"}
        executed: list[tuple[str, dict[str, Any]]] = []

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM chat_room_members" in sql:
                return {"room_id": "D:u1:u2"}
            if "MAX(message_id)" in sql:
                return {"latest": 42}
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            executed.append((sql, params or {}))
            return 1

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, payload = chat_routes.handle("POST", "/chat/rooms/D:u1:u2/hide", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual(payload, {"ok": True})
        self.assertEqual(len(executed), 1)
        sql, params = executed[0]
        self.assertIn("hidden_before_message_id = GREATEST(hidden_before_message_id, :latest)", sql)
        self.assertIn("last_read_message_id = GREATEST(last_read_message_id, :latest)", sql)
        self.assertEqual(params, {"latest": 42, "rid": "D:u1:u2", "uid": "u2"})

        # Non-member is rejected with 403 CHAT_ROOM_ACCESS
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None), \
             mock.patch.object(db, "execute") as mock_exec:
            with self.assertRaises(ApiError) as ctx:
                chat_routes.handle("POST", "/chat/rooms/D:u1:u2/hide", {}, {}, {"user_id": "outsider", "role": "student"})
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertEqual(ctx.exception.code, "CHAT_ROOM_ACCESS")
        mock_exec.assert_not_called()

        # End-to-end dispatch via lambda_handler with URL-encoded direct roomId
        token = auth_jwt.encode_jwt("u2", "student")

        def fake_handler_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u2", "role": "student"}
            if "FROM chat_room_members" in sql:
                assert params is not None
                self.assertEqual(params["rid"], "D:u1:u2")
                return {"room_id": "D:u1:u2"}
            if "MAX(message_id)" in sql:
                return {"latest": 42}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_handler_query_one), \
             mock.patch.object(db, "execute", return_value=1):
            res = handler.lambda_handler(
                _make_event("POST", "/chat/rooms/D%3Au1%3Au2/hide", token=token),
                None,
            )
        self.assertEqual(res["statusCode"], 200)
        self.assertEqual(json.loads(res["body"]), {"ok": True})

    def test_chat_rooms_list_excludes_hidden_rooms_until_new_message(self) -> None:
        caller = {"user_id": "u2", "role": "student"}

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM chat_room_members m" in sql:
                return [
                    {
                        "room_id": "D:u1:u2",
                        "kind": "direct",
                        "name": "",
                        "hidden_before": 10,
                        "icon_at": None,
                        "last_id": 10,
                        "unread": 0,
                    },
                    {
                        "room_id": "grp:1",
                        "kind": "group",
                        "name": "連絡",
                        "hidden_before": 10,
                        "icon_at": None,
                        "last_id": 11,
                        "unread": 1,
                    },
                ]
            if "FROM chat_messages WHERE message_id IN" in sql:
                return [
                    {
                        "message_id": 11,
                        "room_id": "grp:1",
                        "sender_id": "u1",
                        "body": "新着メッセージ",
                        "sent_at": "2026-12-10T01:00:00Z",
                        "has_image": False,
                        "file_name": None,
                        "file_size": 0,
                        "edited_at": None,
                        "deleted_at": None,
                    }
                ]
            if "SELECT room_id, user_id FROM chat_room_members" in sql:
                return [
                    {"room_id": "grp:1", "user_id": "u1"},
                    {"room_id": "grp:1", "user_id": "u2"},
                    {"room_id": "grp:1", "user_id": "u3"},
                ]
            return []

        with mock.patch.object(db, "query", side_effect=fake_query):
            status, payload = chat_routes.handle("GET", "/chat/rooms", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual([r["roomId"] for r in payload["rooms"]], ["grp:1"])
        self.assertEqual(payload["rooms"][0]["unreadCount"], 1)

    def test_chat_add_members_resets_hidden_before_message_id(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        executed: list[tuple[str, dict[str, Any]]] = []

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM chat_room_members" in sql:
                return {"room_id": "grp:1"}
            if "FROM chat_rooms" in sql:
                return {"room_id": "grp:1", "kind": "group", "created_by": "u1"}
            if "FROM users" in sql:
                return {"user_id": (params or {}).get("id")}
            if "MAX(message_id)" in sql:
                return {"latest": 15}
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            executed.append((sql, params or {}))
            return 1

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "query", return_value=[{"user_id": "u1"}, {"user_id": "u2"}]), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, payload = chat_routes.handle(
                "POST",
                "/chat/rooms/grp:1/members",
                {"memberIds": ["u3"]},
                {},
                caller,
            )  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual(payload, {"ok": True})
        self.assertEqual(len(executed), 1)
        self.assertIn("hidden_before_message_id = 0", executed[0][0])

    def test_chat_room_reads_returns_member_read_positions_and_rejects_non_member(self) -> None:
        caller = {"user_id": "u1", "role": "student"}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM chat_room_members" in sql and (params or {}).get("uid") == "u1":
                return {"room_id": "D:u1:u2"}
            return None

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "SELECT user_id, last_read_message_id" in sql:
                self.assertIn("left_at IS NULL", sql)
                self.assertEqual(params, {"rid": "D:u1:u2"})
                return [
                    {"user_id": "u1", "last_read_message_id": 15},
                    {"user_id": "u2", "last_read_message_id": 12},
                ]
            return []

        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "query", side_effect=fake_query):
            status, payload = chat_routes.handle("GET", "/chat/rooms/D:u1:u2/reads", {}, {}, caller)  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(payload, {"reads": {"u1": 15, "u2": 12}})

        # Non-member is rejected with 403 CHAT_ROOM_ACCESS
        with mock.patch.object(db, "query_one", return_value=None):
            with self.assertRaises(ApiError) as ctx_403:
                chat_routes.handle("GET", "/chat/rooms/D:u1:u2/reads", {}, {}, {"user_id": "outsider", "role": "student"})
        self.assertEqual(ctx_403.exception.status_code, 403)
        self.assertEqual(ctx_403.exception.code, "CHAT_ROOM_ACCESS")

        # End-to-end dispatch via lambda_handler with URL-encoded direct roomId
        token = auth_jwt.encode_jwt("u1", "student")

        def fake_handler_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u1", "role": "student"}
            if "FROM chat_room_members" in sql:
                self.assertEqual((params or {}).get("rid"), "D:u1:u2")
                return {"room_id": "D:u1:u2"}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_handler_query_one), \
             mock.patch.object(db, "query", side_effect=fake_query), \
             mock.patch.object(db, "close_conn"):
            res = handler.lambda_handler(
                _make_event("GET", "/chat/rooms/D%3Au1%3Au2/reads", token=token),
                None,
            )
        self.assertEqual(res["statusCode"], 200)
        self.assertEqual(json.loads(res["body"]), {"reads": {"u1": 15, "u2": 12}})

    def test_notification_batch_handles_unknown_kind_without_fk_crash(self) -> None:
        caller = {"user_id": "u1", "role": "teacher"}
        captured: list[list[dict[str, Any]]] = []

        def fake_batch(sql: str, param_sets: list[dict[str, Any]], tx_id: str | None = None):
            captured.append(param_sets)

        with mock.patch.object(db, "batch_execute", side_effect=fake_batch):
            status, _ = notification_routes.handle(
                "POST",
                "/notifications/batch",
                {
                    "notifications": [
                        {"userId": "u2", "kind": "chat_message", "title": "新着", "body": "hello"},
                        {"userId": "u2", "kind": "future_kind", "title": "未知", "body": "future"},
                    ]
                },
                {},
                caller,
            )  # type: ignore[misc]
        self.assertEqual(status, 201)
        self.assertEqual(captured[0][0]["event_id"], "chat_message")
        self.assertIsNone(captured[0][1]["event_id"])

    def test_delete_read_notifications_only_deletes_callers_read_notifications(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        executed: list[tuple[str, dict[str, Any] | None]] = []

        def fake_execute(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            executed.append((sql, params))

        with mock.patch.object(db, "execute", side_effect=fake_execute):
            status, body = notification_routes.handle(
                "DELETE", "/notifications/read", {}, {}, caller
            )  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual(body, {"ok": True})
        self.assertIn("DELETE FROM notifications", executed[0][0])
        self.assertIn("user_id = :uid", executed[0][0])
        self.assertIn("read_at IS NOT NULL", executed[0][0])
        self.assertEqual(executed[0][1], {"uid": "u1"})

    def test_chat_presence_heartbeat_offline_and_list(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        executed: list[tuple[str, dict[str, Any] | None]] = []

        def fake_execute(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            executed.append((sql, params))
            return 1

        with mock.patch.object(db, "execute", side_effect=fake_execute):
            st_hb, body_hb = chat_routes.handle("POST", "/chat/presence/heartbeat", {}, {}, caller)  # type: ignore[misc]
            st_off, body_off = chat_routes.handle("POST", "/chat/presence/offline", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual((st_hb, body_hb), (200, {"ok": True}))
        self.assertIn("INSERT INTO chat_user_presence", executed[0][0])
        self.assertEqual(executed[0][1], {"uid": "u1"})
        self.assertEqual((st_off, body_off), (200, {"ok": True}))
        self.assertIn("DELETE FROM chat_user_presence", executed[1][0])
        self.assertEqual(executed[1][1], {"uid": "u1"})

        with mock.patch.object(
            db,
            "query",
            return_value=[{"user_id": "u2"}, {"user_id": "u3"}],
        ) as mock_query:
            st_get, body_get = chat_routes.handle("GET", "/chat/presence", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual(st_get, 200)
        self.assertEqual(body_get, {"userIds": ["u2", "u3"]})
        self.assertIn("INTERVAL '90 seconds'", mock_query.call_args[0][0])
        self.assertEqual(mock_query.call_args[0][1], {"uid": "u1"})

    def test_notifications_preserve_important_flag_on_batch_list_and_delete_read(self) -> None:
        caller = {"user_id": "u1", "role": "student"}
        captured_batch: list[list[dict[str, Any]]] = []

        with mock.patch.object(db, "batch_execute", side_effect=lambda sql, params, **_: captured_batch.append(params)):
            st_batch, _ = notification_routes.handle(
                "POST",
                "/notifications/batch",
                {
                    "notifications": [
                        {
                            "userId": "u2",
                            "kind": "class_post_created",
                            "title": "重要連絡",
                            "body": "確認してください",
                            "refId": "99",
                            "isImportant": True,
                        },
                        {
                            "userId": "u2",
                            "kind": "chat_message",
                            "title": "通常",
                            "body": "hello",
                        },
                    ]
                },
                {},
                caller,
            )  # type: ignore[misc]

        self.assertEqual(st_batch, 201)
        self.assertTrue(captured_batch[0][0]["is_important"])
        self.assertFalse(captured_batch[0][1]["is_important"])

        with mock.patch.object(
            db,
            "query",
            return_value=[
                {
                    "notification_id": 1,
                    "user_id": "u1",
                    "class_id": "C1",
                    "ref_id": "99",
                    "kind": "class_post_created",
                    "title": "重要連絡",
                    "body": "確認",
                    "created_at": "2026-12-12T00:00:00Z",
                    "read_at": None,
                    "delivered_at": None,
                    "is_important": True,
                }
            ],
        ):
            st_list, body_list = notification_routes.handle("GET", "/notifications", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual(st_list, 200)
        self.assertTrue(body_list["notifications"][0]["isImportant"])

        executed: list[tuple[str, dict[str, Any] | None]] = []
        with mock.patch.object(db, "execute", side_effect=lambda sql, params=None, **_: executed.append((sql, params)) or 1):
            st_del, _ = notification_routes.handle("DELETE", "/notifications/read", {}, {}, caller)  # type: ignore[misc]

        self.assertEqual(st_del, 200)
        self.assertIn("NOT COALESCE(n.is_important, FALSE)", executed[0][0])
        self.assertIn("'important' = ANY(string_to_array(cp.tags, ','))", executed[0][0])


class ApplicationAndRecordsRoutesTest(unittest.TestCase):
    def test_approve_rechecks_classroom_slot_conflict(self) -> None:
        caller = {"user_id": "u-teacher", "role": "teacher"}
        app_row = {
            "application_id": "app-2",
            "type_id": "classroom",
            "applicant_user_id": "u-stu",
            "status": "pending",
            "approved_steps": 0,
            "required_steps": 1,
            "route_version": 1,
            "revision": 1,
        }

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM applications WHERE" in sql:
                return app_row
            if "FROM approval_route_steps" in sql:
                return {"role_id": "teacher"}
            if "FROM application_approvals" in sql:
                return None
            if "FROM classroom_requests WHERE application_id" in sql:
                return {"classroom_id": "rm-1", "usage_date": "2026-10-10", "start_minute": 600, "end_minute": 660}
            if "FROM application_classrooms" in sql:
                return {"classroom_id": "rm-1"}
            if "FROM classroom_requests c" in sql:
                return {"?column?": 1}  # slot already booked!
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "query", return_value=[]):
            with self.assertRaises(ApiError) as ctx:
                application_routes.handle("POST", "/applications/app-2/approve", {}, {}, caller)
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertIn("予約済み", ctx.exception.message)

    def test_classroom_slots_get_returns_anonymized_approved_and_blocked_slots(self) -> None:
        student = {"user_id": "u-stu", "role": "student"}

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM classroom_requests c" in sql:
                return [
                    {
                        "classroom_id": "rm-1",
                        "usage_date": "2026-10-10",
                        "start_minute": 600,
                        "end_minute": 660,
                    }
                ]
            if "FROM classroom_blocked_slots" in sql:
                return [
                    {
                        "classroom_id": "rm-1",
                        "usage_date": "2026-10-10",
                        "start_minute": 720,
                        "end_minute": 780,
                    }
                ]
            return []

        with mock.patch.object(db, "query", side_effect=fake_query):
            status, payload = application_routes.handle(
                "GET", "/applications/classroom-slots", {}, {}, student
            )  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual(
            payload,
            {
                "approvedSlots": [
                    {
                        "classroomId": "rm-1",
                        "usageDate": "2026-10-10",
                        "startMinute": 600,
                        "endMinute": 660,
                    }
                ],
                "blockedSlots": [
                    {
                        "classroomId": "rm-1",
                        "usageDate": "2026-10-10",
                        "startMinute": 720,
                        "endMinute": 780,
                    }
                ],
            },
        )

    def test_classroom_slots_put_requires_admin_and_validates_and_replaces(self) -> None:
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        admin = {"user_id": "u-admin", "role": "admin"}

        # 1. Non-admin rejected with 403
        with self.assertRaises(ApiError) as ctx_perm:
            application_routes.handle(
                "PUT", "/applications/classroom-slots", {"blockedSlots": []}, {}, teacher
            )
        self.assertEqual(ctx_perm.exception.status_code, 403)

        # 2. Invalid date / overlapping input rejected with 400
        with self.assertRaises(ApiError) as ctx_date:
            application_routes.handle(
                "PUT",
                "/applications/classroom-slots",
                {
                    "blockedSlots": [
                        {
                            "classroomId": "rm-1",
                            "usageDate": "2026-02-30",
                            "startMinute": 600,
                            "endMinute": 660,
                        }
                    ]
                },
                {},
                admin,
            )
        self.assertEqual(ctx_date.exception.status_code, 400)

        with self.assertRaises(ApiError) as ctx_dup:
            application_routes.handle(
                "PUT",
                "/applications/classroom-slots",
                {
                    "blockedSlots": [
                        {"classroomId": "rm-1", "usageDate": "2026-10-10", "startMinute": 600, "endMinute": 660},
                        {"classroomId": "rm-1", "usageDate": "2026-10-10", "startMinute": 630, "endMinute": 720},
                    ]
                },
                {},
                admin,
            )
        self.assertEqual(ctx_dup.exception.status_code, 400)
        self.assertIn("重複", ctx_dup.exception.message)

        # 3. Unknown classroom rejected with 404
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", return_value=None):
            with self.assertRaises(ApiError) as ctx_room:
                application_routes.handle(
                    "PUT",
                    "/applications/classroom-slots",
                    {
                        "blockedSlots": [
                            {"classroomId": "missing", "usageDate": "2026-10-10", "startMinute": 600, "endMinute": 660}
                        ]
                    },
                    {},
                    admin,
                )
        self.assertEqual(ctx_room.exception.status_code, 404)

        # 4. Overlap with approved booking rejected with 409
        def fake_conflict_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM application_classrooms" in sql:
                return {"classroom_id": "rm-1"}
            if "FROM classroom_requests c" in sql:
                return {"?column?": 1}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_conflict_query_one):
            with self.assertRaises(ApiError) as ctx_conflict:
                application_routes.handle(
                    "PUT",
                    "/applications/classroom-slots",
                    {
                        "blockedSlots": [
                            {"classroomId": "rm-1", "usageDate": "2026-10-10", "startMinute": 600, "endMinute": 660}
                        ]
                    },
                    {},
                    admin,
                )
        self.assertEqual(ctx_conflict.exception.status_code, 409)
        self.assertIn("承認済み", ctx_conflict.exception.message)

        # 5. Valid save deletes previous blocked slots and inserts new ones
        executed: list[tuple[str, dict[str, Any]]] = []

        def fake_ok_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM application_classrooms" in sql:
                return {"classroom_id": "rm-1"}
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            executed.append((sql, params or {}))
            return 1

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_ok_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, payload = application_routes.handle(
                "PUT",
                "/applications/classroom-slots",
                {
                    "blockedSlots": [
                        {"classroomId": "rm-1", "usageDate": "2026-10-10", "startMinute": 720, "endMinute": 780}
                    ]
                },
                {},
                admin,
            )  # type: ignore[misc]
        self.assertEqual((status, payload), (200, {"ok": True}))
        self.assertIn("DELETE FROM classroom_blocked_slots", executed[0][0])
        self.assertIn("INSERT INTO classroom_blocked_slots", executed[1][0])
        self.assertEqual(executed[1][1]["cid"], "rm-1")
        self.assertEqual(executed[1][1]["start_m"], 720)
        self.assertEqual(executed[1][1]["end_m"], 780)
        self.assertEqual(executed[1][1]["cb"], "u-admin")

    def test_classroom_application_rejects_blocked_slot(self) -> None:
        student = {"user_id": "u-stu", "role": "student"}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM application_types WHERE type_id" in sql:
                return {"type_id": "classroom"}
            if "FROM applications WHERE application_id" in sql:
                return None
            if "FROM application_types t" in sql:
                return {"ver": 1, "req": 1}
            if "FROM application_classrooms" in sql:
                return {"classroom_id": "rm-1"}
            if "FROM classroom_blocked_slots" in sql:
                return {"?column?": 1}
            return None

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one):
            with self.assertRaises(ApiError) as ctx:
                application_routes.handle(
                    "POST",
                    "/applications",
                    {
                        "type": "classroom",
                        "payload": {
                            "classroomId": "rm-1",
                            "usageDate": "2026-10-10",
                            "startMinute": "720",
                            "endMinute": "780",
                        },
                    },
                    {},
                    student,
                )
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertIn("使用禁止", ctx.exception.message)

    def test_records_validation_errors_return_400_invalid_input(self) -> None:
        staff = {"user_id": "u-teacher", "role": "teacher"}
        student = {"user_id": "u-stu", "role": "student"}

        with self.assertRaises(ApiError) as ctx_perm:
            records_routes.handle("PUT", "/records/grades", {"score": 80}, {}, student)
        self.assertEqual(ctx_perm.exception.status_code, 403)
        self.assertEqual(ctx_perm.exception.code, "RECORDS_PERMISSION_DENIED")

        with self.assertRaises(ApiError) as ctx_score:
            records_routes.handle(
                "PUT",
                "/records/grades",
                {"classId": "C1", "studentId": "u-stu", "subjectId": "NW", "term": "前期", "score": 120},
                {},
                staff,
            )
        self.assertEqual(ctx_score.exception.status_code, 400)
        self.assertEqual(ctx_score.exception.code, "INVALID_INPUT")

        with self.assertRaises(ApiError) as ctx_status:
            records_routes.handle(
                "PUT",
                "/records/attendance",
                {"classId": "C1", "studentId": "u-stu", "date": "2026-10-05", "subjectId": "NW", "period": 1, "status": "bogus"},
                {},
                staff,
            )
        self.assertEqual(ctx_status.exception.status_code, 400)
        self.assertEqual(ctx_status.exception.code, "INVALID_INPUT")

    def test_attendance_save_requires_class_membership_and_assigned_subject(self) -> None:
        staff = {"user_id": "u-teacher", "role": "teacher"}
        queries: list[tuple[str, dict[str, Any]]] = []
        executed: list[str] = []

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            values = params or {}
            queries.append((sql, values))
            if "FROM class_members cm" in sql:
                return {"?column?": 1}
            if "FROM timetable_entries te" in sql:
                return {"?column?": 1}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", side_effect=lambda sql, *args, **kwargs: executed.append(sql) or 1):
            status, payload = records_routes.handle(
                "PUT",
                "/records/attendance",
                {
                    "classId": "C1",
                    "studentId": "u-stu",
                    "date": "2026-10-05",
                    "subjectId": "NW",
                    "period": 1,
                    "status": "present",
                },
                {},
                staff,
            )  # type: ignore[misc]
        self.assertEqual((status, payload), (200, {"ok": True}))
        self.assertTrue(any("t.teacher_number IN" in sql for sql, _ in queries))
        self.assertEqual(len(executed), 1)

        queries.clear()
        executed.clear()
        def fake_unassigned_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM class_members cm" in sql:
                return {"?column?": 1}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_unassigned_query_one), \
             mock.patch.object(db, "execute", side_effect=lambda sql, *args, **kwargs: executed.append(sql) or 1):
            with self.assertRaises(ApiError) as ctx:
                records_routes.handle(
                    "PUT",
                    "/records/attendance",
                    {
                        "classId": "C1",
                        "studentId": "u-stu",
                        "date": "2026-10-05",
                        "subjectId": "NW",
                        "period": 1,
                        "status": "present",
                    },
                    {},
                    staff,
                )
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertEqual(ctx.exception.code, "RECORDS_PERMISSION_DENIED")
        self.assertEqual(executed, [])

    def test_hr_attendance_requires_teacher_membership_in_class(self) -> None:
        staff = {"user_id": "u-teacher", "role": "teacher"}
        executed: list[str] = []

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM class_members cm" in sql:
                return {"?column?": 1}
            if "FROM class_members" in sql:
                return None
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", side_effect=lambda sql, *args, **kwargs: executed.append(sql) or 1):
            with self.assertRaises(ApiError) as ctx:
                records_routes.handle(
                    "PUT",
                    "/records/attendance",
                    {
                        "classId": "C1",
                        "studentId": "u-stu",
                        "date": "2026-10-05",
                        "subjectId": "HR",
                        "period": 0,
                        "status": "present",
                    },
                    {},
                    staff,
                )
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertEqual(ctx.exception.code, "RECORDS_PERMISSION_DENIED")
        self.assertEqual(executed, [])

        hr_queries: list[str] = []

        def fake_class_teacher_query_one(
            sql: str,
            params: dict[str, Any] | None = None,
            tx_id: str | None = None,
        ):
            hr_queries.append(sql)
            if "FROM classes c" in sql:
                return {"?column?": 1}
            if "FROM class_members cm" in sql:
                return {"?column?": 1}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_class_teacher_query_one), \
             mock.patch.object(db, "execute", side_effect=lambda sql, *args, **kwargs: executed.append(sql) or 1):
            status, payload = records_routes.handle(
                "PUT",
                "/records/attendance",
                {
                    "classId": "C1",
                    "studentId": "u-stu",
                    "date": "2026-10-05",
                    "subjectId": "HR",
                    "period": 0,
                    "status": "present",
                },
                {},
                staff,
            )  # type: ignore[misc]
        self.assertEqual((status, payload), (200, {"ok": True}))
        self.assertTrue(any("c.created_by = :uid" in sql for sql in hr_queries))
        self.assertEqual(len(executed), 1)

    def test_save_grade_normalizes_legacy_terms_and_deduplicates_aliases(self) -> None:
        staff = {"user_id": "u-teacher", "role": "teacher"}
        executed: list[tuple[str, dict[str, Any]]] = []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            executed.append((sql, params or {}))
            return 1

        # Saving with term1 deletes legacy aliases ('firstHalf', '前期') and upserts canonical 'term1'
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, payload = records_routes.handle(
                "PUT",
                "/records/grades",
                {"classId": "C1", "studentId": "u-stu", "subjectId": "NW", "term": "term1", "score": 88, "note": "ok"},
                {},
                staff,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(payload, {"ok": True})
        self.assertEqual(len(executed), 2)
        self.assertIn("DELETE FROM grade_records", executed[0][0])
        self.assertEqual({executed[0][1]["la0"], executed[0][1]["la1"]}, {"firstHalf", "前期"})
        self.assertIn("INSERT INTO grade_records", executed[1][0])
        self.assertEqual(executed[1][1]["term"], "term1")

        # Saving with legacy label '後期' also normalizes to 'term2' and cleans up legacy aliases
        executed.clear()
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status2, _ = records_routes.handle(
                "PUT",
                "/records/grades",
                {"classId": "C1", "studentId": "u-stu", "subjectId": "NW", "term": "後期", "score": 76},
                {},
                staff,
            )  # type: ignore[misc]
        self.assertEqual(status2, 200)
        self.assertEqual({executed[0][1]["la0"], executed[0][1]["la1"]}, {"secondHalf", "後期"})
        self.assertEqual(executed[1][1]["term"], "term2")

        # Saving with a custom term ('term3') skips legacy alias deletion and upserts 'term3' directly
        executed.clear()
        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status3, _ = records_routes.handle(
                "PUT",
                "/records/grades",
                {"classId": "C1", "studentId": "u-stu", "subjectId": "NW", "term": "term3", "score": 92},
                {},
                staff,
            )  # type: ignore[misc]
        self.assertEqual(status3, 200)
        self.assertEqual(len(executed), 1)
        self.assertIn("INSERT INTO grade_records", executed[0][0])
        self.assertEqual(executed[0][1]["term"], "term3")

    def test_approve_early_leave_reflects_threshold_and_skips_cancelled_and_protects_excused(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        app_row = {
            "application_id": "app-el-1",
            "type_id": "early_leave",
            "applicant_user_id": "u-stu",
            "class_id": "C1",
            "status": "pending",
            "approved_steps": 0,
            "required_steps": 1,
            "route_version": 1,
            "revision": 1,
        }
        upserts: list[dict[str, Any]] = []
        existing_statuses = {("C1", "u-stu", "2026-12-11", "S5", 5): "excused"}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            p = params or {}
            if "FROM applications WHERE" in sql:
                return app_row
            if "FROM approval_route_steps" in sql:
                return {"role_id": "admin"}
            if "FROM application_approvals" in sql:
                return None
            if "FROM attendance_notices" in sql:
                return {
                    "target_date": "2026-12-11",
                    "notice_time": "14:00",
                    "reason_detail": "通院",
                }
            if "FROM app_config" in sql:
                if p.get("key") == settings_routes.ATTENDANCE_CONFIG_KEY:
                    return {
                        "value": json.dumps(
                            {
                                "lateEarlyPerShortage": 3,
                                "shortagePerAbsence": 3,
                                "lateLimitMinutes": 30,
                                "earlyLeaveLimitMinutes": 30,
                            }
                        )
                    }
                return None
            return None

        def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM application_extra_fields" in sql:
                return []
            if "FROM class_members" in sql:
                return [{"class_id": "C1"}]
            if "FROM timetable_entries" in sql:
                return [
                    {"period": 1, "subject_id": "S1", "notice": ""},
                    {"period": 2, "subject_id": "S2", "notice": ""},
                    {"period": 3, "subject_id": "S3", "notice": ""},  # 13:00-14:30 -> 14:00 is end-30 => earlyLeave
                    {"period": 4, "subject_id": "S4", "notice": "【状態:休講】"},  # cancelled -> skip
                    {"period": 5, "subject_id": "S5", "notice": ""},  # 16:20-17:50 -> shortage (blocked by excused)
                ]
            return []

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            if "INSERT INTO attendance_records" in sql and params is not None:
                self.assertIn("WHERE attendance_records.status <> 'excused'", sql)
                key = (params["cid"], params["sid"], params["d"], params["sub"], int(params["p"]))
                if existing_statuses.get(key) == "excused":
                    return 0
                upserts.append(dict(params))
            return 1

        with mock.patch.object(db, "transaction", _fake_tx), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "query", side_effect=fake_query), \
             mock.patch.object(db, "execute", side_effect=fake_exec):
            status, payload = application_routes.handle(
                "POST", "/applications/app-el-1/approve", {}, {}, admin
            )  # type: ignore[misc]

        self.assertEqual(status, 200)
        self.assertEqual(payload, {"ok": True, "attendanceSync": {"updatedCount": 2}})
        by_period = {u["p"]: (u["sub"], u["st"], u["note"], u["rec"]) for u in upserts}
        self.assertEqual(
            by_period,
            {
                0: ("HR", "earlyLeave", "早退届承認（退室 14:00）: 通院", "u-admin"),
                3: ("S3", "earlyLeave", "早退届承認（退室 14:00）: 通院", "u-admin"),
            },
        )

    def test_approve_late_respects_custom_threshold_and_period_boundaries(self) -> None:
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        app_row = {
            "application_id": "app-late-1",
            "type_id": "late",
            "applicant_user_id": "u-stu",
            "class_id": "C1",
            "status": "pending",
            "approved_steps": 0,
            "required_steps": 1,
            "route_version": 1,
            "revision": 1,
        }

        def run_case(arrival: str, late_limit: int) -> dict[int, str]:
            upserts: dict[int, str] = {}

            def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                p = params or {}
                if "FROM applications WHERE" in sql:
                    return app_row
                if "FROM approval_route_steps" in sql:
                    return {"role_id": "teacher"}
                if "FROM application_approvals" in sql:
                    return None
                if "FROM attendance_notices" in sql:
                    return {"target_date": "2026-12-11", "notice_time": arrival, "reason_detail": "電車遅延"}
                if "FROM app_config" in sql and p.get("key") == settings_routes.ATTENDANCE_CONFIG_KEY:
                    return {
                        "value": json.dumps(
                            {
                                "lateEarlyPerShortage": 3,
                                "shortagePerAbsence": 3,
                                "lateLimitMinutes": late_limit,
                                "earlyLeaveLimitMinutes": 20,
                            }
                        )
                    }
                return None

            def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                if "FROM class_members" in sql:
                    return [{"class_id": "C1"}]
                if "FROM timetable_entries" in sql:
                    return [
                        {"period": 1, "subject_id": "S1", "notice": ""},  # 09:00-10:30
                        {"period": 2, "subject_id": "S2", "notice": ""},  # 10:40-12:10
                        {"period": 3, "subject_id": "S3", "notice": ""},  # 13:00-14:30
                    ]
                return []

            def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
                if "INSERT INTO attendance_records" in sql and params is not None:
                    upserts[int(params["p"])] = params["st"]
                return 1

            with mock.patch.object(db, "transaction", _fake_tx), \
                 mock.patch.object(db, "query_one", side_effect=fake_query_one), \
                 mock.patch.object(db, "query", side_effect=fake_query), \
                 mock.patch.object(db, "execute", side_effect=fake_exec):
                application_routes.handle("POST", "/applications/app-late-1/approve", {}, {}, teacher)
            return upserts

        # Limit = 15 min: 09:15 is late for P1; 09:16 becomes shortage for P1
        self.assertEqual(run_case("09:15", 15), {0: "late", 1: "late"})
        self.assertEqual(run_case("09:16", 15), {0: "late", 1: "shortage"})
        # 10:50: P1 ended -> shortage; P2 started 10:40 -> +10 <= 15 => late; P3 untouched
        self.assertEqual(run_case("10:50", 15), {0: "late", 1: "shortage", 2: "late"})
        # 08:55 before P1 start: HR only
        self.assertEqual(run_case("08:55", 15), {0: "late"})

    def test_approve_absence_multi_day_and_multi_step_only_syncs_on_final_approval(self) -> None:
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        admin = {"user_id": "u-admin", "role": "admin"}
        upserts: list[tuple[str, int, str, str]] = []

        def make_row(approved_steps: int) -> dict[str, Any]:
            return {
                "application_id": "app-abs-1",
                "type_id": "absence",
                "applicant_user_id": "u-stu",
                "class_id": "C1",
                "status": "pending",
                "approved_steps": approved_steps,
                "required_steps": 2,
                "route_version": 1,
                "revision": 1,
            }

        def run_step(caller: dict[str, Any], approved_steps: int) -> dict[str, Any]:
            row = make_row(approved_steps)

            def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                if "FROM applications WHERE" in sql:
                    return row
                if "FROM approval_route_steps" in sql:
                    return {"role_id": caller["role"]}
                if "FROM application_approvals" in sql:
                    return None
                if "FROM attendance_notices" in sql:
                    return {"target_date": "2026-12-11", "reason_detail": "体調不良"}
                return None

            def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                p = params or {}
                if "FROM application_extra_fields" in sql:
                    return [{"field_key": "absenceDays", "field_value": "2日間"}]
                if "FROM class_members" in sql:
                    return [{"class_id": "C1"}]
                if "FROM timetable_entries" in sql:
                    if p.get("d") == "2026-12-11":
                        return [{"period": 1, "subject_id": "S1", "notice": ""}]
                    if p.get("d") == "2026-12-12":
                        return [{"period": 2, "subject_id": "S2", "notice": ""}]
                return []

            def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
                if "INSERT INTO attendance_records" in sql and params is not None:
                    upserts.append((params["d"], int(params["p"]), params["sub"], params["st"]))
                return 1

            with mock.patch.object(db, "transaction", _fake_tx), \
                 mock.patch.object(db, "query_one", side_effect=fake_query_one), \
                 mock.patch.object(db, "query", side_effect=fake_query), \
                 mock.patch.object(db, "execute", side_effect=fake_exec):
                _, payload = application_routes.handle(
                    "POST", "/applications/app-abs-1/approve", {}, {}, caller
                )  # type: ignore[misc]
            return payload

        # Step 1 of 2: must NOT sync attendance yet
        res1 = run_step(teacher, 0)
        self.assertEqual(res1, {"ok": True})
        self.assertEqual(upserts, [])

        # Step 2 of 2: final approval syncs both days (HR + scheduled entries)
        res2 = run_step(admin, 1)
        self.assertEqual(res2, {"ok": True, "attendanceSync": {"updatedCount": 4}})
        self.assertEqual(
            upserts,
            [
                ("2026-12-11", 0, "HR", "absent"),
                ("2026-12-11", 1, "S1", "absent"),
                ("2026-12-12", 0, "HR", "absent"),
                ("2026-12-12", 2, "S2", "absent"),
            ],
        )

    def test_student_status_application_validation(self) -> None:
        student = {"user_id": "u-stu-1", "role": "student", "institution_code": "EDCKCS01"}

        def run_submit(type_id: str, payload: dict[str, str], current_status: str):
            def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                if "SELECT t.current_route_version" in sql:
                    return {"ver": 1, "req": 2}
                if "FROM application_types" in sql:
                    return {"type_id": type_id}
                if tx_id is None and "FROM applications WHERE application_id = :id" in sql:
                    return {
                        "application_id": (params or {}).get("id", "app-new"),
                        "applicant_user_id": "u-stu-1",
                        "type_id": type_id,
                        "status": "pending",
                        "created_at": "2026-12-17T00:00:00+00:00",
                        "submitted_at": "2026-12-17T00:00:00+00:00",
                        "updated_at": "2026-12-17T00:00:00+00:00",
                        "approved_steps": 0,
                        "required_steps": 2,
                        "route_version": 1,
                        "revision": 1,
                    }
                if "FROM applications" in sql:
                    return None
                if "FROM student_registrations" in sql:
                    if current_status == "withdrawn":
                        return {"ended_on": "2026-12-01", "end_reason": "withdrawn"}
                    return {"ended_on": None, "end_reason": None}
                if "FROM student_status_history" in sql and "start_date <=" in sql:
                    return {"status": current_status}
                if "FROM student_status_history" in sql and "start_date >" in sql:
                    return None
                if "FROM class_members" in sql:
                    return {"class_id": "C1"}
                return None

            with mock.patch.object(db, "transaction", _fake_tx), \
                 mock.patch.object(db, "query_one", side_effect=fake_query_one), \
                 mock.patch.object(db, "query", return_value=[]), \
                 mock.patch.object(db, "execute", return_value=1):
                return application_routes.handle(
                    "POST",
                    "/applications",
                    {"type": type_id, "payload": payload},
                    {},
                    student,
                )

        # 1. leave_of_absence rejects end < start (400) and already on_leave (409)
        with self.assertRaises(ApiError) as ctx_date:
            run_submit(
                "leave_of_absence",
                {"periodStart": "2026-12-20", "periodEnd": "2026-12-10", "reason": "体調不良"},
                "enrolled",
            )
        self.assertEqual(ctx_date.exception.status_code, 400)

        with self.assertRaises(ApiError) as ctx_dup_leave:
            run_submit(
                "leave_of_absence",
                {"periodStart": "2026-12-20", "periodEnd": "2027-03-31", "reason": "体調不良"},
                "on_leave",
            )
        self.assertEqual(ctx_dup_leave.exception.status_code, 409)

        # 2. return_to_school rejects enrolled student (409) and allows on_leave student (200)
        with self.assertRaises(ApiError) as ctx_not_leave:
            run_submit(
                "return_to_school",
                {"returnDate": "2027-04-01", "reason": "回復のため"},
                "enrolled",
            )
        self.assertEqual(ctx_not_leave.exception.status_code, 409)

        status_ok, body_ok = run_submit(
            "return_to_school",
            {"returnDate": "2027-04-01", "reason": "回復のため"},
            "on_leave",
        )  # type: ignore[misc]
        self.assertEqual(status_ok, 200)
        self.assertEqual(body_ok["application"]["requiredSteps"], 2)

        # 3. withdrawn student cannot submit withdrawal again (409)
        with self.assertRaises(ApiError) as ctx_withdrawn:
            run_submit(
                "withdrawal",
                {"withdrawalDate": "2026-12-31", "reason": "家庭の事情"},
                "withdrawn",
            )
        self.assertEqual(ctx_withdrawn.exception.status_code, 409)

    def test_student_status_two_step_approval_and_status_sync(self) -> None:
        teacher = {"user_id": "u-teacher", "role": "teacher", "institution_code": "EDCKCS01"}
        senior1 = {"user_id": "u-senior-1", "role": "teacher_senior", "institution_code": "EDCKCS01"}

        def run_approve(
            type_id: str,
            caller: dict[str, Any],
            approved_steps: int,
            extra_fields: list[dict[str, str]],
            other_seniors_cnt: int | None = None,
        ):
            exec_calls: list[tuple[str, dict[str, Any]]] = []
            row = {
                "application_id": "app-st-1",
                "type_id": type_id,
                "applicant_user_id": "u-stu-1",
                "status": "pending",
                "approved_steps": approved_steps,
                "required_steps": 2,
                "route_version": 1,
                "revision": 1,
            }

            def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                if "FROM applications WHERE" in sql:
                    return row
                if "FROM approval_route_steps" in sql:
                    step_num = (params or {}).get("s")
                    if step_num == 1:
                        return {"role_id": caller["role"]}
                    if step_num == 2 and caller["role"] in ("teacher_senior", "admin"):
                        return {"role_id": caller["role"]}
                    return None
                if "FROM application_approvals" in sql:
                    return None
                if "FROM users" in sql and "COUNT(*)" in sql:
                    if other_seniors_cnt is None:
                        return None
                    return {"cnt": other_seniors_cnt}
                return None

            def fake_query(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
                if "FROM application_extra_fields" in sql:
                    return extra_fields
                return []

            def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
                exec_calls.append((sql, params or {}))
                return 1

            with mock.patch.object(db, "transaction", _fake_tx), \
                 mock.patch.object(db, "query_one", side_effect=fake_query_one), \
                 mock.patch.object(db, "query", side_effect=fake_query), \
                 mock.patch.object(db, "execute", side_effect=fake_exec):
                _, payload = application_routes.handle(
                    "POST", "/applications/app-st-1/approve", {}, {}, caller
                )  # type: ignore[misc]
            return payload, exec_calls

        leave_fields = [
            {"field_key": "periodStart", "field_value": "2026-12-20"},
            {"field_key": "periodEnd", "field_value": "2027-03-31"},
            {"field_key": "reason", "field_value": "体調療養"},
        ]

        # 1. Step 1 by regular teacher does NOT update student_status_history yet
        res1, calls1 = run_approve("leave_of_absence", teacher, 0, leave_fields)
        self.assertEqual(res1, {"ok": True})
        self.assertFalse(any("student_status_history" in s for s, _ in calls1))

        # 2. Step 2 by teacher_senior updates student_status_history -> on_leave and registration history
        res2, calls2 = run_approve("leave_of_absence", senior1, 1, leave_fields)
        self.assertEqual(res2, {"ok": True})
        self.assertTrue(any("INSERT INTO student_status_history" in s and "'on_leave'" in s for s, _ in calls2))
        self.assertTrue(any("INSERT INTO student_registration_history" in s and "'leave'" in s for s, _ in calls2))

        # 3. teacher_senior as step 1 when ANOTHER teacher_senior exists (cnt=1) -> stays pending (1/2)
        res_s1_with_other, calls_s1_other = run_approve(
            "withdrawal",
            senior1,
            0,
            [{"field_key": "withdrawalDate", "field_value": "2026-12-31"}, {"field_key": "reason", "field_value": "就職"}],
            other_seniors_cnt=1,
        )
        self.assertEqual(res_s1_with_other, {"ok": True})
        self.assertFalse(any("student_registrations" in s for s, _ in calls_s1_other))
        app_upd = next(p for s, p in calls_s1_other if "UPDATE applications" in s)
        self.assertEqual(app_upd["st"], "pending")
        self.assertEqual(app_upd["step"], 1)

        # 4. teacher_senior as step 1 when NO other teacher_senior exists (cnt=0) -> auto-completes step 1+2 & syncs withdrawal
        res_auto, calls_auto = run_approve(
            "withdrawal",
            senior1,
            0,
            [{"field_key": "withdrawalDate", "field_value": "2026-12-31"}, {"field_key": "reason", "field_value": "就職"}],
            other_seniors_cnt=0,
        )
        self.assertEqual(res_auto, {"ok": True, "autoCompleted": True})
        app_upd_auto = next(p for s, p in calls_auto if "UPDATE applications" in s)
        self.assertEqual(app_upd_auto["st"], "approved")
        self.assertEqual(app_upd_auto["step"], 2)
        approval_steps = [p["step"] for s, p in calls_auto if "INSERT INTO application_approvals" in s]
        self.assertEqual(approval_steps, [1, 2])
        self.assertTrue(any("INSERT INTO student_registrations" in s and "'withdrawn'" in s for s, _ in calls_auto))
        self.assertTrue(any("INSERT INTO student_registration_history" in s and "'withdrawn'" in s for s, _ in calls_auto))

        # 5. return_to_school step 2 sets status back to enrolled
        res_ret, calls_ret = run_approve(
            "return_to_school",
            senior1,
            1,
            [{"field_key": "returnDate", "field_value": "2027-04-01"}, {"field_key": "reason", "field_value": "復学"}],
        )
        self.assertEqual(res_ret, {"ok": True})
        self.assertTrue(any("INSERT INTO student_status_history" in s and "'enrolled'" in s for s, _ in calls_ret))
        self.assertTrue(any("INSERT INTO student_registration_history" in s and "'return'" in s for s, _ in calls_ret))

    def test_withdrawn_account_rejected_and_on_leave_allowed(self) -> None:
        # 1. Withdrawn student's existing JWT is rejected with 401 ACCOUNT_INACTIVE
        stu_token = auth_jwt.encode_jwt("u-stu-w", "student")
        with mock.patch.object(
            db,
            "query_one",
            return_value={
                "user_id": "u-stu-w",
                "role": "student",
                "active_session_id": None,
                "institution_code": "EDCKCS01",
                "institution_enabled": True,
                "student_ended_on": "2026-12-01",
            },
        ):
            res_w = handler.lambda_handler(_make_event("GET", "/courses", token=stu_token), None)
        self.assertEqual(res_w["statusCode"], 401)
        self.assertEqual(json.loads(res_w["body"])["code"], "ACCOUNT_INACTIVE")

        # 2. On-leave student is allowed to authenticate and login returns enrollmentStatus='on_leave'
        with mock.patch.object(
            db,
            "query_one",
            side_effect=[
                {
                    "user_id": "u-stu-l",
                    "email": "leave@example.com",
                    "password_hash": "",
                    "role": "student",
                    "institution_code": "EDCKCS01",
                    "institution_name": "KCS北九州情報専門学校",
                    "enrollment_status": "on_leave",
                },
                {"last_name": "休学", "first_name": "太郎", "student_number": "S010"},
            ],
        ):
            status, body = auth_routes.handle(
                "POST",
                "/auth/dev-login",
                {"email": "leave@example.com", "institutionCode": "EDCKCS01"},
                {},
                None,
            )  # type: ignore[misc]
        self.assertEqual(status, 200)
        self.assertEqual(body["user"]["enrollmentStatus"], "on_leave")


class SettingsRoutesTest(unittest.TestCase):
    def test_get_and_put_academic_settings_and_permissions(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        student = {"user_id": "u-stu", "role": "student"}
        stored: dict[str, str] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM app_config" in sql and params and params.get("key") == "academic_config":
                val = stored.get("academic_config")
                return {"value": val} if val is not None else None
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            if "INTO app_config" in sql and params:
                stored[params["key"]] = params["val"]
            return 1

        # 1. Before saving -> 404 ACADEMIC_CONFIG_NOT_FOUND
        with mock.patch.object(db, "query_one", side_effect=fake_query_one):
            with self.assertRaises(ApiError) as ctx_404:
                settings_routes.handle("GET", "/settings/academic", {}, {}, student)
        self.assertEqual(ctx_404.exception.status_code, 404)
        self.assertEqual(ctx_404.exception.code, "ACADEMIC_CONFIG_NOT_FOUND")

        # 2. Non-admin cannot PUT
        valid_body = {
            "terms": [
                {"id": "term1", "label": "夏期"},
                {"id": "term2", "label": "冬期"},
                {"id": "term3", "label": "春期"},
            ],
            "grades": {"count": 3, "labels": ["初級", "中級", "上級"]},
        }
        for non_admin in (teacher, student):
            with self.assertRaises(ApiError) as ctx_403:
                settings_routes.handle("PUT", "/settings/academic", valid_body, {}, non_admin)
            self.assertEqual(ctx_403.exception.status_code, 403)
            self.assertEqual(ctx_403.exception.code, "SETTINGS_PERMISSION_DENIED")

        # 3. Admin saves -> persisted in app_config and readable by any authenticated role
        with mock.patch.object(db, "execute", side_effect=fake_exec), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one):
            put_status, put_payload = settings_routes.handle(
                "PUT",
                "/settings/academic",
                valid_body,
                {},
                admin,
            )  # type: ignore[misc]
            self.assertEqual(put_status, 200)
            self.assertTrue(put_payload["ok"])
            self.assertEqual(put_payload["grades"], {"count": 3, "labels": ["初級", "中級", "上級"]})

            get_status, get_payload = settings_routes.handle("GET", "/settings/academic", {}, {}, student)  # type: ignore[misc]
            self.assertEqual(get_status, 200)
            self.assertEqual(get_payload, valid_body)

    def test_academic_settings_validation_rejects_invalid_payloads(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        invalid_cases = [
            {"terms": [], "grades": {"labels": ["1年"]}},
            {
                "terms": [{"id": f"term{i}", "label": f"学期{i}"} for i in range(1, 8)],
                "grades": {"labels": ["1年"]},
            },
            {
                "terms": [{"id": "term1", "label": "前期"}, {"id": "term1", "label": "後期"}],
                "grades": {"labels": ["1年"]},
            },
            {
                "terms": [{"id": "term1", "label": "前期"}, {"id": "term2", "label": "前期"}],
                "grades": {"labels": ["1年"]},
            },
            {
                "terms": [{"id": "term1", "label": "   "}],
                "grades": {"labels": ["1年"]},
            },
            {"terms": [{"id": "term1", "label": "前期"}], "grades": {"labels": []}},
            {
                "terms": [{"id": "term1", "label": "前期"}],
                "grades": {"labels": [f"{i}年" for i in range(1, 14)]},
            },
            {"terms": [{"id": "term1", "label": "前期"}], "grades": {"labels": ["共通"]}},
            {"terms": [{"id": "term1", "label": "前期"}], "grades": {"labels": ["1年", "1年"]}},
        ]
        for bad in invalid_cases:
            with self.assertRaises(ApiError) as ctx:
                settings_routes.handle("PUT", "/settings/academic", bad, {}, admin)
            self.assertEqual(ctx.exception.status_code, 400, f"Expected 400 for {bad}")
            self.assertEqual(ctx.exception.code, "INVALID_ACADEMIC_CONFIG")

    def test_lambda_handler_routes_academic_settings_end_to_end(self) -> None:
        token = auth_jwt.encode_jwt("u-admin", "admin", session_id="sid-1")
        stored_json = json.dumps(
            {
                "terms": [{"id": "term1", "label": "前期"}, {"id": "term2", "label": "後期"}],
                "grades": {"count": 4, "labels": ["1年", "2年", "3年", "4年"]},
            },
            ensure_ascii=False,
        )

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u-admin", "role": "admin", "active_session_id": "sid-1"}
            if "FROM app_config" in sql:
                return {"value": stored_json}
            return None

        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "close_conn"):
            res = handler.lambda_handler(_make_event("GET", "/settings/academic", token=token), None)
        self.assertEqual(res["statusCode"], 200)
        body = json.loads(res["body"])
        self.assertEqual(len(body["terms"]), 2)
        self.assertEqual(body["grades"]["count"], 4)

    def test_timetable_settings_get_defaults_admin_only_put_and_round_trip(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        student = {"user_id": "u-student", "role": "student"}
        store: dict[str, str] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            key = (params or {}).get("key", "")
            val = store.get(key)
            return {"value": val} if val is not None else None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            assert params is not None
            store[params["key"]] = params["val"]
            return 1

        # 1. Before saving, GET returns 200 with the 5-period defaults
        with mock.patch.object(db, "query_one", side_effect=fake_query_one):
            get_status, get_payload = settings_routes.handle("GET", "/settings/timetable", {}, {}, student)  # type: ignore[misc]
        self.assertEqual(get_status, 200)
        self.assertEqual(len(get_payload["periods"]), 5)
        self.assertEqual(get_payload["periods"][0], {"period": 1, "startMinute": 540, "endMinute": 630})
        self.assertEqual(get_payload["periods"][4], {"period": 5, "startMinute": 980, "endMinute": 1070})

        # 2. Non-admin cannot PUT
        valid_body = {
            "periods": [
                {"period": 1, "startMinute": 540, "endMinute": 630},
                {"period": 2, "startMinute": 640, "endMinute": 730},
                {"period": 3, "startMinute": 780, "endMinute": 870},
                {"period": 4, "startMinute": 880, "endMinute": 970},
                {"period": 5, "startMinute": 980, "endMinute": 1070},
                {"period": 6, "startMinute": 1080, "endMinute": 1170},
            ]
        }
        for non_admin in (teacher, student):
            with self.assertRaises(ApiError) as ctx_403:
                settings_routes.handle("PUT", "/settings/timetable", valid_body, {}, non_admin)
            self.assertEqual(ctx_403.exception.status_code, 403)
            self.assertEqual(ctx_403.exception.code, "SETTINGS_PERMISSION_DENIED")

        # 3. Admin saves -> persisted in app_config and readable by any authenticated role
        with mock.patch.object(db, "execute", side_effect=fake_exec), \
             mock.patch.object(db, "query_one", side_effect=fake_query_one):
            put_status, put_payload = settings_routes.handle(
                "PUT",
                "/settings/timetable",
                valid_body,
                {},
                admin,
            )  # type: ignore[misc]
            self.assertEqual(put_status, 200)
            self.assertTrue(put_payload["ok"])
            self.assertEqual(put_payload["periods"], valid_body["periods"])

            get_status2, get_payload2 = settings_routes.handle("GET", "/settings/timetable", {}, {}, student)  # type: ignore[misc]
            self.assertEqual(get_status2, 200)
            self.assertEqual(get_payload2, valid_body)

        # 4. Corrupted stored value falls back cleanly to default config
        store[settings_routes.TIMETABLE_CONFIG_KEY] = "{broken json"
        with mock.patch.object(db, "query_one", side_effect=fake_query_one):
            fallback_status, fallback_payload = settings_routes.handle("GET", "/settings/timetable", {}, {}, teacher)  # type: ignore[misc]
        self.assertEqual(fallback_status, 200)
        self.assertEqual(len(fallback_payload["periods"]), 5)

    def test_timetable_settings_validation_rejects_invalid_payloads(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        invalid_cases: list[dict[str, Any]] = [
            {},
            {"periods": []},
            {
                "periods": [
                    {"period": i, "startMinute": 60 * i, "endMinute": 60 * i + 45}
                    for i in range(1, 10)
                ]
            },
            {"periods": [{"period": 2, "startMinute": 540, "endMinute": 630}]},
            {"periods": [{"period": True, "startMinute": 540, "endMinute": 630}]},
            {"periods": [{"period": 1, "startMinute": -1, "endMinute": 630}]},
            {"periods": [{"period": 1, "startMinute": 630, "endMinute": 630}]},
            {"periods": [{"period": 1, "startMinute": 630, "endMinute": 1441}]},
            {
                "periods": [
                    {"period": 1, "startMinute": 540, "endMinute": 630},
                    {"period": 2, "startMinute": 620, "endMinute": 700},
                ]
            },
        ]
        for bad in invalid_cases:
            with self.assertRaises(ApiError) as ctx:
                settings_routes.handle("PUT", "/settings/timetable", bad, {}, admin)
            self.assertEqual(ctx.exception.status_code, 400, f"Expected 400 for {bad}")
            self.assertEqual(ctx.exception.code, "INVALID_TIMETABLE_CONFIG")

    def test_lambda_handler_routes_timetable_settings_end_to_end(self) -> None:
        token = auth_jwt.encode_jwt("u-admin", "admin", session_id="sid-1")
        stored: dict[str, str] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u-admin", "role": "admin", "active_session_id": "sid-1"}
            if "FROM app_config" in sql:
                val = stored.get((params or {}).get("key", ""))
                return {"value": val} if val is not None else None
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            assert params is not None
            stored[params["key"]] = params["val"]
            return 1

        # Unauthenticated request is rejected
        with mock.patch.object(db, "close_conn"):
            res_unauth = handler.lambda_handler(_make_event("GET", "/settings/timetable"), None)
        self.assertEqual(res_unauth["statusCode"], 401)

        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec), \
             mock.patch.object(db, "close_conn"):
            res_get = handler.lambda_handler(_make_event("GET", "/settings/timetable", token=token), None)
            self.assertEqual(res_get["statusCode"], 200)
            self.assertEqual(len(json.loads(res_get["body"])["periods"]), 5)

            body_six = {
                "periods": [
                    *settings_routes.DEFAULT_TIMETABLE_PERIODS,
                    {"period": 6, "startMinute": 1080, "endMinute": 1170},
                ]
            }
            res_put = handler.lambda_handler(
                _make_event("PUT", "/settings/timetable", body=body_six, token=token),
                None,
            )
            self.assertEqual(res_put["statusCode"], 200)
            self.assertEqual(len(json.loads(res_put["body"])["periods"]), 6)

            res_get2 = handler.lambda_handler(_make_event("GET", "/settings/timetable", token=token), None)
            self.assertEqual(res_get2["statusCode"], 200)
            self.assertEqual(len(json.loads(res_get2["body"])["periods"]), 6)

    def test_attendance_settings_defaults_admin_only_put_validation_and_e2e(self) -> None:
        admin = {"user_id": "u-admin", "role": "admin"}
        teacher = {"user_id": "u-teacher", "role": "teacher"}
        student = {"user_id": "u-student", "role": "student"}
        stored: dict[str, str] = {}

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            if "FROM users" in sql:
                return {"user_id": "u-admin", "role": "admin", "active_session_id": "sid-1"}
            if "FROM app_config" in sql:
                val = stored.get((params or {}).get("key", ""))
                return {"value": val} if val is not None else None
            return None

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            assert params is not None
            stored[params["key"]] = params["val"]
            return 1

        # 1. Defaults when unsaved
        with mock.patch.object(db, "query_one", side_effect=fake_query_one):
            st, body = settings_routes.handle("GET", "/settings/attendance", {}, {}, student)  # type: ignore[misc]
        self.assertEqual(st, 200)
        self.assertEqual(
            body,
            {
                "lateEarlyPerShortage": 3,
                "shortagePerAbsence": 3,
                "lateLimitMinutes": 30,
                "earlyLeaveLimitMinutes": 30,
            },
        )

        # 2. Non-admin cannot PUT
        valid_body = {
            "lateEarlyPerShortage": 2,
            "shortagePerAbsence": 4,
            "lateLimitMinutes": 15,
            "earlyLeaveLimitMinutes": 20,
        }
        for non_admin in (teacher, student):
            with self.assertRaises(ApiError) as ctx_403:
                settings_routes.handle("PUT", "/settings/attendance", valid_body, {}, non_admin)
            self.assertEqual(ctx_403.exception.status_code, 403)
            self.assertEqual(ctx_403.exception.code, "SETTINGS_PERMISSION_DENIED")

        # 3. Validation rejects invalid payloads
        invalid_cases = [
            {**valid_body, "lateEarlyPerShortage": 0},
            {**valid_body, "shortagePerAbsence": 100},
            {**valid_body, "lateLimitMinutes": -1},
            {**valid_body, "lateLimitMinutes": 181},
            {**valid_body, "earlyLeaveLimitMinutes": -1},
            {**valid_body, "earlyLeaveLimitMinutes": True},
        ]
        for bad in invalid_cases:
            with self.assertRaises(ApiError) as ctx_400:
                settings_routes.handle("PUT", "/settings/attendance", bad, {}, admin)
            self.assertEqual(ctx_400.exception.status_code, 400)
            self.assertEqual(ctx_400.exception.code, "INVALID_ATTENDANCE_CONFIG")

        # 4. E2E PUT/GET through lambda_handler (and 401 unauthenticated)
        with mock.patch.object(db, "close_conn"):
            res_unauth = handler.lambda_handler(_make_event("GET", "/settings/attendance"), None)
        self.assertEqual(res_unauth["statusCode"], 401)

        token = auth_jwt.encode_jwt("u-admin", "admin", session_id="sid-1")
        with mock.patch.object(db, "query_one", side_effect=fake_query_one), \
             mock.patch.object(db, "execute", side_effect=fake_exec), \
             mock.patch.object(db, "close_conn"):
            res_put = handler.lambda_handler(
                _make_event("PUT", "/settings/attendance", body=valid_body, token=token),
                None,
            )
            self.assertEqual(res_put["statusCode"], 200)
            self.assertEqual(json.loads(res_put["body"]), {"ok": True, **valid_body})

            res_get = handler.lambda_handler(_make_event("GET", "/settings/attendance", token=token), None)
            self.assertEqual(res_get["statusCode"], 200)
            self.assertEqual(json.loads(res_get["body"]), valid_body)


class PrivateVpcAuthAndAdminInvokeTest(unittest.TestCase):
    def tearDown(self) -> None:
        auth_jwt._cached_jwt_secret = None
        os.environ["JWT_SECRET_VALUE"] = "test-secret-key-for-unit-tests-only-1234567890"

    def test_jwt_secret_reads_from_aurora_app_config(self) -> None:
        auth_jwt._cached_jwt_secret = None
        os.environ.pop("JWT_SECRET_VALUE", None)
        with mock.patch.object(db, "execute") as mock_exec, mock.patch.object(
            db, "query_one", return_value={"value": "stored-in-aurora-secret"}
        ):
            secret = auth_jwt._get_jwt_secret()
        self.assertEqual(secret, b"stored-in-aurora-secret")
        self.assertEqual(mock_exec.call_count, 1)

    def test_jwt_secret_generates_and_persists_when_missing(self) -> None:
        auth_jwt._cached_jwt_secret = None
        os.environ.pop("JWT_SECRET_VALUE", None)
        inserted: dict[str, str] = {}

        def fake_exec(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None) -> int:
            if params and "val" in params:
                inserted["val"] = params["val"]
            return 1

        def fake_query_one(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
            return {"value": inserted["val"]} if "val" in inserted else None

        with mock.patch.object(db, "execute", side_effect=fake_exec), mock.patch.object(
            db, "query_one", side_effect=fake_query_one
        ):
            secret = auth_jwt._get_jwt_secret()
        self.assertTrue(len(secret) >= 32)
        self.assertEqual(secret.decode("utf-8"), inserted["val"])

    def test_admin_invoke_only_allowed_without_api_gateway_context(self) -> None:
        with mock.patch.object(db, "execute") as mock_exec:
            res = handler.lambda_handler({"_adminAction": "set_jwt_secret", "value": "new-secret"}, None)
        self.assertEqual(res, {"ok": True})
        self.assertEqual(mock_exec.call_count, 2)

        with mock.patch.object(s3_media, "head_object", return_value=None):
            res_s3 = handler.lambda_handler({"_adminAction": "s3_smoke_test"}, None)
        self.assertEqual(res_s3, {"ok": True, "exists": False})

        # HTTP event carrying _adminAction must NEVER execute admin hook
        http_event = _make_event("GET", "/users")
        http_event["_adminAction"] = "s3_smoke_test"
        res_http = handler.lambda_handler(http_event, None)
        self.assertEqual(res_http["statusCode"], 401)

    def test_lambda_handler_always_closes_db_conn_after_request(self) -> None:
        with mock.patch.object(db, "query_one", return_value={"ok": 1}), mock.patch.object(
            db, "close_conn"
        ) as mock_close:
            res = handler.lambda_handler(_make_event("GET", "/health"), None)
        self.assertEqual(res["statusCode"], 200)
        mock_close.assert_called_once()

        with mock.patch.object(db, "query_one", side_effect=RuntimeError("boom")), mock.patch.object(
            db, "close_conn"
        ) as mock_close:
            res_err = handler.lambda_handler(_make_event("GET", "/health"), None)
        self.assertEqual(res_err["statusCode"], 500)
        mock_close.assert_called_once()

        with mock.patch.object(s3_media, "head_object", return_value=None), mock.patch.object(
            db, "close_conn"
        ) as mock_close:
            res_admin = handler.lambda_handler({"_adminAction": "s3_smoke_test"}, None)
        self.assertEqual(res_admin, {"ok": True, "exists": False})
        mock_close.assert_called_once()


if __name__ == "__main__":
    unittest.main()
