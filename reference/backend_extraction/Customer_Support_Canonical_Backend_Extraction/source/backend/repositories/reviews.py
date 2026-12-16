import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_approved_reviews(limit: int) -> list[dict]:
    """
    Fetch approved reviews directly from PostgreSQL.

    Contract matches the previous Supabase PostgREST query:
      - all columns
      - is_approved = true
      - newest first
      - caller-supplied limit
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.reviews
                WHERE is_approved = TRUE
                ORDER BY created_at DESC
                LIMIT %s
                """,
                (limit,),
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()
