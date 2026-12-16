"""Customer API router for Phase 2B — Cart & Checkout."""
from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter, Depends, status

from core.auth_deps import get_current_user
from repositories.commerce_catalog import CommerceError
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _raise_http,
)
from schemas.commerce_addresses import DeliveryAddressUpsertRequest
from schemas.commerce_checkout import (
    CartCouponApplyRequest,
    CartItemUpdateRequest,
    CartItemUpsertRequest,
    CheckoutCreateRequest,
)
from services import commerce_checkout as svc

router = APIRouter(responses=_AUTH_RESPONSES)


@router.get("/cart")
async def get_cart(user_id: str = Depends(get_current_user)):
    try:
        return await svc.get_cart(user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/cart/items", responses=_MUTATE_RESPONSES)
async def upsert_cart_item(
    body: CartItemUpsertRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.upsert_cart_item(
            user_id,
            str(body.listing_id),
            str(body.sku_id),
            body.quantity,
            use_gold_coins=body.use_gold_coins,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/cart/items/{item_id}", responses=_MUTATE_RESPONSES)
async def update_cart_item(
    item_id: UUID,
    body: CartItemUpdateRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.update_cart_item(
            user_id,
            str(item_id),
            body.quantity,
            use_gold_coins=body.use_gold_coins,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/cart/items/{item_id}", responses=_READ_ITEM_RESPONSES)
async def delete_cart_item(
    item_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.delete_cart_item(user_id, str(item_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/cart/coupon", responses=_MUTATE_RESPONSES)
async def apply_cart_coupon(
    body: CartCouponApplyRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.apply_cart_coupon(user_id, body.code)
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/cart/coupon", responses=_READ_ITEM_RESPONSES)
async def remove_cart_coupon(user_id: str = Depends(get_current_user)):
    try:
        return await svc.remove_cart_coupon(user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/checkout", status_code=status.HTTP_201_CREATED, responses=_MUTATE_RESPONSES)
async def create_checkout(
    body: CheckoutCreateRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.create_checkout(
            user_id,
            body.idempotency_key,
            delivery_address_id=str(body.delivery_address_id) if body.delivery_address_id else None,
            accepted_payable_paise=body.accepted_payable_paise,
            accepted_quote_hash=body.accepted_quote_hash,
            use_coins=body.use_coins,
            coin_type=body.coin_type,
            max_coins=body.max_coins,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/checkouts/active")
async def get_active_checkout(user_id: str = Depends(get_current_user)):
    try:
        return await svc.get_active_checkout(user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/checkouts/{checkout_id}", responses=_READ_ITEM_RESPONSES)
async def get_checkout(
    checkout_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.get_checkout(str(checkout_id), user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/addresses")
async def list_addresses(user_id: str = Depends(get_current_user)):
    try:
        return await svc.list_addresses(user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/addresses", status_code=status.HTTP_201_CREATED, responses=_MUTATE_RESPONSES)
async def create_address(
    body: DeliveryAddressUpsertRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.create_address(user_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/addresses/{address_id}", responses=_MUTATE_RESPONSES)
async def update_address(
    address_id: UUID,
    body: DeliveryAddressUpsertRequest,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.update_address(user_id, str(address_id), body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/addresses/{address_id}/select", responses=_MUTATE_RESPONSES)
async def select_address(
    address_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.select_address(user_id, str(address_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/addresses/{address_id}/default", responses=_MUTATE_RESPONSES)
async def set_default_address(
    address_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.set_default_address(user_id, str(address_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/addresses/{address_id}", responses=_READ_ITEM_RESPONSES)
async def delete_address(
    address_id: UUID,
    user_id: str = Depends(get_current_user),
):
    try:
        return await svc.delete_address(user_id, str(address_id))
    except CommerceError as exc:
        _raise_http(exc)
