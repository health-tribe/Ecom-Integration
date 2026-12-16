"""PostgreSQL repository for Phase 2B — Cart & Checkout."""
from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import json
import logging
from typing import Any, Optional
import uuid

import psycopg2
from psycopg2.extras import RealDictCursor

from repositories.commerce_addresses import get_user_address_snapshot
from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceError,
    CommerceNotFound,
    CommerceValidationError,
    _ACTIVE_CATEGORY_TREE_CTE,
    _ELIGIBLE_LISTING_WHERE,
    _serialize,
)
from repositories.commerce_inventory import (
    _expire_stale_reservations_in_cur,
    release_reservation,
    reserve_stock,
)
from repositories.profiles import _get_connection
from services import commerce_coin_redemption as coin_svc
from services import commerce_delivery_policy as dp_svc
from services import commerce_offers as offer_svc
from services import commerce_purchase_rewards as pr_svc
from services.wallet_service import get_active_currency_config

logger = logging.getLogger("healthtribe.commerce")


_CART_ENRICHED_SELECT = (
    _ACTIVE_CATEGORY_TREE_CTE
    + f"""
SELECT
    ci.id::text AS id,
    ci.user_id::text AS user_id,
    ci.listing_id::text AS listing_id,
    ci.sku_id::text AS sku_id,
    ci.quantity,
    ci.use_gold_coins,
    ci.created_at,
    ci.updated_at,
    l.sku_id::text AS listing_sku_id,
    l.seller_id::text AS seller_id,
    l.mrp_paise,
    l.selling_price_paise,
    l.currency,
    l.listing_status,
    l.is_coin_redeemable AS listing_is_coin_redeemable,
    l.max_coin_redemption_silver,
    l.fulfilment_mode,
    l.lead_time_hours,
    sel.display_name AS seller_name,
    sel.status AS seller_status,
    sel.delivery_policy_json AS seller_delivery_policy_json,
    s.sku_code,
    s.variant_name,
    s.variant_attributes_json,
    s.status AS sku_status,
    p.id::text AS product_id,
    p.brand_id::text AS brand_id,
    b.name AS brand_name,
    p.slug AS product_slug,
    p.name AS product_name,
    p.status AS product_status,
    p.tax_rate_bps,
    p.hsn_sac_code,
    p.is_coin_redeemable AS product_is_coin_redeemable,
    p.allowed_coin_type,
    p.max_coin_discount_bps,
    p.max_coin_redemption_silver AS product_max_coin_redemption_silver,
    p.purchase_reward_policy_json,
    p.delivery_policy_json AS product_delivery_policy_json,
    GREATEST(0, COALESCE(inv.on_hand - inv.reserved, 0))::int AS available_stock,
    pm.storage_key AS primary_media_storage_key,
    (l.sku_id = ci.sku_id AND {_ELIGIBLE_LISTING_WHERE}) AS is_eligible
  FROM public.commerce_cart_items ci
  JOIN public.commerce_seller_listings l ON l.id = ci.listing_id
  JOIN public.commerce_sellers sel ON sel.id = l.seller_id
  JOIN public.commerce_skus s ON s.id = ci.sku_id
  JOIN public.commerce_products p ON p.id = s.product_id
  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
  LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
  LEFT JOIN LATERAL (
      SELECT m.storage_key
        FROM public.commerce_product_media m
       WHERE m.product_id = p.id AND m.media_type = 'IMAGE'
       ORDER BY m.is_primary DESC, m.display_order ASC, m.created_at ASC, m.id ASC
       LIMIT 1
  ) pm ON true
 WHERE ci.user_id = %s::uuid
"""
)


def _coin_type_allowed(allowed_coin_type: Optional[str], coin_type: str) -> bool:
    if not allowed_coin_type:
        return False
    return allowed_coin_type == "BOTH" or allowed_coin_type == coin_type


