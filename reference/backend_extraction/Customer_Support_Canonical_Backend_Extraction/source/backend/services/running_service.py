
import hashlib
import json
import logging

from contextlib import closing
from datetime import datetime, timedelta, timezone

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection
from repositories import running as running_repo

from schemas.running import (
    RunningStartRequest,
    RunningCompleteRequest,
    RunningSessionResponse,
)

from services.gps_validator import (
    validate_running_session,
    MAX_BACKDATE_DAYS,
    CLOCK_SKEW_SECONDS,
)


logger = logging.getLogger("healthtribe.running")


# ==========================================
# 1. Generate submission hash
# ==========================================

def generate_submission_hash(
    request: RunningCompleteRequest
) -> str:

    payload = request.model_dump(mode="json")

    payload["started_at"] = request.started_at.astimezone(
        timezone.utc
    ).isoformat()

    payload["ended_at"] = request.ended_at.astimezone(
        timezone.utc
    ).isoformat()

    for index, point in enumerate(request.points):

        payload["points"][index]["recorded_at"] = (
            point.recorded_at.astimezone(
                timezone.utc
            ).isoformat()
        )

    serialized = json.dumps(
        payload,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False
    )

    return hashlib.sha256(
        serialized.encode("utf-8")
    ).hexdigest()


# ==========================================
# 2. Convert database record to API response
# ==========================================

def _build_response(session):

    return RunningSessionResponse(
        session_id=session["id"],
        client_session_id=session["client_session_id"],
        status=session["status"],
        validation_status=session["validation_status"],
        distance_metres=float(
            session["distance_metres"]
        ),
        duration_seconds=session["duration_seconds"],
        started_at=session["started_at"],
        ended_at=session["ended_at"],
        challenge_sync_status=session.get("challenge_sync_status") or "PENDING",
    )


def sync_running_session_to_challenges(
    user_id: str,
    session_id: str,
    *,
    max_attempts: int = 2,
):
    from services.activity_adapters import reconcile_running_session_challenges

    last_exc = None
    for attempt in range(1, max(1, int(max_attempts)) + 1):
        try:
            reconcile_running_session_challenges(
                user_id=str(user_id),
                session_id=str(session_id),
            )
            with closing(_get_connection()) as conn:
                with conn:
                    return running_repo.update_challenge_sync_status(
                        conn,
                        user_id,
                        session_id,
                        sync_status="SYNCED",
                        error_message=None,
                    )
        except Exception as exc:
            last_exc = exc
            logger.warning(
                "Running challenge sync attempt %d failed for session %s: %s",
                attempt,
                session_id,
                exc,
            )

    try:
        with closing(_get_connection()) as conn:
            with conn:
                return running_repo.update_challenge_sync_status(
                    conn,
                    user_id,
                    session_id,
                    sync_status="FAILED",
                    error_message=str(last_exc) if last_exc else "Challenge sync failed",
                )
    except Exception as exc:
        logger.warning(
            "Failed to persist FAILED challenge_sync_status for session %s: %s",
            session_id,
            exc,
        )
        return None


def recover_pending_running_challenges(
    *,
    user_id: str,
    limit: int = 50,
) -> int:
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(str(user_id))))
    if not linked_ids:
        linked_ids = [str(user_id)]

    with closing(_get_connection()) as conn:
        pending = running_repo.list_pending_challenge_sync_sessions(
            conn,
            linked_ids,
            limit=limit,
        )

    synced_count = 0
    for row in pending:
        updated = sync_running_session_to_challenges(row["user_id"], row["id"])
        if updated is not None and updated.get("challenge_sync_status") == "SYNCED":
            synced_count += 1
    return synced_count


def process_pending_running_challenge_syncs(
    *,
    limit: int = 100,
) -> dict[str, int]:
    """Background batch retry for COMPLETED+ACCEPTED running sessions pending/failed sync."""
    with closing(_get_connection()) as conn:
        pending = running_repo.list_global_pending_challenge_sync_sessions(
            conn,
            limit=limit,
        )

    summary = {"scanned": len(pending), "synced": 0, "failed": 0}
    for row in pending:
        updated = sync_running_session_to_challenges(
            row["user_id"],
            row["id"],
            max_attempts=1,
        )
        if updated is not None and updated.get("challenge_sync_status") == "SYNCED":
            summary["synced"] += 1
        else:
            summary["failed"] += 1
    return summary


# ==========================================
# 3. Start running session
# ==========================================

def start_running_session(
    user_id,
    request: RunningStartRequest
):

    with closing(_get_connection()) as conn:

        with conn:

            existing = running_repo.get_session_by_client_id(
                conn,
                user_id,
                request.client_session_id
            )

            if existing is None:

                now = datetime.now(timezone.utc)

                if request.started_at > now + timedelta(
                    seconds=CLOCK_SKEW_SECONDS
                ):
                    raise ValueError(
                        "Invalid future start time"
                    )

                if request.started_at < now - timedelta(
                    days=MAX_BACKDATE_DAYS
                ):
                    raise ValueError(
                        "Running session is too old"
                    )

            session = running_repo.create_session(
                conn,
                user_id,
                request.client_session_id,
                request.started_at
            )

            return _build_response(session)


