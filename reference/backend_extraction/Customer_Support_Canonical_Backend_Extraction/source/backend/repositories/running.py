

from psycopg2.extras import RealDictCursor, Json, execute_values


class RunningSessionConflictError(Exception):
    pass


def _lock_user_running_scope(cursor, user_id):
    """Serialize running session mutations per user to prevent overlap/replay races."""
    cursor.execute(
        "SELECT pg_advisory_xact_lock(hashtext(%s))",
        (f"running:{user_id}",),
    )


# ==========================================
# 1. Create or lock an existing session
# ==========================================

def _create_or_lock_session(
    cursor,
    user_id,
    client_session_id,
    started_at
):
    cursor.execute(
        """
        INSERT INTO public.running_sessions (
            user_id,
            client_session_id,
            started_at
        )
        VALUES (%s, %s, %s)
        ON CONFLICT (user_id, client_session_id)
        DO NOTHING
        """,
        (
            str(user_id),
            str(client_session_id),
            started_at
        )
    )

    cursor.execute(
        """
        SELECT *
        FROM public.running_sessions
        WHERE user_id = %s
          AND client_session_id = %s
        FOR UPDATE
        """,
        (
            str(user_id),
            str(client_session_id)
        )
    )

    session = cursor.fetchone()

    if session is None:
        raise RuntimeError(
            "Unable to retrieve running session"
        )

    if session["started_at"] != started_at:
        raise RunningSessionConflictError(
            "Session start time does not match"
        )

    return dict(session)


# ==========================================
# 2. Start running session
# ==========================================

def create_session(
    conn,
    user_id,
    client_session_id,
    started_at
):
    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        _lock_user_running_scope(cursor, user_id)

        cursor.execute(
            """
            SELECT 1
            FROM public.running_sessions
            WHERE user_id = %s
              AND client_session_id = %s
            LIMIT 1
            """,
            (str(user_id), str(client_session_id)),
        )
        if cursor.fetchone() is None:
            cursor.execute(
                """
                SELECT 1
                FROM public.running_sessions
                WHERE user_id = %s
                  AND status = 'COMPLETED'
                  AND validation_status = 'ACCEPTED'
                  AND started_at <= %s
                  AND ended_at > %s
                LIMIT 1
                """,
                (str(user_id), started_at, started_at),
            )
            if cursor.fetchone() is not None:
                raise RunningSessionConflictError(
                    "Overlapping running session detected"
                )

        return _create_or_lock_session(
            cursor,
            user_id,
            client_session_id,
            started_at
        )


# ==========================================
# 3. Get running session
# ==========================================

def get_session(conn, user_id, session_id):

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        cursor.execute(
            """
            SELECT *
            FROM public.running_sessions
            WHERE id = %s
              AND user_id = %s
            """,
            (str(session_id), str(user_id))
        )

        row = cursor.fetchone()

        return dict(row) if row else None


# ==========================================
# 4. Get session by client UUID
# ==========================================

def get_session_by_client_id(
    conn,
    user_id,
    client_session_id
):

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        cursor.execute(
            """
            SELECT *
            FROM public.running_sessions
            WHERE user_id = %s
              AND client_session_id = %s
            """,
            (
                str(user_id),
                str(client_session_id)
            )
        )

        row = cursor.fetchone()

        return dict(row) if row else None


# ==========================================
# 5. Save GPS points
# ==========================================

def _save_gps_points(cursor, session_id, points):

    if not points:
        return

    values = [
        (
            str(session_id),
            point["sequence_number"],
            point["segment_index"],
            point["latitude"],
            point["longitude"],
            point["accuracy_metres"],
            point.get("altitude_metres"),
            point["recorded_at"],
            point["is_accepted"],
            point.get("rejection_reason")
        )
        for point in points
    ]

    execute_values(
        cursor,
        """
        INSERT INTO public.running_session_points (
            session_id,
            sequence_number,
            segment_index,
            latitude,
            longitude,
            accuracy_metres,
            altitude_metres,
            recorded_at,
            is_accepted,
            rejection_reason
        )
        VALUES %s
        """,
        values,
        page_size=500
    )


# ==========================================
# 6. Complete running session
# ==========================================

