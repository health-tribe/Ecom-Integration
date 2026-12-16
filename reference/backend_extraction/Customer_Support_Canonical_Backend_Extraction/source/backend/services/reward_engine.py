"""Universal Dynamic Reward & Rule Engine (Coins: 100 Silver = 1 Gold, + XP)."""

from __future__ import annotations

from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal
import logging
from typing import Any

from psycopg2.extras import Json, RealDictCursor

from services.universal_challenge_engine import evaluate_activities
from services.universal_completion_rules import _week_key
from services.wallet_service import (
    credit_wallet,
    normalize_to_silver,
    reverse_transaction,
    split_silver_balance,
)
from services.xp_service import credit_xp, reverse_xp

logger = logging.getLogger("healthtribe.reward_engine")

REWARD_TRIGGER_TYPES = (
    "JOIN",
    "DAILY_COMPLETION",
    "WEEKLY_COMPLETION",
    "CONSECUTIVE_DAYS",
    "TOTAL_COMPLETED_DAYS",
    "ACTIVITY_COMPLETION",
    "PARTIAL_ACTIVITY",
    "CUMULATIVE_TARGET",
    "CHALLENGE_COMPLETION",
    "CUSTOM_RULE",
)


def validate_reward_rule_ast(node: Any, valid_codes: set[str], depth: int = 0) -> None:
    """Validate declarative reward_rule AST syntax and activity references."""
    if not isinstance(node, dict) or depth > 8:
        raise ValueError("reward_rule must be an object (max depth 8)")
    op = node.get("op")
    if op in ("ALL", "ANY", "AT_LEAST"):
        children = node.get("rules")
        if not isinstance(children, list) or not 1 <= len(children) <= 20:
            raise ValueError(f"Invalid {op} reward rule")
        if op == "AT_LEAST":
            m = node.get("minimum")
            if type(m) is not int or not 1 <= m <= len(children):
                raise ValueError("AT_LEAST minimum must be within child rule count")
        for child in children:
            validate_reward_rule_ast(child, valid_codes, depth + 1)
    elif op in ("SPECIFIC_ACTIVITY", "ACTIVITY"):
        code = node.get("activity_code")
        period = node.get("period", "DAY")
        if not isinstance(code, str) or code not in valid_codes:
            raise ValueError(f"Unknown activity_code in reward_rule: {code}")
        if period not in ("DAY", "WEEK", "CHALLENGE"):
            raise ValueError(f"Invalid period in reward_rule: {period}")
        if "target_value" in node and float(node["target_value"]) <= 0:
            raise ValueError("target_value must be positive")
    elif op == "PER_ACTIVITY":
        code = node.get("activity_code")
        if not isinstance(code, str) or code not in valid_codes:
            raise ValueError(f"Unknown activity_code in PER_ACTIVITY: {code}")
        if "target_value" in node and float(node["target_value"]) <= 0:
            raise ValueError("PER_ACTIVITY target_value must be positive")
    elif op == "THRESHOLD":
        code = node.get("activity_code")
        period = node.get("period", "DAY")
        if not isinstance(code, str) or code not in valid_codes:
            raise ValueError(f"Unknown activity_code in THRESHOLD: {code}")
        if period not in ("DAY", "WEEK", "CHALLENGE"):
            raise ValueError(f"Invalid period in THRESHOLD: {period}")
        if float(node.get("target_value", 0)) <= 0:
            raise ValueError("THRESHOLD target_value must be positive")
    elif op == "CUMULATIVE":
        code = node.get("activity_code")
        if not isinstance(code, str) or code not in valid_codes:
            raise ValueError(f"Unknown activity_code in CUMULATIVE: {code}")
        if float(node.get("target_value", 0)) <= 0:
            raise ValueError("CUMULATIVE target_value must be positive")
    elif op == "PERIOD_COUNT":
        if node.get("period") not in ("DAY", "WEEK") or type(node.get("minimum")) is not int or node["minimum"] < 1:
            raise ValueError("Invalid PERIOD_COUNT in reward_rule")
        validate_reward_rule_ast(node["condition"], valid_codes, depth + 1)
    elif op == "STREAK":
        if type(node.get("days")) is not int or node["days"] < 1:
            raise ValueError("Invalid STREAK days in reward_rule")
        validate_reward_rule_ast(node["condition"], valid_codes, depth + 1)
    else:
        raise ValueError(f"Unsupported reward_rule operator: {op}")


