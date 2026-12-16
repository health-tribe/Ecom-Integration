"""Internal-only, source-verified Official Challenge activity ingestion.

This module is not an HTTP endpoint. A trusted source adapter must first
look up the authoritative event and establish ownership.
"""

from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal, InvalidOperation
import logging
from typing import Any, Callable
from zoneinfo import ZoneInfo

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection
from services.universal_challenge_engine import evaluate_activities
from services.universal_completion_rules import (
    evaluate_completion_rule,
    evaluate_daily_condition,
    evaluate_rule_progress,
    extract_daily_condition,
)
from services.universal_freeze_engine import calculate_protected_streak

logger = logging.getLogger("healthtribe.official_challenges")

# Signature: (same_transaction_cursor, canonical_user_id, source_reference_id)
# -> verified evidence from the authoritative source, or None.
SourceVerifier = Callable[[Any, str, str], dict[str, Any] | None]


def current_utc_now() -> datetime:
    """Return current UTC timestamp (single hook for controlled time simulation)."""
    return datetime.now(timezone.utc)


def _day_activity_codes(rule: dict[str, Any]) -> set[str]:
    """Collect activities explicitly evaluated on a DAY period."""
    codes: set[str] = set()

    def visit(node: Any) -> None:
        if not isinstance(node, dict):
            return
        if node.get("op") == "ACTIVITY" and node.get("period") == "DAY":
            codes.add(node["activity_code"])
        for child in node.get("rules", []):
            visit(child)
        if "condition" in node:
            visit(node["condition"])

    visit(rule)
    return codes


def _effective_window(participant: dict[str, Any]) -> tuple[datetime, datetime, ZoneInfo]:
    tz = ZoneInfo(participant["timezone"] or participant["challenge_timezone"])
    joined_at = participant["joined_at"]
    if joined_at is None or joined_at.tzinfo is None:
        raise ValueError("Enrollment joined_at must be timezone-aware")

    # A configured cycle start (if present) cannot permit pre-join events.
    start = max(joined_at, participant["cycle_started_at"] or joined_at)
    if participant["challenge_starts_at"] is not None:
        start = max(start, participant["challenge_starts_at"])

    # Backwards-compatible fallback for enrollments whose cycle dates were not set.
    # Duration uses local calendar days, not 24-hour rolling periods.
    local_start_day = start.astimezone(tz).date()
    default_end = datetime.combine(
        local_start_day + timedelta(days=participant["duration_days"]),
        time.min,
        tzinfo=tz,
    )
    end = participant["cycle_ends_at"] or default_end
    if participant["challenge_ends_at"] is not None:
        end = min(end, participant["challenge_ends_at"])
    if end <= start:
        raise ValueError("Challenge participation window is empty")
    return start, end, tz


def _positive_value(value: Any) -> Decimal:
    if value is None or isinstance(value, bool):
        raise ValueError("Invalid source event quantity")
    try:
        number = Decimal(str(value))
    except (InvalidOperation, ValueError, TypeError) as exc:
        raise ValueError("Invalid source event quantity") from exc
    if not number.is_finite() or number <= 0:
        raise ValueError("Source event quantity must be positive and finite")
    return number



def _sync_daily_streak_snapshots(cur, participant, tz):
    """Persist daily streak snapshots within the activity transaction."""
    from datetime import datetime, timedelta
    from services.universal_freeze_engine import calculate_protected_streak

    start, end, _ = _effective_window(participant)
    first_day = start.astimezone(tz).date()
    last_day = (
        end.astimezone(tz) - timedelta(microseconds=1)
    ).date()
    now_local = current_utc_now().astimezone(tz)

    cur.execute("""
        SELECT id, activity_date, is_completed,
               current_streak, longest_streak
        FROM public.challenge_daily_progress
        WHERE participant_id = %s::uuid
          AND challenge_id = %s::uuid
          AND config_version_id = %s::uuid
          AND activity_date BETWEEN %s AND %s
        ORDER BY activity_date
        FOR UPDATE
    """, (
        participant["participant_id"],
        participant["challenge_id"],
        participant["config_version_id"],
        first_day,
        last_day
    ))

    rows = cur.fetchall()
    periods = {
        row["activity_date"].isoformat(): bool(row["is_completed"])
        for row in rows
    }

    # Read approved recoveries. Missing periods remain incomplete.
    cur.execute("""
        SELECT missed_period_start
        FROM public.challenge_streak_recoveries
        WHERE participant_id = %s::uuid
          AND challenge_id = %s::uuid
          AND period = 'DAY'
          AND status = 'APPLIED'
          AND missed_period_start BETWEEN %s AND %s
    """, (
        participant["participant_id"],
        participant["challenge_id"],
        first_day,
        last_day
    ))

    protected = {
        record["missed_period_start"].isoformat()
        for record in cur.fetchall()
    }

    # Verified completion takes precedence over protection.
    # Recovery ledger remains unchanged for audit purposes.
    effective_protected = {
        key for key in protected
        if not periods.get(key, False)
    }

    for row in rows:
        day = row["activity_date"]
        closed = day < now_local.date() or now_local >= end

        stats = calculate_protected_streak(
            periods,
            effective_protected,
            period="DAY",
            start_day=first_day,
            as_of_day=day + timedelta(days=1) if closed else day,
            last_day=day if closed else last_day,
            resets_streak_on_miss=bool((participant.get("rules") or {}).get("resets_streak_on_miss", True)),
        )

        current = stats["current_streak"]
        longest = stats["longest_streak"]

        if (
            row["current_streak"],
            row["longest_streak"]
        ) != (current, longest):
            cur.execute("""
                UPDATE public.challenge_daily_progress
                SET current_streak = %s,
                    longest_streak = %s,
                    updated_at = NOW()
                WHERE id = %s
            """, (current, longest, row["id"]))


def _matches_source_filter(source_filter: dict[str, Any] | None, metadata: dict[str, Any]) -> bool:
    """Strictly match every configured filter key against verified metadata."""
    if not source_filter:
        return True
    for key, required_value in source_filter.items():
        if key not in metadata or metadata.get(key) != required_value:
            return False
    return True


