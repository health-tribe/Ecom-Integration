import os
from datetime import date, datetime, time
from decimal import Decimal
from uuid import UUID

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_connection():
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL environment variable is required")
    return psycopg2.connect(database_url)


def _serialize_value(value):
    if isinstance(value, datetime):
        if value.microsecond == 0:
            return value.isoformat(timespec="seconds")

        rendered = value.isoformat(timespec="microseconds")

        if value.utcoffset() is not None:
            core = rendered[:-6]
            timezone_suffix = rendered[-6:]
            return core.rstrip("0") + timezone_suffix

        return rendered.rstrip("0")

    if isinstance(value, time):
        return value.isoformat()

    if isinstance(value, date):
        return value.isoformat()

    if isinstance(value, UUID):
        return str(value)

    if isinstance(value, Decimal):
        return str(value)

    if isinstance(value, dict):
        return {key: _serialize_value(item) for key, item in value.items()}

    if isinstance(value, list):
        return [_serialize_value(item) for item in value]

    return value


def create_user_activity(
    user_id: str,
    activity_type: str,
    page_path: str | None = None,
    masterclass_id: str | None = None,
    module_id: str | None = None,
):
    """Insert one user activity event into RDS."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                INSERT INTO public.user_activity_log
                    (user_id, masterclass_id, module_id, activity_type, page_path)
                VALUES (%s, %s, %s, %s, %s)
                RETURNING *
                """,
                (
                    user_id,
                    masterclass_id,
                    module_id,
                    activity_type,
                    page_path,
                ),
            )
            row = cur.fetchone()
            conn.commit()
            return _serialize_value(dict(row)) if row else None
    finally:
        conn.close()


def list_user_activity(user_id: str, limit: int):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_activity_log
                WHERE user_id = %s
                ORDER BY created_at DESC
                LIMIT %s
                """,
                (user_id, limit),
            )
            rows = cur.fetchall()
            return [_serialize_value(dict(row)) for row in rows]
    finally:
        conn.close()


def list_user_documents(user_id: str):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_documents
                WHERE user_id = %s
                ORDER BY uploaded_at DESC
                """,
                (user_id,),
            )
            rows = cur.fetchall()
            return [_serialize_value(dict(row)) for row in rows]
    finally:
        conn.close()


def get_user_reminder_preferences(user_id: str):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.reminder_preferences
                WHERE user_id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()

            if row is None:
                return None

            return _serialize_value(dict(row))
    finally:
        conn.close()


def list_user_vitals(user_id: str, metric_type: str | None, limit: int):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            if metric_type:
                cur.execute(
                    """
                    SELECT *
                    FROM public.user_vitals
                    WHERE user_id = %s
                      AND metric_type = %s
                    ORDER BY recorded_at DESC
                    LIMIT %s
                    """,
                    (user_id, metric_type, limit),
                )
            else:
                cur.execute(
                    """
                    SELECT *
                    FROM public.user_vitals
                    WHERE user_id = %s
                    ORDER BY recorded_at DESC
                    LIMIT %s
                    """,
                    (user_id, limit),
                )

            rows = cur.fetchall()
            return [_serialize_value(dict(row)) for row in rows]
    finally:
        conn.close()

def upsert_user_reminder_preferences(user_id: str, data: dict):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            payload = {"user_id": user_id, **data}

            columns = list(payload.keys())
            values = [payload[column] for column in columns]

            insert_columns = ", ".join(columns)
            placeholders = ", ".join(["%s"] * len(columns))

            update_columns = [
                column for column in columns
                if column != "user_id"
            ]

            if update_columns:
                update_clause = ", ".join(
                    f"{column} = EXCLUDED.{column}"
                    for column in update_columns
                )

                sql = f"""
                    INSERT INTO public.reminder_preferences ({insert_columns})
                    VALUES ({placeholders})
                    ON CONFLICT (user_id)
                    DO UPDATE SET {update_clause}
                    RETURNING *
                """
            else:
                sql = f"""
                    INSERT INTO public.reminder_preferences ({insert_columns})
                    VALUES ({placeholders})
                    ON CONFLICT (user_id)
                    DO UPDATE SET user_id = EXCLUDED.user_id
                    RETURNING *
                """

            cur.execute(sql, values)
            row = cur.fetchone()
            conn.commit()

            if row is None:
                return None

            return _serialize_value(dict(row))
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
