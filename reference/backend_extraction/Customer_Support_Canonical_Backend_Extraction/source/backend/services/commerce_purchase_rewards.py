"""Optional Purchase Rewards policy, calculation, and snapshot service (PRD-046)."""
from __future__ import annotations

from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import json
from typing import Any, Callable, Optional

from psycopg2.extras import RealDictCursor

from repositories.commerce_catalog import (
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
)
from repositories.profiles import _get_connection
from services.wallet_service import get_active_currency_config

VALID_REWARD_TYPES = ("NONE", "SILVER", "GOLD")
VALID_REWARD_MODES = ("FIXED", "PERCENT")
VALID_FUNDING_SOURCES = ("BRAND", "HEALTH_TRIBE", "SHARED")


def _to_decimal(raw: Any, field_name: str) -> Decimal:
    try:
        d = Decimal(str(raw))
    except (InvalidOperation, TypeError, ValueError) as exc:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR", f"{field_name} must be a valid number"
        ) from exc
    if not d.is_finite():
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR", f"{field_name} must be finite"
        )
    return d


def _split_coins_by_funding(coins: int, brand_pct: float | Decimal | int) -> tuple[int, int]:
    if coins <= 0:
        return 0, 0
    bp = Decimal(str(brand_pct))
    brand_share = int(
        (Decimal(coins) * bp / Decimal("100")).to_integral_value(rounding=ROUND_HALF_UP)
    )
    brand_share = max(0, min(coins, brand_share))
    return brand_share, coins - brand_share


def normalize_purchase_reward_config(raw: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    """Validate and normalize product-level purchase reward policy. Returns None for NONE."""
    if raw is None:
        return None
    if not isinstance(raw, dict):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR", "purchase_reward must be an object"
        )

    reward_type = str(raw.get("reward_type") or "NONE").strip().upper()
    if reward_type not in VALID_REWARD_TYPES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "purchase_reward.reward_type must be NONE, SILVER, or GOLD",
        )
    if reward_type == "NONE":
        return None

    reward_mode = str(raw.get("reward_mode") or "FIXED").strip().upper()
    if reward_mode not in VALID_REWARD_MODES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "purchase_reward.reward_mode must be FIXED or PERCENT",
        )

    fixed_coins = 0
    reward_bps = 0
    if reward_mode == "FIXED":
        raw_fixed = raw.get("fixed_coins_per_unit")
        if raw_fixed is None:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "fixed_coins_per_unit is required when reward_mode is FIXED",
            )
        try:
            fixed_coins = int(raw_fixed)
        except (TypeError, ValueError) as exc:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR", "fixed_coins_per_unit must be an integer"
            ) from exc
        if fixed_coins < 1 or fixed_coins > 10_000_000:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "fixed_coins_per_unit must be between 1 and 10000000",
            )
    else:
        raw_bps = raw.get("reward_bps")
        if raw_bps is None:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "reward_bps is required when reward_mode is PERCENT",
            )
        try:
            reward_bps = int(raw_bps)
        except (TypeError, ValueError) as exc:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR", "reward_bps must be an integer"
            ) from exc
        if reward_bps < 1 or reward_bps > 10000:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "reward_bps must be between 1 and 10000 (0.01% - 100%)",
            )

    raw_max = raw.get("max_reward_coins")
    max_reward_coins: Optional[int] = None
    if raw_max is not None and str(raw_max).strip() != "":
        try:
            max_reward_coins = int(raw_max)
        except (TypeError, ValueError) as exc:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR", "max_reward_coins must be an integer"
            ) from exc
        if max_reward_coins < 1 or max_reward_coins > 100_000_000:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "max_reward_coins must be between 1 and 100000000",
            )

    funding_source = str(raw.get("funding_source") or "HEALTH_TRIBE").strip().upper()
    if funding_source not in VALID_FUNDING_SOURCES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "funding_source must be BRAND, HEALTH_TRIBE, or SHARED",
        )
    if funding_source == "BRAND":
        brand_pct = Decimal("100.00")
        ht_pct = Decimal("0.00")
    elif funding_source == "HEALTH_TRIBE":
        brand_pct = Decimal("0.00")
        ht_pct = Decimal("100.00")
    else:
        raw_bp = raw.get("brand_contribution_pct")
        if raw_bp is None:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "brand_contribution_pct is required when funding_source is SHARED",
            )
        brand_pct = _to_decimal(raw_bp, "brand_contribution_pct").quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
        raw_ht = raw.get("health_tribe_contribution_pct")
        ht_pct = (
            (Decimal("100.00") - brand_pct)
            if raw_ht is None
            else _to_decimal(raw_ht, "health_tribe_contribution_pct").quantize(
                Decimal("0.01"), rounding=ROUND_HALF_UP
            )
        )
        if brand_pct <= 0 or ht_pct <= 0 or (brand_pct + ht_pct) != Decimal("100.00"):
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "For SHARED funding, Brand and Health Tribe contributions must both be > 0 and sum to 100%",
            )

    return {
        "reward_type": reward_type,
        "reward_mode": reward_mode,
        "fixed_coins_per_unit": fixed_coins,
        "reward_bps": reward_bps,
        "max_reward_coins": max_reward_coins,
        "funding_source": funding_source,
        "brand_contribution_pct": float(brand_pct),
        "health_tribe_contribution_pct": float(ht_pct),
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }


def compute_line_purchase_reward(
    *,
    policy: Optional[dict[str, Any]],
    net_paid_paise: int,
    quantity: int,
    silver_per_gold: int,
    paise_per_gold: int,
    is_purchasable: bool = True,
) -> dict[str, Any]:
    """Calculate server-side purchase reward strictly using integer arithmetic.

    - Never converts Silver <-> Gold automatically.
    - Percentage rewards apply strictly to net_paid_paise (after cash discounts & Gold Coin redemption).
    - Fully discounted lines (net_paid_paise <= 0) earn 0 coins.
    """
    if not policy or not isinstance(policy, dict):
        return {
            "enabled": False,
            "reward_type": "NONE",
            "reward_mode": None,
            "estimated_coins": 0,
            "brand_share_coins": 0,
            "health_tribe_share_coins": 0,
            "funding_source": None,
            "summary_label": None,
        }

    reward_type = str(policy.get("reward_type") or "NONE").upper()
    if reward_type not in ("SILVER", "GOLD"):
        return {
            "enabled": False,
            "reward_type": "NONE",
            "reward_mode": None,
            "estimated_coins": 0,
            "brand_share_coins": 0,
            "health_tribe_share_coins": 0,
            "funding_source": None,
            "summary_label": None,
        }

    reward_mode = str(policy.get("reward_mode") or "FIXED").upper()
    funding_source = str(policy.get("funding_source") or "HEALTH_TRIBE").upper()
    brand_pct = policy.get("brand_contribution_pct")
    if brand_pct is None:
        brand_pct = 100.0 if funding_source == "BRAND" else 0.0
    max_cap = policy.get("max_reward_coins")
    max_cap_int = int(max_cap) if max_cap is not None and int(max_cap) > 0 else None

    qty = max(0, int(quantity))
    net_paise = max(0, int(net_paid_paise))
    spg = int(silver_per_gold or 0)
    ppg = int(paise_per_gold or 0)

    coins = 0
    if is_purchasable and qty > 0 and net_paise > 0 and spg > 0 and ppg > 0:
        if reward_mode == "FIXED":
            per_unit = max(0, int(policy.get("fixed_coins_per_unit") or 0))
            coins = per_unit * qty
        else:
            bps = max(0, int(policy.get("reward_bps") or 0))
            if reward_type == "GOLD":
                coins = (net_paise * bps) // (10000 * ppg)
            else:
                coins = (net_paise * bps * spg) // (10000 * ppg)
        if max_cap_int is not None:
            coins = min(coins, max_cap_int)
        coins = max(0, coins)

    brand_share, ht_share = _split_coins_by_funding(coins, brand_pct)
    coin_label = "Gold" if reward_type == "GOLD" else "Silver"
    unit_word = "Coin" if coins == 1 else "Coins"
    summary_label = f"Earn {coins} {coin_label} {unit_word}" if coins > 0 else None

    return {
        "enabled": True,
        "reward_type": reward_type,
        "reward_mode": reward_mode,
        "estimated_coins": coins,
        "brand_share_coins": brand_share,
        "health_tribe_share_coins": ht_share,
        "funding_source": funding_source,
        "brand_contribution_pct": float(brand_pct),
        "health_tribe_contribution_pct": float(
            policy.get("health_tribe_contribution_pct")
            if policy.get("health_tribe_contribution_pct") is not None
            else (100.0 - float(brand_pct))
        ),
        "max_reward_coins": max_cap_int,
        "summary_label": summary_label,
    }


