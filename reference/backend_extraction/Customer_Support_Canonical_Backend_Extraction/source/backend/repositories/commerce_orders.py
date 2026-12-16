"""PostgreSQL repository for Phase 2C — Order Management & Payment Finalization."""
from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import json
import logging
import secrets
from typing import Any, Optional

import psycopg2
from psycopg2.extras import RealDictCursor

from integrations.payment import (
    create_razorpay_order_paise,
    create_razorpay_refund_paise,
    ensure_razorpay_test_mode,
    fetch_captured_payment_id_for_order,
    fetch_razorpay_order_payments,
    fetch_razorpay_payment,
    verify_signature,
)
from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceError,
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
)
from repositories.commerce_checkout import _expire_checkout_in_cur, _format_checkout
from repositories.commerce_inventory import (
    commit_reservation,
    release_reservation,
    restock_order_items,
)
from repositories.profiles import _get_connection
from services import commerce_coin_redemption as coin_svc
from services import commerce_offers as offer_svc
from services.wallet_service import (
    InsufficientWalletBalanceError,
    credit_denomination_wallet,
    debit_denomination_wallet,
    get_active_currency_config,
)

logger = logging.getLogger("healthtribe.commerce")


_ORDER_TRANSITIONS: dict[str, set[str]] = {
    "PAID": {"PACKED", "CANCELLED"},
    "PACKED": {"SHIPPED", "CANCELLED"},
    "SHIPPED": {"DELIVERED"},
    "DELIVERED": set(),
    "CANCELLED": set(),
}

_FULFILMENT_RANK: dict[str, int] = {
    "PAID": 1,
    "PACKED": 2,
    "SHIPPED": 3,
    "DELIVERED": 4,
}

_RETURN_TRANSITIONS: dict[str, set[str]] = {
    "REQUESTED": {"APPROVED", "REJECTED"},
    "APPROVED": {"RECEIVED"},
    "REJECTED": set(),
    "RECEIVED": set(),
    "REFUNDED": set(),
}


def _debit_checkout_coins(
    cur,
    *,
    checkout_id: str,
    user_id: str,
    coin_type: Optional[str],
    coins_planned: int,
) -> int:
    """Atomically debit coins from user's DENOMINATION_SPLIT wallet, idempotent per checkout_id."""
    if not coin_type or coins_planned <= 0:
        return 0
    try:
        debit_denomination_wallet(
            user_id=user_id,
            denomination=coin_type,
            amount=int(coins_planned),
            source_type="COMMERCE_ORDER",
            idempotency_key=f"commerce:checkout:debit:{checkout_id}",
            source_reference=str(checkout_id),
            description=f"Commerce checkout {checkout_id}",
            metadata={"checkout_id": str(checkout_id)},
            cur=cur,
        )
    except InsufficientWalletBalanceError as exc:
        raise CommerceConflict("COMMERCE_INSUFFICIENT_COINS", str(exc)) from exc
    except ValueError as exc:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", str(exc)) from exc
    return int(coins_planned)


def _refund_checkout_coins(
    cur,
    *,
    order_id: str,
    user_id: str,
    coin_type: Optional[str],
    coins_debited: int,
    idempotency_key: Optional[str] = None,
    source_reference: Optional[str] = None,
    description: Optional[str] = None,
    metadata: Optional[dict[str, Any]] = None,
) -> int:
    """Atomically credit refunded coins back to user's DENOMINATION_SPLIT wallet, idempotent per key."""
    if coins_debited <= 0:
        return 0
    if not coin_type:
        raise CommerceConflict(
            "COMMERCE_REFUND_CONFLICT",
            "Cannot refund coins without coin_type_used",
        )
    try:
        credit_denomination_wallet(
            user_id=user_id,
            denomination=coin_type,
            amount=int(coins_debited),
            source_type="COMMERCE_ORDER_REFUND",
            idempotency_key=idempotency_key or f"commerce:order:refund:{order_id}",
            source_reference=source_reference or str(order_id),
            description=description or f"Commerce order refund {order_id}",
            metadata=metadata or {"order_id": str(order_id)},
            cur=cur,
        )
    except ValueError as exc:
        raise CommerceConflict("COMMERCE_REFUND_CONFLICT", str(exc)) from exc
    return int(coins_debited)


def _generate_order_number() -> str:
    date_part = datetime.now(timezone.utc).strftime("%Y%m%d")
    return f"HT-{date_part}-{secrets.token_hex(3).upper()}"


def _format_order(row: dict[str, Any]) -> dict[str, Any]:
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
    out["gross_savings_paise"] = int(row.get("gross_savings_paise") or 0)
    out["payable_paise"] = int(row["payable_paise"])
    out["coins_debited"] = int(row["coins_debited"])
    out["currency_config_version"] = (
        int(row["currency_config_version"]) if row.get("currency_config_version") is not None else None
    )
    out["delivery_address_snapshot"] = row.get("delivery_address_snapshot_json")
    return out


def _format_order_item(row: dict[str, Any]) -> dict[str, Any]:
    out = _serialize(row)
    out["quantity"] = int(row["quantity"])
    out["unit_price_paise"] = int(row["unit_price_paise"])
    out["line_subtotal_paise"] = int(row["line_subtotal_paise"])
    out["tax_rate_bps"] = int(row["tax_rate_bps"])
    return out


def _format_refund(row: dict[str, Any]) -> dict[str, Any]:
    out = _serialize(row)
    out["refund_paise"] = int(row["refund_paise"])
    out["coins_to_refund"] = int(row["coins_to_refund"])
    return out


def _format_return(
    row: dict[str, Any],
    refund_row: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    out = _serialize(row)
    out["quantity"] = int(row["quantity"])
    out["restock_approved"] = bool(row["restock_approved"])
    out["refund_amount_paise"] = int(row["refund_amount_paise"])
    out["coin_refund_paise"] = int(row["coin_refund_paise"])
    out["refund"] = _format_refund(refund_row) if refund_row else None
    return out


def _sync_return_refunded_in_cur(cur, refund_id: str) -> None:
    cur.execute(
        """
        UPDATE public.commerce_order_returns
           SET status = 'REFUNDED',
               resolved_at = COALESCE(resolved_at, NOW()),
               updated_at = NOW()
         WHERE refund_id = %s::uuid
           AND status = 'RECEIVED'
        """,
        (refund_id,),
    )


def _load_return_detail_in_cur(cur, row: dict[str, Any]) -> dict[str, Any]:
    refund_row = None
    if row.get("refund_id"):
        cur.execute(
            "SELECT * FROM public.commerce_order_refunds WHERE id = %s::uuid",
            (str(row["refund_id"]),),
        )
        r_row = cur.fetchone()
        if r_row:
            refund_row = dict(r_row)
    return _format_return(row, refund_row)


def _format_refund_error(exc: Exception) -> str:
    msg = str(exc).strip() if isinstance(exc, (RuntimeError, ValueError)) else type(exc).__name__
    return (msg or type(exc).__name__)[:300]


def _load_order_detail(
    cur,
    order_row: dict[str, Any],
    *,
    seller_id: Optional[str] = None,
) -> dict[str, Any]:
    order_id = str(order_row["id"])
    if seller_id is not None:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_order_items
             WHERE order_id = %s::uuid AND seller_id = %s::uuid
             ORDER BY id ASC
            """,
            (order_id, seller_id),
        )
    else:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_order_items
             WHERE order_id = %s::uuid
             ORDER BY id ASC
            """,
            (order_id,),
        )
    items = [_format_order_item(dict(r)) for r in cur.fetchall()]
    cur.execute(
        """
        SELECT *
          FROM public.commerce_order_status_history
         WHERE order_id = %s::uuid
         ORDER BY created_at ASC, id ASC
        """,
        (order_id,),
    )
    history = [_serialize(dict(r)) for r in cur.fetchall()]
    cur.execute(
        """
        SELECT *
          FROM public.commerce_order_refunds
         WHERE order_id = %s::uuid
         ORDER BY CASE WHEN refund_source = 'CANCELLATION' THEN 0 ELSE 1 END,
                  created_at DESC,
                  id DESC
         LIMIT 1
        """,
        (order_id,),
    )
    refund_row = cur.fetchone()
    if seller_id is not None:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_shipments
             WHERE order_id = %s::uuid AND seller_id = %s::uuid
             ORDER BY seller_id ASC
            """,
            (order_id, seller_id),
        )
    else:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_shipments
             WHERE order_id = %s::uuid
             ORDER BY seller_id ASC
            """,
            (order_id,),
        )
    shipments = [_serialize(dict(r)) for r in cur.fetchall()]
    if seller_id is not None:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_order_returns
             WHERE order_id = %s::uuid AND seller_id = %s::uuid
             ORDER BY created_at ASC, id ASC
            """,
            (order_id, seller_id),
        )
    else:
        cur.execute(
            """
            SELECT *
              FROM public.commerce_order_returns
             WHERE order_id = %s::uuid
             ORDER BY created_at ASC, id ASC
            """,
            (order_id,),
        )
    return_rows = [dict(r) for r in cur.fetchall()]
    ret_refund_ids = [str(r["refund_id"]) for r in return_rows if r.get("refund_id")]
    ret_refunds_by_id: dict[str, dict[str, Any]] = {}
    if ret_refund_ids:
        cur.execute(
            "SELECT * FROM public.commerce_order_refunds WHERE id = ANY(%s::uuid[])",
            (ret_refund_ids,),
        )
        for rr in cur.fetchall():
            rrd = dict(rr)
            ret_refunds_by_id[str(rrd["id"])] = rrd
    returns = [
        _format_return(r, ret_refunds_by_id.get(str(r["refund_id"])) if r.get("refund_id") else None)
        for r in return_rows
    ]
    out = _format_order(order_row)
    out["items"] = items
    out["status_history"] = history
    out["refund"] = _format_refund(dict(refund_row)) if refund_row else None
    out["shipments"] = shipments
    out["returns"] = returns
    if seller_id is not None:
        out["shipment"] = shipments[0] if shipments else None
    return out


def _ensure_order_shipments_in_cur(cur, order_id: str, default_status: str) -> None:
    cur.execute(
        """
        INSERT INTO public.commerce_shipments (order_id, seller_id, status)
        SELECT DISTINCT order_id, seller_id, %s
          FROM public.commerce_order_items
         WHERE order_id = %s::uuid
        ON CONFLICT (order_id, seller_id) DO NOTHING
        """,
        (default_status, order_id),
    )


def _ordered_linked_reservations(cur, checkout: dict[str, Any]) -> tuple[list[dict[str, Any]], int]:
    raw_ids = checkout.get("reservation_ids_json") or []
    res_ids = [str(r) for r in raw_ids if r]
    if not res_ids and checkout.get("reservation_id"):
        res_ids = [str(checkout["reservation_id"])]
    if not res_ids:
        return [], 0
    cur.execute(
        """
        SELECT id::text AS id, listing_id::text AS listing_id, status
          FROM public.commerce_inventory_reservations
         WHERE id = ANY(%s::uuid[])
         ORDER BY listing_id ASC, id ASC
        """,
        (res_ids,),
    )
    return [dict(r) for r in cur.fetchall()], len(res_ids)


def _build_order_checkout_snapshot(checkout: dict[str, Any], snap_blob: Any) -> dict[str, Any]:
    snap = snap_blob if isinstance(snap_blob, dict) else {}
    return {
        "bill": snap.get("bill") or [],
        "savings": snap.get("savings") or [],
        "applied_coupon": snap.get("applied_coupon"),
        "applied_automatic_discounts": snap.get("applied_automatic_discounts") or [],
        "discount_breakdown": snap.get("discount_breakdown"),
        "fulfilment_groups": snap.get("fulfilment_groups") or [],
        "delivery_fee_paise": int(checkout.get("delivery_fee_paise") or snap.get("delivery_fee_paise") or 0),
        "delivery_original_fee_paise": int(
            checkout.get("delivery_original_fee_paise") or snap.get("delivery_original_fee_paise") or 0
        ),
        "delivery_saving_paise": int(checkout.get("delivery_saving_paise") or snap.get("delivery_saving_paise") or 0),
        "platform_fee_paise": int(checkout.get("platform_fee_paise") or snap.get("platform_fee_paise") or 0),
        "gross_savings_paise": int(snap.get("gross_savings_paise") or 0),
        "currency": snap.get("currency") or "INR",
        "currency_config_version": checkout.get("currency_config_version") or snap.get("currency_config_version"),
        "silver_per_gold": snap.get("silver_per_gold"),
        "paise_per_gold": snap.get("paise_per_gold"),
        "quote_hash": checkout.get("quote_hash") or snap.get("quote_hash"),
        "purchase_reward_summary": snap.get("purchase_reward_summary"),
    }


def _insert_order_row(
    cur,
    *,
    checkout: dict[str, Any],
    coins_debited: int,
    payment_ref: Optional[str],
    payment_provider: Optional[str] = None,
) -> dict[str, Any]:
    for attempt in range(5):
        order_number = _generate_order_number()
        sp = f"sp_order_num_{attempt}"
        cur.execute(f"SAVEPOINT {sp}")
        try:
            addr_snap = checkout.get("delivery_address_snapshot_json")
            snap_blob = checkout.get("items_snapshot_json")
            snap = snap_blob if isinstance(snap_blob, dict) else {}
            order_reward_snap = snap.get("purchase_reward_summary")
            checkout_snap = _build_order_checkout_snapshot(checkout, snap)
            gross_savings_paise = int(snap.get("gross_savings_paise") or 0)
            payment_order_id = (
                checkout.get("payment_order_id")
                or (snap.get("payment_order") or {}).get("order_id")
                if isinstance(snap.get("payment_order"), dict)
                else checkout.get("payment_order_id")
            )
            eff_provider = payment_provider or checkout.get("payment_provider")
            if not eff_provider:
                eff_provider = "ZERO_PAYABLE" if int(checkout["payable_paise"]) == 0 else "razorpay"

            cur.execute(
                """
                INSERT INTO public.commerce_orders (
                    order_number, checkout_id, user_id, status,
                    subtotal_paise, mrp_total_paise, mrp_savings_paise,
                    coupon_discount_paise, automatic_discount_paise,
                    coin_discount_paise, delivery_fee_paise,
                    delivery_original_fee_paise, delivery_saving_paise,
                    platform_fee_paise, gross_savings_paise,
                    payable_paise, coin_type_used, coins_debited, payment_ref,
                    payment_order_id, payment_provider,
                    currency_config_version, quote_hash,
                    delivery_address_id, delivery_address_snapshot_json,
                    purchase_reward_snapshot_json, checkout_snapshot_json
                )
                VALUES (
                    %s, %s::uuid, %s::uuid, 'PAID',
                    %s, %s, %s,
                    %s, %s,
                    %s, %s,
                    %s, %s,
                    %s, %s,
                    %s, %s, %s, %s,
                    %s, %s,
                    %s, %s,
                    %s::uuid, %s::jsonb,
                    %s::jsonb, %s::jsonb
                )
                RETURNING *
                """,
                (
                    order_number,
                    str(checkout["id"]),
                    str(checkout["user_id"]),
                    int(checkout["subtotal_paise"]),
                    int(checkout.get("mrp_total_paise") or 0),
                    int(checkout.get("mrp_savings_paise") or 0),
                    int(checkout.get("coupon_discount_paise") or 0),
                    int(checkout.get("automatic_discount_paise") or 0),
                    int(checkout["coin_discount_paise"]),
                    int(checkout.get("delivery_fee_paise") or 0),
                    int(checkout.get("delivery_original_fee_paise") or 0),
                    int(checkout.get("delivery_saving_paise") or 0),
                    int(checkout.get("platform_fee_paise") or 0),
                    gross_savings_paise,
                    int(checkout["payable_paise"]),
                    checkout["coin_type_used"],
                    coins_debited,
                    payment_ref,
                    payment_order_id,
                    eff_provider,
                    checkout.get("currency_config_version"),
                    checkout.get("quote_hash"),
                    str(checkout["delivery_address_id"]) if checkout.get("delivery_address_id") else None,
                    json.dumps(addr_snap) if addr_snap is not None else None,
                    json.dumps(order_reward_snap) if order_reward_snap is not None else None,
                    json.dumps(checkout_snap),
                ),
            )
            row = dict(cur.fetchone())
            cur.execute(f"RELEASE SAVEPOINT {sp}")
            return row
        except psycopg2.errors.UniqueViolation as exc:
            cur.execute(f"ROLLBACK TO SAVEPOINT {sp}")
            cur.execute(f"RELEASE SAVEPOINT {sp}")
            constraint = getattr(getattr(exc, "diag", None), "constraint_name", "") or ""
            if "order_number" in constraint and attempt < 4:
                continue
            raise CommerceConflict("COMMERCE_CHECKOUT_CONFLICT", "Order already exists for checkout") from exc
    raise CommerceConflict("COMMERCE_CHECKOUT_CONFLICT", "Unable to generate unique order number")


def _release_checkout_holds_in_cur(
    cur,
    *,
    checkout: dict[str, Any],
    actor_user_id: Optional[str],
    reason: str,
    target_status: str,
    target_payment_status: str,
    failure_reason: Optional[str] = None,
) -> tuple[dict[str, Any], int]:
    """Release stock reservations, wallet coin hold, and coupon holds once for a checkout."""
    chk_id = str(checkout["id"])
    linked_res, _ = _ordered_linked_reservations(cur, checkout)
    released_res_count = 0
    for res in linked_res:
        was_active = res["status"] == "ACTIVE"
        released = release_reservation(
            res["id"],
            actor_user_id,
            reason=reason,
            cur=cur,
            allow_already_released=True,
        )
        if was_active and released.get("status") == "RELEASED":
            released_res_count += 1

    offer_svc.release_checkout_offers_in_cur(cur, checkout_id=chk_id)
    cur.execute(
        """
        UPDATE public.commerce_checkouts
           SET status = %s,
               payment_status = %s,
               payment_failure_reason = COALESCE(%s, payment_failure_reason),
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
        (target_status, target_payment_status, failure_reason, chk_id),
    )
    return dict(cur.fetchone()), released_res_count


