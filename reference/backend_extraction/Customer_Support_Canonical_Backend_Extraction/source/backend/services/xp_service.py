"""Universal XP & Dynamic Rank Progression Engine.

XP is non-spendable, integer-only, and independent of Gold/Silver coins.
Rank progression is data-driven from `public.rank_definitions`.
"""

from __future__ import annotations

from typing import Any

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import resolve_canonical_user_id
from repositories.profiles import _get_connection


class XPTransactionNotFoundError(ValueError):
    """Raised when a referenced XP transaction does not exist for the user."""


class RankValidationError(ValueError):
    """Raised when rank configuration violates ordering or uniqueness."""


def _format_rank(row: dict[str, Any] | None) -> dict[str, Any] | None:
    if row is None:
        return None
    return {
        "id": str(row["id"]),
        "rank_code": row["rank_code"],
        "rank_name": row["rank_name"],
        "rank_level": int(row["rank_level"]),
        "display_order": int(row["display_order"]),
        "min_xp": int(row["min_xp"]),
        "description": row["description"],
        "icon_key": row["icon_key"],
        "badge_key": row["badge_key"],
        "image_url": row["image_url"],
        "is_active": bool(row["is_active"]),
    }


def _format_xp_tx(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "user_id": str(row["user_id"]),
        "transaction_type": row["transaction_type"],
        "amount": int(row["amount"]),
        "xp_before": int(row["xp_before"]),
        "xp_after": int(row["xp_after"]),
        "related_transaction_id": str(row["related_transaction_id"]) if row.get("related_transaction_id") else None,
        "source_type": row["source_type"],
        "source_reference": row["source_reference"],
        "idempotency_key": row["idempotency_key"],
        "description": row["description"],
        "metadata": row["metadata"] or {},
        "created_at": row["created_at"].isoformat() if row.get("created_at") else None,
    }


def _load_active_ranks(cur) -> list[dict[str, Any]]:
    cur.execute(
        """
        SELECT id::text AS id, rank_code, rank_name, rank_level,
               display_order, min_xp, description, icon_key,
               badge_key, image_url, is_active
          FROM public.rank_definitions
         WHERE is_active = TRUE
         ORDER BY min_xp ASC, rank_level ASC
        """
    )
    return [dict(r) for r in cur.fetchall()]


def _compute_progression(
    total_xp: int,
    active_ranks: list[dict[str, Any]],
    stored_rank: dict[str, Any] | None = None,
) -> dict[str, Any]:
    if not active_ranks:
        return {
            "current_rank": _format_rank(stored_rank),
            "next_rank": None,
            "remaining_xp_to_next": 0,
            "progress_percentage": 100.0 if stored_rank else 0.0,
            "is_max_rank": stored_rank is not None,
        }

    # Eligible active rank for total_xp
    eligible = [r for r in active_ranks if int(r["min_xp"]) <= total_xp]
    current = eligible[-1] if eligible else active_ranks[0]

    # If user holds a higher stored rank (e.g. rank thresholds changed upward), protect it
    if stored_rank is not None and int(stored_rank["rank_level"]) > int(current["rank_level"]):
        current = stored_rank

    next_candidates = [
        r for r in active_ranks
        if int(r["min_xp"]) > int(current["min_xp"])
        and int(r["rank_level"]) > int(current["rank_level"])
    ]
    next_rank = next_candidates[0] if next_candidates else None

    if next_rank is None:
        return {
            "current_rank": _format_rank(current),
            "next_rank": None,
            "remaining_xp_to_next": 0,
            "progress_percentage": 100.0,
            "is_max_rank": True,
        }

    cur_min = int(current["min_xp"])
    nxt_min = int(next_rank["min_xp"])
    span = max(1, nxt_min - cur_min)
    earned_in_tier = max(0, total_xp - cur_min)
    remaining = max(0, nxt_min - total_xp)
    pct = round(min(100.0, (earned_in_tier / span) * 100.0), 2)

    return {
        "current_rank": _format_rank(current),
        "next_rank": _format_rank(next_rank),
        "remaining_xp_to_next": remaining,
        "progress_percentage": pct,
        "is_max_rank": False,
    }


