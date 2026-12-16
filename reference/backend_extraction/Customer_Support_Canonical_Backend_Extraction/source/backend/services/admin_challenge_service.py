"""UCGE Phase 7 — Complete Universal Admin Configuration & Management Service."""

from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
import logging
from typing import Any
from uuid import uuid4
from zoneinfo import ZoneInfo

from psycopg2.extras import Json, RealDictCursor

from repositories.profiles import _get_connection
from services.activity_adapters import (
    get_activity_source_capabilities,
    is_running_rewards_enabled,
)
from services.reward_engine import (
    REWARD_TRIGGER_TYPES,
    _eval_ast,
    estimate_max_issuance,
    evaluate_reward_candidates,
    validate_challenge_rewards,
)
from services.universal_completion_rules import (
    _week_key,
    evaluate_completion_rule,
    evaluate_daily_condition,
    evaluate_rule_progress,
    extract_daily_condition,
)
from services.universal_freeze_engine import assess_freeze_request
from services.wallet_service import get_active_currency_config, reverse_transaction, split_silver_balance
from services.xp_service import reverse_xp

logger = logging.getLogger(__name__)


class AdminChallengeNotFound(Exception):
    pass


class AdminConflictError(Exception):
    pass


class AdminValidationError(Exception):
    pass


def record_admin_audit(
    cur,
    *,
    challenge_id: str | None,
    actor_user_id: str,
    action: str,
    reason: str | None = None,
    config_version_id: str | None = None,
    participant_id: str | None = None,
    details: dict[str, Any] | None = None,
) -> str:
    cur.execute(
        """
        INSERT INTO public.admin_challenge_audit_log (
            challenge_id, config_version_id, participant_id,
            actor_user_id, action, reason, details
        )
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s)
        RETURNING id::text AS id
        """,
        (
            challenge_id,
            config_version_id,
            participant_id,
            actor_user_id,
            action,
            reason,
            Json(details or {}),
        ),
    )
    return cur.fetchone()["id"]


def get_admin_audit_logs(
    challenge_id: str,
    *,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.challenges WHERE id = %s::uuid",
                (challenge_id,),
            )
            if cur.fetchone() is None:
                raise AdminChallengeNotFound("Challenge not found")
            cur.execute(
                """
                SELECT COUNT(*) AS total
                  FROM public.admin_challenge_audit_log
                 WHERE challenge_id = %s::uuid
                """,
                (challenge_id,),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                """
                SELECT id::text AS id,
                       challenge_id::text AS challenge_id,
                       config_version_id::text AS config_version_id,
                       participant_id::text AS participant_id,
                       actor_user_id::text AS actor_user_id,
                       action, reason, details, created_at
                  FROM public.admin_challenge_audit_log
                 WHERE challenge_id = %s::uuid
                 ORDER BY created_at DESC
                 LIMIT %s OFFSET %s
                """,
                (challenge_id, limit, offset),
            )
            items = [dict(r) for r in cur.fetchall()]
            return {"challenge_id": challenge_id, "total": total, "items": items}
    finally:
        conn.close()


def get_admin_config_schema() -> dict[str, Any]:
    """Return machine-readable configuration capabilities for admin UIs."""
    curr = get_active_currency_config()
    return {
        "currency": {
            "silver_per_gold": curr["silver_per_gold"],
            "version_number": curr["version_number"],
            "effective_from": curr["effective_from"].isoformat() if curr.get("effective_from") else None,
            "xp_spendable": False,
        },
        "activity_sources": get_activity_source_capabilities(),
        "experience_hints": {
            "NUTRITION_DIARY": "MEAL",
            "STEP_COUNT": "STEPS",
            "RUNNING_DISTANCE": "RUNNING",
            "default": "STANDARD",
        },
        "gps_running_publishable": True,
        "running_rewards_publishable": is_running_rewards_enabled(),
        "aggregations": ["COUNT", "SUM", "MAX"],
        "completion_modes": ["STREAK", "TOTAL_DAYS"],
        "activity_reversal_policies": ["RETAIN", "REVERSE"],
        "completion_rule_operators": {
            "logical": ["ALL", "ANY", "AT_LEAST"],
            "leaves": ["ACTIVITY", "PERIOD_COUNT", "STREAK"],
            "periods": ["DAY", "WEEK", "CHALLENGE"],
            "max_depth": 5,
            "expression_eval": False,
        },
        "reward_schema": {
            "triggers": list(REWARD_TRIGGER_TYPES),
            "frequencies": ["ONCE_PER_CYCLE", "DAILY", "WEEKLY", "MILESTONE", "PER_EVENT"],
            "stacking_modes": ["STACKABLE", "HIGHEST_ONLY"],
            "reversal_policies": ["RETAIN", "REVERSE"],
            "evaluation_periods": ["DAY", "WEEK", "CHALLENGE", "EVENT"],
            "reward_rule_operators": ["ALL", "ANY", "AT_LEAST", "ACTIVITY", "SPECIFIC_ACTIVITY", "PER_ACTIVITY", "THRESHOLD", "CUMULATIVE", "PERIOD_COUNT", "STREAK"],
            "supports_gold_silver_xp": True,
        },
        "streak_recovery_schema": {
            "fields": [
                "enabled",
                "initial_free_freezes",
                "milestone_grants",
                "max_freeze_inventory",
                "auto_consume_freeze",
                "allow_free_freeze",
                "allow_coin_repair",
                "recovery_days",
                "max_freezes",
                "max_repairs",
                "max_consecutive_protected_days",
                "qualifies_for_milestones",
                "qualifies_for_completion",
                "repair_cost_gold",
                "repair_cost_silver",
            ],
            "xp_deduction_allowed": False,
        },
        "eligibility_schema": {
            "fields": ["min_xp", "min_rank_order", "allowed_user_ids"],
        },
        "limits": {
            "duration_days": {"min": 1, "max": 365},
            "max_participants": {"min": 1, "nullable": True},
            "reward_budget_silver": {"min": 0, "nullable": True},
            "reward_budget_xp": {"min": 0, "nullable": True},
        },
    }