def build_line_reward_snapshot(
    *,
    policy: Optional[dict[str, Any]],
    net_paid_paise: int,
    quantity: int,
    currency_cfg: dict[str, Any],
    is_purchasable: bool = True,
) -> Optional[dict[str, Any]]:
    """Build immutable reward policy & estimation snapshot for future checkout/order credit."""
    spg = int(currency_cfg.get("silver_per_gold") or 0)
    ppg = int(currency_cfg.get("paise_per_gold") or 0)
    calc = compute_line_purchase_reward(
        policy=policy,
        net_paid_paise=net_paid_paise,
        quantity=quantity,
        silver_per_gold=spg,
        paise_per_gold=ppg,
        is_purchasable=is_purchasable,
    )
    if not calc["enabled"] or calc["estimated_coins"] <= 0:
        return None
    return {
        "status": "PENDING_DELIVERY",
        "reward_type": calc["reward_type"],
        "reward_mode": calc["reward_mode"],
        "coins_to_credit": calc["estimated_coins"],
        "brand_share_coins": calc["brand_share_coins"],
        "health_tribe_share_coins": calc["health_tribe_share_coins"],
        "funding_source": calc["funding_source"],
        "brand_contribution_pct": calc["brand_contribution_pct"],
        "health_tribe_contribution_pct": calc["health_tribe_contribution_pct"],
        "net_paid_paise": max(0, int(net_paid_paise)),
        "quantity": max(0, int(quantity)),
        "currency_config_version": int(currency_cfg.get("version_number") or 1),
        "silver_per_gold": spg,
        "paise_per_gold": ppg,
        "policy_snapshot": dict(policy) if policy else None,
    }