def _ensure_and_lock_xp_account(cur, canonical_user_id: str) -> dict[str, Any]:
    cur.execute(
        """
        INSERT INTO public.user_xp_accounts (user_id)
        VALUES (%s::uuid)
        ON CONFLICT (user_id) DO NOTHING
        """,
        (canonical_user_id,),
    )
    cur.execute(
        """
        SELECT user_id::text AS user_id, total_xp, lifetime_xp,
               current_rank_id::text AS current_rank_id, updated_at
          FROM public.user_xp_accounts
         WHERE user_id = %s::uuid
         FOR UPDATE
        """,
        (canonical_user_id,),
    )
    account = dict(cur.fetchone())
    if account["current_rank_id"] is None:
        active_ranks = _load_active_ranks(cur)
        if active_ranks:
            initial = active_ranks[0]
            cur.execute(
                """
                UPDATE public.user_xp_accounts
                   SET current_rank_id = %s::uuid, updated_at = NOW()
                 WHERE user_id = %s::uuid
                """,
                (initial["id"], canonical_user_id),
            )
            cur.execute(
                """
                INSERT INTO public.user_rank_history
                    (user_id, from_rank_id, to_rank_id, rank_code, rank_name,
                     rank_level, min_xp_snapshot, user_xp_at_event, event_type, reason)
                VALUES
                    (%s::uuid, NULL, %s::uuid, %s, %s, %s, %s, %s, 'INITIAL', 'Initial rank assignment')
                """,
                (
                    canonical_user_id, initial["id"], initial["rank_code"],
                    initial["rank_name"], initial["rank_level"],
                    initial["min_xp"], account["total_xp"],
                ),
            )
            account["current_rank_id"] = initial["id"]
    return account


def _find_idempotent_xp_tx(cur, canonical_user_id: str, idempotency_key: str) -> dict[str, Any] | None:
    cur.execute(
        """
        SELECT id::text AS id, user_id::text AS user_id, transaction_type,
               amount, xp_before, xp_after,
               related_transaction_id::text AS related_transaction_id,
               source_type, source_reference, idempotency_key,
               description, metadata, created_at
          FROM public.xp_transactions
         WHERE user_id = %s::uuid
           AND idempotency_key = %s
         LIMIT 1
        """,
        (canonical_user_id, idempotency_key),
    )
    row = cur.fetchone()
    return dict(row) if row else None


def _load_rank_by_id(cur, rank_id: str | None) -> dict[str, Any] | None:
    if not rank_id:
        return None
    cur.execute(
        """
        SELECT id::text AS id, rank_code, rank_name, rank_level,
               display_order, min_xp, description, icon_key,
               badge_key, image_url, is_active
          FROM public.rank_definitions
         WHERE id = %s::uuid
         LIMIT 1
        """,
        (rank_id,),
    )
    row = cur.fetchone()
    return dict(row) if row else None


