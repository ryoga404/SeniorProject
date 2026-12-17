#!/usr/bin/env python3
"""Verify Nexus Aurora PostgreSQL tables, master seeds, and triggers (non-destructive)."""

from __future__ import annotations

import argparse
import sys

from init_db import connect_aurora


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify Nexus Aurora PostgreSQL setup")
    parser.add_argument("--cluster-id", default="nexus-aurora-cluster")
    parser.add_argument("--profile", default="SeniorProject")
    parser.add_argument("--region", default="ap-southeast-2")
    parser.add_argument("--database", default="postgres")
    parser.add_argument("--user", default="postgres")
    args = parser.parse_args()

    conn = connect_aurora(args.cluster_id, args.profile, args.region, args.database, args.user)
    try:
        def scalar(sql: str) -> int:
            return int(conn.run(sql)[0][0])

        # 1. Table count
        table_count = scalar(
            "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE'"
        )
        print(f"[OK] Public tables: {table_count}")
        assert table_count == 69, f"Expected 69 tables, found {table_count}"

        # 2. Master seed counts
        expected_seeds = {
            "institutions": 2,
            "roles": 7,
            "student_events": 8,
            "notification_events": 9,
            "certificate_types": 4,
            "application_types": 14,
            "approval_route_versions": 14,
            "approval_route_steps": 53,
        }
        for tbl, expected in expected_seeds.items():
            cnt = scalar(f"SELECT COUNT(*) FROM {tbl}")
            print(f"[OK] Seed {tbl}: {cnt} (expected {expected})")
            assert cnt == expected, f"Seed mismatch in {tbl}: got {cnt}, expected {expected}"

        # 3. Trigger verification inside a rolled-back transaction
        conn.run("BEGIN")
        try:
            conn.run(
                "INSERT INTO users (user_id, email, password_hash, role, institution_code, created_at) "
                "VALUES ('_test_t1', 'TestTeacher@Example.com', 'hash', 'teacher', 'EDCKCS01', '2026-04-01T00:00:00Z')"
            )
            assert scalar("SELECT COUNT(*) FROM users WHERE email = 'testteacher@example.com'") == 1
            print("[OK] CITEXT case-insensitive email lookup verified")

            conn.run("INSERT INTO teacher_masters (user_id, last_name, first_name) VALUES ('_test_t1', '山田', '太郎')")
            conn.run("INSERT INTO teachers (user_id, last_name, first_name, teacher_number) VALUES ('_test_t1', '山田', '太郎', 'T99999')")
            assert scalar("SELECT COUNT(*) FROM teacher_role_grants WHERE teacher_user_id = '_test_t1' AND role_id = 'teacher' AND end_date IS NULL") == 1
            print("[OK] trg_teachers_grant_role verified")

            conn.run("UPDATE users SET role = 'teacher_senior' WHERE user_id = '_test_t1'")
            assert scalar("SELECT COUNT(*) FROM teacher_role_grants WHERE teacher_user_id = '_test_t1' AND role_id = 'teacher' AND end_date IS NOT NULL") == 1
            assert scalar("SELECT COUNT(*) FROM teacher_role_grants WHERE teacher_user_id = '_test_t1' AND role_id = 'teacher_senior' AND end_date IS NULL") == 1
            print("[OK] trg_users_role_changed verified")

            conn.run(
                "INSERT INTO users (user_id, email, password_hash, role, institution_code, created_at) "
                "VALUES ('_test_s1', 'student1@example.com', '', 'student', 'EDCKCS01', '2026-04-01T00:00:00Z')"
            )
            conn.run("INSERT INTO student_masters (user_id, last_name, first_name) VALUES ('_test_s1', '佐藤', '花子')")
            conn.run("INSERT INTO students (user_id, last_name, first_name, student_number) VALUES ('_test_s1', '佐藤', '花子', 'S99999')")
            assert scalar("SELECT COUNT(*) FROM student_registrations WHERE user_id = '_test_s1'") == 1
            assert scalar("SELECT COUNT(*) FROM student_registration_history WHERE user_id = '_test_s1'") == 1
            assert scalar("SELECT COUNT(*) FROM student_status_history WHERE user_id = '_test_s1' AND status = 'enrolled'") == 1
            print("[OK] trg_students_register verified")

            conn.run("INSERT INTO courses (course_id, name, years) VALUES ('_test_c1', 'テスト学科', 2)")
            conn.run("INSERT INTO classes (class_id, school_year, course_id, grade, name) VALUES ('_test_cls1', 2026, '_test_c1', 1, 'A')")
            conn.run("INSERT INTO class_members (class_id, user_id, added_at) VALUES ('_test_cls1', '_test_s1', '2026-04-01T00:00:00Z')")
            assert scalar("SELECT COUNT(*) FROM class_affiliations WHERE user_id = '_test_s1' AND class_id = '_test_cls1' AND end_date IS NULL") == 1
            print("[OK] trg_class_members_affiliate verified")

            conn.run("DELETE FROM class_members WHERE class_id = '_test_cls1' AND user_id = '_test_s1'")
            assert scalar("SELECT COUNT(*) FROM class_affiliations WHERE user_id = '_test_s1' AND class_id = '_test_cls1' AND end_date IS NOT NULL") == 1
            print("[OK] trg_class_members_leave verified")

            conn.run("SAVEPOINT sp_append_only")
            try:
                conn.run("UPDATE student_registration_history SET note = 'tamper' WHERE user_id = '_test_s1'")
                raise AssertionError("Append-only trigger did NOT block UPDATE!")
            except Exception as exc:
                assert "append-only" in str(exc), f"Unexpected error: {exc}"
                conn.run("ROLLBACK TO SAVEPOINT sp_append_only")
                print("[OK] Append-only trigger blocked UPDATE as expected")
        finally:
            conn.run("ROLLBACK")
    finally:
        conn.close()

    print("All database verification checks passed!")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssertionError as e:
        print(f"[FAIL] {e}", file=sys.stderr)
        raise SystemExit(1)
