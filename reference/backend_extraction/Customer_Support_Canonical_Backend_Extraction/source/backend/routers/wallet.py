"""User and admin APIs for the Universal Coin & Wallet Engine."""

from __future__ import annotations

import logging
from datetime import datetime
from typing import Literal, Optional
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, model_validator
from psycopg2.errors import UndefinedTable

from auth_deps import get_current_user
from canonical_identity import resolve_canonical_user_id
from services.coin_conversion_service import (
    ConversionExecutionError,
    ConversionPolicyError,
    PG_BIGINT_MAX,
    execute_coin_conversion,
    get_effective_conversion_policy,
    preview_coin_conversion,
)
from routers.admin import require_admin_role
from services.silver_club_rewards import SilverClubAccountChanged, sync_silver_club
from services.silver_club_progress import get_silver_club_progress
from services.wallet_service import (
    CurrencyConfigurationError,
    get_active_currency_config,
    get_currency_configuration_overview,
    get_wallet_balance,
    get_wallet_transaction,
    list_denomination_transactions,
    list_wallet_transactions,
    preview_currency_config_impact,
    reconcile_wallet,
    update_currency_config,
    validate_currency_config,
)

router = APIRouter()
logger = logging.getLogger(__name__)


class SilverClubSyncRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_account: UUID
    claim_badge: bool = False


@router.post("/silver-club/sync")
def sync_my_silver_club(
    body: SilverClubSyncRequest,
    user_id: str = Depends(get_current_user),
):
    """Reconcile membership and any independently verified one-time rewards."""
    try:
        return sync_silver_club(
            str(user_id),
            expected_account=str(body.expected_account),
            claim_badge=body.claim_badge,
        )
    except SilverClubAccountChanged as exc:
        raise HTTPException(status_code=409, detail="Wallet account changed") from exc
    except UndefinedTable as exc:
        logger.exception("Silver Club sync database schema is incomplete")
        raise HTTPException(
            status_code=503,
            detail="Silver Club rewards are temporarily unavailable. Try again later.",
        ) from exc


@router.get("/silver-club/progress")
def get_my_silver_club_progress(user_id: str = Depends(get_current_user)):
    """Return measured meal, active-day, and streak progress for the signed-in user."""
    return get_silver_club_progress(str(user_id))


class ConversionPreviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source_amount: int = Field(strict=True, gt=0, le=PG_BIGINT_MAX)


class ConversionExecuteRequest(ConversionPreviewRequest):
    expected_account: UUID
    expected_currency_config_version: int = Field(strict=True, ge=1)
    expected_conversion_policy_version: int = Field(strict=True, ge=1)
    idempotency_key: UUID


_CONVERSION_REJECTIONS = {
    "STALE_CURRENCY_VERSION": "The exchange rate changed. Review the new rate.",
    "STALE_POLICY_VERSION": "The conversion rules changed. Review the updated limits.",
    "CONVERSION_DISABLED": "Coin conversion is currently unavailable.",
    "USER_CONVERSION_DISABLED": "Coin conversion is currently unavailable.",
    "CONVERSION_DIRECTION_DISABLED": "Silver-to-Gold conversion is currently unavailable.",
    "WALLET_NOT_DENOMINATION_SPLIT": "Your wallet is not eligible for coin conversion yet.",
    "OUTSTANDING_RECOVERY_BALANCE": "Coin conversion is unavailable while your wallet has an outstanding recovery balance.",
    "BELOW_MINIMUM_CONVERSION_AMOUNT": "The amount is below the current minimum.",
    "FRACTIONAL_CONVERSION_NOT_ALLOWED": "Choose an exact multiple of the exchange rate.",
    "INSUFFICIENT_SILVER_BALANCE": "Your Silver balance has changed.",
    "DAILY_CONVERSION_LIMIT_REACHED": "You have reached your daily conversion limit.",
    "DAILY_CONVERSION_LIMIT_EXCEEDED": "That amount exceeds the remaining daily limit.",
    "INTEGER_OVERFLOW": "The amount exceeds the supported limit.",
}


def _preview_silver_to_gold(user_id: str, amount: int):
    return preview_coin_conversion(
        user_id=user_id,
        source_denomination="SILVER",
        destination_denomination="GOLD",
        source_amount=amount,
    )


