"""Install the Silver Club membership table in the configured backend database."""

from pathlib import Path

from repositories.profiles import _get_connection


SQL_PATH = Path(__file__).resolve().parents[1] / "sql" / "20261210_silver_club_membership.sql"


def migrate() -> None:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(SQL_PATH.read_text(encoding="utf-8"))
    finally:
        conn.close()


if __name__ == "__main__":
    migrate()
