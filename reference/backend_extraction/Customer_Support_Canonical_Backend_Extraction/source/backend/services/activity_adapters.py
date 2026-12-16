"""Central Activity Capability Registry and source adapters for Official Challenges V2."""

from __future__ import annotations

from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal
import logging
import os
from typing import Any
from uuid import UUID

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection
import services.official_challenge_activity as _oca_svc
from services.official_challenge_activity import (
    SourceVerifier,
    _effective_window,
    _fetch_official_participants_for_update,
    _matches_source_filter,
    _positive_value,
    _recalculate_day_progress,
    _sync_participant_completion_and_rewards,
    record_verified_official_activity,
)

logger = logging.getLogger("healthtribe.activity_adapters")


ACTIVITY_SOURCE_REGISTRY: dict[str, dict[str, Any]] = {
    "STEP_COUNT": {
        "source_type": "STEP_COUNT",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["SUM", "MAX"],
        "allowed_filter_keys": ["source"],
        "supports_reversal": True,
        "description": "Synced daily step snapshots from Health Connect or Apple HealthKit.",
    },
    "RUNNING_DISTANCE": {
        "source_type": "RUNNING_DISTANCE",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["SUM"],
        "allowed_filter_keys": [],
        "supports_reversal": True,
        "description": "Server-validated GPS running distance in metres.",
    },
    "NUTRITION_DIARY": {
        "source_type": "NUTRITION_DIARY",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": ["meal_type", "source"],
        "supports_reversal": True,
        "description": "Verified nutrition diary entries and AI meal scans.",
    },
    "WORKOUT_SESSION": {
        "source_type": "WORKOUT_SESSION",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": ["plan_id", "metric"],
        "supports_reversal": False,
        "description": "Completed transformation/workout sessions (sessions, duration, calories).",
    },
    "STORY": {
        "source_type": "STORY",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": ["audience"],
        "supports_reversal": True,
        "description": "Published community stories with optional audience filter.",
    },
    "USER_VITAL": {
        "source_type": "USER_VITAL",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTO_VERIFIED",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": ["metric_type", "source", "unit"],
        "supports_reversal": True,
        "description": "Logged health vitals filtered by metric_type, source, or unit.",
    },
    "MANUAL": {
        "source_type": "MANUAL",
        "capability_status": "INTEGRATED",
        "publishable": True,
        "verification_mode": "AUTHENTICATED_CHECKIN",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": [],
        "supports_reversal": True,
        "description": "Authenticated user check-in restricted to MANUAL activities.",
    },
    "EXTERNAL": {
        "source_type": "EXTERNAL",
        "capability_status": "CONTRACT_ONLY",
        "publishable": False,
        "verification_mode": "SIGNED_WEBHOOK_CONTRACT",
        "supported_aggregations": ["COUNT", "SUM", "MAX"],
        "allowed_filter_keys": ["provider", "metric"],
        "supports_reversal": False,
        "description": "Integration contract only; no external connector/webhook secret configured yet.",
    },
}


def get_activity_source_capabilities() -> list[dict[str, Any]]:
    return [dict(meta) for meta in ACTIVITY_SOURCE_REGISTRY.values()]


def is_source_publishable(source_type: str) -> bool:
    meta = ACTIVITY_SOURCE_REGISTRY.get(source_type)
    return bool(meta and meta.get("publishable"))


def is_running_rewards_enabled() -> bool:
    """Default False; local-only test gate permits E2E publish-to-reward verification."""
    return (
        os.environ.get("HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST") == "1"
        and os.environ.get("APP_ENV", "local").strip().lower() == "local"
    )


