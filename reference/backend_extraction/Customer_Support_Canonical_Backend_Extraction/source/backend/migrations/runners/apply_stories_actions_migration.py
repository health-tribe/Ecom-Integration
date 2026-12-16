import os
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

load_dotenv()

DIRECT_URL = os.environ.get("DIRECT_URL") or os.environ.get("DATABASE_URL") or os.environ.get("SUPABASE_DB_URL") or ""
SQL_PATH = Path(__file__).resolve().parents[1] / "sql" / "stories_actions_migration.sql"
if not SQL_PATH.exists():
    SQL_PATH = Path(__file__).resolve().parent / "stories_actions_migration.sql"


def migrate():
    if not DIRECT_URL:
        print("Stories actions migration skipped: DIRECT_URL and DATABASE_URL are missing.")
        return

    if not SQL_PATH.exists():
        print("Stories actions migration skipped: stories_actions_migration.sql not found.")
        return

    try:
        conn = psycopg2.connect(DIRECT_URL)
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute(SQL_PATH.read_text(encoding="utf-8"))
        cur.close()
        conn.close()
        print("Stories actions migration successfully applied.")
    except Exception as e:
        print(f"Error applying stories actions migration: {e}")


if __name__ == "__main__":
    migrate()
