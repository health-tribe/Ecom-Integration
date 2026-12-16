"""Universal Currency and Transactional Wallet Engine.

Canonical balances are stored as non-negative integer Silver units in
`public.user_coin_wallets` with append-only ledger entries in
`public.coin_transactions`.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Any

from psycopg2.extras import Json, RealDictCursor

from canonical_identity import resolve_canonical_user_id
from repositories.profiles import _get_connection

DEFAULT_SILVER_PER_GOLD = 100
# Fixed policy for cutover. Live conversions keep using the effective version.
SILVER_PER_GOLD = 1000
DEFAULT_PAISE_PER_GOLD = 100


def _dec_str(val: Decimal) -> str:
    q = val.quantize(Decimal("0.000001"), rounding=ROUND_HALF_UP).normalize()
    s = format(q, "f")
    return s[:-2] if s.endswith(".0") else s


def _monetary_valuation_fields(silver_per_gold: int, paise_per_gold: int) -> dict[str, Any]:
    """Derive exact Decimal/integer monetary valuation fields without float arithmetic."""
    spg = Decimal(int(silver_per_gold))
    ppg = Decimal(int(paise_per_gold))
    inr_per_gold = format((ppg / Decimal(100)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP), "f")
    paise_per_silver = _dec_str(ppg / spg)
    inr_per_silver = _dec_str(ppg / (Decimal(100) * spg))
    return {
        "paise_per_gold": int(paise_per_gold),
        "inr_per_gold": inr_per_gold,
        "paise_per_silver": paise_per_silver,
        "inr_per_silver": inr_per_silver,
    }


def current_utc_now() -> datetime:
    """Return current UTC timestamp (patchable in tests for deterministic time control)."""
    return datetime.now(timezone.utc)


class CurrencyConfigurationError(RuntimeError):
    """Raised when currency configuration is missing or inconsistent."""


class InsufficientWalletBalanceError(ValueError):
    """Raised when a debit or negative adjustment exceeds available balance."""


class TransactionNotFoundError(ValueError):
    """Raised when a referenced transaction does not exist for the user."""


def get_active_currency_config(*, cur=None, at_time: datetime | None = None) -> dict[str, Any]:
    """Return the effective database-backed currency configuration at `at_time` (default now UTC)."""
    ref_time = at_time or current_utc_now()
    if ref_time.tzinfo is None:
        ref_time = ref_time.replace(tzinfo=timezone.utc)
    else:
        ref_time = ref_time.astimezone(timezone.utc)

    own_conn = None
    if cur is None:
        own_conn = _get_connection()
        cur = own_conn.cursor(cursor_factory=RealDictCursor)
    try:
        cur.execute(
            """
            SELECT id::text AS id, version_number, silver_per_gold,
                   paise_per_gold, effective_from, effective_until,
                   is_active, status, reason, created_at
              FROM public.currency_configurations
             WHERE status IN ('EFFECTIVE', 'SCHEDULED')
               AND effective_from <= %s
               AND (effective_until IS NULL OR effective_until > %s)
             ORDER BY effective_from DESC, version_number DESC
             LIMIT 1
            """,
            (ref_time, ref_time),
        )
        row = cur.fetchone()
        if row is None:
            cur.execute("SELECT COUNT(*)::int AS cnt FROM public.currency_configurations")
            cnt_row = cur.fetchone()
            cnt = int((cnt_row["cnt"] if isinstance(cnt_row, dict) else cnt_row[0]) if cnt_row else 0)
            if cnt > 0:
                raise CurrencyConfigurationError(
                    f"No effective currency configuration found for {ref_time.isoformat()}"
                )
            return {
                "id": None,
                "version_number": 1,
                "silver_per_gold": DEFAULT_SILVER_PER_GOLD,
                "effective_from": None,
                "effective_until": None,
                "is_active": True,
                "status": "EFFECTIVE",
                "reason": "Default fallback (100 Silver = 1 Gold, 1 Gold = INR 1)",
                "created_at": None,
                **_monetary_valuation_fields(DEFAULT_SILVER_PER_GOLD, DEFAULT_PAISE_PER_GOLD),
            }
        if isinstance(row, dict):
            data = dict(row)
        else:
            cols = (
                "id", "version_number", "silver_per_gold", "paise_per_gold",
                "effective_from", "effective_until", "is_active", "status",
                "reason", "created_at",
            )
            data = dict(zip(cols, row))
        data["silver_per_gold"] = int(data["silver_per_gold"])
        data["paise_per_gold"] = int(data.get("paise_per_gold") or DEFAULT_PAISE_PER_GOLD)
        data["version_number"] = int(data["version_number"])
        data["is_effective_now"] = True
        data.update(_monetary_valuation_fields(data["silver_per_gold"], data["paise_per_gold"]))
        return data
    finally:
        if own_conn is not None:
            own_conn.close()


def get_silver_per_gold(*, cur=None, silver_per_gold: int | None = None) -> int:
    if silver_per_gold is not None:
        if type(silver_per_gold) is not int or silver_per_gold < 1:
            raise ValueError("silver_per_gold must be a positive integer")
        return silver_per_gold
    return int(get_active_currency_config(cur=cur)["silver_per_gold"])


def normalize_to_silver(
    *,
    gold: int = 0,
    silver: int = 0,
    require_positive: bool = True,
    silver_per_gold: int | None = None,
    cur=None,
) -> int:
    """Convert Gold + Silver integer denominations into canonical Silver units."""
    if type(gold) is not int or type(silver) is not int:
        raise TypeError("gold and silver must be integers")
    if gold < 0 or silver < 0:
        raise ValueError("gold and silver must be non-negative")
    ratio = get_silver_per_gold(cur=cur, silver_per_gold=silver_per_gold)
    total = (gold * ratio) + silver
    if require_positive and total <= 0:
        raise ValueError("Total Silver amount must be positive")
    return total


def split_silver_balance(
    total_silver: int,
    *,
    silver_per_gold: int | None = None,
    cur=None,
) -> dict[str, int]:
    """Derive Gold and remaining Silver display denominations from canonical Silver."""
    if type(total_silver) is not int or total_silver < 0:
        raise ValueError("total_silver must be a non-negative integer")
    ratio = get_silver_per_gold(cur=cur, silver_per_gold=silver_per_gold)
    return {
        "total_silver": total_silver,
        "gold": total_silver // ratio,
        "silver": total_silver % ratio,
    }


def _format_wallet(
    row: dict[str, Any],
    *,
    silver_per_gold: int | None = None,
    paise_per_gold: int | None = None,
    cur=None,
) -> dict[str, Any]:
    bal = int(row["balance"])
    if silver_per_gold is None or paise_per_gold is None:
        cfg = get_active_currency_config(cur=cur)
        ratio = int(silver_per_gold if silver_per_gold is not None else cfg["silver_per_gold"])
        ppg = int(paise_per_gold if paise_per_gold is not None else cfg["paise_per_gold"])
    else:
        ratio = int(silver_per_gold)
        ppg = int(paise_per_gold)
    denom = split_silver_balance(bal, silver_per_gold=ratio)
    out_rec = int(row.get("outstanding_recovery_balance") or 0)
    val_fields = _monetary_valuation_fields(ratio, ppg)
    wallet_value_paise = (bal * ppg) // ratio
    wallet_value_inr = _dec_str((Decimal(bal) * Decimal(ppg)) / (Decimal(100) * Decimal(ratio)))

    storage_ver = row.get("wallet_storage_version") or "LEGACY_COMBINED"
    migrated_at = row["wallet_migrated_at"].isoformat() if row.get("wallet_migrated_at") else None
    is_split = (
        storage_ver == "DENOMINATION_SPLIT"
        and row.get("gold_balance") is not None
        and row.get("silver_balance") is not None
    )
    if is_split:
        gb = int(row["gold_balance"])
        sb = int(row["silver_balance"])
        gold_val_inr = _dec_str((Decimal(gb) * Decimal(ppg)) / Decimal(100))
        silver_val_inr = _dec_str((Decimal(sb) * Decimal(ppg)) / (Decimal(100) * Decimal(ratio)))
        total_val_inr = _dec_str(
            (Decimal(gb) * Decimal(ppg) + (Decimal(sb) * Decimal(ppg)) / Decimal(ratio)) / Decimal(100)
        )
    else:
        gb = None
        sb = None
        gold_val_inr = None
        silver_val_inr = None
        total_val_inr = wallet_value_inr

    return {
        "user_id": str(row["user_id"]),
        "balance_silver": bal,
        "gold": denom["gold"],
        "silver": denom["silver"],
        "lifetime_earned_silver": int(row["lifetime_earned"]),
        "lifetime_earned_value_inr": _dec_str(
            Decimal(int(row["lifetime_earned"])) * Decimal(ppg)
            / (Decimal(100) * Decimal(ratio))
        ),
        "lifetime_spent_silver": int(row["lifetime_spent"]),
        "lifetime_reversed_silver": int(row["lifetime_reversed"]),
        "outstanding_recovery_silver": out_rec,
        "silver_per_gold": ratio,
        **val_fields,
        "wallet_value_paise": wallet_value_paise,
        "wallet_value_inr": wallet_value_inr,
        "wallet_storage_version": storage_ver,
        "wallet_migrated_at": migrated_at,
        "denomination_balances_initialized": is_split,
        "gold_balance": gb,
        "silver_balance": sb,
        "gold_value_inr": gold_val_inr,
        "silver_value_inr": silver_val_inr,
        "total_wallet_value_inr": total_val_inr,
        "updated_at": row["updated_at"].isoformat() if row.get("updated_at") else None,
    }


_TX_SELECT_COLS = """
    id::text AS id, user_id::text AS user_id, transaction_type,
    amount, balance_before, balance_after,
    reward_claim_id::text AS reward_claim_id,
    related_transaction_id::text AS related_transaction_id,
    source_type, source_reference, idempotency_key,
    description, metadata, silver_per_gold_snapshot,
    coin_denomination, denomination_amount,
    denomination_balance_before, denomination_balance_after,
    currency_config_version, paise_per_gold_snapshot,
    created_at