def _format_cart_line(
    row: dict[str, Any],
    *,
    silver_per_gold: int,
    paise_per_gold: int,
    delivery_policy: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    qty = int(row["quantity"])
    unit_price = int(row["selling_price_paise"])
    available_stock = max(0, int(row["available_stock"]))
    line_subtotal = unit_price * qty
    is_eligible = bool(row["is_eligible"])
    ineligible_reason: Optional[str] = None
    if not is_eligible:
        ineligible_reason = "Item is currently unavailable"
    elif available_stock <= 0:
        ineligible_reason = "Out of stock"
    elif qty > available_stock:
        ineligible_reason = f"Only {available_stock} left in stock"
    line_redeemable = bool(row["product_is_coin_redeemable"]) and bool(row["listing_is_coin_redeemable"])
    out = _serialize(row)
    primary_media_url = (
        f"/api/commerce/media/file/{row['primary_media_storage_key']}"
        if row.get("primary_media_storage_key")
        else None
    )
    return {
        "id": out["id"],
        "listing_id": out["listing_id"],
        "sku_id": out["sku_id"],
        "product_id": out["product_id"],
        "product_slug": out["product_slug"],
        "product_name": out["product_name"],
        "sku_code": out["sku_code"],
        "variant_name": out["variant_name"],
        "variant_attributes_json": out["variant_attributes_json"],
        "primary_media_url": primary_media_url,
        "seller_id": out["seller_id"],
        "seller_name": out["seller_name"],
        "fulfilment_mode": out.get("fulfilment_mode"),
        "delivery_policy": delivery_policy,
        "currency": out["currency"],
        "mrp_paise": int(row["mrp_paise"]),
        "selling_price_paise": unit_price,
        "quantity": qty,
        "available_stock": available_stock,
        "is_eligible": is_eligible,
        "ineligible_reason": ineligible_reason,
        "is_coin_redeemable": line_redeemable,
        "allowed_coin_type": row["allowed_coin_type"],
        "use_gold_coins": bool(row.get("use_gold_coins")),
        "line_subtotal_paise": line_subtotal,
        "cash_discount_paise": 0,
        "net_line_paise": line_subtotal,
        "coin_discount_paise": 0,
        "redeemable_gc": 0,
        "redeemed_gc": 0,
        "gc_applied_paise": 0,
        "gc_reason": None,
        "created_at": out["created_at"],
        "updated_at": out["updated_at"],
    }


def _format_checkout(
    row: dict[str, Any],
    *,
    now: Optional[datetime] = None,
    order_id: Optional[str] = None,
) -> dict[str, Any]:
    out = _serialize(row)
    out["subtotal_paise"] = int(row["subtotal_paise"])
    out["mrp_total_paise"] = int(row.get("mrp_total_paise") or 0)
    out["mrp_savings_paise"] = int(row.get("mrp_savings_paise") or 0)
    out["coupon_discount_paise"] = int(row.get("coupon_discount_paise") or 0)
    out["automatic_discount_paise"] = int(row.get("automatic_discount_paise") or 0)
    out["coin_discount_paise"] = int(row["coin_discount_paise"])
    out["delivery_fee_paise"] = int(row.get("delivery_fee_paise") or 0)
    out["delivery_original_fee_paise"] = int(row.get("delivery_original_fee_paise") or 0)
    out["delivery_saving_paise"] = int(row.get("delivery_saving_paise") or 0)
    out["platform_fee_paise"] = int(row.get("platform_fee_paise") or 0)
    out["payable_paise"] = int(row["payable_paise"])
    out["coins_debited"] = int(row["coins_debited"])
    out["coins_held"] = int(row.get("coins_held") or 0)
    out["coin_hold_status"] = row.get("coin_hold_status") or "NONE"
    out["coupon_hold_status"] = row.get("coupon_hold_status") or "NONE"
    out["payment_status"] = row.get("payment_status") or "NOT_STARTED"
    out["payment_provider"] = row.get("payment_provider")
    out["payment_order_id"] = row.get("payment_order_id")
    out["payment_failure_reason"] = row.get("payment_failure_reason")
    out["currency_config_version"] = (
        int(row["currency_config_version"]) if row.get("currency_config_version") is not None else None
    )
    out["quote_hash"] = row.get("quote_hash")
    if order_id is not None:
        out["order_id"] = str(order_id)

    ref_now = now or datetime.now(timezone.utc)
    exp_raw = row.get("expires_at")
    remaining_seconds = 0
    if row.get("status") == "PENDING_PAYMENT" and isinstance(exp_raw, datetime):
        exp_utc = exp_raw if exp_raw.tzinfo is not None else exp_raw.replace(tzinfo=timezone.utc)
        remaining_seconds = max(0, int((exp_utc - ref_now).total_seconds()))
    out["remaining_seconds"] = remaining_seconds
    out["server_time"] = ref_now.isoformat()

    snapshot = out.get("items_snapshot_json")
    snap = snapshot if isinstance(snapshot, dict) else {}
    out["payment_order"] = snap.get("payment_order")
    if not out["payment_order_id"] and isinstance(out["payment_order"], dict):
        out["payment_order_id"] = out["payment_order"].get("order_id")
    out["delivery_address_snapshot"] = row.get("delivery_address_snapshot_json")
    out["items"] = snap.get("items") or []
    out["bill"] = snap.get("bill") or []
    out["savings"] = snap.get("savings") or []
    out["gross_savings_paise"] = int(snap.get("gross_savings_paise") or 0)
    out["gc_redeemed"] = int(snap.get("gc_redeemed") or snap.get("coins_planned") or 0)
    out["applied_coupon"] = snap.get("applied_coupon")
    out["applied_automatic_discounts"] = snap.get("applied_automatic_discounts") or []
    out["discount_breakdown"] = snap.get("discount_breakdown")
    out["fulfilment_groups"] = snap.get("fulfilment_groups") or []
    out["estimated_rewards"] = snap.get("purchase_reward_summary") or {
        "silver_coins": 0,
        "gold_coins": 0,
        "has_rewards": False,
    }
    return out


def _compute_quote_hash(
    *,
    cfg: dict[str, Any],
    items: list[dict[str, Any]],
    subtotal_paise: int,
    mrp_total_paise: int,
    coupon_discount_paise: int,
    automatic_discount_paise: int,
    applied_coupon: Optional[dict[str, Any]],
    applied_autos: list[dict[str, Any]],
    gc_redeemed: int,
    gc_discount_paise: int,
    delivery_fee_paise: int,
    platform_fee_paise: int,
    payable_paise: int,
    est_silver_total: int,
    est_gold_total: int,
) -> str:
    payload = {
        "currency_config_version": int(cfg["version_number"]),
        "subtotal_paise": subtotal_paise,
        "mrp_total_paise": mrp_total_paise,
        "coupon_discount_paise": coupon_discount_paise,
        "automatic_discount_paise": automatic_discount_paise,
        "applied_coupon_id": str(applied_coupon["id"]) if applied_coupon else None,
        "applied_automatic_ids": [str(a["id"]) for a in applied_autos],
        "gc_redeemed": gc_redeemed,
        "gc_discount_paise": gc_discount_paise,
        "delivery_fee_paise": delivery_fee_paise,
        "platform_fee_paise": platform_fee_paise,
        "payable_paise": payable_paise,
        "estimated_silver_reward": est_silver_total,
        "estimated_gold_reward": est_gold_total,
        "items": [
            {
                "listing_id": str(i["listing_id"]),
                "sku_id": str(i["sku_id"]),
                "quantity": int(i["quantity"]),
                "mrp_paise": int(i["mrp_paise"]),
                "selling_price_paise": int(i["selling_price_paise"]),
                "cash_discount_paise": int(i["cash_discount_paise"]),
                "redeemed_gc": int(i["redeemed_gc"]),
                "gc_applied_paise": int(i["gc_applied_paise"]),
                "is_eligible": bool(i["is_eligible"]),
                "reward_type": i["purchase_reward"]["reward_type"] if i.get("purchase_reward") else None,
                "reward_coins": int(i["purchase_reward"]["estimated_coins"]) if i.get("purchase_reward") else 0,
            }
            for i in items
        ],
    }
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def _compute_cart_state_in_cur(
    cur,
    user_id: str,
    *,
    clear_invalid_coupon: bool = True,
) -> dict[str, Any]:
    """Single authoritative calculation pipeline shared by Cart and Checkout."""
    cfg = get_active_currency_config(cur=cur)
    curr_valid, silver_per_gold, paise_per_gold, curr_reason = (
        coin_svc.validate_currency_for_gold_redemption(cfg)
    )
    wallet_status = coin_svc.get_user_gold_wallet_status(cur, user_id)
    wallet_gold_balance = int(wallet_status["available_gold"]) if wallet_status["valid"] else 0
    wallet_coin_eligible = bool(curr_valid and wallet_status["valid"])
    coin_disabled_reason = (
        None
        if wallet_coin_eligible
        else (curr_reason if not curr_valid else wallet_status["reason"])
    )

    cur.execute(_CART_ENRICHED_SELECT + " ORDER BY ci.created_at ASC, ci.id ASC", (user_id,))
    rows = [dict(r) for r in cur.fetchall()]
    fee_calc = dp_svc.calculate_cart_delivery_and_fees_in_cur(cur, rows)
    line_policies = fee_calc["line_policies"]

    # Evaluate coupon and automatic cash discounts BEFORE Gold Coin redemption
    offer_eval = offer_svc.evaluate_cart_offers_in_cur(
        cur, user_id=user_id, cart_rows=rows, clear_invalid_coupon=clear_invalid_coupon
    )
    line_cash_discounts = offer_eval["line_cash_discounts"]
    line_remaining_paise = offer_eval["line_remaining_paise"]

    items = [
        _format_cart_line(
            r,
            silver_per_gold=silver_per_gold or coin_svc.EXPECTED_SILVER_PER_GOLD,
            paise_per_gold=paise_per_gold or coin_svc.EXPECTED_PAISE_PER_GOLD,
            delivery_policy=line_policies.get(str(r["id"])),
        )
        for r in rows
    ]
    for item, cash_disc, rem_paise in zip(items, line_cash_discounts, line_remaining_paise):
        item["cash_discount_paise"] = int(cash_disc)
        item["net_line_paise"] = int(rem_paise)

    # Calculate per-line Gold Coin caps AFTER coupon/automatic discounts
    line_base_coin_eligible: list[bool] = []
    line_raw_max_gc: list[int] = []
    for idx, (r, item) in enumerate(zip(rows, items)):
        line_ok = (
            item["is_eligible"]
            and item["available_stock"] >= item["quantity"]
            and bool(r.get("product_is_coin_redeemable"))
            and bool(r.get("listing_is_coin_redeemable"))
            and _coin_type_allowed(r.get("allowed_coin_type"), "GOLD")
        )
        if not line_ok:
            line_base_coin_eligible.append(False)
            line_raw_max_gc.append(0)
            continue
        fixed_silver = int(
            r.get("max_coin_redemption_silver")
            or r.get("product_max_coin_redemption_silver")
            or 0
        )
        base_gc, _bp0, _ep0 = coin_svc.compute_sku_gold_benefit(
            selling_price_paise=int(r["selling_price_paise"]),
            is_coin_redeemable=True,
            allowed_coin_type=r.get("allowed_coin_type"),
            max_coin_discount_bps=int(r.get("max_coin_discount_bps") or 0),
            max_coin_redemption_silver=fixed_silver,
            quantity=int(r["quantity"]),
            currency_valid=True,
            silver_per_gold=silver_per_gold or coin_svc.EXPECTED_SILVER_PER_GOLD,
            paise_per_gold=paise_per_gold or coin_svc.EXPECTED_PAISE_PER_GOLD,
        )
        line_base_coin_eligible.append(base_gc > 0)
        if not offer_eval["coins_allowed"] or line_remaining_paise[idx] <= 0:
            line_raw_max_gc.append(0)
            continue
        max_gc_unit, _bp, _ep = coin_svc.compute_sku_gold_benefit(
            selling_price_paise=int(r["selling_price_paise"]),
            is_coin_redeemable=True,
            allowed_coin_type=r.get("allowed_coin_type"),
            max_coin_discount_bps=int(r.get("max_coin_discount_bps") or 0),
            max_coin_redemption_silver=fixed_silver,
            quantity=int(r["quantity"]),
            currency_valid=True,
            silver_per_gold=silver_per_gold or coin_svc.EXPECTED_SILVER_PER_GOLD,
            paise_per_gold=paise_per_gold or coin_svc.EXPECTED_PAISE_PER_GOLD,
            eligible_subtotal_paise=line_remaining_paise[idx],
        )
        line_raw_max_gc.append(max_gc_unit)

    if not offer_eval["coins_allowed"]:
        wallet_coin_eligible = False
        coin_disabled_reason = offer_eval["coins_blocked_reason"]
        for item, was_coin_ok in zip(items, line_base_coin_eligible):
            item["use_gold_coins"] = False
            item["redeemable_gc"] = 0
            item["redeemed_gc"] = 0
            item["gc_applied_paise"] = 0
            item["coin_discount_paise"] = 0
            item["gc_reason"] = coin_disabled_reason if was_coin_ok else None
    elif not wallet_coin_eligible:
        for item, max_gc in zip(items, line_raw_max_gc):
            item["use_gold_coins"] = False
            item["redeemable_gc"] = 0
            item["redeemed_gc"] = 0
            item["gc_applied_paise"] = 0
            item["coin_discount_paise"] = 0
            item["gc_reason"] = coin_disabled_reason if max_gc > 0 else None
    elif wallet_gold_balance <= 0:
        for item, max_gc in zip(items, line_raw_max_gc):
            item["use_gold_coins"] = False
            item["redeemable_gc"] = 0
            item["redeemed_gc"] = 0
            item["gc_applied_paise"] = 0
            item["coin_discount_paise"] = 0
            item["gc_reason"] = "No Gold Coins available" if max_gc > 0 else None
    else:
        remaining_wallet = wallet_gold_balance
        for r, item, max_gc in zip(rows, items, line_raw_max_gc):
            if max_gc <= 0:
                item["use_gold_coins"] = False
                item["redeemable_gc"] = 0
                item["redeemed_gc"] = 0
                item["gc_applied_paise"] = 0
                item["coin_discount_paise"] = 0
                item["gc_reason"] = None
                continue
            if bool(r.get("use_gold_coins")):
                applied_gc = min(max_gc, remaining_wallet)
                remaining_wallet -= applied_gc
                applied_paise = applied_gc * paise_per_gold
                item["redeemed_gc"] = applied_gc
                item["gc_applied_paise"] = applied_paise
                item["coin_discount_paise"] = applied_paise
                item["redeemable_gc"] = max_gc if applied_gc > 0 else 0
                item["gc_reason"] = (
                    None
                    if applied_gc > 0
                    else "All available Gold Coins applied to other items"
                )
        for r, item, max_gc in zip(rows, items, line_raw_max_gc):
            if max_gc <= 0 or bool(r.get("use_gold_coins")):
                continue
            if remaining_wallet > 0:
                item["redeemable_gc"] = min(max_gc, remaining_wallet)
                item["gc_reason"] = None
            else:
                item["redeemable_gc"] = 0
                item["gc_reason"] = "Available Gold Coins applied to other items"

    subtotal_paise = sum(i["line_subtotal_paise"] for i in items)
    mrp_total_paise = sum(int(i["mrp_paise"]) * int(i["quantity"]) for i in items)
    mrp_savings_paise = max(0, mrp_total_paise - subtotal_paise)
    coupon_discount_paise = int(offer_eval["coupon_discount_paise"])
    automatic_discount_paise = int(offer_eval["automatic_discount_paise"])
    total_discount_paise = int(offer_eval["total_discount_paise"])
    after_discounts_paise = max(0, subtotal_paise - total_discount_paise)

    delivery_fee_paise = int(fee_calc["delivery_fee_paise"])
    delivery_original_fee_paise = int(fee_calc["delivery_original_fee_paise"])
    delivery_saving_paise = int(fee_calc["delivery_saving_paise"])
    platform_fee_paise = int(fee_calc["platform_fee_paise"])
    gc_redeemed = sum(i["redeemed_gc"] for i in items)
    gc_discount_paise = min(after_discounts_paise, sum(i["gc_applied_paise"] for i in items))

    est_silver_total = 0
    est_gold_total = 0
    brand_silver_total = 0
    ht_silver_total = 0
    brand_gold_total = 0
    ht_gold_total = 0
    for idx, (r, item) in enumerate(zip(rows, items)):
        purchasable = item["is_eligible"] and item["available_stock"] >= item["quantity"]
        net_paid_line = (
            max(0, int(line_remaining_paise[idx]) - int(item["gc_applied_paise"]))
            if purchasable
            else 0
        )
        reward_calc = pr_svc.compute_line_purchase_reward(
            policy=r.get("purchase_reward_policy_json"),
            net_paid_paise=net_paid_line,
            quantity=int(item["quantity"]),
            silver_per_gold=silver_per_gold,
            paise_per_gold=paise_per_gold,
            is_purchasable=purchasable,
        )
        reward_snap = pr_svc.build_line_reward_snapshot(
            policy=r.get("purchase_reward_policy_json"),
            net_paid_paise=net_paid_line,
            quantity=int(item["quantity"]),
            currency_cfg=cfg,
            is_purchasable=purchasable,
        )
        item["purchase_reward"] = (
            {
                "reward_type": reward_calc["reward_type"],
                "reward_mode": reward_calc["reward_mode"],
                "estimated_coins": reward_calc["estimated_coins"],
                "funding_source": reward_calc["funding_source"],
                "brand_share_coins": reward_calc["brand_share_coins"],
                "health_tribe_share_coins": reward_calc["health_tribe_share_coins"],
                "summary_label": reward_calc["summary_label"],
            }
            if reward_calc["enabled"] and reward_calc["estimated_coins"] > 0
            else None
        )
        item["reward_snapshot"] = reward_snap
        if reward_calc["reward_type"] == "SILVER" and reward_calc["estimated_coins"] > 0:
            est_silver_total += reward_calc["estimated_coins"]
            brand_silver_total += reward_calc["brand_share_coins"]
            ht_silver_total += reward_calc["health_tribe_share_coins"]
        elif reward_calc["reward_type"] == "GOLD" and reward_calc["estimated_coins"] > 0:
            est_gold_total += reward_calc["estimated_coins"]
            brand_gold_total += reward_calc["brand_share_coins"]
            ht_gold_total += reward_calc["health_tribe_share_coins"]

    gross_savings_paise = (
        mrp_savings_paise
        + total_discount_paise
        + delivery_saving_paise
        + gc_discount_paise
    )
    payable_paise = (
        max(0, after_discounts_paise - gc_discount_paise)
        + delivery_fee_paise
        + platform_fee_paise
    )

    applied_coupon = offer_eval["applied_coupon"]
    applied_autos = offer_eval["applied_automatic_discounts"]

    bill: list[dict[str, Any]] = []
    if items:
        bill.append({"label": "Item total", "paise": subtotal_paise})
        if coupon_discount_paise > 0 and applied_coupon:
            bill.append(
                {
                    "label": f"Coupon ({applied_coupon['code']})",
                    "paise": -coupon_discount_paise,
                }
            )
        for auto_item in applied_autos:
            if auto_item["discount_paise"] > 0:
                bill.append(
                    {
                        "label": f"Extra discount ({auto_item['title']})",
                        "paise": -int(auto_item["discount_paise"]),
                    }
                )
        if gc_discount_paise > 0:
            bill.append({"label": f"Gold Coins ({gc_redeemed} GC)", "paise": -gc_discount_paise})
        delivery_row: dict[str, Any] = {
            "label": "Delivery fee",
            "paise": delivery_fee_paise,
        }
        if delivery_original_fee_paise > delivery_fee_paise:
            delivery_row["original_paise"] = delivery_original_fee_paise
        bill.append(delivery_row)
        if platform_fee_paise > 0:
            bill.append({"label": "Platform fee", "paise": platform_fee_paise})

    savings: list[dict[str, Any]] = []
    if mrp_savings_paise > 0:
        savings.append({"label": "Saving on MRP", "paise": mrp_savings_paise})
    if coupon_discount_paise > 0 and applied_coupon:
        savings.append(
            {
                "label": f"Coupon ({applied_coupon['code']})",
                "paise": coupon_discount_paise,
            }
        )
    if automatic_discount_paise > 0:
        savings.append(
            {"label": "Extra automatic discount", "paise": automatic_discount_paise}
        )
    if delivery_saving_paise > 0:
        savings.append({"label": "Free delivery saving", "paise": delivery_saving_paise})
    if gc_discount_paise > 0:
        savings.append({"label": "Gold Coin redemption", "paise": gc_discount_paise})

    estimated_coin_discount_paise = (
        min(
            after_discounts_paise,
            sum(min(max_gc, wallet_gold_balance) * paise_per_gold for max_gc in line_raw_max_gc),
        )
        if (wallet_coin_eligible and offer_eval["coins_allowed"])
        else 0
    )
    estimated_payable_paise = (
        max(
            0,
            max(0, after_discounts_paise - min(after_discounts_paise, wallet_gold_balance * paise_per_gold))
            + delivery_fee_paise
            + platform_fee_paise,
        )
        if (wallet_coin_eligible and offer_eval["coins_allowed"])
        else payable_paise
    )
    all_eligible = (
        all(i["is_eligible"] and i["available_stock"] >= i["quantity"] for i in items)
        if items
        else True
    )
    quote_hash = _compute_quote_hash(
        cfg=cfg,
        items=items,
        subtotal_paise=subtotal_paise,
        mrp_total_paise=mrp_total_paise,
        coupon_discount_paise=coupon_discount_paise,
        automatic_discount_paise=automatic_discount_paise,
        applied_coupon=applied_coupon,
        applied_autos=applied_autos,
        gc_redeemed=gc_redeemed,
        gc_discount_paise=gc_discount_paise,
        delivery_fee_paise=delivery_fee_paise,
        platform_fee_paise=platform_fee_paise,
        payable_paise=payable_paise,
        est_silver_total=est_silver_total,
        est_gold_total=est_gold_total,
    )
    estimated_rewards = {
        "silver_coins": est_silver_total,
        "gold_coins": est_gold_total,
        "has_rewards": (est_silver_total > 0 or est_gold_total > 0),
        "brand_silver_coins": brand_silver_total,
        "health_tribe_silver_coins": ht_silver_total,
        "brand_gold_coins": brand_gold_total,
        "health_tribe_gold_coins": ht_gold_total,
    }
    response = {
        "items": items,
        "item_count": len(items),
        "total_quantity": sum(i["quantity"] for i in items),
        "all_eligible": all_eligible,
        "can_checkout": bool(items) and all_eligible,
        "quote_hash": quote_hash,
        "subtotal_paise": subtotal_paise,
        "mrp_total_paise": mrp_total_paise,
        "mrp_savings_paise": mrp_savings_paise,
        "coupon_discount_paise": coupon_discount_paise,
        "automatic_discount_paise": automatic_discount_paise,
        "total_discount_paise": total_discount_paise,
        "applied_coupon": applied_coupon,
        "applied_automatic_discounts": applied_autos,
        "available_coupons": offer_eval["available_coupons"],
        "automatic_offers": offer_eval["automatic_offers"],
        "discount_breakdown": {
            "coupon": applied_coupon,
            "automatic_discounts": applied_autos,
            "funding_summary": offer_eval["funding_summary"],
        },
        "notices": offer_eval["notices"],
        "can_enter_coupon": bool(items),
        "delivery_fee_paise": delivery_fee_paise,
        "delivery_original_fee_paise": delivery_original_fee_paise,
        "delivery_saving_paise": delivery_saving_paise,
        "platform_fee_paise": platform_fee_paise,
        "gross_savings_paise": gross_savings_paise,
        "fulfilment_groups": fee_calc["groups"],
        "payable_paise": payable_paise,
        "bill": bill,
        "savings": savings,
        "wallet_gold_balance": wallet_gold_balance,
        "wallet_storage_version": wallet_status["wallet_storage_version"],
        "wallet_coin_eligible": wallet_coin_eligible,
        "coin_redemption_disabled_reason": coin_disabled_reason,
        "gc_redeemed": gc_redeemed,
        "gc_discount_paise": gc_discount_paise,
        "estimated_rewards": estimated_rewards,
        "estimated_coin_discount_paise": estimated_coin_discount_paise,
        "estimated_payable_paise": estimated_payable_paise,
        "currency": "INR",
        "currency_config_version": int(cfg["version_number"]),
        "silver_per_gold": silver_per_gold,
        "paise_per_gold": paise_per_gold,
    }
    return {
        "response": response,
        "rows": rows,
        "items": items,
        "cfg": cfg,
        "silver_per_gold": silver_per_gold,
        "paise_per_gold": paise_per_gold,
        "wallet_status": wallet_status,
        "wallet_coin_eligible": wallet_coin_eligible,
        "wallet_gold_balance": wallet_gold_balance,
        "offer_eval": offer_eval,
        "fee_calc": fee_calc,
        "payable_paise": payable_paise,
        "quote_hash": quote_hash,
        "estimated_rewards": estimated_rewards,
    }


def get_cart(user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                return _compute_cart_state_in_cur(cur, user_id, clear_invalid_coupon=True)["response"]
    finally:
        conn.close()


def _validate_cart_listing_stock_in_cur(
    cur,
    listing_id: str,
    sku_id: str,
    quantity: int,
) -> None:
    """Validate listing/SKU eligibility and available stock without reserving or deducting inventory."""
    cur.execute(
        _ACTIVE_CATEGORY_TREE_CTE
        + f"""
        SELECT
            l.id::text AS id,
            l.sku_id::text AS sku_id,
            GREATEST(0, COALESCE(inv.on_hand - inv.reserved, 0))::int AS available_stock,
            ({_ELIGIBLE_LISTING_WHERE}) AS is_eligible
          FROM public.commerce_seller_listings l
          JOIN public.commerce_sellers sel ON sel.id = l.seller_id
          JOIN public.commerce_skus s ON s.id = l.sku_id
          JOIN public.commerce_products p ON p.id = s.product_id
          LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
          LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
         WHERE l.id = %s::uuid AND l.deleted_at IS NULL
        """,
        (listing_id,),
    )
    listing = cur.fetchone()
    if not listing:
        raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
    if str(listing["sku_id"]) != str(sku_id):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "sku_id does not match the specified listing",
        )
    if not bool(listing["is_eligible"]):
        raise CommerceConflict(
            "COMMERCE_CART_ITEM_INELIGIBLE",
            "This item is currently unavailable for purchase",
        )
    available_stock = max(0, int(listing["available_stock"]))
    if available_stock <= 0:
        raise CommerceConflict(
            "COMMERCE_INSUFFICIENT_STOCK",
            "This item is currently out of stock",
        )
    if int(quantity) > available_stock:
        raise CommerceConflict(
            "COMMERCE_INSUFFICIENT_STOCK",
            f"Only {available_stock} unit(s) available in stock",
        )


def _assert_can_enable_gold_coins_in_cur(
    cur,
    *,
    user_id: str,
    listing_id: str,
) -> None:
    cfg = get_active_currency_config(cur=cur)
    curr_valid, spg, ppg, curr_reason = coin_svc.validate_currency_for_gold_redemption(cfg)
    if not curr_valid:
        raise CommerceConflict(
            "COMMERCE_CURRENCY_INVALID",
            curr_reason or "Gold Coin redemption unavailable due to currency configuration",
        )
    wallet_status = coin_svc.get_user_gold_wallet_status(cur, user_id)
    if not wallet_status["valid"]:
        raise CommerceConflict(
            "COMMERCE_WALLET_NOT_ELIGIBLE",
            wallet_status["reason"] or "Gold Coin wallet requires migration",
        )
    if int(wallet_status["available_gold"]) <= 0:
        raise CommerceConflict(
            "COMMERCE_INSUFFICIENT_GOLD_COINS",
            "No Gold Coins available in your wallet",
        )
    cur.execute(_CART_ENRICHED_SELECT + " ORDER BY ci.created_at ASC, ci.id ASC", (user_id,))
    cart_rows = [dict(r) for r in cur.fetchall()]
    offer_eval = offer_svc.evaluate_cart_offers_in_cur(
        cur, user_id=user_id, cart_rows=cart_rows, clear_invalid_coupon=False
    )
    if not offer_eval["coins_allowed"]:
        raise CommerceConflict(
            "COMMERCE_COUPON_COIN_CONFLICT",
            offer_eval["coins_blocked_reason"]
            or "Gold Coins cannot be combined with the active offer",
        )
    for cr, rem in zip(cart_rows, offer_eval["line_remaining_paise"]):
        if str(cr["listing_id"]) == str(listing_id) and rem <= 0:
            raise CommerceConflict(
                "COMMERCE_COUPON_COIN_CONFLICT",
                "No eligible item amount remaining for Gold Coins after discount",
            )
    cur.execute(
        """
        SELECT l.is_coin_redeemable AS listing_redeemable,
               l.max_coin_redemption_silver,
               l.selling_price_paise,
               p.is_coin_redeemable AS product_redeemable,
               p.allowed_coin_type,
               p.max_coin_discount_bps,
               p.max_coin_redemption_silver AS product_silver
          FROM public.commerce_seller_listings l
          JOIN public.commerce_skus s ON s.id = l.sku_id
          JOIN public.commerce_products p ON p.id = s.product_id
         WHERE l.id = %s::uuid AND l.deleted_at IS NULL
        """,
        (listing_id,),
    )
    row = cur.fetchone()
    if not row:
        raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
    max_gc, _bp, _ep = coin_svc.compute_sku_gold_benefit(
        selling_price_paise=int(row["selling_price_paise"] or 0),
        is_coin_redeemable=bool(row["product_redeemable"]) and bool(row["listing_redeemable"]),
        allowed_coin_type=row["allowed_coin_type"],
        max_coin_discount_bps=int(row["max_coin_discount_bps"] or 0),
        max_coin_redemption_silver=int(row["max_coin_redemption_silver"] or row["product_silver"] or 0),
        quantity=1,
        currency_valid=curr_valid,
        silver_per_gold=spg,
        paise_per_gold=ppg,
    )
    if max_gc <= 0:
        raise CommerceValidationError(
            "COMMERCE_COIN_REDEMPTION_NOT_ELIGIBLE",
            "Gold Coin redemption is not enabled for this product",
        )


def upsert_cart_item(
    user_id: str,
    listing_id: str,
    sku_id: str,
    quantity: int,
    *,
    use_gold_coins: Optional[bool] = None,
) -> dict[str, Any]:
    if quantity <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "quantity must be > 0")
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _validate_cart_listing_stock_in_cur(cur, listing_id, sku_id, quantity)
                if use_gold_coins is True:
                    _assert_can_enable_gold_coins_in_cur(
                        cur, user_id=user_id, listing_id=listing_id
                    )

                cur.execute(
                    """
                    INSERT INTO public.commerce_cart_items (user_id, listing_id, sku_id, quantity, use_gold_coins)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s)
                    ON CONFLICT (user_id, listing_id, sku_id)
                    DO UPDATE SET
                        quantity = EXCLUDED.quantity,
                        use_gold_coins = CASE WHEN %s THEN EXCLUDED.use_gold_coins ELSE public.commerce_cart_items.use_gold_coins END,
                        updated_at = NOW()
                    RETURNING *
                    """,
                    (
                        user_id,
                        listing_id,
                        sku_id,
                        quantity,
                        bool(use_gold_coins) if use_gold_coins is not None else False,
                        use_gold_coins is not None,
                    ),
                )
                return _serialize(dict(cur.fetchone()))
    finally:
        conn.close()