def _finalize_locked_checkout_in_cur(
    cur,
    *,
    checkout: dict[str, Any],
    actor_user_id: Optional[str],
    payment_ref: Optional[str],
    payment_provider: Optional[str] = None,
    allow_expired_active: bool = False,
) -> dict[str, Any]:
    """Atomically commit stock, settle Gold Coins, consume coupons, and create confirmed PAID order."""
    checkout_id = str(checkout["id"])
    user_id = str(checkout["user_id"])
    snapshot = checkout.get("items_snapshot_json") or {}
    snapshot_items = snapshot.get("items") or []

    linked_res, expected_res_count = _ordered_linked_reservations(cur, checkout)
    if not snapshot_items or expected_res_count == 0 or len(linked_res) != expected_res_count:
        raise CommerceConflict(
            "COMMERCE_CHECKOUT_CONFLICT",
            "Checkout reservation or item snapshot is incomplete",
        )
    for res in linked_res:
        commit_reservation(
            res["id"],
            actor_user_id,
            cur=cur,
            allow_expired_active=allow_expired_active,
        )

    coins_planned = int(snapshot.get("coins_planned") or snapshot.get("gc_redeemed") or 0)
    coins_debited = _debit_checkout_coins(
        cur,
        checkout_id=checkout_id,
        user_id=user_id,
        coin_type=checkout["coin_type_used"],
        coins_planned=coins_planned,
    )

    effective_payment_ref = payment_ref if payment_ref is not None else checkout.get("payment_ref")
    order_row = _insert_order_row(
        cur,
        checkout=checkout,
        coins_debited=coins_debited,
        payment_ref=effective_payment_ref,
        payment_provider=payment_provider,
    )
    order_id = str(order_row["id"])

    consumed_offers = offer_svc.consume_checkout_offers_in_cur(
        cur,
        checkout_id=checkout_id,
        user_id=user_id,
        order_id=order_id,
        snapshot=snapshot,
    )

    for item in snapshot_items:
        item_reward_snap = item.get("purchase_reward_snapshot")
        cur.execute(
            """
            INSERT INTO public.commerce_order_items (
                order_id, listing_id, sku_id, seller_id,
                quantity, unit_price_paise, line_subtotal_paise,
                tax_rate_bps, hsn_sac_code, item_snapshot_json,
                purchase_reward_snapshot_json
            )
            VALUES (
                %s::uuid, %s::uuid, %s::uuid, %s::uuid,
                %s, %s, %s,
                %s, %s, %s::jsonb,
                %s::jsonb
            )
            """,
            (
                order_id,
                item["listing_id"],
                item["sku_id"],
                item["seller_id"],
                int(item["quantity"]),
                int(item["unit_price_paise"]),
                int(item["line_subtotal_paise"]),
                int(item.get("tax_rate_bps") or 0),
                item.get("hsn_sac_code"),
                json.dumps(item),
                json.dumps(item_reward_snap) if item_reward_snap is not None else None,
            ),
        )
        cur.execute(
            """
            DELETE FROM public.commerce_cart_items
             WHERE user_id = %s::uuid
               AND listing_id = %s::uuid
               AND sku_id = %s::uuid
            """,
            (user_id, item["listing_id"], item["sku_id"]),
        )

    if isinstance(snapshot.get("applied_coupon"), dict):
        offer_svc.remove_coupon_from_cart_in_cur(cur, user_id=user_id)
    else:
        cur.execute(
            "SELECT 1 FROM public.commerce_cart_items WHERE user_id = %s::uuid LIMIT 1",
            (user_id,),
        )
        if not cur.fetchone():
            offer_svc.remove_coupon_from_cart_in_cur(cur, user_id=user_id)

    _ensure_order_shipments_in_cur(cur, order_id, "PAID")

    cur.execute(
        """
        INSERT INTO public.commerce_order_status_history
            (order_id, from_status, to_status, actor_user_id, reason, created_at)
        VALUES (%s::uuid, NULL, 'PAID', %s::uuid, %s, clock_timestamp())
        """,
        (order_id, actor_user_id, "Checkout confirmed"),
    )

    eff_provider = payment_provider or checkout.get("payment_provider") or (
        "ZERO_PAYABLE" if int(checkout["payable_paise"]) == 0 else "razorpay"
    )
    cur.execute(
        """
        UPDATE public.commerce_checkouts
           SET status = 'COMPLETED',
               payment_status = 'PAYMENT_CAPTURED',
               payment_provider = COALESCE(payment_provider, %s),
               payment_verified_at = COALESCE(payment_verified_at, NOW()),
               coins_debited = %s,
               coin_hold_status = CASE
                   WHEN %s > 0 OR coin_hold_status = 'HELD' THEN 'SETTLED'
                   ELSE coin_hold_status
               END,
               coupon_hold_status = CASE
                   WHEN %s > 0 OR coupon_hold_status = 'HELD' THEN 'CONSUMED'
                   ELSE coupon_hold_status
               END,
               payment_ref = %s,
               updated_at = NOW()
         WHERE id = %s::uuid
        """,
        (eff_provider, coins_debited, coins_debited, consumed_offers, effective_payment_ref, checkout_id),
    )
    return {**_load_order_detail(cur, order_row), "duplicate": False}


