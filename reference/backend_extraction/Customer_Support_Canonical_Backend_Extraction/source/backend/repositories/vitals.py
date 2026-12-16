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


def list_user_vitals(
    user_id: str,
    metric_type: str | None = None,
    limit: int = 30,
):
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

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def create_user_vital(data: dict):
    allowed_columns = {
        "user_id",
        "metric_type",
        "value",
        "unit",
        "source",
        "recorded_at",
    }

    unexpected = set(data) - allowed_columns
    if unexpected:
        raise ValueError(
            f"Unexpected user_vitals columns: {sorted(unexpected)}"
        )

    required = {
        "user_id",
        "metric_type",
        "value",
        "unit",
        "source",
    }

    missing = required - set(data)
    if missing:
        raise ValueError(
            f"Missing required user_vitals columns: {sorted(missing)}"
        )

    columns = list(data.keys())
    values = [data[column] for column in columns]

    insert_columns = ", ".join(columns)
    placeholders = ", ".join(["%s"] * len(columns))

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                INSERT INTO public.user_vitals ({insert_columns})
                VALUES ({placeholders})
                RETURNING *
                """,
                values,
            )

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


def get_vital_owner(vital_id: str):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id
                FROM public.user_vitals
                WHERE id = %s
                LIMIT 1
                """,
                (vital_id,),
            )

            row = cur.fetchone()

            if row is None:
                return None

            return str(row[0])
    finally:
        conn.close()


def delete_user_vital(vital_id: str):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                DELETE FROM public.user_vitals
                WHERE id = %s
                """,
                (vital_id,),
            )

            deleted = cur.rowcount
            conn.commit()
            return deleted
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def list_vitals_for_context(
    user_id: str,
    cutoff: str | None = None,
    limit: int = 500,
):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            if cutoff:
                cur.execute(
                    """
                    SELECT metric_type, value, unit, recorded_at
                    FROM public.user_vitals
                    WHERE user_id = %s
                      AND recorded_at >= %s
                    ORDER BY recorded_at DESC
                    LIMIT %s
                    """,
                    (user_id, cutoff, limit),
                )
            else:
                cur.execute(
                    """
                    SELECT metric_type, value, unit, recorded_at
                    FROM public.user_vitals
                    WHERE user_id = %s
                    ORDER BY recorded_at DESC
                    LIMIT %s
                    """,
                    (user_id, limit),
                )

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def list_shared_user_vitals(
    user_id: str,
    metric_types: list[str],
    limit: int = 100,
):
    if not metric_types:
        return []

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_vitals
                WHERE user_id = %s
                  AND metric_type = ANY(%s)
                ORDER BY recorded_at DESC
                LIMIT %s
                """,
                (user_id, metric_types, limit),
            )

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def delete_lab_report_vitals(user_id: str):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                DELETE FROM public.user_vitals
                WHERE user_id = %s
                  AND source = %s
                """,
                (user_id, "lab_report"),
            )

            deleted = cur.rowcount
            conn.commit()
            return deleted
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()