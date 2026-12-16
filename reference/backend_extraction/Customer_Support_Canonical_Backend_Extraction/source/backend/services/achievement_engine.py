"""UCGE Phase 8 — Universal Achievement Engine."""

from __future__ import annotations

from collections import defaultdict
from contextvars import ContextVar
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import logging
from typing import Any
from zoneinfo import ZoneInfo

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import get_linked_user_ids, resolve_canonical_user_id as get_canonical_user_id
from repositories.profiles import _get_connection
from services.wallet_service import (
    credit_wallet,
    get_silver_per_gold,
    normalize_to_silver,
    reverse_transaction,
    split_silver_balance,
)
from services.xp_service import credit_xp, reverse_xp

logger = logging.getLogger(__name__)
_ACHIEVEMENT_EVAL_ACTIVE: ContextVar[bool] = ContextVar("ucge_achievement_eval_active", default=False)


def current_utc_now() -> datetime:
    """Return current UTC timestamp (patchable in tests for deterministic time control)."""
    return datetime.now(timezone.utc)


class AchievementNotFound(Exception):
    pass


class AchievementValidationError(Exception):
    pass


def _period_key_and_bounds(
    period: str,
    now_utc: datetime | None = None,
    timezone_name: str = "UTC",
) -> tuple[str, datetime | None, datetime | None]:
    now = now_utc or current_utc_now()
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)
    try:
        tz = ZoneInfo(timezone_name or "UTC")
    except Exception:
        tz = timezone.utc
    local_now = now.astimezone(tz)
    if period == "DAILY":
        start = local_now.replace(hour=0, minute=0, second=0, microsecond=0)
        end = start + timedelta(days=1)
        return start.date().isoformat(), start.astimezone(timezone.utc), end.astimezone(timezone.utc)
    if period == "WEEKLY":
        start = (local_now - timedelta(days=local_now.weekday())).replace(hour=0, minute=0, second=0, microsecond=0)
        end = start + timedelta(days=7)
        iso = start.isocalendar()
        return f"{iso.year}-W{iso.week:02d}", start.astimezone(timezone.utc), end.astimezone(timezone.utc)
    if period == "MONTHLY":
        start = local_now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
        end = start.replace(year=start.year + 1, month=1) if start.month == 12 else start.replace(month=start.month + 1)
        return f"{start.year}-{start.month:02d}", start.astimezone(timezone.utc), end.astimezone(timezone.utc)
    return "lifetime", None, None


def validate_achievement_rule_ast(node: Any, depth: int = 0) -> None:
    if not isinstance(node, dict) or depth > 8:
        raise AchievementValidationError("rule_ast must be an object (max depth 8)")
    op = node.get("op")
    if op in ("ALL", "ANY", "AT_LEAST"):
        children = node.get("rules")
        if not isinstance(children, list) or not 1 <= len(children) <= 20:
            raise AchievementValidationError(f"Invalid {op} children")
        if op == "AT_LEAST":
            m = node.get("minimum")
            if type(m) is not int or not 1 <= m <= len(children):
                raise AchievementValidationError("AT_LEAST minimum must be within child count")
        for c in children:
            validate_achievement_rule_ast(c, depth + 1)
    elif op == "ACTIVITY_TARGET":
        if not isinstance(node.get("source_type"), str) or not node["source_type"].strip():
            raise AchievementValidationError("ACTIVITY_TARGET requires source_type")
        if float(node.get("target_value", 0)) <= 0:
            raise AchievementValidationError("ACTIVITY_TARGET target_value must be positive")
    elif op == "ACTIVITY_COUNT":
        if not isinstance(node.get("source_type"), str) or not node["source_type"].strip():
            raise AchievementValidationError("ACTIVITY_COUNT requires source_type")
        if int(node.get("target_count", 0)) < 1:
            raise AchievementValidationError("ACTIVITY_COUNT target_count must be >= 1")
    elif op == "CHALLENGE_COMPLETIONS":
        if int(node.get("target_count", 0)) < 1:
            raise AchievementValidationError("CHALLENGE_COMPLETIONS target_count must be >= 1")
    elif op == "STREAK":
        if int(node.get("days", 0)) < 1:
            raise AchievementValidationError("STREAK days must be >= 1")
    elif op == "XP_MIN":
        if int(node.get("minimum", 0)) < 1:
            raise AchievementValidationError("XP_MIN minimum must be >= 1")
    elif op == "RANK_ORDER_MIN":
        if int(node.get("minimum", 0)) < 1:
            raise AchievementValidationError("RANK_ORDER_MIN minimum must be >= 1")
    else:
        raise AchievementValidationError(f"Unsupported achievement operator: {op}")


def _rule_references_source(node: Any, source_type: str) -> bool:
    if not isinstance(node, dict):
        return False
    if node.get("source_type") == source_type:
        return True
    return any(_rule_references_source(c, source_type) for c in (node.get("rules") or []))