def update_cart_item(
    user_id: str,
    item_id: str,
    quantity: Optional[int] = None,
    *,
    use_gold_coins: Optional[bool] = None,
) -> dict[str, Any]:
    if quantity is not None and quantity <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "quantity must be > 0")
    if quantity is None and use_gold_coins is None:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Provide quantity or use_gold_coins",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT listing_id::text AS listing_id, sku_id::text AS sku_id,
                           quantity, use_gold_coins
                      FROM public.commerce_cart_items
                     WHERE id = %s::uuid AND user_id = %s::uuid
                     FOR UPDATE
                    """,
                    (item_id, user_id),
                )
                existing = cur.fetchone()
                if not existing:
                    raise CommerceNotFound("COMMERCE_CART_ITEM_NOT_FOUND", "Cart item not found")

                if quantity is not None:
                    _validate_cart_listing_stock_in_cur(
                        cur,
                        str(existing["listing_id"]),
                        str(existing["sku_id"]),
                        quantity,
                    )
                if use_gold_coins is True:
                    _assert_can_enable_gold_coins_in_cur(
                        cur, user_id=user_id, listing_id=str(existing["listing_id"])
                    )

                next_qty = quantity if quantity is not None else int(existing["quantity"])
                next_use_gc = (
                    use_gold_coins
                    if use_gold_coins is not None
                    else bool(existing.get("use_gold_coins"))
                )

                cur.execute(
                    """
                    UPDATE public.commerce_cart_items
                       SET quantity = %s,
                           use_gold_coins = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND user_id = %s::uuid
                    RETURNING *
                    """,
                    (next_qty, next_use_gc, item_id, user_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("COMMERCE_CART_ITEM_NOT_FOUND", "Cart item not found")
                return _serialize(dict(row))
    finally:
        conn.close()


def delete_cart_item(user_id: str, item_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    DELETE FROM public.commerce_cart_items
                     WHERE id = %s::uuid AND user_id = %s::uuid
                    RETURNING *
                    """,
                    (item_id, user_id),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("COMMERCE_CART_ITEM_NOT_FOUND", "Cart item not found")
                cur.execute(
                    "SELECT 1 FROM public.commerce_cart_items WHERE user_id = %s::uuid LIMIT 1",
                    (user_id,),
                )
                if not cur.fetchone():
                    offer_svc.remove_coupon_from_cart_in_cur(cur, user_id=user_id)
                return _serialize(dict(row))
    finally:
        conn.close()


