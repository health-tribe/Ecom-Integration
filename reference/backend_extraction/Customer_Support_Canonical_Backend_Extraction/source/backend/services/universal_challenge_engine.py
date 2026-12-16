
from collections import defaultdict
from decimal import Decimal


def evaluate_activities(activities: list, logs: list) -> dict:
    """
    Evaluate activity targets for any selected period.

    The caller supplies:
    - Activity definitions from the enrolled config version
    - Verified, deduplicated activity logs for that period

    Does not write to the database or award rewards.
    """

    active = [a for a in activities if a["is_active"]]
    if not active:
        raise ValueError("No active activities")

    required = [a for a in active if a["is_required"]]

    activity_ids = {str(a["id"]) for a in active}

    grouped = defaultdict(list)

    for log in logs:
        if log["status"] != "COMPLETED":
            continue

        activity_id = str(log["activity_id"])

        if activity_id not in activity_ids:
            continue

        grouped[activity_id].append(
            Decimal(str(log["completed_value"]))
        )

    results = []
    completed_required = 0

    for activity in active:
        activity_id = str(activity["id"])
        values = grouped[activity_id]

        aggregation = activity["aggregation"]
        target = Decimal(str(activity["target_value"]))

        if aggregation == "COUNT":
            measured = Decimal(len(values))

        elif aggregation == "SUM":
            measured = sum(values, Decimal(0))

        elif aggregation == "MAX":
            measured = max(values, default=Decimal(0))

        else:
            raise ValueError(
                f"Unsupported aggregation: {aggregation}"
            )

        completed = measured >= target

        if activity["is_required"] and completed:
            completed_required += 1

        results.append({
            "activity_code": activity["activity_code"],
            "aggregation": aggregation,
            "measured_value": str(measured),
            "target_value": str(target),
            "is_completed": completed,
        })

    return {
        "required_activities": len(required),
        "completed_activities": completed_required,
        "is_completed": completed_required == len(required),
        "activities": results,
    }