def validate_achievement_config(payload: dict[str, Any]) -> dict[str, Any]:
    errors: list[str] = []
    try:
        validate_achievement_rule_ast(payload.get("rule_ast"))
    except AchievementValidationError as exc:
        errors.append(str(exc))

    gold = int(payload.get("gold_amount") or 0)
    silver = int(payload.get("silver_amount") or 0)
    xp = int(payload.get("xp_amount") or 0)
    if gold < 0 or silver < 0 or xp < 0:
        errors.append("Reward amounts cannot be negative")
    if _rule_references_source(payload.get("rule_ast"), "RUNNING_DISTANCE") and (gold > 0 or silver > 0 or xp > 0):
        from services.activity_adapters import is_running_rewards_enabled

        if not is_running_rewards_enabled():
            errors.append(
                "Reward-bearing RUNNING_DISTANCE achievements are blocked until running rewards are enabled"
            )
    coins = normalize_to_silver(gold=gold, silver=silver, require_positive=False) if gold >= 0 and silver >= 0 else 0
    return {
        "valid": len(errors) == 0,
        "errors": errors,
        "normalized_silver": coins,
        "denomination": split_silver_balance(coins),
        "xp_amount": xp,
    }


def create_achievement(payload: dict[str, Any], admin_id: str) -> dict[str, Any]:
    val = validate_achievement_config(payload)
    if not val["valid"]:
        raise AchievementValidationError("; ".join(val["errors"]))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                ratio_snap = get_silver_per_gold(cur=cur)
                cur.execute(
                    """
                    INSERT INTO public.achievement_definitions (
                        code, name, description, icon, eligibility_rules, rule_ast,
                        evaluation_period, repeatable, max_unlocks,
                        gold_amount, silver_amount, coins, xp_amount,
                        reversal_policy, is_active, is_visible, created_by,
                        silver_per_gold_snapshot
                    )
                    VALUES (
                        %s, %s, %s, %s, %s, %s,
                        %s, %s, %s,
                        %s, %s, %s, %s,
                        %s, %s, %s, %s::uuid, %s
                    )
                    RETURNING id::text AS id, code, name, description, icon,
                              eligibility_rules, rule_ast, evaluation_period,
                              repeatable, max_unlocks, gold_amount, silver_amount,
                              coins, xp_amount, reversal_policy, is_active, is_visible,
                              silver_per_gold_snapshot, created_at, updated_at
                    """,
                    (
                        payload["code"],
                        payload["name"],
                        payload.get("description"),
                        payload.get("icon"),
                        Json(payload.get("eligibility_rules") or {}),
                        Json(payload["rule_ast"]),
                        payload.get("evaluation_period", "LIFETIME"),
                        bool(payload.get("repeatable", False)),
                        payload.get("max_unlocks"),
                        int(payload.get("gold_amount") or 0),
                        int(payload.get("silver_amount") or 0),
                        val["normalized_silver"],
                        int(payload.get("xp_amount") or 0),
                        payload.get("reversal_policy", "RETAIN"),
                        bool(payload.get("is_active", True)),
                        bool(payload.get("is_visible", True)),
                        admin_id,
                        ratio_snap,
                    ),
                )
                return dict(cur.fetchone())
    finally:
        conn.close()


def update_achievement(achievement_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    val = validate_achievement_config(payload)
    if not val["valid"]:
        raise AchievementValidationError("; ".join(val["errors"]))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.achievement_definitions
                       SET code = %s, name = %s, description = %s, icon = %s,
                           eligibility_rules = %s, rule_ast = %s,
                           evaluation_period = %s, repeatable = %s, max_unlocks = %s,
                           gold_amount = %s, silver_amount = %s, coins = %s, xp_amount = %s,
                           reversal_policy = %s, is_active = %s, is_visible = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, code, name, description, icon,
                              eligibility_rules, rule_ast, evaluation_period,
                              repeatable, max_unlocks, gold_amount, silver_amount,
                              coins, xp_amount, reversal_policy, is_active, is_visible,
                              created_at, updated_at
                    """,
                    (
                        payload["code"],
                        payload["name"],
                        payload.get("description"),
                        payload.get("icon"),
                        Json(payload.get("eligibility_rules") or {}),
                        Json(payload["rule_ast"]),
                        payload.get("evaluation_period", "LIFETIME"),
                        bool(payload.get("repeatable", False)),
                        payload.get("max_unlocks"),
                        int(payload.get("gold_amount") or 0),
                        int(payload.get("silver_amount") or 0),
                        val["normalized_silver"],
                        int(payload.get("xp_amount") or 0),
                        payload.get("reversal_policy", "RETAIN"),
                        bool(payload.get("is_active", True)),
                        bool(payload.get("is_visible", True)),
                        achievement_id,
                    ),
                )
                row = cur.fetchone()
                if row is None:
                    raise AchievementNotFound("Achievement not found")
                return dict(row)
    finally:
        conn.close()


def set_achievement_active(achievement_id: str, is_active: bool) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.achievement_definitions
                       SET is_active = %s, updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, code, name, is_active, updated_at
                    """,
                    (is_active, achievement_id),
                )
                row = cur.fetchone()
                if row is None:
                    raise AchievementNotFound("Achievement not found")
                return dict(row)
    finally:
        conn.close()


def list_achievements(*, active_only: bool = True) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            where = "is_active = TRUE AND is_visible = TRUE" if active_only else "1=1"
            cur.execute(
                f"""
                SELECT id::text AS id, code, name, description, icon,
                       eligibility_rules, rule_ast, evaluation_period,
                       repeatable, max_unlocks, gold_amount, silver_amount,
                       coins, xp_amount, reversal_policy, is_active, is_visible,
                       created_at, updated_at
                  FROM public.achievement_definitions
                 WHERE {where}
                 ORDER BY created_at DESC
                """
            )
            return [dict(r) for r in cur.fetchall()]
    finally:
        conn.close()


