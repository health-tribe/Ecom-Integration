"""Customer & Admin API routers for Phase 2C — Order Management & Payment Finalization."""
from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Body, Depends, Query, Request, status

from core.auth_deps import get_current_user
from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_orders import (
    AdminReturnUpdateRequest,
    CheckoutCancelRequest,
    CheckoutConfirmRequest,
    CheckoutPaymentFailedRequest,
    CheckoutPaymentInitiateRequest,
    CheckoutPaymentProcessingRequest,
    OrderCancelRequest,
    OrderStatusLiteral,
    OrderStatusUpdateRequest,
    ReturnCreateRequest,
    ReturnStatusLiteral,
    SellerOrderStatusUpdateRequest,
)
from services import commerce_orders as svc

customer_router = APIRouter(responses=_AUTH_RESPONSES)
admin_router = APIRouter(responses=_AUTH_RESPONSES)
returns_admin_router = APIRouter(responses=_AUTH_RESPONSES)
checkout_admin_router = APIRouter(responses=_AUTH_RESPONSES)
seller_router = APIRouter(responses=_AUTH_RESPONSES)
webhook_router = APIRouter()


@customer_router.post("/checkouts/{checkout_id}/initiate-payment", responses=_MUTATE_RESPONSES)
async def initiate_checkout_payment(
    checkout_id: UUID,
    body: CheckoutPaymentInitiateRequest = Body(default_factory=CheckoutPaymentInitiateRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.initiate_checkout_payment(str(checkout_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/payment-processing", responses=_MUTATE_RESPONSES)
async def mark_checkout_payment_processing(
    checkout_id: UUID,
    body: CheckoutPaymentProcessingRequest = Body(default_factory=CheckoutPaymentProcessingRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.mark_checkout_payment_processing(
            str(checkout_id),
            user_id,
            razorpay_payment_id=body.razorpay_payment_id,
        )
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/verify-payment", responses=_MUTATE_RESPONSES)
async def verify_checkout_payment(
    checkout_id: UUID,
    body: CheckoutConfirmRequest = Body(default_factory=CheckoutConfirmRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.verify_checkout_payment(
            str(checkout_id),
            user_id,
            payment_ref=body.razorpay_payment_id or body.payment_ref,
            razorpay_order_id=body.razorpay_order_id,
            razorpay_signature=body.razorpay_signature,
        )
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/payment-failed", responses=_MUTATE_RESPONSES)
async def mark_checkout_payment_failed(
    checkout_id: UUID,
    body: CheckoutPaymentFailedRequest = Body(default_factory=CheckoutPaymentFailedRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.mark_checkout_payment_failed(
            str(checkout_id),
            user_id,
            reason=body.reason,
            error_code=body.error_code,
            razorpay_payment_id=body.razorpay_payment_id,
            cancelled=body.cancelled,
        )
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/recover-payment", responses=_MUTATE_RESPONSES)
async def recover_checkout_payment(
    checkout_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.recover_checkout_payment(str(checkout_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/confirm", responses=_MUTATE_RESPONSES)
async def confirm_checkout(
    checkout_id: UUID,
    body: CheckoutConfirmRequest = Body(default_factory=CheckoutConfirmRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.confirm_checkout(
            str(checkout_id),
            user_id,
            payment_ref=body.razorpay_payment_id or body.payment_ref,
            razorpay_order_id=body.razorpay_order_id,
            razorpay_signature=body.razorpay_signature,
        )
    except CommerceError as exc:
        _raise_http(exc)


@webhook_router.post("/webhooks/razorpay")
async def receive_razorpay_commerce_webhook(request: Request):
    raw_body = await request.body()
    signature = request.headers.get("X-Razorpay-Signature")
    header_event_id = request.headers.get("X-Razorpay-Event-Id")
    try:
        return await svc.handle_razorpay_webhook(
            raw_body=raw_body,
            signature=signature,
            header_event_id=header_event_id,
        )
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/checkouts/{checkout_id}/cancel", responses=_MUTATE_RESPONSES)
async def cancel_checkout(
    checkout_id: UUID,
    body: CheckoutCancelRequest = Body(default_factory=CheckoutCancelRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.cancel_checkout(str(checkout_id), user_id, reason=body.reason)
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.get("/orders")
async def list_orders(
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.list_user_orders(user_id, limit=limit, offset=offset)
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.get("/orders/{order_id}", responses=_READ_ITEM_RESPONSES)
async def get_order(
    order_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_user_order(user_id, str(order_id))
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post("/orders/{order_id}/cancel", responses=_MUTATE_RESPONSES)
async def cancel_order(
    order_id: UUID,
    body: OrderCancelRequest = Body(default_factory=OrderCancelRequest),
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.cancel_order_customer(str(order_id), user_id, reason=body.reason)
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.get("/orders/{order_id}/refund", responses=_READ_ITEM_RESPONSES)
async def get_order_refund(
    order_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_user_order_refund(user_id, str(order_id))
    except CommerceError as exc:
        _raise_http(exc)


@customer_router.post(
    "/orders/{order_id}/returns",
    status_code=status.HTTP_201_CREATED,
    responses=_MUTATE_RESPONSES,
)
async def create_order_return(
    order_id: UUID,
    body: ReturnCreateRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.create_order_return_customer(
            str(order_id),
            user_id,
            order_item_id=str(body.order_item_id),
            quantity=body.quantity,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.patch("/{order_id}/status", responses=_MUTATE_RESPONSES)
async def update_order_status(
    order_id: UUID,
    body: OrderStatusUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_order_status_admin(
            str(order_id),
            admin_id,
            target_status=body.status,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.post("/{order_id}/refund/retry", responses=_MUTATE_RESPONSES)
async def retry_order_refund(
    order_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.retry_order_refund_admin(str(order_id), admin_id)
    except CommerceError as exc:
        _raise_http(exc)


@checkout_admin_router.post("/sweep-expired", responses=_MUTATE_RESPONSES)
async def sweep_expired_checkouts(
    limit: int = Query(default=100, ge=1, le=500),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.sweep_expired_checkouts(limit=limit, admin_id=admin_id)
    except CommerceError as exc:
        _raise_http(exc)


@seller_router.get("/{seller_id}/orders", responses=_READ_ITEM_RESPONSES)
async def list_seller_orders(
    seller_id: UUID,
    status: Optional[OrderStatusLiteral] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_seller_orders(
            str(seller_id),
            status=status,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@seller_router.get("/{seller_id}/orders/{order_id}", responses=_READ_ITEM_RESPONSES)
async def get_seller_order(
    seller_id: UUID,
    order_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_seller_order(str(seller_id), str(order_id))
    except CommerceError as exc:
        _raise_http(exc)


@seller_router.patch("/{seller_id}/orders/{order_id}/status", responses=_MUTATE_RESPONSES)
async def update_seller_order_status(
    seller_id: UUID,
    order_id: UUID,
    body: SellerOrderStatusUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_order_status_seller(
            str(seller_id),
            str(order_id),
            admin_id,
            target_status=body.status,
            reason=body.reason,
            courier_name=body.courier_name,
            awb_number=body.awb_number,
            tracking_url=body.tracking_url,
        )
    except CommerceError as exc:
        _raise_http(exc)


@returns_admin_router.get("")
async def list_order_returns(
    status: Optional[ReturnStatusLiteral] = Query(default=None),
    order_id: Optional[UUID] = Query(default=None),
    seller_id: Optional[UUID] = Query(default=None),
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_order_returns_admin(
            status=status,
            order_id=str(order_id) if order_id else None,
            seller_id=str(seller_id) if seller_id else None,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@returns_admin_router.get("/{return_id}", responses=_READ_ITEM_RESPONSES)
async def get_order_return(
    return_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_order_return_admin(str(return_id))
    except CommerceError as exc:
        _raise_http(exc)


@returns_admin_router.patch("/{return_id}", responses=_MUTATE_RESPONSES)
async def update_order_return(
    return_id: UUID,
    body: AdminReturnUpdateRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_order_return_admin(
            str(return_id),
            admin_id,
            target_status=body.status,
            restock_approved=body.restock_approved,
            admin_note=body.admin_note,
        )
    except CommerceError as exc:
        _raise_http(exc)
