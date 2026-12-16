import os

import psycopg2
from psycopg2.extras import RealDictCursor


def _get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")

    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL is not configured")

    return database_url


def get_browse_workouts(
    workout_type: str | None = None,
    intensity_level: str | None = None,
) -> list[dict]:
    """
    Fetch browse workout rows.

    Matches previous PostgREST behavior:
      - selected columns only
      - optional workout_type filter
      - optional intensity_level filter
      - created_at descending
    """
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            where = []
            params = []

            if workout_type:
                where.append("workout_type = %s")
                params.append(workout_type)

            if intensity_level:
                where.append("intensity_level = %s")
                params.append(intensity_level)

            where_sql = f"WHERE {' AND '.join(where)}" if where else ""

            cursor.execute(
                f"""
                SELECT
                    id,
                    title,
                    description,
                    duration_mins,
                    intensity_level,
                    tag,
                    hero_image_url,
                    plan_id,
                    is_featured,
                    workout_type,
                    created_at
                FROM public.tf_browse_items
                {where_sql}
                ORDER BY created_at DESC
                """,
                tuple(params),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            # Match Supabase/PostgREST timestamp serialization by trimming
            # insignificant trailing zeros from fractional seconds.
            for row in rows:
                created_at = row.get("created_at")

                if created_at is not None:
                    value = created_at.isoformat()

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

                    row["created_at"] = value

            return rows
    finally:
        conn.close()