def _load_user_metrics(cur, linked_ids: list[str], start_dt: datetime | None, end_dt: datetime | None) -> dict[str, Any]:
    time_sql = ""
    params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        time_sql = " AND cal.event_at >= %s AND cal.event_at < %s"
        params.extend([start_dt, end_dt])

    cur.execute(
        f"""
        SELECT ca.source_type,
               COALESCE(SUM(cal.completed_value), 0)::numeric AS total_value,
               COUNT(cal.id)::int AS total_count
          FROM public.challenge_activity_logs cal
          JOIN public.challenge_activities ca ON ca.id = cal.activity_id
          JOIN public.challenge_participants p ON p.id = cal.participant_id
         WHERE p.user_id = ANY(%s::uuid[]) AND cal.status = 'COMPLETED' {time_sql}
         GROUP BY ca.source_type
        """,
        params,
    )
    act_totals: dict[str, float] = defaultdict(float)
    act_counts: dict[str, int] = defaultdict(int)
    for r in cur.fetchall():
        act_totals[r["source_type"]] = float(r["total_value"])
        act_counts[r["source_type"]] = int(r["total_count"])

    # Authoritative non-challenge activity sources (independent of challenge enrollment)
    step_where = "user_id = ANY(%s::uuid[])"
    step_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        step_where += " AND activity_date >= %s::date AND activity_date < %s::date"
        step_params.extend([start_dt.date(), end_dt.date()])
    cur.execute(
        f"SELECT COALESCE(SUM(step_count), 0)::numeric AS val, COUNT(*)::int AS cnt FROM public.user_daily_steps WHERE {step_where}",
        step_params,
    )
    sr = cur.fetchone()
    if sr:
        act_totals["STEP_COUNT"] = max(act_totals["STEP_COUNT"], float(sr["val"]))
        act_counts["STEP_COUNT"] = max(act_counts["STEP_COUNT"], int(sr["cnt"]))

    nut_where = "user_id = ANY(%s::uuid[])"
    nut_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        nut_where += " AND created_at >= %s AND created_at < %s"
        nut_params.extend([start_dt, end_dt])
    cur.execute(
        f"SELECT COUNT(*)::int AS cnt FROM public.nutrition_diary WHERE {nut_where}",
        nut_params,
    )
    nr = cur.fetchone()
    if nr:
        act_totals["NUTRITION_DIARY"] = max(act_totals["NUTRITION_DIARY"], float(nr["cnt"]))
        act_counts["NUTRITION_DIARY"] = max(act_counts["NUTRITION_DIARY"], int(nr["cnt"]))

    wo_where = "user_id = ANY(%s::uuid[]) AND status = 'completed'"
    wo_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        wo_where += " AND completed_at >= %s AND completed_at < %s"
        wo_params.extend([start_dt, end_dt])
    cur.execute(
        f"SELECT COUNT(*)::int AS cnt FROM public.workout_sessions WHERE {wo_where}",
        wo_params,
    )
    wr = cur.fetchone()
    if wr:
        act_totals["WORKOUT_SESSION"] = max(act_totals["WORKOUT_SESSION"], float(wr["cnt"]))
        act_counts["WORKOUT_SESSION"] = max(act_counts["WORKOUT_SESSION"], int(wr["cnt"]))

    vit_where = "user_id = ANY(%s::uuid[])"
    vit_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        vit_where += " AND recorded_at >= %s AND recorded_at < %s"
        vit_params.extend([start_dt, end_dt])
    cur.execute(
        f"SELECT COUNT(*)::int AS cnt FROM public.user_vitals WHERE {vit_where}",
        vit_params,
    )
    vr = cur.fetchone()
    if vr:
        act_totals["USER_VITAL"] = max(act_totals["USER_VITAL"], float(vr["cnt"]))
        act_counts["USER_VITAL"] = max(act_counts["USER_VITAL"], int(vr["cnt"]))

    st_where = "user_id = ANY(%s::uuid[]) AND deleted_at IS NULL"
    st_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        st_where += " AND created_at >= %s AND created_at < %s"
        st_params.extend([start_dt, end_dt])
    cur.execute(
        f"SELECT COUNT(*)::int AS cnt FROM public.stories WHERE {st_where}",
        st_params,
    )
    str_row = cur.fetchone()
    if str_row:
        act_totals["STORY"] = max(act_totals["STORY"], float(str_row["cnt"]))
        act_counts["STORY"] = max(act_counts["STORY"], int(str_row["cnt"]))

    run_where = (
        "user_id = ANY(%s::uuid[]) AND status = 'COMPLETED' "
        "AND validation_status = 'ACCEPTED' AND distance_metres > 0"
    )
    run_params: list[Any] = [linked_ids]
    if start_dt is not None and end_dt is not None:
        run_where += " AND ended_at >= %s AND ended_at < %s"
        run_params.extend([start_dt, end_dt])
    cur.execute(
        f"SELECT COALESCE(SUM(distance_metres), 0)::numeric AS val, COUNT(*)::int AS cnt FROM public.running_sessions WHERE {run_where}",
        run_params,
    )
    run_row = cur.fetchone()
    if run_row:
        act_totals["RUNNING_DISTANCE"] = max(act_totals["RUNNING_DISTANCE"], float(run_row["val"]))
        act_counts["RUNNING_DISTANCE"] = max(act_counts["RUNNING_DISTANCE"], int(run_row["cnt"]))

    comp_params: list[Any] = [linked_ids]
    comp_time = ""
    if start_dt is not None and end_dt is not None:
        comp_time = " AND p.joined_at >= %s AND p.joined_at < %s"
        comp_params.extend([start_dt, end_dt])
    cur.execute(
        f"""
        SELECT COUNT(*)::int AS completed_challenges
          FROM public.challenge_participants p
         WHERE p.user_id = ANY(%s::uuid[]) AND p.status = 'COMPLETED' {comp_time}
        """,
        comp_params,
    )
    completed_challenges = int(cur.fetchone()["completed_challenges"])

    cur.execute(
        """
        SELECT COALESCE(MAX(cdp.longest_streak), 0)::int AS actual_streak,
               (
                   COALESCE(MAX(cdp.longest_streak), 0)
                   + COALESCE((
                       SELECT COUNT(*)::int
                         FROM public.challenge_streak_recoveries csr
                         JOIN public.challenge_participants cp ON cp.id = csr.participant_id
                        WHERE cp.user_id = ANY(%s::uuid[]) AND csr.status = 'APPLIED'
                   ), 0)
               )::int AS protected_streak
          FROM public.challenge_daily_progress cdp
          JOIN public.challenge_participants p ON p.id = cdp.participant_id
         WHERE p.user_id = ANY(%s::uuid[])
        """,
        (linked_ids, linked_ids),
    )
    st = cur.fetchone() or {"actual_streak": 0, "protected_streak": 0}

    cur.execute(
        """
        SELECT COALESCE(SUM(uxa.total_xp), 0)::int AS total_xp,
               COALESCE(MAX(rd.rank_level), 0)::int AS rank_order
          FROM public.user_xp_accounts uxa
          LEFT JOIN public.rank_definitions rd ON rd.id = uxa.current_rank_id
         WHERE uxa.user_id = ANY(%s::uuid[])
        """,
        (linked_ids,),
    )
    xp_row = cur.fetchone() or {"total_xp": 0, "rank_order": 0}

    return {
        "activity_totals": act_totals,
        "activity_counts": act_counts,
        "completed_challenges": completed_challenges,
        "actual_streak": int(st["actual_streak"]),
        "protected_streak": int(st["protected_streak"]),
        "total_xp": int(xp_row["total_xp"]),
        "rank_order": int(xp_row["rank_order"]),
    }