def apply_cart_coupon(user_id: str, code: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT id FROM public.commerce_cart_items WHERE user_id = %s::uuid FOR UPDATE",
                    (user_id,),
                )
                cur.fetchall()
                cur.execute(_CART_ENRICHED_SELECT + " ORDER BY ci.created_at ASC, ci.id ASC", (user_id,))
                cart_rows = [dict(r) for r in cur.fetchall()]
                offer_svc.apply_coupon_to_cart_in_cur(
                    cur, user_id=user_id, code_or_id=code, cart_rows=cart_rows
                )
        return get_cart(user_id)
    finally:
        conn.close()


def remove_cart_coupon(user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                offer_svc.remove_coupon_from_cart_in_cur(cur, user_id=user_id)
        return get_cart(user_id)
    finally:
        conn.close()


def _expire_checkout_in_cur(
    cur,
    checkout: dict[str, Any],
    *,
    actor_user_id: Optional[str] = None,
) -> dict[str, Any]:
    """Expire an overdue PENDING_PAYMENT checkout and release stock, wallet & coupon holds once."""
    chk_id = str(checkout["id"])
    raw_ids = checkout.get("reservation_ids_json") or []
    res_ids = [str(r) for r in raw_ids if r]
    if not res_ids and checkout.get("reservation_id"):
        res_ids = [str(checkout["reservation_id"])]
    if res_ids:
        cur.execute(
            """
            SELECT id::text AS id, listing_id::text AS listing_id
              FROM public.commerce_inventory_reservations
             WHERE id = ANY(%s::uuid[])
             ORDER BY listing_id ASC, id ASC
            """,
            (res_ids,),
        )
        for res in cur.fetchall():
            release_reservation(
                str(res["id"]),
                actor_user_id,
                reason="Checkout expired",
                cur=cur,
                allow_already_released=True,
            )
    offer_svc.release_checkout_offers_in_cur(cur, checkout_id=chk_id)
    cur.execute(
        """
        UPDATE public.commerce_checkouts
           SET status = 'EXPIRED',
               payment_status = CASE
                   WHEN payment_status = 'NOT_STARTED' THEN 'NOT_STARTED'
                   ELSE 'PAYMENT_EXPIRED'
               END,
               coin_hold_status = CASE
                   WHEN coin_hold_status = 'HELD' THEN 'RELEASED'
                   ELSE coin_hold_status
               END,
               coupon_hold_status = CASE
                   WHEN coupon_hold_status = 'HELD' THEN 'RELEASED'
                   ELSE coupon_hold_status
               END,
               updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (chk_id,),
    )
    return dict(cur.fetchone())


def get_active_checkout(user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE user_id = %s::uuid
                       AND status = 'PENDING_PAYMENT'
                     ORDER BY created_at DESC, id DESC
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                rows = [dict(r) for r in cur.fetchall()]
                active_row: Optional[dict[str, Any]] = None
                for row in rows:
                    if row["is_expired"] and row.get("payment_status") != "PAYMENT_PROCESSING":
                        _expire_checkout_in_cur(cur, row, actor_user_id=user_id)
                    elif active_row is None:
                        active_row = row
                return {
                    "active": active_row is not None,
                    "checkout": _format_checkout(active_row) if active_row is not None else None,
                }
    finally:
        conn.close()


def get_checkout(checkout_id: str, user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE id = %s::uuid
                       FOR UPDATE
                    """,
                    (checkout_id,),
                )
                row = cur.fetchone()
                if not row or str(row["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
                checkout = dict(row)
                if (
                    checkout["status"] == "PENDING_PAYMENT"
                    and checkout["is_expired"]
                    and checkout.get("payment_status") != "PAYMENT_PROCESSING"
                ):
                    checkout = _expire_checkout_in_cur(cur, checkout, actor_user_id=user_id)
                order_id: Optional[str] = None
                if checkout["status"] == "COMPLETED":
                    cur.execute(
                        "SELECT id::text AS id FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                        (checkout_id,),
                    )
                    ord_row = cur.fetchone()
                    if ord_row:
                        order_id = str(ord_row["id"])
                return _format_checkout(checkout, order_id=order_id)
    finally:
        conn.close()


def create_checkout(
    user_id: str,
    idempotency_key: str,
    *,
    delivery_address_id: Optional[str] = None,
    accepted_payable_paise: Optional[int] = None,
    accepted_quote_hash: Optional[str] = None,
    use_coins: bool = False,
    coin_type: Optional[str] = None,
    max_coins: Optional[int] = None,
    ttl_minutes: int = 10,
) -> dict[str, Any]:
    clean_key = (idempotency_key or "").strip()
    if not clean_key or len(clean_key) > 200:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "idempotency_key must be 1-200 characters")
    if not use_coins and (coin_type is not None or max_coins is not None):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "coin_type and max_coins require use_coins=true")
    if coin_type is not None and coin_type not in ("GOLD", "SILVER"):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "coin_type must be GOLD or SILVER")
    if max_coins is not None and max_coins <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "max_coins must be > 0")

    key_hash = hashlib.sha256(clean_key.encode("utf-8")).hexdigest()[:32]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Serialize concurrent checkout creation attempts for the same user.
                cur.execute(
                    "SELECT pg_advisory_xact_lock(hashtext('commerce_checkout'), hashtext(%s))",
                    (str(user_id),),
                )

                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE idempotency_key = %s
                       FOR UPDATE
                    """,
                    (clean_key,),
                )
                existing = cur.fetchone()
                if existing:
                    existing = dict(existing)
                    if str(existing["user_id"]) != str(user_id):
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Idempotency key already used for a different checkout",
                        )
                    if (
                        delivery_address_id is not None
                        and str(existing.get("delivery_address_id") or "") != str(delivery_address_id)
                    ) or (
                        accepted_payable_paise is not None
                        and int(existing["payable_paise"]) != int(accepted_payable_paise)
                    ) or (
                        accepted_quote_hash is not None
                        and existing.get("quote_hash")
                        and existing["quote_hash"] != accepted_quote_hash
                    ):
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Idempotency key already used with different checkout parameters",
                        )
                    if (
                        existing["status"] == "PENDING_PAYMENT"
                        and existing["is_expired"]
                        and existing.get("payment_status") != "PAYMENT_PROCESSING"
                    ):
                        existing = _expire_checkout_in_cur(cur, existing, actor_user_id=user_id)
                    idemp_order_id = None
                    if existing["status"] == "COMPLETED":
                        cur.execute(
                            "SELECT id::text AS id FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                            (str(existing["id"]),),
                        )
                        ord_row = cur.fetchone()
                        if ord_row:
                            idemp_order_id = str(ord_row["id"])
                    return {**_format_checkout(existing, order_id=idemp_order_id), "duplicate": True}

                # Auto-expire any overdue PENDING_PAYMENT checkouts for this user, and block duplicate active sessions.
                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE user_id = %s::uuid
                       AND status = 'PENDING_PAYMENT'
                     ORDER BY created_at ASC, id ASC
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                for p_chk in [dict(r) for r in cur.fetchall()]:
                    if p_chk["is_expired"] and p_chk.get("payment_status") != "PAYMENT_PROCESSING":
                        _expire_checkout_in_cur(cur, p_chk, actor_user_id=user_id)
                    else:
                        raise CommerceConflict(
                            "COMMERCE_ACTIVE_CHECKOUT_EXISTS",
                            "An active checkout session already exists for your cart",
                            details={"checkout": _format_checkout(p_chk)},
                        )

                # Lock cart items in listing_id ASC order to align with inventory lock order.
                cur.execute(
                    """
                    SELECT id, listing_id::text AS listing_id
                      FROM public.commerce_cart_items
                     WHERE user_id = %s::uuid
                     ORDER BY listing_id ASC, id ASC
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                locked_items = [dict(r) for r in cur.fetchall()]
                if not locked_items:
                    raise CommerceValidationError("COMMERCE_CART_EMPTY", "Cart is empty")

                cur.execute(
                    "SELECT user_id FROM public.commerce_cart_coupons WHERE user_id = %s::uuid FOR UPDATE",
                    (user_id,),
                )
                cur.fetchone()

                # Validate delivery address before locking inventory or reserving stock.
                resolved_address_id, delivery_address_snapshot = get_user_address_snapshot(
                    user_id,
                    address_id=delivery_address_id,
                    cur=cur,
                )
                if resolved_address_id is None or delivery_address_snapshot is None:
                    raise CommerceValidationError(
                        "COMMERCE_ADDRESS_REQUIRED",
                        "Please select or add a delivery address before checkout",
                    )
                for req_field in ("full_name", "mobile", "address_line", "city", "state", "pin_code"):
                    if not str(delivery_address_snapshot.get(req_field) or "").strip():
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            f"Delivery address is missing required field: {req_field}",
                        )

                # Lock inventory balances in listing_id ASC order and expire any stale reservations first.
                unique_lids = sorted({str(r["listing_id"]) for r in locked_items})
                for lid in unique_lids:
                    cur.execute(
                        "SELECT * FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid FOR UPDATE",
                        (lid,),
                    )
                    bal = cur.fetchone()
                    if bal is not None:
                        _expire_stale_reservations_in_cur(cur, dict(bal))

                # Run the single authoritative calculation pipeline shared with GET /cart.
                calc = _compute_cart_state_in_cur(cur, user_id, clear_invalid_coupon=False)
                cart_resp = calc["response"]
                rows = calc["rows"]
                items = calc["items"]
                if not rows or not items:
                    raise CommerceValidationError("COMMERCE_CART_EMPTY", "Cart is empty")

                # Validate product eligibility & available stock BEFORE reserving inventory.
                for item in items:
                    if not bool(item["is_eligible"]):
                        raise CommerceConflict(
                            "COMMERCE_CART_ITEM_INELIGIBLE",
                            item.get("ineligible_reason") or "One or more cart items are currently unavailable",
                            details={"quote": cart_resp},
                        )
                    avail = int(item["available_stock"])
                    qty = int(item["quantity"])
                    if avail < qty:
                        raise CommerceConflict(
                            "COMMERCE_INSUFFICIENT_STOCK",
                            f"{item['product_name']}: insufficient stock (requested {qty}, available {avail})",
                            details={"quote": cart_resp},
                        )

                # Validate Gold Coin wallet eligibility without debiting or reserving wallet coins.
                gc_redeemed = int(cart_resp["gc_redeemed"])
                gc_discount_paise = int(cart_resp["gc_discount_paise"])
                coin_type_used = "GOLD" if gc_redeemed > 0 else None
                if gc_redeemed > 0:
                    if not calc["wallet_coin_eligible"]:
                        raise CommerceConflict(
                            "COMMERCE_WALLET_NOT_ELIGIBLE",
                            cart_resp.get("coin_redemption_disabled_reason") or "Gold Coin redemption unavailable",
                            details={"quote": cart_resp},
                        )
                    if int(calc["wallet_gold_balance"]) < gc_redeemed:
                        raise CommerceConflict(
                            "COMMERCE_INSUFFICIENT_COINS",
                            f"Insufficient GOLD balance: available={calc['wallet_gold_balance']}, requested={gc_redeemed}",
                            details={"quote": cart_resp},
                        )

                payable_paise = int(calc["payable_paise"])
                quote_hash = str(calc["quote_hash"])
                if (
                    accepted_payable_paise is not None and int(accepted_payable_paise) != payable_paise
                ) or (
                    accepted_quote_hash is not None and accepted_quote_hash != quote_hash
                ):
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_PRICE_CHANGED",
                        "Pricing or benefits have changed. Please review the updated bill and confirm before proceeding.",
                        details={
                            "quote": cart_resp,
                            "previous_payable_paise": accepted_payable_paise,
                            "current_payable_paise": payable_paise,
                        },
                    )

                # Reserve inventory only after all checkout validations pass, strictly in listing_id ASC order.
                indexed_lines = sorted(
                    enumerate(zip(rows, items)),
                    key=lambda entry: (str(entry[1][0]["listing_id"]), str(entry[1][0]["id"])),
                )
                reservations_by_idx: dict[int, dict[str, Any]] = {}
                expires_at = None
                for orig_idx, (row, item) in indexed_lines:
                    listing_id = str(row["listing_id"])
                    qty = int(row["quantity"])
                    res_key = f"chk:{key_hash}:{listing_id}"
                    try:
                        res = reserve_stock(
                            listing_id,
                            user_id,
                            qty,
                            res_key,
                            ttl_minutes=ttl_minutes,
                            cur=cur,
                        )
                    except CommerceNotFound as exc:
                        raise CommerceConflict(
                            "COMMERCE_INSUFFICIENT_STOCK",
                            f"{item['product_name']}: insufficient stock",
                            details={"quote": cart_resp},
                        ) from exc
                    reservations_by_idx[orig_idx] = res
                    if expires_at is None:
                        expires_at = res["expires_at"]

                reservation_ids = [reservations_by_idx[i]["id"] for i in range(len(rows))]
                snapshot_items: list[dict[str, Any]] = []
                for idx, (row, item) in enumerate(zip(rows, items)):
                    res = reservations_by_idx[idx]
                    snapshot_items.append(
                        {
                            "listing_id": str(row["listing_id"]),
                            "sku_id": str(row["sku_id"]),
                            "product_id": str(row["product_id"]),
                            "product_slug": row["product_slug"],
                            "product_name": row["product_name"],
                            "sku_code": row["sku_code"],
                            "variant_name": row["variant_name"],
                            "variant_attributes_json": row["variant_attributes_json"] or {},
                            "primary_media_url": item.get("primary_media_url"),
                            "seller_id": str(row["seller_id"]),
                            "seller_name": row["seller_name"],
                            "fulfilment_mode": row.get("fulfilment_mode"),
                            "delivery_policy": item.get("delivery_policy"),
                            "currency": row["currency"],
                            "mrp_paise": int(row["mrp_paise"]),
                            "quantity": int(item["quantity"]),
                            "unit_price_paise": int(item["selling_price_paise"]),
                            "line_subtotal_paise": int(item["line_subtotal_paise"]),
                            "cash_discount_paise": int(item["cash_discount_paise"]),
                            "net_line_paise": int(item["net_line_paise"]),
                            "use_gold_coins": bool(item["use_gold_coins"]),
                            "redeemed_gc": int(item["redeemed_gc"]),
                            "coin_discount_paise": int(item["gc_applied_paise"]),
                            "coins_allocated": int(item["redeemed_gc"]),
                            "purchase_reward_policy_json": row.get("purchase_reward_policy_json"),
                            "purchase_reward": item.get("purchase_reward"),
                            "purchase_reward_snapshot": item.get("reward_snapshot"),
                            "tax_rate_bps": int(row["tax_rate_bps"] or 0),
                            "hsn_sac_code": row.get("hsn_sac_code"),
                            "reservation_id": res["id"],
                        }
                    )

                cfg = calc["cfg"]
                est_rewards = calc["estimated_rewards"]
                reward_summary = {
                    "status": "PENDING_DELIVERY",
                    "silver_coins": int(est_rewards["silver_coins"]),
                    "gold_coins": int(est_rewards["gold_coins"]),
                    "has_rewards": bool(est_rewards["has_rewards"]),
                    "brand_silver_coins": int(est_rewards["brand_silver_coins"]),
                    "health_tribe_silver_coins": int(est_rewards["health_tribe_silver_coins"]),
                    "brand_gold_coins": int(est_rewards["brand_gold_coins"]),
                    "health_tribe_gold_coins": int(est_rewards["health_tribe_gold_coins"]),
                    "currency_config_version": int(cfg["version_number"]),
                    "silver_per_gold": int(calc["silver_per_gold"]),
                    "paise_per_gold": int(calc["paise_per_gold"]),
                }
                items_snapshot = {
                    "items": snapshot_items,
                    "applied_coupon": cart_resp["applied_coupon"],
                    "applied_automatic_discounts": cart_resp["applied_automatic_discounts"],
                    "discount_breakdown": cart_resp["discount_breakdown"],
                    "fulfilment_groups": cart_resp["fulfilment_groups"],
                    "delivery_fee_paise": int(cart_resp["delivery_fee_paise"]),
                    "delivery_original_fee_paise": int(cart_resp["delivery_original_fee_paise"]),
                    "delivery_saving_paise": int(cart_resp["delivery_saving_paise"]),
                    "platform_fee_paise": int(cart_resp["platform_fee_paise"]),
                    "gross_savings_paise": int(cart_resp["gross_savings_paise"]),
                    "bill": cart_resp["bill"],
                    "savings": cart_resp["savings"],
                    "coins_planned": gc_redeemed,
                    "gc_redeemed": gc_redeemed,
                    "gc_discount_paise": gc_discount_paise,
                    "coin_type_used": coin_type_used,
                    "purchase_reward_summary": reward_summary,
                    "currency": "INR",
                    "currency_config_version": int(cfg["version_number"]),
                    "silver_per_gold": int(calc["silver_per_gold"]),
                    "paise_per_gold": int(calc["paise_per_gold"]),
                    "quote_hash": quote_hash,
                    "payment_order": None,
                }

                checkout_id = str(uuid.uuid4())
                cur.execute(
                    """
                    INSERT INTO public.commerce_checkouts (
                        id, user_id, idempotency_key, status, reservation_id,
                        reservation_ids_json, items_snapshot_json,
                        subtotal_paise, mrp_total_paise, mrp_savings_paise,
                        coupon_discount_paise, automatic_discount_paise,
                        coin_discount_paise, delivery_fee_paise,
                        delivery_original_fee_paise, delivery_saving_paise,
                        platform_fee_paise, payable_paise,
                        coin_type_used, coins_debited, payment_ref, expires_at,
                        delivery_address_id, delivery_address_snapshot_json,
                        currency_config_version, quote_hash
                    )
                    VALUES (
                        %s::uuid, %s::uuid, %s, 'PENDING_PAYMENT', %s::uuid,
                        %s::jsonb, %s::jsonb,
                        %s, %s, %s,
                        %s, %s,
                        %s, %s,
                        %s, %s,
                        %s, %s,
                        %s, 0, NULL, %s::timestamptz,
                        %s::uuid, %s::jsonb,
                        %s, %s
                    )
                    RETURNING *
                    """,
                    (
                        checkout_id,
                        user_id,
                        clean_key,
                        reservation_ids[0],
                        json.dumps(reservation_ids),
                        json.dumps(items_snapshot),
                        int(cart_resp["subtotal_paise"]),
                        int(cart_resp["mrp_total_paise"]),
                        int(cart_resp["mrp_savings_paise"]),
                        int(cart_resp["coupon_discount_paise"]),
                        int(cart_resp["automatic_discount_paise"]),
                        gc_discount_paise,
                        int(cart_resp["delivery_fee_paise"]),
                        int(cart_resp["delivery_original_fee_paise"]),
                        int(cart_resp["delivery_saving_paise"]),
                        int(cart_resp["platform_fee_paise"]),
                        payable_paise,
                        coin_type_used,
                        expires_at,
                        resolved_address_id,
                        json.dumps(delivery_address_snapshot),
                        int(cfg["version_number"]),
                        quote_hash,
                    ),
                )
                checkout = dict(cur.fetchone())
                return {**_format_checkout(checkout), "duplicate": False}
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict(
            "COMMERCE_CHECKOUT_CONFLICT",
            "Checkout conflict occurred; please refresh and try again",
        ) from exc
    finally:
        conn.close()
