"""Universal optional streak-freeze rules.

Pure logic. No database writes and no coin deductions.
"""

from datetime import date, datetime, time, timedelta
from zoneinfo import ZoneInfo


def _start(day, period):
    if period == "DAY":
        return day
    if period == "WEEK":
        return day - timedelta(days=day.weekday())
    raise ValueError("period must be DAY or WEEK")


def _key(day, period):
    if period == "DAY":
        return day.isoformat()
    year, week, _ = day.isocalendar()
    return f"{year}-W{week:02d}"



def assess_freeze_request(
    *,
    policy,
    state,
    period,
    missed_period_start,
    challenge_start_day,
    challenge_last_day,
    now,
    timezone_name,
    completed,
    already_protected,
    previous_streak,
    recovery_method,
):
    """Evaluate user-selected universal streak recovery.

    FREEZE: consume one available admin-granted freeze.
    COINS: deduct 2 * protected frozen-day count in coins.

    This function only evaluates eligibility.
    No balances or database records are modified.
    """

    if recovery_method not in ("FREEZE", "COINS"):
        raise ValueError("Invalid recovery method")

    if not isinstance(policy, dict):
        raise TypeError("policy must be a dictionary")

    if not isinstance(state, dict):
        raise TypeError("state must be a dictionary")

    if type(policy.get("enabled")) is not bool:
        raise ValueError("Invalid enabled setting")

    recovery_days = policy.get("recovery_days")

    if type(recovery_days) is not int or recovery_days < 0:
        raise ValueError("Invalid recovery_days")

    strk_frz_count = state.get("strk_frz_count")
    free_frz_count = state.get("free_frz_count")
    coin_balance = state.get("coin_balance")

    if type(strk_frz_count) is not int or strk_frz_count < 0:
        raise ValueError("Invalid strk_frz_count")

    if type(free_frz_count) is not int or free_frz_count < 0:
        raise ValueError("Invalid free_frz_count")

    if type(coin_balance) is not int or coin_balance < 0:
        raise ValueError("Invalid coin_balance")

    if type(previous_streak) is not int or previous_streak < 0:
        raise ValueError("Invalid previous_streak")

    if type(completed) is not bool:
        raise ValueError("Invalid completed flag")

    if type(already_protected) is not bool:
        raise ValueError("Invalid protection flag")

    if period not in ("DAY", "WEEK"):
        raise ValueError("Invalid period")

    if any(
        type(value) is not date
        for value in (
            missed_period_start,
            challenge_start_day,
            challenge_last_day,
        )
    ):
        raise TypeError("Period dates must be date objects")

    if _start(missed_period_start, period) != missed_period_start:
        raise ValueError("Invalid missed period start")

    if (
        type(now) is not datetime
        or now.tzinfo is None
        or now.utcoffset() is None
    ):
        raise ValueError("now must be timezone-aware")

    tz = ZoneInfo(timezone_name)
    local_now = now.astimezone(tz)

    period_end = missed_period_start + timedelta(
        days=1 if period == "DAY" else 7
    )

    available_from = datetime.combine(
        period_end, time.min, tzinfo=tz
    )

    expires_at = datetime.combine(
        period_end + timedelta(days=recovery_days),
        time.min,
        tzinfo=tz,
    )

    # Exact configured formula.
    strk_penalty = 2 * strk_frz_count

    def result(eligible, reason):
        return {
            "eligible": eligible,
            "reason": reason,
            "recovery_method": recovery_method,
            "strk_frz_count": strk_frz_count,
            "free_frz_count": free_frz_count,
            "strk_penalty": strk_penalty,
            "freeze_to_consume": (
                1 if eligible and recovery_method == "FREEZE"
                else 0
            ),
            "coins_to_debit": (
                strk_penalty
                if eligible and recovery_method == "COINS"
                else 0
            ),
            "expires_at": expires_at.isoformat(),
        }

    if not policy["enabled"]:
        return result(False, "DISABLED")

    if (
        challenge_start_day > challenge_last_day
        or missed_period_start < challenge_start_day
        or period_end - timedelta(days=1) > challenge_last_day
    ):
        return result(False, "OUTSIDE_CHALLENGE_WINDOW")

    if completed:
        return result(False, "ALREADY_COMPLETED")

    if already_protected:
        return result(False, "ALREADY_PROTECTED")

    if previous_streak == 0:
        return result(False, "NO_STREAK_TO_RECOVER")

    if local_now < available_from:
        return result(False, "PERIOD_STILL_OPEN")

    if local_now >= expires_at:
        return result(False, "RECOVERY_EXPIRED")

    if recovery_method == "FREEZE":
        if free_frz_count < 1:
            return result(False, "NO_FREEZES_AVAILABLE")

        return result(True, "ELIGIBLE")

    if coin_balance < strk_penalty:
        return result(False, "INSUFFICIENT_COINS")

    return result(True, "ELIGIBLE")