def _eval_achievement_ast(node: dict[str, Any], metrics: dict[str, Any]) -> tuple[bool, float, float]:
    op = node["op"]
    if op == "ALL":
        res = [_eval_achievement_ast(c, metrics) for c in node["rules"]]
        ok = all(r[0] for r in res)
        done = sum(1.0 for r in res if r[0])
        return ok, done, float(len(res))
    if op == "ANY":
        res = [_eval_achievement_ast(c, metrics) for c in node["rules"]]
        ok = any(r[0] for r in res)
        best = max((r[1] / max(1.0, r[2])) for r in res) if res else 0.0
        return ok, 1.0 if ok else round(best, 4), 1.0
    if op == "AT_LEAST":
        res = [_eval_achievement_ast(c, metrics) for c in node["rules"]]
        m = float(node["minimum"])
        done = sum(1.0 for r in res if r[0])
        return done >= m, min(done, m), m
    if op == "ACTIVITY_TARGET":
        val = float(metrics["activity_totals"].get(node["source_type"], 0.0))
        tgt = float(node["target_value"])
        return val >= tgt, min(val, tgt), tgt
    if op == "ACTIVITY_COUNT":
        val = float(metrics["activity_counts"].get(node["source_type"], 0))
        tgt = float(node["target_count"])
        return val >= tgt, min(val, tgt), tgt
    if op == "CHALLENGE_COMPLETIONS":
        val = float(metrics["completed_challenges"])
        tgt = float(node["target_count"])
        return val >= tgt, min(val, tgt), tgt
    if op == "STREAK":
        key = "protected_streak" if node.get("protected") else "actual_streak"
        val = float(metrics[key])
        tgt = float(node["days"])
        return val >= tgt, min(val, tgt), tgt
    if op == "XP_MIN":
        val = float(metrics["total_xp"])
        tgt = float(node["minimum"])
        return val >= tgt, min(val, tgt), tgt
    if op == "RANK_ORDER_MIN":
        val = float(metrics["rank_order"])
        tgt = float(node["minimum"])
        return val >= tgt, min(val, tgt), tgt
    return False, 0.0, 1.0


def _ast_signal_tags(node: dict[str, Any]) -> set[str]:
    op = node.get("op")
    if op in ("ALL", "ANY", "AT_LEAST"):
        tags: set[str] = set()
        for child in node.get("rules") or []:
            tags.update(_ast_signal_tags(child))
        return tags
    if op in ("ACTIVITY_TARGET", "ACTIVITY_COUNT"):
        return {f"SOURCE:{node.get('source_type')}"}
    if op == "CHALLENGE_COMPLETIONS":
        return {"CHALLENGE"}
    if op == "STREAK":
        return {"STREAK"}
    if op in ("XP_MIN", "RANK_ORDER_MIN"):
        return {"XP"}
    return set()