def _load_challenge_snapshot(cur, challenge_id: str) -> dict[str, Any] | None:
    cur.execute(
        """
        SELECT c.id::text AS id, c.template_id::text AS template_id,
               c.title, c.description, c.instructions, c.progress_prompt_text,
               c.card_image_key, c.metadata, c.max_participants,
               c.status, c.challenge_kind, c.timezone,
               c.enrollment_start_at, c.enrollment_end_at,
               c.start_at, c.end_at, c.published_at,
               c.withdrawn_at, c.archived_at, c.version_lock,
               cv.id::text AS config_version_id, cv.version_number,
               cv.status AS config_status, cv.duration_days,
               cv.completion_mode, cv.rules, cv.activity_reversal_policy,
               cv.reward_budget_silver, cv.reward_budget_xp, cv.enforce_reward_budget,
               cv.silver_per_gold_snapshot, cv.presentation
          FROM public.challenges c
          JOIN LATERAL (
              SELECT *
                FROM public.challenge_config_versions
               WHERE challenge_id = c.id
               ORDER BY version_number DESC
               LIMIT 1
          ) cv ON TRUE
         WHERE c.id = %s::uuid
        """,
        (challenge_id,),
    )
    row = cur.fetchone()
    if not row:
        return None
    snap = dict(row)
    snap.update(snap.pop("presentation") or {})
    cur.execute(
        """
        SELECT id::text AS id, activity_code, activity_name, description,
               source_type, source_filter, target_value, target_unit,
               aggregation, is_required, is_active, sort_order
          FROM public.challenge_activities
         WHERE config_version_id = %s::uuid
         ORDER BY sort_order, activity_code
        """,
        (snap["config_version_id"],),
    )
    snap["activities"] = [dict(a) for a in cur.fetchall()]
    cur.execute(
        """
        SELECT id::text AS id, activity_id::text AS activity_id,
               reward_code, reward_name, description, trigger_type, trigger_value,
               coins, xp_amount, reward_rule, evaluation_period, frequency,
               stacking_mode, reward_group, tier_order, reversal_policy,
               max_claims_per_day, max_claims_per_cycle, conditions, is_active
          FROM public.challenge_rewards
         WHERE config_version_id = %s::uuid
         ORDER BY reward_code
        """,
        (snap["config_version_id"],),
    )
    snap["rewards"] = [dict(r) for r in cur.fetchall()]
    return snap


def _snapshot_to_admin_definition(payload: dict[str, Any]) -> dict[str, Any]:
    """Transform a persisted challenge snapshot (or ad-hoc dict) into an AdminChallengeCreate-compatible dict."""
    raw_activities = payload.get("activities") or []
    activity_id_to_code = {
        str(a["id"]): a["activity_code"]
        for a in raw_activities
        if a.get("id") and a.get("activity_code")
    }
    activities = [
        {
            "activity_code": a["activity_code"],
            "activity_name": a["activity_name"],
            "description": a.get("description"),
            "source_type": a["source_type"],
            "source_filter": dict(a.get("source_filter") or {}),
            "target_value": a["target_value"],
            "target_unit": a.get("target_unit", "count"),
            "aggregation": a.get("aggregation", "COUNT"),
            "is_required": bool(a.get("is_required", True)),
            "is_active": bool(a.get("is_active", True)),
            "sort_order": int(a.get("sort_order") or 0),
        }
        for a in raw_activities
    ]

    raw_rewards = payload.get("rewards") or []
    rewards = []
    for r in raw_rewards:
        if "coins" in r and r["coins"] is not None:
            # Preserve stored canonical Silver directly without recalculating via current currency ratio
            gold_amt = 0
            silver_amt = int(r["coins"])
        else:
            gold_amt = int(r.get("gold_amount") or 0)
            silver_amt = int(r.get("silver_amount") or 0)
        act_code = r.get("activity_code") or activity_id_to_code.get(str(r.get("activity_id") or ""))
        rewards.append(
            {
                "reward_code": r["reward_code"],
                "reward_name": r["reward_name"],
                "description": r.get("description"),
                "gold_amount": gold_amt,
                "silver_amount": silver_amt,
                "xp_amount": int(r.get("xp_amount") or 0),
                "trigger_type": r["trigger_type"],
                "trigger_value": int(r.get("trigger_value") or 0),
                "activity_code": act_code,
                "reward_rule": r.get("reward_rule"),
                "evaluation_period": r.get("evaluation_period") or "CHALLENGE",
                "frequency": r.get("frequency") or "ONCE_PER_CYCLE",
                "stacking_mode": r.get("stacking_mode") or "STACKABLE",
                "reward_group": r.get("reward_group"),
                "tier_order": int(r.get("tier_order") or 0),
                "reversal_policy": r.get("reversal_policy"),
                "max_claims_per_day": r.get("max_claims_per_day"),
                "max_claims_per_cycle": r.get("max_claims_per_cycle"),
                "is_active": bool(r.get("is_active", True)),
            }
        )

    return {
        "template_id": payload.get("template_id"),
        "title": payload.get("title"),
        "duration_days": int(payload.get("duration_days") or 1),
        "description": payload.get("description"),
        "instructions": payload.get("instructions"),
        "metadata": dict(payload.get("metadata") or {}),
        "max_participants": payload.get("max_participants"),
        "reward_budget_silver": payload.get("reward_budget_silver"),
        "reward_budget_xp": payload.get("reward_budget_xp"),
        "enforce_reward_budget": bool(payload.get("enforce_reward_budget", False)),
        "progress_prompt_text": payload.get("progress_prompt_text"),
        "completion_mode": payload.get("completion_mode") or "STREAK",
        "timezone": payload.get("timezone") or "Asia/Kolkata",
        "activity_reversal_policy": payload.get("activity_reversal_policy") or "RETAIN",
        "rules": dict(payload.get("rules") or {}),
        "activities": activities,
        "rewards": rewards,
    }


