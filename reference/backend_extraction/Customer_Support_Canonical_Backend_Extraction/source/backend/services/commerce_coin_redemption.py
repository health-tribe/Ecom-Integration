"""Shared Gold Coin redemption policy, valuation, and cart calculation service (PRD-044)."""
from __future__ import annotations

from typing import Any, Callable, Optional

from psycopg2.extras import RealDictCursor

from repositories.commerce_catalog import (
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
)
from repositories.profiles import _get_connection
from services.wallet_service import (
    SILVER_PER_GOLD as EXPECTED_SILVER_PER_GOLD,
    get_active_currency_config,
    get_denomination_balance,
)

EXPECTED_PAISE_PER_GOLD = 100

VALID_COIN_MODES = ("NONE", "PERCENT", "FIXED")


def validate_currency_for_gold_redemption(
    cfg: Optional[dict[str, Any]],
) -> tuple[bool, int, int, Optional[str]]:
    """Enforce agreed currency contract: 1 Gold = 1000 Silver and 1 Gold = 100 paise (INR 1)."""
    if not cfg:
        return (
            False,
            0,
            0,
            "Gold Coin redemption is temporarily unavailable due to currency configuration.",
        )
    spg = int(cfg.get("silver_per_gold") or 0)
    ppg = int(cfg.get("paise_per_gold") or 0)
    if spg != EXPECTED_SILVER_PER_GOLD or ppg != EXPECTED_PAISE_PER_GOLD:
        return (
            False,
            spg,
            ppg,
            "Gold Coin redemption is temporarily unavailable due to currency configuration.",
        )
    return True, spg, ppg, None


def get_held_gold_coins_in_cur(
    cur,
    user_id: str,
    *,
    exclude_checkout_id: Optional[str] = None,
) -> int:
    """Return active Gold Coin holds across in-flight checkouts for this user."""
    cur.execute(
        """
        SELECT COALESCE(SUM(coins_held), 0)::bigint AS held_gold
          FROM public.commerce_checkouts
         WHERE user_id = %s::uuid
           AND coin_hold_status = 'HELD'
           AND (%s::uuid IS NULL OR id <> %s::uuid)
        """,
        (user_id, exclude_checkout_id, exclude_checkout_id),
    )
    row = cur.fetchone()
    return max(0, int(row["held_gold"] if isinstance(row, dict) else row[0]))


def get_user_gold_wallet_status(
    cur,
    user_id: str,
    *,
    exclude_checkout_id: Optional[str] = None,
) -> dict[str, Any]:
    """Read-only wallet check requiring DENOMINATION_SPLIT; never mutates or debits balances."""
    info = get_denomination_balance(user_id, denomination="GOLD", cur=cur)
    exists = bool(info.get("wallet_exists"))
    storage_version = str(info.get("wallet_storage_version") or "LEGACY_COMBINED")
    gold_balance = info.get("gold_balance")
    if not exists or storage_version != "DENOMINATION_SPLIT" or gold_balance is None:
        return {
            "valid": False,
            "wallet_exists": exists,
            "wallet_storage_version": storage_version,
            "gold_balance": 0,
            "held_gold": 0,
            "available_gold": 0,
            "reason": "Upgrade wallet to use Gold Coins",
        }
    total_gold = max(0, int(gold_balance))
    held_gold = get_held_gold_coins_in_cur(
        cur, user_id, exclude_checkout_id=exclude_checkout_id
    )
    return {
        "valid": True,
        "wallet_exists": True,
        "wallet_storage_version": storage_version,
        "gold_balance": total_gold,
        "held_gold": held_gold,
        "available_gold": max(0, total_gold - held_gold),
        "reason": None,
    }