def _is_relevant_achievement(
    ach: dict[str, Any],
    *,
    event_type: str | None,
    source_type: str | None,
) -> bool:
    if not event_type and not source_type:
        return True
    tags = _ast_signal_tags(ach["rule_ast"])
    if not tags:
        return True
    if source_type and f"SOURCE:{source_type}" in tags:
        return True
    if event_type in ("CHALLENGE_STATUS", "LIFECYCLE") and ("CHALLENGE" in tags or "STREAK" in tags):
        return True
    if event_type == "STREAK_CHANGE" and "STREAK" in tags:
        return True
    if event_type in ("XP_CHANGE", "RANK_CHANGE") and "XP" in tags:
        return True
    return False


def get_user_achievement_progress(
    user_id: str,
    *,
    now_utc: datetime | None = None,
    timezone_name: str = "UTC",
) -> dict[str, Any]:
    """Read-only progress snapshot across active achievements (never mutates DB)."""
    canonical = str(get_canonical_user_id(user_id))
    linked_ids = list(dict.fromkeys(str(u) for u in get_linked_user_ids(canonical)))
    conn = _get_connection()
    progress_list: list[dict[str, Any]] = []
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id::text AS id, code, name, description, icon,
                       eligibility_rules, rule_ast, evaluation_period,
                       repeatable, max_unlocks, coins, xp_amount, reversal_policy
                  FROM public.achievement_definitions
                 WHERE is_active = TRUE AND is_visible = TRUE
                 ORDER BY created_at ASC
                """
            )
            defs = [dict(r) for r in cur.fetchall()]
            metrics_cache: dict[str, dict[str, Any]] = {}
            for d in defs:
                period = d["evaluation_period"]
                ukey, s_dt, e_dt = _period_key_and_bounds(period, now_utc, timezone_name)
                if not d["repeatable"]:
                    ukey = "lifetime"
                if period not in metrics_cache:
                    metrics_cache[period] = _load_user_metrics(cur, linked_ids, s_dt, e_dt)
                metrics = metrics_cache[period]
                elig = d.get("eligibility_rules") or {}
                eligible = True
                if elig.get("min_xp") is not None and metrics["total_xp"] < int(elig["min_xp"]):
                    eligible = False
                if elig.get("min_rank_order") is not None and metrics["rank_order"] < int(elig["min_rank_order"]):
                    eligible = False
                is_ok, prog_val, tgt_val = _eval_achievement_ast(d["rule_ast"], metrics)
                pct = round(min(100.0, (prog_val / max(1.0, tgt_val)) * 100.0), 2)
                cur.execute(
                    """
                    SELECT status, unlocked_at
                      FROM public.user_achievements
                     WHERE user_id = %s::uuid AND achievement_id = %s::uuid AND unlock_key = %s
                     LIMIT 1
                    """,
                    (canonical, d["id"], ukey),
                )
                ua = cur.fetchone()
                progress_list.append(
                    {
                        "achievement_id": d["id"],
                        "code": d["code"],
                        "name": d["name"],
                        "eligible": eligible,
                        "unlocked": bool(ua and ua["status"] == "UNLOCKED"),
                        "condition_met": bool(eligible and is_ok),
                        "progress_value": prog_val,
                        "target_value": tgt_val,
                        "progress_percentage": pct,
                        "unlock_key": ukey,
                    }
                )
        return {"user_id": canonical, "progress": progress_list}
    finally:
        conn.close()


def evaluate_user_achievements(
    user_id: str,
    *,
    now_utc: datetime | None = None,
    timezone_name: str = "UTC",
    event_type: str | None = None,
    source_type: str | None = None,
    _depth: int = 0,
) -> dict[str, Any]:
    """Evaluate active achievements, unlock idempotently, issue rewards, and reverse invalidated ones."""
    canonical = str(get_canonical_user_id(user_id))
    linked_ids = list(dict.fromkeys(str(u) for u in get_linked_user_ids(canonical)))

    conn = _get_connection()
    unlocked_now: list[dict[str, Any]] = []
    revoked_now: list[dict[str, Any]] = []
    progress_list: list[dict[str, Any]] = []
    awarded_xp_total = 0

    token = _ACHIEVEMENT_EVAL_ACTIVE.set(True)
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, code, name, description, icon,
                           eligibility_rules, rule_ast, evaluation_period,
                           repeatable, max_unlocks, coins, xp_amount, reversal_policy
                      FROM public.achievement_definitions
                     WHERE is_active = TRUE
                     ORDER BY created_at ASC
                    """
                )
                defs = [
                    dict(r) for r in cur.fetchall()
                    if _is_relevant_achievement(dict(r), event_type=event_type, source_type=source_type)
                ]
                metrics_cache: dict[str, dict[str, Any]] = {}

                for d in defs:
                    period = d["evaluation_period"]
                    ukey, s_dt, e_dt = _period_key_and_bounds(period, now_utc, timezone_name)
                    if not d["repeatable"]:
                        ukey = "lifetime"
                    if period not in metrics_cache:
                        metrics_cache[period] = _load_user_metrics(cur, linked_ids, s_dt, e_dt)
                    metrics = metrics_cache[period]

                    # Eligibility check
                    elig = d.get("eligibility_rules") or {}
                    eligible = True
                    if elig.get("min_xp") is not None and metrics["total_xp"] < int(elig["min_xp"]):
                        eligible = False
                    if elig.get("min_rank_order") is not None and metrics["rank_order"] < int(elig["min_rank_order"]):
                        eligible = False

                    is_ok, prog_val, tgt_val = _eval_achievement_ast(d["rule_ast"], metrics)
                    pct = round(min(100.0, (prog_val / max(1.0, tgt_val)) * 100.0), 2)
                    progress_list.append(
                        {
                            "achievement_id": d["id"],
                            "code": d["code"],
                            "name": d["name"],
                            "eligible": eligible,
                            "unlocked": bool(eligible and is_ok),
                            "progress_value": prog_val,
                            "target_value": tgt_val,
                            "progress_percentage": pct,
                        }
                    )

                    if eligible and is_ok:
                        if d["max_unlocks"] is not None:
                            cur.execute(
                                """
                                SELECT COUNT(*)::int AS cnt
                                  FROM public.user_achievements
                                 WHERE user_id = %s::uuid AND achievement_id = %s::uuid AND status = 'UNLOCKED'
                                """,
                                (canonical, d["id"]),
                            )
                            if int(cur.fetchone()["cnt"]) >= int(d["max_unlocks"]):
                                continue

                        coins = int(d["coins"] or 0)
                        xp = int(d["xp_amount"] or 0)
                        if (
                            _rule_references_source(d["rule_ast"], "RUNNING_DISTANCE")
                            and (coins > 0 or xp > 0)
                        ):
                            from services.activity_adapters import is_running_rewards_enabled

                            if not is_running_rewards_enabled():
                                continue
                        cur.execute(
                            """
                            INSERT INTO public.user_achievements (
                                user_id, achievement_id, unlock_key, status,
                                progress_value, target_value, progress_percentage,
                                coins_awarded, xp_awarded
                            )
                            VALUES (%s::uuid, %s::uuid, %s, 'UNLOCKED', %s, %s, %s, %s, %s)
                            ON CONFLICT (user_id, achievement_id, unlock_key) DO NOTHING
                            RETURNING id::text AS id
                            """,
                            (canonical, d["id"], ukey, prog_val, tgt_val, pct, coins, xp),
                        )
                        ins = cur.fetchone()
                        reunlock_suffix = ""
                        if ins is None:
                            cur.execute(
                                """
                                SELECT id::text AS id, status,
                                       COALESCE((metadata->>'reunlock_count')::int, 0) AS reunlock_count
                                  FROM public.user_achievements
                                 WHERE user_id = %s::uuid AND achievement_id = %s::uuid AND unlock_key = %s
                                   FOR UPDATE
                                """,
                                (canonical, d["id"], ukey),
                            )
                            existing_ua = cur.fetchone()
                            if existing_ua is not None and existing_ua["status"] == "REVOKED":
                                next_cnt = int(existing_ua["reunlock_count"]) + 1
                                reunlock_suffix = f":re:{next_cnt}"
                                cur.execute(
                                    """
                                    UPDATE public.user_achievements
                                       SET status = 'UNLOCKED',
                                           revoked_at = NULL,
                                           revoke_reason = NULL,
                                           unlocked_at = NOW(),
                                           progress_value = %s,
                                           target_value = %s,
                                           progress_percentage = %s,
                                           coins_awarded = %s,
                                           xp_awarded = %s,
                                           metadata = jsonb_set(COALESCE(metadata, '{}'::jsonb), '{reunlock_count}', %s::jsonb)
                                     WHERE id = %s::uuid
                                    RETURNING id::text AS id
                                    """,
                                    (prog_val, tgt_val, pct, coins, xp, str(next_cnt), existing_ua["id"]),
                                )
                                ins = cur.fetchone()
                        if ins is not None:
                            ua_id = ins["id"]
                            coin_tx_id = None
                            xp_tx_id = None
                            if coins > 0:
                                w_res = credit_wallet(
                                    user_id=canonical,
                                    silver_amount=coins,
                                    source_type="ACHIEVEMENT_REWARD",
                                    source_reference=f"{d['code']}:{ukey}",
                                    idempotency_key=f"ach-coin:{canonical}:{d['id']}:{ukey}{reunlock_suffix}",
                                    description=f"Achievement unlocked: {d['name']}",
                                    cur=cur,
                                )
                                coin_tx_id = w_res["transaction"]["id"]
                            if xp > 0:
                                x_res = credit_xp(
                                    user_id=canonical,
                                    xp_amount=xp,
                                    source_type="ACHIEVEMENT_REWARD",
                                    source_reference=f"{d['code']}:{ukey}",
                                    idempotency_key=f"ach-xp:{canonical}:{d['id']}:{ukey}{reunlock_suffix}",
                                    description=f"Achievement unlocked XP: {d['name']}",
                                    cur=cur,
                                )
                                xp_tx_id = x_res["transaction"]["id"]
                            cur.execute(
                                """
                                UPDATE public.user_achievements
                                   SET coin_transaction_id = %s::uuid,
                                       xp_transaction_id = %s::uuid
                                 WHERE id = %s::uuid
                                """,
                                (coin_tx_id, xp_tx_id, ua_id),
                            )
                            unlocked_now.append({"user_achievement_id": ua_id, "code": d["code"], "coins": coins, "xp": xp})
                            awarded_xp_total += xp

                    elif not is_ok and d["reversal_policy"] == "REVERSE":
                        cur.execute(
                            """
                            SELECT id::text AS id, coin_transaction_id::text AS coin_transaction_id,
                                   xp_transaction_id::text AS xp_transaction_id
                              FROM public.user_achievements
                             WHERE user_id = %s::uuid
                               AND achievement_id = %s::uuid
                               AND unlock_key = %s
                               AND status = 'UNLOCKED'
                               FOR UPDATE
                            """,
                            (canonical, d["id"], ukey),
                        )
                        existing = cur.fetchone()
                        if existing is not None:
                            if existing["coin_transaction_id"]:
                                reverse_transaction(
                                    user_id=canonical,
                                    original_transaction_id=existing["coin_transaction_id"],
                                    reason=f"Achievement invalidated: {d['code']}",
                                    idempotency_key=f"ach-rev-coin:{existing['id']}",
                                    cur=cur,
                                )
                            if existing["xp_transaction_id"]:
                                reverse_xp(
                                    user_id=canonical,
                                    original_transaction_id=existing["xp_transaction_id"],
                                    reason=f"Achievement invalidated: {d['code']}",
                                    idempotency_key=f"ach-rev-xp:{existing['id']}",
                                    cur=cur,
                                )
                            cur.execute(
                                """
                                UPDATE public.user_achievements
                                   SET status = 'REVOKED',
                                       revoked_at = NOW(),
                                       revoke_reason = 'Condition no longer satisfied'
                                 WHERE id = %s::uuid
                                """,
                                (existing["id"],),
                            )
                            revoked_now.append({"user_achievement_id": existing["id"], "code": d["code"]})

        if awarded_xp_total > 0 and _depth < 2:
            chain_res = evaluate_user_achievements(
                canonical,
                now_utc=now_utc,
                timezone_name=timezone_name,
                event_type="XP_CHANGE",
                source_type=None,
                _depth=_depth + 1,
            )
            unlocked_now.extend(chain_res.get("unlocked_now") or [])
            revoked_now.extend(chain_res.get("revoked_now") or [])

        return {
            "user_id": canonical,
            "unlocked_now": unlocked_now,
            "revoked_now": revoked_now,
            "progress": progress_list,
        }
    finally:
        _ACHIEVEMENT_EVAL_ACTIVE.reset(token)
        conn.close()