def finalize_checkout(
    checkout_id: str,
    *,
    expected_user_id: Optional[str] = None,
    actor_user_id: Optional[str] = None,
    payment_ref: Optional[str] = None,
    razorpay_order_id: Optional[str] = None,
    razorpay_signature: Optional[str] = None,
    verify_customer_payment: bool = False,
    payment_verified_captured: bool = False,
) -> dict[str, Any]:
    """Atomically finalize a PENDING_PAYMENT checkout into a PAID order."""
    conn = _get_connection()
    expired_conflict = False
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Lock order: commerce_checkouts -> inventory balances (listing_id ASC) -> reservations
                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE id = %s::uuid
                       FOR UPDATE
                    """,
                    (checkout_id,),
                )
                checkout = cur.fetchone()
                if not checkout:
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
                checkout = dict(checkout)
                if expected_user_id is not None and str(checkout["user_id"]) != str(expected_user_id):
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")

                status_val = checkout["status"]
                if status_val == "COMPLETED":
                    cur.execute(
                        "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                        (checkout_id,),
                    )
                    existing_order = cur.fetchone()
                    if not existing_order:
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Checkout is completed but linked order is missing",
                        )
                    return {**_load_order_detail(cur, dict(existing_order)), "duplicate": True}

                if status_val != "PENDING_PAYMENT":
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_CONFLICT",
                        f"Cannot confirm checkout in status {status_val}",
                    )

                linked_res, _ = _ordered_linked_reservations(cur, checkout)
                all_res_active = bool(linked_res) and all(r["status"] == "ACTIVE" for r in linked_res)
                if checkout["is_expired"] and not (payment_verified_captured and all_res_active):
                    _release_checkout_holds_in_cur(
                        cur,
                        checkout=checkout,
                        actor_user_id=actor_user_id,
                        reason="Checkout expired",
                        target_status="EXPIRED",
                        target_payment_status=(
                            "NOT_STARTED"
                            if (checkout.get("payment_status") or "NOT_STARTED") == "NOT_STARTED"
                            else "PAYMENT_EXPIRED"
                        ),
                    )
                    expired_conflict = True
                else:
                    snapshot = checkout.get("items_snapshot_json") or {}
                    if verify_customer_payment and int(checkout["payable_paise"]) > 0:
                        expected_order_id = (
                            checkout.get("payment_order_id")
                            or (
                                (snapshot.get("payment_order") or {}).get("order_id")
                                if isinstance(snapshot.get("payment_order"), dict)
                                else None
                            )
                            or checkout.get("payment_ref")
                        )
                        if razorpay_order_id and expected_order_id and str(razorpay_order_id) != str(expected_order_id):
                            raise CommerceValidationError(
                                "COMMERCE_VALIDATION_ERROR",
                                "Razorpay order ID mismatch",
                            )
                        if not payment_ref or not razorpay_signature or not expected_order_id:
                            raise CommerceValidationError(
                                "COMMERCE_VALIDATION_ERROR",
                                "payment_ref and razorpay_signature are required to confirm a paid checkout",
                            )
                        try:
                            sig_ok = verify_signature(
                                order_id=str(expected_order_id),
                                payment_id=str(payment_ref),
                                signature=str(razorpay_signature),
                                test_mode_only=True,
                            )
                        except RuntimeError as exc:
                            raise CommerceError(
                                "COMMERCE_PAYMENT_PROVIDER_ERROR",
                                "Payment signature verification unavailable",
                                status_code=502,
                            ) from exc
                        if not sig_ok:
                            raise CommerceValidationError(
                                "COMMERCE_VALIDATION_ERROR",
                                "Invalid Razorpay payment signature",
                            )

                    return _finalize_locked_checkout_in_cur(
                        cur,
                        checkout=checkout,
                        actor_user_id=actor_user_id,
                        payment_ref=payment_ref,
                        allow_expired_active=bool(payment_verified_captured and all_res_active),
                    )

        if expired_conflict:
            raise CommerceConflict("COMMERCE_CHECKOUT_CONFLICT", "Checkout has expired")
    finally:
        conn.close()


def cancel_checkout(
    checkout_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    expired_conflict = False
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Lock order: commerce_checkouts -> inventory balances (listing_id ASC) -> reservations
                cur.execute(
                    """
                    SELECT *, (expires_at <= NOW()) AS is_expired
                      FROM public.commerce_checkouts
                     WHERE id = %s::uuid
                       FOR UPDATE
                    """,
                    (checkout_id,),
                )
                checkout = cur.fetchone()
                if not checkout or str(checkout["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
                checkout = dict(checkout)
                if checkout["status"] != "PENDING_PAYMENT":
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_CONFLICT",
                        f"Cannot cancel checkout in status {checkout['status']}",
                    )
                if checkout.get("payment_status") == "PAYMENT_PROCESSING":
                    raise CommerceConflict(
                        "COMMERCE_PAYMENT_PENDING",
                        "Payment is currently being verified; check payment status before cancelling",
                    )

                is_expired = bool(checkout["is_expired"])
                updated_row, _ = _release_checkout_holds_in_cur(
                    cur,
                    checkout=checkout,
                    actor_user_id=user_id,
                    reason="Checkout expired" if is_expired else (reason or "Checkout cancelled"),
                    target_status="EXPIRED" if is_expired else "CANCELLED",
                    target_payment_status=(
                        "PAYMENT_EXPIRED"
                        if is_expired
                        else (
                            "NOT_STARTED"
                            if (checkout.get("payment_status") or "NOT_STARTED") == "NOT_STARTED"
                            else "PAYMENT_CANCELLED"
                        )
                    ),
                )
                updated = _format_checkout(updated_row)
                if is_expired:
                    expired_conflict = True
                else:
                    return updated
        if expired_conflict:
            raise CommerceConflict(
                "COMMERCE_CHECKOUT_EXPIRED",
                "Checkout session has expired and reserved stock has been released",
            )
    finally:
        conn.close()


def sweep_expired_checkouts(
    *,
    limit: int = 100,
    actor_user_id: Optional[str] = None,
) -> dict[str, Any]:
    """Expire overdue PENDING_PAYMENT checkouts (skipping uncertain PAYMENT_PROCESSING) one tx at a time."""
    if isinstance(limit, bool) or limit < 1 or limit > 500:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "limit must be between 1 and 500",
        )
    conn = _get_connection()
    swept_ids: list[str] = []
    released_reservation_count = 0
    try:
        for _ in range(int(limit)):
            with conn:
                with conn.cursor(cursor_factory=RealDictCursor) as cur:
                    cur.execute(
                        """
                        SELECT *
                          FROM public.commerce_checkouts
                         WHERE status = 'PENDING_PAYMENT'
                           AND expires_at <= NOW()
                           AND payment_status <> 'PAYMENT_PROCESSING'
                         ORDER BY expires_at ASC, id ASC
                           FOR UPDATE SKIP LOCKED
                         LIMIT 1
                        """
                    )
                    row = cur.fetchone()
                    if not row:
                        break
                    checkout = dict(row)
                    chk_id = str(checkout["id"])
                    _updated, rel_cnt = _release_checkout_holds_in_cur(
                        cur,
                        checkout=checkout,
                        actor_user_id=actor_user_id,
                        reason="Checkout expired",
                        target_status="EXPIRED",
                        target_payment_status=(
                            "NOT_STARTED"
                            if (checkout.get("payment_status") or "NOT_STARTED") == "NOT_STARTED"
                            else "PAYMENT_EXPIRED"
                        ),
                    )
                    released_reservation_count += rel_cnt
                    swept_ids.append(chk_id)
        return {
            "swept_count": len(swept_ids),
            "released_reservation_count": released_reservation_count,
            "checkout_ids": swept_ids,
        }
    finally:
        conn.close()


def list_user_orders(user_id: str, *, limit: int = 20, offset: int = 0) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT COUNT(*)::int AS total FROM public.commerce_orders WHERE user_id = %s::uuid",
                (user_id,),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                """
                SELECT *
                  FROM public.commerce_orders
                 WHERE user_id = %s::uuid
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                (user_id, limit, offset),
            )
            order_rows = [dict(r) for r in cur.fetchall()]
            items_by_order: dict[str, list[dict[str, Any]]] = {}
            if order_rows:
                order_ids = [str(r["id"]) for r in order_rows]
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_order_items
                     WHERE order_id = ANY(%s::uuid[])
                     ORDER BY order_id ASC, id ASC
                    """,
                    (order_ids,),
                )
                for item_row in cur.fetchall():
                    it = _format_order_item(dict(item_row))
                    items_by_order.setdefault(str(it["order_id"]), []).append(it)
            items = []
            for r in order_rows:
                fmt = _format_order(r)
                fmt["items"] = items_by_order.get(str(fmt["id"]), [])
                items.append(fmt)
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_user_order(user_id: str, order_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *
                  FROM public.commerce_orders
                 WHERE id = %s::uuid AND user_id = %s::uuid
                """,
                (order_id, user_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
            return _load_order_detail(cur, dict(row))
    finally:
        conn.close()


def _cancel_locked_order_in_cur(
    cur,
    *,
    order_row: dict[str, Any],
    actor_user_id: Optional[str],
    reason: Optional[str],
) -> dict[str, Any]:
    """Cancel an already-locked order, restock inventory in listing_id ASC order, and record/trigger refund."""
    order_id = str(order_row["id"])
    user_id = str(order_row["user_id"])
    from_status = str(order_row["status"])

    _ensure_order_shipments_in_cur(cur, order_id, from_status)
    cur.execute(
        """
        SELECT status
          FROM public.commerce_shipments
         WHERE order_id = %s::uuid
         ORDER BY seller_id ASC
           FOR UPDATE
        """,
        (order_id,),
    )
    if any(r["status"] in {"SHIPPED", "DELIVERED"} for r in cur.fetchall()):
        raise CommerceConflict(
            "COMMERCE_ORDER_INVALID_TRANSITION",
            "Cannot cancel order after a shipment has been shipped or delivered",
        )

    cur.execute(
        """
        UPDATE public.commerce_orders
           SET status = 'CANCELLED', updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (order_id,),
    )
    updated_order = dict(cur.fetchone())
    cur.execute(
        """
        INSERT INTO public.commerce_order_status_history
            (order_id, from_status, to_status, actor_user_id, reason, created_at)
        VALUES (%s::uuid, %s, 'CANCELLED', %s::uuid, %s, clock_timestamp())
        """,
        (order_id, from_status, actor_user_id, reason or "Order cancelled"),
    )
    cur.execute(
        """
        UPDATE public.commerce_shipments
           SET status = 'CANCELLED', updated_at = NOW()
         WHERE order_id = %s::uuid AND status <> 'CANCELLED'
        """,
        (order_id,),
    )

    cur.execute(
        """
        SELECT id::text AS id, listing_id::text AS listing_id, quantity
          FROM public.commerce_order_items
         WHERE order_id = %s::uuid
         ORDER BY listing_id ASC, id ASC
        """,
        (order_id,),
    )
    order_items = [dict(r) for r in cur.fetchall()]
    restock_order_items(order_items, order_id, actor_user_id, cur=cur)

    coins_to_refund = _refund_checkout_coins(
        cur,
        order_id=order_id,
        user_id=user_id,
        coin_type=order_row.get("coin_type_used"),
        coins_debited=int(order_row["coins_debited"]),
    )
    payable_paise = int(order_row["payable_paise"])
    raw_payment_ref = (order_row.get("payment_ref") or "").strip()

    try:
        if payable_paise == 0:
            initial_status = "PROCESSED" if coins_to_refund > 0 else "NOT_APPLICABLE"
            cur.execute(
                """
                INSERT INTO public.commerce_order_refunds (
                    order_id, user_id, status, refund_paise, coins_to_refund, reason
                )
                VALUES (%s::uuid, %s::uuid, %s, 0, %s, %s)
                """,
                (order_id, user_id, initial_status, coins_to_refund, reason),
            )
        else:
            cur.execute(
                """
                INSERT INTO public.commerce_order_refunds (
                    order_id, user_id, status, refund_paise, coins_to_refund,
                    provider, provider_payment_id, reason
                )
                VALUES (%s::uuid, %s::uuid, 'PENDING', %s, %s, 'razorpay', %s, %s)
                """,
                (
                    order_id,
                    user_id,
                    payable_paise,
                    coins_to_refund,
                    raw_payment_ref or None,
                    reason,
                ),
            )
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict(
            "COMMERCE_REFUND_CONFLICT",
            "Refund record already exists for order",
        ) from exc

    return _load_order_detail(cur, updated_order)


def _execute_razorpay_refund_and_persist(
    order_id: str,
    *,
    order_number: str,
    user_id: str,
    refund_id: str,
    refund_paise: int,
    raw_payment_ref: str,
    extra_notes: Optional[dict[str, Any]] = None,
) -> tuple[dict[str, Any], Optional[Exception]]:
    """Run external Razorpay lookup/refund outside DB locks, then persist result in a short tx."""
    resolved_payment_id = raw_payment_ref
    provider_exc: Optional[Exception] = None
    ref_res: Optional[dict[str, Any]] = None

    try:
        if resolved_payment_id.startswith("order_"):
            resolved_payment_id = fetch_captured_payment_id_for_order(resolved_payment_id)
        if not resolved_payment_id.startswith("pay_"):
            raise RuntimeError("Missing Razorpay payment_id (pay_...) on order")
        notes = {"order_id": order_id, "order_number": order_number, "user_id": user_id}
        if extra_notes:
            notes.update(extra_notes)
        ref_res = create_razorpay_refund_paise(resolved_payment_id, refund_paise, notes)
    except Exception as exc:
        logger.error(
            "Razorpay refund failed for order_id=%s payment_ref=%s: %s",
            order_id,
            raw_payment_ref,
            exc,
        )
        provider_exc = exc

    backfill_pid = resolved_payment_id if resolved_payment_id.startswith("pay_") else None
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = dict(cur.fetchone())
                cur.execute(
                    "SELECT * FROM public.commerce_order_refunds WHERE id = %s::uuid FOR UPDATE",
                    (refund_id,),
                )
                refund_row = dict(cur.fetchone())

                if backfill_pid and str(order_row.get("payment_ref") or "").strip() != backfill_pid:
                    cur.execute(
                        "UPDATE public.commerce_orders SET payment_ref = %s, updated_at = NOW() WHERE id = %s::uuid",
                        (backfill_pid, order_id),
                    )

                if refund_row["status"] in ("PROCESSED", "NOT_APPLICABLE"):
                    _sync_return_refunded_in_cur(cur, refund_id)
                    return _format_refund(refund_row), None

                if provider_exc is None and ref_res is not None:
                    cur.execute(
                        """
                        UPDATE public.commerce_order_refunds
                           SET status = 'PROCESSED',
                               provider = 'razorpay',
                               provider_payment_id = COALESCE(%s, provider_payment_id),
                               provider_refund_id = %s,
                               error_message = NULL,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (backfill_pid, str(ref_res["refund_id"]), refund_id),
                    )
                    updated_ref = dict(cur.fetchone())
                    _sync_return_refunded_in_cur(cur, refund_id)
                    return _format_refund(updated_ref), None

                cur.execute(
                    """
                    UPDATE public.commerce_order_refunds
                       SET status = 'FAILED',
                           provider = 'razorpay',
                           provider_payment_id = COALESCE(%s, provider_payment_id),
                           error_message = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (backfill_pid, _format_refund_error(provider_exc), refund_id),
                )
                return _format_refund(dict(cur.fetchone())), provider_exc
    finally:
        conn.close()


def _finalize_pending_cancel_refund(detail: dict[str, Any]) -> dict[str, Any]:
    refund = detail.get("refund")
    if not refund or refund["status"] != "PENDING" or int(refund["refund_paise"]) <= 0:
        return detail
    updated_refund, _ = _execute_razorpay_refund_and_persist(
        str(detail["id"]),
        order_number=str(detail["order_number"]),
        user_id=str(detail["user_id"]),
        refund_id=str(refund["id"]),
        refund_paise=int(refund["refund_paise"]),
        raw_payment_ref=(refund.get("provider_payment_id") or detail.get("payment_ref") or "").strip(),
    )
    detail["refund"] = updated_refund
    return detail


def cancel_order_customer(
    order_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Lock order: commerce_orders -> commerce_inventory_balances (listing_id ASC)
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = cur.fetchone()
                if not order_row or str(order_row["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
                order_row = dict(order_row)
                if order_row["status"] != "PAID":
                    raise CommerceConflict(
                        "COMMERCE_ORDER_INVALID_TRANSITION",
                        f"Customer cannot cancel order in status {order_row['status']}",
                    )
                detail = _cancel_locked_order_in_cur(
                    cur,
                    order_row=order_row,
                    actor_user_id=user_id,
                    reason=reason,
                )
    finally:
        conn.close()

    return _finalize_pending_cancel_refund(detail)


def get_user_order_refund(user_id: str, order_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT id FROM public.commerce_orders WHERE id = %s::uuid AND user_id = %s::uuid",
                (order_id, user_id),
            )
            if not cur.fetchone():
                raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
            cur.execute(
                """
                SELECT *
                  FROM public.commerce_order_refunds
                 WHERE order_id = %s::uuid AND user_id = %s::uuid
                 ORDER BY CASE WHEN refund_source = 'CANCELLATION' THEN 0 ELSE 1 END,
                          created_at DESC,
                          id DESC
                 LIMIT 1
                """,
                (order_id, user_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_REFUND_NOT_FOUND", "Refund not found for order")
            return _format_refund(dict(row))
    finally:
        conn.close()


_RETRY_IN_PROGRESS_MARKER = "RETRY_IN_PROGRESS"
_RETRY_LEASE_SECONDS = 60


def retry_order_refund_admin(order_id: str, admin_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Lock order: commerce_orders -> commerce_order_refunds
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = cur.fetchone()
                if not order_row:
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
                order_row = dict(order_row)

                cur.execute(
                    """
                    SELECT *,
                           (error_message = %s AND updated_at > NOW() - (%s * INTERVAL '1 second')) AS retry_lease_active
                      FROM public.commerce_order_refunds
                     WHERE order_id = %s::uuid
                     ORDER BY CASE WHEN status IN ('FAILED', 'PENDING') THEN 0 ELSE 1 END,
                              created_at DESC,
                              id DESC
                     LIMIT 1
                       FOR UPDATE
                    """,
                    (_RETRY_IN_PROGRESS_MARKER, _RETRY_LEASE_SECONDS, order_id),
                )
                refund_row = cur.fetchone()
                if not refund_row:
                    raise CommerceNotFound("COMMERCE_REFUND_NOT_FOUND", "Refund not found for order")
                refund_row = dict(refund_row)

                status_val = refund_row["status"]
                if status_val in ("PROCESSED", "NOT_APPLICABLE"):
                    return {**_format_refund(refund_row), "duplicate": True}
                if status_val not in ("FAILED", "PENDING"):
                    raise CommerceConflict(
                        "COMMERCE_REFUND_CONFLICT",
                        f"Cannot retry refund in status {status_val}",
                    )
                if refund_row.get("retry_lease_active"):
                    raise CommerceConflict(
                        "COMMERCE_REFUND_CONFLICT",
                        "Refund retry is already in progress; please wait before retrying",
                    )

                refund_paise = int(refund_row["refund_paise"])
                if refund_paise == 0:
                    done_status = "PROCESSED" if int(refund_row["coins_to_refund"]) > 0 else "NOT_APPLICABLE"
                    cur.execute(
                        """
                        UPDATE public.commerce_order_refunds
                           SET status = %s, error_message = NULL, updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (done_status, str(refund_row["id"])),
                    )
                    updated_ref = dict(cur.fetchone())
                    _sync_return_refunded_in_cur(cur, str(refund_row["id"]))
                    return {**_format_refund(updated_ref), "duplicate": False}

                raw_payment_ref = (
                    refund_row.get("provider_payment_id") or order_row.get("payment_ref") or ""
                ).strip()
                if not (raw_payment_ref.startswith("pay_") or raw_payment_ref.startswith("order_")):
                    raise CommerceConflict(
                        "COMMERCE_REFUND_CONFLICT",
                        "Cannot retry refund without a valid Razorpay payment_id or order_id",
                    )

                # Claim retry lease before releasing DB locks and calling Razorpay
                cur.execute(
                    """
                    UPDATE public.commerce_order_refunds
                       SET error_message = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    """,
                    (_RETRY_IN_PROGRESS_MARKER, str(refund_row["id"])),
                )
    finally:
        conn.close()

    updated_refund, provider_exc = _execute_razorpay_refund_and_persist(
        order_id,
        order_number=str(order_row["order_number"]),
        user_id=str(order_row["user_id"]),
        refund_id=str(refund_row["id"]),
        refund_paise=refund_paise,
        raw_payment_ref=raw_payment_ref,
        extra_notes={"retried_by": str(admin_id)},
    )
    if provider_exc is not None:
        raise CommerceError(
            "COMMERCE_PAYMENT_PROVIDER_ERROR",
            "Failed to process refund with payment provider",
            status_code=502,
        ) from provider_exc
    return {**updated_refund, "duplicate": False}


def _apply_order_status_transition_in_cur(
    cur,
    *,
    order_id: str,
    from_status: str,
    target_status: str,
    actor_user_id: Optional[str],
    reason: Optional[str],
) -> dict[str, Any]:
    cur.execute(
        """
        UPDATE public.commerce_orders
           SET status = %s, updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (target_status, order_id),
    )
    updated = dict(cur.fetchone())
    cur.execute(
        """
        INSERT INTO public.commerce_order_status_history
            (order_id, from_status, to_status, actor_user_id, reason, created_at)
        VALUES (%s::uuid, %s, %s, %s::uuid, %s, clock_timestamp())
        """,
        (order_id, from_status, target_status, actor_user_id, reason),
    )
    return updated


def update_order_status_admin(
    order_id: str,
    admin_id: str,
    *,
    target_status: str,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    cancelled_detail: Optional[dict[str, Any]] = None
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = cur.fetchone()
                if not order_row:
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
                order_row = dict(order_row)
                from_status = order_row["status"]
                allowed = _ORDER_TRANSITIONS.get(from_status, set())
                if target_status not in allowed:
                    raise CommerceConflict(
                        "COMMERCE_ORDER_INVALID_TRANSITION",
                        f"Cannot transition order from {from_status} to {target_status}",
                    )

                if target_status == "CANCELLED":
                    cancelled_detail = _cancel_locked_order_in_cur(
                        cur,
                        order_row=order_row,
                        actor_user_id=admin_id,
                        reason=reason,
                    )
                else:
                    _ensure_order_shipments_in_cur(cur, order_id, from_status)
                    cur.execute(
                        "SELECT id::text AS id, status FROM public.commerce_shipments WHERE order_id = %s::uuid ORDER BY seller_id ASC FOR UPDATE",
                        (order_id,),
                    )
                    target_rank = _FULFILMENT_RANK[target_status]
                    for s_row in cur.fetchall():
                        if _FULFILMENT_RANK.get(s_row["status"], 0) < target_rank:
                            cur.execute(
                                """
                                UPDATE public.commerce_shipments
                                   SET status = %s,
                                       packed_at = CASE WHEN %s >= 2 THEN COALESCE(packed_at, NOW()) ELSE packed_at END,
                                       shipped_at = CASE WHEN %s >= 3 THEN COALESCE(shipped_at, NOW()) ELSE shipped_at END,
                                       delivered_at = CASE WHEN %s >= 4 THEN COALESCE(delivered_at, NOW()) ELSE delivered_at END,
                                       updated_at = NOW()
                                 WHERE id = %s::uuid
                                """,
                                (target_status, target_rank, target_rank, target_rank, s_row["id"]),
                            )
                    updated = _apply_order_status_transition_in_cur(
                        cur,
                        order_id=order_id,
                        from_status=from_status,
                        target_status=target_status,
                        actor_user_id=admin_id,
                        reason=reason,
                    )
                    return _load_order_detail(cur, updated)
    finally:
        conn.close()

    return _finalize_pending_cancel_refund(cancelled_detail)


def list_seller_orders(
    seller_id: str,
    *,
    status: Optional[str] = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.commerce_sellers WHERE id = %s::uuid",
                (seller_id,),
            )
            if not cur.fetchone():
                raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")

            where_parts = [
                "EXISTS (SELECT 1 FROM public.commerce_order_items i WHERE i.order_id = o.id AND i.seller_id = %s::uuid)"
            ]
            params: list[Any] = [seller_id]
            if status is not None:
                where_parts.append("o.status = %s")
                params.append(status)
            where_sql = " AND ".join(where_parts)

            cur.execute(
                f"SELECT COUNT(*)::int AS total FROM public.commerce_orders o WHERE {where_sql}",
                tuple(params),
            )
            total = int(cur.fetchone()["total"])

            cur.execute(
                f"""
                SELECT o.*,
                       agg.seller_item_count,
                       agg.seller_subtotal_paise,
                       COALESCE(s.status, o.status) AS shipment_status,
                       s.courier_name,
                       s.awb_number,
                       s.tracking_url
                  FROM public.commerce_orders o
                  JOIN (
                      SELECT order_id,
                             COALESCE(SUM(quantity), 0)::int AS seller_item_count,
                             COALESCE(SUM(line_subtotal_paise), 0)::bigint AS seller_subtotal_paise
                        FROM public.commerce_order_items
                       WHERE seller_id = %s::uuid
                       GROUP BY order_id
                  ) agg ON agg.order_id = o.id
                  LEFT JOIN public.commerce_shipments s
                    ON s.order_id = o.id AND s.seller_id = %s::uuid
                 WHERE {where_sql}
                 ORDER BY o.created_at DESC, o.id DESC
                 LIMIT %s OFFSET %s
                """,
                tuple([seller_id, seller_id, *params, limit, offset]),
            )
            items = []
            for r in cur.fetchall():
                row = dict(r)
                formatted = _format_order(row)
                formatted["seller_item_count"] = int(row["seller_item_count"])
                formatted["seller_subtotal_paise"] = int(row["seller_subtotal_paise"])
                formatted["shipment_status"] = row["shipment_status"]
                formatted["courier_name"] = row["courier_name"]
                formatted["awb_number"] = row["awb_number"]
                formatted["tracking_url"] = row["tracking_url"]
                items.append(formatted)
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_seller_order(seller_id: str, order_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT o.*
                  FROM public.commerce_orders o
                 WHERE o.id = %s::uuid
                   AND EXISTS (
                       SELECT 1
                         FROM public.commerce_order_items i
                        WHERE i.order_id = o.id AND i.seller_id = %s::uuid
                   )
                """,
                (order_id, seller_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
            return _load_order_detail(cur, dict(row), seller_id=seller_id)
    finally:
        conn.close()


def update_order_status_seller(
    seller_id: str,
    order_id: str,
    actor_id: str,
    *,
    target_status: str,
    reason: Optional[str] = None,
    courier_name: Optional[str] = None,
    awb_number: Optional[str] = None,
    tracking_url: Optional[str] = None,
) -> dict[str, Any]:
    if target_status not in {"PACKED", "SHIPPED"}:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Sellers may only transition orders to PACKED or SHIPPED",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = cur.fetchone()
                if not order_row:
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
                order_row = dict(order_row)
                cur.execute(
                    """
                    SELECT EXISTS (
                        SELECT 1
                          FROM public.commerce_order_items
                         WHERE order_id = %s::uuid AND seller_id = %s::uuid
                    ) AS owns_items
                    """,
                    (order_id, seller_id),
                )
                if not cur.fetchone()["owns_items"]:
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")

                from_order_status = order_row["status"]
                if from_order_status in {"DELIVERED", "CANCELLED"}:
                    raise CommerceConflict(
                        "COMMERCE_ORDER_INVALID_TRANSITION",
                        f"Cannot transition order from {from_order_status} to {target_status}",
                    )

                _ensure_order_shipments_in_cur(cur, order_id, from_order_status)
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_shipments
                     WHERE order_id = %s::uuid
                     ORDER BY seller_id ASC
                       FOR UPDATE
                    """,
                    (order_id,),
                )
                shipments = [dict(r) for r in cur.fetchall()]
                seller_shipment = next(
                    (s for s in shipments if str(s["seller_id"]) == str(seller_id)),
                    None,
                )
                if not seller_shipment:
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")

                from_ship_status = seller_shipment["status"]
                if target_status not in _ORDER_TRANSITIONS.get(from_ship_status, set()):
                    raise CommerceConflict(
                        "COMMERCE_ORDER_INVALID_TRANSITION",
                        f"Cannot transition shipment from {from_ship_status} to {target_status}",
                    )

                if target_status == "PACKED":
                    cur.execute(
                        """
                        UPDATE public.commerce_shipments
                           SET status = 'PACKED',
                               packed_at = COALESCE(packed_at, NOW()),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (str(seller_shipment["id"]),),
                    )
                else:
                    cur.execute(
                        """
                        UPDATE public.commerce_shipments
                           SET status = 'SHIPPED',
                               shipped_at = COALESCE(shipped_at, NOW()),
                               courier_name = COALESCE(%s, courier_name),
                               awb_number = COALESCE(%s, awb_number),
                               tracking_url = COALESCE(%s, tracking_url),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (courier_name, awb_number, tracking_url, str(seller_shipment["id"])),
                    )

                new_statuses = [
                    target_status if str(s["seller_id"]) == str(seller_id) else s["status"]
                    for s in shipments
                ]
                min_rank = min(_FULFILMENT_RANK.get(st, 0) for st in new_statuses)
                if min_rank >= _FULFILMENT_RANK["SHIPPED"]:
                    derived_status = "SHIPPED"
                elif min_rank >= _FULFILMENT_RANK["PACKED"]:
                    derived_status = "PACKED"
                else:
                    derived_status = from_order_status

                result_order_row = order_row
                if _FULFILMENT_RANK.get(derived_status, 0) > _FULFILMENT_RANK.get(from_order_status, 0):
                    result_order_row = _apply_order_status_transition_in_cur(
                        cur,
                        order_id=order_id,
                        from_status=from_order_status,
                        target_status=derived_status,
                        actor_user_id=actor_id,
                        reason=reason,
                    )
                return _load_order_detail(cur, result_order_row, seller_id=seller_id)
    finally:
        conn.close()


def _upsert_webhook_event_in_cur(
    cur,
    *,
    event_id: str,
    event_type: str,
    provider_order_id: Optional[str],
    provider_payment_id: Optional[str],
    checkout_id: Optional[str],
    processing_status: str,
    payload: dict[str, Any],
    error_message: Optional[str] = None,
) -> tuple[dict[str, Any], bool]:
    """Insert webhook event (or update a prior FAILED attempt); returns (row, is_duplicate)."""
    cur.execute(
        """
        INSERT INTO public.commerce_payment_webhook_events (
            provider, event_id, event_type, provider_order_id, provider_payment_id,
            checkout_id, processing_status, payload_json, error_message
        )
        VALUES ('razorpay', %s, %s, %s, %s, %s::uuid, %s, %s::jsonb, %s)
        ON CONFLICT (event_id) DO UPDATE
            SET processing_status = EXCLUDED.processing_status,
                checkout_id = COALESCE(EXCLUDED.checkout_id, public.commerce_payment_webhook_events.checkout_id),
                error_message = EXCLUDED.error_message
          WHERE public.commerce_payment_webhook_events.processing_status = 'FAILED'
        RETURNING *
        """,
        (
            event_id,
            event_type,
            provider_order_id,
            provider_payment_id,
            checkout_id,
            processing_status,
            json.dumps(payload),
            error_message,
        ),
    )
    inserted = cur.fetchone()
    if inserted:
        return _serialize(dict(inserted)), False

    cur.execute(
        "SELECT * FROM public.commerce_payment_webhook_events WHERE event_id = %s",
        (event_id,),
    )
    existing = dict(cur.fetchone())
    return _serialize(existing), True


def _record_webhook_event(
    *,
    event_id: str,
    event_type: str,
    provider_order_id: Optional[str],
    provider_payment_id: Optional[str],
    checkout_id: Optional[str],
    processing_status: str,
    payload: dict[str, Any],
    error_message: Optional[str] = None,
) -> tuple[dict[str, Any], bool]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                return _upsert_webhook_event_in_cur(
                    cur,
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=provider_payment_id,
                    checkout_id=checkout_id,
                    processing_status=processing_status,
                    payload=payload,
                    error_message=error_message,
                )
    finally:
        conn.close()


def _process_refund_webhook(
    *,
    event_id: str,
    event_type: str,
    provider_order_id: Optional[str],
    provider_payment_id: Optional[str],
    ref_entity: dict[str, Any],
    payload: dict[str, Any],
) -> dict[str, Any]:
    raw_rfnd_id = ref_entity.get("id")
    provider_refund_id = str(raw_rfnd_id).strip() if raw_rfnd_id and str(raw_rfnd_id).strip() else None
    raw_ref_pay_id = ref_entity.get("payment_id")
    refund_payment_id = str(raw_ref_pay_id).strip() if raw_ref_pay_id and str(raw_ref_pay_id).strip() else None
    effective_payment_id = refund_payment_id or provider_payment_id

    if not provider_refund_id and not effective_payment_id:
        ev, dup = _record_webhook_event(
            event_id=event_id,
            event_type=event_type,
            provider_order_id=provider_order_id,
            provider_payment_id=effective_payment_id,
            checkout_id=None,
            processing_status="IGNORED",
            payload=payload,
            error_message="Missing refund id and payment_id",
        )
        return {
            "ok": True,
            "duplicate": dup,
            "event_id": event_id,
            "processing_status": ev["processing_status"],
            "checkout_id": None,
        }

    raw_amt = ref_entity.get("amount")
    webhook_amount_paise = int(raw_amt) if raw_amt is not None and not isinstance(raw_amt, bool) else None

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT r.*, o.checkout_id::text AS order_checkout_id
                      FROM public.commerce_order_refunds r
                      JOIN public.commerce_orders o ON o.id = r.order_id
                     WHERE (%s IS NOT NULL AND r.provider_refund_id = %s)
                        OR (%s IS NOT NULL AND (r.provider_payment_id = %s OR o.payment_ref = %s))
                     ORDER BY CASE WHEN %s IS NOT NULL AND r.provider_refund_id = %s THEN 0 ELSE 1 END,
                              CASE WHEN r.status IN ('PENDING', 'FAILED') THEN 0 ELSE 1 END,
                              CASE WHEN %s IS NOT NULL AND r.refund_paise = %s THEN 0 ELSE 1 END,
                              r.created_at DESC,
                              r.id DESC
                     LIMIT 1
                       FOR UPDATE OF r
                    """,
                    (
                        provider_refund_id,
                        provider_refund_id,
                        effective_payment_id,
                        effective_payment_id,
                        effective_payment_id,
                        provider_refund_id,
                        provider_refund_id,
                        webhook_amount_paise,
                        webhook_amount_paise,
                    ),
                )
                locked_refund = cur.fetchone()
                if not locked_refund:
                    logger.info(
                        "Ignoring Razorpay %s webhook event_id=%s: no matching refund row (rfnd=%s, pay=%s)",
                        event_type,
                        event_id,
                        provider_refund_id,
                        effective_payment_id,
                    )
                    ev, dup = _upsert_webhook_event_in_cur(
                        cur,
                        event_id=event_id,
                        event_type=event_type,
                        provider_order_id=provider_order_id,
                        provider_payment_id=effective_payment_id,
                        checkout_id=None,
                        processing_status="IGNORED",
                        payload=payload,
                        error_message="No matching commerce_order_refunds row found",
                    )
                    return {
                        "ok": True,
                        "duplicate": dup,
                        "event_id": event_id,
                        "processing_status": ev["processing_status"],
                        "checkout_id": None,
                    }

                locked_refund = dict(locked_refund)
                order_checkout_id = locked_refund["order_checkout_id"]
                current_status = locked_refund["status"]

                if event_type == "refund.processed":
                    if current_status == "NOT_APPLICABLE":
                        proc_status = "IGNORED"
                        err_msg = "Refund is NOT_APPLICABLE"
                    else:
                        if current_status != "PROCESSED" or (
                            provider_refund_id and not locked_refund.get("provider_refund_id")
                        ):
                            cur.execute(
                                """
                                UPDATE public.commerce_order_refunds
                                   SET status = 'PROCESSED',
                                       provider = COALESCE(provider, 'razorpay'),
                                       provider_payment_id = COALESCE(provider_payment_id, %s),
                                       provider_refund_id = COALESCE(provider_refund_id, %s),
                                       error_message = NULL,
                                       updated_at = NOW()
                                 WHERE id = %s::uuid
                                """,
                                (effective_payment_id, provider_refund_id, str(locked_refund["id"])),
                            )
                        _sync_return_refunded_in_cur(cur, str(locked_refund["id"]))
                        proc_status = "PROCESSED"
                        err_msg = None
                else:
                    # refund.failed
                    if current_status == "PROCESSED":
                        proc_status = "IGNORED"
                        err_msg = "Refund already PROCESSED; ignoring refund.failed"
                    elif current_status == "NOT_APPLICABLE":
                        proc_status = "IGNORED"
                        err_msg = "Refund is NOT_APPLICABLE"
                    else:
                        raw_err = (
                            ref_entity.get("error_description")
                            or ref_entity.get("error_reason")
                            or ref_entity.get("error_code")
                            or (
                                ref_entity.get("error", {}).get("description")
                                if isinstance(ref_entity.get("error"), dict)
                                else None
                            )
                        )
                        failure_reason = (
                            str(raw_err).strip()[:500]
                            if raw_err and str(raw_err).strip()
                            else "Razorpay refund.failed"
                        )
                        cur.execute(
                            """
                            UPDATE public.commerce_order_refunds
                               SET status = 'FAILED',
                                   provider = COALESCE(provider, 'razorpay'),
                                   provider_payment_id = COALESCE(provider_payment_id, %s),
                                   provider_refund_id = COALESCE(provider_refund_id, %s),
                                   error_message = %s,
                                   updated_at = NOW()
                             WHERE id = %s::uuid
                            """,
                            (
                                effective_payment_id,
                                provider_refund_id,
                                failure_reason,
                                str(locked_refund["id"]),
                            ),
                        )
                        proc_status = "PROCESSED"
                        err_msg = None

                ev, dup = _upsert_webhook_event_in_cur(
                    cur,
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=effective_payment_id,
                    checkout_id=order_checkout_id,
                    processing_status=proc_status,
                    payload=payload,
                    error_message=err_msg,
                )
                return {
                    "ok": True,
                    "duplicate": dup,
                    "event_id": event_id,
                    "processing_status": ev["processing_status"],
                    "checkout_id": order_checkout_id,
                    "order_id": str(locked_refund["order_id"]),
                    "refund_id": str(locked_refund["id"]),
                }
    finally:
        conn.close()


def process_razorpay_webhook(
    *,
    raw_body: bytes,
    payload: dict[str, Any],
    header_event_id: Optional[str] = None,
) -> dict[str, Any]:
    raw_eid = payload.get("event_id") or payload.get("id") or header_event_id
    event_id = (
        str(raw_eid).strip()[:256]
        if raw_eid and str(raw_eid).strip()
        else f"sha256:{hashlib.sha256(raw_body).hexdigest()}"
    )
    event_type = str(payload.get("event") or "unknown").strip() or "unknown"

    payload_obj = payload.get("payload") if isinstance(payload.get("payload"), dict) else {}
    pay_wrap = payload_obj.get("payment") if isinstance(payload_obj.get("payment"), dict) else {}
    ord_wrap = payload_obj.get("order") if isinstance(payload_obj.get("order"), dict) else {}
    ref_wrap = payload_obj.get("refund") if isinstance(payload_obj.get("refund"), dict) else {}
    pay_entity = pay_wrap.get("entity") if isinstance(pay_wrap.get("entity"), dict) else {}
    ord_entity = ord_wrap.get("entity") if isinstance(ord_wrap.get("entity"), dict) else {}
    ref_entity = ref_wrap.get("entity") if isinstance(ref_wrap.get("entity"), dict) else {}

    raw_pay_id = pay_entity.get("id") or ord_entity.get("payment_id")
    provider_payment_id = str(raw_pay_id).strip() if raw_pay_id and str(raw_pay_id).strip() else None
    raw_order_id = pay_entity.get("order_id") or ord_entity.get("id")
    provider_order_id = str(raw_order_id).strip() if raw_order_id and str(raw_order_id).strip() else None

    conn = _get_connection()
    checkout_id: Optional[str] = None
    checkout_payable_paise: int = 0
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_payment_webhook_events WHERE event_id = %s",
                (event_id,),
            )
            existing = cur.fetchone()
            if existing and existing["processing_status"] in ("PROCESSED", "IGNORED"):
                ex = _serialize(dict(existing))
                return {
                    "ok": True,
                    "duplicate": True,
                    "event_id": event_id,
                    "processing_status": ex["processing_status"],
                    "checkout_id": ex["checkout_id"],
                }

            if provider_order_id and event_type not in ("refund.processed", "refund.failed"):
                cur.execute(
                    """
                    SELECT id::text AS id, payable_paise
                      FROM public.commerce_checkouts
                     WHERE payment_order_id = %s
                        OR payment_ref = %s
                        OR (items_snapshot_json->'payment_order'->>'order_id') = %s
                     ORDER BY created_at DESC
                     LIMIT 1
                    """,
                    (provider_order_id, provider_order_id, provider_order_id),
                )
                chk = cur.fetchone()
                if chk:
                    checkout_id = str(chk["id"])
                    checkout_payable_paise = int(chk["payable_paise"])
    finally:
        conn.close()

    if event_type in ("refund.processed", "refund.failed"):
        try:
            return _process_refund_webhook(
                event_id=event_id,
                event_type=event_type,
                provider_order_id=provider_order_id,
                provider_payment_id=provider_payment_id,
                ref_entity=ref_entity,
                payload=payload,
            )
        except Exception as exc:
            logger.error("Failed processing Razorpay commerce webhook event_id=%s: %s", event_id, exc)
            try:
                _record_webhook_event(
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=str(ref_entity.get("payment_id") or provider_payment_id or "").strip() or None,
                    checkout_id=None,
                    processing_status="FAILED",
                    payload=payload,
                    error_message=type(exc).__name__,
                )
            except Exception:
                pass
            raise

    if not provider_order_id or not checkout_id:
        reason = "Missing provider_order_id" if not provider_order_id else "Non-commerce or unknown provider_order_id"
        ev, dup = _record_webhook_event(
            event_id=event_id,
            event_type=event_type,
            provider_order_id=provider_order_id,
            provider_payment_id=provider_payment_id,
            checkout_id=None,
            processing_status="IGNORED",
            payload=payload,
            error_message=reason,
        )
        return {
            "ok": True,
            "duplicate": dup,
            "event_id": event_id,
            "processing_status": ev["processing_status"],
            "checkout_id": None,
        }

    try:
        if event_type in ("payment.captured", "order.paid"):
            captured_amt = pay_entity.get("amount") if pay_entity.get("amount") is not None else ord_entity.get("amount")
            pay_currency = pay_entity.get("currency") or ord_entity.get("currency")
            pay_status_str = str(pay_entity.get("status") or "").strip().lower()
            ord_status_str = str(ord_entity.get("status") or "").strip().lower()

            ignore_reason: Optional[str] = None
            if pay_entity and pay_status_str and pay_status_str != "captured" and pay_entity.get("captured") is not True:
                ignore_reason = f"Payment status is {pay_status_str}, not captured"
            elif event_type == "order.paid" and not pay_entity and ord_status_str and ord_status_str != "paid":
                ignore_reason = f"Order status is {ord_status_str}, not paid"
            elif pay_entity.get("order_id") and str(pay_entity.get("order_id")).strip() != provider_order_id:
                ignore_reason = f"Payment order_id mismatch: {pay_entity.get('order_id')} != {provider_order_id}"
            elif captured_amt is None or int(captured_amt) != checkout_payable_paise:
                ignore_reason = f"Captured amount {captured_amt} does not match payable_paise {checkout_payable_paise}"
            elif pay_currency is not None and str(pay_currency).strip().upper() != "INR":
                ignore_reason = f"Currency {pay_currency} does not match INR"

            if ignore_reason is not None:
                ev, dup = _record_webhook_event(
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=provider_payment_id,
                    checkout_id=checkout_id,
                    processing_status="IGNORED",
                    payload=payload,
                    error_message=ignore_reason,
                )
                return {
                    "ok": True,
                    "duplicate": dup,
                    "event_id": event_id,
                    "processing_status": ev["processing_status"],
                    "checkout_id": checkout_id,
                }
            try:
                order = finalize_checkout(
                    checkout_id,
                    expected_user_id=None,
                    actor_user_id=None,
                    payment_ref=provider_payment_id or provider_order_id,
                    payment_verified_captured=True,
                )
                ev, dup = _record_webhook_event(
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=provider_payment_id,
                    checkout_id=checkout_id,
                    processing_status="PROCESSED",
                    payload=payload,
                    error_message=None,
                )
                return {
                    "ok": True,
                    "duplicate": dup,
                    "event_id": event_id,
                    "processing_status": ev["processing_status"],
                    "checkout_id": checkout_id,
                    "order_id": order["id"],
                }
            except CommerceConflict as exc:
                if (
                    provider_payment_id
                    and provider_payment_id.startswith("pay_")
                    and checkout_payable_paise > 0
                ):
                    try:
                        ensure_razorpay_test_mode()
                        create_razorpay_refund_paise(
                            provider_payment_id,
                            checkout_payable_paise,
                            notes={"checkout_id": checkout_id, "reason": "late_capture_after_expiry"},
                        )
                    except Exception:
                        pass
                ev, dup = _record_webhook_event(
                    event_id=event_id,
                    event_type=event_type,
                    provider_order_id=provider_order_id,
                    provider_payment_id=provider_payment_id,
                    checkout_id=checkout_id,
                    processing_status="IGNORED",
                    payload=payload,
                    error_message=f"Capture received for non-confirmable checkout: {exc.message}",
                )
                return {
                    "ok": True,
                    "duplicate": dup,
                    "event_id": event_id,
                    "processing_status": ev["processing_status"],
                    "checkout_id": checkout_id,
                }

        if event_type == "payment.failed":
            fail_conn = _get_connection()
            try:
                with fail_conn:
                    with fail_conn.cursor(cursor_factory=RealDictCursor) as cur:
                        cur.execute(
                            "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                            (checkout_id,),
                        )
                        locked_chk = dict(cur.fetchone())
                        if (
                            locked_chk["status"] == "PENDING_PAYMENT"
                            and locked_chk.get("payment_status") != "PAYMENT_CAPTURED"
                        ):
                            raw_err = (
                                pay_entity.get("error_description")
                                or pay_entity.get("error_reason")
                                or pay_entity.get("error_code")
                            )
                            fail_reason = (
                                str(raw_err).strip()[:500]
                                if raw_err and str(raw_err).strip()
                                else "Razorpay payment.failed"
                            )
                            _release_checkout_holds_in_cur(
                                cur,
                                checkout=locked_chk,
                                actor_user_id=None,
                                reason="Razorpay payment.failed",
                                target_status="FAILED",
                                target_payment_status="PAYMENT_FAILED",
                                failure_reason=fail_reason,
                            )
                            proc_status = "PROCESSED"
                            err_msg = None
                        else:
                            proc_status = "IGNORED"
                            err_msg = f"Checkout already in status {locked_chk['status']}"

                        ev, dup = _upsert_webhook_event_in_cur(
                            cur,
                            event_id=event_id,
                            event_type=event_type,
                            provider_order_id=provider_order_id,
                            provider_payment_id=provider_payment_id,
                            checkout_id=checkout_id,
                            processing_status=proc_status,
                            payload=payload,
                            error_message=err_msg,
                        )
                        return {
                            "ok": True,
                            "duplicate": dup,
                            "event_id": event_id,
                            "processing_status": ev["processing_status"],
                            "checkout_id": checkout_id,
                        }
            finally:
                fail_conn.close()

        ev, dup = _record_webhook_event(
            event_id=event_id,
            event_type=event_type,
            provider_order_id=provider_order_id,
            provider_payment_id=provider_payment_id,
            checkout_id=checkout_id,
            processing_status="IGNORED",
            payload=payload,
            error_message=f"Unhandled event_type: {event_type}",
        )
        return {
            "ok": True,
            "duplicate": dup,
            "event_id": event_id,
            "processing_status": ev["processing_status"],
            "checkout_id": checkout_id,
        }
    except Exception as exc:
        logger.error("Failed processing Razorpay commerce webhook event_id=%s: %s", event_id, exc)
        try:
            _record_webhook_event(
                event_id=event_id,
                event_type=event_type,
                provider_order_id=provider_order_id,
                provider_payment_id=provider_payment_id,
                checkout_id=checkout_id,
                processing_status="FAILED",
                payload=payload,
                error_message=type(exc).__name__,
            )
        except Exception:
            pass
        raise


def create_order_return(
    order_id: str,
    user_id: str,
    *,
    order_item_id: str,
    quantity: int,
    reason: str,
) -> dict[str, Any]:
    if isinstance(quantity, bool) or quantity <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "quantity must be > 0")
    clean_reason = (reason or "").strip()
    if not clean_reason or len(clean_reason) > 1000:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "reason must be 1-1000 characters")

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = cur.fetchone()
                if not order_row or str(order_row["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_ORDER_NOT_FOUND", "Order not found")
                order_row = dict(order_row)

                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_order_items
                     WHERE id = %s::uuid AND order_id = %s::uuid
                       FOR UPDATE
                    """,
                    (order_item_id, order_id),
                )
                item_row = cur.fetchone()
                if not item_row:
                    raise CommerceNotFound("COMMERCE_ORDER_ITEM_NOT_FOUND", "Order item not found")
                item_row = dict(item_row)

                is_delivered = order_row["status"] == "DELIVERED"
                if not is_delivered:
                    cur.execute(
                        """
                        SELECT status
                          FROM public.commerce_shipments
                         WHERE order_id = %s::uuid AND seller_id = %s::uuid
                        """,
                        (order_id, str(item_row["seller_id"])),
                    )
                    ship_row = cur.fetchone()
                    is_delivered = bool(ship_row and ship_row["status"] == "DELIVERED")
                if not is_delivered:
                    raise CommerceConflict(
                        "COMMERCE_RETURN_INVALID_STATE",
                        f"Returns are only allowed after delivery (current order status: {order_row['status']})",
                    )

                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_order_returns
                     WHERE order_id = %s::uuid
                     ORDER BY created_at ASC, id ASC
                       FOR UPDATE
                    """,
                    (order_id,),
                )
                existing_returns = [dict(r) for r in cur.fetchall()]
                active_item_qty = sum(
                    int(r["quantity"])
                    for r in existing_returns
                    if str(r["order_item_id"]) == str(order_item_id) and r["status"] != "REJECTED"
                )
                remaining_qty = int(item_row["quantity"]) - active_item_qty
                if quantity > remaining_qty:
                    raise CommerceConflict(
                        "COMMERCE_RETURN_QTY_EXCEEDED",
                        f"Requested return quantity {quantity} exceeds remaining returnable quantity {remaining_qty}",
                    )

                item_snap = item_row.get("item_snapshot_json") or {}
                item_qty = int(item_row["quantity"])
                item_line_sub = int(item_row["line_subtotal_paise"])
                item_gross_paise = (item_line_sub * int(quantity)) // item_qty
                order_subtotal = int(order_row["subtotal_paise"])
                order_coin_discount = int(order_row["coin_discount_paise"])
                order_payable = int(order_row["payable_paise"])

                already_coin_paise = sum(
                    int(r["coin_refund_paise"]) for r in existing_returns if r["status"] != "REJECTED"
                )
                already_fiat_paise = sum(
                    int(r["refund_amount_paise"]) for r in existing_returns if r["status"] != "REJECTED"
                )
                if isinstance(item_snap, dict) and "coin_discount_paise" in item_snap:
                    item_coin_total = max(0, int(item_snap["coin_discount_paise"] or 0))
                    item_fiat_total = max(0, item_line_sub - item_coin_total)
                    prev_item_returns = [
                        r for r in existing_returns
                        if str(r["order_item_id"]) == str(order_item_id) and r["status"] != "REJECTED"
                    ]
                    already_item_coin_paise = sum(int(r["coin_refund_paise"]) for r in prev_item_returns)
                    already_item_fiat_paise = sum(int(r["refund_amount_paise"]) for r in prev_item_returns)
                    if int(quantity) == remaining_qty:
                        raw_coin_paise = max(0, item_coin_total - already_item_coin_paise)
                        raw_refund_paise = max(0, item_fiat_total - already_item_fiat_paise)
                    else:
                        raw_coin_paise = min(
                            (item_coin_total * int(quantity)) // item_qty,
                            max(0, item_coin_total - already_item_coin_paise),
                        )
                        raw_refund_paise = min(
                            max(0, item_gross_paise - raw_coin_paise),
                            max(0, item_fiat_total - already_item_fiat_paise),
                        )
                    coin_refund_paise = min(raw_coin_paise, max(0, order_coin_discount - already_coin_paise))
                    refund_amount_paise = min(raw_refund_paise, max(0, order_payable - already_fiat_paise))
                else:
                    if order_subtotal > 0 and order_coin_discount > 0:
                        raw_coin_paise = (item_gross_paise * order_coin_discount) // order_subtotal
                        coin_refund_paise = min(raw_coin_paise, max(0, order_coin_discount - already_coin_paise))
                    else:
                        coin_refund_paise = 0

                    raw_refund_paise = max(0, item_gross_paise - coin_refund_paise)
                    refund_amount_paise = min(raw_refund_paise, max(0, order_payable - already_fiat_paise))

                cur.execute(
                    """
                    INSERT INTO public.commerce_order_returns (
                        order_id, order_item_id, user_id, seller_id,
                        quantity, reason, status, restock_approved,
                        refund_amount_paise, coin_refund_paise
                    )
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, 'REQUESTED', false, %s, %s)
                    RETURNING *
                    """,
                    (
                        order_id,
                        order_item_id,
                        user_id,
                        str(item_row["seller_id"]),
                        int(quantity),
                        clean_reason,
                        refund_amount_paise,
                        coin_refund_paise,
                    ),
                )
                return _format_return(dict(cur.fetchone()), None)
    finally:
        conn.close()


