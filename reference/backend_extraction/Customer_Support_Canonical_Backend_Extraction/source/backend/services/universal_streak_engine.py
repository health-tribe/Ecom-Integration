"""Universal daily/weekly streak calculation.

Pure calculation only: no DB writes or rewards.
Freeze and unfreeze will be separate mechanics.
"""

from datetime import date, timedelta


def _period_start(day, period):
    if period == "DAY":
        return day
    if period == "WEEK":
        return day - timedelta(days=day.weekday())
    raise ValueError("period must be DAY or WEEK")


def _period_key(day, period):
    if period == "DAY":
        return day.isoformat()

    year, week, _ = day.isocalendar()
    return f"{year}-W{week:02d}"


def calculate_streak(
    qualifying_periods,
    *,
    period,
    start_day,
    as_of_day,
    last_day=None,
):
    """
    qualifying_periods:
        {'2026-11-25': True, ...} for DAY
        {'2026-W48': True, ...} for WEEK

    A missing past period breaks the streak.
    The current open period is not treated as missed.
    """

    if period not in ("DAY", "WEEK"):
        raise ValueError("Unsupported period")

    if not isinstance(qualifying_periods, dict):
        raise TypeError("qualifying_periods must be a dict")

    for value in (start_day, as_of_day):
        if type(value) is not date:
            raise TypeError("Dates must be datetime.date")

    if last_day is not None and type(last_day) is not date:
        raise TypeError("last_day must be datetime.date")

    if last_day is None:
        last_day = as_of_day

    result = {
        "period": period,
        "current_streak": 0,
        "longest_streak": 0,
        "completed_periods": 0,
        "missed_periods": 0,
        "pending_current_period": False,
    }

    if last_day < start_day or as_of_day < start_day:
        return result

    cutoff = min(as_of_day, last_day)

    cursor = _period_start(start_day, period)
    final_period = _period_start(cutoff, period)
    current_period = _period_start(as_of_day, period)

    step = timedelta(days=1 if period == "DAY" else 7)

    running = 0

    while cursor <= final_period:
        key = _period_key(cursor, period)
        completed = qualifying_periods.get(key, False)

        if type(completed) is not bool:
            raise ValueError(f"Invalid completion value: {key}")

        # Current period is open if the challenge has
        # not passed its last eligible calendar day.
        is_open = (
            cursor == current_period
            and as_of_day <= last_day
        )

        if completed:
            running += 1
            result["completed_periods"] += 1
            result["longest_streak"] = max(
                result["longest_streak"], running
            )

        elif is_open:
            # Do not break the streak before this period closes.
            result["pending_current_period"] = True

        else:
            running = 0
            result["missed_periods"] += 1

        cursor += step

    result["current_streak"] = running
    return result
