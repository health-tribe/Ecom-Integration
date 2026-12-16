"""Additive Phase 1 Discovery migration runner (transactional DDL + autocommit CONCURRENTLY indexes)."""
from __future__ import annotations

import os
import sys
import urllib.parse
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[2]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from core.config import load_backend_env  # noqa: E402
from repositories.profiles import _get_connection  # noqa: E402

SQL_DIR = Path(__file__).resolve().parents[1] / "sql"
DDL_PATHS = (
    SQL_DIR / "20261127_01_discovery_filtering.sql",
    SQL_DIR / "20261127_03_challenges_created_by_nullable.sql",
)
CONCURRENT_INDEX_PATH = SQL_DIR / "20261127_02_discovery_existing_indexes.sql"


def _assert_local_db() -> None:
    load_backend_env()
    url = (os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL") or "").strip()
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    if (os.environ.get("APP_ENV") or "").lower() in {"prod", "production", "staging"} or host not in {
        "localhost",
        "127.0.0.1",
        "::1",
    }:
        raise RuntimeError(f"Refusing Discovery migration on non-local target: {host!r}")


def migrate() -> dict[str, int]:
    _assert_local_db()

    conn = _get_connection()
    try:
        conn.autocommit = False
        with conn.cursor() as cur:
            for ddl_path in DDL_PATHS:
                cur.execute(ddl_path.read_text(encoding="utf-8"))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

    sql_lines = [
        line for line in CONCURRENT_INDEX_PATH.read_text(encoding="utf-8").splitlines()
        if not line.lstrip().startswith("--")
    ]
    statements = [s.strip() for s in "\n".join(sql_lines).split(";") if s.strip()]

    # CREATE INDEX CONCURRENTLY cannot execute inside a transaction or multi-statement batch.
    conn_idx = _get_connection()
    try:
        conn_idx.autocommit = True
        with conn_idx.cursor() as cur:
            for stmt in statements:
                cur.execute(stmt)
    finally:
        conn_idx.close()

    return {"ddl_applied": 1, "concurrent_indexes": len(statements)}


if __name__ == "__main__":
    print(f"Discovery Phase 1 migration complete: {migrate()}")