def list_order_returns_admin(
    *,
    status: Optional[str] = None,
    order_id: Optional[str] = None,
    seller_id: Optional[str] = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    where_parts: list[str] = []
    params: list[Any] = []
    if status is not None:
        where_parts.append("r.status = %s")
        params.append(status)
    if order_id is not None:
        where_parts.append("r.order_id = %s::uuid")
        params.append(order_id)
    if seller_id is not None:
        where_parts.append("r.seller_id = %s::uuid")
        params.append(seller_id)
    where_sql = f"WHERE {' AND '.join(where_parts)}" if where_parts else ""

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT COUNT(*)::int AS total FROM public.commerce_order_returns r {where_sql}",
                tuple(params),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT r.*
                  FROM public.commerce_order_returns r
                  {where_sql}
                 ORDER BY r.created_at DESC, r.id DESC
                 LIMIT %s OFFSET %s
                """,
                tuple([*params, limit, offset]),
            )
            rows = [dict(r) for r in cur.fetchall()]
            ref_ids = [str(r["refund_id"]) for r in rows if r.get("refund_id")]
            refunds_by_id: dict[str, dict[str, Any]] = {}
            if ref_ids:
                cur.execute(
                    "SELECT * FROM public.commerce_order_refunds WHERE id = ANY(%s::uuid[])",
                    (ref_ids,),
                )
                for rr in cur.fetchall():
                    rrd = dict(rr)
                    refunds_by_id[str(rrd["id"])] = rrd
            items = [
                _format_return(r, refunds_by_id.get(str(r["refund_id"])) if r.get("refund_id") else None)
                for r in rows
            ]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_order_return_admin(return_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_order_returns WHERE id = %s::uuid",
                (return_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_RETURN_NOT_FOUND", "Return request not found")
            return _load_return_detail_in_cur(cur, dict(row))
    finally:
        conn.close()


def update_order_return_admin(
    return_id: str,
    admin_id: str,
    *,
    target_status: str,
    restock_approved: Optional[bool] = None,
    admin_note: Optional[str] = None,
) -> dict[str, Any]:
    phase2_ctx: Optional[dict[str, Any]] = None
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT order_id::text AS order_id FROM public.commerce_order_returns WHERE id = %s::uuid",
                    (return_id,),
                )
                pre = cur.fetchone()
                if not pre:
                    raise CommerceNotFound("COMMERCE_RETURN_NOT_FOUND", "Return request not found")
                order_id = str(pre["order_id"])

                # Lock order: commerce_orders -> commerce_order_returns -> inventory/wallet/refunds
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE id = %s::uuid FOR UPDATE",
                    (order_id,),
                )
                order_row = dict(cur.fetchone())
                cur.execute(
                    "SELECT * FROM public.commerce_order_returns WHERE id = %s::uuid FOR UPDATE",
                    (return_id,),
                )
                ret_row = dict(cur.fetchone())

                from_status = str(ret_row["status"])
                if target_status not in _RETURN_TRANSITIONS.get(from_status, set()):
                    raise CommerceConflict(
                        "COMMERCE_RETURN_INVALID_TRANSITION",
                        f"Cannot transition return from {from_status} to {target_status}",
                    )

                if target_status in ("APPROVED", "REJECTED"):
                    cur.execute(
                        """
                        UPDATE public.commerce_order_returns
                           SET status = %s,
                               admin_note = COALESCE(%s, admin_note),
                               resolved_at = CASE WHEN %s = 'REJECTED' THEN NOW() ELSE resolved_at END,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (target_status, admin_note, target_status, return_id),
                    )
                    return _load_return_detail_in_cur(cur, dict(cur.fetchone()))

                # target_status == "RECEIVED": Phase 1 (DB Tx)
                do_restock = bool(restock_approved) if restock_approved is not None else False
                cur.execute(
                    "SELECT * FROM public.commerce_order_items WHERE id = %s::uuid FOR UPDATE",
                    (str(ret_row["order_item_id"]),),
                )
                item_row = dict(cur.fetchone())

                if do_restock:
                    restock_order_items(
                        [
                            {
                                "id": str(item_row["id"]),
                                "listing_id": str(item_row["listing_id"]),
                                "quantity": int(ret_row["quantity"]),
                            }
                        ],
                        order_id,
                        admin_id,
                        cur=cur,
                        action="RETURN_RESTOCK",
                        reason=f"Order return {return_id} received",
                    )

                order_coins_debited = int(order_row["coins_debited"])
                order_coin_discount = int(order_row["coin_discount_paise"])
                coin_refund_paise = int(ret_row["coin_refund_paise"])
                item_snap = item_row.get("item_snapshot_json") or {}
                item_qty = int(item_row["quantity"])
                ret_qty = int(ret_row["quantity"])

                if order_coins_debited > 0:
                    cur.execute(
                        "SELECT COALESCE(SUM(coins_to_refund), 0)::bigint AS refunded_coins FROM public.commerce_order_refunds WHERE order_id = %s::uuid",
                        (order_id,),
                    )
                    already_order_coins = int(cur.fetchone()["refunded_coins"])
                    remaining_order_coins = max(0, order_coins_debited - already_order_coins)

                    if isinstance(item_snap, dict) and "coins_allocated" in item_snap:
                        item_coins_total = max(0, int(item_snap["coins_allocated"] or 0))
                        if item_coins_total == 0:
                            coins_planned = 0
                        else:
                            cur.execute(
                                """
                                SELECT COALESCE(SUM(r.quantity), 0)::bigint AS received_qty,
                                       COALESCE(SUM(rf.coins_to_refund), 0)::bigint AS refunded_coins
                                  FROM public.commerce_order_returns r
                                  LEFT JOIN public.commerce_order_refunds rf ON rf.id = r.refund_id
                                 WHERE r.order_item_id = %s::uuid
                                   AND r.id <> %s::uuid
                                   AND r.status IN ('RECEIVED', 'REFUNDED')
                                """,
                                (str(item_row["id"]), return_id),
                            )
                            item_prev = cur.fetchone()
                            already_item_qty = int(item_prev["received_qty"])
                            already_item_coins = int(item_prev["refunded_coins"])
                            remaining_item_coins = max(0, item_coins_total - already_item_coins)
                            if already_item_qty + ret_qty >= item_qty:
                                raw_coins = remaining_item_coins
                            else:
                                raw_coins = (item_coins_total * ret_qty) // item_qty
                            coins_planned = min(raw_coins, remaining_item_coins, remaining_order_coins)
                    elif order_coin_discount > 0 and coin_refund_paise > 0:
                        cur.execute(
                            "SELECT COALESCE(SUM(quantity), 0)::bigint AS total_item_qty FROM public.commerce_order_items WHERE order_id = %s::uuid",
                            (order_id,),
                        )
                        total_order_item_qty = int(cur.fetchone()["total_item_qty"])
                        cur.execute(
                            """
                            SELECT COALESCE(SUM(quantity), 0)::bigint AS received_qty
                              FROM public.commerce_order_returns
                             WHERE order_id = %s::uuid
                               AND id <> %s::uuid
                               AND status IN ('RECEIVED', 'REFUNDED')
                            """,
                            (order_id, return_id),
                        )
                        already_order_received_qty = int(cur.fetchone()["received_qty"])
                        if total_order_item_qty > 0 and already_order_received_qty + ret_qty >= total_order_item_qty:
                            raw_coins = remaining_order_coins
                        else:
                            raw_coins = (coin_refund_paise * order_coins_debited) // order_coin_discount
                        coins_planned = min(raw_coins, remaining_order_coins)
                    else:
                        coins_planned = 0
                else:
                    coins_planned = 0

                coins_refunded = _refund_checkout_coins(
                    cur,
                    order_id=order_id,
                    user_id=str(order_row["user_id"]),
                    coin_type=order_row.get("coin_type_used"),
                    coins_debited=coins_planned,
                    idempotency_key=f"commerce:return:refund:{return_id}",
                    source_reference=return_id,
                    description=f"Commerce return refund {return_id}",
                    metadata={"order_id": order_id, "return_id": return_id},
                )

                refund_paise = int(ret_row["refund_amount_paise"])
                raw_payment_ref = (order_row.get("payment_ref") or "").strip()

                if refund_paise == 0:
                    initial_ref_status = "PROCESSED" if coins_refunded > 0 else "NOT_APPLICABLE"
                    cur.execute(
                        """
                        INSERT INTO public.commerce_order_refunds (
                            order_id, user_id, status, refund_paise, coins_to_refund, reason, refund_source
                        )
                        VALUES (%s::uuid, %s::uuid, %s, 0, %s, %s, 'RETURN')
                        RETURNING *
                        """,
                        (order_id, str(order_row["user_id"]), initial_ref_status, coins_refunded, ret_row["reason"]),
                    )
                    inserted_refund = dict(cur.fetchone())
                    cur.execute(
                        """
                        UPDATE public.commerce_order_returns
                           SET status = 'REFUNDED',
                               restock_approved = %s,
                               refund_id = %s::uuid,
                               admin_note = COALESCE(%s, admin_note),
                               resolved_at = NOW(),
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        RETURNING *
                        """,
                        (do_restock, str(inserted_refund["id"]), admin_note, return_id),
                    )
                    return _format_return(dict(cur.fetchone()), inserted_refund)

                cur.execute(
                    """
                    INSERT INTO public.commerce_order_refunds (
                        order_id, user_id, status, refund_paise, coins_to_refund,
                        provider, provider_payment_id, reason, refund_source
                    )
                    VALUES (%s::uuid, %s::uuid, 'PENDING', %s, %s, 'razorpay', %s, %s, 'RETURN')
                    RETURNING *
                    """,
                    (
                        order_id,
                        str(order_row["user_id"]),
                        refund_paise,
                        coins_refunded,
                        raw_payment_ref or None,
                        ret_row["reason"],
                    ),
                )
                inserted_refund = dict(cur.fetchone())
                cur.execute(
                    """
                    UPDATE public.commerce_order_returns
                       SET status = 'RECEIVED',
                           restock_approved = %s,
                           refund_id = %s::uuid,
                           admin_note = COALESCE(%s, admin_note),
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    """,
                    (do_restock, str(inserted_refund["id"]), admin_note, return_id),
                )
                phase2_ctx = {
                    "order_id": order_id,
                    "order_number": str(order_row["order_number"]),
                    "user_id": str(order_row["user_id"]),
                    "refund_id": str(inserted_refund["id"]),
                    "refund_paise": refund_paise,
                    "raw_payment_ref": raw_payment_ref,
                }
    finally:
        conn.close()

    # Phase 2: Call Razorpay outside DB locks, then update refund & advance return to REFUNDED
    _execute_razorpay_refund_and_persist(
        phase2_ctx["order_id"],
        order_number=phase2_ctx["order_number"],
        user_id=phase2_ctx["user_id"],
        refund_id=phase2_ctx["refund_id"],
        refund_paise=phase2_ctx["refund_paise"],
        raw_payment_ref=phase2_ctx["raw_payment_ref"],
        extra_notes={"return_id": return_id},
    )
    return get_order_return_admin(return_id)