def complete_session(
    conn,
    user_id,
    client_session_id,
    started_at,
    ended_at,
    distance_metres,
    duration_seconds,
    total_paused_seconds,
    validation_status,
    submission_hash,
    validation_details,
    points,
    route_fingerprint=None,
):

    if validation_status not in (
        "ACCEPTED", "REJECTED"
    ):
        raise ValueError("Invalid validation status")

    if not submission_hash:
        raise ValueError("Submission hash is required")

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        _lock_user_running_scope(cursor, user_id)

        session = _create_or_lock_session(
            cursor,
            user_id,
            client_session_id,
            started_at
        )

        # Handle duplicate completion requests.

        if session["status"] == "COMPLETED":

            if session["submission_hash"] == submission_hash:
                return session

            raise RunningSessionConflictError(
                "Session already completed with different data"
            )

        if session["status"] != "ACTIVE":
            raise RunningSessionConflictError(
                "Session is not active"
            )

        session_id = session["id"]

        if validation_status == "ACCEPTED":
            cursor.execute(
                """
                SELECT 1
                FROM public.running_sessions
                WHERE user_id = %s
                  AND id <> %s
                  AND status = 'COMPLETED'
                  AND validation_status = 'ACCEPTED'
                  AND started_at < %s
                  AND ended_at > %s
                LIMIT 1
                """,
                (str(user_id), str(session_id), ended_at, started_at),
            )
            if cursor.fetchone() is not None:
                raise RunningSessionConflictError(
                    "Overlapping running session detected"
                )

            if route_fingerprint:
                cursor.execute(
                    """
                    SELECT 1
                    FROM public.running_sessions
                    WHERE user_id = %s
                      AND id <> %s
                      AND status = 'COMPLETED'
                      AND (
                          validation_status = 'ACCEPTED'
                          OR validation_details ? 'invalidated_at'
                      )
                      AND route_fingerprint = %s
                    LIMIT 1
                    """,
                    (str(user_id), str(session_id), route_fingerprint),
                )
                if cursor.fetchone() is not None:
                    raise RunningSessionConflictError(
                        "Duplicate GPS route replay detected"
                    )

        _save_gps_points(
            cursor,
            session_id,
            points
        )

        cursor.execute(
            """
            UPDATE public.running_sessions
            SET
                ended_at = %s,
                distance_metres = %s,
                duration_seconds = %s,
                total_paused_seconds = %s,
                status = 'COMPLETED',
                validation_status = %s,
                submission_hash = %s,
                route_fingerprint = %s,
                validation_details = %s,
                updated_at = NOW()
            WHERE id = %s
              AND user_id = %s
            RETURNING *
            """,
            (
                ended_at,
                distance_metres,
                duration_seconds,
                total_paused_seconds,
                validation_status,
                submission_hash,
                route_fingerprint,
                Json(validation_details),
                str(session_id),
                str(user_id)
            )
        )

        updated = cursor.fetchone()

        if updated is None:
            raise RuntimeError(
                "Running session update failed"
            )

        return dict(updated)


# ==========================================
# 7. Get running history
# ==========================================

def get_running_history(
    conn,
    user_id,
    limit=20,
    offset=0
):

    limit = max(1, min(int(limit), 100))
    offset = max(0, int(offset))

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        cursor.execute(
            """
            SELECT *
            FROM public.running_sessions
            WHERE user_id = %s
            ORDER BY started_at DESC, id DESC
            LIMIT %s OFFSET %s
            """,
            (
                str(user_id),
                limit,
                offset
            )
        )

        return [
            dict(row)
            for row in cursor.fetchall()
        ]


# ==========================================
# 8. Retrieve GPS route
# ==========================================

def get_session_points(
    conn,
    user_id,
    session_id
):

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        cursor.execute(
            """
            SELECT
                p.sequence_number,
                p.segment_index,
                p.latitude,
                p.longitude,
                p.accuracy_metres,
                p.altitude_metres,
                p.recorded_at,
                p.is_accepted,
                p.rejection_reason
            FROM public.running_session_points p
            JOIN public.running_sessions s
                ON s.id = p.session_id
            WHERE p.session_id = %s
              AND s.user_id = %s
            ORDER BY p.sequence_number ASC
            """,
            (
                str(session_id),
                str(user_id)
            )
        )

        return [
            dict(row)
            for row in cursor.fetchall()
        ]

# ==========================================
# 9. Abort running session
# ==========================================

def abort_session(conn, user_id, session_id):

    with conn.cursor(
        cursor_factory=RealDictCursor
    ) as cursor:

        _lock_user_running_scope(cursor, user_id)

        cursor.execute(
            """
            SELECT *
            FROM public.running_sessions
            WHERE id = %s
              AND user_id = %s
            FOR UPDATE
            """,
            (
                str(session_id),
                str(user_id)
            )
        )

        session = cursor.fetchone()

        if session is None:
            return None

        # Idempotent abort request.
        if session["status"] == "ABORTED":
            return dict(session)

        if session["status"] != "ACTIVE":
            raise RunningSessionConflictError(
                "Only active running sessions can be aborted"
            )

        cursor.execute(
            """
            UPDATE public.running_sessions
            SET
                status = 'ABORTED',
                validation_status = 'REJECTED',
                ended_at = GREATEST(
                    clock_timestamp(),
                    started_at + INTERVAL '1 microsecond'
                ),
                distance_metres = 0,
                duration_seconds = 0,
                total_paused_seconds = 0,
                validation_details = %s,
                updated_at = NOW()
            WHERE id = %s
              AND user_id = %s
              AND status = 'ACTIVE'
            RETURNING *
            """,
            (
                Json({
                    "reason": "SESSION_ABORTED"
                }),
                str(session_id),
                str(user_id)
            )
        )

        updated = cursor.fetchone()

        if updated is None:
            raise RuntimeError(
                "Running session abort failed"
            )

        return dict(updated)


