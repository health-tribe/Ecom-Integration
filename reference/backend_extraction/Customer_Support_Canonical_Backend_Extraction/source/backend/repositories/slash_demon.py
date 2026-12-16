import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")
    return database_url


def _serialize_postgrest_timestamp(value):
    if value is None:
        return None

    text = value.isoformat()

    # Match PostgREST formatting by removing insignificant trailing zeros
    # from fractional seconds.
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


def get_pathways(
    l0_id: str | None = None,
    l1_id: str | None = None,
) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            where = []
            params = []

            if l0_id:
                where.append("l0_id = %s")
                params.append(l0_id)

            if l1_id:
                where.append("l1_id = %s")
                params.append(l1_id)

            where_sql = f"WHERE {' AND '.join(where)}" if where else ""

            cursor.execute(
                f"""
                SELECT
                    id,
                    l0_id,
                    l0_label,
                    l1_id,
                    l1_label,
                    thought_id,
                    text,
                    ground,
                    reframe,
                    release,
                    created_at,
                    updated_at
                FROM public.sd_pathways
                {where_sql}
                ORDER BY l0_id, l1_id, thought_id
                """,
                tuple(params),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            for row in rows:
                row["id"] = str(row["id"])

                row["created_at"] = _serialize_postgrest_timestamp(
                    row.get("created_at")
                )
                row["updated_at"] = _serialize_postgrest_timestamp(
                    row.get("updated_at")
                )

            return rows
    finally:
        conn.close()