def normalize_product_coin_config(raw: dict[str, Any]) -> dict[str, Any]:
    """Validate and normalize Admin product-level Gold Coin redemption config."""
    if not isinstance(raw, dict):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "coin_redemption must be an object")

    is_enabled = bool(raw.get("is_coin_redeemable"))
    mode = str(raw.get("mode") or ("NONE" if not is_enabled else "")).strip().upper()
    if not is_enabled or mode == "NONE":
        return {
            "is_coin_redeemable": False,
            "mode": "NONE",
            "allowed_coin_type": "GOLD",
            "max_coin_discount_bps": 0,
            "max_coin_redemption_silver": 0,
            "max_gold_coins": 0,
        }

    if mode not in VALID_COIN_MODES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "coin_redemption.mode must be NONE, PERCENT, or FIXED",
        )

    if mode == "FIXED":
        raw_gold = raw.get("max_gold_coins")
        if raw_gold is None:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "max_gold_coins is required when mode is FIXED",
            )
        try:
            max_gold = int(raw_gold)
        except (TypeError, ValueError) as exc:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR", "max_gold_coins must be an integer"
            ) from exc
        if max_gold < 1 or max_gold > 1_000_000:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "max_gold_coins must be between 1 and 1000000",
            )
        return {
            "is_coin_redeemable": True,
            "mode": "FIXED",
            "allowed_coin_type": "GOLD",
            "max_coin_discount_bps": 0,
            "max_coin_redemption_silver": max_gold * EXPECTED_SILVER_PER_GOLD,
            "max_gold_coins": max_gold,
        }

    # mode == "PERCENT"
    raw_bps = raw.get("max_coin_discount_bps")
    if raw_bps is None:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "max_coin_discount_bps is required when mode is PERCENT",
        )
    try:
        bps = int(raw_bps)
    except (TypeError, ValueError) as exc:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR", "max_coin_discount_bps must be an integer"
        ) from exc
    if bps < 1 or bps > 10000:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "max_coin_discount_bps must be between 1 and 10000 (0.01% - 100%)",
        )
    return {
        "is_coin_redeemable": True,
        "mode": "PERCENT",
        "allowed_coin_type": "GOLD",
        "max_coin_discount_bps": bps,
        "max_coin_redemption_silver": 0,
        "max_gold_coins": 0,
    }


def compute_sku_gold_benefit(
    *,
    selling_price_paise: int,
    is_coin_redeemable: bool,
    allowed_coin_type: Optional[str],
    max_coin_discount_bps: int,
    max_coin_redemption_silver: int,
    quantity: int = 1,
    currency_valid: bool = True,
    silver_per_gold: int = EXPECTED_SILVER_PER_GOLD,
    paise_per_gold: int = EXPECTED_PAISE_PER_GOLD,
    eligible_subtotal_paise: Optional[int] = None,
) -> tuple[int, int, int]:
    """Return (max_gold_coins, benefit_paise, effective_price_paise) for unit or line quantity."""
    qty = max(1, int(quantity))
    subtotal_paise = (
        max(0, int(eligible_subtotal_paise))
        if eligible_subtotal_paise is not None
        else max(0, int(selling_price_paise)) * qty
    )
    if (
        not currency_valid
        or silver_per_gold <= 0
        or paise_per_gold <= 0
        or not is_coin_redeemable
        or allowed_coin_type not in ("GOLD", "BOTH")
        or subtotal_paise <= 0
    ):
        return 0, 0, subtotal_paise

    bps = max(0, int(max_coin_discount_bps or 0))
    fixed_silver = max(0, int(max_coin_redemption_silver or 0))

    pct_cap = (subtotal_paise * bps) // 10000 if bps > 0 else None
    fixed_cap = (
        (fixed_silver * qty * paise_per_gold) // silver_per_gold if fixed_silver > 0 else None
    )

    if pct_cap is not None and fixed_cap is not None:
        raw_cap = min(pct_cap, fixed_cap)
    elif fixed_cap is not None:
        raw_cap = fixed_cap
    elif pct_cap is not None:
        raw_cap = pct_cap
    else:
        raw_cap = 0

    clamped_cap = max(0, min(raw_cap, subtotal_paise))
    max_gc = clamped_cap // paise_per_gold
    benefit_paise = max_gc * paise_per_gold
    effective_paise = max(0, subtotal_paise - benefit_paise)
    return max_gc, benefit_paise, effective_paise