def validate_challenge_rewards(rewards: list[dict[str, Any]], valid_codes: set[str]) -> None:
    """Validate reward definitions, codes, ASTs, and HIGHEST_ONLY tier groups."""
    seen_codes: set[str] = set()
    groups: dict[str, list[dict[str, Any]]] = defaultdict(list)

    for rw in rewards:
        code = rw["reward_code"]
        if code in seen_codes:
            raise ValueError(f"Duplicate reward_code: {code}")
        seen_codes.add(code)

        coins = normalize_to_silver(
            gold=int(rw.get("gold_amount") or 0),
            silver=int(rw.get("silver_amount") or 0),
            require_positive=False,
        )
        xp = int(rw.get("xp_amount") or 0)
        if coins <= 0 and xp <= 0:
            raise ValueError(f"Reward {code} must grant positive Coins or XP")

        if rw.get("activity_code") and rw["activity_code"] not in valid_codes:
            raise ValueError(f"Reward {code} references unknown activity_code {rw['activity_code']}")
        if rw.get("trigger_type") == "ACTIVITY_COMPLETION" and not rw.get("activity_code"):
            raise ValueError(f"Reward {code} with ACTIVITY_COMPLETION requires activity_code")
        if rw.get("reward_rule") is not None:
            validate_reward_rule_ast(rw["reward_rule"], valid_codes)

        stacking = rw.get("stacking_mode") or "STACKABLE"
        group = rw.get("reward_group")
        if stacking == "HIGHEST_ONLY":
            if not group or not str(group).strip():
                raise ValueError(f"HIGHEST_ONLY reward {code} requires reward_group")
            groups[str(group)].append({**rw, "_coins": coins, "_xp": xp})
        elif group:
            groups[str(group)].append({**rw, "_coins": coins, "_xp": xp})

    for gname, items in groups.items():
        modes = {i.get("stacking_mode", "STACKABLE") for i in items}
        if len(modes) > 1:
            raise ValueError(f"Conflicting stacking_mode values in reward_group '{gname}'")
        if "HIGHEST_ONLY" in modes:
            periods = {i.get("evaluation_period", "CHALLENGE") for i in items}
            freqs = {i.get("frequency", "ONCE_PER_CYCLE") for i in items}
            if len(periods) > 1 or len(freqs) > 1:
                raise ValueError(f"HIGHEST_ONLY group '{gname}' must share evaluation_period and frequency")
            tiers = [int(i.get("tier_order", 0)) for i in items]
            if len(set(tiers)) != len(tiers):
                raise ValueError(f"HIGHEST_ONLY group '{gname}' must have distinct tier_order values")
            ordered = sorted(items, key=lambda i: int(i.get("tier_order", 0)))
            for idx in range(1, len(ordered)):
                if ordered[idx]["_coins"] < ordered[idx - 1]["_coins"] or ordered[idx]["_xp"] < ordered[idx - 1]["_xp"]:
                    raise ValueError(
                        f"HIGHEST_ONLY group '{gname}' tier {ordered[idx]['reward_code']} must have "
                        "non-decreasing coins and xp_amount compared to lower tiers"
                    )