def calculate_protected_streak(
    completed,
    protected,
    *,
    period,
    start_day,
    as_of_day,
    last_day,
    resets_streak_on_miss=True,
):
    """Freeze bridges a gap without increasing completed days."""

    if period not in ("DAY", "WEEK"):
        raise ValueError("Unsupported period")

    if any(
        type(d) is not date
        for d in (start_day, as_of_day, last_day)
    ):
        raise TypeError("Dates must be date objects")

    if not isinstance(completed, dict):
        raise TypeError("completed must be dict")

    if not isinstance(protected, (set, frozenset)):
        raise TypeError("protected must be set")

    result = {
        "period": period,
        "current_streak": 0,
        "longest_streak": 0,
        "completed_periods": 0,
        "protected_periods": 0,
        "missed_periods": 0,
        "pending_current_period": False,
    }

    if last_day < start_day or as_of_day < start_day:
        return result

    cursor = _start(start_day, period)
    cutoff = _start(min(as_of_day, last_day), period)
    open_period = _start(as_of_day, period)

    running = 0
    step = timedelta(days=1 if period == "DAY" else 7)

    while cursor <= cutoff:
        key = _key(cursor, period)

        done = completed.get(key, False)
        frozen = key in protected

        if type(done) is not bool:
            raise ValueError(f"Invalid completion: {key}")

        if done and frozen:
            raise ValueError(
                f"{key} cannot be completed and protected"
            )

        is_open = (
            cursor == open_period
            and as_of_day <= last_day
        )

        if done:
            running += 1
            result["completed_periods"] += 1
            result["longest_streak"] = max(
                result["longest_streak"], running
            )

        elif frozen:
            if is_open:
                raise ValueError(
                    "Cannot freeze an open period"
                )
            result["protected_periods"] += 1

        elif is_open:
            result["pending_current_period"] = True

        else:
            if resets_streak_on_miss:
                running = 0
            result["missed_periods"] += 1

        cursor += step

    result["current_streak"] = running

    return result


def _compute_recovery_cost_silver(
    recovery_policy: dict,
    prior_recoveries: int,
    *,
    is_freeze_paid: bool = False,
    silver_per_gold: int | None = None,
) -> int:
    from services.wallet_service import normalize_to_silver

    if is_freeze_paid:
        return normalize_to_silver(
            gold=int(recovery_policy.get("freeze_cost_gold") or 0),
            silver=int(recovery_policy.get("freeze_cost_silver") or 0),
            require_positive=False,
            silver_per_gold=silver_per_gold,
        )
    base_gold = int(recovery_policy.get("repair_cost_gold") or 0)
    base_silver = int(recovery_policy.get("repair_cost_silver") or 0)
    step = int(recovery_policy.get("coin_cost_step_silver") or 0)
    if base_gold > 0 or base_silver > 0 or step > 0:
        return normalize_to_silver(
            gold=base_gold,
            silver=base_silver,
            require_positive=False,
            silver_per_gold=silver_per_gold,
        ) + (step * prior_recoveries)
    return 2 * prior_recoveries


def _consecutive_protected_run(protected: set[str], target_day: date) -> int:
    run = 1
    cursor = target_day - timedelta(days=1)
    while cursor.isoformat() in protected:
        run += 1
        cursor -= timedelta(days=1)
    cursor = target_day + timedelta(days=1)
    while cursor.isoformat() in protected:
        run += 1
        cursor += timedelta(days=1)
    return run


