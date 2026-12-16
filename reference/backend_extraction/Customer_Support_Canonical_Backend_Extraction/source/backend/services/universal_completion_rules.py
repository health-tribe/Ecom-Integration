"""Universal challenge completion-rule evaluator, version 1.

Consumes verified activity-completion snapshots.
Does not write to the database or distribute rewards.
"""

from __future__ import annotations

from datetime import date, datetime
from typing import Any


def _week_key(day: date) -> str:
    year, week, _ = day.isocalendar()
    return f"{year}-W{week:02d}"


def evaluate_completion_rule(
    rule: dict[str, Any],
    snapshots: dict[str, Any],
    *,
    as_of_day: date,
) -> dict[str, Any]:

    if not isinstance(as_of_day, date) or isinstance(as_of_day, datetime):
        raise TypeError("as_of_day must be a date")

    if not isinstance(rule, dict) or not isinstance(snapshots, dict):
        raise TypeError("Rule and snapshots must be objects")

    days = snapshots.get("DAY", {})
    weeks = snapshots.get("WEEK", {})
    challenge = snapshots.get("CHALLENGE", {})

    if not all(isinstance(x, dict) for x in (days, weeks, challenge)):
        raise ValueError("Invalid snapshot format")

    current_week = _week_key(as_of_day)

    available_days = sorted(
        (date.fromisoformat(key), key)
        for key in days
        if date.fromisoformat(key) <= as_of_day
    )

    available_weeks = sorted(
        key for key in weeks if key <= current_week
    )

    def check(node, scope=None):
        op = node["op"]

        if op == "ALL":
            return all(check(child, scope) for child in node["rules"])

        if op == "ANY":
            return any(check(child, scope) for child in node["rules"])

        if op == "AT_LEAST":
            passed = sum(
                check(child, scope) for child in node["rules"]
            )
            return passed >= node["minimum"]

        if op == "ACTIVITY":
            period = node["period"]
            code = node["activity_code"]

            if period == "CHALLENGE":
                if scope is not None:
                    raise ValueError(
                        "CHALLENGE activity cannot be repeated "
                        "inside a period counter or streak"
                    )
                return challenge.get(code) is True

            if scope is not None:
                if scope[0] != period:
                    raise ValueError(
                        f"Unsupported mixed periods: {period} inside {scope[0]}"
                    )
                key = scope[1]
            elif period == "DAY":
                key = as_of_day.isoformat()
            elif period == "WEEK":
                key = current_week
            else:
                raise ValueError(f"Unsupported period: {period}")

            bucket = days if period == "DAY" else weeks
            return bucket.get(key, {}).get(code) is True

        if op == "PERIOD_COUNT":
            if scope is not None:
                raise ValueError("Nested period counting not supported in v1")

            period = node["period"]

            if period == "DAY":
                keys = [key for _, key in available_days]
            elif period == "WEEK":
                keys = available_weeks
            else:
                raise ValueError(f"Unsupported period: {period}")

            completed = sum(
                check(node["condition"], (period, key))
                for key in keys
            )
            return completed >= node["minimum"]

        if op == "STREAK":
            if scope is not None:
                raise ValueError("Nested streak calculation not supported in v1")

            longest = 0
            current = 0
            last_day = None

            for day, key in available_days:
                completed = check(
                    node["condition"], ("DAY", key)
                )

                if completed:
                    if last_day is not None and (day - last_day).days == 1:
                        current += 1
                    else:
                        current = 1

                    longest = max(longest, current)
                    last_day = day
                else:
                    current = 0
                    last_day = None

            return longest >= node["days"]

        raise ValueError(f"Unsupported operator: {op}")

    return {
        "is_completed": check(rule),
        "operator": rule["op"],
    }


def _collect_day_branch(node: Any) -> dict[str, Any] | None:
    """Extract the DAY-scoped boolean condition from a completion_rule AST node."""
    if not isinstance(node, dict):
        return None
    op = node.get("op")
    if op == "ACTIVITY":
        return node if node.get("period") == "DAY" else None
    if op in ("PERIOD_COUNT", "STREAK"):
        if op == "PERIOD_COUNT" and node.get("period") != "DAY":
            return None
        return node.get("condition")
    if op in ("ALL", "ANY", "AT_LEAST"):
        branches = [b for b in (_collect_day_branch(c) for c in node.get("rules", [])) if b is not None]
        if not branches:
            return None
        if len(branches) == 1:
            return branches[0]
        if op == "AT_LEAST":
            return {"op": "AT_LEAST", "minimum": min(node["minimum"], len(branches)), "rules": branches}
        return {"op": op, "rules": branches}
    return None


def extract_daily_condition(
    rules: dict[str, Any] | None,
    activity_defs: list[dict[str, Any]] | None = None,
) -> dict[str, Any] | None:
    """Resolve the effective daily completion condition from challenge rules."""
    rules = rules or {}
    if rules.get("completion_rule"):
        return _collect_day_branch(rules["completion_rule"])

    if rules.get("daily_completion_required") is False:
        return None

    if not activity_defs:
        return None

    active = [a for a in activity_defs if a.get("is_active", True)]
    if not active:
        return None
    required = [a for a in active if a.get("is_required")]
    if required:
        nodes = [{"op": "ACTIVITY", "activity_code": a["activity_code"], "period": "DAY"} for a in required]
        return nodes[0] if len(nodes) == 1 else {"op": "ALL", "rules": nodes}
    nodes = [{"op": "ACTIVITY", "activity_code": a["activity_code"], "period": "DAY"} for a in active]
    return nodes[0] if len(nodes) == 1 else {"op": "ANY", "rules": nodes}


