import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_platform_settings_rows() -> list[dict]:
    """
    Fetch platform settings directly from PostgreSQL.

    Matches previous PostgREST behavior:
      - SELECT key, value
      - return rows for route-level dict construction
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT key, value
                FROM public.platform_settings
                """
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()