def _recalculate_day_progress(
    cur,
    participant: dict[str, Any],
    tz: ZoneInfo,
    activity_date: date,
) -> dict[str, Any] | None:
    """Recompute and persist challenge_daily_progress for one local date."""
    challenge_id = participant["challenge_id"]
    config_version_id = participant["config_version_id"]
    rules = participant["rules"] or {}

    cur.execute(
        """
        SELECT id::text AS id, activity_code, target_value,
               aggregation, is_required, is_active
          FROM public.challenge_activities
         WHERE challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND is_active = TRUE
        """,
        (challenge_id, config_version_id),
    )
    active_activities = [dict(row) for row in cur.fetchall()]
    daily_condition = extract_daily_condition(rules, active_activities)
    if not daily_condition or not active_activities:
        return None

    cur.execute(
        """
        SELECT activity_id::text AS activity_id,
               completed_value, status
          FROM public.challenge_activity_logs
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND activity_date = %s
        """,
        (participant["participant_id"], challenge_id, config_version_id, activity_date),
    )
    ev = evaluate_activities(active_activities, [dict(row) for row in cur.fetchall()])
    day_snapshot = {item["activity_code"]: bool(item["is_completed"]) for item in ev["activities"]}
    is_completed, completed_count, required_count = evaluate_daily_condition(
        daily_condition, day_snapshot, activity_date
    )

    cur.execute(
        """
        INSERT INTO public.challenge_daily_progress
            (participant_id, challenge_id, config_version_id,
             activity_date, completed_activities,
             required_activities, is_completed, completed_at)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s,
                %s, CASE WHEN %s THEN NOW() ELSE NULL END)
        ON CONFLICT
            (participant_id, challenge_id, config_version_id,
             activity_date)
        DO UPDATE SET
            completed_activities = EXCLUDED.completed_activities,
            required_activities = EXCLUDED.required_activities,
            is_completed = EXCLUDED.is_completed,
            completed_at = CASE
                WHEN NOT EXCLUDED.is_completed THEN NULL
                ELSE COALESCE(
                    challenge_daily_progress.completed_at,
                    EXCLUDED.completed_at
                )
            END,
            updated_at = NOW()
        """,
        (
            participant["participant_id"],
            challenge_id,
            config_version_id,
            activity_date,
            completed_count,
            required_count,
            is_completed,
            is_completed,
        ),
    )

    _sync_daily_streak_snapshots(cur, participant, tz)
    return {
        "required_activities": required_count,
        "completed_activities": completed_count,
        "is_completed": is_completed,
        "activities": ev["activities"],
    }


def _sync_participant_completion_and_rewards(
    cur,
    participant: dict[str, Any],
    tz: ZoneInfo,
) -> dict[str, Any]:
    """Evaluate completion rules, update participant progress/status, and sync rewards."""
    challenge_id = participant["challenge_id"]
    participant_id = participant["participant_id"]
    config_version_id = participant["config_version_id"]
    user_id = participant["user_id"]
    rules = participant["rules"] or {}
    completion_mode = participant.get("completion_mode") or "STREAK"
    reversal_policy = participant.get("activity_reversal_policy") or "RETAIN"
    duration_days = int(participant["duration_days"])

    start, end, _ = _effective_window(participant)
    first_day = start.astimezone(tz).date()
    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
    today_local = current_utc_now().astimezone(tz).date()
    as_of_day = min(today_local, last_day)

    cur.execute(
        """
        SELECT id::text AS id, activity_code, target_value,
               aggregation, is_required, is_active
          FROM public.challenge_activities
         WHERE challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND is_active = TRUE
        """,
        (challenge_id, config_version_id),
    )
    active_activities = [dict(row) for row in cur.fetchall()]

    cur.execute(
        """
        SELECT activity_id::text AS activity_id, activity_date,
               completed_value, status
          FROM public.challenge_activity_logs
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND activity_date BETWEEN %s AND %s
           AND status = 'COMPLETED'
        """,
        (participant_id, challenge_id, config_version_id, first_day, last_day),
    )
    completed_logs = [dict(row) for row in cur.fetchall()]

    logs_by_day: dict[date, list[dict[str, Any]]] = defaultdict(list)
    logs_by_week: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for row in completed_logs:
        d = row["activity_date"]
        logs_by_day[d].append(row)
        yr, wk, _ = d.isocalendar()
        logs_by_week[f"{yr}-W{wk:02d}"].append(row)

    day_snapshots: dict[str, dict[str, bool]] = {}
    day_activity_completed: dict[tuple[str, str], bool] = {}
    activity_progress: dict[tuple[str, str], float] = {}
    as_of_iso = as_of_day.isoformat()
    as_of_wk_yr, as_of_wk_num, _ = as_of_day.isocalendar()
    as_of_week_key = f"{as_of_wk_yr}-W{as_of_wk_num:02d}"

    for d, day_logs in logs_by_day.items():
        ev = evaluate_activities(active_activities, day_logs)
        d_iso = d.isoformat()
        day_snapshots[d_iso] = {
            item["activity_code"]: bool(item["is_completed"])
            for item in ev["activities"]
        }
        if d_iso == as_of_iso:
            for item in ev["activities"]:
                t_val = Decimal(item["target_value"])
                if t_val > 0:
                    activity_progress[("DAY", item["activity_code"])] = min(
                        1.0, float(Decimal(item["measured_value"]) / t_val)
                    )
        for act in active_activities:
            for item in ev["activities"]:
                if item["activity_code"] == act["activity_code"] and item["is_completed"]:
                    day_activity_completed[(d_iso, act["id"])] = True

    week_snapshots: dict[str, dict[str, bool]] = {}
    for wk_key, wk_logs in logs_by_week.items():
        ev = evaluate_activities(active_activities, wk_logs)
        week_snapshots[wk_key] = {
            item["activity_code"]: bool(item["is_completed"])
            for item in ev["activities"]
        }
        if wk_key == as_of_week_key:
            for item in ev["activities"]:
                t_val = Decimal(item["target_value"])
                if t_val > 0:
                    activity_progress[("WEEK", item["activity_code"])] = min(
                        1.0, float(Decimal(item["measured_value"]) / t_val)
                    )

    challenge_ev = evaluate_activities(active_activities, completed_logs) if (completed_logs and active_activities) else None
    challenge_snapshot = (
        {item["activity_code"]: bool(item["is_completed"]) for item in challenge_ev["activities"]}
        if challenge_ev
        else {}
    )
    if challenge_ev:
        for item in challenge_ev["activities"]:
            t_val = Decimal(item["target_value"])
            if t_val > 0:
                activity_progress[("CHALLENGE", item["activity_code"])] = min(
                    1.0, float(Decimal(item["measured_value"]) / t_val)
                )

    snapshots = {
        "DAY": day_snapshots,
        "WEEK": week_snapshots,
        "CHALLENGE": challenge_snapshot,
    }

    cur.execute(
        """
        SELECT activity_date, is_completed
          FROM public.challenge_daily_progress
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND activity_date BETWEEN %s AND %s
        """,
        (participant_id, challenge_id, config_version_id, first_day, last_day),
    )
    daily_completed_map = {
        row["activity_date"].isoformat(): bool(row["is_completed"])
        for row in cur.fetchall()
    }

    from services.universal_freeze_engine import (
        apply_automatic_streak_protection,
        grant_milestone_freezes,
        has_open_recovery_window,
        refund_unnecessary_recoveries,
    )

    refund_unnecessary_recoveries(cur, participant, daily_completed_map)
    apply_automatic_streak_protection(cur, participant, tz, daily_completed_map)

    cur.execute(
        """
        SELECT missed_period_start
          FROM public.challenge_streak_recoveries
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND period = 'DAY'
           AND status = 'APPLIED'
           AND missed_period_start BETWEEN %s AND %s
        """,
        (participant_id, challenge_id, first_day, last_day),
    )
    protected = {
        row["missed_period_start"].isoformat()
        for row in cur.fetchall()
        if not daily_completed_map.get(row["missed_period_start"].isoformat(), False)
    }

    resets_streak = bool(rules.get("resets_streak_on_miss", True))
    streak_stats = calculate_protected_streak(
        daily_completed_map,
        protected,
        period="DAY",
        start_day=first_day,
        as_of_day=today_local,
        last_day=last_day,
        resets_streak_on_miss=resets_streak,
    )
    recovery_policy = rules.get("streak_recovery") or {}
    qualifies_completion = bool(recovery_policy.get("qualifies_for_completion", True))
    qualifies_milestones = bool(recovery_policy.get("qualifies_for_milestones", True))

    unprotected_stats = (
        streak_stats
        if (qualifies_completion and qualifies_milestones)
        else calculate_protected_streak(
            daily_completed_map,
            set(),
            period="DAY",
            start_day=first_day,
            as_of_day=today_local,
            last_day=last_day,
            resets_streak_on_miss=resets_streak,
        )
    )

    completed_days = streak_stats["completed_periods"]
    longest_streak = streak_stats["longest_streak"]
    current_streak = streak_stats["current_streak"]
    missed_days = streak_stats["missed_periods"]

    grant_milestone_freezes(cur, participant, current_streak)

    if rules.get("completion_rule"):
        eval_res = evaluate_completion_rule(
            rules["completion_rule"], snapshots, as_of_day=as_of_day
        )
        challenge_completed = bool(eval_res["is_completed"])
        if not qualifies_completion and protected and completion_mode == "STREAK":
            req_streak = int(rules.get("required_streak_days") or duration_days)
            challenge_completed = unprotected_stats["longest_streak"] >= req_streak
        rule_prog = evaluate_rule_progress(
            rules["completion_rule"],
            snapshots,
            activity_progress,
            as_of_day=as_of_day,
        )
    elif completion_mode == "STREAK":
        req_streak = int(rules.get("required_streak_days") or duration_days)
        eval_longest = longest_streak if qualifies_completion else unprotected_stats["longest_streak"]
        challenge_completed = eval_longest >= req_streak
        rule_prog = min(1.0, eval_longest / max(1, req_streak))
    else:
        req_days = int(rules.get("minimum_completed_days") or duration_days)
        challenge_completed = completed_days >= req_days
        rule_prog = min(1.0, completed_days / max(1, req_days))

    if challenge_completed:
        progress_float = 1.0
    elif rule_prog <= 0:
        progress_float = 0.0
    else:
        progress_float = min(0.9999, round(rule_prog, 4))

    now_utc = current_utc_now()
    expired = now_utc >= end
    terminates_on_miss = bool(rules.get("terminates_on_miss", False))
    recovery_open = has_open_recovery_window(participant, daily_completed_map, protected, tz)

    current_status = participant.get("status") or "ACTIVE"
    if current_status == "ABORTED":
        new_status = "ABORTED"
    elif current_status == "FAILED":
        new_status = "FAILED"
    elif challenge_completed:
        new_status = "COMPLETED"
    elif current_status == "COMPLETED" and reversal_policy == "RETAIN":
        new_status = "COMPLETED"
    elif (terminates_on_miss and missed_days > 0 and not recovery_open) or expired:
        new_status = "FAILED"
    else:
        new_status = "ACTIVE"

    cur.execute(
        """
        UPDATE public.challenge_participants
           SET progress = %s,
               status = %s
         WHERE id = %s::uuid
           AND challenge_id = %s::uuid
        """,
        (progress_float, new_status, participant_id, challenge_id),
    )

    from services.reward_engine import sync_participant_rewards
    sync_participant_rewards(
        cur,
        participant=participant,
        active_activities=active_activities,
        completed_logs=completed_logs,
        daily_completed_map=daily_completed_map,
        completed_days=completed_days,
        longest_streak=longest_streak if qualifies_milestones else unprotected_stats["longest_streak"],
        challenge_completed=challenge_completed,
        reversal_policy=reversal_policy,
        as_of_day=as_of_day,
    )

    return {
        "status": new_status,
        "progress": progress_float,
        "completed_days": completed_days,
        "current_streak": current_streak,
        "longest_streak": longest_streak,
        "challenge_completed": challenge_completed,
    }


