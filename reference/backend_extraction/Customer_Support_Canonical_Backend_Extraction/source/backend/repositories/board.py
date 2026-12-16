import os
import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Any, Dict, List, Optional

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is required")
    return database_url


def _serialize_value(value: Any) -> Any:
    if isinstance(value, datetime):
        if value.microsecond == 0:
            return value.isoformat(timespec="seconds")

        rendered = value.isoformat(timespec="microseconds")

        if value.utcoffset() is not None:
            core = rendered[:-6]
            timezone_suffix = rendered[-6:]
            return core.rstrip("0") + timezone_suffix

        return rendered.rstrip("0")

    if isinstance(value, date):
        return value.isoformat()

    if isinstance(value, uuid.UUID):
        return str(value)

    if isinstance(value, Decimal):
        return str(value)

    if isinstance(value, dict):
        return {k: _serialize_value(v) for k, v in value.items()}

    if isinstance(value, list):
        return [_serialize_value(v) for v in value]

    return value


def _serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    return {key: _serialize_value(value) for key, value in row.items()}


def get_board_profile(user_id: str) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.board_profiles
                WHERE user_id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()

    return _serialize_row(dict(row)) if row else None


def get_board_config(user_id: str) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.board_configs
                WHERE user_id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()

    return _serialize_row(dict(row)) if row else None


def list_board_posts(user_id: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.board_posts
                WHERE user_id = %s
                ORDER BY display_order ASC, created_at DESC
                """,
                (user_id,),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def list_public_board_posts(user_id: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT
                    id,
                    title,
                    caption,
                    image_url,
                    display_order,
                    likes_count,
                    comments_count,
                    created_at
                FROM public.board_posts
                WHERE user_id = %s
                ORDER BY display_order ASC, created_at DESC
                """,
                (user_id,),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]