def estimate_max_issuance(
    rewards: list[dict[str, Any]],
    duration_days: int,
    *,
    silver_per_gold: int | None = None,
) -> dict[str, Any]:
    """Estimate maximum Silver Coins and XP a single participant can earn."""
    active = [r for r in rewards if r.get("is_active", True)]
    stackable = [r for r in active if (r.get("stacking_mode") or "STACKABLE") == "STACKABLE"]
    grouped: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for r in active:
        if (r.get("stacking_mode") or "STACKABLE") == "HIGHEST_ONLY" and r.get("reward_group"):
            grouped[str(r["reward_group"])].append(r)

    def _mult(r: dict[str, Any]) -> int | None:
        if r.get("max_claims_per_cycle"):
            return int(r["max_claims_per_cycle"])
        freq = r.get("frequency") or "ONCE_PER_CYCLE"
        if freq in ("ONCE_PER_CYCLE", "MILESTONE"):
            return 1
        if freq == "DAILY":
            return duration_days * int(r.get("max_claims_per_day") or 1)
        if freq == "WEEKLY":
            return ((duration_days - 1) // 7) + 1
        return None  # PER_EVENT is unbounded unless max_claims_per_cycle is set

    total_silver = 0
    total_xp = 0
    has_unbounded = False

    def _coins_of(r: dict[str, Any]) -> int:
        if "coins" in r and r["coins"] is not None:
            return int(r["coins"])
        return normalize_to_silver(gold=int(r.get("gold_amount") or 0), silver=int(r.get("silver_amount") or 0), require_positive=False)

    for r in stackable:
        m = _mult(r)
        if m is None:
            has_unbounded = True
        else:
            total_silver += _coins_of(r) * m
            total_xp += int(r.get("xp_amount") or 0) * m

    for items in grouped.values():
        top = max(items, key=lambda r: int(r.get("tier_order", 0)))
        m = _mult(top)
        if m is None:
            has_unbounded = True
        else:
            total_silver += _coins_of(top) * m
            total_xp += int(top.get("xp_amount") or 0) * m

    return {
        "max_silver": total_silver,
        "max_denomination": split_silver_balance(total_silver, silver_per_gold=silver_per_gold),
        "max_xp": total_xp,
        "has_unbounded_per_event": has_unbounded,
    }


def _eval_ast(
    node: dict[str, Any],
    *,
    day_vals: dict[str, dict[str, Decimal]],
    week_vals: dict[str, dict[str, Decimal]],
    challenge_vals: dict[str, Decimal],
    default_targets: dict[str, Decimal],
    scope: tuple[str, str] | None = None,
    as_of_day: date,
) -> bool:
    op = node["op"]
    if op == "ALL":
        return all(_eval_ast(c, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=scope, as_of_day=as_of_day) for c in node["rules"])
    if op == "ANY":
        return any(_eval_ast(c, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=scope, as_of_day=as_of_day) for c in node["rules"])
    if op == "AT_LEAST":
        passed = sum(1 for c in node["rules"] if _eval_ast(c, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=scope, as_of_day=as_of_day))
        return passed >= int(node["minimum"])
    if op in ("SPECIFIC_ACTIVITY", "ACTIVITY", "THRESHOLD", "CUMULATIVE"):
        code = node["activity_code"]
        period = "CHALLENGE" if op == "CUMULATIVE" else node.get("period", "DAY")
        target = Decimal(str(node["target_value"])) if "target_value" in node else default_targets.get(code, Decimal("1"))
        if period == "CHALLENGE":
            return challenge_vals.get(code, Decimal(0)) >= target
        if scope is not None:
            key = scope[1]
        elif period == "DAY":
            key = as_of_day.isoformat()
        else:
            key = _week_key(as_of_day)
        bucket = day_vals if period == "DAY" else week_vals
        return bucket.get(key, {}).get(code, Decimal(0)) >= target
    if op == "PERIOD_COUNT":
        period = node["period"]
        keys = sorted(day_vals) if period == "DAY" else sorted(week_vals)
        cnt = sum(
            1 for k in keys
            if _eval_ast(node["condition"], day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=(period, k), as_of_day=as_of_day)
        )
        return cnt >= int(node["minimum"])
    if op == "STREAK":
        longest = 0
        current = 0
        last_d = None
        for d_iso in sorted(day_vals):
            d = date.fromisoformat(d_iso)
            if _eval_ast(node["condition"], day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=("DAY", d_iso), as_of_day=d):
                current = current + 1 if (last_d is not None and (d - last_d).days == 1) else 1
                longest = max(longest, current)
                last_d = d
            else:
                current = 0
                last_d = None
        return longest >= int(node["days"])
    return False


def _measure_logs(activities: list[dict[str, Any]], logs: list[dict[str, Any]]) -> dict[str, Decimal]:
    if not activities or not logs:
        return {}
    ev = evaluate_activities(activities, logs)
    return {item["activity_code"]: Decimal(item["measured_value"]) for item in ev["activities"]}


def evaluate_reward_candidates(
    *,
    rewards: list[dict[str, Any]],
    activities: list[dict[str, Any]],
    day_vals: dict[str, dict[str, Decimal]],
    week_vals: dict[str, dict[str, Decimal]],
    challenge_vals: dict[str, Decimal],
    daily_map: dict[str, bool],
    completed_days: int,
    longest_streak: int,
    challenge_completed: bool,
    ref_day: date,
    logs: list[dict[str, Any]] | None = None,
    code_by_id: dict[str, str] | None = None,
) -> tuple[list[dict[str, Any]], dict[tuple[str, str], list[tuple[dict[str, Any], str]]]]:
    """Pure reward candidate evaluator shared by live issuance and admin preview."""
    default_targets = {a["activity_code"]: Decimal(str(a["target_value"])) for a in activities}
    resolved_code_by_id = code_by_id or {str(a["id"]): a["activity_code"] for a in activities if a.get("id")}
    event_logs = logs or []

    candidates: list[tuple[dict[str, Any], str, str]] = []
    for rw in rewards:
        ttype = rw["trigger_type"]
        tval = int(rw.get("trigger_value") or 0)
        rule = rw.get("reward_rule")
        freq = rw.get("frequency") or "ONCE_PER_CYCLE"
        period = rw.get("evaluation_period") or "CHALLENGE"
        pairs: list[tuple[str, str]] = []

        if ttype == "JOIN":
            pairs = [("join", "join")]
        elif rule is not None:
            if rule.get("op") == "PER_ACTIVITY":
                target_code = rule["activity_code"]
                min_v = Decimal(str(rule.get("target_value", 0)))
                for row in event_logs:
                    row_code = row.get("activity_code") or resolved_code_by_id.get(str(row.get("activity_id") or ""))
                    if row_code == target_code and Decimal(str(row["completed_value"])) >= min_v:
                        sref = row.get("source_reference_id") or row.get("id") or f"{row['activity_date']}"
                        ckey = f"event:{target_code}:{sref}"
                        pairs.append((ckey, ckey))
            elif period == "DAY" or freq == "DAILY":
                for d_iso in sorted(day_vals):
                    d = date.fromisoformat(d_iso)
                    if _eval_ast(rule, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=("DAY", d_iso), as_of_day=d):
                        pairs.append((f"day:{d_iso}", f"day:{d_iso}"))
            elif period == "WEEK" or freq == "WEEKLY":
                for wk in sorted(week_vals):
                    if _eval_ast(rule, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=("WEEK", wk), as_of_day=ref_day):
                        pairs.append((f"week:{wk}", f"week:{wk}"))
            else:
                if _eval_ast(rule, day_vals=day_vals, week_vals=week_vals, challenge_vals=challenge_vals, default_targets=default_targets, scope=None, as_of_day=ref_day):
                    pairs.append(("cycle", "cycle"))
        elif ttype == "DAILY_COMPLETION":
            pairs = [(f"daily:{d}", f"daily:{d}") for d in sorted(daily_map) if daily_map[d]]
        elif ttype == "WEEKLY_COMPLETION":
            req_acts = [a for a in activities if a.get("is_required")]
            for wk in sorted(week_vals):
                if req_acts:
                    ok_wk = all(week_vals[wk].get(a["activity_code"], Decimal(0)) >= Decimal(str(a["target_value"])) for a in req_acts)
                else:
                    ok_wk = any(
                        daily_map.get(d_iso, False)
                        for d_iso in day_vals
                        if _week_key(date.fromisoformat(d_iso)) == wk
                    )
                if ok_wk:
                    pairs.append((f"week:{wk}", f"week:{wk}"))
        elif ttype == "CONSECUTIVE_DAYS":
            if longest_streak >= max(1, tval):
                pairs = [("cycle", f"streak:{tval}")]
        elif ttype == "TOTAL_COMPLETED_DAYS":
            if completed_days >= max(1, tval):
                pairs = [("cycle", f"total_days:{tval}")]
        elif ttype == "CHALLENGE_COMPLETION":
            if challenge_completed:
                pairs = [("cycle", "challenge_completed")]
        elif ttype in ("ACTIVITY_COMPLETION", "PARTIAL_ACTIVITY", "CUMULATIVE_TARGET"):
            acode = rw.get("activity_code") or resolved_code_by_id.get(str(rw.get("activity_id") or ""))
            if acode:
                if ttype == "ACTIVITY_COMPLETION":
                    req = default_targets.get(acode, Decimal("1"))
                    for d_iso in sorted(day_vals):
                        if day_vals[d_iso].get(acode, Decimal(0)) >= req:
                            pairs.append((f"day:{d_iso}", f"activity:{rw.get('activity_id') or acode}:{d_iso}"))
                elif ttype == "PARTIAL_ACTIVITY":
                    req = Decimal(str(tval)) if tval > 0 else default_targets.get(acode, Decimal("1"))
                    for d_iso in sorted(day_vals):
                        if day_vals[d_iso].get(acode, Decimal(0)) >= req:
                            pairs.append((f"day:{d_iso}", f"partial:{rw.get('activity_id') or acode}:{d_iso}"))
                else:
                    req = Decimal(str(tval)) if tval > 0 else default_targets.get(acode, Decimal("1"))
                    if challenge_vals.get(acode, Decimal(0)) >= req:
                        pairs = [("cycle", f"cumulative:{acode}:{req}")]

        if rw.get("max_claims_per_day"):
            cap_day = int(rw["max_claims_per_day"])
            per_day_counts: dict[str, int] = defaultdict(int)
            capped_pairs: list[tuple[str, str]] = []
            for skey, ckey in pairs:
                day_tag = skey.split(":", 1)[1] if skey.startswith(("day:", "daily:")) else "all"
                if per_day_counts[day_tag] < cap_day:
                    per_day_counts[day_tag] += 1
                    capped_pairs.append((skey, ckey))
            pairs = capped_pairs

        if rw.get("max_claims_per_cycle"):
            pairs = pairs[: int(rw["max_claims_per_cycle"])]
        elif freq == "ONCE_PER_CYCLE" and len(pairs) > 1:
            pairs = pairs[:1]

        for skey, ckey in pairs:
            candidates.append((rw, skey, ckey))

    stackable_claims: list[dict[str, Any]] = []
    highest_groups: dict[tuple[str, str], list[tuple[dict[str, Any], str]]] = defaultdict(list)

    for rw, skey, ckey in candidates:
        if (rw.get("stacking_mode") or "STACKABLE") == "HIGHEST_ONLY" and rw.get("reward_group"):
            highest_groups[(str(rw["reward_group"]), skey)].append((rw, ckey))
        else:
            stackable_claims.append(
                {
                    "reward": rw,
                    "claim_key": ckey,
                    "scope_key": skey,
                    "coins": int(rw.get("coins") or 0),
                    "xp": int(rw.get("xp_amount") or 0),
                }
            )

    return stackable_claims, highest_groups


def sync_participant_rewards(
    cur,
    *,
    participant: dict[str, Any],
    active_activities: list[dict[str, Any]] | None = None,
    completed_logs: list[dict[str, Any]] | None = None,
    daily_completed_map: dict[str, bool] | None = None,
    completed_days: int = 0,
    longest_streak: int = 0,
    challenge_completed: bool = False,
    reversal_policy: str = "RETAIN",
    as_of_day: date | None = None,
) -> dict[str, Any]:
    """Evaluate and atomically distribute (or reverse) dynamic Coins + XP rewards."""
    if not participant.get("is_reward_enabled"):
        return {"awarded": [], "reversed": []}

    challenge_id = participant["challenge_id"]
    config_version_id = participant["config_version_id"]
    participant_id = participant["participant_id"]
    user_id = participant["user_id"]

    cur.execute(
        """
        SELECT r.id::text AS id, r.activity_id::text AS activity_id,
               ca.activity_code, r.reward_code, r.reward_name,
               r.trigger_type, r.trigger_value, r.coins, r.xp_amount,
               r.reward_rule, r.evaluation_period, r.frequency,
               r.stacking_mode, r.reward_group, r.tier_order,
               r.reversal_policy, r.max_claims_per_day, r.max_claims_per_cycle
          FROM public.challenge_rewards r
          LEFT JOIN public.challenge_activities ca ON ca.id = r.activity_id
         WHERE r.challenge_id = %s::uuid
           AND r.config_version_id = %s::uuid
           AND r.is_active = TRUE
         ORDER BY r.tier_order ASC, r.created_at ASC, r.id ASC
        """,
        (challenge_id, config_version_id),
    )
    rewards = [dict(r) for r in cur.fetchall()]
    if not rewards:
        return {"awarded": [], "reversed": []}

    activities = active_activities or []
    logs = completed_logs or []
    daily_map = daily_completed_map or {}
    default_targets = {a["activity_code"]: Decimal(str(a["target_value"])) for a in activities}
    code_by_id = {a["id"]: a["activity_code"] for a in activities}

    logs_by_day: dict[str, list[dict[str, Any]]] = defaultdict(list)
    logs_by_week: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for row in logs:
        d = row["activity_date"]
        d_iso = d.isoformat()
        logs_by_day[d_iso].append(row)
        logs_by_week[_week_key(d)].append(row)

    day_vals = {d_iso: _measure_logs(activities, d_logs) for d_iso, d_logs in logs_by_day.items()}
    week_vals = {wk: _measure_logs(activities, w_logs) for wk, w_logs in logs_by_week.items()}
    challenge_vals = _measure_logs(activities, logs)
    ref_day = as_of_day or (date.fromisoformat(max(day_vals)) if day_vals else date.today())

    # 1. Collect candidate claims & apply STACKABLE vs HIGHEST_ONLY resolution
    stackable_claims, highest_groups = evaluate_reward_candidates(
        rewards=rewards,
        activities=activities,
        day_vals=day_vals,
        week_vals=week_vals,
        challenge_vals=challenge_vals,
        daily_map=daily_map,
        completed_days=completed_days,
        longest_streak=longest_streak,
        challenge_completed=challenge_completed,
        ref_day=ref_day,
        logs=logs,
        code_by_id=code_by_id,
    )

    desired_awards: dict[tuple[str, str], dict[str, Any]] = {}
    for item in stackable_claims:
        rw = item["reward"]
        desired_awards[(rw["id"], item["claim_key"])] = item

    # Resolve HIGHEST_ONLY groups with differential credit
    for (gname, skey), tier_list in highest_groups.items():
        top_rw, top_ckey = max(tier_list, key=lambda x: int(x[0].get("tier_order", 0)))
        cur.execute(
            """
            SELECT COALESCE(SUM(c.coins_awarded - c.reversed_coins), 0) AS net_coins,
                   COALESCE(SUM(c.xp_awarded - c.reversed_xp), 0) AS net_xp
              FROM public.challenge_reward_claims c
              JOIN public.challenge_rewards r ON r.id = c.reward_id
             WHERE c.participant_id = %s::uuid
               AND c.challenge_id = %s::uuid
               AND r.reward_group = %s
               AND c.reversal_status = 'NONE'
               AND COALESCE(c.metadata->>'scope_key', '') = %s
            """,
            (participant_id, challenge_id, gname, skey),
        )
        prev = cur.fetchone()
        already_coins = int(prev["net_coins"] or 0)
        already_xp = int(prev["net_xp"] or 0)
        delta_coins = max(0, int(top_rw["coins"]) - already_coins)
        delta_xp = max(0, int(top_rw["xp_amount"]) - already_xp)
        desired_awards[(top_rw["id"], top_ckey)] = {
            "reward": top_rw,
            "claim_key": top_ckey,
            "scope_key": skey,
            "coins": delta_coins,
            "xp": delta_xp,
            "is_differential": True,
        }

    budget_cfg = None
    if desired_awards:
        cur.execute(
            """
            SELECT reward_budget_silver, reward_budget_xp, enforce_reward_budget
              FROM public.challenge_config_versions
             WHERE id = %s::uuid
               FOR UPDATE
            """,
            (config_version_id,),
        )
        budget_cfg = cur.fetchone()
        if budget_cfg and budget_cfg.get("enforce_reward_budget"):
            cur.execute(
                """
                SELECT COALESCE(SUM(GREATEST(0, coins_awarded - COALESCE(reversed_coins, 0))), 0) AS used_silver,
                       COALESCE(SUM(GREATEST(0, xp_awarded - COALESCE(reversed_xp, 0))), 0) AS used_xp
                  FROM public.challenge_reward_claims
                 WHERE config_version_id = %s::uuid
                """,
                (config_version_id,),
            )
            usage = cur.fetchone() or {}
            used_silver = int(usage.get("used_silver") or 0)
            used_xp = int(usage.get("used_xp") or 0)
            max_silver_budget = budget_cfg.get("reward_budget_silver")
            max_xp_budget = budget_cfg.get("reward_budget_xp")
        else:
            used_silver = 0
            used_xp = 0
            max_silver_budget = None
            max_xp_budget = None
    else:
        used_silver = 0
        used_xp = 0
        max_silver_budget = None
        max_xp_budget = None

    awarded_out: list[dict[str, Any]] = []
    running_rewards_blocked = False
    if desired_awards:
        from services.activity_adapters import is_running_rewards_enabled

        if not is_running_rewards_enabled():
            cur.execute(
                """
                SELECT 1
                  FROM public.challenge_activities
                 WHERE config_version_id = %s::uuid
                   AND source_type = 'RUNNING_DISTANCE'
                   AND is_active = TRUE
                 LIMIT 1
                """,
                (config_version_id,),
            )
            running_rewards_blocked = cur.fetchone() is not None

    for (_, _), item in ([] if running_rewards_blocked else desired_awards.items()):
        rw = item["reward"]
        coins_to_grant = int(item["coins"])
        xp_to_grant = int(item["xp"])
        if coins_to_grant <= 0 and xp_to_grant <= 0:
            continue
        if budget_cfg and budget_cfg.get("enforce_reward_budget"):
            if max_silver_budget is not None and (used_silver + coins_to_grant) > int(max_silver_budget):
                continue
            if max_xp_budget is not None and (used_xp + xp_to_grant) > int(max_xp_budget):
                continue

        cur.execute(
            """
            INSERT INTO public.challenge_reward_claims (
                participant_id, user_id, challenge_id, config_version_id,
                reward_id, claim_key, coins_awarded, xp_awarded,
                reversal_status, metadata
            )
            VALUES (
                %s::uuid, %s::uuid, %s::uuid, %s::uuid,
                %s::uuid, %s, %s, %s, 'NONE', %s
            )
            ON CONFLICT (participant_id, reward_id, claim_key) DO NOTHING
            RETURNING id::text AS id
            """,
            (
                participant_id, user_id, challenge_id, config_version_id,
                rw["id"], item["claim_key"], coins_to_grant, xp_to_grant,
                Json({"reward_code": rw["reward_code"], "scope_key": item["scope_key"]}),
            ),
        )
        claim_row = cur.fetchone()
        if claim_row is None:
            continue

        claim_id = claim_row["id"]
        used_silver += coins_to_grant
        used_xp += xp_to_grant
        coin_tx_id = None
        xp_tx_id = None
        if coins_to_grant > 0:
            w_res = credit_wallet(
                user_id=user_id,
                silver_amount=coins_to_grant,
                source_type="CHALLENGE_REWARD",
                source_reference=f"{challenge_id}:{rw['reward_code']}:{item['claim_key']}",
                idempotency_key=f"challenge-reward-coin:{participant_id}:{rw['id']}:{item['claim_key']}",
                description=f"Challenge reward: {rw['reward_name']}",
                reward_claim_id=claim_id,
                prefer_split_silver=True,
                cur=cur,
            )
            coin_tx_id = w_res["transaction"]["id"]
        if xp_to_grant > 0:
            x_res = credit_xp(
                user_id=user_id,
                xp_amount=xp_to_grant,
                source_type="CHALLENGE_REWARD",
                source_reference=f"{challenge_id}:{rw['reward_code']}:{item['claim_key']}",
                idempotency_key=f"challenge-reward-xp:{participant_id}:{rw['id']}:{item['claim_key']}",
                description=f"Challenge reward XP: {rw['reward_name']}",
                cur=cur,
            )
            xp_tx_id = x_res["transaction"]["id"]

        cur.execute(
            """
            UPDATE public.challenge_reward_claims
               SET coin_transaction_id = %s::uuid,
                   xp_transaction_id = %s::uuid
             WHERE id = %s::uuid
            """,
            (coin_tx_id, xp_tx_id, claim_id),
        )
        awarded_out.append({
            "claim_id": claim_id,
            "reward_code": rw["reward_code"],
            "coins_awarded": coins_to_grant,
            "xp_awarded": xp_to_grant,
        })

    # 3. Handle REVERSE corrections for stale claims
    reversed_out: list[dict[str, Any]] = []
    cur.execute(
        """
        SELECT c.id::text AS id, c.reward_id::text AS reward_id, c.claim_key,
               c.coins_awarded, c.xp_awarded, c.reversed_coins, c.reversed_xp,
               c.coin_transaction_id::text AS coin_transaction_id,
               c.xp_transaction_id::text AS xp_transaction_id,
               c.metadata->>'scope_key' AS scope_key,
               r.reversal_policy AS reward_reversal_policy,
               r.trigger_type, r.stacking_mode, r.reward_group, r.tier_order
          FROM public.challenge_reward_claims c
          JOIN public.challenge_rewards r ON r.id = c.reward_id
         WHERE c.participant_id = %s::uuid
           AND c.challenge_id = %s::uuid
           AND c.reversal_status = 'NONE'
         FOR UPDATE OF c
        """,
        (participant_id, challenge_id),
    )
    top_tier_by_group = {
        k: max(int(rw.get("tier_order") or 0) for rw, _ in v)
        for k, v in highest_groups.items()
    }
    for claim in cur.fetchall():
        if claim["trigger_type"] == "JOIN":
            continue
        if (claim["reward_id"], claim["claim_key"]) in desired_awards:
            continue
        if (
            claim["stacking_mode"] == "HIGHEST_ONLY"
            and claim["reward_group"]
            and (str(claim["reward_group"]), claim["scope_key"] or "") in top_tier_by_group
            and int(claim["tier_order"] or 0) <= top_tier_by_group[(str(claim["reward_group"]), claim["scope_key"] or "")]
        ):
            continue
        effective_rev = claim["reward_reversal_policy"] or reversal_policy
        if effective_rev != "REVERSE":
            continue

        rev_coins = 0
        rev_xp = 0
        coin_status = "COMPLETED"
        if int(claim["coins_awarded"]) > 0 and claim["coin_transaction_id"]:
            w_rev = reverse_transaction(
                user_id=user_id,
                original_transaction_id=claim["coin_transaction_id"],
                idempotency_key=f"challenge-reward-coin-rev:{claim['id']}",
                reason="Challenge activity reversed",
                source_type="CHALLENGE_REWARD_REVERSAL",
                cur=cur,
            )
            rev_coins = int(w_rev["recovered_silver"])
            if w_rev["outstanding_added_silver"] > 0:
                coin_status = "PARTIAL" if rev_coins > 0 else "PENDING"

        if int(claim["xp_awarded"]) > 0 and claim["xp_transaction_id"]:
            x_rev = reverse_xp(
                user_id=user_id,
                original_transaction_id=claim["xp_transaction_id"],
                idempotency_key=f"challenge-reward-xp-rev:{claim['id']}",
                reason="Challenge activity reversed",
                source_type="CHALLENGE_REWARD_REVERSAL",
                cur=cur,
            )
            rev_xp = abs(int(x_rev["transaction"]["amount"]))

        cur.execute(
            """
            UPDATE public.challenge_reward_claims
               SET reversal_status = %s,
                   reversed_coins = %s,
                   reversed_xp = %s,
                   reversal_requested_at = NOW()
             WHERE id = %s::uuid
            """,
            (coin_status, rev_coins, rev_xp, claim["id"]),
        )
        reversed_out.append({
            "claim_id": claim["id"],
            "reversed_coins": rev_coins,
            "reversed_xp": rev_xp,
            "reversal_status": coin_status,
        })

    return {"awarded": awarded_out, "reversed": reversed_out}