def update_challenge_sync_status(
    conn,
    user_id,
    session_id,
    *,
    sync_status: str,
    error_message: str | None = None,
    increment_attempts: bool = True,
):
    if sync_status not in ("PENDING", "SYNCED", "FAILED"):
        raise ValueError("Invalid challenge_sync_status")

    truncated_err = (
        None if sync_status == "SYNCED" or error_message is None
        else str(error_message)[:500]
    )

    with conn.cursor(cursor_factory=RealDictCursor) as cursor:
        cursor.execute(
            """
            UPDATE public.running_sessions
            SET
                challenge_sync_status = %s,
                challenge_sync_attempts = CASE
                    WHEN %s THEN challenge_sync_attempts + 1
                    ELSE challenge_sync_attempts
                END,
                challenge_sync_last_error = %s,
                challenge_synced_at = CASE
                    WHEN %s = 'SYNCED' THEN NOW()
                    ELSE challenge_synced_at
                END,
                updated_at = NOW()
            WHERE id = %s
              AND user_id = %s
            RETURNING *
            """,
            (
                sync_status,
                bool(increment_attempts),
                truncated_err,
                sync_status,
                str(session_id),
                str(user_id),
            ),
        )
        row = cursor.fetchone()
        return dict(row) if row else None


def list_pending_challenge_sync_sessions(
    conn,
    user_ids: list[str],
    *,
    limit: int = 50,
):
    if not user_ids:
        return []
    limit = max(1, min(int(limit), 200))
    with conn.cursor(cursor_factory=RealDictCursor) as cursor:
        cursor.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id, ended_at
            FROM public.running_sessions
            WHERE user_id = ANY(%s::uuid[])
              AND status = 'COMPLETED'
              AND validation_status = 'ACCEPTED'
              AND challenge_sync_status IN ('PENDING', 'FAILED')
            ORDER BY ended_at ASC
            LIMIT %s
            """,
            (user_ids, limit),
        )
        return [dict(row) for row in cursor.fetchall()]


def list_global_pending_challenge_sync_sessions(
    conn,
    *,
    limit: int = 100,
):
    limit = max(1, min(int(limit), 500))
    with conn.cursor(cursor_factory=RealDictCursor) as cursor:
        cursor.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id, ended_at
            FROM public.running_sessions
            WHERE status = 'COMPLETED'
              AND validation_status = 'ACCEPTED'
              AND challenge_sync_status IN ('PENDING', 'FAILED')
            ORDER BY ended_at ASC
            LIMIT %s
            """,
            (limit,),
        )
        return [dict(row) for row in cursor.fetchall()]


def invalidate_session(
    conn,
    *,
    session_id,
    admin_id,
    reason: str,
):
    """Admin-audited invalidation of a running session; prevents future re-crediting."""
    with conn.cursor(cursor_factory=RealDictCursor) as cursor:
        cursor.execute(
            "SELECT user_id::text AS user_id FROM public.running_sessions WHERE id = %s",
            (str(session_id),),
        )
        owner = cursor.fetchone()
        if owner is None:
            return None

        _lock_user_running_scope(cursor, owner["user_id"])

        cursor.execute(
            """
            SELECT *
            FROM public.running_sessions
            WHERE id = %s
            FOR UPDATE
            """,
            (str(session_id),),
        )
        session = cursor.fetchone()
        if session is None:
            return None

        audit_entry = {
            "invalidated_by": str(admin_id),
            "invalidation_reason": str(reason).strip(),
        }
        cursor.execute(
            """
            UPDATE public.running_sessions
            SET
                validation_status = 'REJECTED',
                challenge_sync_status = 'SYNCED',
                validation_details = COALESCE(validation_details, '{}'::jsonb) || %s::jsonb || jsonb_build_object('invalidated_at', NOW()),
                metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object('invalidation_audit', %s::jsonb || jsonb_build_object('invalidated_at', NOW())),
                updated_at = NOW()
            WHERE id = %s
            RETURNING *
            """,
            (
                Json(audit_entry),
                Json(audit_entry),
                str(session_id),
            ),
        )
        updated = cursor.fetchone()
        return dict(updated) if updated else None