def _is_rzp_captured(pay: dict[str, Any]) -> bool:
    return str(pay.get("status") or "").strip().lower() == "captured" or pay.get("captured") is True


def _verify_razorpay_captured_payment(
    *,
    payment_id: str,
    expected_order_id: str,
    expected_amount_paise: int,
    expected_currency: str = "INR",
    signature: Optional[str] = None,
) -> tuple[str, dict[str, Any]]:
    """Verify Razorpay signature and server-side payment status/order/amount/currency."""
    try:
        ensure_razorpay_test_mode()
    except RuntimeError as exc:
        raise CommerceError("COMMERCE_PAYMENT_PROVIDER_ERROR", str(exc), status_code=502) from exc

    if signature is not None:
        try:
            sig_ok = verify_signature(
                order_id=expected_order_id,
                payment_id=payment_id,
                signature=signature,
                test_mode_only=True,
            )
        except RuntimeError as exc:
            raise CommerceError(
                "COMMERCE_PAYMENT_PROVIDER_ERROR",
                "Payment signature verification unavailable",
                status_code=502,
            ) from exc
        if not sig_ok:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "Invalid Razorpay payment signature",
            )

    try:
        pay = fetch_razorpay_payment(payment_id, test_mode_only=True)
    except ValueError as exc:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", str(exc)) from exc
    except RuntimeError as exc:
        raise CommerceError(
            "COMMERCE_PAYMENT_PROVIDER_ERROR",
            "Unable to verify payment status with Razorpay",
            status_code=502,
        ) from exc

    if str(pay.get("order_id") or "").strip() != str(expected_order_id):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Razorpay payment does not belong to this checkout order",
        )
    if int(pay.get("amount") or 0) != int(expected_amount_paise):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Razorpay payment amount does not match checkout payable amount",
        )
    if str(pay.get("currency") or "").strip().upper() != str(expected_currency).upper():
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Razorpay payment currency does not match checkout currency",
        )

    status = str(pay.get("status") or "").strip().lower()
    if _is_rzp_captured(pay):
        return "CAPTURED", pay
    if status in ("created", "authorized"):
        return "PENDING", pay
    if status == "failed":
        return "FAILED", pay
    raise CommerceConflict(
        "COMMERCE_PAYMENT_FAILED",
        f"Unexpected Razorpay payment status: {status or 'unknown'}",
    )