def _active_day_codes(cur, challenge_id: str, config_version_id: str, rules: dict) -> set[str]:
    from services.universal_completion_rules import extract_daily_condition
    cur.execute(
        """
        SELECT activity_code, is_required, is_active
          FROM public.challenge_activities
         WHERE challenge_id = %s::uuid
           AND config_version_id = %s::uuid
           AND is_active = TRUE
        """,
        (challenge_id, config_version_id),
    )
    acts = [dict(r) for r in cur.fetchall()]
    cond = extract_daily_condition(rules, acts)
    if not cond:
        return set()
    return {a["activity_code"] for a in acts}


def redeem_official_freeze(
    *,
    challenge_id: str,
    user_id: str,
    missed_period_start: date,
    recovery_method: str = "FREEZE",
    action_type: str = "REPAIR",
) -> dict:
    """Atomically redeem a free freeze or coin-based streak repair for a missed DAY."""
    from psycopg2.extras import RealDictCursor
    from canonical_identity import get_linked_user_ids
    from repositories.profiles import _get_connection
    import services.official_challenge_activity as oca_svc
    from services.wallet_service import InsufficientWalletBalanceError, debit_wallet, split_silver_balance

    if type(missed_period_start) is not date:
        raise ValueError("missed_period_start must be a date")
    if recovery_method not in ("FREEZE", "COINS"):
        raise ValueError("Invalid recovery method")
    if action_type not in ("FREEZE", "REPAIR"):
        raise ValueError("Invalid action_type")

    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT
                        p.id::text AS participant_id,
                        p.user_id::text AS user_id,
                        p.challenge_id::text AS challenge_id,
                        p.config_version_id::text AS config_version_id,
                        p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                        p.timezone, p.free_frz_count, p.strk_frz_count,
                        c.timezone AS challenge_timezone,
                        c.start_at AS challenge_starts_at,
                        c.end_at AS challenge_ends_at,
                        cv.duration_days, cv.rules, cv.silver_per_gold_snapshot
                    FROM public.challenge_participants p
                    JOIN public.challenges c ON c.id = p.challenge_id
                    JOIN public.challenge_config_versions cv
                      ON cv.id = p.config_version_id AND cv.challenge_id = p.challenge_id
                    WHERE p.challenge_id = %s::uuid
                      AND p.user_id = ANY(%s::uuid[])
                      AND p.status = 'ACTIVE'
                      AND c.challenge_kind = 'OFFICIAL'
                      AND c.status = 'ONGOING'
                      AND c.published_at IS NOT NULL
                      AND c.withdrawn_at IS NULL
                      AND cv.status = 'PUBLISHED'
                      AND cv.published_at IS NOT NULL
                    ORDER BY CASE WHEN p.user_id = %s::uuid THEN 0 ELSE 1 END, p.joined_at DESC
                    LIMIT 1
                    FOR UPDATE OF p
                    """,
                    (challenge_id, linked_ids, user_id),
                )
                p = cur.fetchone()
                if p is None:
                    raise ValueError("No eligible active Official enrollment")

                start, end, tz = oca_svc._effective_window(p)
                now_local = oca_svc.current_utc_now().astimezone(tz)
                first_day = start.astimezone(tz).date()
                last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()

                if not first_day <= missed_period_start <= last_day:
                    raise ValueError("OUTSIDE_CHALLENGE_WINDOW")

                rules = p["rules"] or {}
                recovery_policy = rules.get("streak_recovery") or {}
                if not isinstance(recovery_policy, dict):
                    raise ValueError("Invalid recovery policy")
                if recovery_policy.get("enabled") is False:
                    raise ValueError("RECOVERY_DISABLED")
                if recovery_method == "FREEZE" and recovery_policy.get("allow_free_freeze") is False:
                    raise ValueError("FREE_FREEZE_DISABLED")
                if recovery_method == "COINS" and recovery_policy.get("allow_coin_repair") is False:
                    raise ValueError("COIN_REPAIR_DISABLED")

                recovery_days = recovery_policy.get("recovery_days", 3)
                if type(recovery_days) is not int or recovery_days < 1:
                    raise ValueError("Invalid recovery_days configuration")

                if not _active_day_codes(cur, challenge_id, p["config_version_id"], rules):
                    raise ValueError("DAILY_STREAK_NOT_CONFIGURED")

                cur.execute(
                    """
                    SELECT activity_date, is_completed
                      FROM public.challenge_daily_progress
                     WHERE participant_id = %s::uuid
                       AND challenge_id = %s::uuid
                       AND config_version_id = %s::uuid
                       AND activity_date BETWEEN %s AND %s
                    """,
                    (p["participant_id"], challenge_id, p["config_version_id"], first_day, last_day),
                )
                completed = {row["activity_date"].isoformat(): bool(row["is_completed"]) for row in cur.fetchall()}
                target_key = missed_period_start.isoformat()
                if completed.get(target_key, False):
                    raise ValueError("ALREADY_COMPLETED")

                cur.execute(
                    """
                    SELECT missed_period_start
                      FROM public.challenge_streak_recoveries
                     WHERE participant_id = %s::uuid
                       AND challenge_id = %s::uuid
                       AND period = 'DAY'
                       AND status = 'APPLIED'
                    """,
                    (p["participant_id"], challenge_id),
                )
                protected = {row["missed_period_start"].isoformat() for row in cur.fetchall()}
                if target_key in protected:
                    return {
                        "applied": False,
                        "duplicate": True,
                        "reason": "ALREADY_PROTECTED",
                        "participant_id": p["participant_id"],
                        "missed_period_start": target_key,
                    }

                max_rec = recovery_policy.get("max_recoveries_per_challenge")
                if max_rec is not None and len(protected) >= int(max_rec):
                    raise ValueError("MAX_RECOVERIES_REACHED")

                max_consec = recovery_policy.get("max_consecutive_protected_days")
                if max_consec is not None and _consecutive_protected_run(protected, missed_period_start) > int(max_consec):
                    raise ValueError("MAX_CONSECUTIVE_PROTECTED_DAYS_REACHED")

                available_from = datetime.combine(missed_period_start + timedelta(days=1), time.min, tzinfo=tz)
                expires_at = datetime.combine(missed_period_start + timedelta(days=1 + recovery_days), time.min, tzinfo=tz)
                if now_local < available_from:
                    raise ValueError("PERIOD_STILL_OPEN")
                if now_local >= expires_at:
                    raise ValueError("RECOVERY_EXPIRED")

                previous_day = missed_period_start - timedelta(days=1)
                previous_stats = calculate_protected_streak(
                    completed,
                    protected,
                    period="DAY",
                    start_day=first_day,
                    as_of_day=missed_period_start,
                    last_day=previous_day,
                )
                if previous_stats["current_streak"] < 1:
                    raise ValueError("NO_STREAK_TO_RECOVER")

                penalty = _compute_recovery_cost_silver(
                    recovery_policy,
                    int(p["strk_frz_count"]),
                    silver_per_gold=p.get("silver_per_gold_snapshot"),
                )
                coin_transaction_id = None

                if recovery_method == "FREEZE":
                    cur.execute(
                        """
                        UPDATE public.challenge_participants
                           SET free_frz_count = free_frz_count - 1,
                               strk_frz_count = strk_frz_count + 1
                         WHERE id = %s::uuid AND challenge_id = %s::uuid AND free_frz_count > 0
                        RETURNING free_frz_count, strk_frz_count
                        """,
                        (p["participant_id"], challenge_id),
                    )
                    updated_balance = cur.fetchone()
                    if updated_balance is None:
                        raise ValueError("NO_FREEZES_AVAILABLE")
                    coins_spent = 0
                else:
                    coins_spent = penalty
                    if penalty > 0:
                        try:
                            deb = debit_wallet(
                                user_id=p["user_id"],
                                silver_amount=penalty,
                                source_type="STREAK_RECOVERY",
                                source_reference=f"{challenge_id}:DAY:{target_key}",
                                idempotency_key=f"streak-recovery:{p['participant_id']}:DAY:{target_key}",
                                description=f"Streak {action_type.lower()} for {target_key}",
                                cur=cur,
                            )
                            coin_transaction_id = deb["transaction"]["id"]
                        except InsufficientWalletBalanceError as exc:
                            raise ValueError("INSUFFICIENT_COINS") from exc

                    cur.execute(
                        """
                        UPDATE public.challenge_participants
                           SET strk_frz_count = strk_frz_count + 1
                         WHERE id = %s::uuid AND challenge_id = %s::uuid
                        RETURNING free_frz_count, strk_frz_count
                        """,
                        (p["participant_id"], challenge_id),
                    )
                    updated_balance = cur.fetchone()

                cur.execute(
                    """
                    INSERT INTO public.challenge_streak_recoveries (
                        participant_id, challenge_id, period, missed_period_start,
                        recovery_method, action_type, source_mode, status,
                        coins_spent, coin_transaction_id
                    )
                    VALUES (%s::uuid, %s::uuid, 'DAY', %s, %s, %s, 'MANUAL', 'APPLIED', %s, %s::uuid)
                    ON CONFLICT (participant_id, period, missed_period_start)
                    DO UPDATE SET
                        recovery_method = EXCLUDED.recovery_method,
                        action_type = EXCLUDED.action_type,
                        source_mode = 'MANUAL',
                        status = 'APPLIED',
                        coins_spent = EXCLUDED.coins_spent,
                        coin_transaction_id = EXCLUDED.coin_transaction_id,
                        refund_transaction_id = NULL,
                        refunded_at = NULL
                    RETURNING id::text AS recovery_id
                    """,
                    (p["participant_id"], challenge_id, missed_period_start, recovery_method, action_type, coins_spent, coin_transaction_id),
                )
                recovery = cur.fetchone()
                oca_svc._sync_daily_streak_snapshots(cur, p, tz)
                protected.add(target_key)
                live_streak = calculate_protected_streak(
                    completed, protected, period="DAY", start_day=first_day, as_of_day=now_local.date(), last_day=last_day,
                )
                return {
                    "applied": True,
                    "duplicate": False,
                    "recovery_id": recovery["recovery_id"],
                    "participant_id": p["participant_id"],
                    "missed_period_start": target_key,
                    "recovery_method": recovery_method,
                    "action_type": action_type,
                    "free_frz_count": updated_balance["free_frz_count"],
                    "strk_frz_count": updated_balance["strk_frz_count"],
                    "coins_spent": coins_spent,
                    "denomination_spent": split_silver_balance(coins_spent),
                    "coin_transaction_id": coin_transaction_id,
                    "streak": live_streak,
                }
    finally:
        conn.close()


def apply_automatic_streak_protection(cur, participant: dict, tz, daily_completed_map: dict[str, bool]) -> int:
    """Automatically consume free freezes for missed past days when auto_consume_freeze=True."""
    import services.official_challenge_activity as oca_svc

    rules = participant.get("rules") or {}
    policy = rules.get("streak_recovery") or {}
    if not policy.get("enabled") or not policy.get("auto_consume_freeze"):
        return 0
    if policy.get("allow_free_freeze") is False:
        return 0

    free_avail = int(participant.get("free_frz_count") or 0)
    if free_avail <= 0:
        return 0

    start, end, _ = oca_svc._effective_window(participant)
    first_day = start.astimezone(tz).date()
    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
    today_local = oca_svc.current_utc_now().astimezone(tz).date()
    closed_end = min(today_local - timedelta(days=1), last_day)
    if closed_end < first_day:
        return 0

    recovery_days = int(policy.get("recovery_days") or 3)
    max_rec = policy.get("max_recoveries_per_challenge")
    max_consec = policy.get("max_consecutive_protected_days")

    cur.execute(
        """
        SELECT missed_period_start
          FROM public.challenge_streak_recoveries
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND period = 'DAY'
           AND status = 'APPLIED'
        """,
        (participant["participant_id"], participant["challenge_id"]),
    )
    protected = {row["missed_period_start"].isoformat() for row in cur.fetchall()}

    applied = 0
    cursor = first_day
    while cursor <= closed_end and free_avail > 0:
        d_iso = cursor.isoformat()
        if not daily_completed_map.get(d_iso, False) and d_iso not in protected:
            if (today_local - cursor).days <= recovery_days:
                if max_rec is not None and len(protected) >= int(max_rec):
                    break
                if max_consec is None or _consecutive_protected_run(protected, cursor) <= int(max_consec):
                    prev_stats = calculate_protected_streak(
                        daily_completed_map, protected, period="DAY",
                        start_day=first_day, as_of_day=cursor, last_day=cursor - timedelta(days=1),
                    )
                    if prev_stats["current_streak"] >= 1:
                        cur.execute(
                            """
                            UPDATE public.challenge_participants
                               SET free_frz_count = free_frz_count - 1,
                                   strk_frz_count = strk_frz_count + 1
                             WHERE id = %s::uuid AND free_frz_count > 0
                            """,
                            (participant["participant_id"],),
                        )
                        if cur.rowcount > 0:
                            cur.execute(
                                """
                                INSERT INTO public.challenge_streak_recoveries (
                                    participant_id, challenge_id, period, missed_period_start,
                                    recovery_method, action_type, source_mode, status, coins_spent
                                )
                                VALUES (%s::uuid, %s::uuid, 'DAY', %s, 'FREEZE', 'FREEZE', 'AUTO', 'APPLIED', 0)
                                ON CONFLICT (participant_id, period, missed_period_start) DO NOTHING
                                """,
                                (participant["participant_id"], participant["challenge_id"], cursor),
                            )
                            protected.add(d_iso)
                            free_avail -= 1
                            applied += 1
        cursor += timedelta(days=1)

    if applied > 0:
        oca_svc._sync_daily_streak_snapshots(cur, participant, tz)
    return applied


def grant_milestone_freezes(cur, participant: dict, streak_value: int) -> int:
    """Grant free freezes on configured streak milestones up to max_freeze_inventory."""
    rules = participant.get("rules") or {}
    policy = rules.get("streak_recovery") or {}
    grants = policy.get("milestone_freeze_grants") or []
    if not policy.get("enabled") or not grants or streak_value <= 0:
        return 0

    max_inv = int(policy.get("max_freeze_inventory") or 5)
    granted_list = list(participant.get("granted_freeze_milestones") or [])
    already = {int(x) for x in granted_list}
    added_total = 0

    for g in grants:
        s_days = int(g["streak_days"])
        g_cnt = int(g["grant_count"])
        if s_days in already or streak_value < s_days:
            continue
        cur.execute(
            """
            UPDATE public.challenge_participants
               SET free_frz_count = LEAST(%s, free_frz_count + %s),
                   granted_freeze_milestones = granted_freeze_milestones || %s::jsonb
             WHERE id = %s::uuid
            """,
            (max_inv, g_cnt, f"[{s_days}]", participant["participant_id"]),
        )
        already.add(s_days)
        added_total += g_cnt
    return added_total


def refund_unnecessary_recoveries(cur, participant: dict, daily_completed_map: dict[str, bool]) -> int:
    """Refund applied freeze/coin recoveries when delayed valid activity completes the day."""
    from services.wallet_service import credit_wallet

    completed_dates = [date.fromisoformat(d) for d, ok in daily_completed_map.items() if ok]
    if not completed_dates:
        return 0

    cur.execute(
        """
        SELECT id::text AS id, missed_period_start, recovery_method, coins_spent, coin_transaction_id::text AS coin_transaction_id
          FROM public.challenge_streak_recoveries
         WHERE participant_id = %s::uuid
           AND challenge_id = %s::uuid
           AND period = 'DAY'
           AND status = 'APPLIED'
           AND missed_period_start = ANY(%s::date[])
         FOR UPDATE
        """,
        (participant["participant_id"], participant["challenge_id"], completed_dates),
    )
    rows = [dict(r) for r in cur.fetchall()]
    if not rows:
        return 0

    policy = (participant.get("rules") or {}).get("streak_recovery") or {}
    max_inv = int(policy.get("max_freeze_inventory") or 5)
    refunded = 0

    for row in rows:
        refund_tx_id = None
        if row["recovery_method"] == "FREEZE":
            cur.execute(
                """
                UPDATE public.challenge_participants
                   SET free_frz_count = LEAST(%s, free_frz_count + 1),
                       strk_frz_count = GREATEST(0, strk_frz_count - 1)
                 WHERE id = %s::uuid
                """,
                (max_inv, participant["participant_id"]),
            )
        elif row["recovery_method"] == "COINS" and int(row["coins_spent"] or 0) > 0:
            cred = credit_wallet(
                user_id=participant["user_id"],
                silver_amount=int(row["coins_spent"]),
                source_type="STREAK_RECOVERY_REFUND",
                source_reference=f"{participant['challenge_id']}:DAY:{row['missed_period_start'].isoformat()}",
                idempotency_key=f"streak-refund:{row['id']}",
                description=f"Refund for delayed activity on {row['missed_period_start'].isoformat()}",
                cur=cur,
            )
            refund_tx_id = cred["transaction"]["id"]
            cur.execute(
                "UPDATE public.challenge_participants SET strk_frz_count = GREATEST(0, strk_frz_count - 1) WHERE id = %s::uuid",
                (participant["participant_id"],),
            )

        cur.execute(
            """
            UPDATE public.challenge_streak_recoveries
               SET status = 'REFUNDED',
                   refund_transaction_id = %s::uuid,
                   refunded_at = NOW()
             WHERE id = %s::uuid
            """,
            (refund_tx_id, row["id"]),
        )
        refunded += 1
    return refunded


def has_open_recovery_window(participant: dict, daily_completed_map: dict[str, bool], protected: set[str], tz) -> bool:
    """Return True if any missed past day is still within recovery_days eligibility."""
    import services.official_challenge_activity as oca_svc

    policy = (participant.get("rules") or {}).get("streak_recovery") or {}
    if not policy.get("enabled"):
        return False
    recovery_days = int(policy.get("recovery_days") or 3)
    start, end, _ = oca_svc._effective_window(participant)
    first_day = start.astimezone(tz).date()
    last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
    today_local = oca_svc.current_utc_now().astimezone(tz).date()
    closed_end = min(today_local - timedelta(days=1), last_day)

    cursor = first_day
    while cursor <= closed_end:
        d_iso = cursor.isoformat()
        if not daily_completed_map.get(d_iso, False) and d_iso not in protected:
            if (today_local - cursor).days <= recovery_days:
                return True
        cursor += timedelta(days=1)
    return False


def get_streak_protection_summary(challenge_id: str, user_id: str) -> dict | None:
    from psycopg2.extras import RealDictCursor
    from canonical_identity import get_linked_user_ids
    from repositories.profiles import _get_connection
    import services.official_challenge_activity as oca_svc
    from services.wallet_service import split_silver_balance

    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id, p.config_version_id::text AS config_version_id,
                       p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone, p.free_frz_count, p.strk_frz_count,
                       c.timezone AS challenge_timezone, c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at, cv.duration_days, cv.rules, cv.silver_per_gold_snapshot
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv ON cv.id = p.config_version_id
                 WHERE p.challenge_id = %s::uuid AND p.user_id = ANY(%s::uuid[])
                 LIMIT 1
                """,
                (challenge_id, linked_ids),
            )
            p = cur.fetchone()
            if p is None:
                return None

            policy = (p["rules"] or {}).get("streak_recovery") or {}
            cost_silver = _compute_recovery_cost_silver(
                policy,
                int(p["strk_frz_count"]),
                silver_per_gold=p.get("silver_per_gold_snapshot"),
            )
            cur.execute(
                """
                SELECT id::text AS id, missed_period_start, recovery_method,
                       action_type, source_mode, status, coins_spent, created_at, refunded_at
                  FROM public.challenge_streak_recoveries
                 WHERE participant_id = %s::uuid AND challenge_id = %s::uuid
                 ORDER BY missed_period_start DESC, created_at DESC
                """,
                (p["participant_id"], challenge_id),
            )
            history = [
                {
                    **dict(r),
                    "missed_period_start": r["missed_period_start"].isoformat(),
                    "coins_spent": int(r["coins_spent"]),
                    "created_at": r["created_at"].isoformat() if r["created_at"] else None,
                    "refunded_at": r["refunded_at"].isoformat() if r["refunded_at"] else None,
                }
                for r in cur.fetchall()
            ]
            return {
                "challenge_id": challenge_id,
                "participant_id": p["participant_id"],
                "enabled": bool(policy.get("enabled", False)),
                "free_frz_count": int(p["free_frz_count"]),
                "strk_frz_count": int(p["strk_frz_count"]),
                "max_freeze_inventory": int(policy.get("max_freeze_inventory") or 5),
                "auto_consume_freeze": bool(policy.get("auto_consume_freeze", False)),
                "allow_free_freeze": bool(policy.get("allow_free_freeze", True)),
                "allow_coin_repair": bool(policy.get("allow_coin_repair", True)),
                "recovery_days": int(policy.get("recovery_days") or 3),
                "next_repair_cost_silver": cost_silver,
                "next_repair_cost": split_silver_balance(cost_silver),
                "history": history,
            }
    finally:
        conn.close()


