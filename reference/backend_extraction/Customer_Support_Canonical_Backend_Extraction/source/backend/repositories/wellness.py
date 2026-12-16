import os
from datetime import date, datetime
from decimal import Decimal
from typing import Any, Dict, List, Optional
from uuid import UUID

import psycopg2
from psycopg2.extras import Json, RealDictCursor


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
    if isinstance(value, UUID):
        return str(value)
    if isinstance(value, Decimal):
        return str(value)
    if isinstance(value, dict):
        return {key: _serialize_value(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_serialize_value(item) for item in value]
    return value


def _serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    return {key: _serialize_value(value) for key, value in row.items()}


def list_wellness_submissions(event_slug: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT
                    id,
                    event_slug,
                    name,
                    email,
                    mobile,
                    age,
                    stage,
                    vitals,
                    extracted,
                    analysis,
                    image_paths,
                    created_at
                FROM public.wellness_submissions
                WHERE event_slug = %s
                ORDER BY created_at DESC
                """,
                (event_slug,),
            )
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def insert_wellness_submission(payload: Dict[str, Any]) -> Optional[str]:
    """Insert a wellness submission with native text[] and JSONB bindings."""
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                INSERT INTO public.wellness_submissions (
                    event_slug, name, email, mobile, age, stage,
                    vitals, extracted, analysis, image_paths, user_agent, ip_address
                )
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s::text[], %s, %s)
                RETURNING id
                """,
                (
                    payload.get("event_slug"),
                    payload.get("name"),
                    payload.get("email"),
                    payload.get("mobile"),
                    payload.get("age"),
                    payload.get("stage"),
                    Json(payload.get("vitals") or {}),
                    Json(payload.get("extracted") or {}),
                    Json(payload.get("analysis") or {}),
                    list(payload.get("image_paths") or []),
                    payload.get("user_agent"),
                    payload.get("ip_address"),
                ),
            )
            row = cur.fetchone()
            return str(row[0]) if row else None
