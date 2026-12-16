"""Simple V1 tribe matching based on onboarding answers."""

TRIBES = (
    "metabolic_rebuilder",
    "super_movers",
    "yoga_harmonizer",
    "recomp_rebel",
    "mystic_hybrids",
)


SCORING = {
    "fit_goal": {
        "weight_loss":              (5, 2, 1, 4, 2),
        "muscle_gain":              (1, 3, 0, 5, 2),
        "maintenance":              (2, 3, 2, 2, 4),
        "endurance":                (1, 5, 1, 2, 3),
        "weight_gain":              (1, 2, 0, 5, 1),
        "improve_nutrition":        (5, 1, 2, 2, 3),
    },

    "hlth_issues": {
        "diabetes":                 (5, 1, 2, 1, 3),
        "high_blood_pressure":      (4, 2, 2, 1, 3),
        "fatty_liver":              (5, 1, 1, 2, 3),
        "high_cholesterol":         (5, 2, 1, 1, 3),
        "heart_condition":          (4, 2, 2, 1, 3),
        "none_reported":            (0, 0, 0, 0, 0),
    },

    "wo_pref": {
        "running":                  (1, 5, 1, 2, 3),
        "walking":                  (2, 4, 2, 1, 3),
        "strength_training":        (1, 4, 1, 5, 3),
        "yoga":                     (0, 0, 6, 0, 0),
    },

    "wo_freq": {
        "0_days":                   (2, 0, 1, 0, 2),
        "1_2_days":                 (2, 2, 2, 1, 3),
        "3_4_days":                 (1, 4, 2, 3, 3),
        "5_plus_days":              (1, 5, 2, 4, 3),
    },

    "join_goals": {
        "community":     (0, 0, 0, 0, 2),
        "motivation":    (0, 1, 0, 1, 1),
        "share_updates": (0, 0, 0, 0, 2),
        },

}


MULTI_FIELDS = {
    "hlth_issues",
    "wo_pref",
    "join_goals",
}


def _add_points(
    totals: dict[str, int],
    points: tuple[int, int, int, int, int],
) -> None:
    for tribe, score in zip(TRIBES, points):
        totals[tribe] += score


def calculate_tribe_matches(
    onboarding: dict,
) -> list[dict]:
    """
    Calculate percentage match for all five tribes.

    Expected relevant onboarding fields:
    fit_goal, hlth_issues, wo_pref, wo_freq, join_goals.

    Unknown values and `other:` values are ignored.
    """

    totals = {
        tribe: 0
        for tribe in TRIBES
    }

    for field, answers in SCORING.items():

        value = onboarding.get(field)

        if field in MULTI_FIELDS:
            values = value if isinstance(value, list) else []
        else:
            values = [value] if value is not None else []

        for answer in values:

            if not isinstance(answer, str):
                continue

            if answer.startswith("other:"):
                continue

            points = answers.get(answer)

            if points is not None:
                _add_points(totals, points)

    grand_total = sum(totals.values())

    if grand_total == 0:
        return []

    ranked = sorted(
        totals.items(),
        key=lambda item: (-item[1], item[0]),
    )

    return [
        {
            "archetype_key": tribe,
            "points": points,
            "match_percentage": round(
                points / grand_total * 100,
                2,
            ),
            "rank": rank,
        }
        for rank, (tribe, points)
        in enumerate(ranked, start=1)
    ]

def recalculate_tribe_matches(user_id: str) -> list[dict]:
    """Calculate and persist tribe matches for a completed onboarding."""

    from repositories.tribe_matching import (
        get_matching_inputs,
        save_tribe_matches,
    )

    data = get_matching_inputs(user_id)

    if not data:
        return []

    matches = calculate_tribe_matches(data)

    if not matches:
        return []

    save_tribe_matches(
        user_id,
        matches,
        data["onboarding_updated_at"],
    )

    return matches