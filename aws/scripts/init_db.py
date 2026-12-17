#!/usr/bin/env python3
"""Initialize Nexus Aurora PostgreSQL Express schema, triggers, and master seeds via TLS + IAM auth."""

from __future__ import annotations

import argparse
import json
import pathlib
import ssl
import subprocess
import sys
import time

# Allow importing vendored pg8000 installed by deploy.sh into aws/lambda/_vendor
_ROOT = pathlib.Path(__file__).resolve().parent.parent
_VENDOR = _ROOT / "lambda" / "_vendor"
if _VENDOR.exists():
    sys.path.insert(0, str(_VENDOR))

import pg8000.native as pg  # noqa: E402


def split_sql_statements(sql: str) -> list[str]:
    """Split PostgreSQL SQL script into individual statements, preserving $$ blocks and quotes."""
    statements: list[str] = []
    buf: list[str] = []
    i = 0
    n = len(sql)
    in_single = False
    in_double = False
    dollar_tag: str | None = None

    while i < n:
        ch = sql[i]
        nxt = sql[i + 1] if i + 1 < n else ""

        if not in_single and not in_double and dollar_tag is None and ch == "-" and nxt == "-":
            newline = sql.find("\n", i)
            if newline == -1:
                break
            i = newline + 1
            continue

        if not in_single and not in_double and dollar_tag is None and ch == "/" and nxt == "*":
            end = sql.find("*/", i + 2)
            if end == -1:
                break
            i = end + 2
            continue

        if not in_single and not in_double and ch == "$":
            j = i + 1
            while j < n and (sql[j].isalnum() or sql[j] == "_"):
                j += 1
            if j < n and sql[j] == "$":
                tag = sql[i : j + 1]
                buf.append(tag)
                if dollar_tag is None:
                    dollar_tag = tag
                elif dollar_tag == tag:
                    dollar_tag = None
                i = j + 1
                continue

        if dollar_tag is None:
            if ch == "'" and not in_double:
                buf.append(ch)
                if in_single and nxt == "'":
                    buf.append(nxt)
                    i += 2
                    continue
                in_single = not in_single
                i += 1
                continue

            if ch == '"' and not in_single:
                buf.append(ch)
                in_double = not in_double
                i += 1
                continue

            if ch == ";" and not in_single and not in_double:
                stmt = "".join(buf).strip()
                if stmt:
                    statements.append(stmt)
                buf = []
                i += 1
                continue

        buf.append(ch)
        i += 1

    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements


def aws_cli_text(args: list[str], profile: str, region: str) -> str:
    cmd = ["aws", "--profile", profile, "--region", region, *args]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(f"AWS CLI failed: {' '.join(args[:3])}\n{proc.stderr.strip()}")
    return proc.stdout.strip()


def get_cluster_connection_info(cluster_id: str, profile: str, region: str) -> tuple[str, int]:
    raw = aws_cli_text(
        ["rds", "describe-db-clusters", "--db-cluster-identifier", cluster_id, "--output", "json"],
        profile,
        region,
    )
    cluster = json.loads(raw)["DBClusters"][0]
    return cluster["Endpoint"], int(cluster.get("Port", 5432))


def connect_aurora(
    cluster_id: str,
    profile: str,
    region: str,
    database: str = "postgres",
    user: str = "postgres",
    retries: int = 6,
) -> pg.Connection:
    host, port = get_cluster_connection_info(cluster_id, profile, region)
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE

    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            token = aws_cli_text(
                [
                    "rds",
                    "generate-db-auth-token",
                    "--hostname",
                    host,
                    "--port",
                    str(port),
                    "--username",
                    user,
                ],
                profile,
                region,
            )
            return pg.Connection(
                user=user,
                password=token,
                host=host,
                port=port,
                database=database,
                ssl_context=ctx,
                timeout=30,
            )
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                wait_s = min(5 * attempt, 20)
                print(f"  [retry {attempt}/{retries}] Connecting to Aurora ({host})... waiting {wait_s}s ({exc})", file=sys.stderr)
                time.sleep(wait_s)
                continue
            raise
    assert last_err is not None
    raise last_err


def run_sql_file(conn: pg.Connection, path: pathlib.Path, transactional: bool = False) -> None:
    sql_text = path.read_text(encoding="utf-8")
    statements = split_sql_statements(sql_text)
    print(f"Applying {path.name} ({len(statements)} statements, transactional={transactional})...")
    if transactional:
        conn.run("BEGIN")
    try:
        for idx, stmt in enumerate(statements, start=1):
            first_line = stmt.splitlines()[0][:80]
            print(f"  [{idx}/{len(statements)}] {first_line}")
            conn.run(stmt)
        if transactional:
            conn.run("COMMIT")
    except Exception:
        if transactional:
            conn.run("ROLLBACK")
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description="Initialize Nexus PostgreSQL Express DB via IAM auth")
    parser.add_argument("--cluster-id", default="nexus-aurora-cluster")
    parser.add_argument("--profile", default="SeniorProject")
    parser.add_argument("--region", default="ap-southeast-2")
    parser.add_argument("--database", default="postgres")
    parser.add_argument("--user", default="postgres")
    args = parser.parse_args()

    print(f"Connecting to Aurora Express cluster '{args.cluster_id}' (auto-resuming if paused at 0 ACU)...")
    conn = connect_aurora(args.cluster_id, args.profile, args.region, args.database, args.user)
    try:
        conn.run("SELECT 1")
        db_dir = _ROOT / "db"
        run_sql_file(conn, db_dir / "001_schema.sql", transactional=False)
        run_sql_file(conn, db_dir / "002_triggers.sql", transactional=False)
        run_sql_file(conn, db_dir / "003_seed_masters.sql", transactional=True)
        run_sql_file(conn, db_dir / "004_admin_display_name.sql", transactional=True)
        run_sql_file(conn, db_dir / "005_chat_room_hide.sql", transactional=True)
        run_sql_file(conn, db_dir / "006_classroom_blocked_slots.sql", transactional=True)
        run_sql_file(conn, db_dir / "006_notification_important.sql", transactional=True)
        run_sql_file(conn, db_dir / "007_chat_calls.sql", transactional=True)
        run_sql_file(conn, db_dir / "008_chat_presence.sql", transactional=True)
        run_sql_file(conn, db_dir / "009_institutions.sql", transactional=True)
        run_sql_file(conn, db_dir / "010_student_status_applications.sql", transactional=True)
    finally:
        conn.close()

    print("Database initialization completed successfully.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