def _apply_rank_transitions(
    cur,
    *,
    canonical_user_id: str,
    old_rank: dict[str, Any] | None,
    new_xp: int,
    xp_tx_id: str,
    allow_downgrade: bool = False,
    downgrade_reason: str | None = None,
) -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
    active_ranks = _load_active_ranks(cur)
    if not active_ranks:
        return old_rank, []

    eligible = [r for r in active_ranks if int(r["min_xp"]) <= new_xp]
    target_rank = eligible[-1] if eligible else active_ranks[0]
    promotions: list[dict[str, Any]] = []

    old_level = int(old_rank["rank_level"]) if old_rank else 0
    target_level = int(target_rank["rank_level"])

    if target_level > old_level:
        crossed = [
            r for r in active_ranks
            if old_level < int(r["rank_level"]) <= target_level
        ]
        prev_id = old_rank["id"] if old_rank else None
        for r in crossed:
            cur.execute(
                """
                INSERT INTO public.user_rank_history
                    (user_id, from_rank_id, to_rank_id, rank_code, rank_name,
                     rank_level, min_xp_snapshot, user_xp_at_event,
                     event_type, xp_transaction_id, reason)
                VALUES
                    (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s,
                     'PROMOTION', %s::uuid, 'XP threshold reached')
                RETURNING id::text AS id, rank_code, rank_name, rank_level, event_type, created_at
                """,
                (
                    canonical_user_id, prev_id, r["id"], r["rank_code"],
                    r["rank_name"], r["rank_level"], r["min_xp"], new_xp, xp_tx_id,
                ),
            )
            promotions.append(dict(cur.fetchone()))
            prev_id = r["id"]
        cur.execute(
            "UPDATE public.user_xp_accounts SET current_rank_id = %s::uuid, updated_at = NOW() WHERE user_id = %s::uuid",
            (target_rank["id"], canonical_user_id),
        )
        return target_rank, promotions

    if allow_downgrade and old_rank is not None and new_xp < int(old_rank["min_xp"]) and target_level < old_level:
        cur.execute(
            """
            INSERT INTO public.user_rank_history
                (user_id, from_rank_id, to_rank_id, rank_code, rank_name,
                 rank_level, min_xp_snapshot, user_xp_at_event,
                 event_type, xp_transaction_id, reason)
            VALUES
                (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s,
                 'CORRECTION_DOWNGRADE', %s::uuid, %s)
            RETURNING id::text AS id, rank_code, rank_name, rank_level, event_type, created_at
            """,
            (
                canonical_user_id, old_rank["id"], target_rank["id"],
                target_rank["rank_code"], target_rank["rank_name"],
                target_rank["rank_level"], target_rank["min_xp"], new_xp,
                xp_tx_id, downgrade_reason or "Audited XP reversal",
            ),
        )
        promotions.append(dict(cur.fetchone()))
        cur.execute(
            "UPDATE public.user_xp_accounts SET current_rank_id = %s::uuid, updated_at = NOW() WHERE user_id = %s::uuid",
            (target_rank["id"], canonical_user_id),
        )
        return target_rank, promotions

    return old_rank, promotions


def initialize_xp_account(user_id: str) -> dict[str, Any]:
    return get_xp_summary(user_id)


def get_xp_summary(user_id: str) -> dict[str, Any]:
    canonical_id = resolve_canonical_user_id(user_id)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                account = _ensure_and_lock_xp_account(cur, canonical_id)
                active_ranks = _load_active_ranks(cur)
                stored_rank = _load_rank_by_id(cur, account["current_rank_id"])
                prog = _compute_progression(int(account["total_xp"]), active_ranks, stored_rank)
                return {
                    "user_id": canonical_id,
                    "total_xp": int(account["total_xp"]),
                    "lifetime_xp": int(account["lifetime_xp"]),
                    **prog,
                }
    finally:
        conn.close()