def evaluate_daily_condition(
    daily_condition: dict[str, Any],
    day_snapshot: dict[str, bool],
    as_of_day: date,
) -> tuple[bool, int, int]:
    """Evaluate a daily condition and return (is_completed, completed_count, required_count).

    Counts satisfy chk_daily_progress_completion: is_completed == (completed >= required) and required > 0.
    """
    snapshots = {"DAY": {as_of_day.isoformat(): day_snapshot}, "WEEK": {}, "CHALLENGE": {}}
    is_done = bool(evaluate_completion_rule(daily_condition, snapshots, as_of_day=as_of_day)["is_completed"])
    op = daily_condition["op"]
    if op == "ALL":
        req = len(daily_condition["rules"])
        comp = sum(
            1 for child in daily_condition["rules"]
            if evaluate_completion_rule(child, snapshots, as_of_day=as_of_day)["is_completed"]
        )
    elif op == "AT_LEAST":
        req = int(daily_condition["minimum"])
        comp = sum(
            1 for child in daily_condition["rules"]
            if evaluate_completion_rule(child, snapshots, as_of_day=as_of_day)["is_completed"]
        )
    else:
        req = 1
        comp = 1 if is_done else 0
    return is_done, comp, max(1, req)


def evaluate_rule_progress(
    rule: dict[str, Any],
    snapshots: dict[str, Any],
    activity_progress: dict[str, float] | None = None,
    *,
    as_of_day: date,
) -> float:
    """Compute normalized [0.0, 1.0] progress for any completion_rule AST."""
    if evaluate_completion_rule(rule, snapshots, as_of_day=as_of_day)["is_completed"]:
        return 1.0

    days = snapshots.get("DAY", {})
    weeks = snapshots.get("WEEK", {})
    current_week = _week_key(as_of_day)
    available_days = sorted((date.fromisoformat(k), k) for k in days if date.fromisoformat(k) <= as_of_day)
    available_weeks = sorted(k for k in weeks if k <= current_week)
    act_prog = activity_progress or {}

    def progress_of(node: dict[str, Any]) -> float:
        op = node["op"]
        if op == "ALL":
            children = [progress_of(c) for c in node["rules"]]
            return sum(children) / len(children) if children else 0.0
        if op == "ANY":
            return max((progress_of(c) for c in node["rules"]), default=0.0)
        if op == "AT_LEAST":
            k = int(node["minimum"])
            top_k = sorted((progress_of(c) for c in node["rules"]), reverse=True)[:k]
            return sum(top_k) / max(1, k)
        if op == "ACTIVITY":
            period = node["period"]
            code = node["activity_code"]
            if period == "CHALLENGE":
                if snapshots.get("CHALLENGE", {}).get(code) is True:
                    return 1.0
                return min(1.0, max(0.0, float(act_prog.get(("CHALLENGE", code), 0.0))))
            if period == "WEEK":
                if weeks.get(current_week, {}).get(code) is True:
                    return 1.0
                return min(1.0, max(0.0, float(act_prog.get(("WEEK", code), 0.0))))
            if days.get(as_of_day.isoformat(), {}).get(code) is True:
                return 1.0
            return min(1.0, max(0.0, float(act_prog.get(("DAY", code), 0.0))))
        if op == "PERIOD_COUNT":
            period = node["period"]
            keys = [k for _, k in available_days] if period == "DAY" else available_weeks
            completed = sum(
                1 for k in keys
                if evaluate_completion_rule(
                    {"op": "PERIOD_COUNT", "period": period, "minimum": 1, "condition": node["condition"]},
                    {
                        "DAY": {k: days.get(k, {})} if period == "DAY" else {},
                        "WEEK": {k: weeks.get(k, {})} if period == "WEEK" else {},
                        "CHALLENGE": {},
                    },
                    as_of_day=date.fromisoformat(k) if period == "DAY" else as_of_day,
                )["is_completed"]
            )
            if period == "WEEK" and weeks.get(current_week, {}) is not None:
                cur_done = evaluate_completion_rule(
                    {"op": "PERIOD_COUNT", "period": "WEEK", "minimum": 1, "condition": node["condition"]},
                    {"DAY": {}, "WEEK": {current_week: weeks.get(current_week, {})}, "CHALLENGE": {}},
                    as_of_day=as_of_day,
                )["is_completed"]
                if not cur_done:
                    completed = completed + progress_of(node["condition"])
            return min(1.0, completed / max(1, int(node["minimum"])))
        if op == "STREAK":
            longest = 0
            current = 0
            last_day = None
            for day, key in available_days:
                done = evaluate_completion_rule(
                    node["condition"],
                    {"DAY": {key: days.get(key, {})}, "WEEK": {}, "CHALLENGE": {}},
                    as_of_day=day,
                )["is_completed"]
                if done:
                    current = current + 1 if (last_day is not None and (day - last_day).days == 1) else 1
                    longest = max(longest, current)
                    last_day = day
                else:
                    current = 0
                    last_day = None
            return min(1.0, longest / max(1, int(node["days"])))
        return 0.0

    return min(1.0, max(0.0, progress_of(rule)))
