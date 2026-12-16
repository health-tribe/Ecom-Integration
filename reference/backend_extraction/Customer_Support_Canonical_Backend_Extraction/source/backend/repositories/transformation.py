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


def get_workout_session(session_id: str) -> dict | None:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id,
                    user_id,
                    plan_id,
                    day_id,
                    status,
                    started_at,
                    paused_at,
                    resumed_at,
                    completed_at,
                    total_paused_seconds,
                    duration_seconds,
                    calories_burned,
                    metadata,
                    created_at,
                    updated_at
                FROM public.workout_sessions
                WHERE id = %s
                """,
                (session_id,),
            )

            row = cursor.fetchone()
            if row is None:
                return None

            result = dict(row)

            for key in ("id", "user_id", "plan_id", "day_id"):
                if result.get(key) is not None:
                    result[key] = str(result[key])

            for key in (
                "started_at",
                "paused_at",
                "resumed_at",
                "completed_at",
                "created_at",
                "updated_at",
            ):
                result[key] = _serialize_timestamp(result.get(key))

            return result
    finally:
        conn.close()


def get_session_progress(session_id: str) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    id,
                    session_id,
                    exercise_id,
                    step_index,
                    reps_completed,
                    sets_completed,
                    weight_kg,
                    duration_seconds,
                    calories,
                    recorded_at
                FROM public.workout_session_progress
                WHERE session_id = %s
                ORDER BY step_index ASC
                """,
                (session_id,),
            )

            rows = [dict(row) for row in cursor.fetchall()]

            for row in rows:
                for key in ("id", "session_id", "exercise_id"):
                    if row.get(key) is not None:
                        row[key] = str(row[key])

                row["recorded_at"] = _serialize_timestamp(
                    row.get("recorded_at")
                )

            return rows
    finally:
        conn.close()


def get_exercises_for_day(day_id: str) -> list[dict]:
    conn = psycopg2.connect(_get_database_url())

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cursor:
            cursor.execute(
                """
                SELECT
                    de.exercise_id,
                    de.sort_order,
                    de.reps_override,
                    de.sets_override,
                    e.id,
                    e.name,
                    e.description,
                    e.reps,
                    e.sets,
                    e.thumbnail_uri,
                    e.muscle_group
                FROM public.tf_day_exercises de
                JOIN public.tf_exercises e
                  ON e.id = de.exercise_id
                WHERE de.day_id = %s
                ORDER BY de.sort_order ASC
                """,
                (day_id,),
            )

            rows = cursor.fetchall()

            result = []

            for row in rows:
                row = dict(row)

                result.append({
                    "id": str(row["id"]),
                    "name": row.get("name"),
                    "reps": row.get("reps_override") or row.get("reps"),
                    "sets": row.get("sets_override") or row.get("sets"),
                    "thumbnail_uri": row.get("thumbnail_uri"),
                    "description": row.get("description"),
                    "muscle_group": row.get("muscle_group"),
                    "sort_order": row.get("sort_order", 0),
                })

            return result
    finally:
        conn.close()
