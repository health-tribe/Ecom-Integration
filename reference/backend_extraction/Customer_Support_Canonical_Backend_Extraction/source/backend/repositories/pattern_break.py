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


def list_npcs() -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT *
                FROM public.pb_npc_types
                ORDER BY name ASC
            """)
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def get_npc(npc_id: str) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT *
                FROM public.pb_npc_types
                WHERE id = %s
                LIMIT 1
            """, (npc_id,))
            row = cur.fetchone()

    return _serialize_row(dict(row)) if row else None


def list_scenarios(category: Optional[str] = None) -> List[Dict[str, Any]]:
    query = """
        SELECT
            s.*,
            n.id AS npc_join_id,
            n.name AS npc_join_name,
            n.trait AS npc_join_trait,
            n.color AS npc_join_color
        FROM public.pb_scenarios s
        LEFT JOIN public.pb_npc_types n
          ON n.id = s.npc_id
    """
    params: List[Any] = []

    if category:
        query += " WHERE s.category = %s"
        params.append(category)

    query += " ORDER BY s.created_at DESC"

    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(query, params)
            rows = cur.fetchall()

    result = []

    for raw in rows:
        row = dict(raw)

        npc = None
        if row.get("npc_join_id") is not None:
            npc = {
                "id": str(row["npc_join_id"]),
                "name": row.get("npc_join_name"),
                "trait": row.get("npc_join_trait"),
                "color": row.get("npc_join_color"),
            }

        for key in (
            "npc_join_id",
            "npc_join_name",
            "npc_join_trait",
            "npc_join_color",
        ):
            row.pop(key, None)

        row["pb_npc_types"] = npc
        result.append(_serialize_row(row))

    return result


def get_scenario(scenario_id: str) -> Optional[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT
                    s.*,
                    n.id AS npc_join_id,
                    n.name AS npc_join_name,
                    n.trait AS npc_join_trait,
                    n.color AS npc_join_color
                FROM public.pb_scenarios s
                LEFT JOIN public.pb_npc_types n
                  ON n.id = s.npc_id
                WHERE s.id = %s
                LIMIT 1
            """, (scenario_id,))
            raw = cur.fetchone()

    if not raw:
        return None

    row = dict(raw)

    npc = None
    if row.get("npc_join_id") is not None:
        npc = {
            "id": str(row["npc_join_id"]),
            "name": row.get("npc_join_name"),
            "trait": row.get("npc_join_trait"),
            "color": row.get("npc_join_color"),
        }

    for key in (
        "npc_join_id",
        "npc_join_name",
        "npc_join_trait",
        "npc_join_color",
    ):
        row.pop(key, None)

    row["pb_npc_types"] = npc

    return _serialize_row(row)

def list_grid_plots(user_id: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT *
                FROM public.pb_grid_plots
                WHERE user_id = %s
                ORDER BY plot_id ASC
            """, (user_id,))
            rows = cur.fetchall()

    return [_serialize_row(dict(row)) for row in rows]


def list_dialogs(user_id: str) -> List[Dict[str, Any]]:
    with psycopg2.connect(_get_database_url()) as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT
                    d.*,
                    n.id AS npc_join_id,
                    n.name AS npc_join_name,
                    n.trait AS npc_join_trait,
                    n.color AS npc_join_color
                FROM public.pb_dialogs d
                LEFT JOIN public.pb_npc_types n
                  ON n.id = d.npc_id
                WHERE d.user_id = %s
                  AND d.resolved = FALSE
                ORDER BY d.created_at DESC
            """, (user_id,))
            rows = cur.fetchall()

    result = []

    for raw in rows:
        row = dict(raw)

        npc = None
        if row.get("npc_join_id") is not None:
            npc = {
                "id": str(row["npc_join_id"]),
                "name": row.get("npc_join_name"),
                "trait": row.get("npc_join_trait"),
                "color": row.get("npc_join_color"),
            }

        for key in (
            "npc_join_id",
            "npc_join_name",
            "npc_join_trait",
            "npc_join_color",
        ):
            row.pop(key, None)

        row["pb_npc_types"] = npc
        result.append(_serialize_row(row))

    return result