def trigger_automatic_achievement_evaluation(
    user_id: str,
    *,
    event_type: str,
    source_type: str | None = None,
    timezone_name: str = "UTC",
    now_utc: datetime | None = None,
) -> dict[str, Any]:
    """Durably enqueue and attempt automatic achievement evaluation without failing caller ingestion."""
    if _ACHIEVEMENT_EVAL_ACTIVE.get():
        return {"skipped_recursive": True, "unlocked_now": [], "revoked_now": []}

    canonical = str(get_canonical_user_id(user_id))
    event_id: str | None = None
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.achievement_evaluation_events (
                        user_id, event_type, source_type, timezone_name, status
                    )
                    VALUES (%s::uuid, %s, %s, %s, 'PENDING')
                    RETURNING id::text AS id
                    """,
                    (canonical, event_type, source_type, timezone_name or "UTC"),
                )
                event_id = cur.fetchone()["id"]
    except Exception as exc:
        logger.warning("Failed to enqueue achievement evaluation event for %s: %s", canonical, exc)
        return {"enqueued": False, "error": str(exc), "unlocked_now": [], "revoked_now": []}
    finally:
        conn.close()

    try:
        res = evaluate_user_achievements(
            canonical,
            now_utc=now_utc,
            timezone_name=timezone_name or "UTC",
            event_type=event_type,
            source_type=source_type,
        )
        c2 = _get_connection()
        try:
            with c2:
                with c2.cursor() as cur:
                    cur.execute(
                        """
                        UPDATE public.achievement_evaluation_events
                           SET status = 'COMPLETED',
                               attempts = attempts + 1,
                               processed_at = NOW(),
                               last_error = NULL
                         WHERE id = %s::uuid
                        """,
                        (event_id,),
                    )
        finally:
            c2.close()
        return {"enqueued": True, "event_id": event_id, "status": "COMPLETED", **res}
    except Exception as exc:
        logger.warning("Achievement evaluation failed for event %s; queued for retry: %s", event_id, exc)
        c2 = _get_connection()
        try:
            with c2:
                with c2.cursor() as cur:
                    cur.execute(
                        """
                        UPDATE public.achievement_evaluation_events
                           SET attempts = attempts + 1,
                               status = CASE WHEN attempts + 1 >= max_attempts THEN 'FAILED' ELSE 'PENDING' END,
                               next_retry_at = NOW() + INTERVAL '30 seconds',
                               last_error = %s
                         WHERE id = %s::uuid
                        """,
                        (str(exc)[:500], event_id),
                    )
        finally:
            c2.close()
        return {"enqueued": True, "event_id": event_id, "status": "PENDING_RETRY", "error": str(exc), "unlocked_now": [], "revoked_now": []}


def process_pending_achievement_evaluations(
    *,
    batch_size: int = 50,
    now_utc: datetime | None = None,
) -> dict[str, int]:
    """Process due pending/retry achievement evaluation events safely."""
    ref_now = now_utc or current_utc_now()
    processed = 0
    succeeded = 0
    failed = 0
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, user_id::text AS user_id,
                           event_type, source_type, timezone_name,
                           attempts, max_attempts
                      FROM public.achievement_evaluation_events
                     WHERE status = 'PENDING'
                       AND next_retry_at <= %s
                     ORDER BY created_at ASC
                     LIMIT %s
                       FOR UPDATE SKIP LOCKED
                    """,
                    (ref_now, batch_size),
                )
                events = [dict(r) for r in cur.fetchall()]
                for ev in events:
                    processed += 1
                    try:
                        evaluate_user_achievements(
                            ev["user_id"],
                            now_utc=ref_now,
                            timezone_name=ev["timezone_name"] or "UTC",
                            event_type=ev["event_type"],
                            source_type=ev["source_type"],
                        )
                        cur.execute(
                            """
                            UPDATE public.achievement_evaluation_events
                               SET status = 'COMPLETED',
                                   attempts = attempts + 1,
                                   processed_at = NOW(),
                                   last_error = NULL
                             WHERE id = %s::uuid
                            """,
                            (ev["id"],),
                        )
                        succeeded += 1
                    except Exception as exc:
                        failed += 1
                        cur.execute(
                            """
                            UPDATE public.achievement_evaluation_events
                               SET attempts = attempts + 1,
                                   status = CASE WHEN attempts + 1 >= max_attempts THEN 'FAILED' ELSE 'PENDING' END,
                                   next_retry_at = NOW() + INTERVAL '60 seconds',
                                   last_error = %s
                             WHERE id = %s::uuid
                            """,
                            (str(exc)[:500], ev["id"]),
                        )
        return {"processed": processed, "succeeded": succeeded, "failed": failed}
    finally:
        conn.close()