def _find_razorpay_order_state(
    *,
    expected_order_id: str,
    expected_amount_paise: int,
    expected_currency: str = "INR",
) -> tuple[str, Optional[dict[str, Any]]]:
    """Query Razorpay order payments and classify CAPTURED / PENDING / FAILED / NONE."""
    try:
        ensure_razorpay_test_mode()
        items = fetch_razorpay_order_payments(expected_order_id, test_mode_only=True)
    except ValueError as exc:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", str(exc)) from exc
    except RuntimeError as exc:
        raise CommerceError(
            "COMMERCE_PAYMENT_PROVIDER_ERROR",
            "Unable to fetch payment status from Razorpay",
            status_code=502,
        ) from exc

    matching = [
        p for p in items
        if (not p.get("order_id") or str(p["order_id"]).strip() == str(expected_order_id))
        and int(p.get("amount") or 0) == int(expected_amount_paise)
        and str(p.get("currency") or "").strip().upper() == str(expected_currency).upper()
    ]
    for p in matching:
        if _is_rzp_captured(p) and str(p.get("id") or "").startswith("pay_"):
            return "CAPTURED", p
    for p in matching:
        if str(p.get("status") or "").strip().lower() in ("created", "authorized"):
            return "PENDING", p
    failed = [p for p in matching if str(p.get("status") or "").strip().lower() == "failed"]
    if failed:
        return "FAILED", failed[-1]
    return "NONE", None