def validate_activity_source_config(
    *,
    source_type: str,
    aggregation: str,
    source_filter: dict[str, Any],
    target_value: Decimal,
    max_daily_steps: int,
) -> None:
    meta = ACTIVITY_SOURCE_REGISTRY.get(source_type)
    if meta is None:
        raise ValueError(f"Unsupported source_type: {source_type}")
    if aggregation not in meta["supported_aggregations"]:
        raise ValueError(
            f"{source_type} activity aggregation must be one of {meta['supported_aggregations']}"
        )

    allowed_keys = set(meta["allowed_filter_keys"])
    unsupported = set(source_filter or {}) - allowed_keys
    if unsupported:
        raise ValueError(f"Unsupported {source_type} source_filter fields: {sorted(unsupported)}")

    if source_type == "NUTRITION_DIARY" and source_filter:
        if "meal_type" in source_filter and source_filter["meal_type"] not in ("breakfast", "lunch", "dinner", "snacks"):
            raise ValueError("NUTRITION_DIARY source_filter.meal_type must be breakfast, lunch, dinner, or snacks")
        if "source" in source_filter and source_filter["source"] not in ("manual", "ai_scan", "search", "voice"):
            raise ValueError("NUTRITION_DIARY source_filter.source must be manual, ai_scan, search, or voice")
    elif source_type == "STEP_COUNT":
        if target_value != target_value.to_integral_value():
            raise ValueError("STEP_COUNT target_value must be a whole integer")
        if int(target_value) > max_daily_steps:
            raise ValueError(f"STEP_COUNT target_value exceeds maximum of {max_daily_steps}")
        if source_filter and "source" in source_filter and source_filter["source"] not in ("HEALTH_CONNECT", "APPLE_HEALTHKIT"):
            raise ValueError("STEP_COUNT source_filter.source must be HEALTH_CONNECT or APPLE_HEALTHKIT")
    elif source_type == "WORKOUT_SESSION" and source_filter:
        if "plan_id" in source_filter:
            try:
                UUID(str(source_filter["plan_id"]))
            except (ValueError, TypeError) as exc:
                raise ValueError("WORKOUT_SESSION source_filter.plan_id must be a valid UUID") from exc
        if "metric" in source_filter and source_filter["metric"] not in ("sessions", "duration_minutes", "duration_seconds", "calories_burned"):
            raise ValueError("WORKOUT_SESSION source_filter.metric must be sessions, duration_minutes, duration_seconds, or calories_burned")
    elif source_type == "STORY" and source_filter:
        if "audience" in source_filter and source_filter["audience"] not in ("friends", "discover", "challenges"):
            raise ValueError("STORY source_filter.audience must be friends, discover, or challenges")
    elif source_type == "USER_VITAL" and source_filter:
        for key in ("metric_type", "source", "unit"):
            if key in source_filter and (not isinstance(source_filter[key], str) or not source_filter[key].strip()):
                raise ValueError(f"USER_VITAL source_filter.{key} must be a non-empty string")


