import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")
    return database_url


def _serialize_timestamp(value):
    if value is None:
        return None

    text = value.isoformat()

    if "." in text:
        date_part, rest = text.split(".", 1)

        if "+" in rest:
            fraction, timezone = rest.split("+", 1)
            fraction = fraction.rstrip("0")
            return (
                f"{date_part}.{fraction}+{timezone}"
                if fraction
                else f"{date_part}+{timezone}"
            )

        if rest.endswith("Z"):
            fraction = rest[:-1].rstrip("0")
            return (
                f"{date_part}.{fraction}Z"
                if fraction
                else f"{date_part}Z"
            )

    return text


def get_sessions(
    filter_tag: str | None = None,
    query: str | None = None,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            where = []
            params = []

            if filter_tag:
                where.append("filter_tag = %s")
                params.append(filter_tag)

            if query:
                where.append("title ILIKE %s")
                params.append(f"%{query}%")

            where_sql = f"WHERE {' AND '.join(where)}" if where else ""

            cursor.execute(
                f"""
                SELECT
                    id,
                    title,
                    description,
                    audio_url,
                    video_url,
                    video_mute,
                    image_url,
                    duration_seconds,
                    author,
                    rating,
                    rating_count,
                    filter_tag,
                    level_type,
                    created_at
                FROM public.mm_sessions
                {where_sql}
                ORDER BY created_at DESC
                """,
                tuple(params),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            for row in rows:
                row["id"] = str(row["id"])
                row["created_at"] = _serialize_timestamp(row.get("created_at"))

            return rows
    finally:
        conn.close()


def get_session_by_id(session_id: str) -> dict | None:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id,
                    title,
                    description,
                    audio_url,
                    video_url,
                    video_mute,
                    image_url,
                    duration_seconds,
                    author,
                    rating,
                    rating_count,
                    filter_tag,
                    level_type,
                    created_at
                FROM public.mm_sessions
                WHERE id = %s
                """,
                (session_id,),
            )

            row = cursor.fetchone()
            if row is None:
                return None

            result = dict(row)
            result["id"] = str(result["id"])
            result["created_at"] = _serialize_timestamp(result.get("created_at"))
            return result
    finally:
        conn.close()


def get_user_history(user_id: str) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id,
                    user_id,
                    session_id,
                    progress_seconds,
                    completed,
                    last_played_at
                FROM public.mm_user_history
                WHERE user_id = %s
                ORDER BY last_played_at DESC
                """,
                (user_id,),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            for row in rows:
                row["id"] = str(row["id"])
                row["user_id"] = str(row["user_id"])
                row["session_id"] = str(row["session_id"])
                row["last_played_at"] = _serialize_timestamp(
                    row.get("last_played_at")
                )

            return rows
    finally:
        conn.close()


def get_player_themes() -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id,
                    theme_name,
                    bg_color,
                    accent_color,
                    is_dark_mode,
                    created_at
                FROM public.mm_player_themes
                ORDER BY created_at DESC
                """
            )

            rows = [dict(row) for row in cursor.fetchall()]

            for row in rows:
                row["id"] = str(row["id"])
                row["created_at"] = _serialize_timestamp(row.get("created_at"))

            return rows
    finally:
        conn.close()