def _load_verified_nutrition_entries_for_day(
    cur,
    *,
    linked_user_ids: list[str],
    target_date: date,
    tz: ZoneInfo,
    start: datetime,
    end: datetime,
    known_inferences: dict[str, dict[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    """Load authoritative nutrition_diary rows for target_date with scan provenance."""
    now_local = current_utc_now().astimezone(tz)
    if target_date > now_local.date():
        return []

    cur.execute(
        """
        SELECT nd.id::text AS diary_entry_id,
               nd.user_id::text AS user_id,
               nd.date AS entry_date,
               nd.meal_type,
               nd.source,
               nd.image_url,
               nd.created_at,
               ue.inference_id::text AS inference_id,
               ai.original_inference_id::text AS original_inference_id,
               ai.inference_type,
               ai.status AS inference_status,
               ai.created_at AS inference_created_at
          FROM public.nutrition_diary nd
          LEFT JOIN LATERAL (
              SELECT inference_id
                FROM public.user_events
               WHERE entity_type = 'nutrition_diary'
                 AND entity_id = nd.id::text
                 AND event_type = 'nutrition.meal.logged'
                 AND inference_id IS NOT NULL
               ORDER BY created_at DESC
               LIMIT 1
          ) ue ON TRUE
          LEFT JOIN public.ai_inferences ai
            ON ai.id = ue.inference_id
           AND ai.user_id = ANY(%s::uuid[])
         WHERE nd.user_id = ANY(%s::uuid[])
           AND (
               nd.date = %s
               OR (
                   nd.date = (nd.created_at AT TIME ZONE 'UTC')::date
                   AND (nd.created_at AT TIME ZONE %s)::date = %s
               )
           )
         ORDER BY nd.created_at ASC, nd.id ASC
        """,
        (linked_user_ids, linked_user_ids, target_date, str(tz), target_date),
    )

    verified: list[dict[str, Any]] = []
    for row in cur.fetchall():
        created_at = row["created_at"]
        if created_at is None or created_at.tzinfo is None:
            continue
        if not (start <= created_at < end):
            continue

        created_local_date = created_at.astimezone(tz).date()
        raw_source = row["source"] or "manual"

        if raw_source == "ai_scan":
            inf_id = row["inference_id"]
            orig_inf_id = row["original_inference_id"]
            inf_type = row["inference_type"]
            inf_status = row["inference_status"]
            ai_created = row["inference_created_at"]

            # Fallback to server-verified inference from current request if user_events insert failed.
            if inf_id is None and known_inferences and row["diary_entry_id"] in known_inferences:
                fb = known_inferences[row["diary_entry_id"]]
                inf_id = fb.get("id") and str(fb["id"])
                orig_inf_id = fb.get("original_inference_id") and str(fb["original_inference_id"])
                inf_type = fb.get("inference_type")
                inf_status = fb.get("status")
                raw_ai_created = fb.get("created_at")
                if isinstance(raw_ai_created, str):
                    ai_created = datetime.fromisoformat(raw_ai_created.replace("Z", "+00:00"))
                elif isinstance(raw_ai_created, datetime):
                    ai_created = raw_ai_created
                if inf_id and inf_type == "nutrition_image" and inf_status == "completed":
                    cur.execute(
                        """
                        INSERT INTO public.user_events
                            (user_id, session_id, inference_id, event_type,
                             entity_type, entity_id, source)
                        VALUES (%s::uuid, %s::uuid, %s::uuid, 'nutrition.meal.logged',
                                'nutrition_diary', %s, 'nutrition.diary.reconcile')
                        """,
                        (
                            row["user_id"],
                            fb.get("session_id"),
                            inf_id,
                            row["diary_entry_id"],
                        ),
                    )

            has_valid_scan = (
                inf_id is not None
                and inf_type == "nutrition_image"
                and inf_status == "completed"
            )
            scan_local_date = (
                ai_created.astimezone(tz).date()
                if ai_created is not None
                else created_local_date
            )
            fresh_midnight_grace = (
                ai_created is not None
                and target_date == created_local_date
                and timedelta(0) <= (created_at - ai_created) <= timedelta(minutes=30)
            )
            if has_valid_scan and (target_date == scan_local_date or fresh_midnight_grace):
                effective_scan_id = orig_inf_id or inf_id
                verified_source = "ai_scan"
                source_reference_id = f"scan:{effective_scan_id}"
            else:
                verified_source = "unverified_ai_scan"
                source_reference_id = f"diary:{row['diary_entry_id']}"
                effective_scan_id = None
        else:
            if target_date != created_local_date:
                continue
            verified_source = raw_source
            source_reference_id = f"diary:{row['diary_entry_id']}"
            effective_scan_id = None

        metadata: dict[str, Any] = {
            "meal_type": row["meal_type"],
            "source": verified_source,
            "diary_entry_id": row["diary_entry_id"],
            "date": target_date.isoformat(),
        }
        if effective_scan_id is not None:
            metadata["inference_id"] = inf_id
            metadata["effective_scan_id"] = effective_scan_id

        verified.append(
            {
                "source_reference_id": source_reference_id,
                "event_at": created_at,
                "completed_value": Decimal("1"),
                "metadata": metadata,
            }
        )

    return verified


def _calc_step_pct(achieved: Decimal, target: Decimal) -> int:
    if target <= 0:
        return 0
    if achieved >= target:
        return 100
    if achieved <= 0:
        return 0
    return min(99, round(float(achieved / target) * 100))


def _fetch_official_participants_for_update(cur, linked_ids: list[str]) -> list[dict[str, Any]]:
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
         WHERE p.user_id = ANY(%s::uuid[])
           AND p.status IN ('ACTIVE', 'COMPLETED')
           AND c.challenge_kind = 'OFFICIAL'
           AND c.status = 'ONGOING'
           AND c.published_at IS NOT NULL
           AND c.withdrawn_at IS NULL
           AND cv.status = 'PUBLISHED'
           AND cv.published_at IS NOT NULL
         ORDER BY p.challenge_id ASC, p.id ASC
         FOR UPDATE OF p
        """,
        (linked_ids,),
    )
    return [dict(row) for row in cur.fetchall()]


def reconcile_nutrition_diary_challenges(
    *,
    user_id: str,
    target_date: date | str,
    known_inferences: dict[str, dict[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    """Reconcile all eligible Official Challenges for user's nutrition diary on target_date.

    Called after nutrition diary create/update/delete. Reuses the same participant
    row locks, window checks, source_filter evaluation, daily progress, streak,
    completion rule, and reward engines as direct activity ingestion.
    """
    if isinstance(target_date, str):
        target_date = date.fromisoformat(target_date)
    if type(target_date) is not date:
        raise ValueError("target_date must be a date or ISO string")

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
                    start, end, tz = _effective_window(p)
                    first_day = start.astimezone(tz).date()
                    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
                    today_local = current_utc_now().astimezone(tz).date()

                    # Handle UTC _today() vs challenge timezone offset (e.g. 00:00-05:30 IST).
                    effective_target = target_date
                    if (
                        target_date == current_utc_now().date()
                        and today_local != target_date
                        and first_day <= today_local <= last_day
                    ):
                        effective_target = today_local

                    if not (first_day <= effective_target <= last_day):
                        continue
                    if effective_target > today_local:
                        continue

                    cur.execute(
                        """
                        SELECT id::text AS id, activity_code, source_type,
                               source_filter, target_value, aggregation,
                               is_required, is_active
                          FROM public.challenge_activities
                         WHERE challenge_id = %s::uuid
                           AND config_version_id = %s::uuid
                           AND source_type = 'NUTRITION_DIARY'
                           AND is_active = TRUE
                         ORDER BY sort_order ASC, activity_code ASC
                        """,
                        (p["challenge_id"], p["config_version_id"]),
                    )
                    activities = [dict(row) for row in cur.fetchall()]
                    if not activities:
                        continue

                    p_linked_ids = list(
                        dict.fromkeys(str(uid) for uid in get_linked_user_ids(p["user_id"]))
                    )
                    entries = _load_verified_nutrition_entries_for_day(
                        cur,
                        linked_user_ids=p_linked_ids,
                        target_date=effective_target,
                        tz=tz,
                        start=start,
                        end=end,
                        known_inferences=known_inferences,
                    )

                    # One photo scan (scan:...) can claim only one (date, meal_type).
                    # First respect scans already claimed on OTHER dates in this participant.
                    cur.execute(
                        """
                        SELECT source_reference_id, activity_date,
                               metadata->>'meal_type' AS meal_type
                          FROM public.challenge_activity_logs
                         WHERE participant_id = %s::uuid
                           AND challenge_id = %s::uuid
                           AND config_version_id = %s::uuid
                           AND source_type = 'NUTRITION_DIARY'
                           AND status = 'COMPLETED'
                           AND source_reference_id LIKE 'scan:%%'
                           AND activity_date <> %s
                        """,
                        (p["participant_id"], p["challenge_id"], p["config_version_id"], effective_target),
                    )
                    claimed_scans_elsewhere = {row["source_reference_id"] for row in cur.fetchall()}

                    scan_claimed_meal: dict[str, str] = {}
                    desired_logs: dict[tuple[str, str], dict[str, Any]] = {}
                    for entry in entries:
                        sref = entry["source_reference_id"]
                        meal_type = entry["metadata"].get("meal_type") or ""
                        if sref.startswith("scan:"):
                            if sref in claimed_scans_elsewhere:
                                continue
                            existing_meal = scan_claimed_meal.get(sref)
                            if existing_meal is not None and existing_meal != meal_type:
                                continue
                            scan_claimed_meal[sref] = meal_type

                        for act in activities:
                            if _matches_source_filter(act["source_filter"], entry["metadata"]):
                                key = (act["id"], sref)
                                if key not in desired_logs:
                                    desired_logs[key] = entry

                    reversal_policy = p.get("activity_reversal_policy") or "RETAIN"
                    if reversal_policy == "REVERSE":
                        cur.execute(
                            """
                            SELECT id::text AS id, activity_id::text AS activity_id,
                                   source_reference_id, status
                              FROM public.challenge_activity_logs
                             WHERE participant_id = %s::uuid
                               AND challenge_id = %s::uuid
                               AND config_version_id = %s::uuid
                               AND activity_date = %s
                               AND source_type = 'NUTRITION_DIARY'
                            """,
                            (
                                p["participant_id"],
                                p["challenge_id"],
                                p["config_version_id"],
                                effective_target,
                            ),
                        )
                        for existing in cur.fetchall():
                            if (
                                existing["status"] == "COMPLETED"
                                and (existing["activity_id"], existing["source_reference_id"])
                                not in desired_logs
                            ):
                                cur.execute(
                                    """
                                    UPDATE public.challenge_activity_logs
                                       SET status = 'REVOKED',
                                           updated_at = NOW()
                                     WHERE id = %s::uuid
                                    """,
                                    (existing["id"],),
                                )

                    for (activity_id, sref), entry in desired_logs.items():
                        cur.execute(
                            """
                            INSERT INTO public.challenge_activity_logs
                                (participant_id, challenge_id, config_version_id,
                                 activity_id, activity_date, event_at, source_type,
                                 source_reference_id, completed_value, status, metadata)
                            VALUES
                                (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s,
                                 %s, 'NUTRITION_DIARY', %s, %s, 'COMPLETED', %s)
                            ON CONFLICT
                                (participant_id, activity_id, source_type, source_reference_id)
                            DO UPDATE SET
                                status = CASE
                                    WHEN challenge_activity_logs.activity_date = EXCLUDED.activity_date
                                         AND %s = 'REVERSE'
                                    THEN 'COMPLETED'
                                    ELSE challenge_activity_logs.status
                                END,
                                metadata = EXCLUDED.metadata,
                                updated_at = NOW()
                            """,
                            (
                                p["participant_id"],
                                p["challenge_id"],
                                p["config_version_id"],
                                activity_id,
                                effective_target,
                                entry["event_at"],
                                sref,
                                entry["completed_value"],
                                Json(entry["metadata"]),
                                reversal_policy,
                            ),
                        )

                    daily_progress = _recalculate_day_progress(cur, p, tz, effective_target)
                    completion_summary = _sync_participant_completion_and_rewards(cur, p, tz)
                    summaries.append(
                        {
                            "challenge_id": p["challenge_id"],
                            "participant_id": p["participant_id"],
                            "activity_date": effective_target.isoformat(),
                            "daily_progress": daily_progress,
                            **completion_summary,
                        }
                    )
        return summaries
    finally:
        conn.close()


def recover_pending_nutrition_challenges(
    *,
    user_id: str,
    challenge_id: str | None = None,
) -> int:
    """Detect and reconcile any nutrition_diary dates whose challenge state fell behind.

    Handles recovery when POST/PUT/DELETE /api/nutrition/diary succeeded but
    inline challenge reconciliation failed transiently. Returns count of dates reconciled.
    """
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return 0

    conn = _get_connection()
    pending_dates: set[date] = set()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            challenge_clause = "AND p.challenge_id = %s::uuid" if challenge_id else ""
            params: list[Any] = [linked_ids]
            if challenge_id:
                params.append(challenge_id)

            cur.execute(
                f"""
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone, COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone,
                       c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at,
                       cv.duration_days, cv.activity_reversal_policy
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv
                    ON cv.id = p.config_version_id
                   AND cv.challenge_id = p.challenge_id
                 WHERE p.user_id = ANY(%s::uuid[])
                   {challenge_clause}
                   AND p.status IN ('ACTIVE', 'COMPLETED')
                   AND c.challenge_kind = 'OFFICIAL'
                   AND c.status = 'ONGOING'
                   AND c.published_at IS NOT NULL
                   AND c.withdrawn_at IS NULL
                   AND cv.status = 'PUBLISHED'
                   AND cv.published_at IS NOT NULL
                   AND EXISTS (
                       SELECT 1 FROM public.challenge_activities ca
                        WHERE ca.config_version_id = p.config_version_id
                          AND ca.challenge_id = p.challenge_id
                          AND ca.source_type = 'NUTRITION_DIARY'
                          AND ca.is_active = TRUE
                   )
                """,
                tuple(params),
            )
            participants = [dict(row) for row in cur.fetchall()]
            for p in participants:
                start, end, tz = _effective_window(p)
                first_day = start.astimezone(tz).date()
                last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
                cutoff_day = min(current_utc_now().astimezone(tz).date(), last_day)
                if cutoff_day < first_day:
                    continue

                p_linked = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(p["user_id"])))

                # Pending creates/updates: diary entry newer than daily_progress (or no daily_progress row yet)
                cur.execute(
                    """
                    SELECT DISTINCT nd.date AS pending_date
                      FROM public.nutrition_diary nd
                      LEFT JOIN public.challenge_daily_progress cdp
                        ON cdp.participant_id = %s::uuid
                       AND cdp.challenge_id = %s::uuid
                       AND cdp.config_version_id = %s::uuid
                       AND cdp.activity_date = nd.date
                     WHERE nd.user_id = ANY(%s::uuid[])
                       AND nd.date BETWEEN %s AND %s
                       AND nd.created_at >= %s
                       AND nd.created_at < %s
                       AND (
                           cdp.id IS NULL
                           OR COALESCE(nd.updated_at, nd.created_at) > cdp.updated_at
                       )
                    """,
                    (
                        p["participant_id"],
                        p["challenge_id"],
                        p["config_version_id"],
                        p_linked,
                        first_day,
                        cutoff_day,
                        start,
                        end,
                    ),
                )
                for row in cur.fetchall():
                    pending_dates.add(row["pending_date"])

                # Pending deletes under REVERSE: completed log whose diary entry no longer exists
                if p["activity_reversal_policy"] == "REVERSE":
                    cur.execute(
                        """
                        SELECT DISTINCT cal.activity_date AS pending_date
                          FROM public.challenge_activity_logs cal
                         WHERE cal.participant_id = %s::uuid
                           AND cal.challenge_id = %s::uuid
                           AND cal.config_version_id = %s::uuid
                           AND cal.source_type = 'NUTRITION_DIARY'
                           AND cal.status = 'COMPLETED'
                           AND cal.activity_date BETWEEN %s AND %s
                           AND cal.metadata ? 'diary_entry_id'
                           AND NOT EXISTS (
                               SELECT 1 FROM public.nutrition_diary nd
                                WHERE nd.id::text = cal.metadata->>'diary_entry_id'
                           )
                        """,
                        (
                            p["participant_id"],
                            p["challenge_id"],
                            p["config_version_id"],
                            first_day,
                            cutoff_day,
                        ),
                    )
                    for row in cur.fetchall():
                        pending_dates.add(row["pending_date"])
    finally:
        conn.close()

    for d in sorted(pending_dates):
        reconcile_nutrition_diary_challenges(user_id=user_id, target_date=d)
    sync_user_official_challenge_lifecycles(user_id=user_id, challenge_id=challenge_id)
    return len(pending_dates)


def reconcile_step_challenges(
    *,
    user_id: str,
    target_date: date | str,
    challenge_id: str | None = None,
) -> list[dict[str, Any]]:
    """Reconcile all eligible Official Challenges for user's daily steps on target_date.

    First-day policy: because user_daily_steps stores daily cumulative aggregates,
    steps on the enrollment's first calendar day count even if accumulated earlier
    that same day, while pre-enrollment dates (< first_day) are excluded.
    Terminal policy: expired windows (today_local > last_day) are never reopened,
    and COMPLETED challenges are never reopened under RETAIN.
    """
    if isinstance(target_date, str):
        target_date = date.fromisoformat(target_date)
    if type(target_date) is not date:
        raise ValueError("target_date must be a date or ISO string")

    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return []

    conn = _get_connection()
    activity_updates: list[dict[str, Any]] = []
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                participants = _fetch_official_participants_for_update(cur, linked_ids)
                for p in participants:
                    if challenge_id and p["challenge_id"] != str(challenge_id):
                        continue

                    start, end, tz = _effective_window(p)
                    first_day = start.astimezone(tz).date()
                    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
                    today_local = current_utc_now().astimezone(tz).date()

                    # Handle UTC _today() vs challenge timezone offset (e.g. 00:00-05:30 IST).
                    effective_target = target_date
                    if (
                        target_date == current_utc_now().date()
                        and today_local != target_date
                        and first_day <= today_local <= last_day
                    ):
                        effective_target = today_local

                    if not (first_day <= effective_target <= last_day):
                        continue
                    if effective_target > today_local:
                        continue
                    # Expired/ended challenge windows are terminal; never reopen via late sync.
                    if today_local > last_day:
                        continue

                    reversal_policy = p.get("activity_reversal_policy") or "RETAIN"
                    # Terminal COMPLETED challenges stay locked under RETAIN.
                    if p.get("status") == "COMPLETED" and reversal_policy == "RETAIN":
                        continue

                    cur.execute(
                        """
                        SELECT id::text AS id, activity_code, source_type,
                               source_filter, target_value, aggregation,
                               is_required, is_active
                          FROM public.challenge_activities
                         WHERE challenge_id = %s::uuid
                           AND config_version_id = %s::uuid
                           AND source_type = 'STEP_COUNT'
                           AND is_active = TRUE
                         ORDER BY sort_order ASC, activity_code ASC
                        """,
                        (p["challenge_id"], p["config_version_id"]),
                    )
                    activities = [dict(row) for row in cur.fetchall()]
                    if not activities:
                        continue

                    p_linked_ids = list(
                        dict.fromkeys(str(uid) for uid in get_linked_user_ids(p["user_id"]))
                    )
                    cur.execute(
                        """
                        SELECT id::text AS id, step_count, source, timezone, recorded_at
                          FROM public.user_daily_steps
                         WHERE user_id = ANY(%s::uuid[])
                           AND activity_date = %s
                           AND timezone = %s
                         ORDER BY CASE WHEN user_id = %s::uuid THEN 0 ELSE 1 END,
                                  recorded_at DESC
                         LIMIT 1
                        """,
                        (p_linked_ids, target_date, str(tz), p["user_id"]),
                    )
                    step_row = cur.fetchone()
                    if step_row is None:
                        continue

                    steps_val = Decimal(int(step_row["step_count"]))
                    source_ref = f"steps:{target_date.isoformat()}"
                    metadata = {
                        "step_record_id": step_row["id"],
                        "source": step_row["source"],
                        "timezone": step_row["timezone"],
                        "recorded_at": step_row["recorded_at"].isoformat(),
                        "date": target_date.isoformat(),
                    }

                    per_act_updates: list[dict[str, Any]] = []
                    for act in activities:
                        target_val = Decimal(str(act["target_value"]))
                        filter_ok = _matches_source_filter(
                            act["source_filter"], {"source": step_row["source"]}
                        )

                        cur.execute(
                            """
                            SELECT id::text AS id, completed_value, status
                              FROM public.challenge_activity_logs
                             WHERE participant_id = %s::uuid
                               AND activity_id = %s::uuid
                               AND source_type = 'STEP_COUNT'
                               AND source_reference_id = %s
                             LIMIT 1
                             FOR UPDATE
                            """,
                            (p["participant_id"], act["id"], source_ref),
                        )
                        existing = cur.fetchone()

                        already_completed_retain = (
                            reversal_policy == "RETAIN"
                            and existing is not None
                            and existing["status"] == "COMPLETED"
                            and Decimal(str(existing["completed_value"])) >= target_val
                        )

                        if already_completed_retain:
                            effective_steps = Decimal(str(existing["completed_value"]))
                        elif filter_ok and steps_val > 0:
                            # NOTE: DB status='COMPLETED' here means an active (non-'REVOKED') contribution row;
                            # quantitative daily target completion (completed_value >= target_value) is evaluated
                            # in evaluate_activities() and get_official_challenge_progress().
                            cur.execute(
                                """
                                INSERT INTO public.challenge_activity_logs
                                    (participant_id, challenge_id, config_version_id,
                                     activity_id, activity_date, event_at, source_type,
                                     source_reference_id, completed_value, status, metadata)
                                VALUES
                                    (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s,
                                     %s, 'STEP_COUNT', %s, %s, 'COMPLETED', %s)
                                ON CONFLICT
                                    (participant_id, activity_id, source_type, source_reference_id)
                                DO UPDATE SET
                                    activity_date = EXCLUDED.activity_date,
                                    event_at = EXCLUDED.event_at,
                                    completed_value = EXCLUDED.completed_value,
                                    status = 'COMPLETED',
                                    metadata = EXCLUDED.metadata,
                                    updated_at = NOW()
                                """,
                                (
                                    p["participant_id"],
                                    p["challenge_id"],
                                    p["config_version_id"],
                                    act["id"],
                                    target_date,
                                    step_row["recorded_at"],
                                    source_ref,
                                    steps_val,
                                    Json(metadata),
                                ),
                            )
                            effective_steps = steps_val
                        else:
                            # DB CHECK requires completed_value > 0; represent zero/filtered out via REVOKED.
                            if existing is not None and existing["status"] == "COMPLETED":
                                cur.execute(
                                    """
                                    UPDATE public.challenge_activity_logs
                                       SET status = 'REVOKED',
                                           metadata = %s,
                                           updated_at = NOW()
                                     WHERE id = %s::uuid
                                    """,
                                    (Json(metadata), existing["id"]),
                                )
                            effective_steps = Decimal(0)

                        target_int = int(target_val) if target_val == target_val.to_integral_value() else float(target_val)
                        curr_int = int(effective_steps) if effective_steps == effective_steps.to_integral_value() else float(effective_steps)
                        rem_val = max(Decimal(0), target_val - effective_steps)
                        rem_int = int(rem_val) if rem_val == rem_val.to_integral_value() else float(rem_val)
                        per_act_updates.append(
                            {
                                "challenge_id": p["challenge_id"],
                                "activity_code": act["activity_code"],
                                "target_steps": target_int,
                                "current_steps": curr_int,
                                "remaining_steps": rem_int,
                                "progress_percentage": _calc_step_pct(effective_steps, target_val),
                                "is_completed": bool(effective_steps >= target_val),
                            }
                        )

                    _recalculate_day_progress(cur, p, tz, target_date)
                    _sync_participant_completion_and_rewards(cur, p, tz)
                    activity_updates.extend(per_act_updates)
        return activity_updates
    finally:
        conn.close()


def recover_pending_step_challenges(
    *,
    user_id: str,
    challenge_id: str | None = None,
) -> int:
    """Detect and reconcile daily step snapshots whose challenge state fell behind."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return 0

    conn = _get_connection()
    pending_dates: set[date] = set()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            challenge_clause = "AND p.challenge_id = %s::uuid" if challenge_id else ""
            params: list[Any] = [linked_ids]
            if challenge_id:
                params.append(challenge_id)

            cur.execute(
                f"""
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone, COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone,
                       c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at,
                       cv.duration_days, cv.activity_reversal_policy
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv
                    ON cv.id = p.config_version_id
                   AND cv.challenge_id = p.challenge_id
                 WHERE p.user_id = ANY(%s::uuid[])
                   {challenge_clause}
                   AND p.status IN ('ACTIVE', 'COMPLETED')
                   AND c.challenge_kind = 'OFFICIAL'
                   AND c.status = 'ONGOING'
                   AND c.published_at IS NOT NULL
                   AND c.withdrawn_at IS NULL
                   AND cv.status = 'PUBLISHED'
                   AND cv.published_at IS NOT NULL
                   AND EXISTS (
                       SELECT 1 FROM public.challenge_activities ca
                        WHERE ca.config_version_id = p.config_version_id
                          AND ca.challenge_id = p.challenge_id
                          AND ca.source_type = 'STEP_COUNT'
                          AND ca.is_active = TRUE
                   )
                """,
                tuple(params),
            )
            participants = [dict(row) for row in cur.fetchall()]
            for p in participants:
                start, end, tz = _effective_window(p)
                first_day = start.astimezone(tz).date()
                last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
                today_local = current_utc_now().astimezone(tz).date()
                if today_local > last_day:
                    continue
                if p.get("status") == "COMPLETED" and (p.get("activity_reversal_policy") or "RETAIN") == "RETAIN":
                    continue

                cutoff_day = min(today_local, last_day)
                if cutoff_day < first_day:
                    continue

                p_linked = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(p["user_id"])))
                reversal_policy = p.get("activity_reversal_policy") or "RETAIN"
                cur.execute(
                    """
                    SELECT DISTINCT uds.activity_date AS pending_date
                      FROM public.user_daily_steps uds
                      JOIN public.challenge_activities ca
                        ON ca.challenge_id = %s::uuid
                       AND ca.config_version_id = %s::uuid
                       AND ca.source_type = 'STEP_COUNT'
                       AND ca.is_active = TRUE
                      LEFT JOIN public.challenge_daily_progress cdp
                        ON cdp.participant_id = %s::uuid
                       AND cdp.challenge_id = %s::uuid
                       AND cdp.config_version_id = %s::uuid
                       AND cdp.activity_date = uds.activity_date
                      LEFT JOIN public.challenge_activity_logs cal
                        ON cal.participant_id = %s::uuid
                       AND cal.activity_id = ca.id
                       AND cal.source_type = 'STEP_COUNT'
                       AND cal.source_reference_id = ('steps:' || uds.activity_date::text)
                     WHERE uds.user_id = ANY(%s::uuid[])
                       AND uds.activity_date BETWEEN %s AND %s
                       AND uds.timezone = %s
                       AND (
                           cdp.id IS NULL
                           OR uds.updated_at > cdp.updated_at
                           OR (
                               uds.step_count > 0
                               AND (NOT (ca.source_filter ? 'source') OR ca.source_filter->>'source' = uds.source)
                               AND (cal.id IS NULL OR uds.updated_at > cal.updated_at)
                               AND NOT (
                                   %s = 'RETAIN'
                                   AND cal.status = 'COMPLETED'
                                   AND cal.completed_value >= ca.target_value
                               )
                           )
                           OR (
                               uds.step_count = 0
                               AND %s = 'REVERSE'
                               AND cal.status = 'COMPLETED'
                           )
                       )
                    """,
                    (
                        p["challenge_id"],
                        p["config_version_id"],
                        p["participant_id"],
                        p["challenge_id"],
                        p["config_version_id"],
                        p["participant_id"],
                        p_linked,
                        first_day,
                        cutoff_day,
                        str(tz),
                        reversal_policy,
                        reversal_policy,
                    ),
                )
                for row in cur.fetchall():
                    pending_dates.add(row["pending_date"])
    finally:
        conn.close()

    for d in sorted(pending_dates):
        reconcile_step_challenges(user_id=user_id, target_date=d, challenge_id=challenge_id)
    sync_user_official_challenge_lifecycles(user_id=user_id, challenge_id=challenge_id)
    return len(pending_dates)


def sync_user_official_challenge_lifecycles(
    *,
    user_id: str,
    challenge_id: str | None = None,
) -> int:
    """Evaluate lifecycle transitions (expiry / terminates_on_miss) for ACTIVE Official enrollments."""
    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        return 0

    conn = _get_connection()
    updated = 0
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                participants = _fetch_official_participants_for_update(cur, linked_ids)
                for p in participants:
                    if challenge_id and p["challenge_id"] != challenge_id:
                        continue
                    if p.get("status") != "ACTIVE":
                        continue
                    _, _, tz = _effective_window(p)
                    res = _sync_participant_completion_and_rewards(cur, p, tz)
                    if res["status"] != p["status"]:
                        updated += 1
    finally:
        conn.close()
    return updated


def record_verified_official_activity(
    *,
    challenge_id: str,
    user_id: str,
    activity_code: str,
    source_reference_id: str,
    verify_source: SourceVerifier,
) -> dict[str, Any]:
    """Atomically insert one source-verified event and recalculate DAY progress.

    NEVER expose this function via an endpoint accepting client-supplied evidence.
    A source adapter MUST fetch event_at, completed_value, owner, source_type,
    and metadata directly from the authoritative record in the same transaction.
    """
    if not callable(verify_source):
        raise ValueError("Trusted source verifier is required")
    if not source_reference_id or not str(source_reference_id).strip():
        raise ValueError("A source reference ID is required")

    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    if not linked_ids:
        raise ValueError("No active published Official Challenge enrollment")

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # This row lock serializes multiple events for one participant.
                cur.execute(
                    """
                    SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                           p.challenge_id::text AS challenge_id,
                           p.config_version_id::text AS config_version_id,
                           p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                           p.timezone, COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone,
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
                     WHERE p.challenge_id = %s::uuid
                       AND p.user_id = ANY(%s::uuid[])
                       AND p.status = 'ACTIVE'
                       AND c.challenge_kind = 'OFFICIAL'
                       AND c.status = 'ONGOING'
                       AND c.published_at IS NOT NULL
                       AND c.withdrawn_at IS NULL
                       AND cv.status = 'PUBLISHED'
                       AND cv.published_at IS NOT NULL
                     ORDER BY CASE WHEN p.user_id = %s::uuid THEN 0 ELSE 1 END,
                              p.joined_at DESC
                     LIMIT 1
                     FOR UPDATE OF p
                    """,
                    (challenge_id, linked_ids, user_id),
                )
                p = cur.fetchone()
                if p is None:
                    cur.execute(
                        """
                        SELECT p.id::text AS participant_id, p.progress,
                               cal.activity_date, cdp.is_completed AS daily_done,
                               cdp.completed_activities, cdp.required_activities
                          FROM public.challenge_participants p
                          JOIN public.challenge_activities ca
                            ON ca.config_version_id = p.config_version_id
                           AND ca.challenge_id = p.challenge_id
                           AND ca.activity_code = %s
                          JOIN public.challenge_activity_logs cal
                            ON cal.participant_id = p.id
                           AND cal.activity_id = ca.id
                           AND cal.source_type = ca.source_type
                           AND cal.source_reference_id = %s
                           AND cal.status = 'COMPLETED'
                          LEFT JOIN public.challenge_daily_progress cdp
                            ON cdp.participant_id = p.id
                           AND cdp.config_version_id = p.config_version_id
                           AND cdp.activity_date = cal.activity_date
                         WHERE p.challenge_id = %s::uuid
                           AND p.user_id = ANY(%s::uuid[])
                           AND p.status = 'COMPLETED'
                         ORDER BY p.joined_at DESC
                         LIMIT 1
                        """,
                        (activity_code, source_reference_id, challenge_id, linked_ids),
                    )
                    dup = cur.fetchone()
                    if dup is not None:
                        return {
                            "inserted": False,
                            "duplicate": True,
                            "participant_id": dup["participant_id"],
                            "activity_code": activity_code,
                            "activity_date": dup["activity_date"].isoformat(),
                            "daily_progress": None
                            if dup["daily_done"] is None
                            else {
                                "is_completed": bool(dup["daily_done"]),
                                "completed_activities": int(dup["completed_activities"]),
                                "required_activities": int(dup["required_activities"]),
                            },
                            "completion": {
                                "status": "COMPLETED",
                                "progress": float(dup["progress"] or 1.0),
                                "challenge_completed": True,
                            },
                        }
                    raise ValueError("No active published Official Challenge enrollment")

                cur.execute(
                    """
                    SELECT id::text AS id, activity_code, source_type,
                           source_filter, target_value, aggregation,
                           is_required, is_active
                      FROM public.challenge_activities
                     WHERE challenge_id = %s::uuid
                       AND config_version_id = %s::uuid
                       AND activity_code = %s
                       AND is_active = TRUE
                    """,
                    (challenge_id, p["config_version_id"], activity_code),
                )
                activity = cur.fetchone()
                if activity is None:
                    raise ValueError("Activity not found in enrolled configuration")

                p_linked_ids = set(get_linked_user_ids(p["user_id"])) | set(linked_ids)
                evidence = verify_source(cur, p["user_id"], source_reference_id)
                if not isinstance(evidence, dict):
                    raise ValueError("Authoritative source event not found")
                if str(evidence.get("user_id")) not in p_linked_ids:
                    raise ValueError("Source event is not owned by enrolled user")
                if str(evidence.get("source_reference_id")) != str(source_reference_id):
                    raise ValueError("Source event identity mismatch")
                if evidence.get("source_type") != activity["source_type"]:
                    raise ValueError("Source event type mismatch")
                if evidence.get("status") != "COMPLETED":
                    raise ValueError("Source event is not completed")

                event_at = evidence.get("event_at")
                if not isinstance(event_at, datetime) or event_at.tzinfo is None:
                    raise ValueError("Source event needs timezone-aware event_at")
                if event_at > current_utc_now():
                    raise ValueError("Future source events are not eligible")

                start, end, tz = _effective_window(p)
                if not start <= event_at < end:
                    raise ValueError("Source event is outside participation window")

                completed_value = _positive_value(evidence.get("completed_value"))
                metadata = evidence.get("metadata") or {}
                if not isinstance(metadata, dict):
                    raise ValueError("Verified metadata must be an object")
                if not _matches_source_filter(activity["source_filter"], metadata):
                    raise ValueError("Source event does not meet activity filter")

                activity_date = event_at.astimezone(tz).date()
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
                    RETURNING id
                    """,
                    (p["participant_id"], challenge_id, p["config_version_id"],
                     activity["id"], activity_date, event_at, activity["source_type"],
                     source_reference_id, completed_value, Json(metadata)),
                )
                inserted = cur.fetchone() is not None

                daily_progress = _recalculate_day_progress(cur, p, tz, activity_date)
                completion = _sync_participant_completion_and_rewards(cur, p, tz)

                result_out = {
                    "inserted": inserted,
                    "duplicate": not inserted,
                    "participant_id": p["participant_id"],
                    "activity_code": activity_code,
                    "activity_date": activity_date.isoformat(),
                    "daily_progress": daily_progress,
                    "completion": completion,
                }
                src_type_out = activity["source_type"]
                tz_name_out = str(tz)
    finally:
        conn.close()
    from services.achievement_engine import trigger_automatic_achievement_evaluation
    trigger_automatic_achievement_evaluation(
        user_id,
        event_type="LIFECYCLE",
        source_type=src_type_out,
        timezone_name=tz_name_out,
    )
    return result_out