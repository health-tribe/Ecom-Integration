"""Additive Phase 1C Extension migration (allowed_coin_type on commerce_products) for healthtribe_test."""
from __future__ import annotations

import sys
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[2]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from migrations.runners.apply_commerce_phase1a_migration import _assert_isolated_test_db  # noqa: E402
from migrations.runners.apply_commerce_phase1c_migration import migrate as migrate_phase1c  # noqa: E402
from repositories.profiles import _get_connection  # noqa: E402

SQL_PATH = (
    Path(__file__).resolve().parents[1]
    / "sql"
    / "20261204_01_commerce_product_coin_type.sql"
)


def migrate() -> dict[str, int]:
    _assert_isolated_test_db()
    migrate_phase1c()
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
    print(f"Commerce Phase 1C coin-type migration complete: {migrate()}")