def initiate_checkout_payment(checkout_id: str, user_id: str) -> dict[str, Any]:
    """Revalidate checkout, atomically hold Gold Coins & coupons, and initiate Razorpay (or settle ₹0)."""
    need_recover = False
    phase2_ctx: Optional[dict[str, Any]] = None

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

                if checkout["status"] == "COMPLETED":
                    cur.execute(
                        "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                        (checkout_id,),
                    )
                    ord_row = cur.fetchone()
                    if not ord_row:
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Checkout is completed but linked order is missing",
                        )
                    order_detail = _load_order_detail(cur, dict(ord_row))
                    return {
                        "payment_required": False,
                        "duplicate": True,
                        "checkout": _format_checkout(checkout, order_id=order_detail["id"]),
                        "payment_order": None,
                        "order": order_detail,
                    }

                if checkout["status"] != "PENDING_PAYMENT":
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_CONFLICT",
                        f"Cannot initiate payment for checkout in status {checkout['status']}",
                    )

                existing_order_id = checkout.get("payment_order_id") or (
                    (checkout.get("items_snapshot_json") or {}).get("payment_order") or {}
                ).get("order_id")
                if checkout["is_expired"]:
                    if existing_order_id:
                        need_recover = True
                    else:
                        _release_checkout_holds_in_cur(
                            cur,
                            checkout=checkout,
                            actor_user_id=user_id,
                            reason="Checkout expired",
                            target_status="EXPIRED",
                            target_payment_status="PAYMENT_EXPIRED",
                        )
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_EXPIRED",
                            "Checkout session has expired and reserved stock has been released",
                        )

                if not need_recover:
                    if existing_order_id and checkout.get("payment_status") in (
                        "PAYMENT_INITIATED",
                        "PAYMENT_PROCESSING",
                    ):
                        snap = checkout.get("items_snapshot_json") or {}
                        return {
                            "payment_required": int(checkout["payable_paise"]) > 0,
                            "duplicate": True,
                            "checkout": _format_checkout(checkout),
                            "payment_order": snap.get("payment_order"),
                            "order": None,
                        }

                    if checkout.get("payment_status") == "PAYMENT_INITIATED" and not existing_order_id:
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Payment initiation is already in progress; please wait",
                        )

                    # Revalidate stock reservations in deterministic balance->reservation order
                    linked_res, expected_res_count = _ordered_linked_reservations(cur, checkout)
                    snapshot = checkout.get("items_snapshot_json") or {}
                    snapshot_items = snapshot.get("items") or []
                    if not snapshot_items or expected_res_count == 0 or len(linked_res) != expected_res_count:
                        raise CommerceConflict(
                            "COMMERCE_CHECKOUT_CONFLICT",
                            "Checkout reservation or item snapshot is incomplete",
                        )

                    res_ids = [r["id"] for r in linked_res]
                    cur.execute(
                        """
                        SELECT r.id::text AS id, r.listing_id::text AS listing_id,
                               r.balance_id::text AS balance_id, r.quantity, r.status,
                               (r.expires_at <= NOW()) AS is_expired
                          FROM public.commerce_inventory_reservations r
                         WHERE r.id = ANY(%s::uuid[])
                         ORDER BY r.listing_id ASC, r.id ASC
                        """,
                        (res_ids,),
                    )
                    res_rows = [dict(r) for r in cur.fetchall()]
                    bal_ids = sorted({str(r["balance_id"]) for r in res_rows})
                    balances_by_id: dict[str, dict[str, Any]] = {}
                    for bid in bal_ids:
                        cur.execute(
                            "SELECT * FROM public.commerce_inventory_balances WHERE id = %s::uuid FOR UPDATE",
                            (bid,),
                        )
                        b_row = cur.fetchone()
                        if not b_row:
                            raise CommerceConflict(
                                "COMMERCE_INSUFFICIENT_STOCK",
                                "Inventory balance missing for reserved item",
                            )
                        balances_by_id[bid] = dict(b_row)

                    cur.execute(
                        """
                        SELECT id::text AS id, balance_id::text AS balance_id, quantity, status,
                               (expires_at <= NOW()) AS is_expired
                          FROM public.commerce_inventory_reservations
                         WHERE id = ANY(%s::uuid[])
                         ORDER BY listing_id ASC, id ASC
                           FOR UPDATE
                        """,
                        (res_ids,),
                    )
                    locked_res_rows = [dict(r) for r in cur.fetchall()]
                    if len(locked_res_rows) != expected_res_count:
                        raise CommerceConflict(
                            "COMMERCE_RESERVATION_CONFLICT",
                            "Checkout stock reservation is missing",
                        )
                    for r_row in locked_res_rows:
                        if r_row["status"] != "ACTIVE" or r_row["is_expired"]:
                            raise CommerceConflict(
                                "COMMERCE_CHECKOUT_EXPIRED",
                                "Stock reservation has expired; please restart checkout",
                            )
                        bal = balances_by_id[str(r_row["balance_id"])]
                        qty = int(r_row["quantity"])
                        if int(bal["on_hand"]) < qty or int(bal["reserved"]) < qty:
                            raise CommerceConflict(
                                "COMMERCE_INSUFFICIENT_STOCK",
                                "Insufficient reserved stock to initiate payment",
                            )

                    # Revalidate & atomically hold Gold Coins
                    coins_planned = int(snapshot.get("coins_planned") or snapshot.get("gc_redeemed") or 0)
                    coin_hold_status = "NONE"
                    if coins_planned > 0:
                        cur.execute(
                            """
                            SELECT wallet_storage_version, gold_balance
                              FROM public.user_coin_wallets
                             WHERE user_id = %s::uuid
                               FOR UPDATE
                            """,
                            (user_id,),
                        )
                        w_row = cur.fetchone()
                        if (
                            not w_row
                            or w_row["wallet_storage_version"] != "DENOMINATION_SPLIT"
                            or w_row["gold_balance"] is None
                        ):
                            raise CommerceConflict(
                                "COMMERCE_WALLET_NOT_ELIGIBLE",
                                "Upgrade wallet to use Gold Coins",
                            )
                        cfg = get_active_currency_config(cur=cur)
                        curr_ok, _spg, _ppg, curr_reason = coin_svc.validate_currency_for_gold_redemption(cfg)
                        if not curr_ok:
                            raise CommerceConflict(
                                "COMMERCE_CURRENCY_INVALID",
                                curr_reason or "Currency configuration invalid for Gold Coins",
                            )
                        chk_cfg_ver = checkout.get("currency_config_version")
                        if chk_cfg_ver is not None and int(cfg["version_number"]) != int(chk_cfg_ver):
                            raise CommerceConflict(
                                "COMMERCE_CHECKOUT_PRICE_CHANGED",
                                "Currency valuation changed; please cancel checkout and review cart",
                            )
                        other_held = coin_svc.get_held_gold_coins_in_cur(
                            cur, user_id, exclude_checkout_id=checkout_id
                        )
                        free_gold = max(0, int(w_row["gold_balance"]) - other_held)
                        if free_gold < coins_planned:
                            raise CommerceConflict(
                                "COMMERCE_INSUFFICIENT_COINS",
                                f"Insufficient GOLD balance: available={free_gold}, requested={coins_planned}",
                            )
                        coin_hold_status = "HELD"

                    # Revalidate & atomically hold coupons / automatic offers
                    held_offers_cnt = offer_svc.hold_checkout_offers_in_cur(
                        cur,
                        checkout_id=checkout_id,
                        user_id=user_id,
                        snapshot=snapshot,
                    )
                    coupon_hold_status = "HELD" if held_offers_cnt > 0 else "NONE"

                    payable_paise = int(checkout["payable_paise"])
                    if payable_paise == 0:
                        cur.execute(
                            """
                            UPDATE public.commerce_checkouts
                               SET coins_held = %s,
                                   coin_hold_status = %s,
                                   coupon_hold_status = %s,
                                   payment_provider = 'ZERO_PAYABLE',
                                   payment_status = 'PAYMENT_CAPTURED',
                                   payment_initiated_at = COALESCE(payment_initiated_at, NOW()),
                                   updated_at = NOW()
                             WHERE id = %s::uuid
                            RETURNING *
                            """,
                            (coins_planned, coin_hold_status, coupon_hold_status, checkout_id),
                        )
                        updated_chk = dict(cur.fetchone())
                        order_detail = _finalize_locked_checkout_in_cur(
                            cur,
                            checkout=updated_chk,
                            actor_user_id=user_id,
                            payment_ref=None,
                            payment_provider="ZERO_PAYABLE",
                        )
                        cur.execute(
                            "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid",
                            (checkout_id,),
                        )
                        final_chk = dict(cur.fetchone())
                        return {
                            "payment_required": False,
                            "duplicate": False,
                            "checkout": _format_checkout(final_chk, order_id=order_detail["id"]),
                            "payment_order": None,
                            "order": order_detail,
                        }

                    # Paid checkout: ensure Razorpay test keys BEFORE committing holds
                    try:
                        ensure_razorpay_test_mode()
                    except RuntimeError as exc:
                        raise CommerceError(
                            "COMMERCE_PAYMENT_PROVIDER_ERROR",
                            str(exc),
                            status_code=502,
                        ) from exc

                    cur.execute(
                        """
                        UPDATE public.commerce_checkouts
                           SET payment_status = 'PAYMENT_INITIATED',
                               payment_provider = 'razorpay',
                               payment_initiated_at = COALESCE(payment_initiated_at, NOW()),
                               coins_held = %s,
                               coin_hold_status = %s,
                               coupon_hold_status = %s,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (coins_planned, coin_hold_status, coupon_hold_status, checkout_id),
                    )
                    phase2_ctx = {
                        "payable_paise": payable_paise,
                        "snapshot": snapshot,
                    }
    finally:
        conn.close()

    if need_recover:
        rec = recover_checkout_payment(checkout_id, user_id)
        if rec.get("recovered") and rec.get("order"):
            return {
                "payment_required": False,
                "duplicate": True,
                "checkout": rec["checkout"],
                "payment_order": None,
                "order": rec["order"],
            }
        raise CommerceConflict(
            "COMMERCE_CHECKOUT_EXPIRED",
            "Checkout session has expired",
        )

    assert phase2_ctx is not None
    payable_paise = int(phase2_ctx["payable_paise"])
    receipt = f"ht_chk_{checkout_id.replace('-', '')[:28]}"
    notes = {"checkout_id": checkout_id, "user_id": user_id}

    try:
        rzp_raw = create_razorpay_order_paise(
            amount_paise=payable_paise,
            receipt=receipt,
            notes=notes,
            currency="INR",
            test_mode_only=True,
        )
    except Exception as exc:
        logger.error("Razorpay order creation failed for checkout_id=%s: %s", checkout_id, exc)
        clean_conn = _get_connection()
        try:
            with clean_conn:
                with clean_conn.cursor(cursor_factory=RealDictCursor) as cur:
                    cur.execute(
                        """
                        SELECT *, (expires_at <= NOW()) AS is_expired
                          FROM public.commerce_checkouts
                         WHERE id = %s::uuid
                           FOR UPDATE
                        """,
                        (checkout_id,),
                    )
                    chk = cur.fetchone()
                    if chk and not chk.get("payment_order_id"):
                        chk_d = dict(chk)
                        if chk_d["is_expired"]:
                            _release_checkout_holds_in_cur(
                                cur,
                                checkout=chk_d,
                                actor_user_id=user_id,
                                reason="Checkout expired during payment initiation",
                                target_status="EXPIRED",
                                target_payment_status="PAYMENT_EXPIRED",
                            )
                        else:
                            offer_svc.release_checkout_offers_in_cur(cur, checkout_id=checkout_id)
                            cur.execute(
                                """
                                UPDATE public.commerce_checkouts
                                   SET payment_status = 'NOT_STARTED',
                                       payment_provider = NULL,
                                       coins_held = 0,
                                       coin_hold_status = 'NONE',
                                       coupon_hold_status = 'NONE',
                                       updated_at = NOW()
                                 WHERE id = %s::uuid
                                """,
                                (checkout_id,),
                            )
        finally:
            clean_conn.close()
        raise CommerceError(
            "COMMERCE_PAYMENT_PROVIDER_ERROR",
            "Unable to initiate Razorpay payment. Please try again.",
            status_code=502,
        ) from exc

    safe_payment_order = {
        "provider": "razorpay",
        "order_id": str(rzp_raw["order_id"]),
        "amount": int(rzp_raw["amount"]),
        "currency": str(rzp_raw.get("currency") or "INR").upper(),
        "key_id": str(rzp_raw["key_id"]),
    }

    save_conn = _get_connection()
    try:
        with save_conn:
            with save_conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                    (checkout_id,),
                )
                chk = dict(cur.fetchone())
                snap = dict(chk.get("items_snapshot_json") or {})
                snap["payment_order"] = safe_payment_order
                cur.execute(
                    """
                    UPDATE public.commerce_checkouts
                       SET payment_order_id = %s,
                           payment_ref = %s,
                           items_snapshot_json = %s::jsonb,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (
                        safe_payment_order["order_id"],
                        safe_payment_order["order_id"],
                        json.dumps(snap),
                        checkout_id,
                    ),
                )
                updated_chk = dict(cur.fetchone())
                return {
                    "payment_required": True,
                    "duplicate": False,
                    "checkout": _format_checkout(updated_chk),
                    "payment_order": safe_payment_order,
                    "order": None,
                }
    finally:
        save_conn.close()


