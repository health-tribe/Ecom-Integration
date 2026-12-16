"""PostgreSQL persistence for authoritative cumulative daily step snapshots."""

from __future__ import annotations

from datetime import date, datetime
from typing import Any

from psycopg2.extras import RealDictCursor

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection


class StepSnapshotConflictError(Exception):
    """Raised when a differing snapshot arrives with an identical recorded_at."""


def _serialize_step_row(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "user_id": str(row["user_id"]),
        "date": row["activity_date"].isoformat(),
        "steps": int(row["step_count"]),
        "source": row["source"],
        "timezone": row["timezone"],
        "recorded_at": row["recorded_at"].isoformat(),
        "last_synced_at": row["updated_at"].isoformat(),
        "created_at": row["created_at"].isoformat(),
    }


def upsert_user_daily_steps(
    *,
    user_id: str,
    activity_date: date,
    steps: int,
    source: str,
    timezone_name: str,
    recorded_at: datetime,
) -> tuple[dict[str, Any], str]:
    """Atomically upsert one cumulative daily step snapshot.

    Policy (Latest-Timestamp-Wins):
    - No existing row for (user_id, activity_date): INSERT -> sync_status='SYNCED'.
    - incoming.recorded_at < existing.recorded_at: no-op -> 'STALE_IGNORED'.
    - incoming.recorded_at == existing.recorded_at and identical payload -> 'DUPLICATE'.
    - incoming.recorded_at == existing.recorded_at and differing payload -> StepSnapshotConflictError.
    - incoming.recorded_at > existing.recorded_at: UPDATE (supports upward and downward corrections) -> 'SYNCED'.
    """
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Serialize concurrent syncs for the same user and calendar date, even on first insert.
                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
                    (f"user_daily_steps:{user_id}:{activity_date.isoformat()}",),
                )
                cur.execute(
                    """
                    SELECT id::text AS id, user_id::text AS user_id,
                           activity_date, step_count, source, timezone,
                           recorded_at, created_at, updated_at
                      FROM public.user_daily_steps
                     WHERE user_id = %s::uuid
                       AND activity_date = %s
                     FOR UPDATE
                    """,
                    (user_id, activity_date),
                )
                existing = cur.fetchone()

                if existing is None:
                    cur.execute(
                        """
                        INSERT INTO public.user_daily_steps
                            (user_id, activity_date, step_count, source, timezone, recorded_at)
                        VALUES (%s::uuid, %s, %s, %s, %s, %s)
                        RETURNING id::text AS id, user_id::text AS user_id,
                                  activity_date, step_count, source, timezone,
                                  recorded_at, created_at, updated_at
                        """,
                        (user_id, activity_date, steps, source, timezone_name, recorded_at),
                    )
                    return _serialize_step_row(dict(cur.fetchone())), "SYNCED"

                existing_rec_at = existing["recorded_at"]
                if recorded_at < existing_rec_at:
                    return _serialize_step_row(dict(existing)), "STALE_IGNORED"

                if recorded_at == existing_rec_at:
                    if (
                        int(existing["step_count"]) == steps
                        and existing["source"] == source
                        and existing["timezone"] == timezone_name
                    ):
                        return _serialize_step_row(dict(existing)), "DUPLICATE"
                    raise StepSnapshotConflictError(
                        "Conflicting step snapshot for identical recorded_at timestamp"
                    )

                cur.execute(
                    """
                    UPDATE public.user_daily_steps
                       SET step_count = %s,
                           source = %s,
                           timezone = %s,
                           recorded_at = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, user_id::text AS user_id,
                              activity_date, step_count, source, timezone,
                              recorded_at, created_at, updated_at
                    """,
                    (steps, source, timezone_name, recorded_at, existing["id"]),
                )
                return _serialize_step_row(dict(cur.fetchone())), "SYNCED"
    finally:
        conn.close()


def get_user_daily_steps_range(
    *,
    user_id: str,
    start_date: date,
    end_date: date,
) -> dict[date, dict[str, Any]]:
    """Fetch stored authoritative daily step rows indexed by activity_date."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return {}

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id::text AS id, user_id::text AS user_id,
                       activity_date, step_count, source, timezone,
                       recorded_at, created_at, updated_at
                  FROM public.user_daily_steps
                 WHERE user_id = ANY(%s::uuid[])
                   AND activity_date BETWEEN %s AND %s
                 ORDER BY activity_date ASC,
                          CASE WHEN user_id = %s::uuid THEN 0 ELSE 1 END,
                          recorded_at DESC
                """,
                (linked_ids, start_date, end_date, user_id),
            )
            by_date: dict[date, dict[str, Any]] = {}
            for row in cur.fetchall():
                d = row["activity_date"]
                if d not in by_date:
                    by_date[d] = _serialize_step_row(dict(row))
            return by_date
    finally:
        conn.close()