@router.get("/conversion/options")
def get_my_conversion_options(user_id: str = Depends(get_current_user)):
    """Fetch the current selectable range without writing a ledger entry."""
    try:
        rate = int(get_active_currency_config()["silver_per_gold"])
        minimum = int(get_effective_conversion_policy()["min_source_silver_amount"])
    except (CurrencyConfigurationError, ConversionPolicyError):
        raise HTTPException(503, detail="Conversion settings are unavailable.")
    minimum = ((minimum + rate - 1) // rate) * rate
    quote = _preview_silver_to_gold(str(user_id), minimum)
    maximum = quote["current_silver_balance"] or 0
    remaining = quote["remaining_daily_silver_limit"]
    if remaining is not None:
        maximum = min(maximum, remaining)
    maximum = maximum // rate * rate
    enabled = quote["is_eligible"] and quote["silver_per_gold_snapshot"] == rate and maximum >= minimum
    return {
        "available": enabled,
        "rate": rate,
        "minimum": minimum,
        "maximum": maximum if enabled else 0,
        "message": None if enabled else _CONVERSION_REJECTIONS.get(
            quote["rejection_code"], "Coin conversion is currently unavailable."
        ),
        "currency_version": quote["currency_config_version"],
        "policy_version": quote["conversion_policy_version"],
    }


@router.post("/conversion/preview")
def preview_my_coin_conversion(
    body: ConversionPreviewRequest,
    user_id: str = Depends(get_current_user),
):
    quote = _preview_silver_to_gold(str(user_id), body.source_amount)
    if not quote["is_eligible"]:
        raise HTTPException(
            409,
            detail=_CONVERSION_REJECTIONS.get(
                quote["rejection_code"], "This conversion is unavailable. Refresh and try again."
            ),
        )
    return quote


@router.post("/conversion/execute")
def execute_my_coin_conversion(
    body: ConversionExecuteRequest,
    user_id: str = Depends(get_current_user),
):
    if resolve_canonical_user_id(str(body.expected_account)) != resolve_canonical_user_id(str(user_id)):
        raise HTTPException(403, detail="Wallet account changed.")
    try:
        return execute_coin_conversion(
            user_id=str(user_id),
            initiated_by=str(user_id),
            source_denomination="SILVER",
            destination_denomination="GOLD",
            source_amount=body.source_amount,
            expected_currency_config_version=body.expected_currency_config_version,
            expected_conversion_policy_version=body.expected_conversion_policy_version,
            idempotency_key=str(body.idempotency_key),
        )
    except ConversionExecutionError as exc:
        if exc.code in _CONVERSION_REJECTIONS:
            raise HTTPException(409, detail=_CONVERSION_REJECTIONS[exc.code]) from exc
        raise HTTPException(503, detail="Conversion status is unavailable. Retry the same request.") from exc


@router.get("/balance")
def get_my_wallet_balance(user_id: str = Depends(get_current_user)):
    """Return authenticated user's canonical Silver balance and Gold/Silver breakdown."""
    return get_wallet_balance(str(user_id))


@router.get("/transactions")
def list_my_wallet_transactions(
    transaction_type: Optional[str] = Query(default=None),
    denomination: Literal["SILVER", "GOLD"] | None = None,
    flow: Literal["IN", "OUT"] | None = None,
    source_type: Optional[str] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    """Return paginated transaction history for the authenticated user."""
    if denomination is not None:
        page = list_denomination_transactions(
            str(user_id),
            denomination=denomination,
            flow=flow,
            transaction_type=transaction_type,
            source_type=source_type,
            limit=limit,
            offset=offset,
        )
        return {**page, 'denomination': denomination, 'flow': flow}
    if flow is not None:
        raise HTTPException(422, detail='A denomination is required for a flow filter.')
    return list_wallet_transactions(
        str(user_id),
        transaction_type=transaction_type,
        source_type=source_type,
        limit=limit,
        offset=offset,
    )


@router.get("/transactions/{transaction_id}")
def get_my_wallet_transaction_detail(
    transaction_id: UUID,
    user_id: str = Depends(get_current_user),
):
    """Return single transaction details owned by the authenticated user."""
    tx = get_wallet_transaction(str(user_id), str(transaction_id))
    if tx is None:
        raise HTTPException(status_code=404, detail="Transaction not found")
    return tx


@router.get("/admin/users/{target_user_id}")
def admin_inspect_user_wallet(
    target_user_id: UUID,
    admin_user_id: str = Depends(require_admin_role),
):
    """Admin read-only inspection of a user's wallet balance."""
    return get_wallet_balance(str(target_user_id))


@router.get("/admin/users/{target_user_id}/transactions")
def admin_inspect_user_transactions(
    target_user_id: UUID,
    transaction_type: Optional[str] = Query(default=None),
    source_type: Optional[str] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    admin_user_id: str = Depends(require_admin_role),
):
    """Admin read-only inspection of a user's paginated coin transactions."""
    return list_wallet_transactions(
        str(target_user_id),
        transaction_type=transaction_type,
        source_type=source_type,
        limit=limit,
        offset=offset,
    )


@router.get("/admin/users/{target_user_id}/reconcile")
def admin_reconcile_user_wallet(
    target_user_id: UUID,
    admin_user_id: str = Depends(require_admin_role),
):
    """Admin audit endpoint comparing wallet balance against ledger transaction sum."""
    return reconcile_wallet(str(target_user_id))



class CurrencyConfigValidateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    silver_per_gold: Optional[int] = Field(default=None, ge=1, le=1_000_000)
    paise_per_gold: Optional[int] = Field(default=None, ge=1, le=100_000_000)
    effective_from: Optional[datetime] = None

    @model_validator(mode="after")
    def validate_fields(self) -> "CurrencyConfigValidateRequest":
        if "silver_per_gold" in self.model_fields_set and self.silver_per_gold is None:
            raise ValueError("silver_per_gold cannot be null")
        if "paise_per_gold" in self.model_fields_set and self.paise_per_gold is None:
            raise ValueError("paise_per_gold cannot be null")
        if self.silver_per_gold is None and self.paise_per_gold is None:
            raise ValueError("At least one of silver_per_gold or paise_per_gold must be provided")
        return self


class CurrencyConfigUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    paise_per_gold: int = Field(ge=1, le=100_000_000)
    reason: str = Field(min_length=3, max_length=500)
    effective_from: Optional[datetime] = None


@router.get("/admin/currency")
def admin_get_currency_configuration(admin_id: str = Depends(require_admin_role)):
    """View active currency configuration, version history, and audit log."""
    return get_currency_configuration_overview()


@router.post("/admin/currency/validate")
def admin_validate_currency_configuration(
    body: CurrencyConfigValidateRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Validate a proposed Silver-per-Gold ratio and/or Gold monetary valuation."""
    return validate_currency_config(
        silver_per_gold=body.silver_per_gold,
        paise_per_gold=body.paise_per_gold,
        effective_from=body.effective_from,
    )


@router.post("/admin/currency/preview")
def admin_preview_currency_configuration(
    body: CurrencyConfigValidateRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Read-only impact preview of a proposed conversion ratio / monetary valuation on existing balances."""
    try:
        return preview_currency_config_impact(
            new_silver_per_gold=body.silver_per_gold,
            new_paise_per_gold=body.paise_per_gold,
            effective_from=body.effective_from,
        )
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.put("/admin/currency")
def admin_update_currency_configuration(
    body: CurrencyConfigUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Activate a new versioned Gold monetary valuation with audit trail."""
    try:
        return update_currency_config(
            paise_per_gold=body.paise_per_gold,
            actor_user_id=str(admin_id),
            reason=body.reason,
            effective_from=body.effective_from,
        )
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


class ConversionPolicyUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    is_conversion_enabled: bool
    is_user_initiated_enabled: bool
    allow_silver_to_gold: bool
    min_source_silver_amount: int = Field(ge=1)
    max_daily_silver_amount: Optional[int] = Field(default=None, ge=1)
    reason: str = Field(min_length=3, max_length=500)


@router.get("/admin/conversion-policy")
def admin_get_conversion_policy(admin_id: str = Depends(require_admin_role)):
    """Return the currently effective Silver-to-Gold conversion policy."""
    try:
        return get_effective_conversion_policy()
    except ConversionPolicyError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.put("/admin/conversion-policy")
def admin_update_conversion_policy(
    body: ConversionPolicyUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    """Activate a new versioned Silver-to-Gold conversion policy with audit trail."""
    reason = body.reason.strip()
    if len(reason) < 3:
        raise HTTPException(
            status_code=422,
            detail="reason must contain at least 3 non-whitespace characters",
        )
    if (
        body.max_daily_silver_amount is not None
        and body.max_daily_silver_amount < body.min_source_silver_amount
    ):
        raise HTTPException(
            status_code=422,
            detail="max_daily_silver_amount must be >= min_source_silver_amount",
        )
    from psycopg2.extras import RealDictCursor
    from repositories.profiles import _get_connection

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.coin_conversion_policies
                       SET is_active = false,
                           effective_until = COALESCE(effective_until, now())
                     WHERE is_active = true
                    """
                )
                cur.execute(
                    """
                    INSERT INTO public.coin_conversion_policies (
                        version_number,
                        is_conversion_enabled,
                        is_user_initiated_enabled,
                        allow_silver_to_gold,
                        min_source_silver_amount,
                        max_daily_silver_amount,
                        effective_from,
                        is_active,
                        reason,
                        created_by
                    )
                    VALUES (
                        COALESCE((SELECT MAX(version_number) FROM public.coin_conversion_policies), 0) + 1,
                        %s, %s, %s, %s, %s, now(), true, %s, %s::uuid
                    )
                    RETURNING version_number,
                              is_conversion_enabled,
                              is_user_initiated_enabled,
                              allow_silver_to_gold,
                              min_source_silver_amount,
                              max_daily_silver_amount,
                              reason
                    """,
                    (
                        body.is_conversion_enabled,
                        body.is_user_initiated_enabled,
                        body.allow_silver_to_gold,
                        body.min_source_silver_amount,
                        body.max_daily_silver_amount,
                        reason,
                        str(admin_id),
                    ),
                )
                return dict(cur.fetchone())
    finally:
        conn.close()
