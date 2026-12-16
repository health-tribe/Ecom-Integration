"""Service layer for Company-side Brand & Product Management.

Delegates product, SKU, listing, category, attribute, media, and inventory operations
directly to the existing Universal Commerce Engine (commerce_catalog & commerce_inventory).
"""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from repositories import commerce_catalog as cat_repo
from repositories import commerce_company as repo
from services import commerce_catalog as cat_svc
from services import commerce_inventory as inv_svc
from services import commerce_product_templates as tmpl_svc


def _canonical_user_id(raw_user_id: str) -> str:
    try:
        return resolve_many_to_canonical_strict([raw_user_id])[raw_user_id]
    except CanonicalIdentityLookupError as exc:
        raise cat_repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "User canonical identity unavailable",
            status_code=503,
        ) from exc


def _company_media_url(storage_key: str) -> str:
    return f"/api/commerce/company/media/file/{storage_key}"


def _with_company_media_url(row: dict[str, Any]) -> dict[str, Any]:
    return {**row, "url": _company_media_url(row["storage_key"])}


async def get_company_context(raw_user_id: str) -> dict[str, Any]:
    actor_id = _canonical_user_id(raw_user_id)
    seller = await run_in_threadpool(repo.get_active_seller_for_user, actor_id)
    return {"actor_id": actor_id, "seller": seller}


async def list_company_brands(seller_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_company_brands, seller_id)


async def request_company_brand(
    seller_id: str, actor_id: str, *, brand_name: str, description: Optional[str] = None
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.request_company_brand,
        seller_id,
        actor_id,
        brand_name=brand_name,
        description=description,
    )


async def list_active_categories() -> dict[str, Any]:
    return await cat_svc.list_categories(is_active=True, include_deleted=False, limit=100, offset=0)


async def get_category_attributes(category_id: str) -> dict[str, Any]:
    res = await cat_svc.get_category_attributes(category_id, include_inherited=True)
    effective = res.get("effective_attributes", [])
    suggestions = await run_in_threadpool(tmpl_svc.get_suggested_attributes_for_category, category_id)
    return {
        **res,
        "attributes": effective,
        "suggested_attributes": suggestions["suggested_attributes"],
        "suggested_variant_axes": suggestions["suggested_variant_axes"],
        "suggested_template_name": suggestions["template_name"],
    }


async def get_suggested_attributes(
    *, category_id: Optional[str] = None, category_name: Optional[str] = None
) -> dict[str, Any]:
    return await run_in_threadpool(
        lambda: tmpl_svc.get_suggested_attributes_for_category(category_id, category_name=category_name)
    )


