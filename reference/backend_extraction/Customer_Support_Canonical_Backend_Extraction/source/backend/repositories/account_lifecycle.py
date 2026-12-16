from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Optional
from uuid import UUID

from psycopg2.extras import RealDictCursor

from repositories.profiles import _get_connection


DELETION_GRACE_DAYS = 30
ERASURE_DEADLINE_DAYS = 90


def _serialize_row(row):
    if row is None:
        return None

    result = dict(row)

    for key, value in result.items():
        if isinstance(value, UUID):
            result[key] = str(value)
        elif isinstance(value, datetime):
            result[key] = value.isoformat()

    return result


def get_lifecycle(user_id: str) -> Optional[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.account_lifecycle
                WHERE user_id = %s::uuid
                LIMIT 1
                """,
                (user_id,),
            )

            return _serialize_row(cur.fetchone())

    finally:
        conn.close()


def ensure_lifecycle(user_id: str) -> dict:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                INSERT INTO public.account_lifecycle (
                    user_id,
                    status,
                    updated_at
                )
                VALUES (
                    %s::uuid,
                    'active',
                    NOW()
                )
                ON CONFLICT (user_id)
                DO UPDATE SET
                    user_id = EXCLUDED.user_id
                RETURNING *
                """,
                (user_id,),
            )

            row = cur.fetchone()

        conn.commit()

        return _serialize_row(row)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def deactivate_account(
    user_id: str,
    reason: Optional[str] = None,
) -> dict:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                INSERT INTO public.account_lifecycle (
                    user_id,
                    status,
                    deactivated_at,
                    deletion_reason,
                    updated_at
                )
                VALUES (
                    %s::uuid,
                    'deactivated',
                    NOW(),
                    %s,
                    NOW()
                )
                ON CONFLICT (user_id)
                DO UPDATE SET
                    status = 'deactivated',
                    deactivated_at = NOW(),
                    deletion_reason = EXCLUDED.deletion_reason,
                    updated_at = NOW()
                RETURNING *
                """,
                (
                    user_id,
                    reason,
                ),
            )

            row = cur.fetchone()

        conn.commit()

        return _serialize_row(row)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def reactivate_account(user_id: str) -> dict:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                UPDATE public.account_lifecycle
                SET
                    status = 'active',
                    deactivated_at = NULL,
                    deletion_reason = NULL,
                    updated_at = NOW()
                WHERE user_id = %s::uuid
                RETURNING *
                """,
                (user_id,),
            )

            row = cur.fetchone()

            if row is None:
                cur.execute(
                    """
                    INSERT INTO public.account_lifecycle (
                        user_id,
                        status,
                        updated_at
                    )
                    VALUES (
                        %s::uuid,
                        'active',
                        NOW()
                    )
                    RETURNING *
                    """,
                    (user_id,),
                )

                row = cur.fetchone()

        conn.commit()

        return _serialize_row(row)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def get_active_deletion_request(
    user_id: str,
) -> Optional[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.account_deletion_requests
                WHERE user_id = %s::uuid
                  AND status IN ('pending', 'processing')
                ORDER BY requested_at DESC
                LIMIT 1
                """,
                (user_id,),
            )

            return _serialize_row(cur.fetchone())

    finally:
        conn.close()


def create_deletion_request(
    user_id: str,
    reason: Optional[str] = None,
    request_source: Optional[str] = None,
) -> dict:
    now = datetime.now(timezone.utc)
    scheduled_at = now + timedelta(days=DELETION_GRACE_DAYS)
    erasure_due_at = now + timedelta(days=ERASURE_DEADLINE_DAYS)

    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id
                FROM public.account_deletion_requests
                WHERE user_id = %s::uuid
                  AND status IN ('pending', 'processing')
                LIMIT 1
                FOR UPDATE
                """,
                (user_id,),
            )

            existing = cur.fetchone()

            if existing:
                raise ValueError(
                    "An active deletion request already exists for this user"
                )

            cur.execute(
                """
                INSERT INTO public.account_deletion_requests (
                    user_id,
                    status,
                    requested_at,
                    scheduled_at,
                    reason,
                    request_source,
                    created_at,
                    updated_at
                )
                VALUES (
                    %s::uuid,
                    'pending',
                    %s,
                    %s,
                    %s,
                    %s,
                    NOW(),
                    NOW()
                )
                RETURNING *
                """,
                (
                    user_id,
                    now,
                    scheduled_at,
                    reason,
                    request_source,
                ),
            )

            deletion_request = cur.fetchone()

            cur.execute(
                """
                INSERT INTO public.account_lifecycle (
                    user_id,
                    status,
                    deletion_requested_at,
                    deletion_scheduled_at,
                    erasure_due_at,
                    deletion_reason,
                    updated_at
                )
                VALUES (
                    %s::uuid,
                    'deletion_pending',
                    %s,
                    %s,
                    %s,
                    %s,
                    NOW()
                )
                ON CONFLICT (user_id)
                DO UPDATE SET
                    status = 'deletion_pending',
                    deletion_requested_at = EXCLUDED.deletion_requested_at,
                    deletion_scheduled_at = EXCLUDED.deletion_scheduled_at,
                    deletion_cancelled_at = NULL,
                    deletion_started_at = NULL,
                    deleted_at = NULL,
                    erasure_due_at = EXCLUDED.erasure_due_at,
                    erasure_completed_at = NULL,
                    deletion_reason = EXCLUDED.deletion_reason,
                    updated_at = NOW()
                """,
                (
                    user_id,
                    now,
                    scheduled_at,
                    erasure_due_at,
                    reason,
                ),
            )

        conn.commit()

        return _serialize_row(deletion_request)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def cancel_deletion_request(user_id: str) -> Optional[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                FROM public.account_deletion_requests
                WHERE user_id = %s::uuid
                  AND status = 'pending'
                ORDER BY requested_at DESC
                LIMIT 1
                FOR UPDATE
                """,
                (user_id,),
            )

            request_row = cur.fetchone()

            if request_row is None:
                return None

            request_id = request_row["id"]

            cur.execute(
                """
                UPDATE public.account_deletion_requests
                SET
                    status = 'cancelled',
                    cancelled_at = NOW(),
                    updated_at = NOW()
                WHERE id = %s::uuid
                RETURNING *
                """,
                (request_id,),
            )
            updated_request = cur.fetchone()

            cur.execute(
                """
                UPDATE public.account_lifecycle
                SET
                    status = 'active',
                    deletion_cancelled_at = NOW(),
                    deletion_requested_at = NULL,
                    deletion_scheduled_at = NULL,
                    deletion_started_at = NULL,
                    deleted_at = NULL,
                    erasure_due_at = NULL,
                    erasure_completed_at = NULL,
                    deletion_reason = NULL,
                    updated_at = NOW()
                WHERE user_id = %s::uuid
                """,
                (user_id,),
            )
        conn.commit()
        return _serialize_row(updated_request)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def get_due_deletion_requests(limit: int = 50) -> list[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                SELECT *
                FROM public.account_deletion_requests
                WHERE status = 'pending'
                  AND scheduled_at <= NOW()
                ORDER BY scheduled_at ASC
                LIMIT %s
            """, (limit,))

            rows = cur.fetchall()

        return [_serialize_row(row) for row in rows]

    finally:
        conn.close()