def credit_xp(
    *,
    user_id: str,
    xp_amount: int,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically credit integer XP and evaluate automatic rank promotions."""
    if type(xp_amount) is not int or xp_amount <= 0:
        raise ValueError("xp_amount must be a positive integer")
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not source_type or not source_type.strip():
        raise ValueError("source_type is required")

    canonical_id = resolve_canonical_user_id(user_id)

    def _run(c):
        account = _ensure_and_lock_xp_account(c, canonical_id)
        existing = _find_idempotent_xp_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            active_ranks = _load_active_ranks(c)
            stored_rank = _load_rank_by_id(c, account["current_rank_id"])
            prog = _compute_progression(int(account["total_xp"]), active_ranks, stored_rank)
            return {
                "duplicate": True,
                "transaction": _format_xp_tx(existing),
                "promotions": [],
                "summary": {
                    "user_id": canonical_id,
                    "total_xp": int(account["total_xp"]),
                    "lifetime_xp": int(account["lifetime_xp"]),
                    **prog,
                },
            }

        xp_before = int(account["total_xp"])
        xp_after = xp_before + xp_amount
        new_lifetime = int(account["lifetime_xp"]) + xp_amount
        c.execute(
            """
            INSERT INTO public.xp_transactions
                (user_id, transaction_type, amount, xp_before, xp_after,
                 source_type, source_reference, idempotency_key, description, metadata)
            VALUES
                (%s::uuid, 'EARN', %s, %s, %s, %s, %s, %s, %s, %s)
            RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                      amount, xp_before, xp_after,
                      related_transaction_id::text AS related_transaction_id,
                      source_type, source_reference, idempotency_key,
                      description, metadata, created_at
            """,
            (
                canonical_id, xp_amount, xp_before, xp_after,
                source_type, source_reference, idempotency_key,
                description, Json(dict(metadata or {})),
            ),
        )
        tx = dict(c.fetchone())
        c.execute(
            """
            UPDATE public.user_xp_accounts
               SET total_xp = %s, lifetime_xp = %s, updated_at = NOW()
             WHERE user_id = %s::uuid
            """,
            (xp_after, new_lifetime, canonical_id),
        )
        old_rank = _load_rank_by_id(c, account["current_rank_id"])
        new_rank, promotions = _apply_rank_transitions(
            c,
            canonical_user_id=canonical_id,
            old_rank=old_rank,
            new_xp=xp_after,
            xp_tx_id=tx["id"],
            allow_downgrade=False,
        )
        active_ranks = _load_active_ranks(c)
        prog = _compute_progression(xp_after, active_ranks, new_rank)
        return {
            "duplicate": False,
            "transaction": _format_xp_tx(tx),
            "promotions": [
                {
                    "rank_code": p["rank_code"],
                    "rank_name": p["rank_name"],
                    "rank_level": int(p["rank_level"]),
                    "event_type": p["event_type"],
                }
                for p in promotions
            ],
            "summary": {
                "user_id": canonical_id,
                "total_xp": xp_after,
                "lifetime_xp": new_lifetime,
                **prog,
            },
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                res = _run(c)
    finally:
        conn.close()
    if source_type != "ACHIEVEMENT_REWARD":
        from services.achievement_engine import trigger_automatic_achievement_evaluation
        trigger_automatic_achievement_evaluation(
            canonical_id,
            event_type="XP_CHANGE",
        )
    return res


def reverse_xp(
    *,
    user_id: str,
    original_transaction_id: str,
    idempotency_key: str,
    reason: str,
    source_type: str = "XP_REVERSAL",
    cur=None,
) -> dict[str, Any]:
    """Audited XP reversal for fraudulent or invalid activity corrections."""
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not reason or not reason.strip():
        raise ValueError("reason is required")

    canonical_id = resolve_canonical_user_id(user_id)

    def _run(c):
        account = _ensure_and_lock_xp_account(c, canonical_id)
        existing = _find_idempotent_xp_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            active_ranks = _load_active_ranks(c)
            stored_rank = _load_rank_by_id(c, account["current_rank_id"])
            prog = _compute_progression(int(account["total_xp"]), active_ranks, stored_rank)
            return {
                "duplicate": True,
                "transaction": _format_xp_tx(existing),
                "rank_changes": [],
                "summary": {
                    "user_id": canonical_id,
                    "total_xp": int(account["total_xp"]),
                    "lifetime_xp": int(account["lifetime_xp"]),
                    **prog,
                },
            }

        c.execute(
            "SELECT id::text AS id, amount FROM public.xp_transactions WHERE id = %s::uuid AND user_id = %s::uuid LIMIT 1",
            (original_transaction_id, canonical_id),
        )
        orig = c.fetchone()
        if orig is None:
            raise XPTransactionNotFoundError("Original XP transaction not found")
        orig_amount = int(orig["amount"])
        if orig_amount <= 0:
            raise ValueError("Only positive XP transactions can be reversed")

        c.execute(
            """
            SELECT COALESCE(SUM(ABS(amount)), 0) AS reversed
              FROM public.xp_transactions
             WHERE user_id = %s::uuid
               AND related_transaction_id = %s::uuid
               AND transaction_type = 'REVERSAL'
            """,
            (canonical_id, original_transaction_id),
        )
        already = int(c.fetchone()["reversed"] or 0)
        to_reverse = orig_amount - already
        if to_reverse <= 0:
            raise ValueError("XP transaction is already fully reversed")

        xp_before = int(account["total_xp"])
        actual_deduct = min(xp_before, to_reverse)
        if actual_deduct <= 0:
            raise ValueError("User has 0 XP available to reverse")
        xp_after = xp_before - actual_deduct

        c.execute(
            """
            INSERT INTO public.xp_transactions
                (user_id, transaction_type, amount, xp_before, xp_after,
                 related_transaction_id, source_type, source_reference,
                 idempotency_key, description, metadata)
            VALUES
                (%s::uuid, 'REVERSAL', %s, %s, %s, %s::uuid, %s, %s, %s, %s, %s)
            RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                      amount, xp_before, xp_after,
                      related_transaction_id::text AS related_transaction_id,
                      source_type, source_reference, idempotency_key,
                      description, metadata, created_at
            """,
            (
                canonical_id, -actual_deduct, xp_before, xp_after,
                original_transaction_id, source_type, original_transaction_id,
                idempotency_key, reason, Json({"reason": reason}),
            ),
        )
        tx = dict(c.fetchone())
        c.execute(
            "UPDATE public.user_xp_accounts SET total_xp = %s, updated_at = NOW() WHERE user_id = %s::uuid",
            (xp_after, canonical_id),
        )
        old_rank = _load_rank_by_id(c, account["current_rank_id"])
        new_rank, changes = _apply_rank_transitions(
            c,
            canonical_user_id=canonical_id,
            old_rank=old_rank,
            new_xp=xp_after,
            xp_tx_id=tx["id"],
            allow_downgrade=True,
            downgrade_reason=reason,
        )
        active_ranks = _load_active_ranks(c)
        prog = _compute_progression(xp_after, active_ranks, new_rank)
        return {
            "duplicate": False,
            "transaction": _format_xp_tx(tx),
            "rank_changes": [
                {
                    "rank_code": c_item["rank_code"],
                    "rank_name": c_item["rank_name"],
                    "rank_level": int(c_item["rank_level"]),
                    "event_type": c_item["event_type"],
                }
                for c_item in changes
            ],
            "summary": {
                "user_id": canonical_id,
                "total_xp": xp_after,
                "lifetime_xp": int(account["lifetime_xp"]),
                **prog,
            },
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                res = _run(c)
    finally:
        conn.close()
    if source_type != "ACHIEVEMENT_REWARD":
        from services.achievement_engine import trigger_automatic_achievement_evaluation
        trigger_automatic_achievement_evaluation(
            canonical_id,
            event_type="XP_CHANGE",
        )
    return res


def list_xp_transactions(
    user_id: str,
    *,
    transaction_type: str | None = None,
    source_type: str | None = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    canonical_id = resolve_canonical_user_id(user_id)
    clauses = ["user_id = %s::uuid"]
    params: list[Any] = [canonical_id]
    if transaction_type:
        clauses.append("transaction_type = %s")
        params.append(transaction_type)
    if source_type:
        clauses.append("source_type = %s")
        params.append(source_type)
    where_sql = " AND ".join(clauses)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*) AS cnt FROM public.xp_transactions WHERE {where_sql}", tuple(params))
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                f"""
                SELECT id::text AS id, user_id::text AS user_id, transaction_type,
                       amount, xp_before, xp_after,
                       related_transaction_id::text AS related_transaction_id,
                       source_type, source_reference, idempotency_key,
                       description, metadata, created_at
                  FROM public.xp_transactions
                 WHERE {where_sql}
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                tuple([*params, limit, offset]),
            )
            return {"total": total, "limit": limit, "offset": offset, "items": [_format_xp_tx(dict(r)) for r in cur.fetchall()]}
    finally:
        conn.close()