def validate_admin_challenge_config(
    challenge_id: str | None = None,
    payload: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Read-only configuration validation & reward issuance bounds."""
    from routers.challenges import _validate_admin_challenge_timezone, _validate_admin_publish_definition

    errors: list[str] = []
    warnings: list[str] = []

    if payload is None:
        if not challenge_id:
            raise AdminValidationError("challenge_id or payload is required")
        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                snap = _load_challenge_snapshot(cur, challenge_id)
                if snap is None:
                    raise AdminChallengeNotFound("Challenge not found")
                payload = snap
        finally:
            conn.close()

    pinned_ratio = payload.get("silver_per_gold_snapshot")
    definition = _snapshot_to_admin_definition(payload)
    duration_days = definition["duration_days"]
    activities = definition["activities"]
    rewards = definition["rewards"]

    try:
        _validate_admin_challenge_timezone(definition["timezone"])
    except Exception as exc:
        detail = getattr(exc, "detail", str(exc))
        errors.append(str(detail))

    try:
        _validate_admin_publish_definition(definition)
    except Exception as exc:
        detail = getattr(exc, "detail", str(exc))
        errors.append(str(detail))

    valid_codes = {str(a.get("activity_code") or "").strip() for a in activities if a.get("is_active", True)}
    try:
        validate_challenge_rewards(rewards, valid_codes)
    except Exception as exc:
        errors.append(str(exc))

    max_per_user = estimate_max_issuance(rewards, duration_days, silver_per_gold=pinned_ratio)
    max_participants = payload.get("max_participants")
    est_total_silver = (
        max_per_user["max_silver"] * int(max_participants)
        if max_participants is not None
        else None
    )
    est_total_xp = (
        max_per_user["max_xp"] * int(max_participants)
        if max_participants is not None
        else None
    )

    budget_silver = payload.get("reward_budget_silver")
    budget_xp = payload.get("reward_budget_xp")
    if budget_silver is not None and est_total_silver is not None and est_total_silver > int(budget_silver):
        warnings.append(
            f"Estimated max Silver issuance ({est_total_silver}) exceeds configured reward_budget_silver ({budget_silver})."
        )
    if budget_xp is not None and est_total_xp is not None and est_total_xp > int(budget_xp):
        warnings.append(
            f"Estimated max XP issuance ({est_total_xp}) exceeds configured reward_budget_xp ({budget_xp})."
        )

    return {
        "valid": len(errors) == 0,
        "errors": errors,
        "warnings": warnings,
        "estimated_max_per_participant": max_per_user,
        "estimated_total_issuance": {
            "max_participants": max_participants,
            "total_silver": est_total_silver,
            "total_denomination": (
                split_silver_balance(est_total_silver, silver_per_gold=pinned_ratio)
                if est_total_silver is not None
                else None
            ),
            "total_xp": est_total_xp,
        },
    }


def _parse_nonneg_int(value: Any, field: str, default: int = 0) -> int:
    if value is None:
        return default
    if isinstance(value, bool) or not isinstance(value, int):
        raise AdminValidationError(f"{field} must be a non-negative integer")
    if value < 0:
        raise AdminValidationError(f"{field} must be a non-negative integer")
    return value


def _parse_preview_days(
    synthetic_days: Any,
    duration_days: int,
    activities: list[dict[str, Any]],
    all_activities: list[dict[str, Any]],
) -> list[tuple[int, dict[str, Decimal]]]:
    """Validate and chronologically sort synthetic preview day inputs."""
    if not isinstance(synthetic_days, list):
        raise AdminValidationError("days must be a list")

    active_codes = {a["activity_code"] for a in activities}
    all_codes = {a["activity_code"] for a in all_activities}
    seen_days: set[int] = set()
    parsed: list[tuple[int, dict[str, Decimal]]] = []

    for idx, day_entry in enumerate(synthetic_days):
        if not isinstance(day_entry, dict):
            raise AdminValidationError("Each day entry must be an object")

        if "day_index" in day_entry:
            raw_idx = day_entry["day_index"]
            if isinstance(raw_idx, bool) or not isinstance(raw_idx, int):
                raise AdminValidationError("day_index must be an integer")
            day_idx = raw_idx
        else:
            day_idx = idx + 1

        if day_idx < 1 or day_idx > duration_days:
            raise AdminValidationError(f"day_index {day_idx} must be between 1 and {duration_days}")
        if day_idx in seen_days:
            raise AdminValidationError(f"Duplicate day_index: {day_idx}")
        seen_days.add(day_idx)

        raw_acts = day_entry.get("activities")
        if raw_acts is None:
            raw_acts = {}
        elif not isinstance(raw_acts, dict):
            raise AdminValidationError("day.activities must be an object")

        vals: dict[str, Decimal] = {}
        for code, raw_val in raw_acts.items():
            if code not in active_codes:
                if code in all_codes:
                    raise AdminValidationError(f"Activity '{code}' is inactive")
                raise AdminValidationError(f"Unknown activity_code: {code}")
            if isinstance(raw_val, bool) or raw_val is None:
                raise AdminValidationError(f"Invalid value for activity '{code}'")
            try:
                dec = Decimal(str(raw_val))
            except (InvalidOperation, ValueError, TypeError) as exc:
                raise AdminValidationError(f"Invalid numeric value for activity '{code}'") from exc
            if not dec.is_finite() or dec < 0:
                raise AdminValidationError(f"Activity value for '{code}' must be finite and non-negative")
            vals[code] = dec

        parsed.append((day_idx, vals))

    parsed.sort(key=lambda item: item[0])
    return parsed


def _aggregate_preview_periods(
    parsed_days: list[tuple[int, dict[str, Decimal]]],
    start_day: date,
    activities: list[dict[str, Any]],
    daily_cond: dict[str, Any] | None,
) -> dict[str, Any]:
    """Build synthetic DAY/WEEK/CHALLENGE metrics, logs, daily results, and streak stats."""
    target_by_code = {a["activity_code"]: Decimal(str(a["target_value"])) for a in activities}
    agg_by_code = {a["activity_code"]: (a.get("aggregation") or "SUM") for a in activities}
    act_id_by_code = {a["activity_code"]: str(a["id"]) for a in activities if a.get("id")}

    day_vals: dict[str, dict[str, Decimal]] = {}
    week_vals: dict[str, dict[str, Decimal]] = defaultdict(dict)
    challenge_vals: dict[str, Decimal] = {}
    day_snapshots: dict[str, dict[str, bool]] = {}
    daily_results: list[dict[str, Any]] = []
    synthetic_logs: list[dict[str, Any]] = []

    for day_idx, vals in parsed_days:
        d = start_day + timedelta(days=day_idx - 1)
        d_iso = d.isoformat()
        wk = _week_key(d)
        day_vals[d_iso] = vals
        _ = week_vals[wk]  # Ensure week bucket exists even if all logged values are zero

        for code, val in vals.items():
            if agg_by_code.get(code) == "MAX":
                week_vals[wk][code] = max(week_vals[wk].get(code, Decimal("0")), val)
                challenge_vals[code] = max(challenge_vals.get(code, Decimal("0")), val)
            else:
                week_vals[wk][code] = week_vals[wk].get(code, Decimal("0")) + val
                challenge_vals[code] = challenge_vals.get(code, Decimal("0")) + val

            if val > 0:
                synthetic_logs.append(
                    {
                        "id": f"preview-{day_idx}-{code}",
                        "activity_id": act_id_by_code.get(code),
                        "activity_code": code,
                        "activity_date": d,
                        "completed_value": val,
                        "source_reference_id": f"preview:{day_idx}:{code}",
                    }
                )

        day_bools = {code: (vals.get(code, Decimal("0")) >= target_by_code[code]) for code in target_by_code}
        day_snapshots[d_iso] = day_bools

        if daily_cond is not None:
            is_done, comp_cnt, req_cnt = evaluate_daily_condition(daily_cond, day_bools, d)
        else:
            is_done, comp_cnt, req_cnt = (False, 0, 0)

        daily_results.append(
            {
                "day_index": day_idx,
                "date": d_iso,
                "is_completed": bool(is_done),
                "completed_activities": int(comp_cnt),
                "required_activities": int(req_cnt),
            }
        )

    week_snapshots = {
        wk: {code: (vals.get(code, Decimal("0")) >= target_by_code[code]) for code in target_by_code}
        for wk, vals in week_vals.items()
    }
    challenge_bools = {
        code: (challenge_vals.get(code, Decimal("0")) >= target_by_code[code])
        for code in target_by_code
    }

    daily_map = {r["date"]: bool(r["is_completed"]) for r in daily_results}
    completed_days_set = {date.fromisoformat(d_iso) for d_iso, done in daily_map.items() if done}
    longest_streak = 0
    cur_streak = 0
    prev_d: date | None = None
    for d in sorted(completed_days_set):
        cur_streak = cur_streak + 1 if (prev_d and (d - prev_d).days == 1) else 1
        longest_streak = max(longest_streak, cur_streak)
        prev_d = d

    return {
        "day_vals": day_vals,
        "week_vals": dict(week_vals),
        "challenge_vals": challenge_vals,
        "snapshots": {"DAY": day_snapshots, "WEEK": week_snapshots, "CHALLENGE": challenge_bools},
        "daily_results": daily_results,
        "daily_map": daily_map,
        "completed_days_set": completed_days_set,
        "longest_streak": longest_streak,
        "synthetic_logs": synthetic_logs,
        "target_by_code": target_by_code,
    }


def _to_preview_reward_item(
    rw: dict[str, Any],
    coins: int,
    xp: int,
    claim_key: str,
    scope_key: str,
) -> dict[str, Any]:
    return {
        "reward_code": rw["reward_code"],
        "reward_name": rw["reward_name"],
        "trigger_type": rw["trigger_type"],
        "stacking_mode": rw.get("stacking_mode") or "STACKABLE",
        "reward_group": rw.get("reward_group"),
        "tier_order": int(rw.get("tier_order") or 0),
        "silver": int(coins),
        "xp": int(xp),
        "claim_key": claim_key,
        "scope_key": scope_key,
    }


def preview_admin_challenge(
    challenge_id: str,
    preview_input: dict[str, Any],
) -> dict[str, Any]:
    """Read-only simulation of rules, rewards, capacity budget, and streak recovery."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            snap = _load_challenge_snapshot(cur, challenge_id)
            if snap is None:
                raise AdminChallengeNotFound("Challenge not found")
    finally:
        conn.close()

    validation = validate_admin_challenge_config(payload=snap)
    duration_days = int(snap["duration_days"])
    all_activities = snap["activities"]
    activities = [a for a in all_activities if a.get("is_active", True)]
    rules = snap.get("rules") or {}
    completion_rule = rules.get("completion_rule")
    daily_cond = extract_daily_condition(rules, activities)

    start_day = date(2026, 1, 1)
    last_day = start_day + timedelta(days=max(0, duration_days - 1))
    parsed_days = _parse_preview_days(
        preview_input.get("days") or [],
        duration_days,
        activities,
        all_activities,
    )
    period_data = _aggregate_preview_periods(parsed_days, start_day, activities, daily_cond)

    daily_results = period_data["daily_results"]
    completed_days_set = period_data["completed_days_set"]
    longest_streak = period_data["longest_streak"]
    as_of = max((date.fromisoformat(r["date"]) for r in daily_results), default=start_day)
    target_by_code = period_data["target_by_code"]

    activity_progress: dict[tuple[str, str], float] = {}
    as_of_iso = as_of.isoformat()
    as_of_wk = _week_key(as_of)
    for code, target in target_by_code.items():
        if target > 0:
            activity_progress[("DAY", code)] = min(
                1.0, float(period_data["day_vals"].get(as_of_iso, {}).get(code, Decimal("0")) / target)
            )
            activity_progress[("WEEK", code)] = min(
                1.0, float(period_data["week_vals"].get(as_of_wk, {}).get(code, Decimal("0")) / target)
            )
            activity_progress[("CHALLENGE", code)] = min(
                1.0, float(period_data["challenge_vals"].get(code, Decimal("0")) / target)
            )

    if completion_rule:
        rule_done = bool(evaluate_completion_rule(completion_rule, period_data["snapshots"], as_of_day=as_of)["is_completed"])
        rule_pct = float(evaluate_rule_progress(completion_rule, period_data["snapshots"], activity_progress, as_of_day=as_of)) * 100.0
    elif (snap.get("completion_mode") or "TOTAL_DAYS") == "STREAK":
        req_streak = int(rules.get("required_streak_days") or duration_days)
        rule_done = longest_streak >= req_streak
        rule_pct = min(100.0, (longest_streak / max(1, req_streak)) * 100.0)
    else:
        min_days = int(rules.get("minimum_completed_days") or duration_days)
        rule_done = len(completed_days_set) >= min_days
        rule_pct = min(100.0, (len(completed_days_set) / max(1, min_days)) * 100.0)

    # Simulate rewards using shared authoritative candidate evaluator (read-only)
    rewards = [r for r in snap["rewards"] if r.get("is_active", True)]
    code_by_id = {str(a["id"]): a["activity_code"] for a in activities if a.get("id")}
    stackable_claims, highest_groups = evaluate_reward_candidates(
        rewards=rewards,
        activities=activities,
        day_vals=period_data["day_vals"],
        week_vals=period_data["week_vals"],
        challenge_vals=period_data["challenge_vals"],
        daily_map=period_data["daily_map"],
        completed_days=len(completed_days_set),
        longest_streak=longest_streak,
        challenge_completed=rule_done,
        ref_day=as_of,
        logs=period_data["synthetic_logs"],
        code_by_id=code_by_id,
    )

    eligible_rewards: list[dict[str, Any]] = []
    simulated_silver = 0
    simulated_xp = 0

    for claim in stackable_claims:
        rw = claim["reward"]
        eligible_rewards.append(
            _to_preview_reward_item(rw, claim["coins"], claim["xp"], claim["claim_key"], claim["scope_key"])
        )
        simulated_silver += int(claim["coins"])
        simulated_xp += int(claim["xp"])

    selected_grouped: list[dict[str, Any]] = []
    for (gname, skey), tier_list in sorted(highest_groups.items()):
        for rw, ckey in sorted(tier_list, key=lambda x: int(x[0].get("tier_order") or 0)):
            eligible_rewards.append(
                _to_preview_reward_item(rw, rw.get("coins") or 0, rw.get("xp_amount") or 0, ckey, skey)
            )
        top_rw, _ = max(tier_list, key=lambda x: int(x[0].get("tier_order") or 0))
        simulated_silver += int(top_rw.get("coins") or 0)
        simulated_xp += int(top_rw.get("xp_amount") or 0)
        selected_grouped.append({"reward_group": gname, "scope_key": skey, "selected": top_rw["reward_code"]})

    sr_preview = None
    sr_req = preview_input.get("streak_recovery_check")
    if sr_req is not None:
        if not isinstance(sr_req, dict):
            raise AdminValidationError("streak_recovery_check must be an object")
        sr_cfg = rules.get("streak_recovery") or {}
        raw_missed = sr_req.get("missed_date")
        if not raw_missed:
            raise AdminValidationError("streak_recovery_check.missed_date is required")
        try:
            missed_d = date.fromisoformat(str(raw_missed))
        except ValueError as exc:
            raise AdminValidationError("streak_recovery_check.missed_date must be YYYY-MM-DD") from exc

        recovery_method = str(sr_req.get("recovery_method") or "FREEZE")
        if recovery_method not in ("FREEZE", "COINS"):
            raise AdminValidationError("recovery_method must be FREEZE or COINS")

        try:
            tz = ZoneInfo(snap["timezone"])
        except Exception as exc:
            raise AdminValidationError(f"Invalid challenge timezone: {snap['timezone']}") from exc

        try:
            sr_preview = assess_freeze_request(
                policy={
                    "enabled": bool(sr_cfg.get("enabled", False)),
                    "recovery_days": int(sr_cfg.get("recovery_days") or 3),
                },
                state={
                    "strk_frz_count": _parse_nonneg_int(sr_req.get("prior_recoveries"), "prior_recoveries", 0),
                    "free_frz_count": _parse_nonneg_int(sr_req.get("free_freezes"), "free_freezes", 0),
                    "coin_balance": _parse_nonneg_int(sr_req.get("wallet_silver"), "wallet_silver", 0),
                },
                period="DAY",
                missed_period_start=missed_d,
                challenge_start_day=start_day,
                challenge_last_day=last_day,
                now=datetime.combine(missed_d + timedelta(days=1), datetime.min.time(), tzinfo=tz),
                timezone_name=snap["timezone"],
                completed=missed_d in completed_days_set,
                already_protected=False,
                previous_streak=_parse_nonneg_int(sr_req.get("previous_streak"), "previous_streak", 1),
                recovery_method=recovery_method,
            )
        except (ValueError, TypeError) as exc:
            raise AdminValidationError(str(exc)) from exc

    return {
        "challenge_id": challenge_id,
        "preview_only": True,
        "validation": validation,
        "completion_evaluation": {
            "is_completed": rule_done,
            "progress_percentage": round(rule_pct, 2),
            "completed_days": len(completed_days_set),
            "longest_streak": longest_streak,
            "daily_results": daily_results,
        },
        "reward_simulation": {
            "eligible_rewards": eligible_rewards,
            "highest_only_selections": selected_grouped,
            "simulated_silver": simulated_silver,
            "simulated_denomination": split_silver_balance(
                simulated_silver,
                silver_per_gold=snap.get("silver_per_gold_snapshot"),
            ),
            "simulated_xp": simulated_xp,
        },
        "streak_recovery_preview": sr_preview,
    }


def _clone_config_contents(
    cur,
    *,
    source_config_version_id: str,
    target_challenge_id: str,
    target_config_version_id: str,
) -> None:
    cur.execute(
        """
        SELECT id::text AS old_id, activity_code, activity_name, description,
               source_type, source_filter, target_value, target_unit,
               aggregation, is_required, is_active, sort_order
          FROM public.challenge_activities
         WHERE config_version_id = %s::uuid
         ORDER BY sort_order, activity_code
        """,
        (source_config_version_id,),
    )
    act_map: dict[str, str] = {}
    for a in cur.fetchall():
        new_act_id = str(uuid4())
        cur.execute(
            """
            INSERT INTO public.challenge_activities (
                id, challenge_id, config_version_id, activity_code,
                activity_name, description, source_type, source_filter,
                target_value, target_unit, aggregation, is_required,
                is_active, sort_order
            )
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            """,
            (
                new_act_id,
                target_challenge_id,
                target_config_version_id,
                a["activity_code"],
                a["activity_name"],
                a["description"],
                a["source_type"],
                Json(a["source_filter"] or {}),
                a["target_value"],
                a["target_unit"],
                a["aggregation"],
                a["is_required"],
                a["is_active"],
                a["sort_order"],
            ),
        )
        act_map[a["old_id"]] = new_act_id

    cur.execute(
        """
        SELECT activity_id::text AS old_activity_id, reward_code, reward_name,
               description, trigger_type, trigger_value, coins, xp_amount,
               reward_rule, evaluation_period, frequency, stacking_mode,
               reward_group, tier_order, reversal_policy,
               max_claims_per_day, max_claims_per_cycle, conditions, is_active
          FROM public.challenge_rewards
         WHERE config_version_id = %s::uuid
        """,
        (source_config_version_id,),
    )
    for r in cur.fetchall():
        mapped_act_id = act_map.get(r["old_activity_id"]) if r["old_activity_id"] else None
        cur.execute(
            """
            INSERT INTO public.challenge_rewards (
                challenge_id, config_version_id, activity_id, reward_code,
                reward_name, description, trigger_type, trigger_value,
                coins, xp_amount, reward_rule, evaluation_period, frequency,
                stacking_mode, reward_group, tier_order, reversal_policy,
                max_claims_per_day, max_claims_per_cycle, conditions, is_active
            )
            VALUES (
                %s::uuid, %s::uuid, %s::uuid, %s,
                %s, %s, %s, %s,
                %s, %s, %s, %s, %s,
                %s, %s, %s, %s,
                %s, %s, %s, %s
            )
            """,
            (
                target_challenge_id,
                target_config_version_id,
                mapped_act_id,
                r["reward_code"],
                r["reward_name"],
                r["description"],
                r["trigger_type"],
                r["trigger_value"],
                r["coins"],
                r["xp_amount"],
                Json(r["reward_rule"]) if r["reward_rule"] is not None else None,
                r["evaluation_period"],
                r["frequency"],
                r["stacking_mode"],
                r["reward_group"],
                r["tier_order"],
                r["reversal_policy"],
                r["max_claims_per_day"],
                r["max_claims_per_cycle"],
                Json(r["conditions"] or {}),
                r["is_active"],
            ),
        )


def duplicate_official_challenge(
    challenge_id: str,
    actor_user_id: str,
    *,
    new_title: str | None = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                snap = _load_challenge_snapshot(cur, challenge_id)
                if snap is None:
                    raise AdminChallengeNotFound("Challenge not found")
                new_challenge_id = str(uuid4())
                title = (new_title or f"{snap['title']} (Copy)")[:200]
                cur.execute(
                    """
                    INSERT INTO public.challenges (
                        id, template_id, title, description, instructions,
                        progress_prompt_text, card_image_key, metadata,
                        max_participants, status, created_by, challenge_kind,
                        timezone, published_at, is_reward_enabled
                    )
                    VALUES (
                        %s::uuid, %s::uuid, %s, %s, %s,
                        %s, %s, %s,
                        %s, 'ONGOING', %s::uuid, 'OFFICIAL',
                        %s, NULL, FALSE
                    )
                    """,
                    (
                        new_challenge_id,
                        snap["template_id"],
                        title,
                        snap["description"],
                        snap["instructions"],
                        snap["progress_prompt_text"],
                        snap["card_image_key"],
                        Json(snap.get("metadata") or {}),
                        snap["max_participants"],
                        actor_user_id,
                        snap["timezone"],
                    ),
                )
                new_cv_id = str(uuid4())
                cur.execute(
                    """
                    INSERT INTO public.challenge_config_versions (
                        id, challenge_id, version_number, status, duration_days,
                        completion_mode, rules, created_by, activity_reversal_policy,
                        reward_budget_silver, reward_budget_xp, enforce_reward_budget
                    )
                    VALUES (%s::uuid, %s::uuid, 1, 'DRAFT', %s, %s, %s, %s::uuid, %s, %s, %s, %s)
                    """,
                    (
                        new_cv_id,
                        new_challenge_id,
                        snap["duration_days"],
                        snap["completion_mode"],
                        Json(snap.get("rules") or {}),
                        actor_user_id,
                        snap["activity_reversal_policy"],
                        snap["reward_budget_silver"],
                        snap["reward_budget_xp"],
                        bool(snap.get("enforce_reward_budget", False)),
                    ),
                )
                _clone_config_contents(
                    cur,
                    source_config_version_id=snap["config_version_id"],
                    target_challenge_id=new_challenge_id,
                    target_config_version_id=new_cv_id,
                )
                record_admin_audit(
                    cur,
                    challenge_id=new_challenge_id,
                    config_version_id=new_cv_id,
                    actor_user_id=actor_user_id,
                    action="DUPLICATE_CHALLENGE",
                    details={"source_challenge_id": challenge_id},
                )
                return {
                    "challenge_id": new_challenge_id,
                    "config_version_id": new_cv_id,
                    "version_number": 1,
                    "config_status": "DRAFT",
                    "title": title,
                    "source_challenge_id": challenge_id,
                }
    finally:
        conn.close()


def create_new_challenge_version(
    challenge_id: str,
    actor_user_id: str,
    *,
    expected_version_lock: int | None = None,
) -> dict[str, Any]:
    """Create a new DRAFT config version without altering existing participants' pinned versions."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, challenge_kind, status, archived_at, version_lock
                      FROM public.challenges
                     WHERE id = %s::uuid
                       FOR UPDATE
                    """,
                    (challenge_id,),
                )
                c = cur.fetchone()
                if c is None:
                    raise AdminChallengeNotFound("Challenge not found")
                if c["challenge_kind"] != "OFFICIAL" or c["status"] != "ONGOING" or c["archived_at"] is not None:
                    raise AdminConflictError("Challenge cannot accept a new version in its current state")
                if expected_version_lock is not None and int(c["version_lock"]) != int(expected_version_lock):
                    raise AdminConflictError("Version lock mismatch; challenge was modified concurrently")

                cur.execute(
                    """
                    SELECT id::text AS id, version_number, status, duration_days,
                           completion_mode, rules, activity_reversal_policy,
                           reward_budget_silver, reward_budget_xp, enforce_reward_budget
                      FROM public.challenge_config_versions
                     WHERE challenge_id = %s::uuid
                     ORDER BY version_number DESC
                     LIMIT 1
                       FOR UPDATE
                    """,
                    (challenge_id,),
                )
                latest = cur.fetchone()
                if latest is None:
                    raise AdminChallengeNotFound("No base config version found")
                if latest["status"] == "DRAFT":
                    raise AdminConflictError("A DRAFT version already exists; edit or publish it first")

                next_version = int(latest["version_number"]) + 1
                new_cv_id = str(uuid4())
                cur.execute(
                    """
                    INSERT INTO public.challenge_config_versions (
                        id, challenge_id, version_number, status, duration_days,
                        completion_mode, rules, created_by, activity_reversal_policy,
                        reward_budget_silver, reward_budget_xp, enforce_reward_budget
                    )
                    VALUES (%s::uuid, %s::uuid, %s, 'DRAFT', %s, %s, %s, %s::uuid, %s, %s, %s, %s)
                    """,
                    (
                        new_cv_id,
                        challenge_id,
                        next_version,
                        latest["duration_days"],
                        latest["completion_mode"],
                        Json(latest["rules"] or {}),
                        actor_user_id,
                        latest["activity_reversal_policy"],
                        latest["reward_budget_silver"],
                        latest["reward_budget_xp"],
                        bool(latest.get("enforce_reward_budget", False)),
                    ),
                )
                _clone_config_contents(
                    cur,
                    source_config_version_id=latest["id"],
                    target_challenge_id=challenge_id,
                    target_config_version_id=new_cv_id,
                )
                cur.execute(
                    "UPDATE public.challenges SET version_lock = version_lock + 1, updated_at = NOW() WHERE id = %s::uuid",
                    (challenge_id,),
                )
                record_admin_audit(
                    cur,
                    challenge_id=challenge_id,
                    config_version_id=new_cv_id,
                    actor_user_id=actor_user_id,
                    action="CREATE_CONFIG_VERSION",
                    details={"previous_version": latest["version_number"], "new_version": next_version},
                )
                return {
                    "challenge_id": challenge_id,
                    "config_version_id": new_cv_id,
                    "version_number": next_version,
                    "config_status": "DRAFT",
                }
    finally:
        conn.close()


def list_challenge_versions(challenge_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT 1 FROM public.challenges WHERE id = %s::uuid", (challenge_id,))
            if cur.fetchone() is None:
                raise AdminChallengeNotFound("Challenge not found")
            cur.execute(
                """
                SELECT cv.id::text AS id, cv.version_number, cv.status,
                       cv.duration_days, cv.completion_mode, cv.activity_reversal_policy,
                       cv.reward_budget_silver, cv.reward_budget_xp, cv.enforce_reward_budget,
               cv.silver_per_gold_snapshot,
                       cv.created_at, cv.published_at,
                       COUNT(p.id)::int AS participant_count
                  FROM public.challenge_config_versions cv
                  LEFT JOIN public.challenge_participants p ON p.config_version_id = cv.id
                 WHERE cv.challenge_id = %s::uuid
                 GROUP BY cv.id
                 ORDER BY cv.version_number DESC
                """,
                (challenge_id,),
            )
            return {"challenge_id": challenge_id, "versions": [dict(r) for r in cur.fetchall()]}
    finally:
        conn.close()


def archive_official_challenge(
    challenge_id: str,
    actor_user_id: str,
    *,
    reason: str,
    expected_version_lock: int | None = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, challenge_kind, archived_at, version_lock
                      FROM public.challenges
                     WHERE id = %s::uuid
                       FOR UPDATE
                    """,
                    (challenge_id,),
                )
                c = cur.fetchone()
                if c is None:
                    raise AdminChallengeNotFound("Challenge not found")
                if expected_version_lock is not None and int(c["version_lock"]) != int(expected_version_lock):
                    raise AdminConflictError("Version lock mismatch")
                if c["archived_at"] is not None:
                    raise AdminConflictError("Challenge is already archived")

                cur.execute(
                    """
                    UPDATE public.challenges
                       SET archived_at = NOW(),
                           archived_by = %s::uuid,
                           version_lock = version_lock + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                     RETURNING archived_at, version_lock
                    """,
                    (actor_user_id, challenge_id),
                )
                upd = cur.fetchone()
                record_admin_audit(
                    cur,
                    challenge_id=challenge_id,
                    actor_user_id=actor_user_id,
                    action="ARCHIVE_CHALLENGE",
                    reason=reason,
                )
                return {
                    "challenge_id": challenge_id,
                    "archived": True,
                    "archived_at": upd["archived_at"],
                    "version_lock": upd["version_lock"],
                }
    finally:
        conn.close()


def list_admin_participants(
    challenge_id: str,
    *,
    search: str | None = None,
    status: str | None = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT 1 FROM public.challenges WHERE id = %s::uuid", (challenge_id,))
            if cur.fetchone() is None:
                raise AdminChallengeNotFound("Challenge not found")

            where = ["p.challenge_id = %s::uuid"]
            params: list[Any] = [challenge_id]
            if status:
                where.append("p.status = %s")
                params.append(status.strip().upper())
            if search:
                where.append("(p.user_id::text ILIKE %s OR COALESCE(u.full_name, u.username, '') ILIKE %s)")
                like = f"%{search.strip()}%"
                params.extend([like, like])

            where_sql = " AND ".join(where)
            cur.execute(
                f"""
                SELECT COUNT(*) AS total
                  FROM public.challenge_participants p
                  LEFT JOIN public.profiles u ON u.id = p.user_id
                 WHERE {where_sql}
                """,
                params,
            )
            total = int(cur.fetchone()["total"])

            cur.execute(
                f"""
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       u.full_name, u.username,
                       p.config_version_id::text AS config_version_id,
                       cv.version_number, p.status, p.progress, p.steps_logged,
                       p.free_frz_count, p.strk_frz_count,
                       p.joined_at, p.cycle_started_at, p.cycle_ends_at
                  FROM public.challenge_participants p
                  LEFT JOIN public.profiles u ON u.id = p.user_id
                  LEFT JOIN public.challenge_config_versions cv ON cv.id = p.config_version_id
                 WHERE {where_sql}
                 ORDER BY p.joined_at DESC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            return {
                "challenge_id": challenge_id,
                "total": total,
                "items": [dict(r) for r in cur.fetchall()],
            }
    finally:
        conn.close()


def get_admin_participant_detail(challenge_id: str, participant_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id,
                       p.config_version_id::text AS config_version_id,
                       cv.version_number, p.status, p.progress, p.steps_logged,
                       p.free_frz_count, p.strk_frz_count,
                       p.granted_freeze_milestones,
                       p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone
                  FROM public.challenge_participants p
                  LEFT JOIN public.challenge_config_versions cv ON cv.id = p.config_version_id
                 WHERE p.challenge_id = %s::uuid AND p.id = %s::uuid
                """,
                (challenge_id, participant_id),
            )
            p = cur.fetchone()
            if p is None:
                raise AdminChallengeNotFound("Participant not found")

            cur.execute(
                """
                SELECT activity_date, completed_activities, required_activities,
                       is_completed, current_streak, longest_streak
                  FROM public.challenge_daily_progress
                 WHERE participant_id = %s::uuid AND challenge_id = %s::uuid
                 ORDER BY activity_date ASC
                """,
                (participant_id, challenge_id),
            )
            daily_history = [dict(r) for r in cur.fetchall()]

            cur.execute(
                """
                SELECT id::text AS id, reward_id::text AS reward_id, claim_key,
                       coins_awarded, xp_awarded, reversal_status,
                       reversed_coins, reversed_xp, awarded_at
                  FROM public.challenge_reward_claims
                 WHERE participant_id = %s::uuid AND challenge_id = %s::uuid
                 ORDER BY awarded_at DESC
                """,
                (participant_id, challenge_id),
            )
            reward_claims = [dict(r) for r in cur.fetchall()]

            cur.execute(
                """
                SELECT id::text AS id, missed_period_start, recovery_method,
                       action_type, source_mode, status, coins_spent,
                       coin_transaction_id::text AS coin_transaction_id,
                       created_at, refunded_at
                  FROM public.challenge_streak_recoveries
                 WHERE participant_id = %s::uuid AND challenge_id = %s::uuid
                 ORDER BY created_at DESC
                """,
                (participant_id, challenge_id),
            )
            streak_recoveries = [dict(r) for r in cur.fetchall()]

            return {
                "participant": dict(p),
                "daily_history": daily_history,
                "reward_claims": reward_claims,
                "streak_recoveries": streak_recoveries,
            }
    finally:
        conn.close()


def perform_admin_participant_action(
    challenge_id: str,
    participant_id: str,
    actor_user_id: str,
    *,
    action: str,
    reason: str,
    claim_id: str | None = None,
) -> dict[str, Any]:
    if not reason or not reason.strip():
        raise AdminValidationError("Audited reason is required")
    action_u = action.strip().upper()
    if action_u not in ("ABORT", "RECONCILE", "REVERSE_REWARD_CLAIM"):
        raise AdminValidationError("Unsupported participant action")

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT p.id::text AS id, p.user_id::text AS user_id,
                           p.config_version_id::text AS config_version_id, p.status
                      FROM public.challenge_participants p
                     WHERE p.challenge_id = %s::uuid AND p.id = %s::uuid
                       FOR UPDATE
                    """,
                    (challenge_id, participant_id),
                )
                p = cur.fetchone()
                if p is None:
                    raise AdminChallengeNotFound("Participant not found")

                details: dict[str, Any] = {"previous_status": p["status"]}
                if action_u == "ABORT":
                    if p["status"] != "ACTIVE":
                        raise AdminConflictError("Only ACTIVE participants can be aborted")
                    cur.execute(
                        "UPDATE public.challenge_participants SET status = 'ABORTED' WHERE id = %s::uuid",
                        (participant_id,),
                    )
                    details["new_status"] = "ABORTED"
                elif action_u == "RECONCILE":
                    import services.official_challenge_activity as oca_svc

                    cur.execute(
                        """
                        SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                               p.challenge_id::text AS challenge_id, p.config_version_id::text AS config_version_id,
                               p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                               p.timezone, p.free_frz_count, p.strk_frz_count,
                               p.granted_freeze_milestones,
                               EXISTS (
                                   SELECT 1 FROM public.challenge_rewards rw
                                    WHERE rw.config_version_id = p.config_version_id AND rw.is_active
                               ) AS is_reward_enabled,
                               COALESCE(cv.presentation->>'timezone', c.timezone) AS challenge_timezone, c.start_at AS challenge_starts_at,
                               c.end_at AS challenge_ends_at,
                               cv.duration_days, cv.completion_mode, cv.rules, cv.activity_reversal_policy
                          FROM public.challenge_participants p
                          JOIN public.challenges c ON c.id = p.challenge_id
                          JOIN public.challenge_config_versions cv ON cv.id = p.config_version_id
                         WHERE p.id = %s::uuid
                        """,
                        (participant_id,),
                    )
                    full_p = cur.fetchone()
                    _, _, tz = oca_svc._effective_window(full_p)
                    sync_res = oca_svc._sync_participant_completion_and_rewards(cur, full_p, tz)
                    details["new_status"] = sync_res["status"]
                    details["sync_result"] = sync_res
                elif action_u == "REVERSE_REWARD_CLAIM":
                    if not claim_id:
                        raise AdminValidationError("claim_id is required for REVERSE_REWARD_CLAIM")
                    cur.execute(
                        """
                        SELECT id::text AS id, user_id::text AS user_id,
                               coins_awarded, xp_awarded, reversal_status,
                               coin_transaction_id::text AS coin_transaction_id,
                               xp_transaction_id::text AS xp_transaction_id
                          FROM public.challenge_reward_claims
                         WHERE id = %s::uuid AND participant_id = %s::uuid AND challenge_id = %s::uuid
                           FOR UPDATE
                        """,
                        (claim_id, participant_id, challenge_id),
                    )
                    cl = cur.fetchone()
                    if cl is None:
                        raise AdminChallengeNotFound("Reward claim not found")
                    if cl["reversal_status"] in ("COMPLETED", "PARTIAL", "PENDING"):
                        raise AdminConflictError("Reward claim already reversed")
                    reversed_coins = 0
                    reversal_status = "COMPLETED"
                    if cl["coin_transaction_id"]:
                        reversal = reverse_transaction(
                            user_id=cl["user_id"],
                            original_transaction_id=cl["coin_transaction_id"],
                            reason=f"Admin reversal: {reason}",
                            idempotency_key=f"admin-rev-coin:{claim_id}",
                            cur=cur,
                        )
                        reversed_coins = reversal["recovered_silver"]
                        if reversal["outstanding_added_silver"]:
                            reversal_status = "PARTIAL" if reversed_coins else "PENDING"
                    if cl["xp_transaction_id"]:
                        reverse_xp(
                            user_id=cl["user_id"],
                            original_transaction_id=cl["xp_transaction_id"],
                            reason=f"Admin reversal: {reason}",
                            idempotency_key=f"admin-rev-xp:{claim_id}",
                            cur=cur,
                        )
                    cur.execute(
                        """
                        UPDATE public.challenge_reward_claims
                           SET reversal_status = %s,
                               reversed_coins = %s,
                               reversed_xp = xp_awarded,
                               reversal_requested_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (reversal_status, reversed_coins, claim_id),
                    )
                    details["reversed_claim_id"] = claim_id

                audit_id = record_admin_audit(
                    cur,
                    challenge_id=challenge_id,
                    config_version_id=p["config_version_id"],
                    participant_id=participant_id,
                    actor_user_id=actor_user_id,
                    action=f"PARTICIPANT_{action_u}",
                    reason=reason.strip(),
                    details=details,
                )
                return {"success": True, "audit_id": audit_id, "action": action_u, "details": details}
    finally:
        conn.close()


def get_admin_challenge_analytics(challenge_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            snap = _load_challenge_snapshot(cur, challenge_id)
            if snap is None:
                raise AdminChallengeNotFound("Challenge not found")

            cur.execute(
                """
                SELECT COUNT(*)::int AS total,
                       COUNT(*) FILTER (WHERE status = 'ACTIVE')::int AS active,
                       COUNT(*) FILTER (WHERE status = 'COMPLETED')::int AS completed,
                       COUNT(*) FILTER (WHERE status = 'FAILED')::int AS failed,
                       COUNT(*) FILTER (WHERE status = 'ABORTED')::int AS withdrawn
                  FROM public.challenge_participants
                 WHERE challenge_id = %s::uuid
                """,
                (challenge_id,),
            )
            counts = dict(cur.fetchone())
            total = counts["total"]
            completion_rate = round((counts["completed"] / total) * 100.0, 2) if total > 0 else 0.0

            cur.execute(
                """
                SELECT activity_date,
                       COUNT(DISTINCT participant_id)::int AS participants,
                       COUNT(*) FILTER (WHERE is_completed)::int AS completed_days
                  FROM public.challenge_daily_progress
                 WHERE challenge_id = %s::uuid
                 GROUP BY activity_date
                 ORDER BY activity_date ASC
                """,
                (challenge_id,),
            )
            daily_participation = [
                {
                    "date": r["activity_date"].isoformat(),
                    "participants": r["participants"],
                    "completed_days": r["completed_days"],
                }
                for r in cur.fetchall()
            ]

            cur.execute(
                """
                SELECT ca.activity_code,
                       COUNT(DISTINCT cal.participant_id)::int AS participants_logged,
                       COUNT(cal.id)::int AS total_logs
                  FROM public.challenge_activities ca
                  LEFT JOIN public.challenge_activity_logs cal
                    ON cal.activity_id = ca.id AND cal.challenge_id = %s::uuid
                 WHERE ca.config_version_id = %s::uuid
                 GROUP BY ca.activity_code
                 ORDER BY ca.activity_code
                """,
                (challenge_id, snap["config_version_id"]),
            )
            activity_stats = [
                {
                    "activity_code": r["activity_code"],
                    "participants_logged": r["participants_logged"],
                    "participation_rate_pct": round((r["participants_logged"] / total) * 100.0, 2) if total > 0 else 0.0,
                    "total_logs": r["total_logs"],
                }
                for r in cur.fetchall()
            ]

            cur.execute(
                """
                SELECT COALESCE(SUM(coins_awarded), 0)::int AS gross_silver,
                       COALESCE(SUM(reversed_coins), 0)::int AS reversed_silver,
                       COALESCE(SUM(xp_awarded), 0)::int AS gross_xp,
                       COALESCE(SUM(reversed_xp), 0)::int AS reversed_xp,
                       COUNT(*) FILTER (WHERE reversal_status IN ('COMPLETED', 'PARTIAL'))::int AS reversal_count
                  FROM public.challenge_reward_claims
                 WHERE challenge_id = %s::uuid
                """,
                (challenge_id,),
            )
            rw = dict(cur.fetchone())
            net_silver = max(0, rw["gross_silver"] - rw["reversed_silver"])
            net_xp = max(0, rw["gross_xp"] - rw["reversed_xp"])

            cur.execute(
                """
                SELECT COUNT(*) FILTER (WHERE action_type = 'FREEZE' AND status = 'APPLIED')::int AS freezes_applied,
                       COUNT(*) FILTER (WHERE action_type = 'REPAIR' AND status = 'APPLIED')::int AS repairs_applied,
                       COUNT(*) FILTER (WHERE status = 'REFUNDED')::int AS recoveries_refunded
                  FROM public.challenge_streak_recoveries
                 WHERE challenge_id = %s::uuid
                """,
                (challenge_id,),
            )
            sr = dict(cur.fetchone())

            budget_silver = snap.get("reward_budget_silver")
            budget_xp = snap.get("reward_budget_xp")
            return {
                "challenge_id": challenge_id,
                "enrollments": counts,
                "challenge_completion_rate_pct": completion_rate,
                "daily_participation": daily_participation,
                "activity_completion": activity_stats,
                "rewards": {
                    "net_silver": net_silver,
                    "net_denomination": split_silver_balance(net_silver),
                    "reversed_silver": rw["reversed_silver"],
                    "net_xp": net_xp,
                    "reversed_xp": rw["reversed_xp"],
                    "reversal_count": rw["reversal_count"],
                },
                "streak_protection": sr,
                "budget_utilization": {
                    "enforce_reward_budget": bool(snap.get("enforce_reward_budget", False)),
                    "budget_silver": budget_silver,
                    "used_silver": net_silver,
                    "silver_utilization_pct": round((net_silver / budget_silver) * 100.0, 2) if budget_silver else None,
                    "budget_xp": budget_xp,
                    "used_xp": net_xp,
                    "xp_utilization_pct": round((net_xp / budget_xp) * 100.0, 2) if budget_xp else None,
                },
            }
    finally:
        conn.close()
