"""Company Portal API router: Company Profile, My Brands, and My Products."""
from __future__ import annotations

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile

from core.auth_deps import get_current_user
from repositories.commerce_catalog import CommerceError
from routers.commerce_admin_catalog import (
    _AUTH_RESPONSES,
    _MUTATE_RESPONSES,
    _READ_ITEM_RESPONSES,
    _UPLOAD_RESPONSES,
    _raise_http,
    _serve_commerce_media,
)
from schemas.commerce import CommerceMediaReorderRequest, CommerceMediaUpdate
from schemas.commerce_company import (
    CompanyBrandCreateRequest,
    CompanyCategoryRequestCreate,
    CompanyProductCreateRequest,
    CompanyProductUpdateRequest,
    CompanySkuCreateRequest,
    CompanySkuUpdateRequest,
    ProductApprovalStatus,
)
from services import commerce_company as svc

router = APIRouter(responses=_AUTH_RESPONSES)


async def require_active_seller_member(user_id: str = Depends(get_current_user)) -> dict:
    try:
        return await svc.get_company_context(user_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/profile")
async def get_company_profile(ctx: dict = Depends(require_active_seller_member)):
    return ctx["seller"]


@router.get("/config")
async def get_company_commerce_config(_ctx: dict = Depends(require_active_seller_member)):
    return await svc.get_company_commerce_config()


@router.get("/category-requests")
async def list_company_category_requests(ctx: dict = Depends(require_active_seller_member)):
    return await svc.list_company_category_requests(str(ctx["seller"]["id"]))


@router.post("/category-requests", status_code=201, responses=_MUTATE_RESPONSES)
async def create_company_category_request(
    body: CompanyCategoryRequestCreate,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.create_company_category_request(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            requested_name=body.requested_name,
            parent_category_id=str(body.parent_category_id) if body.parent_category_id else None,
            description=body.description,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/brands")
async def list_company_brands(ctx: dict = Depends(require_active_seller_member)):
    try:
        return await svc.list_company_brands(str(ctx["seller"]["id"]))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/brands", status_code=201, responses=_MUTATE_RESPONSES)
async def request_company_brand(
    body: CompanyBrandCreateRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.request_company_brand(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            brand_name=body.brand_name,
            description=body.description,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/categories")
async def list_company_categories(_ctx: dict = Depends(require_active_seller_member)):
    return await svc.list_active_categories()


@router.get("/categories/{category_id}/attributes", responses=_READ_ITEM_RESPONSES)
async def get_company_category_attributes(
    category_id: UUID,
    _ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.get_category_attributes(str(category_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/suggested-attributes")
async def get_company_suggested_attributes(
    category_id: Optional[UUID] = Query(default=None),
    category_name: Optional[str] = Query(default=None, max_length=120),
    _ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.get_suggested_attributes(
            category_id=str(category_id) if category_id else None,
            category_name=category_name,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products")
async def list_company_products(
    approval_status: Optional[ProductApprovalStatus] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    ctx: dict = Depends(require_active_seller_member),
):
    return await svc.list_company_products(
        str(ctx["seller"]["id"]),
        approval_status=approval_status,
        q=q,
        limit=limit,
        offset=offset,
    )


@router.post("/products", status_code=201, responses=_MUTATE_RESPONSES)
async def create_company_product(
    body: CompanyProductCreateRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.create_company_product(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            body.model_dump(),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products/{product_id}", responses=_READ_ITEM_RESPONSES)
async def get_company_product_detail(
    product_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.get_company_product_detail(str(ctx["seller"]["id"]), str(product_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products/{product_id}/preview", responses=_READ_ITEM_RESPONSES)
async def get_company_product_customer_preview(
    product_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.get_company_product_customer_preview(
            str(ctx["seller"]["id"]), str(product_id)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}", responses=_MUTATE_RESPONSES)
async def update_company_product(
    product_id: UUID,
    body: CompanyProductUpdateRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.update_company_product(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            body.model_dump(exclude_unset=True),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/products/{product_id}/submit", responses=_MUTATE_RESPONSES)
async def submit_company_product(
    product_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.submit_company_product(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/products/{product_id}/reopen-for-edit", responses=_MUTATE_RESPONSES)
async def reopen_company_product_for_edit(
    product_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.reopen_approved_product_for_edit(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/products/{product_id}/skus", status_code=201, responses=_MUTATE_RESPONSES)
async def create_company_sku(
    product_id: UUID,
    body: CompanySkuCreateRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.create_company_sku_with_listing(
            ctx["seller"],
            ctx["actor_id"],
            str(product_id),
            body.model_dump(),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}/skus/{sku_id}", responses=_MUTATE_RESPONSES)
async def update_company_sku(
    product_id: UUID,
    sku_id: UUID,
    body: CompanySkuUpdateRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.update_company_sku_with_listing(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            str(sku_id),
            body.model_dump(exclude_unset=True),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/products/{product_id}/skus/{sku_id}", responses=_MUTATE_RESPONSES)
async def delete_company_sku(
    product_id: UUID,
    sku_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.delete_company_sku(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            str(sku_id),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/products/{product_id}/media/upload", status_code=201, responses=_UPLOAD_RESPONSES)
async def upload_company_product_media(
    product_id: UUID,
    file: UploadFile = File(...),
    sku_id: Optional[UUID] = Form(default=None),
    alt_text: Optional[str] = Form(default=None, max_length=240),
    display_order: int = Form(default=0, ge=0, le=100_000),
    is_primary: bool = Form(default=False),
    ctx: dict = Depends(require_active_seller_member),
):
    contents = await file.read()
    try:
        return await svc.upload_company_product_media(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            contents=contents,
            content_type=file.content_type or "",
            sku_id=str(sku_id) if sku_id else None,
            alt_text=alt_text,
            display_order=display_order,
            is_primary=is_primary,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/media/reorder", responses=_READ_ITEM_RESPONSES)
async def reorder_company_product_media(
    product_id: UUID,
    body: CommerceMediaReorderRequest,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        items = await svc.reorder_company_product_media(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            [str(mid) for mid in body.media_ids],
        )
        return {"items": items}
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}/media/{media_id}", responses=_READ_ITEM_RESPONSES)
async def update_company_product_media(
    product_id: UUID,
    media_id: UUID,
    body: CommerceMediaUpdate,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.update_company_product_media(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            str(media_id),
            body.model_dump(exclude_unset=True),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/media/{media_id}/replace", responses=_UPLOAD_RESPONSES)
async def replace_company_product_media(
    product_id: UUID,
    media_id: UUID,
    file: UploadFile = File(...),
    ctx: dict = Depends(require_active_seller_member),
):
    contents = await file.read()
    try:
        return await svc.replace_company_product_media(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            str(media_id),
            contents=contents,
            content_type=file.content_type or "",
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/products/{product_id}/media/{media_id}", responses=_READ_ITEM_RESPONSES)
async def delete_company_product_media(
    product_id: UUID,
    media_id: UUID,
    ctx: dict = Depends(require_active_seller_member),
):
    try:
        return await svc.delete_company_product_media(
            str(ctx["seller"]["id"]),
            ctx["actor_id"],
            str(product_id),
            str(media_id),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/media/file/{object_path:path}", responses=_READ_ITEM_RESPONSES)
async def get_company_commerce_media_file(
    object_path: str,
    ctx: dict = Depends(require_active_seller_member),
):
    clean = (object_path or "").strip().lstrip("/")
    if not clean or ".." in clean.split("/") or "\\" in clean:
        raise HTTPException(status_code=400, detail="Invalid media path")
    if not await svc.is_company_product_media_accessible(str(ctx["seller"]["id"]), clean):
        raise HTTPException(status_code=404, detail="Media not found")
    return _serve_commerce_media(clean)
