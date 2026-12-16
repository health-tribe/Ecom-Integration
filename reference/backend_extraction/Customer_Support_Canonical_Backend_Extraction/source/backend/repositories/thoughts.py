from __future__ import annotations

import os
from datetime import date, datetime
from decimal import Decimal
from typing import Any, Dict, List, Optional
from uuid import UUID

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
    if isinstance(value, Decimal):
        return str(value)
    if isinstance(value, UUID):
        return str(value)
    if isinstance(value, dict):
        return {key: _serialize_value(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_serialize_value(item) for item in value]
    return value


def _serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    return {key: _serialize_value(value) for key, value in row.items()}


def _flutter_thought(row: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": row["thought_external_id"],
        "l0_id": row["category_id"],
        "l1_id": row["signal_id"],
        "title": row["thought_title"],
        "ground": row["ground"],
        "reframe": row["reframe"],
        "release": row["release"],
        "take_action": row.get("take_action"),
        "external_id": row["thought_external_id"],
        "asset_code": row.get("asset_code"),
        "is_active": row.get("is_active", True),
        "created_at": _serialize_value(row.get("created_at")),
        "updated_at": _serialize_value(row.get("updated_at")),
    }


def list_categories() -> List[Dict[str, Any]]:
    query = """
        SELECT
            category_id,
            slug,
            category_name,
            sort_order,
            is_active
        FROM public.thought_categories
        WHERE is_active = TRUE
        ORDER BY sort_order ASC, category_name ASC
    """

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query)
            rows = cur.fetchall()

    return [
        {
            "id": row["category_id"],
            "slug": row.get("slug"),
            "name": row.get("category_name"),
            "sort_order": row.get("sort_order", 0),
            "is_active": row.get("is_active", True),
        }
        for row in rows
    ]


def list_signals(l0_id: Optional[str] = None) -> List[Dict[str, Any]]:
    query = """
        SELECT
            signal_id,
            category_id,
            slug,
            signal_name,
            sort_order,
            image_url,
            image_format,
            theme_color,
            is_active
        FROM public.thought_signals
        WHERE is_active = TRUE
    """
    params: List[Any] = []

    if l0_id:
        query += " AND category_id = %s"
        params.append(l0_id.strip().upper())

    query += " ORDER BY sort_order ASC, signal_name ASC"

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = cur.fetchall()

    return [
        {
            "id": row["signal_id"],
            "l0_id": row["category_id"],
            "slug": row.get("slug"),
            "name": row.get("signal_name"),
            "sort_order": row.get("sort_order", 0),
            "image_url": row.get("image_url"),
            "image_format": row.get("image_format"),
            "theme_color": row.get("theme_color"),
            "is_active": row.get("is_active", True),
        }
        for row in rows
    ]


def list_assets() -> List[Dict[str, Any]]:
    query = """
        SELECT *
        FROM public.thought_assets
        ORDER BY asset_code ASC
    """

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query)
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def get_asset(asset_code: str) -> Optional[Dict[str, Any]]:
    query = """
        SELECT *
        FROM public.thought_assets
        WHERE asset_code = %s
        LIMIT 1
    """

    code = asset_code.strip().upper()

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, (code,))
            row = cur.fetchone()

    if not row:
        return None

    return {
        "code": row["asset_code"],
        "format": row["asset_format"],
        "url": row["asset_url"],
        "description": row.get("description"),
    }


def list_thoughts(
    l0_id: Optional[str] = None,
    l1_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    query = """
        SELECT t.*
        FROM public.thoughts t
        WHERE t.is_active = TRUE
          AND EXISTS (
              SELECT 1
              FROM public.thought_assets a
              WHERE a.asset_code = t.asset_code
          )
    """
    params: List[Any] = []

    if l0_id:
        query += " AND t.category_id = %s"
        params.append(l0_id.strip().upper())

    if l1_id:
        query += " AND t.signal_id = %s"
        params.append(l1_id.strip().upper())

    query += " ORDER BY t.created_at DESC"

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = cur.fetchall()

    return [_flutter_thought(dict(row)) for row in rows]


def get_thought(thought_id: str) -> Optional[Dict[str, Any]]:
    query = """
        SELECT t.*
        FROM public.thoughts t
        WHERE t.thought_external_id = %s
          AND t.is_active = TRUE
        LIMIT 1
    """

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, (thought_id,))
            row = cur.fetchone()

            if not row:
                return None

            cur.execute(
                """
                SELECT 1
                FROM public.thought_assets
                WHERE asset_code = %s
                LIMIT 1
                """,
                (row.get("asset_code"),),
            )
            asset_exists = cur.fetchone() is not None

    if not asset_exists:
        return {
            "__missing_asset__": True,
            "__thought__": _flutter_thought(dict(row)),
        }

    return _flutter_thought(dict(row))