async def list_company_products(
    seller_id: str,
    *,
    approval_status: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    res = await run_in_threadpool(
        repo.list_company_products,
        seller_id,
        approval_status=approval_status,
        q=q,
        limit=limit,
        offset=offset,
    )
    for item in res["items"]:
        key = item.get("primary_media_key")
        item["primary_media_url"] = _company_media_url(key) if key else None
    return res


async def get_company_product_detail(seller_id: str, product_id: str) -> dict[str, Any]:
    detail = await run_in_threadpool(repo.get_product_detail_for_workflow, product_id, seller_id=seller_id)
    detail["media"] = [_with_company_media_url(m) for m in detail["media"]]
    return detail


async def get_company_product_customer_preview(seller_id: str, product_id: str) -> dict[str, Any]:
    """Return customer-catalog-shaped preview payload for any draft/submitted/approved product owned by seller_id."""
    detail = await get_company_product_detail(seller_id, product_id)
    p = detail["product"]
    return {
        "product": {
            "id": p["id"],
            "slug": p["slug"],
            "name": p["name"],
            "subtitle": p.get("subtitle"),
            "description": p.get("description"),
            "product_type": p["product_type"],
            "category_id": p.get("category_id"),
            "category_name": p.get("category_name")
            or (f"Suggested: {p['suggested_category_name']}" if p.get("suggested_category_name") else "Pending Category"),
            "brand_id": p.get("brand_id"),
            "brand_name": p.get("brand_name"),
            "attributes_json": p.get("attributes_json") or {},
            "details_json": p.get("details_json") or {},
            "configured_sections": p.get("configured_sections") or [],
            "low_stock_threshold": p.get("low_stock_threshold", 5),
        },
        "skus": [
            {
                "sku_id": sk["id"],
                "listing_id": sk.get("listing_id") or "",
                "sku_code": sk["sku_code"],
                "variant_name": sk.get("variant_name"),
                "variant_attributes_json": sk.get("variant_attributes_json") or {},
                "sku_attributes_json": sk.get("sku_attributes_json") or {},
                "configured_sku_attributes": sk.get("configured_sku_attributes") or [],
                "is_default": bool(sk.get("is_default")),
                "mrp_paise": int(sk.get("mrp_paise") or 0),
                "selling_price_paise": int(sk.get("selling_price_paise") or 0),
                "currency": "INR",
                "available_stock": int(sk.get("stock_available") or 0),
                "stock_display_status": sk.get("stock_display_status") or "OUT_OF_STOCK",
            }
            for sk in detail["skus"]
        ],
        "media": detail["media"],
    }


async def create_company_product(seller_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    sb = await run_in_threadpool(
        repo.ensure_approved_brand_linked, seller_id, str(payload["seller_brand_id"]), actor_id
    )
    category_id = str(payload["category_id"]) if payload.get("category_id") else None
    category_request_id: Optional[str] = None
    suggested_name = payload.get("suggested_category_name")
    if not category_id and suggested_name:
        cat_req = await run_in_threadpool(
            lambda: repo.find_or_create_inline_category_request(
                seller_id,
                actor_id,
                requested_name=str(suggested_name),
                parent_category_id=str(payload["suggested_category_parent_id"])
                if payload.get("suggested_category_parent_id")
                else None,
                description=payload.get("suggested_category_description"),
            )
        )
        category_request_id = str(cat_req["id"])

    cat_payload = {
        "category_id": category_id,
        "category_request_id": category_request_id,
        "brand_id": sb["brand_id"],
        "name": payload["name"],
        "slug": payload.get("slug"),
        "subtitle": payload.get("subtitle"),
        "description": payload.get("description"),
        "product_type": payload.get("product_type", "PHYSICAL"),
        "status": "DRAFT",
        "approval_status": "DRAFT",
        "owner_seller_id": seller_id,
        "attributes_json": payload.get("attributes_json") or {},
        "details_json": payload.get("details_json") or {},
        "tax_rate_bps": payload.get("tax_rate_bps", 0),
        "hsn_sac_code": payload.get("hsn_sac_code"),
    }
    product = await run_in_threadpool(cat_repo.create_product, actor_id, cat_payload)
    product["seller_brand_id"] = str(sb["id"])
    return product


async def update_company_product(
    seller_id: str, actor_id: str, product_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    update_data = dict(payload)
    sb_id = update_data.pop("seller_brand_id", None)
    if sb_id is not None:
        sb = await run_in_threadpool(repo.ensure_approved_brand_linked, seller_id, str(sb_id), actor_id)
        update_data["brand_id"] = sb["brand_id"]

    suggested_name = update_data.pop("suggested_category_name", None)
    suggested_parent = update_data.pop("suggested_category_parent_id", None)
    suggested_desc = update_data.pop("suggested_category_description", None)
    if suggested_name and not update_data.get("category_id"):
        cat_req = await run_in_threadpool(
            lambda: repo.find_or_create_inline_category_request(
                seller_id,
                actor_id,
                requested_name=str(suggested_name),
                parent_category_id=str(suggested_parent) if suggested_parent else None,
                description=suggested_desc,
            )
        )
        update_data["category_id"] = None
        update_data["category_request_id"] = str(cat_req["id"])
    elif update_data.get("category_id"):
        update_data["category_request_id"] = None

    return await run_in_threadpool(cat_repo.update_product, product_id, actor_id, update_data)


async def create_company_sku_with_listing(
    seller: dict[str, Any], actor_id: str, product_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    seller_id = str(seller["id"])
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    sku_code = (payload.get("sku_code") or "").strip()
    if not sku_code:
        sku_code = await run_in_threadpool(
            repo.generate_unique_sku_code, product_id, str(seller.get("seller_code") or "SLR")
        )
    sku_payload = {
        "sku_code": sku_code,
        "barcode": payload.get("barcode"),
        "variant_name": payload.get("variant_name"),
        "variant_attributes_json": payload.get("variant_attributes_json") or {},
        "sku_attributes_json": payload.get("sku_attributes_json") or {},
        "weight_grams": payload.get("weight_grams"),
        "dimensions_json": payload.get("dimensions_json"),
        "is_default": bool(payload.get("is_default", False)),
        "status": "DRAFT",
    }
    sku = await run_in_threadpool(
        lambda: cat_repo.create_sku(product_id, actor_id, sku_payload, allow_company_variants=True)
    )
    listing_payload = {
        "seller_id": seller_id,
        "sku_id": sku["id"],
        "seller_sku_code": sku["sku_code"],
        "mrp_paise": int(payload["mrp_paise"]),
        "selling_price_paise": int(payload["selling_price_paise"]),
        "currency": "INR",
        "inventory_authority": seller.get("default_inventory_authority") or "LOCAL",
        "fulfilment_mode": seller.get("default_fulfilment_mode") or "PARTNER",
        "is_default_offer": False,
        "listing_status": "DRAFT",
    }
    try:
        listing = await run_in_threadpool(cat_repo.create_listing, actor_id, listing_payload)
    except Exception:
        await run_in_threadpool(cat_repo.soft_delete_sku, sku["id"], actor_id, int(sku["version"]))
        raise

    initial_stock = int(payload.get("initial_stock") or 0)
    inventory = None
    if initial_stock > 0:
        inventory = await inv_svc.adjust_inventory(
            listing["id"],
            actor_id,
            delta=initial_stock,
            action="RESTOCK",
            reason="Initial company product stock",
            expected_version=None,
        )
    return {"sku": sku, "listing": listing, "inventory": inventory}


async def update_company_sku_with_listing(
    seller_id: str, actor_id: str, product_id: str, sku_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    ctx = await run_in_threadpool(repo.get_sku_listing_inventory_context, seller_id, product_id, sku_id)
    sku_fields = {
        "sku_code",
        "barcode",
        "variant_name",
        "variant_attributes_json",
        "sku_attributes_json",
        "weight_grams",
        "dimensions_json",
        "is_default",
    }
    listing_fields = {"mrp_paise", "selling_price_paise"}
    wants_structural_sku_edit = any(k in payload for k in sku_fields)
    wants_price_edit = any(k in payload for k in listing_fields)

    if wants_structural_sku_edit and ctx["product_approval_status"] not in ("DRAFT", "CHANGES_REQUESTED", "REJECTED"):
        raise cat_repo.CommerceError(
            "COMPANY_PRODUCT_NOT_EDITABLE",
            f"SKU attributes cannot be edited while product is {ctx['product_approval_status']}. Reopen product for editing first.",
            status_code=409,
        )

    if wants_price_edit and ctx["product_approval_status"] not in ("DRAFT", "CHANGES_REQUESTED", "REJECTED", "APPROVED"):
        raise cat_repo.CommerceError(
            "COMPANY_PRODUCT_NOT_EDITABLE",
            f"Pricing cannot be edited while product is {ctx['product_approval_status']}.",
            status_code=409,
        )

    sku_result = None
    if wants_structural_sku_edit:
        sku_update = {k: payload[k] for k in sku_fields if k in payload}
        sku_update["expected_version"] = payload.get("expected_sku_version") or int(ctx["sku_version"])
        sku_result = await run_in_threadpool(
            lambda: cat_repo.update_sku(sku_id, actor_id, sku_update, allow_company_variants=True)
        )

    listing_result = None
    if wants_price_edit and ctx.get("listing_id"):
        new_mrp = int(payload["mrp_paise"]) if "mrp_paise" in payload else int(ctx["mrp_paise"])
        new_selling = int(payload["selling_price_paise"]) if "selling_price_paise" in payload else int(ctx["selling_price_paise"])
        if new_selling > new_mrp:
            raise cat_repo.CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "Selling price cannot exceed MRP.",
            )
        listing_update = {k: payload[k] for k in listing_fields if k in payload}
        listing_update["expected_version"] = payload.get("expected_listing_version") or int(ctx["listing_version"])
        listing_result = await run_in_threadpool(cat_repo.update_listing, ctx["listing_id"], actor_id, listing_update)

    inventory_result = None
    if "stock_on_hand" in payload and payload["stock_on_hand"] is not None and ctx.get("listing_id"):
        target_stock = int(payload["stock_on_hand"])
        current_on_hand = int(ctx["inv_on_hand"]) if ctx.get("inv_on_hand") is not None else 0
        delta = target_stock - current_on_hand
        if delta != 0:
            inventory_result = await inv_svc.adjust_inventory(
                ctx["listing_id"],
                actor_id,
                delta=delta,
                action="RESTOCK" if delta > 0 else "ADJUSTMENT",
                reason="Company manual stock update",
                expected_version=ctx.get("inv_version"),
            )

    return {"sku": sku_result, "listing": listing_result, "inventory": inventory_result}


async def delete_company_sku(seller_id: str, actor_id: str, product_id: str, sku_id: str) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    ctx = await run_in_threadpool(repo.get_sku_listing_inventory_context, seller_id, product_id, sku_id)
    if ctx.get("listing_id"):
        await run_in_threadpool(cat_repo.soft_delete_listing, ctx["listing_id"], actor_id, int(ctx["listing_version"]))
    return await run_in_threadpool(cat_repo.soft_delete_sku, sku_id, actor_id, int(ctx["sku_version"]))


async def upload_company_product_media(
    seller_id: str,
    actor_id: str,
    product_id: str,
    *,
    contents: bytes,
    content_type: str,
    sku_id: Optional[str] = None,
    alt_text: Optional[str] = None,
    display_order: int = 0,
    is_primary: bool = False,
) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    max_images = await run_in_threadpool(repo.get_max_product_images)
    current_count = await run_in_threadpool(repo.count_product_media, product_id)
    if current_count >= max_images:
        raise cat_repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"Maximum of {max_images} images reached for this product.",
        )
    if display_order == 0 and current_count > 0:
        display_order = current_count
    row = await cat_svc.upload_product_media(
        product_id,
        actor_id,
        contents=contents,
        content_type=content_type,
        sku_id=sku_id,
        alt_text=alt_text,
        display_order=display_order,
        is_primary=is_primary,
    )
    return _with_company_media_url(row)


async def reorder_company_product_media(
    seller_id: str, actor_id: str, product_id: str, media_ids: list[str]
) -> list[dict[str, Any]]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    rows = await cat_svc.reorder_product_media(product_id, actor_id, media_ids)
    return [_with_company_media_url(r) for r in rows]


async def update_company_product_media(
    seller_id: str, actor_id: str, product_id: str, media_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    row = await cat_svc.update_product_media(product_id, media_id, actor_id, payload)
    return _with_company_media_url(row)


async def replace_company_product_media(
    seller_id: str,
    actor_id: str,
    product_id: str,
    media_id: str,
    *,
    contents: bytes,
    content_type: str,
) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    row = await cat_svc.replace_product_media(
        product_id, media_id, actor_id, contents=contents, content_type=content_type
    )
    return _with_company_media_url(row)


async def delete_company_product_media(
    seller_id: str, actor_id: str, product_id: str, media_id: str
) -> dict[str, Any]:
    await run_in_threadpool(repo.assert_company_product_editable, seller_id, product_id)
    return await cat_svc.delete_product_media(product_id, media_id, actor_id)


async def reopen_approved_product_for_edit(seller_id: str, actor_id: str, product_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.reopen_approved_product_for_edit, seller_id, actor_id, product_id)


async def get_company_commerce_config() -> dict[str, Any]:
    max_images = await run_in_threadpool(repo.get_max_product_images)
    low_stock_threshold = await run_in_threadpool(repo.get_low_stock_threshold)
    return {
        "max_product_images": max_images,
        "low_stock_threshold": low_stock_threshold,
        "gallery_preview": {
            "height_px": 354,
            "max_width_px": 520,
            "recommended_aspect": "Full width up to 520px x 354px height",
        },
        "allowed_image_types": ["image/jpeg", "image/png", "image/webp"],
        "max_image_size_mb": 10,
    }


async def set_max_product_images(
    max_images: int, *, low_stock_threshold: Optional[int] = None
) -> dict[str, Any]:
    updated = await run_in_threadpool(repo.set_max_product_images, max_images)
    threshold = (
        await run_in_threadpool(repo.set_low_stock_threshold, low_stock_threshold)
        if low_stock_threshold is not None
        else await run_in_threadpool(repo.get_low_stock_threshold)
    )
    return {"max_product_images": updated, "low_stock_threshold": threshold}


async def list_company_category_requests(seller_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_company_category_requests, seller_id)


async def create_company_category_request(
    seller_id: str,
    actor_id: str,
    *,
    requested_name: str,
    parent_category_id: Optional[str] = None,
    description: Optional[str] = None,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.create_company_category_request,
        seller_id,
        actor_id,
        requested_name=requested_name,
        parent_category_id=parent_category_id,
        description=description,
    )


async def list_admin_category_requests(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_admin_category_requests, **kwargs)


async def approve_or_map_category_request(
    request_id: str,
    admin_id: str,
    *,
    map_to_category_id: Optional[str] = None,
    slug: Optional[str] = None,
    note: Optional[str] = None,
) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.approve_or_map_category_request,
        request_id,
        actor,
        map_to_category_id=map_to_category_id,
        slug=slug,
        note=note,
    )


async def reject_category_request(request_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.reject_category_request, request_id, actor, reason=reason)


async def is_company_product_media_accessible(seller_id: str, storage_key: str) -> bool:
    return await run_in_threadpool(repo.is_company_product_media_accessible, seller_id, storage_key)


async def submit_company_product(seller_id: str, actor_id: str, product_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.submit_company_product, seller_id, actor_id, product_id)


# --- Admin Brand & Product Approval ---

async def list_admin_seller_brands(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_admin_seller_brands, **kwargs)


async def approve_seller_brand(seller_brand_id: str, admin_id: str, *, note: Optional[str] = None) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.approve_seller_brand, seller_brand_id, actor, note=note)


async def reject_seller_brand(seller_brand_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.reject_seller_brand, seller_brand_id, actor, reason=reason)


async def list_admin_product_approvals(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_admin_product_approvals, **kwargs)


async def get_admin_product_approval_detail(product_id: str) -> dict[str, Any]:
    detail = await run_in_threadpool(repo.get_product_detail_for_workflow, product_id, seller_id=None)
    detail["media"] = [cat_svc._with_admin_media_url(m) for m in detail["media"]]
    return detail


async def approve_company_product(
    product_id: str,
    admin_id: str,
    *,
    note: Optional[str] = None,
    resolve_category_id: Optional[str] = None,
    create_suggested_category: bool = False,
    new_category_parent_id: Optional[str] = None,
    new_category_slug: Optional[str] = None,
    confirm_reviewed: bool = True,
    delivery_policy_override: Optional[dict[str, Any]] = None,
    clear_delivery_policy_override: bool = False,
    coin_redemption: Optional[dict[str, Any]] = None,
    purchase_reward: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(
        lambda: repo.approve_company_product(
            product_id,
            actor,
            note=note,
            resolve_category_id=resolve_category_id,
            create_suggested_category=create_suggested_category,
            new_category_parent_id=new_category_parent_id,
            new_category_slug=new_category_slug,
            confirm_reviewed=confirm_reviewed,
            delivery_policy_override=delivery_policy_override,
            clear_delivery_policy_override=clear_delivery_policy_override,
            coin_redemption=coin_redemption,
            purchase_reward=purchase_reward,
        )
    )


async def request_changes_company_product(product_id: str, admin_id: str, *, note: str) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.request_changes_company_product, product_id, actor, note=note)


async def reject_company_product(product_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.reject_company_product, product_id, actor, reason=reason)
