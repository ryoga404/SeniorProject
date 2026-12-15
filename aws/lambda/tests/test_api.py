"""Unit tests for Nexus AWS Lambda backend helpers and SQL tooling."""

from __future__ import annotations

import os
import pathlib
import sys
import unittest

LAMBDA_DIR = pathlib.Path(__file__).resolve().parent.parent
SCRIPTS_DIR = LAMBDA_DIR.parent / "scripts"
sys.path.insert(0, str(LAMBDA_DIR))
sys.path.insert(0, str(SCRIPTS_DIR))

os.environ["JWT_SECRET_VALUE"] = "test-secret-key-for-unit-tests-only-1234567890"

import auth_jwt  # noqa: E402
from errors import ApiError  # noqa: E402
from routes import common  # noqa: E402


class AuthJwtTest(unittest.TestCase):
    def test_password_hash_and_verify(self) -> None:
        stored = auth_jwt.hash_for_storage("secret123", salt="0123456789abcdef0123456789abcdef")
        self.assertTrue(stored.startswith("0123456789abcdef0123456789abcdef:"))
        self.assertTrue(auth_jwt.verify_password("secret123", stored))
        self.assertFalse(auth_jwt.verify_password("wrong", stored))
        self.assertFalse(auth_jwt.verify_password("secret123", "malformed"))

    def test_jwt_roundtrip_and_expiry(self) -> None:
        token = auth_jwt.encode_jwt("user-1", "admin", ttl_seconds=60)
        claims = auth_jwt.decode_jwt(token)
        self.assertEqual(claims["sub"], "user-1")
        self.assertEqual(claims["role"], "admin")

        expired = auth_jwt.encode_jwt("user-1", "admin", ttl_seconds=-10)
        with self.assertRaises(ApiError) as ctx:
            auth_jwt.decode_jwt(expired)
        self.assertEqual(ctx.exception.code, "TOKEN_EXPIRED")

        # Flip a non-padding character in the signature (last char of 43-char b64url has 2 unused bits)
        tampered = token[:-2] + ("A" if token[-2] != "A" else "B") + token[-1]
        with self.assertRaises(ApiError) as ctx2:
            auth_jwt.decode_jwt(tampered)
        self.assertEqual(ctx2.exception.code, "UNAUTHORIZED")


class CommonHelpersTest(unittest.TestCase):
    def test_role_creation_matrix(self) -> None:
        self.assertTrue(common.can_create_role("admin", "admin"))
        self.assertTrue(common.can_create_role("admin", "teacher_senior"))
        self.assertTrue(common.can_create_role("admin", "student"))
        self.assertFalse(common.can_create_role("teacher_senior", "admin"))
        self.assertFalse(common.can_create_role("teacher_senior", "student"))
        self.assertTrue(common.can_create_role("teacher_senior", "teacher"))
        self.assertTrue(common.can_create_role("teacher", "student"))
        self.assertFalse(common.can_create_role("teacher_clerk", "student"))
        self.assertFalse(common.can_create_role("student", "student"))

    def test_role_change_matrix(self) -> None:
        self.assertTrue(common.can_change_role("admin", "teacher", "teacher_senior"))
        self.assertTrue(common.can_change_role("teacher_senior", "teacher", "teacher_career"))
        self.assertTrue(common.can_change_role("teacher", "teacher_clerk", "teacher_publicity"))
        # Same or higher rank, admin promotion/demotion, and any student involvement are denied
        self.assertFalse(common.can_change_role("teacher_senior", "teacher", "teacher_senior"))
        self.assertFalse(common.can_change_role("teacher", "teacher_senior", "teacher_clerk"))
        self.assertFalse(common.can_change_role("admin", "teacher", "admin"))
        self.assertFalse(common.can_change_role("admin", "admin", "teacher"))
        self.assertFalse(common.can_change_role("admin", "student", "teacher"))
        self.assertFalse(common.can_change_role("admin", "teacher", "student"))
        self.assertFalse(common.can_change_role("admin", "unknown", "teacher"))

    def test_normalize_kana_and_phone(self) -> None:
        self.assertEqual(common.normalize_kana("ヤマダ タロウ"), "やまだ たろう")
        self.assertEqual(common.normalize_phone("090-1234-5678"), "09012345678")

    def test_extra_grades_roundtrip(self) -> None:
        self.assertEqual(common.encode_extra_grades([3, 1, 3, 2]), "1,2,3")
        self.assertEqual(common.decode_extra_grades("3,1,2"), [1, 2, 3])
        self.assertEqual(common.decode_extra_grades(""), [])

    def test_post_tags_order(self) -> None:
        self.assertEqual(common.encode_post_tags(["deadline", "important"]), "important,deadline")
        self.assertEqual(common.decode_post_tags("deadline,important,unknown"), ["important", "deadline"])


if __name__ == "__main__":
    unittest.main()