def preview_streak_recovery(challenge_id: str, user_id: str, missed_period_start: date) -> dict | None:
    from psycopg2.extras import RealDictCursor
    from canonical_identity import get_linked_user_ids
    from repositories.profiles import _get_connection
    import services.official_challenge_activity as oca_svc
    from services.wallet_service import get_wallet_balance, split_silver_balance

    linked_ids = list(dict.fromkeys(str(uid) for uid in get_linked_user_ids(user_id)))
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT p.id::text AS participant_id, p.user_id::text AS user_id,
                       p.challenge_id::text AS challenge_id, p.config_version_id::text AS config_version_id,
                       p.status, p.joined_at, p.cycle_started_at, p.cycle_ends_at,
                       p.timezone, p.free_frz_count, p.strk_frz_count,
                       c.timezone AS challenge_timezone, c.start_at AS challenge_starts_at,
                       c.end_at AS challenge_ends_at, cv.duration_days, cv.rules, cv.silver_per_gold_snapshot
                  FROM public.challenge_participants p
                  JOIN public.challenges c ON c.id = p.challenge_id
                  JOIN public.challenge_config_versions cv ON cv.id = p.config_version_id
                 WHERE p.challenge_id = %s::uuid AND p.user_id = ANY(%s::uuid[])
                 LIMIT 1
                """,
                (challenge_id, linked_ids),
            )
            p = cur.fetchone()
            if p is None:
                return None
            start, end, tz = oca_svc._effective_window(p)
            first_day = start.astimezone(tz).date()
            last_day = (end.astimezone(tz) - timedelta(microseconds=1)).date()
            now_local = oca_svc.current_utc_now().astimezone(tz)
            cur.execute(
                "SELECT activity_date, is_completed FROM public.challenge_daily_progress WHERE participant_id = %s::uuid AND challenge_id = %s::uuid",
                (p["participant_id"], challenge_id),
            )
            completed = {r["activity_date"].isoformat(): bool(r["is_completed"]) for r in cur.fetchall()}
            cur.execute(
                "SELECT missed_period_start FROM public.challenge_streak_recoveries WHERE participant_id = %s::uuid AND challenge_id = %s::uuid AND status = 'APPLIED'",
                (p["participant_id"], challenge_id),
            )
            protected = {r["missed_period_start"].isoformat() for r in cur.fetchall()}

            policy = (p["rules"] or {}).get("streak_recovery") or {}
            recovery_days = int(policy.get("recovery_days") or 3)
            tz_name = getattr(tz, "key", None) or str(tz)
            now_utc = oca_svc.current_utc_now()
            wallet_silver = int(get_wallet_balance(p["user_id"])["balance_silver"])
            recovery_method = (
                "FREEZE"
                if int(p["free_frz_count"]) > 0 and bool(policy.get("allow_free_freeze", True))
                else "COINS"
            )
            prev_day = missed_period_start - timedelta(days=1)
            prev_streak = 0
            while prev_day >= first_day and (
                completed.get(prev_day.isoformat(), False)
                or prev_day.isoformat() in protected
            ):
                prev_streak += 1
                prev_day -= timedelta(days=1)

            assessment = assess_freeze_request(
                policy={
                    "enabled": bool(policy.get("enabled", False)),
                    "recovery_days": recovery_days,
                },
                state={
                    "strk_frz_count": int(p["strk_frz_count"]),
                    "free_frz_count": int(p["free_frz_count"]),
                    "coin_balance": wallet_silver,
                },
                period="DAY",
                missed_period_start=missed_period_start,
                challenge_start_day=first_day,
                challenge_last_day=last_day,
                now=now_utc,
                timezone_name=tz_name,
                completed=bool(completed.get(missed_period_start.isoformat(), False)),
                already_protected=missed_period_start.isoformat() in protected,
                previous_streak=prev_streak,
                recovery_method=recovery_method,
            )
            cost_silver = _compute_recovery_cost_silver(
                policy,
                int(p["strk_frz_count"]),
                silver_per_gold=p.get("silver_per_gold_snapshot"),
            )
            return {
                **assessment,
                "cost_silver": cost_silver,
                "cost_denomination": split_silver_balance(cost_silver),
                "enabled": bool(policy.get("enabled", False)),
            }
    finally:
        conn.close()