def build_product_purchase_reward_summary(
    product_row: dict[str, Any],
    skus: list[dict[str, Any]],
    *,
    cfg: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """Compute Admin + Product Detail purchase reward summary and SKU-wise estimates."""
    curr_cfg = cfg if cfg is not None else get_active_currency_config()
    spg = int(curr_cfg.get("silver_per_gold") or 0)
    ppg = int(curr_cfg.get("paise_per_gold") or 0)
    currency_valid = spg > 0 and ppg > 0

    policy = product_row.get("purchase_reward_policy_json")
    if not isinstance(policy, dict) or str(policy.get("reward_type") or "NONE").upper() == "NONE":
        for s in skus:
            s["purchase_reward"] = None
        return {
            "reward_type": "NONE",
            "reward_mode": "FIXED",
            "fixed_coins_per_unit": 0,
            "reward_bps": 0,
            "max_reward_coins": None,
            "funding_source": "HEALTH_TRIBE",
            "brand_contribution_pct": 0.0,
            "health_tribe_contribution_pct": 100.0,
            "currency_valid": currency_valid,
            "currency_config_version": int(curr_cfg.get("version_number") or 1),
            "silver_per_gold": spg,
            "paise_per_gold": ppg,
            "min_estimated_coins": 0,
            "max_estimated_coins": 0,
            "sku_previews": [],
        }

    sku_previews: list[dict[str, Any]] = []
    coin_counts: list[int] = []
    for s in skus:
        selling = int(s.get("selling_price_paise") or 0)
        calc = compute_line_purchase_reward(
            policy=policy,
            net_paid_paise=selling,
            quantity=1,
            silver_per_gold=spg,
            paise_per_gold=ppg,
            is_purchasable=selling > 0,
        )
        sku_reward = (
            {
                "reward_type": calc["reward_type"],
                "reward_mode": calc["reward_mode"],
                "estimated_coins": calc["estimated_coins"],
                "brand_share_coins": calc["brand_share_coins"],
                "health_tribe_share_coins": calc["health_tribe_share_coins"],
                "funding_source": calc["funding_source"],
                "max_reward_coins": calc["max_reward_coins"],
                "summary_label": calc["summary_label"],
            }
            if calc["estimated_coins"] > 0
            else None
        )
        s["purchase_reward"] = sku_reward
        coin_counts.append(calc["estimated_coins"])
        sku_previews.append(
            {
                "sku_id": str(s.get("sku_id") or s.get("id") or ""),
                "sku_code": s.get("sku_code"),
                "variant_name": s.get("variant_name"),
                "selling_price_paise": selling,
                "reward_type": calc["reward_type"],
                "estimated_coins": calc["estimated_coins"],
                "brand_share_coins": calc["brand_share_coins"],
                "health_tribe_share_coins": calc["health_tribe_share_coins"],
            }
        )

    brand_pct = float(
        policy.get("brand_contribution_pct")
        if policy.get("brand_contribution_pct") is not None
        else (100.0 if str(policy.get("funding_source") or "").upper() == "BRAND" else 0.0)
    )
    ht_pct = float(
        policy.get("health_tribe_contribution_pct")
        if policy.get("health_tribe_contribution_pct") is not None
        else (100.0 - brand_pct)
    )
    return {
        "reward_type": str(policy.get("reward_type")).upper(),
        "reward_mode": str(policy.get("reward_mode") or "FIXED").upper(),
        "fixed_coins_per_unit": int(policy.get("fixed_coins_per_unit") or 0),
        "reward_bps": int(policy.get("reward_bps") or 0),
        "max_reward_coins": (
            int(policy["max_reward_coins"]) if policy.get("max_reward_coins") is not None else None
        ),
        "funding_source": str(policy.get("funding_source") or "HEALTH_TRIBE").upper(),
        "brand_contribution_pct": brand_pct,
        "health_tribe_contribution_pct": ht_pct,
        "currency_valid": currency_valid,
        "currency_config_version": int(curr_cfg.get("version_number") or 1),
        "silver_per_gold": spg,
        "paise_per_gold": ppg,
        "min_estimated_coins": min(coin_counts) if coin_counts else 0,
        "max_estimated_coins": max(coin_counts) if coin_counts else 0,
        "sku_previews": sku_previews,
    }


def apply_product_purchase_reward_in_cur(
    cur,
    *,
    product_row: dict[str, Any],
    admin_id: str,
    config: Optional[dict[str, Any]],
    reason: Optional[str] = None,
    write_audit_fn: Optional[Callable[..., None]] = None,
) -> dict[str, Any]:
    norm = normalize_purchase_reward_config(config)
    product_id = str(product_row["id"])
    old_policy = product_row.get("purchase_reward_policy_json")

    cur.execute(
        """
        UPDATE public.commerce_products
           SET purchase_reward_policy_json = %s::jsonb,
               updated_by = %s::uuid,
               version = version + 1,
               updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (json.dumps(norm) if norm is not None else None, admin_id, product_id),
    )
    updated_product = dict(cur.fetchone())

    if write_audit_fn is not None:
        write_audit_fn(
            cur,
            entity_type="PRODUCT",
            entity_id=product_id,
            actor_user_id=admin_id,
            action="UPDATE",
            old_values={"purchase_reward_policy": old_policy},
            new_values={"purchase_reward_policy": norm},
            reason=reason or "Updated product purchase reward policy",
        )
    return updated_product


def update_product_purchase_reward(
    product_id: str,
    admin_id: str,
    *,
    config: Optional[dict[str, Any]],
    reason: Optional[str] = None,
) -> dict[str, Any]:
    """Admin edit/disable purchase reward policy without mutating existing order snapshots."""
    from repositories.commerce_company import _write_audit

    norm = normalize_purchase_reward_config(config)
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

                updated = apply_product_purchase_reward_in_cur(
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
                           l.selling_price_paise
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
                summary = build_product_purchase_reward_summary(updated, skus, cfg=cfg)
                out = _serialize(updated)
                out["purchase_reward"] = summary
                return out
    finally:
        conn.close()
