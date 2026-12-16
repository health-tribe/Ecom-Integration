"""Service layer for Phase 2C — Order Management & Payment Finalization."""
from __future__ import annotations

import json
from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from integrations.payment import verify_webhook_signature
from repositories import commerce_orders as repo
from repositories.commerce_catalog import CommerceError, CommerceValidationError
from services.commerce_catalog import _canonical_admin_id
from services.commerce_inventory import _canonical_user_id


async def initiate_checkout_payment(checkout_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.initiate_checkout_payment, checkout_id, canonical_user)


async def mark_checkout_payment_processing(
    checkout_id: str,
    user_id: str,
    *,
    razorpay_payment_id: Optional[str] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.mark_checkout_payment_processing,
        checkout_id,
        canonical_user,
        razorpay_payment_id=razorpay_payment_id,
    )


async def verify_checkout_payment(
    checkout_id: str,
    user_id: str,
    *,
    payment_ref: Optional[str] = None,
    razorpay_order_id: Optional[str] = None,
    razorpay_signature: Optional[str] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.verify_and_finalize_checkout_payment,
        checkout_id,
        canonical_user,
        payment_ref=payment_ref,
        razorpay_order_id=razorpay_order_id,
        razorpay_signature=razorpay_signature,
    )


async def mark_checkout_payment_failed(
    checkout_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
    error_code: Optional[str] = None,
    razorpay_payment_id: Optional[str] = None,
    cancelled: bool = False,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.mark_checkout_payment_failed,
        checkout_id,
        canonical_user,
        reason=reason,
        error_code=error_code,
        razorpay_payment_id=razorpay_payment_id,
        cancelled=cancelled,
    )


async def recover_checkout_payment(checkout_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.recover_checkout_payment, checkout_id, canonical_user)


async def confirm_checkout(
    checkout_id: str,
    user_id: str,
    *,
    payment_ref: Optional[str] = None,
    razorpay_order_id: Optional[str] = None,
    razorpay_signature: Optional[str] = None,
) -> dict[str, Any]:
    return await verify_checkout_payment(
        checkout_id,
        user_id,
        payment_ref=payment_ref,
        razorpay_order_id=razorpay_order_id,
        razorpay_signature=razorpay_signature,
    )


_MAX_WEBHOOK_BYTES = 1_048_576


async def handle_razorpay_webhook(
    *,
    raw_body: bytes,
    signature: Optional[str],
    header_event_id: Optional[str] = None,
) -> dict[str, Any]:
    if len(raw_body) > _MAX_WEBHOOK_BYTES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Webhook payload exceeds maximum allowed size",
            status_code=413,
        )
    if not verify_webhook_signature(raw_body=raw_body, signature=signature):
        raise CommerceError(
            "COMMERCE_WEBHOOK_INVALID_SIGNATURE",
            "Invalid or missing Razorpay webhook signature",
            status_code=401,
        )
    try:
        payload = json.loads(raw_body.decode("utf-8"))
    except Exception as exc:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Webhook payload must be valid JSON",
            status_code=400,
        ) from exc
    if not isinstance(payload, dict):
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Webhook payload must be a JSON object",
            status_code=400,
        )
    return await run_in_threadpool(
        repo.process_razorpay_webhook,
        raw_body=raw_body,
        payload=payload,
        header_event_id=header_event_id,
    )


async def finalize_checkout_system(
    checkout_id: str,
    *,
    payment_ref: Optional[str] = None,
) -> dict[str, Any]:
    """Webhook/system finalization entrypoint without customer session scoping."""
    return await run_in_threadpool(
        repo.finalize_checkout,
        checkout_id,
        expected_user_id=None,
        actor_user_id=None,
        payment_ref=payment_ref,
    )


async def cancel_checkout(
    checkout_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.cancel_checkout, checkout_id, canonical_user, reason=reason)


async def sweep_expired_checkouts(
    *,
    limit: int = 100,
    admin_id: Optional[str] = None,
) -> dict[str, Any]:
    actor_id = (
        await run_in_threadpool(_canonical_admin_id, admin_id)
        if admin_id
        else None
    )
    return await run_in_threadpool(
        repo.sweep_expired_checkouts,
        limit=limit,
        actor_user_id=actor_id,
    )


async def list_user_orders(user_id: str, *, limit: int = 20, offset: int = 0) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.list_user_orders, canonical_user, limit=limit, offset=offset)


async def get_user_order(user_id: str, order_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_user_order, canonical_user, order_id)


async def cancel_order_customer(
    order_id: str,
    user_id: str,
    *,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.cancel_order_customer, order_id, canonical_user, reason=reason)


async def get_user_order_refund(user_id: str, order_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_user_order_refund, canonical_user, order_id)


async def retry_order_refund_admin(order_id: str, admin_id: str) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_id)
    return await run_in_threadpool(repo.retry_order_refund_admin, order_id, canonical_admin)


async def update_order_status_admin(
    order_id: str,
    admin_id: str,
    *,
    target_status: str,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_id)
    return await run_in_threadpool(
        repo.update_order_status_admin,
        order_id,
        canonical_admin,
        target_status=target_status,
        reason=reason,
    )


async def list_seller_orders(
    seller_id: str,
    *,
    status: Optional[str] = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.list_seller_orders,
        seller_id,
        status=status,
        limit=limit,
        offset=offset,
    )


async def get_seller_order(seller_id: str, order_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_seller_order, seller_id, order_id)


async def update_order_status_seller(
    seller_id: str,
    order_id: str,
    admin_id: str,
    *,
    target_status: str,
    reason: Optional[str] = None,
    courier_name: Optional[str] = None,
    awb_number: Optional[str] = None,
    tracking_url: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_id)
    return await run_in_threadpool(
        repo.update_order_status_seller,
        seller_id,
        order_id,
        canonical_admin,
        target_status=target_status,
        reason=reason,
        courier_name=courier_name,
        awb_number=awb_number,
        tracking_url=tracking_url,
    )


async def create_order_return_customer(
    order_id: str,
    user_id: str,
    *,
    order_item_id: str,
    quantity: int,
    reason: str,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.create_order_return,
        order_id,
        canonical_user,
        order_item_id=order_item_id,
        quantity=quantity,
        reason=reason,
    )


async def list_order_returns_admin(
    *,
    status: Optional[str] = None,
    order_id: Optional[str] = None,
    seller_id: Optional[str] = None,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.list_order_returns_admin,
        status=status,
        order_id=order_id,
        seller_id=seller_id,
        limit=limit,
        offset=offset,
    )


async def get_order_return_admin(return_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_order_return_admin, return_id)


async def update_order_return_admin(
    return_id: str,
    admin_id: str,
    *,
    target_status: str,
    restock_approved: Optional[bool] = None,
    admin_note: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = await run_in_threadpool(_canonical_admin_id, admin_id)
    return await run_in_threadpool(
        repo.update_order_return_admin,
        return_id,
        canonical_admin,
        target_status=target_status,
        restock_approved=restock_approved,
        admin_note=admin_note,
    )