"""


def _format_tx(row: dict[str, Any]) -> dict[str, Any]:
    amt = int(row["amount"])
    ratio = int(row.get("silver_per_gold_snapshot") or get_silver_per_gold())
    abs_denom = split_silver_balance(abs(amt), silver_per_gold=ratio)
    return {
        "id": str(row["id"]),
        "user_id": str(row["user_id"]),
        "transaction_type": row["transaction_type"],
        "amount_silver": amt,
        "gold": abs_denom["gold"],
        "silver": abs_denom["silver"],
        "silver_per_gold": ratio,
        "balance_before_silver": int(row["balance_before"]) if row.get("balance_before") is not None else None,
        "balance_after_silver": int(row["balance_after"]) if row.get("balance_after") is not None else None,
        "coin_denomination": row.get("coin_denomination"),
        "denomination_amount": int(row["denomination_amount"]) if row.get("denomination_amount") is not None else None,
        "denomination_balance_before": (
            int(row["denomination_balance_before"]) if row.get("denomination_balance_before") is not None else None
        ),
        "denomination_balance_after": (
            int(row["denomination_balance_after"]) if row.get("denomination_balance_after") is not None else None
        ),
        "currency_config_version": (
            int(row["currency_config_version"]) if row.get("currency_config_version") is not None else None
        ),
        "paise_per_gold_snapshot": (
            int(row["paise_per_gold_snapshot"]) if row.get("paise_per_gold_snapshot") is not None else None
        ),
        "reward_claim_id": str(row["reward_claim_id"]) if row.get("reward_claim_id") else None,
        "related_transaction_id": str(row["related_transaction_id"]) if row.get("related_transaction_id") else None,
        "source_type": row["source_type"],
        "source_reference": row["source_reference"],
        "idempotency_key": row["idempotency_key"],
        "description": row["description"],
        "metadata": row["metadata"] or {},
        "created_at": row["created_at"].isoformat() if row.get("created_at") else None,
    }


def _ensure_and_lock_wallet(cur, canonical_user_id: str) -> dict[str, Any]:
    cur.execute(
        """
        INSERT INTO public.user_coin_wallets (user_id)
        VALUES (%s::uuid)
        ON CONFLICT (user_id) DO NOTHING
        """,
        (canonical_user_id,),
    )
    cur.execute(
        """
        SELECT user_id::text AS user_id, balance, lifetime_earned,
               lifetime_spent, lifetime_reversed,
               outstanding_recovery_balance,
               wallet_storage_version, wallet_migrated_at,
               gold_balance, silver_balance, updated_at
          FROM public.user_coin_wallets
         WHERE user_id = %s::uuid
         FOR UPDATE
        """,
        (canonical_user_id,),
    )
    return dict(cur.fetchone())


def _find_idempotent_tx(cur, canonical_user_id: str, idempotency_key: str) -> dict[str, Any] | None:
    cur.execute(
        f"""
        SELECT {_TX_SELECT_COLS}
          FROM public.coin_transactions
         WHERE user_id = %s::uuid
           AND idempotency_key = %s
         LIMIT 1
        """,
        (canonical_user_id, idempotency_key),
    )
    row = cur.fetchone()
    return dict(row) if row else None


def initialize_wallet(user_id: str) -> dict[str, Any]:
    """Ensure a wallet exists for the canonical user and return its balance."""
    canonical_id = resolve_canonical_user_id(user_id)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                wallet = _ensure_and_lock_wallet(cur, canonical_id)
                return _format_wallet(wallet)
    finally:
        conn.close()


def get_wallet_balance(user_id: str) -> dict[str, Any]:
    """Retrieve canonical wallet balance and Gold/Silver breakdown."""
    return initialize_wallet(user_id)


def credit_wallet(
    *,
    user_id: str,
    silver_amount: int = 0,
    gold_amount: int = 0,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    reward_claim_id: str | None = None,
    metadata: dict[str, Any] | None = None,
    auto_recover_outstanding: bool = True,
    prefer_split_silver: bool = False,
    cur=None,
) -> dict[str, Any]:
    """Atomically credit Silver/Gold to user's wallet with idempotency and recovery offset."""
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not source_type or not source_type.strip():
        raise ValueError("source_type is required")

    if prefer_split_silver and gold_amount:
        raise ValueError("Split Silver credit cannot include Gold")
    amount = normalize_to_silver(gold=gold_amount, silver=silver_amount, require_positive=True)
    canonical_id = resolve_canonical_user_id(user_id)
    meta = dict(metadata or {})

    def _run(c):
        wallet = _ensure_and_lock_wallet(c, canonical_id)
        existing = _find_idempotent_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            return {
                "duplicate": True,
                "transaction": _format_tx(existing),
                "recovery_transaction": None,
                "wallet": _format_wallet(wallet),
            }

        if prefer_split_silver and wallet["wallet_storage_version"] == "DENOMINATION_SPLIT":
            cfg = get_active_currency_config(cur=c)
            earn_tx, wallet = _apply_denomination_leg(
                c, wallet, canonical_user_id=canonical_id, denomination="SILVER",
                signed_amount=amount, transaction_type="EARN", source_type=source_type,
                idempotency_key=idempotency_key, source_reference=source_reference,
                description=description, reward_claim_id=reward_claim_id,
                related_transaction_id=None, metadata=meta, cfg=cfg,
            )
            recovery_tx = None
            if auto_recover_outstanding and wallet["outstanding_silver_recovery"]:
                offset = min(amount, wallet["outstanding_silver_recovery"])
                recovery_tx, wallet = _apply_denomination_leg(
                    c, wallet, canonical_user_id=canonical_id, denomination="SILVER",
                    signed_amount=-offset, transaction_type="REVERSAL_RECOVERY",
                    source_type="WALLET_RECOVERY", idempotency_key=f"{idempotency_key}:recovery",
                    source_reference=source_reference, description="Outstanding Silver recovery",
                    reward_claim_id=None, related_transaction_id=str(earn_tx["id"]),
                    metadata={}, cfg=cfg,
                )
            return {
                "duplicate": False,
                "transaction": _format_tx(earn_tx),
                "recovery_transaction": _format_tx(recovery_tx) if recovery_tx else None,
                "wallet": _format_wallet(wallet, cur=c),
            }

        ratio_snap = get_silver_per_gold(cur=c)
        bal_before = int(wallet["balance"])
        bal_after_earn = bal_before + amount
        c.execute(
            """
            INSERT INTO public.coin_transactions
                (user_id, transaction_type, amount, balance_before, balance_after,
                 reward_claim_id, source_type, source_reference,
                 idempotency_key, description, metadata, silver_per_gold_snapshot)
            VALUES
                (%s::uuid, 'EARN', %s, %s, %s,
                 %s::uuid, %s, %s, %s, %s, %s, %s)
            RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                      amount, balance_before, balance_after,
                      reward_claim_id::text AS reward_claim_id,
                      related_transaction_id::text AS related_transaction_id,
                      source_type, source_reference, idempotency_key,
                      description, metadata, silver_per_gold_snapshot, created_at
            """,
            (
                canonical_id, amount, bal_before, bal_after_earn,
                reward_claim_id, source_type, source_reference,
                idempotency_key, description, Json(meta), ratio_snap,
            ),
        )
        earn_tx = dict(c.fetchone())

        outstanding = int(wallet.get("outstanding_recovery_balance") or 0)
        recovery_offset = min(amount, outstanding) if (auto_recover_outstanding and outstanding > 0) else 0
        recovery_tx = None
        final_balance = bal_after_earn

        if recovery_offset > 0:
            final_balance = bal_after_earn - recovery_offset
            c.execute(
                """
                INSERT INTO public.coin_transactions
                    (user_id, transaction_type, amount, balance_before, balance_after,
                     related_transaction_id, source_type, source_reference,
                     idempotency_key, description, metadata, silver_per_gold_snapshot)
                VALUES
                    (%s::uuid, 'REVERSAL_RECOVERY', %s, %s, %s,
                     %s::uuid, 'WALLET_RECOVERY', %s, %s, %s, %s, %s)
                RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                          amount, balance_before, balance_after,
                          reward_claim_id::text AS reward_claim_id,
                          related_transaction_id::text AS related_transaction_id,
                          source_type, source_reference, idempotency_key,
                          description, metadata, silver_per_gold_snapshot, created_at
                """,
                (
                    canonical_id, -recovery_offset, bal_after_earn, final_balance,
                    earn_tx["id"], source_reference, f"{idempotency_key}:recovery",
                    "Automatic offset against outstanding reversal recovery",
                    Json({"recovered_silver": recovery_offset}), ratio_snap,
                ),
            )
            recovery_tx = dict(c.fetchone())

        c.execute(
            """
            UPDATE public.user_coin_wallets
               SET balance = %s,
                   lifetime_earned = lifetime_earned + %s,
                   lifetime_reversed = lifetime_reversed + %s,
                   outstanding_recovery_balance = outstanding_recovery_balance - %s,
                   updated_at = NOW()
             WHERE user_id = %s::uuid
            RETURNING user_id::text AS user_id, balance, lifetime_earned,
                      lifetime_spent, lifetime_reversed,
                      outstanding_recovery_balance, updated_at
            """,
            (final_balance, amount, recovery_offset, recovery_offset, canonical_id),
        )
        updated_wallet = dict(c.fetchone())

        return {
            "duplicate": False,
            "transaction": _format_tx(earn_tx),
            "recovery_transaction": _format_tx(recovery_tx) if recovery_tx else None,
            "wallet": _format_wallet(updated_wallet),
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()


def debit_wallet(
    *,
    user_id: str,
    silver_amount: int = 0,
    gold_amount: int = 0,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically debit Silver/Gold from user's wallet with non-negative balance check."""
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not source_type or not source_type.strip():
        raise ValueError("source_type is required")

    amount = normalize_to_silver(gold=gold_amount, silver=silver_amount, require_positive=True)
    canonical_id = resolve_canonical_user_id(user_id)
    meta = dict(metadata or {})

    def _run(c):
        wallet = _ensure_and_lock_wallet(c, canonical_id)
        existing = _find_idempotent_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            return {
                "duplicate": True,
                "transaction": _format_tx(existing),
                "wallet": _format_wallet(wallet),
            }

        bal_before = int(wallet["balance"])
        if bal_before < amount:
            raise InsufficientWalletBalanceError(
                f"Insufficient balance: have {bal_before} Silver, need {amount} Silver"
            )
        bal_after = bal_before - amount

        ratio_snap = get_silver_per_gold(cur=c)
        c.execute(
            """
            INSERT INTO public.coin_transactions
                (user_id, transaction_type, amount, balance_before, balance_after,
                 source_type, source_reference, idempotency_key, description, metadata,
                 silver_per_gold_snapshot)
            VALUES
                (%s::uuid, 'SPEND', %s, %s, %s,
                 %s, %s, %s, %s, %s, %s)
            RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                      amount, balance_before, balance_after,
                      reward_claim_id::text AS reward_claim_id,
                      related_transaction_id::text AS related_transaction_id,
                      source_type, source_reference, idempotency_key,
                      description, metadata, silver_per_gold_snapshot, created_at
            """,
            (
                canonical_id, -amount, bal_before, bal_after,
                source_type, source_reference, idempotency_key, description, Json(meta),
                ratio_snap,
            ),
        )
        tx = dict(c.fetchone())
        c.execute(
            """
            UPDATE public.user_coin_wallets
               SET balance = %s,
                   lifetime_spent = lifetime_spent + %s,
                   updated_at = NOW()
             WHERE user_id = %s::uuid
            RETURNING user_id::text AS user_id, balance, lifetime_earned,
                      lifetime_spent, lifetime_reversed,
                      outstanding_recovery_balance, updated_at
            """,
            (bal_after, amount, canonical_id),
        )
        updated_wallet = dict(c.fetchone())
        return {
            "duplicate": False,
            "transaction": _format_tx(tx),
            "wallet": _format_wallet(updated_wallet),
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()


def reverse_transaction(
    *,
    user_id: str,
    original_transaction_id: str,
    idempotency_key: str,
    reason: str,
    source_type: str = "WALLET_REVERSAL",
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Reverse a positive transaction; record any unrecovered shortfall in outstanding_recovery_balance."""
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not reason or not reason.strip():
        raise ValueError("reason is required")

    canonical_id = resolve_canonical_user_id(user_id)

    def _run(c):
        wallet = _ensure_and_lock_wallet(c, canonical_id)
        existing = _find_idempotent_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            return {
                "duplicate": True,
                "status": "PARTIAL_RECOVERY" if existing.get("coin_denomination") == "SILVER"
                and (existing.get("metadata") or {}).get("unrecovered_silver") else "REVERSED",
                "recovered_silver": abs(int(existing["amount"])),
                "outstanding_added_silver": (
                    (existing.get("metadata") or {}).get("unrecovered_silver", 0)
                    if existing.get("coin_denomination") == "SILVER" else 0
                ),
                "transaction": _format_tx(existing),
                "wallet": _format_wallet(wallet),
            }

        c.execute(
            """
            SELECT id::text AS id, transaction_type, amount, silver_per_gold_snapshot,
                   coin_denomination
              FROM public.coin_transactions
             WHERE id = %s::uuid
               AND user_id = %s::uuid
             LIMIT 1
            """,
            (original_transaction_id, canonical_id),
        )
        orig = c.fetchone()
        if orig is None:
            raise TransactionNotFoundError("Original transaction not found")
        orig_amount = int(orig["amount"])
        if orig_amount <= 0:
            raise ValueError("Only positive credit transactions can be reversed")

        c.execute(
            """
            SELECT COALESCE(SUM(ABS(amount)), 0) AS already_reversed
              FROM public.coin_transactions
             WHERE user_id = %s::uuid
               AND related_transaction_id = %s::uuid
               AND transaction_type = 'REVERSAL'
            """,
            (canonical_id, original_transaction_id),
        )
        already_reversed = int(c.fetchone()["already_reversed"] or 0)
        remaining_to_reverse = orig_amount - already_reversed
        if remaining_to_reverse <= 0:
            raise ValueError("Transaction is already fully reversed")

        if orig["coin_denomination"] == "SILVER":
            return _reverse_split_silver(
                c, wallet, canonical_id=canonical_id, amount=remaining_to_reverse,
                original_transaction_id=original_transaction_id, idempotency_key=idempotency_key,
                reason=reason, source_type=source_type, metadata=metadata,
            )

        bal_before = int(wallet["balance"])
        recovered_now = min(bal_before, remaining_to_reverse)
        unrecovered = remaining_to_reverse - recovered_now
        bal_after = bal_before - recovered_now

        rev_tx = None
        if recovered_now > 0:
            ratio_snap = int(orig.get("silver_per_gold_snapshot") or get_silver_per_gold(cur=c))
            meta = {
                **dict(metadata or {}),
                "reason": reason,
                "unrecovered_silver": unrecovered,
            }
            c.execute(
                """
                INSERT INTO public.coin_transactions
                    (user_id, transaction_type, amount, balance_before, balance_after,
                     related_transaction_id, source_type, source_reference,
                     idempotency_key, description, metadata, silver_per_gold_snapshot)
                VALUES
                    (%s::uuid, 'REVERSAL', %s, %s, %s,
                     %s::uuid, %s, %s, %s, %s, %s, %s)
                RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                          amount, balance_before, balance_after,
                          reward_claim_id::text AS reward_claim_id,
                          related_transaction_id::text AS related_transaction_id,
                          source_type, source_reference, idempotency_key,
                          description, metadata, silver_per_gold_snapshot, created_at
                """,
                (
                    canonical_id, -recovered_now, bal_before, bal_after,
                    original_transaction_id, source_type, original_transaction_id,
                    idempotency_key, reason, Json(meta), ratio_snap,
                ),
            )
            rev_tx = dict(c.fetchone())

        c.execute(
            """
            UPDATE public.user_coin_wallets
               SET balance = %s,
                   lifetime_reversed = lifetime_reversed + %s,
                   outstanding_recovery_balance = outstanding_recovery_balance + %s,
                   updated_at = NOW()
             WHERE user_id = %s::uuid
            RETURNING user_id::text AS user_id, balance, lifetime_earned,
                      lifetime_spent, lifetime_reversed,
                      outstanding_recovery_balance, updated_at
            """,
            (bal_after, recovered_now, unrecovered, canonical_id),
        )
        updated_wallet = dict(c.fetchone())
        status = (
            "REVERSED"
            if unrecovered == 0
            else ("PARTIAL_RECOVERY" if recovered_now > 0 else "PENDING_RECOVERY")
        )
        return {
            "duplicate": False,
            "status": status,
            "recovered_silver": recovered_now,
            "outstanding_added_silver": unrecovered,
            "transaction": _format_tx(rev_tx) if rev_tx else None,
            "wallet": _format_wallet(updated_wallet),
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()


def adjust_wallet(
    *,
    user_id: str,
    delta_silver: int,
    idempotency_key: str,
    reason: str,
    admin_user_id: str,
    source_reference: str | None = None,
    metadata: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Authorized admin/system wallet adjustment (positive or negative, non-zero)."""
    if type(delta_silver) is not int or delta_silver == 0:
        raise ValueError("delta_silver must be a non-zero integer")
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not reason or not reason.strip():
        raise ValueError("reason is required")

    canonical_id = resolve_canonical_user_id(user_id)
    meta = {**dict(metadata or {}), "admin_user_id": str(admin_user_id), "reason": reason}

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                wallet = _ensure_and_lock_wallet(cur, canonical_id)
                existing = _find_idempotent_tx(cur, canonical_id, idempotency_key)
                if existing is not None:
                    return {
                        "duplicate": True,
                        "transaction": _format_tx(existing),
                        "wallet": _format_wallet(wallet),
                    }

                bal_before = int(wallet["balance"])
                bal_after = bal_before + delta_silver
                if bal_after < 0:
                    raise InsufficientWalletBalanceError(
                        f"Adjustment would result in negative balance ({bal_after})"
                    )

                ratio_snap = get_silver_per_gold(cur=cur)
                cur.execute(
                    """
                    INSERT INTO public.coin_transactions
                        (user_id, transaction_type, amount, balance_before, balance_after,
                         source_type, source_reference, idempotency_key, description, metadata,
                         silver_per_gold_snapshot)
                    VALUES
                        (%s::uuid, 'ADJUSTMENT', %s, %s, %s,
                         'ADMIN_ADJUSTMENT', %s, %s, %s, %s, %s)
                    RETURNING id::text AS id, user_id::text AS user_id, transaction_type,
                              amount, balance_before, balance_after,
                              reward_claim_id::text AS reward_claim_id,
                              related_transaction_id::text AS related_transaction_id,
                              source_type, source_reference, idempotency_key,
                              description, metadata, silver_per_gold_snapshot, created_at
                    """,
                    (
                        canonical_id, delta_silver, bal_before, bal_after,
                        source_reference, idempotency_key, reason, Json(meta), ratio_snap,
                    ),
                )
                tx = dict(cur.fetchone())
                earned_delta = delta_silver if delta_silver > 0 else 0
                spent_delta = abs(delta_silver) if delta_silver < 0 else 0
                cur.execute(
                    """
                    UPDATE public.user_coin_wallets
                       SET balance = %s,
                           lifetime_earned = lifetime_earned + %s,
                           lifetime_spent = lifetime_spent + %s,
                           updated_at = NOW()
                     WHERE user_id = %s::uuid
                    RETURNING user_id::text AS user_id, balance, lifetime_earned,
                              lifetime_spent, lifetime_reversed,
                              outstanding_recovery_balance, updated_at
                    """,
                    (bal_after, earned_delta, spent_delta, canonical_id),
                )
                updated_wallet = dict(cur.fetchone())
                return {
                    "duplicate": False,
                    "transaction": _format_tx(tx),
                    "wallet": _format_wallet(updated_wallet),
                }
    finally:
        conn.close()


def list_wallet_transactions(
    user_id: str,
    *,
    transaction_type: str | None = None,
    source_type: str | None = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    """Return paginated append-only transaction history for the canonical user."""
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
            cur.execute(f"SELECT COUNT(*) AS cnt FROM public.coin_transactions WHERE {where_sql}", tuple(params))
            total = int(cur.fetchone()["cnt"])
            cur.execute(
                f"""
                SELECT {_TX_SELECT_COLS}
                  FROM public.coin_transactions
                 WHERE {where_sql}
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                tuple([*params, limit, offset]),
            )
            items = [_format_tx(dict(r)) for r in cur.fetchall()]
            return {"total": total, "limit": limit, "offset": offset, "items": items}
    finally:
        conn.close()


def get_wallet_transaction(user_id: str, transaction_id: str) -> dict[str, Any] | None:
    """Fetch a single transaction owned by the canonical user."""
    canonical_id = resolve_canonical_user_id(user_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT {_TX_SELECT_COLS}
                  FROM public.coin_transactions
                 WHERE id = %s::uuid
                   AND user_id = %s::uuid
                 LIMIT 1
                """,
                (transaction_id, canonical_id),
            )
            row = cur.fetchone()
            return _format_tx(dict(row)) if row else None
    finally:
        conn.close()


def reconcile_wallet(user_id: str) -> dict[str, Any]:
    """Compare combined and denomination balances with their ledger sums."""
    canonical_id = resolve_canonical_user_id(user_id)
    conn = _get_connection()
    try:
        conn.set_session(isolation_level="REPEATABLE READ", readonly=True)
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT user_id::text AS user_id, balance, lifetime_earned,
                       lifetime_spent, lifetime_reversed,
                       outstanding_recovery_balance,
                       wallet_storage_version, wallet_migrated_at,
                       gold_balance, silver_balance, updated_at
                  FROM public.user_coin_wallets
                 WHERE user_id = %s::uuid
                 LIMIT 1
                """,
                (canonical_id,),
            )
            wallet_row = cur.fetchone()
            wallet_bal = int(wallet_row["balance"]) if wallet_row else 0
            out_rec = int(wallet_row.get("outstanding_recovery_balance") or 0) if wallet_row else 0

            cur.execute(
                """
                SELECT COALESCE(SUM(amount), 0) AS ledger_sum,
                       COUNT(*) AS tx_count
                  FROM public.coin_transactions
                 WHERE user_id = %s::uuid
                """,
                (canonical_id,),
            )
            agg = cur.fetchone()
            ledger_sum = int(agg["ledger_sum"] or 0)
            tx_count = int(agg["tx_count"] or 0)
            storage_version = (
                wallet_row["wallet_storage_version"] if wallet_row else "LEGACY_COMBINED"
            )
            denomination_reconciliation = (
                reconcile_denomination_wallet(canonical_id, cur=cur)
                if storage_version == "DENOMINATION_SPLIT"
                else None
            )

            return {
                "user_id": canonical_id,
                "wallet_exists": wallet_row is not None,
                "wallet_storage_version": storage_version,
                "wallet_balance_silver": wallet_bal,
                "ledger_sum_silver": ledger_sum,
                "discrepancy_silver": wallet_bal - ledger_sum,
                "is_balanced": wallet_bal == ledger_sum,
                "outstanding_recovery_silver": out_rec,
                "transaction_count": tx_count,
                "denomination": split_silver_balance(wallet_bal, cur=cur),
                "denomination_reconciliation": denomination_reconciliation,
            }
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Dynamic Admin Currency Configuration Management
# ---------------------------------------------------------------------------


def validate_currency_config(
    *,
    silver_per_gold: int | None = None,
    paise_per_gold: int | None = None,
    effective_from: datetime | None = None,
) -> dict[str, Any]:
    errors: list[str] = []
    warnings: list[str] = []
    current = get_active_currency_config()
    eff_spg = current["silver_per_gold"] if silver_per_gold is None else silver_per_gold
    eff_ppg = current["paise_per_gold"] if paise_per_gold is None else paise_per_gold

    if silver_per_gold is None and paise_per_gold is None:
        errors.append("At least one of silver_per_gold or paise_per_gold must be provided")
    if type(eff_spg) is not int or eff_spg < 1:
        errors.append("silver_per_gold must be a positive integer (>= 1)")
    elif eff_spg > 1_000_000:
        errors.append("silver_per_gold exceeds maximum allowed ratio (1,000,000)")

    if type(eff_ppg) is not int or eff_ppg < 1:
        errors.append("paise_per_gold must be a positive integer (>= 1)")
    elif eff_ppg > 100_000_000:
        errors.append("paise_per_gold exceeds maximum allowed value (100,000,000)")

    eff_utc: datetime | None = None
    if effective_from is not None:
        if effective_from.tzinfo is None or effective_from.utcoffset() is None:
            errors.append("effective_from must be timezone-aware")
        else:
            eff_utc = effective_from.astimezone(timezone.utc)

    if eff_utc is not None and not errors:
        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT 1 FROM public.currency_configurations
                     WHERE status IN ('EFFECTIVE', 'SCHEDULED')
                       AND effective_from = %s
                     LIMIT 1
                    """,
                    (eff_utc,),
                )
                if cur.fetchone() is not None:
                    errors.append("A currency configuration already exists at this effective_from timestamp")
        finally:
            conn.close()

    if not errors and eff_spg == current["silver_per_gold"] and eff_ppg == current["paise_per_gold"] and eff_utc is None:
        warnings.append("Proposed configuration matches the currently effective values")
    derived = _monetary_valuation_fields(eff_spg, eff_ppg) if (type(eff_spg) is int and eff_spg >= 1 and type(eff_ppg) is int and eff_ppg >= 1) else {}
    return {
        "valid": len(errors) == 0,
        "errors": errors,
        "warnings": warnings,
        "current_silver_per_gold": current["silver_per_gold"],
        "proposed_silver_per_gold": eff_spg,
        "current_paise_per_gold": current["paise_per_gold"],
        "proposed_paise_per_gold": eff_ppg,
        **({f"proposed_{k}": v for k, v in derived.items()} if derived else {}),
        "effective_from_utc": eff_utc.isoformat() if eff_utc else None,
        "xp_spendable": False,
    }


def preview_currency_config_impact(
    new_silver_per_gold: int | None = None,
    new_paise_per_gold: int | None = None,
    *,
    effective_from: datetime | None = None,
) -> dict[str, Any]:
    """Preview currency configuration impact without mutating balances."""
    val = validate_currency_config(
        silver_per_gold=new_silver_per_gold,
        paise_per_gold=new_paise_per_gold,
        effective_from=effective_from,
    )
    if not val["valid"]:
        raise ValueError("; ".join(val["errors"]))
    target_spg = int(val["proposed_silver_per_gold"])
    target_ppg = int(val["proposed_paise_per_gold"])

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            current = get_active_currency_config(cur=cur)
            cur.execute(
                """
                SELECT COUNT(*)::int AS wallet_count,
                       COALESCE(SUM(balance), 0)::bigint AS total_silver_held
                  FROM public.user_coin_wallets
                """
            )
            w_agg = dict(cur.fetchone() or {"wallet_count": 0, "total_silver_held": 0})
            total_silver = int(w_agg["total_silver_held"])

            cur.execute(
                """
                SELECT user_id::text AS user_id, balance
                  FROM public.user_coin_wallets
                 WHERE balance > 0
                 ORDER BY balance DESC
                 LIMIT 5
                """
            )
            sample_wallets = []
            for r in cur.fetchall():
                bal = int(r["balance"])
                sample_wallets.append(
                    {
                        "user_id": r["user_id"],
                        "balance_silver": bal,
                        "current_display": split_silver_balance(bal, silver_per_gold=current["silver_per_gold"]),
                        "proposed_display": split_silver_balance(bal, silver_per_gold=target_spg),
                        "current_value_paise": (bal * current["paise_per_gold"]) // current["silver_per_gold"],
                        "proposed_value_paise": (bal * target_ppg) // target_spg,
                    }
                )

            cur.execute(
                """
                SELECT COUNT(*)::int AS published_challenges
                  FROM public.challenge_config_versions
                 WHERE status = 'PUBLISHED'
                """
            )
            pub_challenges = int((cur.fetchone() or {})["published_challenges"])

            cur.execute(
                """
                SELECT COUNT(*)::int AS active_achievements
                  FROM public.achievement_definitions
                 WHERE is_active = TRUE
                """
            )
            active_achs = int((cur.fetchone() or {})["active_achievements"])

            return {
                "preview_only": True,
                "balances_mutated": False,
                "xp_affected": False,
                "current_config": current,
                "proposed_silver_per_gold": target_spg,
                "proposed_paise_per_gold": target_ppg,
                "effective_from_utc": val["effective_from_utc"],
                "proposed_valuation": _monetary_valuation_fields(target_spg, target_ppg),
                "wallet_summary": {
                    "wallet_count": int(w_agg["wallet_count"]),
                    "total_silver_held": total_silver,
                    "current_total_display": split_silver_balance(total_silver, silver_per_gold=current["silver_per_gold"]),
                    "proposed_total_display": split_silver_balance(total_silver, silver_per_gold=target_spg),
                    "current_total_value_paise": (total_silver * current["paise_per_gold"]) // current["silver_per_gold"],
                    "proposed_total_value_paise": (total_silver * target_ppg) // target_spg,
                },
                "sample_wallets": sample_wallets,
                "protected_existing_configs": {
                    "published_challenge_versions": pub_challenges,
                    "active_achievements": active_achs,
                },
            }
    finally:
        conn.close()


def update_currency_config(
    *,
    silver_per_gold: int | None = None,
    paise_per_gold: int | None = None,
    actor_user_id: str,
    reason: str,
    effective_from: datetime | None = None,
) -> dict[str, Any]:
    """Activate an immediate or schedule a future non-overlapping currency/valuation configuration."""
    if not reason or not reason.strip():
        raise ValueError("Audited reason is required")
    val = validate_currency_config(
        silver_per_gold=silver_per_gold,
        paise_per_gold=paise_per_gold,
        effective_from=effective_from,
    )
    if not val["valid"]:
        raise ValueError("; ".join(val["errors"]))

    now_utc = current_utc_now().astimezone(timezone.utc)
    eff_utc = effective_from.astimezone(timezone.utc) if effective_from is not None else now_utc
    is_scheduled = eff_utc > now_utc

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT pg_advisory_xact_lock(hashtext('ucge_currency_config'))")
                cur.execute(
                    """
                    SELECT id::text AS id, version_number, silver_per_gold,
                           paise_per_gold, effective_from, effective_until, status
                      FROM public.currency_configurations
                     WHERE status IN ('EFFECTIVE', 'SCHEDULED')
                     ORDER BY effective_from ASC
                       FOR UPDATE
                    """
                )
                active_rows = [dict(r) for r in cur.fetchall()]
                if effective_from is None:
                    eff_dates = [r["effective_from"] for r in active_rows if r["status"] == "EFFECTIVE"]
                    if eff_dates and eff_utc <= max(eff_dates):
                        eff_utc = max(eff_dates) + timedelta(microseconds=1)
                for r in active_rows:
                    if r["effective_from"] == eff_utc:
                        raise ValueError("Conflicting currency configuration already exists at effective_from")

                current_eff = get_active_currency_config(cur=cur, at_time=now_utc)
                prev_ratio = int(current_eff["silver_per_gold"])
                prev_paise = int(current_eff["paise_per_gold"])
                target_spg = int(silver_per_gold if silver_per_gold is not None else prev_ratio)
                target_ppg = int(paise_per_gold if paise_per_gold is not None else prev_paise)

                cur.execute("SELECT COALESCE(MAX(version_number), 0)::int AS max_v FROM public.currency_configurations")
                next_version = int(cur.fetchone()["max_v"]) + 1

                preceding = [r for r in active_rows if r["effective_from"] < eff_utc]
                following = [r for r in active_rows if r["effective_from"] > eff_utc]
                next_eff_until = following[0]["effective_from"] if following else None

                if is_scheduled:
                    if preceding:
                        prec = preceding[-1]
                        if prec["effective_until"] is None or prec["effective_until"] > eff_utc:
                            cur.execute(
                                "UPDATE public.currency_configurations SET effective_until = %s WHERE id = %s::uuid",
                                (eff_utc, prec["id"]),
                            )
                    new_status = "SCHEDULED"
                    new_is_active = False
                    audit_action = "SCHEDULE_CURRENCY_RATIO"
                else:
                    for r in preceding:
                        if r["effective_from"] <= eff_utc:
                            cur.execute(
                                """
                                UPDATE public.currency_configurations
                                   SET is_active = FALSE,
                                       status = 'HISTORICAL',
                                       effective_until = COALESCE(effective_until, %s)
                                 WHERE id = %s::uuid
                                """,
                                (eff_utc, r["id"]),
                            )
                    new_status = "EFFECTIVE"
                    new_is_active = True
                    audit_action = "UPDATE_CURRENCY_RATIO"

                cur.execute(
                    """
                    INSERT INTO public.currency_configurations (
                        version_number, silver_per_gold, paise_per_gold,
                        effective_from, effective_until,
                        is_active, status, reason, created_by
                    )
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s::uuid)
                    RETURNING id::text AS id, version_number, silver_per_gold,
                              paise_per_gold, effective_from, effective_until,
                              is_active, status, reason, created_at
                    """,
                    (
                        next_version,
                        target_spg,
                        target_ppg,
                        eff_utc,
                        next_eff_until,
                        new_is_active,
                        new_status,
                        reason.strip(),
                        actor_user_id,
                    ),
                )
                new_cfg = dict(cur.fetchone())
                new_cfg.update(_monetary_valuation_fields(int(new_cfg["silver_per_gold"]), int(new_cfg["paise_per_gold"])))

                cur.execute(
                    """
                    INSERT INTO public.currency_configuration_audit_log (
                        currency_config_id, actor_user_id, action,
                        previous_silver_per_gold, new_silver_per_gold,
                        previous_paise_per_gold, new_paise_per_gold,
                        reason, details
                    )
                    VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s)
                    RETURNING id::text AS id
                    """,
                    (
                        new_cfg["id"],
                        actor_user_id,
                        audit_action,
                        prev_ratio,
                        target_spg,
                        prev_paise,
                        target_ppg,
                        reason.strip(),
                        Json(
                            {
                                "version_number": next_version,
                                "status": new_status,
                                "effective_from": eff_utc.isoformat(),
                                "balances_revalued": False,
                                "previous_paise_per_gold": prev_paise,
                                "new_paise_per_gold": target_ppg,
                            }
                        ),
                    ),
                )
                audit_id = cur.fetchone()["id"]
                return {
                    "config": new_cfg,
                    "audit_id": audit_id,
                    "previous_silver_per_gold": prev_ratio,
                    "previous_paise_per_gold": prev_paise,
                }
    finally:
        conn.close()


def get_currency_configuration_overview() -> dict[str, Any]:
    now_utc = current_utc_now().astimezone(timezone.utc)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            effective = get_active_currency_config(cur=cur, at_time=now_utc)
            cur.execute(
                """
                SELECT id::text AS id, version_number, silver_per_gold,
                       paise_per_gold, effective_from, effective_until,
                       is_active, status, reason, created_at
                  FROM public.currency_configurations
                 ORDER BY version_number DESC
                """
            )
            versions = []
            for r in cur.fetchall():
                d = dict(r)
                d["silver_per_gold"] = int(d["silver_per_gold"])
                d["paise_per_gold"] = int(d.get("paise_per_gold") or DEFAULT_PAISE_PER_GOLD)
                d.update(_monetary_valuation_fields(d["silver_per_gold"], d["paise_per_gold"]))
                versions.append(d)
            scheduled = [
                v for v in versions
                if v["status"] == "SCHEDULED" and v["effective_from"] > now_utc
            ]
            historical = [
                v for v in versions
                if v["id"] != effective.get("id") and v not in scheduled
            ]
            cur.execute(
                """
                SELECT id::text AS id, currency_config_id::text AS currency_config_id,
                       actor_user_id::text AS actor_user_id, action,
                       previous_silver_per_gold, new_silver_per_gold,
                       previous_paise_per_gold, new_paise_per_gold,
                       reason, details, created_at
                  FROM public.currency_configuration_audit_log
                 ORDER BY created_at DESC
                 LIMIT 50
                """
            )
            audit_log = [dict(r) for r in cur.fetchall()]
            return {
                "policy_silver_per_gold": SILVER_PER_GOLD,
                "effective": effective,
                "active": effective,
                "scheduled": scheduled,
                "historical": historical,
                "versions": versions,
                "audit_log": audit_log,
            }
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# W3 — Independent Gold & Silver Denomination Ledger Operations
# ---------------------------------------------------------------------------

_DENOM_COLS: dict[str, tuple[str, str, str]] = {
    "GOLD": ("gold_balance", "lifetime_gold_earned", "lifetime_gold_spent"),
    "SILVER": ("silver_balance", "lifetime_silver_earned", "lifetime_silver_spent"),
}


def _validate_denomination(denomination: str) -> str:
    denom = (denomination or "").strip().upper()
    if denom not in _DENOM_COLS:
        raise ValueError("denomination must be 'GOLD' or 'SILVER'")
    return denom


def _validate_positive_int(amount: int, label: str = "amount") -> int:
    if type(amount) is not int or amount <= 0:
        raise ValueError(f"{label} must be a positive integer")
    return amount


def _ensure_and_lock_denomination_wallet(cur, canonical_user_id: str) -> dict[str, Any]:
    """Ensure a DENOMINATION_SPLIT wallet exists and lock it; reject LEGACY_COMBINED wallets."""
    cur.execute(
        """
        INSERT INTO public.user_coin_wallets (
            user_id, wallet_storage_version, wallet_migrated_at,
            gold_balance, silver_balance,
            lifetime_gold_earned, lifetime_silver_earned,
            lifetime_gold_spent, lifetime_silver_spent,
            lifetime_gold_reversed, lifetime_silver_reversed,
            outstanding_gold_recovery, outstanding_silver_recovery
        )
        VALUES (%s::uuid, 'DENOMINATION_SPLIT', NOW(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        ON CONFLICT (user_id) DO NOTHING
        """,
        (canonical_user_id,),
    )
    cur.execute(
        """
        SELECT user_id::text AS user_id, balance, lifetime_earned,
               lifetime_spent, lifetime_reversed,
               outstanding_recovery_balance,
               wallet_storage_version, wallet_migrated_at,
               gold_balance, silver_balance,
               lifetime_gold_earned, lifetime_silver_earned,
               lifetime_gold_spent, lifetime_silver_spent,
               lifetime_gold_reversed, lifetime_silver_reversed,
               outstanding_gold_recovery, outstanding_silver_recovery,
               updated_at
          FROM public.user_coin_wallets
         WHERE user_id = %s::uuid
         FOR UPDATE
        """,
        (canonical_user_id,),
    )
    wallet = dict(cur.fetchone())
    if wallet.get("wallet_storage_version") != "DENOMINATION_SPLIT":
        raise ValueError(
            "Wallet is in LEGACY_COMBINED mode; coordinated cutover is required before denomination-specific writes"
        )
    return wallet


def _reverse_split_silver(
    cur, wallet, *, canonical_id, amount, original_transaction_id,
    idempotency_key, reason, source_type, metadata,
):
    recovered = min(wallet["silver_balance"], amount)
    outstanding = amount - recovered
    tx = None
    if recovered:
        tx, wallet = _apply_denomination_leg(
            cur, wallet, canonical_user_id=canonical_id, denomination="SILVER",
            signed_amount=-recovered, transaction_type="REVERSAL", source_type=source_type,
            idempotency_key=idempotency_key, source_reference=original_transaction_id,
            description=reason, reward_claim_id=None, related_transaction_id=original_transaction_id,
            metadata={**(metadata or {}), "reason": reason, "unrecovered_silver": outstanding},
            cfg=get_active_currency_config(cur=cur),
        )
    if outstanding:
        cur.execute(
            """
            UPDATE public.user_coin_wallets
               SET outstanding_silver_recovery = outstanding_silver_recovery + %s,
                   updated_at = NOW()
             WHERE user_id = %s::uuid
            """,
            (outstanding, canonical_id),
        )
    return {
        "duplicate": False,
        "status": ("PARTIAL_RECOVERY" if recovered else "PENDING_RECOVERY")
        if outstanding else "REVERSED",
        "recovered_silver": recovered,
        "outstanding_added_silver": outstanding,
        "transaction": _format_tx(tx) if tx else None,
        "wallet": _format_wallet(wallet, cur=cur),
    }


def _apply_denomination_leg(
    cur,
    wallet: dict[str, Any],
    *,
    canonical_user_id: str,
    denomination: str,
    signed_amount: int,
    transaction_type: str,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None,
    description: str | None,
    reward_claim_id: str | None,
    related_transaction_id: str | None,
    metadata: dict[str, Any],
    cfg: dict[str, Any],
) -> tuple[dict[str, Any], dict[str, Any]]:
    bal_col, earned_col, spent_col = _DENOM_COLS[denomination]
    bal_before = int(wallet[bal_col])
    bal_after = bal_before + signed_amount
    if bal_after < 0:
        raise InsufficientWalletBalanceError(
            f"Insufficient {denomination} balance: available={bal_before}, requested={abs(signed_amount)}"
        )

    spg = int(cfg["silver_per_gold"])
    ppg = int(cfg["paise_per_gold"])
    cfg_ver = int(cfg["version_number"])
    amount_silver_equiv = signed_amount * spg if denomination == "GOLD" else signed_amount

    cur.execute(
        f"""
        INSERT INTO public.coin_transactions (
            user_id, transaction_type, amount, balance_before, balance_after,
            reward_claim_id, related_transaction_id, source_type, source_reference,
            idempotency_key, description, metadata,
            silver_per_gold_snapshot, coin_denomination, denomination_amount,
            denomination_balance_before, denomination_balance_after,
            currency_config_version, paise_per_gold_snapshot
        )
        VALUES (
            %s::uuid, %s, %s, NULL, NULL,
            %s::uuid, %s::uuid, %s, %s,
            %s, %s, %s,
            %s, %s, %s,
            %s, %s,
            %s, %s
        )
        RETURNING {_TX_SELECT_COLS}
        """,
        (
            canonical_user_id, transaction_type, amount_silver_equiv,
            reward_claim_id, related_transaction_id, source_type, source_reference,
            idempotency_key, description, Json(metadata),
            spg, denomination, signed_amount,
            bal_before, bal_after,
            cfg_ver, ppg,
        ),
    )
    tx_row = dict(cur.fetchone())

    is_conversion = transaction_type in ("CONVERSION_DEBIT", "CONVERSION_CREDIT")
    earned_delta = 0 if is_conversion else (signed_amount if signed_amount > 0 else 0)
    spent_delta = -signed_amount if transaction_type == "SPEND" else 0
    reversed_delta = -signed_amount if transaction_type in ("REVERSAL", "REVERSAL_RECOVERY") else 0
    recovery_delta = signed_amount if transaction_type == "REVERSAL_RECOVERY" else 0
    coin = denomination.lower()
    cur.execute(
        f"""
        UPDATE public.user_coin_wallets
           SET {bal_col} = %s,
               {earned_col} = {earned_col} + %s,
               {spent_col} = {spent_col} + %s,
               lifetime_{coin}_reversed = lifetime_{coin}_reversed + %s,
               outstanding_{coin}_recovery = outstanding_{coin}_recovery + %s,
               updated_at = NOW()
         WHERE user_id = %s::uuid
        RETURNING user_id::text AS user_id, balance, lifetime_earned,
                  lifetime_spent, lifetime_reversed,
                  outstanding_recovery_balance,
                  wallet_storage_version, wallet_migrated_at,
                  gold_balance, silver_balance,
                  lifetime_gold_earned, lifetime_silver_earned,
                  lifetime_gold_spent, lifetime_silver_spent,
                  lifetime_gold_reversed, lifetime_silver_reversed,
                  outstanding_gold_recovery, outstanding_silver_recovery,
                  updated_at
        """,
        (bal_after, earned_delta, spent_delta, reversed_delta, recovery_delta, canonical_user_id),
    )
    updated_wallet = dict(cur.fetchone())
    return tx_row, updated_wallet


def _execute_single_denomination_tx(
    *,
    user_id: str,
    denomination: str,
    amount: int,
    is_credit: bool,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    reward_claim_id: str | None = None,
    related_transaction_id: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    if not idempotency_key or not idempotency_key.strip():
        raise ValueError("idempotency_key is required")
    if not source_type or not source_type.strip():
        raise ValueError("source_type is required")

    denom = _validate_denomination(denomination)
    pos_amount = _validate_positive_int(amount, f"{denom.lower()}_amount")
    signed_amount = pos_amount if is_credit else -pos_amount
    tx_type = "EARN" if is_credit else "SPEND"
    canonical_id = resolve_canonical_user_id(user_id)
    meta = dict(metadata or {})

    def _run(c):
        wallet = _ensure_and_lock_denomination_wallet(c, canonical_id)
        existing = _find_idempotent_tx(c, canonical_id, idempotency_key)
        if existing is not None:
            return {
                "duplicate": True,
                "transaction": _format_tx(existing),
                "wallet": _format_wallet(wallet, cur=c),
            }
        if denom == "GOLD" and not is_credit:
            exclude_chk = source_reference if source_type == "COMMERCE_ORDER" else None
            c.execute(
                """
                SELECT COALESCE(SUM(coins_held), 0)::bigint AS held_gold
                  FROM public.commerce_checkouts
                 WHERE user_id = %s::uuid
                   AND coin_hold_status = 'HELD'
                   AND (%s::text IS NULL OR id::text <> %s::text)
                """,
                (canonical_id, exclude_chk, exclude_chk),
            )
            held_gold = max(0, int(c.fetchone()["held_gold"]))
            free_gold = max(0, int(wallet["gold_balance"]) - held_gold)
            if free_gold < pos_amount:
                raise InsufficientWalletBalanceError(
                    f"Insufficient GOLD balance: available={free_gold}, requested={pos_amount}"
                )
        cfg = get_active_currency_config(cur=c)
        tx_row, updated_wallet = _apply_denomination_leg(
            c,
            wallet,
            canonical_user_id=canonical_id,
            denomination=denom,
            signed_amount=signed_amount,
            transaction_type=tx_type,
            source_type=source_type,
            idempotency_key=idempotency_key,
            source_reference=source_reference,
            description=description,
            reward_claim_id=reward_claim_id,
            related_transaction_id=related_transaction_id,
            metadata=meta,
            cfg=cfg,
        )
        return {
            "duplicate": False,
            "transaction": _format_tx(tx_row),
            "wallet": _format_wallet(updated_wallet, cur=c),
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()


def credit_denomination_wallet(
    *,
    user_id: str,
    denomination: str,
    amount: int,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    reward_claim_id: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically credit GOLD or SILVER to a DENOMINATION_SPLIT wallet."""
    return _execute_single_denomination_tx(
        user_id=user_id,
        denomination=denomination,
        amount=amount,
        is_credit=True,
        source_type=source_type,
        idempotency_key=idempotency_key,
        source_reference=source_reference,
        description=description,
        reward_claim_id=reward_claim_id,
        metadata=metadata,
        cur=cur,
    )


def debit_denomination_wallet(
    *,
    user_id: str,
    denomination: str,
    amount: int,
    source_type: str,
    idempotency_key: str,
    source_reference: str | None = None,
    description: str | None = None,
    related_transaction_id: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically debit GOLD or SILVER from a DENOMINATION_SPLIT wallet."""
    return _execute_single_denomination_tx(
        user_id=user_id,
        denomination=denomination,
        amount=amount,
        is_credit=False,
        source_type=source_type,
        idempotency_key=idempotency_key,
        source_reference=source_reference,
        description=description,
        related_transaction_id=related_transaction_id,
        metadata=metadata,
        cur=cur,
    )


def credit_gold(**kwargs) -> dict[str, Any]:
    """Credit GOLD coins to a DENOMINATION_SPLIT wallet."""
    return credit_denomination_wallet(denomination="GOLD", **kwargs)


def credit_silver(**kwargs) -> dict[str, Any]:
    """Credit SILVER coins to a DENOMINATION_SPLIT wallet."""
    return credit_denomination_wallet(denomination="SILVER", **kwargs)


def debit_gold(**kwargs) -> dict[str, Any]:
    """Debit GOLD coins from a DENOMINATION_SPLIT wallet."""
    return debit_denomination_wallet(denomination="GOLD", **kwargs)


def debit_silver(**kwargs) -> dict[str, Any]:
    """Debit SILVER coins from a DENOMINATION_SPLIT wallet."""
    return debit_denomination_wallet(denomination="SILVER", **kwargs)


def execute_linked_denomination_transactions(
    *,
    user_id: str,
    legs: list[dict[str, Any]],
    source_type: str,
    idempotency_key_prefix: str,
    source_reference: str | None = None,
    description: str | None = None,
    metadata: dict[str, Any] | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically execute linked GOLD/SILVER ledger entries in one DB transaction."""
    if not legs:
        raise ValueError("legs must contain at least one entry")
    if not idempotency_key_prefix or not idempotency_key_prefix.strip():
        raise ValueError("idempotency_key_prefix is required")
    if not source_type or not source_type.strip():
        raise ValueError("source_type is required")

    canonical_id = resolve_canonical_user_id(user_id)
    base_meta = dict(metadata or {})

    def _run(c):
        wallet = _ensure_and_lock_denomination_wallet(c, canonical_id)
        cfg = get_active_currency_config(cur=c)
        tx_results: list[dict[str, Any]] = []
        first_tx_id: str | None = None
        all_duplicate = True

        for idx, leg in enumerate(legs):
            denom = _validate_denomination(leg["denomination"])
            pos_amt = _validate_positive_int(leg["amount"], f"legs[{idx}].amount")
            is_credit = bool(leg.get("is_credit", True))
            signed_amt = pos_amt if is_credit else -pos_amt
            tx_type = "EARN" if is_credit else "SPEND"
            leg_key = f"{idempotency_key_prefix}:{denom.lower()}:{idx}"

            existing = _find_idempotent_tx(c, canonical_id, leg_key)
            if existing is not None:
                tx_results.append(_format_tx(existing))
                if first_tx_id is None:
                    first_tx_id = str(existing["id"])
                continue

            all_duplicate = False
            tx_row, wallet = _apply_denomination_leg(
                c,
                wallet,
                canonical_user_id=canonical_id,
                denomination=denom,
                signed_amount=signed_amt,
                transaction_type=tx_type,
                source_type=source_type,
                idempotency_key=leg_key,
                source_reference=source_reference,
                description=leg.get("description") or description,
                reward_claim_id=leg.get("reward_claim_id"),
                related_transaction_id=first_tx_id,
                metadata={**base_meta, **(leg.get("metadata") or {})},
                cfg=cfg,
            )
            if first_tx_id is None:
                first_tx_id = str(tx_row["id"])
            tx_results.append(_format_tx(tx_row))

        return {
            "duplicate": all_duplicate,
            "transactions": tx_results,
            "wallet": _format_wallet(wallet, cur=c),
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()


def get_denomination_balance(
    user_id: str,
    *,
    denomination: str | None = None,
    cur=None,
) -> dict[str, Any]:
    """Retrieve GOLD, SILVER, or combined denomination balance info without mutating legacy wallets."""
    canonical_id = resolve_canonical_user_id(user_id)
    denom_filter = _validate_denomination(denomination) if denomination is not None else None

    def _run(c):
        c.execute(
            """
            SELECT user_id::text AS user_id, balance, lifetime_earned,
                   lifetime_spent, lifetime_reversed,
                   outstanding_recovery_balance,
                   wallet_storage_version, wallet_migrated_at,
                   gold_balance, silver_balance, updated_at
              FROM public.user_coin_wallets
             WHERE user_id = %s::uuid
             LIMIT 1
            """,
            (canonical_id,),
        )
        row = c.fetchone()
        if row is None:
            base = {
                "user_id": canonical_id,
                "wallet_exists": False,
                "wallet_storage_version": "LEGACY_COMBINED",
                "gold_balance": None,
                "silver_balance": None,
            }
        else:
            formatted = _format_wallet(dict(row), cur=c)
            base = {
                "user_id": canonical_id,
                "wallet_exists": True,
                "wallet_storage_version": formatted["wallet_storage_version"],
                "gold_balance": formatted["gold_balance"],
                "silver_balance": formatted["silver_balance"],
                "gold_value_inr": formatted["gold_value_inr"],
                "silver_value_inr": formatted["silver_value_inr"],
                "total_wallet_value_inr": formatted["total_wallet_value_inr"],
            }
        if denom_filter == "GOLD":
            base["denomination"] = "GOLD"
            base["balance"] = base["gold_balance"]
        elif denom_filter == "SILVER":
            base["denomination"] = "SILVER"
            base["balance"] = base["silver_balance"]
        return base

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as c:
            return _run(c)
    finally:
        conn.close()


def list_denomination_transactions(
    user_id: str,
    *,
    denomination: str | None = None,
    transaction_type: str | None = None,
    flow: str | None = None,
    source_type: str | None = None,
    limit: int = 20,
    offset: int = 0,
    cur=None,
) -> dict[str, Any]:
    """Return denomination history, including legacy Silver-equivalent reward entries."""
    canonical_id = resolve_canonical_user_id(user_id)
    clauses = ["user_id = %s::uuid"]
    params: list[Any] = [canonical_id]
    coin = _validate_denomination(denomination) if denomination is not None else None
    if coin == "SILVER":
        # Historical reward amounts were recorded in Silver-equivalent units.
        # Keep their original denomination metadata and never mutate the ledger.
        clauses.append(
            """(coin_denomination = 'SILVER' OR (
                coin_denomination IS NULL AND (
                    source_type IN ('CHALLENGE_REWARD', 'CHALLENGE_REWARD_REVERSAL', 'SILVER_CLUB_TASK')
                    OR (
                        transaction_type IN ('REVERSAL', 'REVERSAL_RECOVERY')
                        AND EXISTS (
                            SELECT 1 FROM public.coin_transactions original
                             WHERE original.id = coin_transactions.related_transaction_id
                               AND original.user_id = coin_transactions.user_id
                               AND original.coin_denomination IS NULL
                               AND original.source_type IN ('CHALLENGE_REWARD', 'SILVER_CLUB_TASK')
                        )
                    )
                )
            ))"""
        )
    elif coin is not None:
        clauses.append("coin_denomination = %s")
        params.append(coin)
    else:
        clauses.append("coin_denomination IS NOT NULL")
    if flow == "IN":
        clauses.append("COALESCE(denomination_amount, amount) > 0")
    elif flow == "OUT":
        clauses.append("COALESCE(denomination_amount, amount) < 0")
    elif flow is not None:
        raise ValueError("Unsupported transaction flow")
    if transaction_type:
        clauses.append("transaction_type = %s")
        params.append(transaction_type)
    if source_type:
        clauses.append("source_type = %s")
        params.append(source_type)
    where_sql = " AND ".join(clauses)

    def _run(c):
        c.execute(f"SELECT COUNT(*) AS cnt FROM public.coin_transactions WHERE {where_sql}", tuple(params))
        total = int(c.fetchone()["cnt"])
        c.execute(
            f"""
            SELECT {_TX_SELECT_COLS}
              FROM public.coin_transactions
             WHERE {where_sql}
             ORDER BY created_at DESC, id DESC
             LIMIT %s OFFSET %s
            """,
            tuple([*params, limit, offset]),
        )
        items = [_format_tx(dict(r)) for r in c.fetchall()]
        return {"total": total, "limit": limit, "offset": offset, "items": items}

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as c:
            return _run(c)
    finally:
        conn.close()


def reconcile_denomination_wallet(user_id: str, *, cur=None) -> dict[str, Any]:
    """Reconcile GOLD and SILVER wallet balances independently against denomination ledger sums."""
    canonical_id = resolve_canonical_user_id(user_id)

    def _run(c):
        c.execute(
            """
            SELECT user_id::text AS user_id, wallet_storage_version,
                   gold_balance, silver_balance
              FROM public.user_coin_wallets
             WHERE user_id = %s::uuid
             LIMIT 1
            """,
            (canonical_id,),
        )
        wallet_row = c.fetchone()
        storage_ver = wallet_row["wallet_storage_version"] if wallet_row else "LEGACY_COMBINED"
        gold_bal = int(wallet_row["gold_balance"]) if (wallet_row and wallet_row["gold_balance"] is not None) else None
        silver_bal = int(wallet_row["silver_balance"]) if (wallet_row and wallet_row["silver_balance"] is not None) else None

        c.execute(
            """
            SELECT coin_denomination,
                   COALESCE(SUM(denomination_amount), 0) AS ledger_sum,
                   COUNT(*) AS tx_count
              FROM public.coin_transactions
             WHERE user_id = %s::uuid
               AND coin_denomination IS NOT NULL
             GROUP BY coin_denomination
            """,
            (canonical_id,),
        )
        sums = {r["coin_denomination"]: (int(r["ledger_sum"]), int(r["tx_count"])) for r in c.fetchall()}
        gold_ledger, gold_tx_count = sums.get("GOLD", (0, 0))
        silver_ledger, silver_tx_count = sums.get("SILVER", (0, 0))

        gold_disc = (gold_bal - gold_ledger) if gold_bal is not None else None
        silver_disc = (silver_bal - silver_ledger) if silver_bal is not None else None
        is_balanced = (
            storage_ver == "DENOMINATION_SPLIT"
            and gold_disc == 0
            and silver_disc == 0
        )
        return {
            "user_id": canonical_id,
            "wallet_exists": wallet_row is not None,
            "wallet_storage_version": storage_ver,
            "gold_balance": gold_bal,
            "gold_ledger_sum": gold_ledger,
            "gold_discrepancy": gold_disc,
            "gold_transaction_count": gold_tx_count,
            "silver_balance": silver_bal,
            "silver_ledger_sum": silver_ledger,
            "silver_discrepancy": silver_disc,
            "silver_transaction_count": silver_tx_count,
            "is_balanced": is_balanced,
        }

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as c:
            return _run(c)
    finally:
        conn.close()
