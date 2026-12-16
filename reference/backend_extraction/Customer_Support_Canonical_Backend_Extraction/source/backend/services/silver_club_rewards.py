"""Verify Silver Club milestones and credit each once through the wallet ledger."""

from psycopg2.extras import RealDictCursor

from canonical_identity import get_linked_user_ids, resolve_canonical_user_id
from repositories.profiles import _get_connection
from services.wallet_service import _ensure_and_lock_wallet, credit_silver, credit_wallet

SOURCE_TYPE = "SILVER_CLUB_TASK"
REWARDS = {
    "complete_profile": (100, "Silver Club: Complete your profile"),
    "log_first_meal": (500, "Silver Club: Log your first meal"),
    "connect_health": (500, "Silver Club: Connect your health app"),
    "meal_challenge": (100, "Silver Club: Join the 7-day meal challenge"),
}


class SilverClubAccountChanged(Exception):
    pass


def _eligible_tasks(cur, linked_ids):
    cur.execute(
        """
        WITH account_ids AS (SELECT unnest(%s::uuid[]) AS user_id)
        SELECT
            EXISTS (
                SELECT 1 FROM public.profiles p
                JOIN account_ids a ON p.id = a.user_id
                WHERE length(trim(p.full_name)) > 0
                  AND lower(trim(p.full_name)) NOT IN
                      ('user', 'new user', 'new_user', 'guest', 'member',
                       'unknown', 'default', 'profile', 'username', 'null')
                  AND trim(p.full_name) !~* '^(profile|user)[[:space:]_-]*[0-9]+$'
                  AND trim(p.full_name) !~ '^[0-9.+() -]+$'
                  AND position('@' in p.full_name) = 0
                  AND trim(p.full_name) <> p.id::text
            ) AS complete_profile,
            EXISTS (
                SELECT 1 FROM public.nutrition_diary d
                JOIN account_ids a ON d.user_id = a.user_id
            ) AS log_first_meal,
            EXISTS (
                SELECT 1 FROM public.user_daily_steps s
                JOIN account_ids a ON s.user_id = a.user_id
                WHERE s.source IN ('HEALTH_CONNECT', 'APPLE_HEALTHKIT')
            ) AS connect_health,
            EXISTS (
                SELECT 1 FROM public.challenge_participants p
                JOIN account_ids a ON p.user_id = a.user_id
                JOIN public.challenges c ON c.id = p.challenge_id
                JOIN public.challenge_config_versions v
                  ON v.id = p.config_version_id AND v.challenge_id = c.id
                WHERE p.status IN ('ACTIVE', 'COMPLETED')
                  AND c.challenge_kind = 'OFFICIAL'
                  AND v.duration_days = 7
                  AND position('meal' in lower(c.title)) > 0
            ) AS meal_challenge
        """,
        (linked_ids,),
    )
    return cur.fetchone()


def sync_silver_club(user_id: str, *, expected_account: str, claim_badge: bool):
    canonical_id = resolve_canonical_user_id(user_id)
    linked_ids = get_linked_user_ids(canonical_id)
    if expected_account not in {*linked_ids, canonical_id, user_id}:
        raise SilverClubAccountChanged()

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if claim_badge:
                    cur.execute(
                        """
                        INSERT INTO public.silver_club_memberships (user_id)
                        VALUES (%s::uuid) ON CONFLICT (user_id) DO NOTHING
                        """,
                        (canonical_id,),
                    )
                cur.execute(
                    """
                    SELECT user_id FROM public.silver_club_memberships
                    WHERE user_id = %s::uuid FOR UPDATE
                    """,
                    (canonical_id,),
                )
                if cur.fetchone() is None:
                    return {"badge_claimed": False, "credited_tasks": []}

                cur.execute(
                    """
                    SELECT source_reference FROM public.coin_transactions
                    WHERE user_id = %s::uuid AND source_type = %s
                        AND transaction_type = 'EARN'
                    """,
                    (canonical_id, SOURCE_TYPE),
                )
                credited = {row["source_reference"] for row in cur.fetchall()} & REWARDS.keys()
                if len(credited) == len(REWARDS):
                    return {"badge_claimed": True, "credited_tasks": sorted(credited)}

                eligible = _eligible_tasks(cur, linked_ids)
                to_credit = [task for task in REWARDS if eligible[task] and task not in credited]
                if to_credit:
                    wallet = _ensure_and_lock_wallet(cur, canonical_id)
                    split = wallet["wallet_storage_version"] == "DENOMINATION_SPLIT"
                    for task in to_credit:
                        amount, description = REWARDS[task]
                        fields = dict(
                            user_id=canonical_id,
                            source_type=SOURCE_TYPE,
                            source_reference=task,
                            idempotency_key=f"silver-club:v1:{canonical_id}:{task}",
                            description=description,
                            cur=cur,
                        )
                        if split:
                            credit_silver(amount=amount, **fields)
                        else:
                            credit_wallet(silver_amount=amount, **fields)
                        credited.add(task)
                return {"badge_claimed": True, "credited_tasks": sorted(credited)}
    finally:
        conn.close()
