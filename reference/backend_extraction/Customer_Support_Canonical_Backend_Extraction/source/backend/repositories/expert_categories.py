import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_expert_categories() -> list[dict]:
    """
    Fetch expert categories directly from PostgreSQL.

    Contract intentionally matches the previous Supabase PostgREST query:
      - id
      - name
      - icon
      - ordered by name ascending
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id::text AS id,
                    name,
                    icon
                FROM public.expert_categories
                ORDER BY name ASC
                """
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()
