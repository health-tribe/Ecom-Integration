"""Read-only Coin Conversion Preview and Validation Service (W4B).

Reuses `services/wallet_service.py`, `canonical_identity.py`, and existing
`coin_conversion_policies`, `coin_conversions`, `user_coin_wallets`, and
`currency_configurations` tables without mutating any state.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from decimal import Decimal
from typing import Any

from psycopg2.extras import RealDictCursor

from canonical_identity import resolve_canonical_user_id
from repositories.profiles import _get_connection
from services.wallet_service import (
    CurrencyConfigurationError,
    _apply_denomination_leg,
    _dec_str,
    _format_tx,
    _format_wallet,
    current_utc_now,
    get_active_currency_config,
)

PG_BIGINT_MAX = 9_223_372_036_854_775_807
VALID_INITIATION_CONTEXTS = ("USER", "ADMIN", "SYSTEM")


class ConversionPolicyError(RuntimeError):
    """Raised when the effective conversion policy is missing or inconsistent."""


class ConversionExecutionError(ValueError):
    """Structured rejection error raised during coin conversion execution."""

    def __init__(self, code: str, message: str) -> None:
        self.code = code
        self.message = message
        super().__init__(f"{code}: {message}")


class ConversionIdempotencyConflictError(ConversionExecutionError):
    """Raised when an idempotency_key is reused with conflicting parameters."""

    def __init__(self, message: str = "Idempotency key already used with different conversion parameters") -> None:
        super().__init__("CONFLICTING_IDEMPOTENCY_KEY", message)


def _has_outstanding_recovery(wallet: dict[str, Any]) -> bool:
    return (
        int(wallet.get("outstanding_recovery_balance") or 0) > 0
        or int(wallet.get("outstanding_gold_recovery") or 0) > 0
        or int(wallet.get("outstanding_silver_recovery") or 0) > 0
    )


def _normalize_utc(dt: datetime | None = None) -> datetime:
    ref = dt or current_utc_now()
    if ref.tzinfo is None:
        return ref.replace(tzinfo=timezone.utc)
    return ref.astimezone(timezone.utc)


def get_conversion_day_bounds(
    at_time: datetime | None = None,
    *,
    tz: timezone = timezone.utc,
) -> tuple[datetime, datetime]:
    """Return [day_start, day_end) in UTC for the calendar day in `tz` (default UTC)."""
    ref_utc = _normalize_utc(at_time)
    local_dt = ref_utc.astimezone(tz)
    day_start_local = local_dt.replace(hour=0, minute=0, second=0, microsecond=0)
    day_end_local = day_start_local + timedelta(days=1)
    return day_start_local.astimezone(timezone.utc), day_end_local.astimezone(timezone.utc)


def get_effective_conversion_policy(
    *,
    cur=None,
    at_time: datetime | None = None,
) -> dict[str, Any]:
    """Return the active, effective conversion policy at `at_time` (default UTC now)."""
    ref_time = _normalize_utc(at_time)
    own_conn = None
    if cur is None:
        own_conn = _get_connection()
        cur = own_conn.cursor(cursor_factory=RealDictCursor)
    try:
        cur.execute(
            """
            SELECT id::text AS id, version_number, is_conversion_enabled,
                   is_user_initiated_enabled, allow_silver_to_gold,
                   min_source_silver_amount, max_daily_silver_amount,
                   effective_from, effective_until, is_active, reason,
                   created_by::text AS created_by, created_at
              FROM public.coin_conversion_policies
             WHERE is_active = true
               AND effective_from <= %s
               AND (effective_until IS NULL OR effective_until > %s)
             ORDER BY effective_from DESC, version_number DESC
             LIMIT 2
            """,
            (ref_time, ref_time),
        )
        rows = cur.fetchall()
        if len(rows) != 1:
            raise ConversionPolicyError(
                f"Expected exactly 1 effective conversion policy at {ref_time.isoformat()}, found {len(rows)}"
            )
        row = dict(rows[0])
        min_amt = int(row["min_source_silver_amount"])
        max_daily = int(row["max_daily_silver_amount"]) if row["max_daily_silver_amount"] is not None else None
        if min_amt < 1 or (max_daily is not None and max_daily < min_amt):
            raise ConversionPolicyError("Conversion policy limits are inconsistent")
        return {
            "id": row["id"],
            "version_number": int(row["version_number"]),
            "is_conversion_enabled": bool(row["is_conversion_enabled"]),
            "is_user_initiated_enabled": bool(row["is_user_initiated_enabled"]),
            "allow_silver_to_gold": bool(row["allow_silver_to_gold"]),
            "min_source_silver_amount": min_amt,
            "max_daily_silver_amount": max_daily,
            "effective_from": row["effective_from"],
            "effective_until": row["effective_until"],
            "is_active": bool(row["is_active"]),
            "reason": row["reason"],
            "created_by": row["created_by"],
            "created_at": row["created_at"],
        }
    finally:
        if own_conn is not None:
            own_conn.close()


def get_daily_silver_converted(
    cur,
    canonical_user_id: str,
    *,
    at_time: datetime | None = None,
    tz: timezone = timezone.utc,
) -> int:
    """Sum COMPLETED conversion source_amount in source SILVER units for the current calendar day."""
    day_start, day_end = get_conversion_day_bounds(at_time, tz=tz)
    cur.execute(
        """
        SELECT COALESCE(SUM(source_amount), 0) AS total_converted
          FROM public.coin_conversions
         WHERE user_id = %s::uuid
           AND status = 'COMPLETED'
           AND completed_at >= %s
           AND completed_at < %s
        """,
        (canonical_user_id, day_start, day_end),
    )
    row = cur.fetchone()
    raw = row["total_converted"] if isinstance(row, dict) else row[0]
    if isinstance(raw, Decimal):
        if raw != raw.to_integral_value():
            raise ValueError(f"Unexpected non-integral daily conversion sum: {raw}")
        return int(raw)
    return int(raw)


def _compute_monetary_value(
    gold_balance: int,
    silver_balance: int,
    *,
    silver_per_gold: int,
    paise_per_gold: int,
) -> dict[str, str]:
    """Compute exact Decimal monetary valuation without floating-point arithmetic."""
    spg = Decimal(silver_per_gold)
    ppg = Decimal(paise_per_gold)
    gold_paise = Decimal(gold_balance) * ppg
    silver_paise = (Decimal(silver_balance) * ppg) / spg
    total_paise = gold_paise + silver_paise
    total_inr = total_paise / Decimal(100)
    return {
        "paise": _dec_str(total_paise),
        "inr": _dec_str(total_inr),
        "gold_paise": _dec_str(gold_paise),
        "silver_paise": _dec_str(silver_paise),
    }


def _build_preview_response(
    *,
    is_eligible: bool,
    rejection_code: str | None = None,
    rejection_message: str | None = None,
    source_denomination: str | None = None,
    destination_denomination: str | None = None,
    source_amount: int | None = None,
    destination_amount: int | None = None,
    current_gold_balance: int | None = None,
    current_silver_balance: int | None = None,
    projected_gold_balance: int | None = None,
    projected_silver_balance: int | None = None,
    currency_config_version: int | None = None,
    conversion_policy_version: int | None = None,
    silver_per_gold_snapshot: int | None = None,
    paise_per_gold_snapshot: int | None = None,
    min_source_silver_amount: int | None = None,
    max_daily_silver_amount: int | None = None,
    daily_silver_converted: int | None = None,
    remaining_daily_silver_limit: int | None = None,
    monetary_value_before: dict[str, str] | None = None,
    monetary_value_after: dict[str, str] | None = None,
    preview_timestamp: datetime,
) -> dict[str, Any]:
    return {
        "is_eligible": is_eligible,
        "rejection_code": rejection_code,
        "rejection_message": rejection_message,
        "source_denomination": source_denomination,
        "destination_denomination": destination_denomination,
        "source_amount": source_amount,
        "destination_amount": destination_amount,
        "current_gold_balance": current_gold_balance,
        "current_silver_balance": current_silver_balance,
        "projected_gold_balance": projected_gold_balance,
        "projected_silver_balance": projected_silver_balance,
        "currency_config_version": currency_config_version,
        "conversion_policy_version": conversion_policy_version,
        "silver_per_gold_snapshot": silver_per_gold_snapshot,
        "paise_per_gold_snapshot": paise_per_gold_snapshot,
        "min_source_silver_amount": min_source_silver_amount,
        "max_daily_silver_amount": max_daily_silver_amount,
        "daily_silver_converted": daily_silver_converted,
        "remaining_daily_silver_limit": remaining_daily_silver_limit,
        "monetary_value_before": monetary_value_before,
        "monetary_value_after": monetary_value_after,
        "preview_timestamp": preview_timestamp,
    }


def preview_coin_conversion(
    *,
    user_id: str,
    source_denomination: str,
    destination_denomination: str,
    source_amount: Any,
    initiation_context: str = "USER",
    at_time: datetime | None = None,
    cur=None,
) -> dict[str, Any]:
    """Read-only, advisory preview and validation of a Silver-to-Gold coin conversion.

    Never mutates wallets, ledger entries, or conversion rows. Returns a structured
    dictionary with `is_eligible` and nullable fields when rejected or unavailable.
    """
    ref_time = _normalize_utc(at_time)
    ctx = (initiation_context or "").strip().upper()
    if ctx not in VALID_INITIATION_CONTEXTS:
        raise ValueError(f"Unsupported initiation_context: {initiation_context!r}")

    src = (source_denomination or "").strip().upper() if isinstance(source_denomination, str) else ""
    dst = (destination_denomination or "").strip().upper() if isinstance(destination_denomination, str) else ""

    if type(source_amount) is not int or source_amount <= 0:
        return _build_preview_response(
            is_eligible=False,
            rejection_code="INVALID_CONVERSION_AMOUNT",
            rejection_message="source_amount must be a positive integer",
            source_denomination=src or None,
            destination_denomination=dst or None,
            preview_timestamp=ref_time,
        )

    if source_amount > PG_BIGINT_MAX:
        return _build_preview_response(
            is_eligible=False,
            rejection_code="INTEGER_OVERFLOW",
            rejection_message="source_amount exceeds supported integer range",
            source_denomination=src or None,
            destination_denomination=dst or None,
            source_amount=source_amount,
            preview_timestamp=ref_time,
        )

    if src != "SILVER" or dst != "GOLD":
        return _build_preview_response(
            is_eligible=False,
            rejection_code="UNSUPPORTED_CONVERSION_DIRECTION",
            rejection_message="Only SILVER to GOLD conversion is supported",
            source_denomination=src or None,
            destination_denomination=dst or None,
            source_amount=source_amount,
            preview_timestamp=ref_time,
        )

    canonical_id = resolve_canonical_user_id(user_id)

    def _run(c) -> dict[str, Any]:
        try:
            policy = get_effective_conversion_policy(cur=c, at_time=ref_time)
        except ConversionPolicyError as exc:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="CONVERSION_POLICY_UNAVAILABLE",
                rejection_message=str(exc),
                source_denomination=src,
                destination_denomination=dst,
                source_amount=source_amount,
                preview_timestamp=ref_time,
            )

        pol_ver = policy["version_number"]
        min_amt = policy["min_source_silver_amount"]
        max_daily = policy["max_daily_silver_amount"]

        common_policy = {
            "source_denomination": src,
            "destination_denomination": dst,
            "source_amount": source_amount,
            "conversion_policy_version": pol_ver,
            "min_source_silver_amount": min_amt,
            "max_daily_silver_amount": max_daily,
            "preview_timestamp": ref_time,
        }

        if not policy["is_conversion_enabled"]:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="CONVERSION_DISABLED",
                rejection_message="Coin conversion is currently disabled",
                **common_policy,
            )

        if ctx == "USER" and not policy["is_user_initiated_enabled"]:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="USER_CONVERSION_DISABLED",
                rejection_message="User-initiated coin conversion is currently disabled",
                **common_policy,
            )

        if not policy["allow_silver_to_gold"]:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="CONVERSION_DIRECTION_DISABLED",
                rejection_message="Silver-to-Gold conversion is currently disabled",
                **common_policy,
            )

        try:
            cfg = get_active_currency_config(cur=c, at_time=ref_time)
        except CurrencyConfigurationError as exc:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="CURRENCY_CONFIG_UNAVAILABLE",
                rejection_message=str(exc),
                **common_policy,
            )

        cfg_ver = int(cfg["version_number"])
        spg = int(cfg["silver_per_gold"])
        ppg = int(cfg["paise_per_gold"])
        common_ctx = {
            **common_policy,
            "currency_config_version": cfg_ver,
            "silver_per_gold_snapshot": spg,
            "paise_per_gold_snapshot": ppg,
        }

        if source_amount < min_amt:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="BELOW_MINIMUM_CONVERSION_AMOUNT",
                rejection_message=f"Minimum conversion amount is {min_amt} Silver",
                **common_ctx,
            )

        if source_amount % spg != 0:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="FRACTIONAL_CONVERSION_NOT_ALLOWED",
                rejection_message=f"source_amount must be an exact multiple of {spg} Silver",
                **common_ctx,
            )

        dest_amount = source_amount // spg
        if dest_amount <= 0 or dest_amount > PG_BIGINT_MAX:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="INTEGER_OVERFLOW",
                rejection_message="destination_amount is outside supported integer range",
                **common_ctx,
            )

        c.execute(
            """
            SELECT wallet_storage_version, gold_balance, silver_balance,
                   outstanding_recovery_balance,
                   outstanding_gold_recovery, outstanding_silver_recovery
              FROM public.user_coin_wallets
             WHERE user_id = %s::uuid
             LIMIT 1
            """,
            (canonical_id,),
        )
        wallet_row = c.fetchone()
        if (
            wallet_row is None
            or wallet_row["wallet_storage_version"] != "DENOMINATION_SPLIT"
            or wallet_row["gold_balance"] is None
            or wallet_row["silver_balance"] is None
        ):
            return _build_preview_response(
                is_eligible=False,
                rejection_code="WALLET_NOT_DENOMINATION_SPLIT",
                rejection_message="User wallet is not initialized for independent Gold/Silver balances",
                destination_amount=dest_amount,
                **common_ctx,
            )

        cur_gold = int(wallet_row["gold_balance"])
        cur_silver = int(wallet_row["silver_balance"])
        val_before = _compute_monetary_value(
            cur_gold, cur_silver, silver_per_gold=spg, paise_per_gold=ppg
        )

        common_wallet = {
            **common_ctx,
            "destination_amount": dest_amount,
            "current_gold_balance": cur_gold,
            "current_silver_balance": cur_silver,
            "monetary_value_before": val_before,
        }

        if _has_outstanding_recovery(wallet_row):
            return _build_preview_response(
                is_eligible=False,
                rejection_code="OUTSTANDING_RECOVERY_BALANCE",
                rejection_message="Coin conversion is blocked while an outstanding recovery balance exists",
                **common_wallet,
            )

        if cur_silver < source_amount:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="INSUFFICIENT_SILVER_BALANCE",
                rejection_message=f"Insufficient Silver balance: available={cur_silver}, requested={source_amount}",
                **common_wallet,
            )

        if cur_gold + dest_amount > PG_BIGINT_MAX:
            return _build_preview_response(
                is_eligible=False,
                rejection_code="INTEGER_OVERFLOW",
                rejection_message="Projected Gold balance exceeds supported integer range",
                **common_wallet,
            )

        daily_converted = get_daily_silver_converted(c, canonical_id, at_time=ref_time)
        remaining_daily = (
            max(0, max_daily - daily_converted) if max_daily is not None else None
        )
        common_daily = {
            **common_wallet,
            "daily_silver_converted": daily_converted,
            "remaining_daily_silver_limit": remaining_daily,
        }

        if remaining_daily is not None:
            if remaining_daily == 0:
                return _build_preview_response(
                    is_eligible=False,
                    rejection_code="DAILY_CONVERSION_LIMIT_REACHED",
                    rejection_message="Daily Silver conversion limit has been reached",
                    **common_daily,
                )
            if source_amount > remaining_daily:
                return _build_preview_response(
                    is_eligible=False,
                    rejection_code="DAILY_CONVERSION_LIMIT_EXCEEDED",
                    rejection_message=f"Requested {source_amount} Silver exceeds remaining daily limit of {remaining_daily}",
                    **common_daily,
                )

        proj_gold = cur_gold + dest_amount
        proj_silver = cur_silver - source_amount
        val_after = _compute_monetary_value(
            proj_gold, proj_silver, silver_per_gold=spg, paise_per_gold=ppg
        )

        return _build_preview_response(
            is_eligible=True,
            projected_gold_balance=proj_gold,
            projected_silver_balance=proj_silver,
            monetary_value_after=val_after,
            **common_daily,
        )

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as c:
            return _run(c)
    finally:
        conn.close()


def _format_conversion(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "user_id": str(row["user_id"]),
        "source_denomination": row["source_denomination"],
        "destination_denomination": row["destination_denomination"],
        "source_amount": int(row["source_amount"]),
        "destination_amount": int(row["destination_amount"]),
        "currency_config_version": int(row["currency_config_version"]),
        "conversion_policy_version": int(row["conversion_policy_version"]),
        "silver_per_gold_snapshot": int(row["silver_per_gold_snapshot"]),
        "paise_per_gold_snapshot": int(row["paise_per_gold_snapshot"]),
        "debit_transaction_id": str(row["debit_transaction_id"]) if row.get("debit_transaction_id") else None,
        "credit_transaction_id": str(row["credit_transaction_id"]) if row.get("credit_transaction_id") else None,
        "idempotency_key": row["idempotency_key"],
        "status": row["status"],
        "initiation_context": row.get("initiation_context", "USER"),
        "initiated_by": str(row["initiated_by"]),
        "created_at": row["created_at"],
        "completed_at": row.get("completed_at"),
        "updated_at": row["updated_at"],
    }


def execute_coin_conversion(
    *,
    user_id: str,
    source_denomination: str,
    destination_denomination: str,
    source_amount: Any,
    expected_currency_config_version: int,
    expected_conversion_policy_version: int,
    idempotency_key: str,
    initiation_context: str = "USER",
    initiated_by: str,
    privileged_auth_verified: bool = False,
    at_time: datetime | None = None,
    cur=None,
) -> dict[str, Any]:
    """Atomically execute a Silver-to-Gold coin conversion within a single transaction.

    Revalidates actor authorization, wallet, policy, currency config, recovery
    obligations, and daily limits under locks. Never commits an externally supplied cursor.

    Security note: `privileged_auth_verified`, `initiated_by`, `initiation_context`,
    and `at_time` are internal server-only parameters and must NEVER be exposed as
    client-controlled fields in future user APIs; `privileged_auth_verified=True` alone
    is not sufficient to authenticate an external caller without upstream RBAC/auth.
    """
    ctx = (initiation_context or "").strip().upper()
    if ctx not in VALID_INITIATION_CONTEXTS:
        raise ConversionExecutionError("INVALID_INITIATION_CONTEXT", f"Unsupported initiation_context: {initiation_context!r}")

    canonical_id = resolve_canonical_user_id(user_id)
    actor_id = resolve_canonical_user_id(initiated_by)

    # H01 / Fix 6: Enforce exact boolean True for privileged initiation BEFORE idempotency lookup
    if ctx == "USER":
        if actor_id != canonical_id:
            raise ConversionExecutionError(
                "UNAUTHORIZED_CONVERSION_ACTOR",
                "USER conversion initiation requires authenticated actor to match target user",
            )
    elif privileged_auth_verified is not True:
        raise ConversionExecutionError(
            "UNAUTHORIZED_PRIVILEGED_INITIATION",
            f"{ctx} conversion initiation requires trusted server-side boolean True authorization",
        )

    if not idempotency_key or not isinstance(idempotency_key, str) or not idempotency_key.strip():
        raise ConversionExecutionError("INVALID_IDEMPOTENCY_KEY", "idempotency_key is required")
    idem_key = idempotency_key.strip()

    if type(source_amount) is not int or source_amount <= 0:
        raise ConversionExecutionError("INVALID_CONVERSION_AMOUNT", "source_amount must be a positive integer")
    if source_amount > PG_BIGINT_MAX:
        raise ConversionExecutionError("INTEGER_OVERFLOW", "source_amount exceeds supported integer range")

    src = (source_denomination or "").strip().upper() if isinstance(source_denomination, str) else ""
    dst = (destination_denomination or "").strip().upper() if isinstance(destination_denomination, str) else ""
    if src != "SILVER" or dst != "GOLD":
        raise ConversionExecutionError("UNSUPPORTED_CONVERSION_DIRECTION", "Only SILVER to GOLD conversion is supported")

    if type(expected_currency_config_version) is not int or expected_currency_config_version < 1:
        raise ConversionExecutionError("INVALID_CURRENCY_VERSION", "expected_currency_config_version must be >= 1")
    if type(expected_conversion_policy_version) is not int or expected_conversion_policy_version < 1:
        raise ConversionExecutionError("INVALID_POLICY_VERSION", "expected_conversion_policy_version must be >= 1")

    def _run(c) -> dict[str, Any]:
        # H04: Verify READ COMMITTED isolation so FOR UPDATE + advisory locks observe committed writes
        c.execute("SELECT current_setting('transaction_isolation') AS iso")
        iso = (c.fetchone()["iso"] or "").strip().lower()
        if iso != "read committed":
            raise ConversionExecutionError(
                "UNSUPPORTED_TRANSACTION_ISOLATION",
                f"Expected 'read committed' isolation for conversion execution, got {iso!r}",
            )

        # Step 3: Lock existing DENOMINATION_SPLIT wallet (never auto-initialize)
        c.execute(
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
            (canonical_id,),
        )
        wallet = c.fetchone()
        if (
            wallet is None
            or wallet["wallet_storage_version"] != "DENOMINATION_SPLIT"
            or wallet["gold_balance"] is None
            or wallet["silver_balance"] is None
        ):
            raise ConversionExecutionError(
                "WALLET_NOT_DENOMINATION_SPLIT",
                "User wallet is not initialized for independent Gold/Silver balances",
            )
        wallet = dict(wallet)

        # Step 4: Check user-scoped idempotency BEFORE config/balance/recovery checks
        c.execute(
            """
            SELECT id::text AS id, user_id::text AS user_id,
                   source_denomination, destination_denomination,
                   source_amount, destination_amount,
                   currency_config_version, conversion_policy_version,
                   silver_per_gold_snapshot, paise_per_gold_snapshot,
                   debit_transaction_id::text AS debit_transaction_id,
                   credit_transaction_id::text AS credit_transaction_id,
                   idempotency_key, status,
                   initiation_context, initiated_by::text AS initiated_by,
                   created_at, completed_at, updated_at
              FROM public.coin_conversions
             WHERE user_id = %s::uuid
               AND idempotency_key = %s
             FOR UPDATE
            """,
            (canonical_id, idem_key),
        )
        existing = c.fetchone()
        if existing is not None:
            existing = dict(existing)
            if (
                existing["source_denomination"] != src
                or existing["destination_denomination"] != dst
                or int(existing["source_amount"]) != source_amount
                or int(existing["currency_config_version"]) != expected_currency_config_version
                or int(existing["conversion_policy_version"]) != expected_conversion_policy_version
                or existing["initiation_context"] != ctx
                or existing["initiated_by"] != actor_id
            ):
                raise ConversionIdempotencyConflictError()
            if existing["status"] != "COMPLETED":
                raise ConversionExecutionError(
                    "CONVERSION_INCOMPLETE_STATE",
                    f"Existing conversion for idempotency_key is in non-completed state: {existing['status']}",
                )
            c.execute(
                """
                SELECT id::text AS id, user_id::text AS user_id, transaction_type,
                       amount, balance_before, balance_after,
                       reward_claim_id::text AS reward_claim_id,
                       related_transaction_id::text AS related_transaction_id,
                       source_type, source_reference, idempotency_key,
                       description, metadata, created_at,
                       silver_per_gold_snapshot, coin_denomination, denomination_amount,
                       denomination_balance_before, denomination_balance_after,
                       currency_config_version, paise_per_gold_snapshot
                  FROM public.coin_transactions
                 WHERE id IN (%s::uuid, %s::uuid) AND user_id = %s::uuid
                """,
                (existing["debit_transaction_id"], existing["credit_transaction_id"], canonical_id),
            )
            tx_by_id = {r["id"]: _format_tx(dict(r)) for r in c.fetchall()}
            return {
                "duplicate": True,
                "conversion": _format_conversion(existing),
                "debit_transaction": tx_by_id[existing["debit_transaction_id"]],
                "credit_transaction": tx_by_id[existing["credit_transaction_id"]],
                "wallet": _format_wallet(wallet, cur=c),
            }

        # Recovery fail-closed check (until W7 recovery semantics are implemented)
        if _has_outstanding_recovery(wallet):
            raise ConversionExecutionError(
                "OUTSTANDING_RECOVERY_BALANCE",
                "Coin conversion is blocked while an outstanding recovery balance exists",
            )

        # Step 5: Shared advisory locks to serialize cleanly against config updates
        c.execute(
            "SELECT pg_advisory_xact_lock_shared(hashtext('ucge_currency_config')), "
            "pg_advisory_xact_lock_shared(hashtext('ucge_conversion_policy'))"
        )

        # H04: Authoritative execution timestamp obtained AFTER wallet & config locks
        exec_ts = _normalize_utc(at_time)

        try:
            policy = get_effective_conversion_policy(cur=c, at_time=exec_ts)
        except ConversionPolicyError as exc:
            raise ConversionExecutionError("CONVERSION_POLICY_UNAVAILABLE", str(exc)) from exc

        try:
            cfg = get_active_currency_config(cur=c, at_time=exec_ts)
        except CurrencyConfigurationError as exc:
            raise ConversionExecutionError("CURRENCY_CONFIG_UNAVAILABLE", str(exc)) from exc

        # Step 6: Compare expected currency and policy versions
        if int(cfg["version_number"]) != expected_currency_config_version:
            raise ConversionExecutionError(
                "STALE_CURRENCY_VERSION",
                f"Expected currency_config_version={expected_currency_config_version}, active={cfg['version_number']}",
            )
        if int(policy["version_number"]) != expected_conversion_policy_version:
            raise ConversionExecutionError(
                "STALE_POLICY_VERSION",
                f"Expected conversion_policy_version={expected_conversion_policy_version}, active={policy['version_number']}",
            )

        # Step 7: Revalidate all W4B business rules
        if not policy["is_conversion_enabled"]:
            raise ConversionExecutionError("CONVERSION_DISABLED", "Coin conversion is currently disabled")
        if ctx == "USER" and not policy["is_user_initiated_enabled"]:
            raise ConversionExecutionError("USER_CONVERSION_DISABLED", "User-initiated coin conversion is currently disabled")
        if not policy["allow_silver_to_gold"]:
            raise ConversionExecutionError("CONVERSION_DIRECTION_DISABLED", "Silver-to-Gold conversion is currently disabled")

        spg = int(cfg["silver_per_gold"])
        ppg = int(cfg["paise_per_gold"])
        min_amt = int(policy["min_source_silver_amount"])
        max_daily = policy["max_daily_silver_amount"]

        if source_amount < min_amt:
            raise ConversionExecutionError("BELOW_MINIMUM_CONVERSION_AMOUNT", f"Minimum conversion amount is {min_amt} Silver")
        if source_amount % spg != 0:
            raise ConversionExecutionError("FRACTIONAL_CONVERSION_NOT_ALLOWED", f"source_amount must be an exact multiple of {spg} Silver")

        dest_amount = source_amount // spg
        if dest_amount <= 0 or dest_amount > PG_BIGINT_MAX:
            raise ConversionExecutionError("INTEGER_OVERFLOW", "destination_amount is outside supported integer range")

        cur_gold = int(wallet["gold_balance"])
        cur_silver = int(wallet["silver_balance"])
        if cur_silver < source_amount:
            raise ConversionExecutionError("INSUFFICIENT_SILVER_BALANCE", f"Insufficient Silver balance: available={cur_silver}, requested={source_amount}")
        if cur_gold + dest_amount > PG_BIGINT_MAX:
            raise ConversionExecutionError("INTEGER_OVERFLOW", "Projected Gold balance exceeds supported integer range")

        # Step 8: Recalculate completed daily usage while holding wallet lock
        if max_daily is not None:
            daily_converted = get_daily_silver_converted(c, canonical_id, at_time=exec_ts)
            remaining = max(0, int(max_daily) - daily_converted)
            if remaining == 0:
                raise ConversionExecutionError("DAILY_CONVERSION_LIMIT_REACHED", "Daily Silver conversion limit has been reached")
            if source_amount > remaining:
                raise ConversionExecutionError("DAILY_CONVERSION_LIMIT_EXCEEDED", f"Requested {source_amount} Silver exceeds remaining daily limit of {remaining}")

        # Step 10: Create conversion record (PENDING)
        c.execute(
            """
            INSERT INTO public.coin_conversions (
                user_id, source_denomination, destination_denomination,
                source_amount, destination_amount,
                currency_config_version, conversion_policy_version,
                silver_per_gold_snapshot, paise_per_gold_snapshot,
                idempotency_key, status, initiation_context, initiated_by,
                created_at, updated_at
            )
            VALUES (
                %s::uuid, 'SILVER', 'GOLD',
                %s, %s,
                %s, %s,
                %s, %s,
                %s, 'PENDING', %s, %s::uuid,
                %s, %s
            )
            RETURNING id::text AS id
            """,
            (
                canonical_id,
                source_amount,
                dest_amount,
                int(cfg["version_number"]),
                int(policy["version_number"]),
                spg,
                ppg,
                idem_key,
                ctx,
                actor_id,
                exec_ts,
                exec_ts,
            ),
        )
        conv_id = str(c.fetchone()["id"])
        meta = {"conversion_id": conv_id, "initiation_context": ctx}

        # Step 11: Debit Silver (CONVERSION_DEBIT)
        debit_tx, wallet = _apply_denomination_leg(
            c,
            wallet,
            canonical_user_id=canonical_id,
            denomination="SILVER",
            signed_amount=-source_amount,
            transaction_type="CONVERSION_DEBIT",
            source_type="COIN_CONVERSION",
            idempotency_key=f"conv:{conv_id}:debit",
            source_reference=conv_id,
            description=f"Converted {source_amount} Silver to {dest_amount} Gold",
            reward_claim_id=None,
            related_transaction_id=None,
            metadata=meta,
            cfg=cfg,
        )

        # Step 12: Credit Gold (CONVERSION_CREDIT)
        credit_tx, wallet = _apply_denomination_leg(
            c,
            wallet,
            canonical_user_id=canonical_id,
            denomination="GOLD",
            signed_amount=dest_amount,
            transaction_type="CONVERSION_CREDIT",
            source_type="COIN_CONVERSION",
            idempotency_key=f"conv:{conv_id}:credit",
            source_reference=conv_id,
            description=f"Converted {source_amount} Silver to {dest_amount} Gold",
            reward_claim_id=None,
            related_transaction_id=debit_tx["id"],
            metadata=meta,
            cfg=cfg,
        )

        # Step 13 & 14: Link both transactions and mark COMPLETED
        c.execute(
            """
            UPDATE public.coin_conversions
               SET debit_transaction_id = %s::uuid,
                   credit_transaction_id = %s::uuid,
                   status = 'COMPLETED',
                   completed_at = %s,
                   updated_at = %s
             WHERE id = %s::uuid
            RETURNING id::text AS id, user_id::text AS user_id,
                      source_denomination, destination_denomination,
                      source_amount, destination_amount,
                      currency_config_version, conversion_policy_version,
                      silver_per_gold_snapshot, paise_per_gold_snapshot,
                      debit_transaction_id::text AS debit_transaction_id,
                      credit_transaction_id::text AS credit_transaction_id,
                      idempotency_key, status, initiation_context,
                      initiated_by::text AS initiated_by,
                      created_at, completed_at, updated_at
            """,
            (debit_tx["id"], credit_tx["id"], exec_ts, exec_ts, conv_id),
        )
        conv_row = dict(c.fetchone())
        return {
            "duplicate": False,
            "conversion": _format_conversion(conv_row),
            "debit_transaction": _format_tx(debit_tx),
            "credit_transaction": _format_tx(credit_tx),
            "wallet": _format_wallet(wallet, cur=c),
        }

    if cur is not None:
        cur.execute("SAVEPOINT w4c_exec_sp")
        try:
            res = _run(cur)
        except Exception:
            cur.execute("ROLLBACK TO SAVEPOINT w4c_exec_sp")
            cur.execute("RELEASE SAVEPOINT w4c_exec_sp")
            raise
        cur.execute("RELEASE SAVEPOINT w4c_exec_sp")
        return res

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as c:
                return _run(c)
    finally:
        conn.close()
