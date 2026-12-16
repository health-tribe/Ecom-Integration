"""Read progress for the Silver Club badge and target cards."""

from datetime import date, timedelta

from canonical_identity import get_linked_user_ids
from repositories.profiles import _get_connection


def summarize_active_days(days: list[date], today: date) -> dict:
    """A day is active when it has a logged meal or a positive synced step count."""
    days = sorted({day for day in days if day <= today})
    window = timedelta(days=27)
    left = longest = consecutive = 0
    previous = None
    consistency_earned = False
    for index, day in enumerate(days):
        while day - days[left] > window:
            left += 1
        consistency_earned |= index - left + 1 >= 8
        consecutive = consecutive + 1 if previous and day - previous == timedelta(days=1) else 1
        longest = max(longest, consecutive)
        previous = day
    return {
        "active_days_28": sum(day >= today - window for day in days),
        "consistency_earned": consistency_earned,
        "longest_active_streak": longest,
    }


def get_silver_club_progress(user_id: str) -> dict:
    linked = get_linked_user_ids(user_id)
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT date FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])
                UNION
                SELECT activity_date FROM public.user_daily_steps
                 WHERE user_id = ANY(%s::uuid[]) AND step_count > 0
                """,
                (linked, linked),
            )
            progress = summarize_active_days([row[0] for row in cur.fetchall()], date.today())
            cur.execute(
                """
                SELECT COALESCE(MAX(qualified.days), 0)
                FROM public.challenge_participants p
                JOIN public.challenges c ON c.id = p.challenge_id
                JOIN public.challenge_config_versions v
                  ON v.id = p.config_version_id AND v.challenge_id = c.id
                CROSS JOIN LATERAL (
                    SELECT COUNT(*) AS days
                    FROM (
                        SELECT d.date
                        FROM public.nutrition_diary d
                        WHERE d.user_id = ANY(%s::uuid[])
                          AND d.date >= (COALESCE(p.cycle_started_at, p.joined_at)
                                         AT TIME ZONE COALESCE(NULLIF(p.timezone, ''), 'UTC'))::date
                          AND d.date < (COALESCE(p.cycle_started_at, p.joined_at)
                                        AT TIME ZONE COALESCE(NULLIF(p.timezone, ''), 'UTC'))::date + 7
                          AND d.date <= (CURRENT_TIMESTAMP
                                         AT TIME ZONE COALESCE(NULLIF(p.timezone, ''), 'UTC'))::date
                        GROUP BY d.date
                        HAVING COUNT(DISTINCT d.meal_type) >= 2
                    ) logged_days
                ) qualified
                WHERE p.user_id = ANY(%s::uuid[])
                  AND p.status IN ('ACTIVE', 'COMPLETED')
                  AND c.challenge_kind = 'OFFICIAL'
                  AND v.duration_days = 7
                  AND position('meal' in lower(c.title)) > 0
                """,
                (linked, linked),
            )
            progress["meal_days"] = int(cur.fetchone()[0])
            return progress
    finally:
        conn.close()