def get_user_unlocked_achievements(user_id: str) -> list[dict[str, Any]]:
    canonical = str(get_canonical_user_id(user_id))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT ua.id::text AS id, ad.id::text AS achievement_id,
                       ad.code, ad.name, ad.description, ad.icon,
                       ua.unlock_key, ua.status, ua.coins_awarded, ua.xp_awarded,
                       ua.unlocked_at, ua.revoked_at, ua.revoke_reason
                  FROM public.user_achievements ua
                  JOIN public.achievement_definitions ad ON ad.id = ua.achievement_id
                 WHERE ua.user_id = %s::uuid
                 ORDER BY ua.unlocked_at DESC
                """,
                (canonical,),
            )
            return [dict(r) for r in cur.fetchall()]
    finally:
        conn.close()


def preview_achievement(achievement_id: str, metrics_override: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT id::text AS id, code, name, rule_ast, coins, xp_amount FROM public.achievement_definitions WHERE id = %s::uuid",
                (achievement_id,),
            )
            ach = cur.fetchone()
            if ach is None:
                raise AchievementNotFound("Achievement not found")
            metrics = {
                "activity_totals": metrics_override.get("activity_totals") or {},
                "activity_counts": metrics_override.get("activity_counts") or {},
                "completed_challenges": int(metrics_override.get("completed_challenges") or 0),
                "actual_streak": int(metrics_override.get("actual_streak") or 0),
                "protected_streak": int(metrics_override.get("protected_streak") or 0),
                "total_xp": int(metrics_override.get("total_xp") or 0),
                "rank_order": int(metrics_override.get("rank_order") or 0),
            }
            ok, prog, tgt = _eval_achievement_ast(ach["rule_ast"], metrics)
            return {
                "preview_only": True,
                "achievement_id": ach["id"],
                "code": ach["code"],
                "unlocked": ok,
                "progress_value": prog,
                "target_value": tgt,
                "would_award_silver": int(ach["coins"]) if ok else 0,
                "would_award_xp": int(ach["xp_amount"]) if ok else 0,
            }
    finally:
        conn.close()


def get_achievement_analytics(achievement_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT id::text AS id, code, name, is_active FROM public.achievement_definitions WHERE id = %s::uuid",
                (achievement_id,),
            )
            ach = cur.fetchone()
            if ach is None:
                raise AchievementNotFound("Achievement not found")
            cur.execute(
                """
                SELECT COUNT(*) FILTER (WHERE status = 'UNLOCKED')::int AS total_unlocked,
                       COUNT(*) FILTER (WHERE status = 'REVOKED')::int AS total_revoked,
                       COALESCE(SUM(coins_awarded) FILTER (WHERE status = 'UNLOCKED'), 0)::int AS net_silver_awarded,
                       COALESCE(SUM(xp_awarded) FILTER (WHERE status = 'UNLOCKED'), 0)::int AS net_xp_awarded
                  FROM public.user_achievements
                 WHERE achievement_id = %s::uuid
                """,
                (achievement_id,),
            )
            stats = dict(cur.fetchone())
            return {**dict(ach), **stats}
    finally:
        conn.close()
