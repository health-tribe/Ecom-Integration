"""Independent background lifecycle reconciliation worker for Official Challenges V2.

Evaluates ACTIVE Official V2 enrollments in bounded batches using
FOR UPDATE OF p SKIP LOCKED for concurrency safety, transitioning expired
or missed-day-terminated participants to FAILED (or COMPLETED if satisfied)
without requiring user API requests.
"""

from __future__ import annotations

import argparse
import logging
import os
import time

from psycopg2.extras import RealDictCursor

from repositories.profiles import _get_connection
from services.official_challenge_activity import (
    _effective_window,
    _sync_participant_completion_and_rewards,
)

logger = logging.getLogger("healthtribe.official_challenge_lifecycle_worker")


def get_lifecycle_worker_interval_seconds() -> int:
    raw = os.environ.get("OFFICIAL_CHALLENGE_LIFECYCLE_INTERVAL_SECONDS", "300")
    try:
        return max(10, int(raw))
    except ValueError:
        return 300


def get_lifecycle_worker_batch_size() -> int:
    raw = os.environ.get("OFFICIAL_CHALLENGE_LIFECYCLE_BATCH_SIZE", "100")
    try:
        return min(1000, max(1, int(raw)))
    except ValueError:
        return 100


def reconcile_official_challenge_lifecycles(
    *,
    batch_size: int | None = None,
    max_batches: int | None = None,
    start_after_id: str | None = None,
) -> dict[str, int | str | None]:
    """Reconcile ACTIVE Official Challenge enrollments in bounded, lock-safe batches."""
    effective_batch = min(1000, max(1, batch_size or get_lifecycle_worker_batch_size()))
    summary: dict[str, int | str | None] = {
        "scanned": 0,
        "updated": 0,
        "completed": 0,
        "failed": 0,
        "unchanged": 0,
        "errors": 0,
        "next_cursor": None,
    }
    try:
        from services.running_service import process_pending_running_challenge_syncs

        summary["running_sync_retries"] = process_pending_running_challenge_syncs(
            limit=effective_batch
        )
    except Exception:
        logger.exception("Background running challenge sync retry pass failed")
        summary["running_sync_retries"] = {"scanned": 0, "synced": 0, "failed": 0}
    last_seen_id = start_after_id or "00000000-0000-0000-0000-000000000000"
    batches_run = 0

    while max_batches is None or batches_run < max(1, max_batches):
        batches_run += 1
        conn = _get_connection()
        batch_count = 0
        try:
            with conn:
                with conn.cursor(cursor_factory=RealDictCursor) as cur:
                    cur.execute(
                        """
                        SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                               p.challenge_id::text AS challenge_id,
                               p.config_version_id::text AS config_version_id,
                               p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                               p.timezone, p.free_frz_count, p.strk_frz_count, p.granted_freeze_milestones,
                               COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone,
                               c.start_at AS challenge_starts_at,
                               c.end_at AS challenge_ends_at,
                               EXISTS (
                                   SELECT 1 FROM public.challenge_rewards rw
                                    WHERE rw.config_version_id = p.config_version_id AND rw.is_active
                               ) AS is_reward_enabled,
                               cv.duration_days, cv.completion_mode,
                               cv.activity_reversal_policy, cv.rules
                          FROM public.challenge_participants p
                          JOIN public.challenges c ON c.id = p.challenge_id
                          JOIN public.challenge_config_versions cv
                            ON cv.id = p.config_version_id
                           AND cv.challenge_id = p.challenge_id
                         WHERE p.status = 'ACTIVE'
                           AND p.id > %s::uuid
                           AND c.challenge_kind = 'OFFICIAL'
                           AND c.status = 'ONGOING'
                           AND c.published_at IS NOT NULL
                           AND c.withdrawn_at IS NULL
                           AND cv.status = 'PUBLISHED'
                           AND cv.published_at IS NOT NULL
                         ORDER BY p.id ASC
                         LIMIT %s
                           FOR UPDATE OF p SKIP LOCKED
                        """,
                        (last_seen_id, effective_batch),
                    )
                    rows = [dict(r) for r in cur.fetchall()]
                    batch_count = len(rows)
                    if not rows:
                        break

                    for p in rows:
                        last_seen_id = p["participant_id"]
                        summary["scanned"] += 1
                        cur.execute("SAVEPOINT ucge_lifecycle_row")
                        try:
                            _, _, tz = _effective_window(p)
                            res = _sync_participant_completion_and_rewards(cur, p, tz)
                            new_status = res["status"]
                            if new_status != p["status"]:
                                summary["updated"] += 1
                                if new_status == "COMPLETED":
                                    summary["completed"] += 1
                                elif new_status == "FAILED":
                                    summary["failed"] += 1
                                summary.setdefault("_changed_users", []).append((p["user_id"], str(tz)))
                            else:
                                summary["unchanged"] += 1
                            cur.execute("RELEASE SAVEPOINT ucge_lifecycle_row")
                        except Exception:
                            cur.execute("ROLLBACK TO SAVEPOINT ucge_lifecycle_row")
                            cur.execute("RELEASE SAVEPOINT ucge_lifecycle_row")
                            summary["errors"] += 1
                            logger.exception(
                                "Lifecycle reconciliation failed for participant %s (challenge %s)",
                                p["participant_id"],
                                p["challenge_id"],
                            )
        finally:
            conn.close()

        if batch_count < effective_batch:
            summary["next_cursor"] = None
            break
        summary["next_cursor"] = last_seen_id

    from services.achievement_engine import (
        process_pending_achievement_evaluations,
        trigger_automatic_achievement_evaluation,
    )
    for uid, tz_name in summary.pop("_changed_users", []):
        trigger_automatic_achievement_evaluation(
            uid,
            event_type="LIFECYCLE",
            timezone_name=tz_name,
        )
    summary["achievement_retries"] = process_pending_achievement_evaluations()
    return summary


def run_lifecycle_worker_loop(
    *,
    interval_seconds: int | None = None,
    batch_size: int | None = None,
    max_batches: int | None = None,
    max_iterations: int | None = None,
) -> None:
    """Run periodic lifecycle reconciliation until max_iterations or KeyboardInterrupt."""
    interval = interval_seconds if interval_seconds is not None else get_lifecycle_worker_interval_seconds()
    iteration = 0
    cursor: str | None = None
    while max_iterations is None or iteration < max_iterations:
        iteration += 1
        try:
            result = reconcile_official_challenge_lifecycles(
                batch_size=batch_size,
                max_batches=max_batches,
                start_after_id=cursor,
            )
            cursor = result.get("next_cursor") if isinstance(result.get("next_cursor"), str) else None
            logger.info("Lifecycle worker pass %s: %s", iteration, result)
        except Exception:
            logger.exception("Lifecycle worker pass %s crashed", iteration)
        if max_iterations is not None and iteration >= max_iterations:
            break
        time.sleep(interval)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Official Challenge V2 lifecycle worker")
    parser.add_argument("--loop", action="store_true", help="Run continuously at configured interval")
    parser.add_argument("--interval", type=int, default=None, help="Polling interval in seconds")
    parser.add_argument("--batch-size", type=int, default=None, help="Batch size per query")
    args = parser.parse_args()

    if args.loop:
        run_lifecycle_worker_loop(interval_seconds=args.interval, batch_size=args.batch_size)
    else:
        print(reconcile_official_challenge_lifecycles(batch_size=args.batch_size))
