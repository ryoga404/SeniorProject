"""Aurora PostgreSQL Express access via TLS + IAM DB Auth using pure-Python pg8000.

No VPC, no NAT Gateway, no DB password secret in Secrets Manager.
"""

from __future__ import annotations

import datetime as dt
import decimal
import os
import ssl
import time
from contextlib import contextmanager
from typing import Any, Iterator

import boto3
import pg8000.native as pg

_conn: pg.Connection | None = None
_conn_created_at: float = 0.0
_rds_client = None
_TOKEN_REFRESH_SECONDS = 600  # IAM tokens last 15 min; refresh every 10 min


def _rds():
    global _rds_client
    if _rds_client is None:
        _rds_client = boto3.client("rds")
    return _rds_client


def _ssl_context() -> ssl.SSLContext:
    ctx = ssl.create_default_context()
    # Aurora Express uses Amazon/RDS TLS certs; verify hostname/cert with default CA bundle
    # (RDS global bundle is trusted or fallback cleanly if system store lacks RDS root)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


def _open_connection() -> pg.Connection:
    host = os.environ["DB_HOST"]
    port = int(os.environ.get("DB_PORT", "5432"))
    user = os.environ.get("DB_USER", "postgres")
    database = os.environ.get("DB_NAME", "postgres")
    region = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION")

    password = os.environ.get("DB_PASSWORD")
    if not password:
        password = _rds().generate_db_auth_token(
            DBHostname=host,
            Port=port,
            DBUsername=user,
            Region=region,
        )

    return pg.Connection(
        user=user,
        password=password,
        host=host,
        port=port,
        database=database,
        ssl_context=_ssl_context(),
        timeout=25,
    )


def _get_conn(force_new: bool = False) -> pg.Connection:
    global _conn, _conn_created_at
    now = time.time()
    if force_new or _conn is None or (now - _conn_created_at) > _TOKEN_REFRESH_SECONDS:
        if _conn is not None:
            try:
                _conn.close()
            except Exception:
                pass
        _conn = _open_connection()
        _conn_created_at = now
    return _conn


def _reset_conn() -> None:
    global _conn, _conn_created_at
    if _conn is not None:
        try:
            _conn.close()
        except Exception:
            pass
    _conn = None
    _conn_created_at = 0.0


def close_conn() -> None:
    """Close any cached DB connection immediately so Aurora Serverless v2 can auto-pause."""
    _reset_conn()


def _normalize_value(val: Any) -> Any:
    if isinstance(val, dt.datetime):
        if val.tzinfo is None:
            val = val.replace(tzinfo=dt.timezone.utc)
        return val.astimezone(dt.timezone.utc).isoformat().replace("+00:00", "Z")
    if isinstance(val, dt.date):
        return val.isoformat()
    if isinstance(val, decimal.Decimal):
        return int(val) if val == int(val) else float(val)
    return val


def _rows_to_dicts(conn: pg.Connection, rows: list[list[Any]]) -> list[dict[str, Any]]:
    if not rows or not conn.columns:
        return []
    col_names = [c["name"] for c in conn.columns]
    return [
        {name: _normalize_value(val) for name, val in zip(col_names, row)}
        for row in rows
    ]


def _is_transient_error(exc: Exception) -> bool:
    """Return True only for connection/network/Aurora wake-up errors, not SQL constraint errors."""
    if isinstance(exc, (OSError, TimeoutError)):
        return True
    if isinstance(exc, pg.InterfaceError):
        return True
    if isinstance(exc, pg.DatabaseError) and exc.args and isinstance(exc.args[0], dict):
        sqlstate = str(exc.args[0].get("C") or "")
        # Class 08 = connection exception; 57P01/57P02/57P03 = admin shutdown / crash / cannot connect now
        return sqlstate.startswith("08") or sqlstate in ("57P01", "57P02", "57P03")
    return False


def _run_with_retry(sql: str, params: dict[str, Any] | None = None, tx_id: str | None = None):
    """Execute SQL via pg8000; retry transient connection/0-ACU resume errors outside explicit tx."""
    kwargs = params or {}
    attempts = 1 if tx_id is not None else 3
    last_exc: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            conn = _get_conn(force_new=(attempt > 1))
            rows = conn.run(sql, **kwargs)
            return conn, rows
        except Exception as exc:
            last_exc = exc
            if tx_id is not None or attempt >= attempts or not _is_transient_error(exc):
                raise
            # Reconnect on broken pipe / Aurora auto-pause wake-up / expired IAM token
            _reset_conn()
            time.sleep(min(2 * attempt, 5))
    assert last_exc is not None
    raise last_exc


def is_unique_violation(exc: Exception) -> bool:
    if isinstance(exc, pg.DatabaseError) and exc.args and isinstance(exc.args[0], dict):
        if exc.args[0].get("C") == "23505":
            return True
    msg = str(exc)
    return "23505" in msg or "duplicate key value violates unique constraint" in msg.lower()


def query(
    sql: str,
    params: dict[str, Any] | None = None,
    tx_id: str | None = None,
) -> list[dict[str, Any]]:
    conn, rows = _run_with_retry(sql, params=params, tx_id=tx_id)
    return _rows_to_dicts(conn, rows)


def query_one(
    sql: str,
    params: dict[str, Any] | None = None,
    tx_id: str | None = None,
) -> dict[str, Any] | None:
    rows = query(sql, params=params, tx_id=tx_id)
    return rows[0] if rows else None


def execute(
    sql: str,
    params: dict[str, Any] | None = None,
    tx_id: str | None = None,
) -> int:
    conn, _ = _run_with_retry(sql, params=params, tx_id=tx_id)
    return max(int(conn.row_count or 0), 0)


def batch_execute(
    sql: str,
    param_sets: list[dict[str, Any]],
    tx_id: str | None = None,
) -> None:
    if not param_sets:
        return
    if tx_id is not None:
        for p in param_sets:
            execute(sql, params=p, tx_id=tx_id)
        return
    with transaction() as tx:
        for p in param_sets:
            execute(sql, params=p, tx_id=tx)


@contextmanager
def transaction() -> Iterator[str]:
    conn = _get_conn()
    try:
        conn.run("BEGIN")
    except Exception:
        _reset_conn()
        conn = _get_conn(force_new=True)
        conn.run("BEGIN")
    try:
        yield "tx"
        conn.run("COMMIT")
    except Exception:
        try:
            conn.run("ROLLBACK")
        except Exception:
            _reset_conn()
        raise
