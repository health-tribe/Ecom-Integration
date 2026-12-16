"""Service layer for Phase 2B — Cart & Checkout."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from repositories import commerce_addresses as addr_repo
from repositories import commerce_checkout as repo
from services.commerce_inventory import _canonical_user_id


async def list_addresses(user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.list_user_addresses, canonical_user)


async def create_address(user_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.create_user_address, canonical_user, payload)


async def update_address(user_id: str, address_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.update_user_address, canonical_user, address_id, payload)


async def select_address(user_id: str, address_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.select_user_address, canonical_user, address_id)


async def set_default_address(user_id: str, address_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.set_default_user_address, canonical_user, address_id)


async def delete_address(user_id: str, address_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(addr_repo.delete_user_address, canonical_user, address_id)


async def get_cart(user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_cart, canonical_user)


async def upsert_cart_item(
    user_id: str,
    listing_id: str,
    sku_id: str,
    quantity: int,
    *,
    use_gold_coins: Optional[bool] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.upsert_cart_item,
        canonical_user,
        listing_id,
        sku_id,
        quantity,
        use_gold_coins=use_gold_coins,
    )


async def update_cart_item(
    user_id: str,
    item_id: str,
    quantity: Optional[int] = None,
    *,
    use_gold_coins: Optional[bool] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.update_cart_item,
        canonical_user,
        item_id,
        quantity,
        use_gold_coins=use_gold_coins,
    )


async def delete_cart_item(user_id: str, item_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.delete_cart_item, canonical_user, item_id)


async def apply_cart_coupon(user_id: str, code: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.apply_cart_coupon, canonical_user, code)


async def remove_cart_coupon(user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.remove_cart_coupon, canonical_user)


async def get_active_checkout(user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_active_checkout, canonical_user)


async def get_checkout(checkout_id: str, user_id: str) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(repo.get_checkout, checkout_id, canonical_user)


async def create_checkout(
    user_id: str,
    idempotency_key: str,
    *,
    delivery_address_id: Optional[str] = None,
    accepted_payable_paise: Optional[int] = None,
    accepted_quote_hash: Optional[str] = None,
    use_coins: bool = False,
    coin_type: Optional[str] = None,
    max_coins: Optional[int] = None,
) -> dict[str, Any]:
    canonical_user = await run_in_threadpool(_canonical_user_id, user_id)
    return await run_in_threadpool(
        repo.create_checkout,
        canonical_user,
        idempotency_key,
        delivery_address_id=delivery_address_id,
        accepted_payable_paise=accepted_payable_paise,
        accepted_quote_hash=accepted_quote_hash,
        use_coins=use_coins,
        coin_type=coin_type,
        max_coins=max_coins,
    )