def resolve_product_coin_mode(
    product_row: dict[str, Any],
    skus: Optional[list[dict[str, Any]]] = None,
) -> tuple[bool, str, int, int]:
    """Return (is_redeemable, mode, max_coin_discount_bps, max_coin_redemption_silver)."""
    is_enabled = bool(product_row.get("is_coin_redeemable"))
    allowed = str(product_row.get("allowed_coin_type") or "GOLD")
    bps = max(0, int(product_row.get("max_coin_discount_bps") or 0))
    prod_silver = max(0, int(product_row.get("max_coin_redemption_silver") or 0))
    if prod_silver <= 0 and skus:
        listing_silvers = [
            int(s.get("max_coin_redemption_silver") or 0)
            for s in skus
            if int(s.get("max_coin_redemption_silver") or 0) > 0
        ]
        if listing_silvers:
            prod_silver = listing_silvers[0]

    if not is_enabled or allowed not in ("GOLD", "BOTH"):
        return False, "NONE", 0, 0
    if prod_silver > 0 and bps <= 0:
        return True, "FIXED", 0, prod_silver
    if bps > 0:
        return True, "PERCENT", bps, prod_silver
    return False, "NONE", 0, 0


def build_product_coin_summary(
    product_row: dict[str, Any],
    skus: list[dict[str, Any]],
    *,
    cfg: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """Compute product + SKU Gold Coin redemption summary & effective prices."""
    curr_cfg = cfg if cfg is not None else get_active_currency_config()
    currency_valid, silver_per_gold, paise_per_gold, currency_error = (
        validate_currency_for_gold_redemption(curr_cfg)
    )
    is_enabled, mode, bps, prod_silver = resolve_product_coin_mode(product_row, skus)

    sku_summaries: list[dict[str, Any]] = []
    max_gc_any = 0
    effective_prices: list[int] = []

    for s in skus:
        selling = int(s.get("selling_price_paise") or 0)
        sku_silver = int(s.get("max_coin_redemption_silver") or prod_silver or 0)
        max_gc, benefit_paise, eff_paise = compute_sku_gold_benefit(
            selling_price_paise=selling,
            is_coin_redeemable=is_enabled,
            allowed_coin_type=product_row.get("allowed_coin_type") or "GOLD",
            max_coin_discount_bps=bps,
            max_coin_redemption_silver=sku_silver,
            quantity=1,
            currency_valid=currency_valid,
            silver_per_gold=silver_per_gold or EXPECTED_SILVER_PER_GOLD,
            paise_per_gold=paise_per_gold or EXPECTED_PAISE_PER_GOLD,
        )
        s["max_redeemable_gold_coins"] = max_gc
        s["coin_benefit_paise"] = benefit_paise
        s["effective_price_paise"] = eff_paise
        max_gc_any = max(max_gc_any, max_gc)
        effective_prices.append(eff_paise)
        sku_summaries.append(
            {
                "sku_id": str(s.get("sku_id") or s.get("id") or ""),
                "sku_code": s.get("sku_code"),
                "variant_name": s.get("variant_name"),
                "selling_price_paise": selling,
                "max_redeemable_gold_coins": max_gc,
                "coin_benefit_paise": benefit_paise,
                "effective_price_paise": eff_paise,
            }
        )

    return {
        "is_coin_redeemable": is_enabled,
        "mode": mode,
        "allowed_coin_type": product_row.get("allowed_coin_type") or "GOLD",
        "max_coin_discount_bps": bps,
        "max_gold_coins": (prod_silver // EXPECTED_SILVER_PER_GOLD) if mode == "FIXED" else 0,
        "max_coin_redemption_silver": prod_silver,
        "currency_valid": currency_valid,
        "currency_error": currency_error,
        "silver_per_gold": silver_per_gold,
        "paise_per_gold": paise_per_gold,
        "max_redeemable_gold_coins": max_gc_any,
        "min_effective_price_paise": min(effective_prices) if effective_prices else None,
        "max_effective_price_paise": max(effective_prices) if effective_prices else None,
        "sku_previews": sku_summaries,
    }


def apply_product_coin_config_in_cur(
    cur,
    *,
    product_row: dict[str, Any],
    admin_id: str,
    config: dict[str, Any],
    reason: Optional[str] = None,
    write_audit_fn: Optional[Callable[..., None]] = None,
) -> dict[str, Any]:
    """Update product + synced SKU listings coin configuration with audit logging."""
    norm = normalize_product_coin_config(config)
    product_id = str(product_row["id"])
    old_values = {
        "is_coin_redeemable": bool(product_row.get("is_coin_redeemable")),
        "allowed_coin_type": product_row.get("allowed_coin_type"),
        "max_coin_discount_bps": int(product_row.get("max_coin_discount_bps") or 0),
        "max_coin_redemption_silver": int(product_row.get("max_coin_redemption_silver") or 0),
    }

    cur.execute(
        """
        UPDATE public.commerce_products
           SET is_coin_redeemable = %s,
               allowed_coin_type = %s,
               max_coin_discount_bps = %s,
               max_coin_redemption_silver = %s,
               updated_by = %s::uuid,
               version = version + 1,
               updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (
            norm["is_coin_redeemable"],
            norm["allowed_coin_type"],
            norm["max_coin_discount_bps"],
            norm["max_coin_redemption_silver"],
            admin_id,
            product_id,
        ),
    )
    updated_product = dict(cur.fetchone())

    cur.execute(
        """
        UPDATE public.commerce_seller_listings l
           SET is_coin_redeemable = %s,
               max_coin_redemption_silver = %s,
               updated_by = %s::uuid,
               version = l.version + 1,
               updated_at = NOW()
          FROM public.commerce_skus s
         WHERE l.sku_id = s.id
           AND s.product_id = %s::uuid
           AND s.deleted_at IS NULL
           AND l.deleted_at IS NULL
        """,
        (
            norm["is_coin_redeemable"],
            norm["max_coin_redemption_silver"],
            admin_id,
            product_id,
        ),
    )

    if write_audit_fn is not None:
        write_audit_fn(
            cur,
            entity_type="PRODUCT",
            entity_id=product_id,
            actor_user_id=admin_id,
            action="UPDATE",
            old_values=old_values,
            new_values={
                "coin_redemption": {
                    "is_coin_redeemable": norm["is_coin_redeemable"],
                    "mode": norm["mode"],
                    "allowed_coin_type": norm["allowed_coin_type"],
                    "max_coin_discount_bps": norm["max_coin_discount_bps"],
                    "max_coin_redemption_silver": norm["max_coin_redemption_silver"],
                }
            },
            reason=reason or "Updated Gold Coin redemption config",
        )
    return updated_product


def update_product_coin_redemption(
    product_id: str,
    admin_id: str,
    *,
    config: dict[str, Any],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    """Edit Gold Coin redemption settings on an existing/published product."""
    from repositories.commerce_company import _write_audit

    norm = normalize_product_coin_config(config)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_products
                     WHERE id = %s::uuid AND deleted_at IS NULL
                     FOR UPDATE
                    """,
                    (product_id,),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                updated = apply_product_coin_config_in_cur(
                    cur,
                    product_row=dict(product),
                    admin_id=admin_id,
                    config=norm,
                    reason=reason,
                    write_audit_fn=_write_audit,
                )

                cur.execute(
                    """
                    SELECT s.id::text AS sku_id,
                           s.sku_code,
                           s.variant_name,
                           l.mrp_paise,
                           l.selling_price_paise,
                           l.is_coin_redeemable,
                           l.max_coin_redemption_silver
                      FROM public.commerce_skus s
                      LEFT JOIN public.commerce_seller_listings l
                        ON l.sku_id = s.id AND l.deleted_at IS NULL
                     WHERE s.product_id = %s::uuid AND s.deleted_at IS NULL
                     ORDER BY s.is_default DESC, s.created_at ASC
                    """,
                    (product_id,),
                )
                skus = [_serialize(dict(r)) for r in cur.fetchall()]
                cfg = get_active_currency_config(cur=cur)
                summary = build_product_coin_summary(updated, skus, cfg=cfg)
                out = _serialize(updated)
                out["coin_redemption"] = summary
                return out
    finally:
        conn.close()
