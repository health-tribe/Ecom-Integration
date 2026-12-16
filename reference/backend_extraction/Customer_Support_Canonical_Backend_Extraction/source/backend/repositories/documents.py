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

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def create_user_document(data: dict):
    allowed_columns = {
        "user_id",
        "title",
        "file_url",
        "file_type",
    }

    unexpected = set(data) - allowed_columns
    if unexpected:
        raise ValueError(
            f"Unexpected user_documents columns: {sorted(unexpected)}"
        )

    required = {
        "user_id",
        "title",
        "file_url",
        "file_type",
    }

    missing = required - set(data)
    if missing:
        raise ValueError(
            f"Missing required user_documents columns: {sorted(missing)}"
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
                INSERT INTO public.user_documents ({insert_columns})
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


def get_document_owner(document_id: str):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id
                FROM public.user_documents
                WHERE id = %s
                LIMIT 1
                """,
                (document_id,),
            )

            row = cur.fetchone()

            if row is None:
                return None

            return str(row[0])
    finally:
        conn.close()


def delete_user_document(document_id: str):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                DELETE FROM public.user_documents
                WHERE id = %s
                """,
                (document_id,),
            )

            deleted = cur.rowcount
            conn.commit()
            return deleted
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def list_documents_for_context(
    user_id: str,
    limit: int = 100,
):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT title, file_type, uploaded_at
                FROM public.user_documents
                WHERE user_id = %s
                ORDER BY uploaded_at DESC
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


def list_user_documents_by_ids(
    user_id: str,
    document_ids: list[str],
):
    if not document_ids:
        return []

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_documents
                WHERE user_id = %s
                  AND id = ANY(%s::uuid[])
                """,
                (user_id, document_ids),
            )

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def set_document_parsed(
    document_id: str,
    is_parsed: bool,
):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE public.user_documents
                SET is_parsed = %s
                WHERE id = %s
                """,
                (is_parsed, document_id),
            )

            updated = cur.rowcount
            conn.commit()
            return updated
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def set_all_user_documents_parsed(
    user_id: str,
    is_parsed: bool,
):
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE public.user_documents
                SET is_parsed = %s
                WHERE user_id = %s
                """,
                (is_parsed, user_id),
            )

            updated = cur.rowcount
            conn.commit()
            return updated
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def list_user_documents_for_reparse(user_id: str):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_documents
                WHERE user_id = %s
                """,
                (user_id,),
            )

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def list_shared_documents(document_ids: list[str]):
    if not document_ids:
        return []

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.user_documents
                WHERE id = ANY(%s::uuid[])
                ORDER BY uploaded_at DESC
                """,
                (document_ids,),
            )

            return [
                _serialize_value(dict(row))
                for row in cur.fetchall()
            ]
    finally:
        conn.close()


def has_document_file_reference(candidate_refs: list[str]) -> bool:
    """Return True if any user_documents row still references one of candidate_refs."""
    if not candidate_refs:
        return False

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1
                FROM public.user_documents
                WHERE file_url = ANY(%s)
                LIMIT 1
                """,
                (candidate_refs,),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()