def _reconcile_verified_event_across_challenges(
    *,
    user_id: str,
    source_type: str,
    source_reference_id: str,
    load_evidence,
    value_for_activity=None,
) -> list[dict[str, Any]]:
    """Shared multi-challenge transactional ingestion for verified source events."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return []

    conn = _get_connection()
    summaries: list[dict[str, Any]] = []
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                evidence = load_evidence(cur, linked_ids, source_reference_id)
                if not evidence:
                    return []
                owner_id = str(evidence["user_id"])
                if owner_id not in linked_ids:
                    return []
                event_at = evidence["event_at"]
                if not isinstance(event_at, datetime) or event_at.tzinfo is None:
                    raise ValueError("Verified event_at must be timezone-aware")
                if event_at > _oca_svc.current_utc_now():
                    return []

                target_challenge_id = evidence.get("challenge_id")
                participants = _fetch_official_participants_for_update(cur, linked_ids)
                for p in participants:
                    if target_challenge_id and str(p["challenge_id"]) != str(target_challenge_id):
                        continue
                    start, end, tz = _effective_window(p)
                    if not (start <= event_at < end):
                        continue
                    activity_date = event_at.astimezone(tz).date()
                    if activity_date > _oca_svc.current_utc_now().astimezone(tz).date():
                        continue

                    cur.execute(
                        """
                        SELECT id::text AS id, activity_code, source_type,
                               source_filter, target_value, aggregation,
                               is_required, is_active
                          FROM public.challenge_activities
                         WHERE challenge_id = %s::uuid
                           AND config_version_id = %s::uuid
                           AND source_type = %s
                           AND is_active = TRUE
                         ORDER BY sort_order ASC, activity_code ASC
                        """,
                        (p["challenge_id"], p["config_version_id"], source_type),
                    )
                    activities = [dict(row) for row in cur.fetchall()]
                    if not activities:
                        continue

                    metadata = dict(evidence.get("metadata") or {})
                    matched_any = False
                    for act in activities:
                        match_filter = {
                            k: v for k, v in (act["source_filter"] or {}).items()
                            if not (source_type == "WORKOUT_SESSION" and k == "metric")
                        }
                        if not _matches_source_filter(match_filter, metadata):
                            continue
                        val = (
                            value_for_activity(act, evidence)
                            if value_for_activity is not None
                            else evidence["completed_value"]
                        )
                        completed_val = _positive_value(val)
                        cur.execute(
                            """
                            INSERT INTO public.challenge_activity_logs
                                (participant_id, challenge_id, config_version_id,
                                 activity_id, activity_date, event_at, source_type,
                                 source_reference_id, completed_value, status, metadata)
                            VALUES
                                (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s,
                                 %s, %s, %s, %s, 'COMPLETED', %s)
                            ON CONFLICT
                                (participant_id, activity_id, source_type, source_reference_id)
                            DO NOTHING
                            """,
                            (
                                p["participant_id"],
                                p["challenge_id"],
                                p["config_version_id"],
                                act["id"],
                                activity_date,
                                event_at,
                                source_type,
                                source_reference_id,
                                completed_val,
                                Json(metadata),
                            ),
                        )
                        matched_any = True

                    if matched_any:
                        daily_progress = _recalculate_day_progress(cur, p, tz, activity_date)
                        completion_summary = _sync_participant_completion_and_rewards(cur, p, tz)
                        summaries.append(
                            {
                                "challenge_id": p["challenge_id"],
                                "participant_id": p["participant_id"],
                                "activity_date": activity_date.isoformat(),
                                "daily_progress": daily_progress,
                                **completion_summary,
                            }
                        )
    finally:
        conn.close()
    from services.achievement_engine import trigger_automatic_achievement_evaluation
    trigger_automatic_achievement_evaluation(
        user_id,
        event_type="ACTIVITY_SYNC",
        source_type=source_type,
    )
    return summaries


def _revoke_verified_event_across_challenges(
    *,
    user_id: str,
    source_type: str,
    source_reference_id: str,
    challenge_id: str | None = None,
) -> list[dict[str, Any]]:
    """Revoke matching logs under REVERSE policy and recalculate affected days."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return []

    conn = _get_connection()
    summaries: list[dict[str, Any]] = []
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                participants = _fetch_official_participants_for_update(cur, linked_ids)
                for p in participants:
                    if challenge_id and p["challenge_id"] != str(challenge_id):
                        continue
                    if (p.get("activity_reversal_policy") or "RETAIN") != "REVERSE":
                        continue
                    cur.execute(
                        """
                        UPDATE public.challenge_activity_logs
                           SET status = 'REVOKED',
                               updated_at = NOW()
                         WHERE participant_id = %s::uuid
                           AND challenge_id = %s::uuid
                           AND config_version_id = %s::uuid
                           AND source_type = %s
                           AND source_reference_id = %s
                           AND status = 'COMPLETED'
                        RETURNING activity_date
                        """,
                        (
                            p["participant_id"],
                            p["challenge_id"],
                            p["config_version_id"],
                            source_type,
                            source_reference_id,
                        ),
                    )
                    affected_dates = sorted({row["activity_date"] for row in cur.fetchall()})
                    if not affected_dates:
                        continue
                    _, _, tz = _effective_window(p)
                    for adate in affected_dates:
                        _recalculate_day_progress(cur, p, tz, adate)
                    completion_summary = _sync_participant_completion_and_rewards(cur, p, tz)
                    summaries.append(
                        {
                            "challenge_id": p["challenge_id"],
                            "participant_id": p["participant_id"],
                            **completion_summary,
                        }
                    )
    finally:
        conn.close()
    from services.achievement_engine import trigger_automatic_achievement_evaluation
    trigger_automatic_achievement_evaluation(
        user_id,
        event_type="ACTIVITY_REVOKE",
        source_type=source_type,
    )
    return summaries


