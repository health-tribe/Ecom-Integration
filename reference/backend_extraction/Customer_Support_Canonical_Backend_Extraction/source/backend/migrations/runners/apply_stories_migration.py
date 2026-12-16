import os
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

load_dotenv()

DIRECT_URL = os.environ.get("DIRECT_URL", "")
SQL_PATH = Path(__file__).resolve().parents[1] / "sql" / "stories_migration.sql"
if not SQL_PATH.exists():
    SQL_PATH = Path(__file__).resolve().parent / "stories_migration.sql"


def migrate():
    if not DIRECT_URL:
        print("Stories migration skipped: DIRECT_URL is missing.")
        return

    if not SQL_PATH.exists():
        print("Stories migration skipped: stories_migration.sql not found.")
        return

    conn = psycopg2.connect(DIRECT_URL)
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute(SQL_PATH.read_text(encoding="utf-8"))
    cur.close()
    conn.close()
    print("Stories migration successfully applied.")


if __name__ == "__main__":
    migrate()
