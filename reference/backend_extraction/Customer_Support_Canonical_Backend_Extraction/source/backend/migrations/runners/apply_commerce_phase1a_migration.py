"""Additive Phase 1A Commerce (Category & Brand) migration runner for healthtribe_test."""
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

SQL_PATH = (
    Path(__file__).resolve().parents[1]
    / "sql"
    / "20261203_01_commerce_categories_brands.sql"
)


def _assert_isolated_test_db() -> None:
    load_backend_env()
    url = (os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL") or "").strip()
    parsed = urllib.parse.urlparse(url)
    host = (parsed.hostname or "").lower()
    db_name = parsed.path.lstrip("/")
    if (os.environ.get("APP_ENV") or "").lower() in {"prod", "production", "staging"} or host not in {
        "localhost",
        "127.0.0.1",
        "::1",
    }:
        raise RuntimeError(f"Refusing Commerce Phase 1A migration on non-local target: {host!r}")
    if db_name != "healthtribe_test":
        raise RuntimeError(
            f"Refusing Commerce Phase 1A migration on '{db_name}'; expected 'healthtribe_test'."
        )


def migrate() -> dict[str, int]:
    _assert_isolated_test_db()
    sql_text = SQL_PATH.read_text(encoding="utf-8")
    conn = _get_connection()
    try:
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute(sql_text)
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return {"ddl_applied": 1}


if __name__ == "__main__":
    print(f"Commerce Phase 1A migration complete: {migrate()}")