# ==========================================
# 4. Complete running session
# ==========================================

def complete_running_session(
    user_id,
    request: RunningCompleteRequest
):

    submission_hash = generate_submission_hash(
        request
    )

    with closing(_get_connection()) as conn:

        with conn:

            existing = running_repo.get_session_by_client_id(
                conn,
                user_id,
                request.client_session_id
            )

            # Handle already completed sessions.

            if existing is not None:

                if existing["status"] == "COMPLETED":

                    if (
                        existing["submission_hash"]
                        == submission_hash
                    ):
                        session = existing
                    else:
                        raise running_repo.RunningSessionConflictError(
                            "Session already completed with different data"
                        )
                elif existing["status"] != "ACTIVE":
                    raise running_repo.RunningSessionConflictError(
                        "Session is not active"
                    )
                else:
                    existing = None

            if existing is None:
                # Validate GPS and calculate distance.

                result = validate_running_session(
                    request
                )

                # Save session and GPS points.

                session = running_repo.complete_session(
                    conn=conn,
                    user_id=user_id,
                    client_session_id=request.client_session_id,
                    started_at=request.started_at,
                    ended_at=request.ended_at,
                    distance_metres=result["distance_metres"],
                    duration_seconds=result["duration_seconds"],
                    total_paused_seconds=request.total_paused_seconds,
                    validation_status=result["validation_status"],
                    submission_hash=submission_hash,
                    validation_details=result["validation_details"],
                    points=result["points"],
                    route_fingerprint=result["route_fingerprint"],
                )

    if (
        session["status"] == "COMPLETED"
        and session["validation_status"] == "ACCEPTED"
        and session.get("challenge_sync_status") != "SYNCED"
    ):
        synced = sync_running_session_to_challenges(str(user_id), str(session["id"]))
        if synced is not None:
            session = synced

    return _build_response(session)


# ==========================================
# 5. Get running history
# ==========================================

def get_running_history(
    user_id,
    limit=20,
    offset=0
):

    with closing(_get_connection()) as conn:

        with conn:

            sessions = running_repo.get_running_history(
                conn,
                user_id,
                limit,
                offset
            )

            return [
                _build_response(session)
                for session in sessions
            ]


# ==========================================
# 6. Get running session details and GPS route
# ==========================================

def get_running_session_details(
    user_id,
    session_id
):

    with closing(_get_connection()) as conn:

        with conn:

            session = running_repo.get_session(
                conn,
                user_id,
                session_id
            )

            if session is None:
                return None

            points = running_repo.get_session_points(
                conn,
                user_id,
                session_id
            )

            return {
                "session": _build_response(session),
                "points": points
            }

# ==========================================
# 7. Abort running session
# ==========================================

def abort_running_session(
    user_id,
    session_id
):

    with closing(_get_connection()) as conn:

        with conn:

            session = running_repo.abort_session(
                conn=conn,
                user_id=user_id,
                session_id=session_id
            )

            if session is None:
                return None

            return _build_response(session)


def invalidate_running_session(
    *,
    session_id,
    admin_id: str,
    reason: str,
):
    """Invalidate a running session and trigger downstream challenge/reward/achievement reversal."""
    clean_reason = (reason or "").strip()
    if len(clean_reason) < 3:
        raise ValueError("Invalidation reason must be at least 3 characters")

    with closing(_get_connection()) as conn:
        with conn:
            session = running_repo.invalidate_session(
                conn,
                session_id=session_id,
                admin_id=admin_id,
                reason=clean_reason,
            )

    if session is None:
        return None

    owner_id = str(session["user_id"])
    from services.activity_adapters import revoke_running_session_challenges

    affected = revoke_running_session_challenges(
        user_id=owner_id,
        session_id=str(session["id"]),
    )

    # Record admin audit rows for affected challenges (best-effort; session audit already persisted)
    if affected:
        try:
            with closing(_get_connection()) as conn:
                with conn:
                    with conn.cursor() as cur:
                        for item in affected:
                            cur.execute(
                                """
                                INSERT INTO public.admin_challenge_audit_log
                                    (challenge_id, participant_id, actor_user_id, action, reason, details)
                                VALUES
                                    (%s::uuid, %s::uuid, %s::uuid, 'RUNNING_SESSION_INVALIDATED', %s, %s::jsonb)
                                """,
                                (
                                    item["challenge_id"],
                                    item.get("participant_id"),
                                    str(admin_id),
                                    clean_reason,
                                    json.dumps({"session_id": str(session["id"]), "status": item.get("status")}),
                                ),
                            )
        except Exception as exc:
            logger.warning("Failed to write challenge audit log for invalidated run %s: %s", session_id, exc)

    return {
        "session": _build_response(session),
        "affected_challenges": affected,
    }