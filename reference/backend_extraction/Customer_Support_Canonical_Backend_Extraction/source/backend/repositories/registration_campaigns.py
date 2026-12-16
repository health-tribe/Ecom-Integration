import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_active_registration_campaigns() -> list[dict]:
    """
    Fetch active registration campaigns directly from PostgreSQL.

    Matches previous PostgREST behavior:
      - SELECT *
      - is_active = true
      - created_at descending
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.registration_campaigns
                WHERE is_active = TRUE
                ORDER BY created_at DESC
                """
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_registration_campaign_by_slug(slug: str) -> dict | None:
    """
    Fetch one registration campaign by slug.

    The route remains responsible for preserving the existing 404 contract.
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.registration_campaigns
                WHERE slug = %s
                """,
                (slug,),
            )

            row = cursor.fetchone()
            return dict(row) if row else None
    finally:
        conn.close()