def start_deletion_processing(
    deletion_request_id: str,
    user_id: str,
) -> Optional[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                UPDATE public.account_deletion_requests
                SET
                    status = 'processing',
                    started_at = NOW(),
                    updated_at = NOW()
                WHERE id = %s::uuid
                  AND user_id = %s::uuid
                  AND status = 'pending'
                  AND scheduled_at <= NOW()
                RETURNING *
            """, (
                deletion_request_id,
                user_id,
            ))

            request_row = cur.fetchone()

            if request_row is None:
                conn.rollback()
                return None

            cur.execute("""
                UPDATE public.account_lifecycle
                SET
                    status = 'deletion_processing',
                    deletion_started_at = NOW(),
                    updated_at = NOW()
                WHERE user_id = %s::uuid
                  AND status = 'deletion_pending'
            """, (user_id,))

        conn.commit()
        return _serialize_row(request_row)

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def ensure_erasure_tasks(
    deletion_request_id: str,
    user_id: str,
    domains: list[str],
) -> None:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            for domain in domains:
                cur.execute("""
                    INSERT INTO public.account_erasure_tasks (
                        deletion_request_id,
                        user_id,
                        domain,
                        status,
                        created_at,
                        updated_at
                    )
                    VALUES (
                        %s::uuid,
                        %s::uuid,
                        %s,
                        'pending',
                        NOW(),
                        NOW()
                    )
                    ON CONFLICT (
                        deletion_request_id,
                        domain
                    )
                    DO NOTHING
                """, (
                    deletion_request_id,
                    user_id,
                    domain,
                ))

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def ensure_erasure_ledger(
    deletion_request_id: str,
    user_id: str,
) -> None:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute("""
                INSERT INTO public.account_erasure_ledger (
                    user_id,
                    deletion_request_id,
                    effective_deleted_at,
                    created_at
                )
                VALUES (
                    %s::uuid,
                    %s::uuid,
                    NOW(),
                    NOW()
                )
                ON CONFLICT (deletion_request_id)
                DO NOTHING
            """, (
                user_id,
                deletion_request_id,
            ))

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def claim_erasure_tasks(
    limit: int = 50,
    max_attempts: int = 5,
) -> list[dict]:
    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                WITH candidates AS (
                    SELECT id
                    FROM public.account_erasure_tasks
                    WHERE status IN ('pending', 'failed')
                      AND attempt_count < %s
                    ORDER BY
                        CASE domain
                            WHEN 'profile' THEN 100
                            WHEN 'auth' THEN 90
                            ELSE 10
                        END ASC,
                        created_at ASC
                    FOR UPDATE SKIP LOCKED
                    LIMIT %s
                )
                UPDATE public.account_erasure_tasks AS task
                SET
                    status = 'processing',
                    attempt_count = task.attempt_count + 1,
                    started_at = NOW(),
                    completed_at = NULL,
                    last_error = NULL,
                    updated_at = NOW()
                FROM candidates
                WHERE task.id = candidates.id
                RETURNING task.*
                """,
                (max_attempts, limit),
            )

            rows = cur.fetchall()

        conn.commit()
        return [_serialize_row(row) for row in rows]

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def claim_erasure_tasks_for_request(
    deletion_request_id: str,
    limit: int = 50,
    max_attempts: int = 5,
) -> list[dict]:
    """
    Claim erasure tasks belonging to one deletion request only.

    Primarily useful for controlled execution/testing and can also
    be used by request-scoped orchestration.
    """
    conn = _get_connection()

    try:
        with conn.cursor(
            cursor_factory=RealDictCursor
        ) as cur:
            cur.execute(
                """
                WITH candidates AS (
                    SELECT id
                    FROM public.account_erasure_tasks
                    WHERE deletion_request_id = %s::uuid
                      AND status IN ('pending', 'failed')
                      AND attempt_count < %s
                    ORDER BY
                        CASE domain
                            WHEN 'profile' THEN 100
                            WHEN 'auth' THEN 90
                            ELSE 10
                        END ASC,
                        created_at ASC
                    FOR UPDATE SKIP LOCKED
                    LIMIT %s
                )
                UPDATE public.account_erasure_tasks AS task
                SET
                    status = 'processing',
                    attempt_count =
                        task.attempt_count + 1,
                    started_at = NOW(),
                    completed_at = NULL,
                    last_error = NULL,
                    updated_at = NOW()
                FROM candidates
                WHERE task.id = candidates.id
                RETURNING task.*
                """,
                (
                    deletion_request_id,
                    max_attempts,
                    limit,
                ),
            )

            rows = cur.fetchall()

        conn.commit()

        return [
            _serialize_row(row)
            for row in rows
        ]

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def complete_erasure_task(task_id: str) -> None:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE public.account_erasure_tasks
                SET
                    status = 'completed',
                    completed_at = NOW(),
                    last_error = NULL,
                    updated_at = NOW()
                WHERE id = %s::uuid
                  AND status = 'processing'
                """,
                (task_id,),
            )

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def skip_erasure_task(
    task_id: str,
    reason: str,
) -> None:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE public.account_erasure_tasks
                SET
                    status = 'skipped',
                    completed_at = NOW(),
                    last_error = %s,
                    updated_at = NOW()
                WHERE id = %s::uuid
                  AND status = 'processing'
                """,
                (reason, task_id),
            )

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def fail_erasure_task(
    task_id: str,
    error: str,
) -> None:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE public.account_erasure_tasks
                SET
                    status = 'failed',
                    last_error = %s,
                    updated_at = NOW()
                WHERE id = %s::uuid
                  AND status = 'processing'
                """,
                (error[:4000], task_id),
            )

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()
def finalize_erasure_request(
    deletion_request_id: str,
    user_id: str,
    allowed_skipped_domains: Optional[set[str]] = None,
) -> bool:
    """
    Finalize an account deletion only when every erasure task is terminal.

    Returns:
        True  -> request was finalized (or already finalized)
        False -> tasks are not ready for finalization

    Raises:
        RuntimeError if an unexpected skipped domain or lifecycle
        inconsistency is detected.
    """
    allowed_skipped_domains = allowed_skipped_domains or set()

    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            # Lock deletion request so only one worker can finalize it.
            cur.execute(
                """
                SELECT id, user_id, status, completed_at
                FROM public.account_deletion_requests
                WHERE id = %s::uuid
                  AND user_id = %s::uuid
                FOR UPDATE
                """,
                (
                    deletion_request_id,
                    user_id,
                ),
            )

            request_row = cur.fetchone()

            if request_row is None:
                raise RuntimeError(
                    "Deletion request not found during erasure finalization"
                )

            # Idempotent repeat execution.
            if request_row["status"] == "completed":
                conn.commit()
                return True

            if request_row["status"] != "processing":
                conn.rollback()
                return False

            cur.execute(
                """
                SELECT domain, status
                FROM public.account_erasure_tasks
                WHERE deletion_request_id = %s::uuid
                ORDER BY domain
                FOR UPDATE
                """,
                (deletion_request_id,),
            )

            task_rows = cur.fetchall()

            if not task_rows:
                conn.rollback()
                return False

            # Anything pending / processing / failed means erasure
            # is not complete yet.
            non_terminal = [
                row
                for row in task_rows
                if row["status"] not in (
                    "completed",
                    "skipped",
                )
            ]

            if non_terminal:
                conn.rollback()
                return False

            skipped_domains = {
                str(row["domain"])
                for row in task_rows
                if row["status"] == "skipped"
            }

            unexpected_skips = (
                skipped_domains
                - allowed_skipped_domains
            )

            if unexpected_skips:
                raise RuntimeError(
                    "Unexpected skipped erasure domains: "
                    + ", ".join(sorted(unexpected_skips))
                )

            # Mark deletion request complete.
            cur.execute(
                """
                UPDATE public.account_deletion_requests
                SET
                    status = 'completed',
                    completed_at = COALESCE(
                        completed_at,
                        NOW()
                    ),
                    updated_at = NOW()
                WHERE id = %s::uuid
                  AND user_id = %s::uuid
                  AND status = 'processing'
                """,
                (
                    deletion_request_id,
                    user_id,
                ),
            )

            if cur.rowcount != 1:
                raise RuntimeError(
                    "Deletion request finalization update failed"
                )

            # Lifecycle reaches its terminal state.
            cur.execute(
                """
                UPDATE public.account_lifecycle
                SET
                    status = 'erasure_complete',
                    deleted_at = COALESCE(
                        deleted_at,
                        NOW()
                    ),
                    erasure_completed_at = COALESCE(
                        erasure_completed_at,
                        NOW()
                    ),
                    updated_at = NOW()
                WHERE user_id = %s::uuid
                  AND status = 'deletion_processing'
                """,
                (user_id,),
            )

            if cur.rowcount != 1:
                raise RuntimeError(
                    "Lifecycle finalization update failed"
                )

            # Complete the permanent erasure ledger.
            cur.execute(
                """
                UPDATE public.account_erasure_ledger
                SET
                    erasure_completed_at = COALESCE(
                        erasure_completed_at,
                        NOW()
                    )
                WHERE deletion_request_id = %s::uuid
                  AND user_id = %s::uuid
                """,
                (
                    deletion_request_id,
                    user_id,
                ),
            )

            if cur.rowcount != 1:
                raise RuntimeError(
                    "Erasure ledger finalization update failed"
                )

        conn.commit()

        return True

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

def can_process_profile_erasure(
    deletion_request_id: str,
) -> bool:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT COUNT(*)
                FROM public.account_erasure_tasks
                WHERE deletion_request_id = %s::uuid
                  AND domain <> 'profile'
                  AND status NOT IN ('completed', 'skipped')
                """,
                (deletion_request_id,),
            )

            return int(cur.fetchone()[0]) == 0

    finally:
        conn.close()