def reconcile_workout_session_challenges(*, user_id: str, session_id: str) -> list[dict[str, Any]]:
    def _load(cur, linked_ids: list[str], ref_id: str):
        cur.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id, plan_id::text AS plan_id,
                   status, completed_at, duration_seconds, calories_burned
              FROM public.workout_sessions
             WHERE id = %s::uuid
               AND user_id = ANY(%s::uuid[])
               AND status = 'COMPLETED'
               AND completed_at IS NOT NULL
             LIMIT 1
            """,
            (session_id, linked_ids),
        )
        row = cur.fetchone()
        if row is None:
            return None
        meta: dict[str, Any] = {"session_id": row["id"]}
        if row["plan_id"]:
            meta["plan_id"] = row["plan_id"]
        return {
            "user_id": row["user_id"],
            "event_at": row["completed_at"],
            "completed_value": Decimal("1"),
            "metadata": meta,
            "duration_seconds": row["duration_seconds"] or 0,
            "calories_burned": row["calories_burned"] or Decimal("0"),
        }

    def _value(act: dict[str, Any], ev: dict[str, Any]) -> Decimal:
        metric = (act.get("source_filter") or {}).get("metric")
        if act["aggregation"] == "COUNT" or metric == "sessions":
            return Decimal("1")
        if metric == "duration_seconds":
            return Decimal(str(ev["duration_seconds"]))
        if metric == "calories_burned":
            return Decimal(str(ev["calories_burned"]))
        if metric == "duration_minutes":
            return Decimal(str(ev["duration_seconds"])) / Decimal("60")
        return Decimal("1")

    return _reconcile_verified_event_across_challenges(
        user_id=user_id,
        source_type="WORKOUT_SESSION",
        source_reference_id=f"workout:{session_id}",
        load_evidence=_load,
        value_for_activity=_value,
    )


def reconcile_story_challenges(
    *,
    user_id: str,
    story_id: str,
    challenge_id: str | None = None,
) -> list[dict[str, Any]]:
    def _load(cur, linked_ids: list[str], ref_id: str):
        cur.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id, audience, created_at
              FROM public.stories
             WHERE id = %s::uuid
               AND user_id = ANY(%s::uuid[])
               AND deleted_at IS NULL
             LIMIT 1
            """,
            (story_id, linked_ids),
        )
        row = cur.fetchone()
        if row is None:
            return None
        selected_challenge_id = challenge_id
        metadata = {"story_id": row["id"], "audience": row["audience"]}
        if selected_challenge_id:
            metadata["challenge_id"] = str(selected_challenge_id)
        return {
            "user_id": row["user_id"],
            "event_at": row["created_at"],
            "completed_value": Decimal("1"),
            "challenge_id": selected_challenge_id,
            "metadata": metadata,
        }

    return _reconcile_verified_event_across_challenges(
        user_id=user_id,
        source_type="STORY",
        source_reference_id=f"story:{story_id}",
        load_evidence=lambda cur, ids, _ref: _load(cur, ids, story_id),
    )