def get_user_rank_history(user_id: str, *, limit: int = 50, offset: int = 0) -> dict[str, Any]:
    canonical_id = resolve_canonical_user_id(user_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT COUNT(*) AS cnt FROM public.user_rank_history WHERE user_id = %s::uuid", (canonical_id,))
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                """
                SELECT id::text AS id, from_rank_id::text AS from_rank_id,
                       to_rank_id::text AS to_rank_id, rank_code, rank_name,
                       rank_level, min_xp_snapshot, user_xp_at_event,
                       event_type, xp_transaction_id::text AS xp_transaction_id,
                       reason, created_at
                  FROM public.user_rank_history
                 WHERE user_id = %s::uuid
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                (canonical_id, limit, offset),
            )
            items = [
                {
                    **dict(r),
                    "rank_level": int(r["rank_level"]),
                    "min_xp_snapshot": int(r["min_xp_snapshot"]),
                    "user_xp_at_event": int(r["user_xp_at_event"]),
                    "created_at": r["created_at"].isoformat() if r["created_at"] else None,
                }
                for r in cur.fetchall()
            ]
            return {"total": total, "limit": limit, "offset": offset, "items": items}
    finally:
        conn.close()


def list_rank_definitions(*, include_inactive: bool = False) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            where = "" if include_inactive else "WHERE is_active = TRUE"
            cur.execute(
                f"""
                SELECT id::text AS id, rank_code, rank_name, rank_level,
                       display_order, min_xp, description, icon_key,
                       badge_key, image_url, is_active
                  FROM public.rank_definitions
                  {where}
                 ORDER BY rank_level ASC, display_order ASC
                """
            )
            return [_format_rank(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def _validate_active_rank_ordering(cur) -> None:
    active = _load_active_ranks(cur)
    by_level = sorted(active, key=lambda r: int(r["rank_level"]))
    for idx in range(1, len(by_level)):
        prev_r = by_level[idx - 1]
        cur_r = by_level[idx]
        if int(cur_r["min_xp"]) <= int(prev_r["min_xp"]):
            raise RankValidationError(
                f"Active rank {cur_r['rank_code']} (level {cur_r['rank_level']}, min_xp={cur_r['min_xp']}) "
                f"must have strictly higher min_xp than {prev_r['rank_code']} (min_xp={prev_r['min_xp']})"
            )


def create_rank_definition(data: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.rank_definitions
                        (rank_code, rank_name, rank_level, display_order, min_xp,
                         description, icon_key, badge_key, image_url, is_active)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                    RETURNING id::text AS id, rank_code, rank_name, rank_level,
                              display_order, min_xp, description, icon_key,
                              badge_key, image_url, is_active
                    """,
                    (
                        data["rank_code"], data["rank_name"], data["rank_level"],
                        data["display_order"], data["min_xp"], data.get("description"),
                        data.get("icon_key"), data.get("badge_key"), data.get("image_url"),
                        data.get("is_active", True),
                    ),
                )
                row = dict(cur.fetchone())
                _validate_active_rank_ordering(cur)
                return _format_rank(row)  # type: ignore[return-value]
    finally:
        conn.close()


def update_rank_definition(rank_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
    if not updates:
        return None
    allowed = {"rank_name", "rank_level", "display_order", "min_xp", "description", "icon_key", "badge_key", "image_url", "is_active"}
    fields = {k: v for k, v in updates.items() if k in allowed}
    if not fields:
        return None

    set_sql = ", ".join(f"{k} = %s" for k in fields) + ", updated_at = NOW()"
    params = [*fields.values(), rank_id]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    f"""
                    UPDATE public.rank_definitions
                       SET {set_sql}
                     WHERE id = %s::uuid
                    RETURNING id::text AS id, rank_code, rank_name, rank_level,
                              display_order, min_xp, description, icon_key,
                              badge_key, image_url, is_active
                    """,
                    tuple(params),
                )
                row = cur.fetchone()
                if row is None:
                    return None
                _validate_active_rank_ordering(cur)
                return _format_rank(dict(row))
    finally:
        conn.close()