def mark_checkout_payment_processing(
    checkout_id: str,
    user_id: str,
    *,
    razorpay_payment_id: Optional[str] = None,
) -> dict[str, Any]:
    """Mark checkout payment as uncertain/in-flight so stock/wallet/coupon holds are preserved."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                    (checkout_id,),
                )
                row = cur.fetchone()
                if not row or str(row["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
                chk = dict(row)
                if chk["status"] == "COMPLETED":
                    cur.execute(
                        "SELECT id::text AS id FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                        (checkout_id,),
                    )
                    ord_r = cur.fetchone()
                    return _format_checkout(chk, order_id=ord_r["id"] if ord_r else None)
                if chk["status"] != "PENDING_PAYMENT":
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_CONFLICT",
                        f"Cannot mark checkout processing in status {chk['status']}",
                    )
                cur.execute(
                    """
                    UPDATE public.commerce_checkouts
                       SET payment_status = 'PAYMENT_PROCESSING',
                           payment_ref = COALESCE(%s, payment_ref),
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (razorpay_payment_id, checkout_id),
                )
                return _format_checkout(dict(cur.fetchone()))
    finally:
        conn.close()


def verify_and_finalize_checkout_payment(
    checkout_id: str,
    user_id: str,
    *,
    payment_ref: Optional[str] = None,
    razorpay_order_id: Optional[str] = None,
    razorpay_signature: Optional[str] = None,
) -> dict[str, Any]:
    """Verify Razorpay payment server-side (signature, order ID, captured, amount, currency) and settle."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid",
                (checkout_id,),
            )
            row = cur.fetchone()
            if not row or str(row["user_id"]) != str(user_id):
                raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
            chk = dict(row)
            if chk["status"] == "COMPLETED":
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                    (checkout_id,),
                )
                ord_row = cur.fetchone()
                if not ord_row:
                    raise CommerceConflict(
                        "COMMERCE_CHECKOUT_CONFLICT",
                        "Checkout is completed but linked order is missing",
                    )
                order_detail = _load_order_detail(cur, dict(ord_row))
                return {
                    **order_detail,
                    "duplicate": True,
                    "verified": True,
                    "payment_pending": False,
                    "order": order_detail,
                    "checkout_status": "COMPLETED",
                }
            if chk["status"] != "PENDING_PAYMENT":
                raise CommerceConflict(
                    "COMMERCE_CHECKOUT_CONFLICT",
                    f"Cannot verify payment for checkout in status {chk['status']}",
                )
    finally:
        conn.close()

    payable_paise = int(chk["payable_paise"])
    if payable_paise == 0:
        order_detail = finalize_checkout(
            checkout_id,
            expected_user_id=user_id,
            actor_user_id=user_id,
        )
        return {
            **order_detail,
            "verified": True,
            "payment_pending": False,
            "order": order_detail,
            "checkout_status": "COMPLETED",
        }

    snap = chk.get("items_snapshot_json") or {}
    expected_order_id = (
        chk.get("payment_order_id")
        or ((snap.get("payment_order") or {}).get("order_id") if isinstance(snap.get("payment_order"), dict) else None)
        or chk.get("payment_ref")
    )
    if not expected_order_id or not str(expected_order_id).startswith("order_"):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Payment order has not been initiated for this checkout",
        )
    if razorpay_order_id and str(razorpay_order_id).strip() != str(expected_order_id):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Razorpay order ID does not match checkout",
        )
    if not payment_ref or not razorpay_signature:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "payment_ref and razorpay_signature are required to verify payment",
        )

    pay_state, rzp_pay = _verify_razorpay_captured_payment(
        payment_id=str(payment_ref),
        expected_order_id=str(expected_order_id),
        expected_amount_paise=payable_paise,
        expected_currency="INR",
        signature=str(razorpay_signature),
    )
    if pay_state == "PENDING":
        updated_chk = mark_checkout_payment_processing(
            checkout_id,
            user_id,
            razorpay_payment_id=str(payment_ref),
        )
        return {
            "verified": False,
            "payment_pending": True,
            "status": "PENDING_PAYMENT",
            "payment_status": "PAYMENT_PROCESSING",
            "checkout": updated_chk,
            "order": None,
            "checkout_status": "PENDING_PAYMENT",
        }
    if pay_state == "FAILED":
        fail_reason = str(
            rzp_pay.get("error_description") or rzp_pay.get("error_code") or "Payment failed"
        )[:500]
        mark_checkout_payment_failed(
            checkout_id,
            user_id,
            reason=fail_reason,
            error_code=rzp_pay.get("error_code"),
            razorpay_payment_id=str(payment_ref),
            cancelled=False,
        )
        raise CommerceConflict("COMMERCE_PAYMENT_FAILED", fail_reason)

    try:
        order_detail = finalize_checkout(
            checkout_id,
            expected_user_id=user_id,
            actor_user_id=user_id,
            payment_ref=str(payment_ref),
            razorpay_order_id=str(expected_order_id),
            razorpay_signature=str(razorpay_signature),
            verify_customer_payment=False,
            payment_verified_captured=True,
        )
    except CommerceConflict as exc:
        if payable_paise > 0 and str(payment_ref).startswith("pay_"):
            try:
                ensure_razorpay_test_mode()
                create_razorpay_refund_paise(
                    str(payment_ref),
                    payable_paise,
                    notes={"checkout_id": checkout_id, "reason": "late_capture_after_expiry"},
                )
            except Exception:
                pass
        raise exc
    return {
        **order_detail,
        "verified": True,
        "payment_pending": False,
        "order": order_detail,
        "checkout_status": "COMPLETED",
    }


def mark_checkout_payment_failed(
    checkout_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
    error_code: Optional[str] = None,
    razorpay_payment_id: Optional[str] = None,
    cancelled: bool = False,
) -> dict[str, Any]:
    """Safely release stock, wallet & coupon holds when payment failed/cancelled and gateway confirms no capture/pending."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid",
                (checkout_id,),
            )
            row = cur.fetchone()
            if not row or str(row["user_id"]) != str(user_id):
                raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
            chk = dict(row)
            if chk["status"] == "COMPLETED":
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                    (checkout_id,),
                )
                ord_row = cur.fetchone()
                order_detail = _load_order_detail(cur, dict(ord_row)) if ord_row else None
                return {
                    "released": False,
                    "already_completed": True,
                    "payment_pending": False,
                    "checkout": _format_checkout(chk, order_id=order_detail["id"] if order_detail else None),
                    "order": order_detail,
                }
            if chk["status"] in ("FAILED", "CANCELLED", "EXPIRED"):
                return {
                    "released": False,
                    "duplicate": True,
                    "payment_pending": False,
                    "checkout": _format_checkout(chk),
                    "order": None,
                }
    finally:
        conn.close()

    snap = chk.get("items_snapshot_json") or {}
    expected_order_id = (
        chk.get("payment_order_id")
        or ((snap.get("payment_order") or {}).get("order_id") if isinstance(snap.get("payment_order"), dict) else None)
    )
    if expected_order_id and int(chk["payable_paise"]) > 0:
        try:
            gw_state, gw_pay = _find_razorpay_order_state(
                expected_order_id=str(expected_order_id),
                expected_amount_paise=int(chk["payable_paise"]),
                expected_currency="INR",
            )
        except CommerceError:
            # Gateway unreachable while payment order exists -> do NOT release holds blindly!
            updated_chk = mark_checkout_payment_processing(
                checkout_id,
                user_id,
                razorpay_payment_id=razorpay_payment_id,
            )
            return {
                "released": False,
                "payment_pending": True,
                "checkout": updated_chk,
                "order": None,
            }

        if gw_state == "CAPTURED" and gw_pay is not None:
            order_detail = finalize_checkout(
                checkout_id,
                expected_user_id=user_id,
                actor_user_id=user_id,
                payment_ref=str(gw_pay["id"]),
                payment_verified_captured=True,
            )
            return {
                "released": False,
                "recovered": True,
                "payment_pending": False,
                "checkout": {**_format_checkout(chk, order_id=order_detail["id"]), "status": "COMPLETED", "payment_status": "PAYMENT_CAPTURED"},
                "order": order_detail,
            }
        if gw_state == "PENDING":
            updated_chk = mark_checkout_payment_processing(
                checkout_id,
                user_id,
                razorpay_payment_id=str((gw_pay or {}).get("id") or razorpay_payment_id or "") or None,
            )
            return {
                "released": False,
                "payment_pending": True,
                "checkout": updated_chk,
                "order": None,
            }

    fail_reason = (reason or error_code or ("Payment cancelled" if cancelled else "Payment failed"))[:500]
    tx_conn = _get_connection()
    try:
        with tx_conn:
            with tx_conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                    (checkout_id,),
                )
                locked = cur.fetchone()
                if not locked or str(locked["user_id"]) != str(user_id):
                    raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
                locked_d = dict(locked)
                if locked_d["status"] == "COMPLETED":
                    cur.execute(
                        "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                        (checkout_id,),
                    )
                    ord_r = cur.fetchone()
                    order_detail = _load_order_detail(cur, dict(ord_r)) if ord_r else None
                    return {
                        "released": False,
                        "already_completed": True,
                        "payment_pending": False,
                        "checkout": _format_checkout(locked_d, order_id=order_detail["id"] if order_detail else None),
                        "order": order_detail,
                    }
                if locked_d["status"] != "PENDING_PAYMENT":
                    return {
                        "released": False,
                        "duplicate": True,
                        "payment_pending": False,
                        "checkout": _format_checkout(locked_d),
                        "order": None,
                    }
                updated_row, _ = _release_checkout_holds_in_cur(
                    cur,
                    checkout=locked_d,
                    actor_user_id=user_id,
                    reason=fail_reason,
                    target_status="CANCELLED" if cancelled else "FAILED",
                    target_payment_status="PAYMENT_CANCELLED" if cancelled else "PAYMENT_FAILED",
                    failure_reason=fail_reason,
                )
                return {
                    "released": True,
                    "payment_pending": False,
                    "checkout": _format_checkout(updated_row),
                    "order": None,
                }
    finally:
        tx_conn.close()


def recover_checkout_payment(checkout_id: str, user_id: str) -> dict[str, Any]:
    """Recover checkout & payment status after app restart or network interruption."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT *, (expires_at <= NOW()) AS is_expired
                  FROM public.commerce_checkouts
                 WHERE id = %s::uuid
                """,
                (checkout_id,),
            )
            row = cur.fetchone()
            if not row or str(row["user_id"]) != str(user_id):
                raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
            chk = dict(row)
            if chk["status"] == "COMPLETED":
                cur.execute(
                    "SELECT * FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                    (checkout_id,),
                )
                ord_row = cur.fetchone()
                order_detail = _load_order_detail(cur, dict(ord_row)) if ord_row else None
                return {
                    "recovered": True,
                    "payment_pending": False,
                    "payment_status": "PAYMENT_CAPTURED",
                    "checkout": _format_checkout(chk, order_id=order_detail["id"] if order_detail else None),
                    "order": order_detail,
                }
            if chk["status"] in ("CANCELLED", "FAILED", "EXPIRED"):
                return {
                    "recovered": False,
                    "payment_pending": False,
                    "payment_status": chk.get("payment_status") or "NOT_STARTED",
                    "checkout": _format_checkout(chk),
                    "order": None,
                }
    finally:
        conn.close()

    snap = chk.get("items_snapshot_json") or {}
    expected_order_id = (
        chk.get("payment_order_id")
        or ((snap.get("payment_order") or {}).get("order_id") if isinstance(snap.get("payment_order"), dict) else None)
    )
    payable_paise = int(chk["payable_paise"])
    if expected_order_id and payable_paise > 0:
        gw_state, gw_pay = _find_razorpay_order_state(
            expected_order_id=str(expected_order_id),
            expected_amount_paise=payable_paise,
            expected_currency="INR",
        )
        if gw_state == "CAPTURED" and gw_pay is not None:
            order_detail = finalize_checkout(
                checkout_id,
                expected_user_id=user_id,
                actor_user_id=user_id,
                payment_ref=str(gw_pay["id"]),
                payment_verified_captured=True,
            )
            refreshed = get_checkout_snapshot_for_user(checkout_id, user_id)
            return {
                "recovered": True,
                "payment_pending": False,
                "payment_status": "PAYMENT_CAPTURED",
                "checkout": refreshed,
                "order": order_detail,
            }
        if gw_state == "PENDING":
            updated_chk = mark_checkout_payment_processing(
                checkout_id,
                user_id,
                razorpay_payment_id=str((gw_pay or {}).get("id") or "") or None,
            )
            return {
                "recovered": False,
                "payment_pending": True,
                "payment_status": "PAYMENT_PROCESSING",
                "checkout": updated_chk,
                "order": None,
            }
        if chk["is_expired"]:
            exp_conn = _get_connection()
            try:
                with exp_conn:
                    with exp_conn.cursor(cursor_factory=RealDictCursor) as cur:
                        cur.execute(
                            "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                            (checkout_id,),
                        )
                        locked = dict(cur.fetchone())
                        if locked["status"] == "PENDING_PAYMENT":
                            updated_row, _ = _release_checkout_holds_in_cur(
                                cur,
                                checkout=locked,
                                actor_user_id=user_id,
                                reason="Checkout expired with no captured payment",
                                target_status="EXPIRED",
                                target_payment_status="PAYMENT_EXPIRED",
                            )
                            return {
                                "recovered": False,
                                "payment_pending": False,
                                "payment_status": "PAYMENT_EXPIRED",
                                "checkout": _format_checkout(updated_row),
                                "order": None,
                            }
            finally:
                exp_conn.close()
        return {
            "recovered": False,
            "payment_pending": chk.get("payment_status") == "PAYMENT_PROCESSING",
            "payment_status": chk.get("payment_status") or "PAYMENT_INITIATED",
            "checkout": _format_checkout(chk),
            "order": None,
        }

    # No gateway order created yet (or ₹0 payable)
    if chk["is_expired"] and chk.get("payment_status") != "PAYMENT_PROCESSING":
        exp_conn = _get_connection()
        try:
            with exp_conn:
                with exp_conn.cursor(cursor_factory=RealDictCursor) as cur:
                    cur.execute(
                        "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid FOR UPDATE",
                        (checkout_id,),
                    )
                    locked = dict(cur.fetchone())
                    if locked["status"] == "PENDING_PAYMENT":
                        updated_row = _expire_checkout_in_cur(cur, locked, actor_user_id=user_id)
                        return {
                            "recovered": False,
                            "payment_pending": False,
                            "payment_status": updated_row.get("payment_status") or "NOT_STARTED",
                            "checkout": _format_checkout(updated_row),
                            "order": None,
                        }
        finally:
            exp_conn.close()

    return {
        "recovered": False,
        "payment_pending": chk.get("payment_status") == "PAYMENT_PROCESSING",
        "payment_status": chk.get("payment_status") or "NOT_STARTED",
        "checkout": _format_checkout(chk),
        "order": None,
    }


def get_checkout_snapshot_for_user(checkout_id: str, user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_checkouts WHERE id = %s::uuid",
                (checkout_id,),
            )
            row = cur.fetchone()
            if not row or str(row["user_id"]) != str(user_id):
                raise CommerceNotFound("COMMERCE_CHECKOUT_NOT_FOUND", "Checkout not found")
            chk = dict(row)
            order_id = None
            if chk["status"] == "COMPLETED":
                cur.execute(
                    "SELECT id::text AS id FROM public.commerce_orders WHERE checkout_id = %s::uuid",
                    (checkout_id,),
                )
                ord_r = cur.fetchone()
                if ord_r:
                    order_id = str(ord_r["id"])
            return _format_checkout(chk, order_id=order_id)
    finally:
        conn.close()