def revoke_story_challenges(*, user_id: str, story_id: str) -> list[dict[str, Any]]:
    return _revoke_verified_event_across_challenges(
        user_id=user_id,
        source_type="STORY",
        source_reference_id=f"story:{story_id}",
    )


def reconcile_user_vital_challenges(*, user_id: str, vital_id: str) -> list[dict[str, Any]]:
    def _load(cur, linked_ids: list[str], _ref_id: str):
        cur.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id,
                   metric_type, value, unit, source, recorded_at
              FROM public.user_vitals
             WHERE id = %s::uuid
               AND user_id = ANY(%s::uuid[])
             LIMIT 1
            """,
            (vital_id, linked_ids),
        )
        row = cur.fetchone()
        if row is None:
            return None
        return {
            "user_id": row["user_id"],
            "event_at": row["recorded_at"],
            "completed_value": Decimal(str(row["value"])),
            "metadata": {
                "vital_id": row["id"],
                "metric_type": row["metric_type"],
                "unit": row["unit"],
                "source": row["source"],
            },
        }

    def _value(act: dict[str, Any], ev: dict[str, Any]) -> Decimal:
        return Decimal("1") if act["aggregation"] == "COUNT" else ev["completed_value"]

    return _reconcile_verified_event_across_challenges(
        user_id=user_id,
        source_type="USER_VITAL",
        source_reference_id=f"vital:{vital_id}",
        load_evidence=_load,
        value_for_activity=_value,
    )


def revoke_user_vital_challenges(*, user_id: str, vital_id: str) -> list[dict[str, Any]]:
    return _revoke_verified_event_across_challenges(
        user_id=user_id,
        source_type="USER_VITAL",
        source_reference_id=f"vital:{vital_id}",
    )


def submit_manual_official_check_in(
    *,
    challenge_id: str,
    user_id: str,
    activity_code: str,
    activity_date: date | None = None,
    value: Decimal = Decimal("1"),
    idempotency_key: str | None = None,
) -> dict[str, Any]:
    """Authenticated user check-in strictly for MANUAL activities."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone, c.timezone AS challenge_timezone,
                       c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at,
                       cv.duration_days,
                       ca.source_type
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv
                    ON cv.id = p.config_version_id
                   AND cv.challenge_id = p.challenge_id
                  JOIN public.challenge_activities ca
                    ON ca.config_version_id = p.config_version_id
                   AND ca.challenge_id = p.challenge_id
                   AND ca.activity_code = %s
                   AND ca.is_active = TRUE
                 WHERE p.challenge_id = %s::uuid
                   AND p.user_id = ANY(%s::uuid[])
                   AND p.status IN ('ACTIVE', 'COMPLETED')
                 ORDER BY CASE WHEN p.status = 'ACTIVE' THEN 0 ELSE 1 END,
                          p.joined_at DESC
                 LIMIT 1
                """,
                (activity_code, challenge_id, linked_ids),
            )
            row = cur.fetchone()
    finally:
        conn.close()

    if row is None:
        raise ValueError("Active enrollment or activity not found")
    if row["source_type"] != "MANUAL":
        raise PermissionError("Manual check-in cannot satisfy auto-verified activities")

    start, end, tz = _effective_window(row)
    now_utc = _oca_svc.current_utc_now()
    today_local = now_utc.astimezone(tz).date()
    target_date = activity_date or today_local
    first_day = start.astimezone(tz).date()
    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
    if target_date > today_local:
        raise ValueError("Future check-ins are not allowed")
    if not (first_day <= target_date <= last_day):
        raise ValueError("Check-in date is outside challenge participation window")

    if target_date == today_local:
        event_at = max(start, min(now_utc, end - timedelta(microseconds=1)))
    else:
        noon_local = datetime.combine(target_date, time(12, 0), tzinfo=tz)
        event_at = max(start, min(noon_local.astimezone(timezone.utc), end - timedelta(microseconds=1)))

    suffix = f":{idempotency_key.strip()}" if idempotency_key and idempotency_key.strip() else ""
    sref = f"manual:{target_date.isoformat()}{suffix}"

    def _verify(_cur, uid: str, ref_id: str) -> dict[str, Any]:
        return {
            "user_id": uid,
            "source_reference_id": ref_id,
            "source_type": "MANUAL",
            "status": "COMPLETED",
            "event_at": event_at,
            "completed_value": _positive_value(value),
            "metadata": {"check_in_date": target_date.isoformat()},
        }

    return record_verified_official_activity(
        challenge_id=challenge_id,
        user_id=user_id,
        activity_code=activity_code,
        source_reference_id=sref,
        verify_source=_verify,
    )


def revoke_manual_official_check_in(
    *,
    challenge_id: str,
    user_id: str,
    activity_date: date,
    idempotency_key: str | None = None,
) -> list[dict[str, Any]]:
    suffix = f":{idempotency_key.strip()}" if idempotency_key and idempotency_key.strip() else ""
    sref = f"manual:{activity_date.isoformat()}{suffix}"
    return _revoke_verified_event_across_challenges(
        user_id=user_id,
        source_type="MANUAL",
        source_reference_id=sref,
        challenge_id=challenge_id,
    )


def reconcile_running_session_challenges(
    *,
    user_id: str,
    session_id: str,
) -> list[dict[str, Any]]:
    """Reconcile one accepted running session across all eligible RUNNING_DISTANCE challenges."""

    def _load(cur, linked_ids: list[str], _ref: str) -> dict[str, Any] | None:
        cur.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id,
                   client_session_id::text AS client_session_id,
                   started_at, ended_at, distance_metres, duration_seconds
              FROM public.running_sessions
             WHERE id = %s::uuid
               AND user_id = ANY(%s::uuid[])
               AND status = 'COMPLETED'
               AND validation_status = 'ACCEPTED'
               AND distance_metres > 0
               AND ended_at IS NOT NULL
             LIMIT 1
            """,
            (str(session_id), linked_ids),
        )
        row = cur.fetchone()
        if not row:
            return None
        now_utc = _oca_svc.current_utc_now()
        event_at = row["ended_at"] if row["ended_at"] <= now_utc else now_utc
        return {
            "user_id": row["user_id"],
            "event_at": event_at,
            "completed_value": Decimal(str(row["distance_metres"])),
            "metadata": {
                "session_id": row["id"],
                "client_session_id": row["client_session_id"],
                "started_at": row["started_at"].isoformat(),
                "ended_at": row["ended_at"].isoformat(),
                "distance_metres": float(row["distance_metres"]),
                "duration_seconds": int(row["duration_seconds"] or 0),
            },
        }

    return _reconcile_verified_event_across_challenges(
        user_id=user_id,
        source_type="RUNNING_DISTANCE",
        source_reference_id=f"run:{session_id}",
        load_evidence=_load,
    )


def revoke_running_session_challenges(
    *,
    user_id: str,
    session_id: str,
) -> list[dict[str, Any]]:
    """Revoke challenge logs and re-evaluate rewards/achievements for an invalidated run."""
    return _revoke_verified_event_across_challenges(
        user_id=user_id,
        source_type="RUNNING_DISTANCE",
        source_reference_id=f"run:{session_id}",
    )


def record_external_official_activity(
    *,
    challenge_id: str,
    user_id: str,
    activity_code: str,
    source_reference_id: str,
    verify_source: SourceVerifier,
) -> dict[str, Any]:
    """Integration contract for EXTERNAL activity sources (requires trusted SourceVerifier)."""
    return record_verified_official_activity(
        challenge_id=challenge_id,
        user_id=user_id,
        activity_code=activity_code,
        source_reference_id=source_reference_id,
        verify_source=verify_source,
    )
