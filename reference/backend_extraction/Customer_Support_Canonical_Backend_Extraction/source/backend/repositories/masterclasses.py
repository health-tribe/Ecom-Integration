import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_published_masterclasses() -> list[dict]:
    """
    Fetch published masterclasses directly from PostgreSQL.

    Matches previous PostgREST behavior:
      - SELECT *
      - is_published = true
      - created_at descending
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.masterclasses
                WHERE is_published = TRUE
                ORDER BY created_at DESC
                """
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_masterclass_by_id(masterclass_id: str) -> dict | None:
    """Fetch one masterclass by id."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.masterclasses
                WHERE id = %s
                """,
                (masterclass_id,),
            )

            row = cursor.fetchone()
            return dict(row) if row else None
    finally:
        conn.close()


def get_modules_for_masterclass(masterclass_id: str) -> list[dict]:
    """Fetch all modules for one masterclass."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.modules
                WHERE masterclass_id = %s
                """,
                (masterclass_id,),
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_module_by_id(module_id: str) -> dict | None:
    """Fetch one masterclass module by id."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.modules
                WHERE id = %s
                """,
                (module_id,),
            )

            row = cursor.fetchone()
            return dict(row) if row else None
    finally:
        conn.close()


def user_has_masterclass_access(user_id: str, masterclass_id: str) -> bool:
    """Check whether a user has access to a masterclass."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor() as cursor:
            cursor.execute(
                """
                SELECT 1
                FROM public.user_masterclass_access
                WHERE user_id = %s
                  AND masterclass_id = %s
                LIMIT 1
                """,
                (user_id, masterclass_id),
            )

            return cursor.fetchone() is not None
    finally:
        conn.close()


def get_user_masterclass_access(user_id: str) -> list[dict]:
    """
    Fetch masterclass access rows for a user.

    Matches previous PostgREST shape:
      select("*, masterclasses(id, title, description, thumbnail_url)")
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    uma.*,
                    CASE
                        WHEN m.id IS NULL THEN NULL
                        ELSE jsonb_build_object(
                            'id', m.id,
                            'title', m.title,
                            'description', m.description,
                            'thumbnail_url', m.thumbnail_url
                        )
                    END AS masterclasses
                FROM public.user_masterclass_access AS uma
                LEFT JOIN public.masterclasses AS m
                    ON m.id = uma.masterclass_id
                WHERE uma.user_id = %s
                """,
                (user_id,),
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_user_progress_for_masterclass(
    user_id: str,
    masterclass_id: str,
) -> list[dict]:
    """Fetch all progress rows for a user/masterclass pair."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT *
                FROM public.user_progress
                WHERE user_id = %s
                  AND masterclass_id = %s
                """,
                (user_id, masterclass_id),
            )

            return [dict(row) for row in cursor.fetchall()]
    finally:
        conn.close()


def get_user_certificates(user_id: str) -> list[dict]:
    """
    Fetch certificates for a user.

    Matches previous PostgREST shape:
      select("*, masterclasses(title, thumbnail_url)")
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    c.*,
                    CASE
                        WHEN m.id IS NULL THEN NULL
                        ELSE jsonb_build_object(
                            'title', m.title,
                            'thumbnail_url', m.thumbnail_url
                        )
                    END AS masterclasses
                FROM public.certificates AS c
                LEFT JOIN public.masterclasses AS m
                    ON m.id = c.masterclass_id
                WHERE c.user_id = %s
                ORDER BY c.issued_at ASC
                """,
                (user_id,),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            # Match Supabase/PostgREST timestamp serialization:
            # trim insignificant trailing zeros from fractional seconds.
            for row in rows:
                issued_at = row.get("issued_at")
                if issued_at is not None:
                    value = issued_at.isoformat()

                    if "." in value:
                        date_part, rest = value.split(".", 1)

                        if "+" in rest:
                            fraction, timezone = rest.split("+", 1)
                            fraction = fraction.rstrip("0")
                            value = (
                                f"{date_part}.{fraction}+{timezone}"
                                if fraction
                                else f"{date_part}+{timezone}"
                            )
                        elif rest.endswith("Z"):
                            fraction = rest[:-1].rstrip("0")
                            value = (
                                f"{date_part}.{fraction}Z"
                                if fraction
                                else f"{date_part}Z"
                            )

                    row["issued_at"] = value

            return rows
    finally:
        conn.close()


def get_masterclass_progress_counts(
    user_id: str,
    masterclass_id: str,
) -> dict:
    """Return total module count and completed progress row count."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    (
                        SELECT COUNT(*)
                        FROM public.modules
                        WHERE masterclass_id = %s
                    ) AS total,
                    (
                        SELECT COUNT(*)
                        FROM public.user_progress
                        WHERE user_id = %s
                          AND masterclass_id = %s
                    ) AS completed
                """,
                (masterclass_id, user_id, masterclass_id),
            )

            row = cursor.fetchone()

            return {
                "total": int(row["total"] or 0),
                "completed": int(row["completed"] or 0),
            }
    finally:
        conn.close()


def get_user_progress_entry(
    user_id: str,
    masterclass_id: str,
    module_id: str,
) -> dict | None:
    """Fetch the existing progress id for the exact user/masterclass/module."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT id::text AS id
                FROM public.user_progress
                WHERE user_id = %s
                  AND masterclass_id = %s
                  AND module_id = %s
                LIMIT 1
                """,
                (user_id, masterclass_id, module_id),
            )

            row = cursor.fetchone()
            return dict(row) if row else None
    finally:
        conn.close()



def create_user_progress(
    user_id: str,
    masterclass_id: str,
    module_id: str,
) -> dict:
    """
    Insert one progress record.

    PostgreSQL supplies:
      - id via gen_random_uuid()
      - completed_at via now()
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                INSERT INTO public.user_progress (
                    user_id,
                    masterclass_id,
                    module_id
                )
                VALUES (%s, %s, %s)
                RETURNING *
                """,
                (user_id, masterclass_id, module_id),
            )

            row = cursor.fetchone()
            conn.commit()

            if not row:
                raise RuntimeError("Failed to create user progress")

            return dict(row)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def delete_user_progress_for_module(
    user_id: str,
    module_id: str,
) -> int:
    """Delete matching progress rows and return the number deleted."""
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor() as cursor:
            cursor.execute(
                """
                DELETE FROM public.user_progress
                WHERE user_id = %s
                  AND module_id = %s
                """,
                (user_id, module_id),
            )

            deleted = cursor.rowcount
            conn.commit()
            return deleted
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
