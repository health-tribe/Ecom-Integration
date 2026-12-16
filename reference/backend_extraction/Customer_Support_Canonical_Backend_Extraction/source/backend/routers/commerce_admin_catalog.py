"""Admin API router for Universal Commerce Engine — Phase 1A (Categories & Brands)."""
from __future__ import annotations

from typing import Literal, Optional
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import BaseModel

from integrations.storage import is_not_found, local_object_path, local_storage_enabled, presigned_get_url
from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from schemas.commerce import (
    AllowedCoinType,
    AttributeDataType,
    CategoryAttributeMappingPut,
    CategoryAttributeValidateRequest,
    CommerceAttributeCreate,
    CommerceAttributeUpdate,
    CommerceBrandCreate,
    CommerceBrandUpdate,
    CommerceCategoryCreate,
    CommerceCategoryUpdate,
    CommerceListingCreate,
    CommerceListingStatusUpdate,
    CommerceListingUpdate,
    CommerceMediaReorderRequest,
    CommerceMediaUpdate,
    CommerceProductCreate,
    CommerceProductStatusUpdate,
    CommerceProductUpdate,
    CommerceSellerCreate,
    CommerceSellerStatusUpdate,
    CommerceSellerUpdate,
    CommerceSkuCreate,
    CommerceSkuStatusUpdate,
    CommerceSkuUpdate,
    CommerceVersionRequest,
    FulfilmentMode,
    InventoryAuthority,
    ListingStatus,
    ProductStatus,
    ProductType,
    SellerStatus,
    SellerType,
)
from starlette.concurrency import run_in_threadpool
from services import commerce_catalog as svc
from services import commerce_company as company_svc
from services import commerce_coin_redemption as coin_svc
from services import commerce_delivery_policy as dp_svc
from services import commerce_product_templates as tmpl_svc
from services import commerce_purchase_rewards as pr_svc
from schemas.commerce_company import (
    AdminBrandApproveRequest,
    AdminBrandRejectRequest,
    AdminCategoryRequestApprove,
    AdminCategoryRequestReject,
    AdminCommerceMediaConfigUpdate,
    AdminGlobalDeliveryPolicyUpdate,
    AdminProductApproveRequest,
    AdminProductCoinRedemptionUpdate,
    AdminProductFeedbackRequest,
    AdminProductPurchaseRewardUpdate,
    AdminScopedDeliveryPolicyUpdate,
    CompanyBrandStatus,
    ProductApprovalStatus,
)

class CommerceErrorDetail(BaseModel):
    code: str
    message: str


class CommerceErrorResponse(BaseModel):
    success: bool = False
    error: CommerceErrorDetail


_AUTH_RESPONSES = {
    401: {"model": CommerceErrorResponse, "description": "Missing, invalid, or expired Bearer token"},
    403: {"model": CommerceErrorResponse, "description": "Admin role required"},
    422: {"description": "Request validation or commerce business-rule error"},
}
_NOT_FOUND_RESP = {404: {"model": CommerceErrorResponse, "description": "Resource or referenced parent not found"}}
_CONFLICT_RESP = {409: {"model": CommerceErrorResponse, "description": "Duplicate slug/name/code, version conflict, or dependency in use"}}
_BAD_REQUEST_RESP = {400: {"model": CommerceErrorResponse, "description": "Invalid media path, MIME type, file signature, or file size"}}

_READ_ITEM_RESPONSES = {**_NOT_FOUND_RESP}
_CREATE_WITH_REF_RESPONSES = {**_NOT_FOUND_RESP, **_CONFLICT_RESP}
_CREATE_CONFLICT_RESPONSES = {**_CONFLICT_RESP}
_MUTATE_RESPONSES = {**_NOT_FOUND_RESP, **_CONFLICT_RESP}
_UPLOAD_RESPONSES = {**_BAD_REQUEST_RESP, **_NOT_FOUND_RESP}
_MEDIA_ADMIN_RESPONSES = {**_BAD_REQUEST_RESP, **_NOT_FOUND_RESP}
_MEDIA_PUBLIC_RESPONSES = {**_BAD_REQUEST_RESP, **_NOT_FOUND_RESP, 422: {"description": "Invalid request parameters"}}

router = APIRouter(responses=_AUTH_RESPONSES)
media_router = APIRouter()


def _raise_http(exc: CommerceError) -> None:
    detail: dict[str, object] = {"code": exc.code, "message": exc.message}
    if getattr(exc, "details", None) is not None:
        detail["details"] = exc.details
    raise HTTPException(
        status_code=exc.status_code,
        detail=detail,
    ) from exc


# --- Audit & Tree (static routes before dynamic /{id} routes) ---

@router.get("/audit")
async def get_commerce_audit_logs(
    entity_type: Optional[Literal["CATEGORY", "BRAND", "ATTRIBUTE", "CATEGORY_ATTRIBUTE", "PRODUCT", "SKU", "PRODUCT_MEDIA", "SELLER", "LISTING"]] = Query(default=None),
    entity_id: Optional[UUID] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    items = await svc.list_audit_logs(
        entity_type=entity_type,
        entity_id=str(entity_id) if entity_id else None,
        limit=limit,
        offset=offset,
    )
    return {"items": items, "limit": limit, "offset": offset}


@router.get("/categories/tree")
async def get_commerce_category_tree(
    is_active: Optional[bool] = Query(default=None),
    _admin_id: str = Depends(require_admin_role),
):
    return {"categories": await svc.list_category_tree(is_active=is_active)}


# --- Categories CRUD ---

@router.post("/categories", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_commerce_category(
    body: CommerceCategoryCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_category(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/categories")
async def list_commerce_categories(
    q: Optional[str] = Query(default=None, max_length=120),
    parent_id: Optional[UUID] = Query(default=None),
    root_only: bool = Query(default=False),
    is_active: Optional[bool] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_categories(
        q=q,
        parent_id=str(parent_id) if parent_id else None,
        root_only=root_only,
        is_active=is_active,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/categories/{category_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_category(
    category_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_category(str(category_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/categories/{category_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_category(
    category_id: UUID,
    body: CommerceCategoryUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_category(
            str(category_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/categories/{category_id}/activate", responses=_MUTATE_RESPONSES)
async def activate_commerce_category(
    category_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_category_status(
            str(category_id), admin_id, is_active=True, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/categories/{category_id}/deactivate", responses=_MUTATE_RESPONSES)
async def deactivate_commerce_category(
    category_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_category_status(
            str(category_id), admin_id, is_active=False, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/categories/{category_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_category(
    category_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_category(str(category_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- Brands CRUD ---

@router.post("/brands", status_code=201, responses=_CREATE_CONFLICT_RESPONSES)
async def create_commerce_brand(
    body: CommerceBrandCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_brand(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/brands")
async def list_commerce_brands(
    q: Optional[str] = Query(default=None, max_length=120),
    is_active: Optional[bool] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_brands(
        q=q,
        is_active=is_active,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/brands/{brand_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_brand(
    brand_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_brand(str(brand_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/brands/{brand_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_brand(
    brand_id: UUID,
    body: CommerceBrandUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_brand(
            str(brand_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/brands/{brand_id}/activate", responses=_MUTATE_RESPONSES)
async def activate_commerce_brand(
    brand_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_brand_status(
            str(brand_id), admin_id, is_active=True, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/brands/{brand_id}/deactivate", responses=_MUTATE_RESPONSES)
async def deactivate_commerce_brand(
    brand_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_brand_status(
            str(brand_id), admin_id, is_active=False, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/brands/{brand_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_brand(
    brand_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_brand(str(brand_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- Dynamic Attribute Definitions CRUD ---

@router.post("/attributes", status_code=201, responses=_CREATE_CONFLICT_RESPONSES)
async def create_commerce_attribute(
    body: CommerceAttributeCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_attribute(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/attributes")
async def list_commerce_attributes(
    q: Optional[str] = Query(default=None, max_length=120),
    data_type: Optional[AttributeDataType] = Query(default=None),
    is_active: Optional[bool] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_attributes(
        q=q,
        data_type=data_type,
        is_active=is_active,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/attributes/{attribute_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_attribute(
    attribute_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_attribute(str(attribute_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/attributes/{attribute_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_attribute(
    attribute_id: UUID,
    body: CommerceAttributeUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_attribute(
            str(attribute_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/attributes/{attribute_id}/activate", responses=_MUTATE_RESPONSES)
async def activate_commerce_attribute(
    attribute_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_attribute_status(
            str(attribute_id), admin_id, is_active=True, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/attributes/{attribute_id}/deactivate", responses=_MUTATE_RESPONSES)
async def deactivate_commerce_attribute(
    attribute_id: UUID,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_attribute_status(
            str(attribute_id), admin_id, is_active=False, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/attributes/{attribute_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_attribute(
    attribute_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_attribute(str(attribute_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- Category-Attribute Mappings, Inheritance & Validation ---

@router.get("/categories/{category_id}/attributes", responses=_READ_ITEM_RESPONSES)
async def get_commerce_category_attributes(
    category_id: UUID,
    include_inherited: bool = Query(default=True),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_category_attributes(
            str(category_id), include_inherited=include_inherited
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/categories/{category_id}/attributes", responses=_MUTATE_RESPONSES)
async def put_commerce_category_attributes(
    category_id: UUID,
    body: CategoryAttributeMappingPut,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_category_attributes(
            str(category_id),
            admin_id,
            expected_version=body.expected_version,
            attributes=[item.model_dump() for item in body.attributes],
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/categories/{category_id}/attributes/validate", responses=_READ_ITEM_RESPONSES)
async def validate_commerce_category_attributes(
    category_id: UUID,
    body: CategoryAttributeValidateRequest,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.validate_category_attribute_values(
            str(category_id),
            attributes=body.attributes,
            variant_attributes=body.variant_attributes,
        )
    except CommerceError as exc:
        _raise_http(exc)


# --- Product Master CRUD (Phase 1C) ---

@router.post("/products", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_commerce_product(
    body: CommerceProductCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_product(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products")
async def list_commerce_products(
    q: Optional[str] = Query(default=None, max_length=160),
    category_id: Optional[UUID] = Query(default=None),
    brand_id: Optional[UUID] = Query(default=None),
    product_type: Optional[ProductType] = Query(default=None),
    status: Optional[ProductStatus] = Query(default=None),
    allowed_coin_type: Optional[AllowedCoinType] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_products(
        q=q,
        category_id=str(category_id) if category_id else None,
        brand_id=str(brand_id) if brand_id else None,
        product_type=product_type,
        status=status,
        allowed_coin_type=allowed_coin_type,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/products/{product_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_product(
    product_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_product(str(product_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_product(
    product_id: UUID,
    body: CommerceProductUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_product(
            str(product_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}/status", responses=_MUTATE_RESPONSES)
async def update_commerce_product_status(
    product_id: UUID,
    body: CommerceProductStatusUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_product_status(
            str(product_id), admin_id, status=body.status, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/products/{product_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_product(
    product_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_product(str(product_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- SKU & Variant Management (Phase 1D) ---

@router.post("/products/{product_id}/skus", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_commerce_sku(
    product_id: UUID,
    body: CommerceSkuCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_sku(str(product_id), admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products/{product_id}/skus", responses=_READ_ITEM_RESPONSES)
async def list_commerce_skus(
    product_id: UUID,
    q: Optional[str] = Query(default=None, max_length=120),
    status: Optional[ProductStatus] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.list_skus(
            str(product_id),
            q=q,
            status=status,
            include_deleted=include_deleted,
            limit=limit,
            offset=offset,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/skus/{sku_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_sku(
    sku_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_sku(str(sku_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/skus/{sku_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_sku(
    sku_id: UUID,
    body: CommerceSkuUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_sku(
            str(sku_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/skus/{sku_id}/status", responses=_MUTATE_RESPONSES)
async def update_commerce_sku_status(
    sku_id: UUID,
    body: CommerceSkuStatusUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_sku_status(
            str(sku_id), admin_id, status=body.status, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/skus/{sku_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_sku(
    sku_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_sku(str(sku_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- Product & SKU Media Management (Phase 1E) ---

def _serve_commerce_media(object_path: str):
    clean = (object_path or "").strip().lstrip("/")
    if not clean or ".." in clean.split("/") or "\\" in clean:
        raise HTTPException(status_code=400, detail="Invalid media path")
    if local_storage_enabled():
        target = local_object_path(svc.COMMERCE_MEDIA_BUCKET, clean)
        if not target.is_file():
            raise HTTPException(status_code=404, detail="Media not found")
        return FileResponse(target, headers={"Cache-Control": "private, no-store"})
    try:
        url = presigned_get_url(svc.COMMERCE_MEDIA_BUCKET, clean, private=True)
    except Exception as exc:
        if is_not_found(exc):
            raise HTTPException(status_code=404, detail="Media not found") from exc
        raise
    return RedirectResponse(url=url, status_code=307, headers={"Cache-Control": "private, no-store"})


@router.post("/products/{product_id}/media/upload", status_code=201, responses=_UPLOAD_RESPONSES)
async def upload_commerce_product_media(
    product_id: UUID,
    file: UploadFile = File(...),
    sku_id: Optional[UUID] = Form(default=None),
    alt_text: Optional[str] = Form(default=None, max_length=240),
    display_order: int = Form(default=0, ge=0, le=100_000),
    is_primary: bool = Form(default=False),
    admin_id: str = Depends(require_admin_role),
):
    contents = await file.read()
    try:
        return await svc.upload_product_media(
            str(product_id),
            admin_id,
            contents=contents,
            content_type=file.content_type or "",
            sku_id=str(sku_id) if sku_id else None,
            alt_text=alt_text,
            display_order=display_order,
            is_primary=is_primary,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/products/{product_id}/media", responses=_READ_ITEM_RESPONSES)
async def list_commerce_product_media(
    product_id: UUID,
    sku_id: Optional[UUID] = Query(default=None),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        items = await svc.list_product_media(str(product_id), sku_id=str(sku_id) if sku_id else None)
        return {"items": items}
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/media/reorder", responses=_READ_ITEM_RESPONSES)
async def reorder_commerce_product_media(
    product_id: UUID,
    body: CommerceMediaReorderRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        items = await svc.reorder_product_media(
            str(product_id), admin_id, [str(mid) for mid in body.media_ids]
        )
        return {"items": items}
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/products/{product_id}/media/{media_id}", responses=_READ_ITEM_RESPONSES)
async def update_commerce_product_media(
    product_id: UUID,
    media_id: UUID,
    body: CommerceMediaUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_product_media(
            str(product_id), str(media_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/products/{product_id}/media/{media_id}", responses=_READ_ITEM_RESPONSES)
async def delete_commerce_product_media(
    product_id: UUID,
    media_id: UUID,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.delete_product_media(str(product_id), str(media_id), admin_id)
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/media/file/{object_path:path}", responses=_MEDIA_ADMIN_RESPONSES)
async def get_admin_commerce_media_file(
    object_path: str,
    _admin_id: str = Depends(require_admin_role),
):
    return _serve_commerce_media(object_path)


@media_router.get("/media/file/{object_path:path}", responses=_MEDIA_PUBLIC_RESPONSES)
async def get_public_commerce_media_file(object_path: str):
    clean = (object_path or "").strip().lstrip("/")
    if not clean or ".." in clean.split("/") or "\\" in clean:
        raise HTTPException(status_code=400, detail="Invalid media path")
    if not await svc.is_public_product_media_accessible(clean):
        raise HTTPException(status_code=404, detail="Media not found")
    return _serve_commerce_media(clean)


@media_router.get("/products")
async def list_public_catalog_products(
    category_id: Optional[UUID] = Query(default=None),
    brand_id: Optional[UUID] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
):
    return await svc.list_public_catalog_products(
        category_id=str(category_id) if category_id else None,
        brand_id=str(brand_id) if brand_id else None,
        q=q,
        limit=limit,
        offset=offset,
    )


@media_router.get("/products/{product_id_or_slug}", responses=_READ_ITEM_RESPONSES)
async def get_public_catalog_product_detail(product_id_or_slug: str):
    try:
        return await svc.get_public_catalog_product_detail(product_id_or_slug)
    except CommerceError as exc:
        _raise_http(exc)


# --- Minimal Seller Master & Seller-Product Listings (Phase 1F) ---

@router.post("/sellers", status_code=201, responses=_CREATE_CONFLICT_RESPONSES)
async def create_commerce_seller(
    body: CommerceSellerCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_seller(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/sellers")
async def list_commerce_sellers(
    q: Optional[str] = Query(default=None, max_length=120),
    seller_type: Optional[SellerType] = Query(default=None),
    status: Optional[SellerStatus] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_sellers(
        q=q,
        seller_type=seller_type,
        status=status,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/sellers/{seller_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_seller(
    seller_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_seller(str(seller_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/sellers/{seller_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_seller(
    seller_id: UUID,
    body: CommerceSellerUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_seller(str(seller_id), admin_id, body.model_dump(exclude_unset=True))
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/sellers/{seller_id}/status", responses=_MUTATE_RESPONSES)
async def update_commerce_seller_status(
    seller_id: UUID,
    body: CommerceSellerStatusUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_seller_status(
            str(seller_id), admin_id, status=body.status, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/sellers/{seller_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_seller(
    seller_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_seller(str(seller_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/listings", status_code=201, responses=_CREATE_WITH_REF_RESPONSES)
async def create_commerce_listing(
    body: CommerceListingCreate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.create_listing(admin_id, body.model_dump())
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/listings")
async def list_commerce_listings(
    sku_id: Optional[UUID] = Query(default=None),
    seller_id: Optional[UUID] = Query(default=None),
    listing_status: Optional[ListingStatus] = Query(default=None),
    inventory_authority: Optional[InventoryAuthority] = Query(default=None),
    fulfilment_mode: Optional[FulfilmentMode] = Query(default=None),
    include_deleted: bool = Query(default=False),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await svc.list_listings(
        sku_id=str(sku_id) if sku_id else None,
        seller_id=str(seller_id) if seller_id else None,
        listing_status=listing_status,
        inventory_authority=inventory_authority,
        fulfilment_mode=fulfilment_mode,
        include_deleted=include_deleted,
        limit=limit,
        offset=offset,
    )


@router.get("/listings/{listing_id}", responses=_READ_ITEM_RESPONSES)
async def get_commerce_listing(
    listing_id: UUID,
    include_deleted: bool = Query(default=False),
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.get_listing(str(listing_id), include_deleted=include_deleted)
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/listings/{listing_id}", responses=_MUTATE_RESPONSES)
async def update_commerce_listing(
    listing_id: UUID,
    body: CommerceListingUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.update_listing(
            str(listing_id), admin_id, body.model_dump(exclude_unset=True)
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.patch("/listings/{listing_id}/status", responses=_MUTATE_RESPONSES)
async def update_commerce_listing_status(
    listing_id: UUID,
    body: CommerceListingStatusUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.set_listing_status(
            str(listing_id),
            admin_id,
            listing_status=body.listing_status,
            expected_version=body.expected_version,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.delete("/listings/{listing_id}", responses=_MUTATE_RESPONSES)
async def delete_commerce_listing(
    listing_id: UUID,
    expected_version: int = Query(..., ge=1),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await svc.soft_delete_listing(str(listing_id), admin_id, expected_version)
    except CommerceError as exc:
        _raise_http(exc)


# --- Admin Brand & Product Approvals for Company Portal ---

@router.get("/seller-brands")
async def list_admin_seller_brands(
    status: Optional[CompanyBrandStatus] = Query(default=None),
    seller_id: Optional[UUID] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await company_svc.list_admin_seller_brands(
        status=status,
        seller_id=str(seller_id) if seller_id else None,
        q=q,
        limit=limit,
        offset=offset,
    )


@router.post("/seller-brands/{seller_brand_id}/approve", responses=_MUTATE_RESPONSES)
async def approve_admin_seller_brand(
    seller_brand_id: UUID,
    body: AdminBrandApproveRequest = AdminBrandApproveRequest(),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.approve_seller_brand(
            str(seller_brand_id), admin_id, note=body.note
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/seller-brands/{seller_brand_id}/reject", responses=_MUTATE_RESPONSES)
async def reject_admin_seller_brand(
    seller_brand_id: UUID,
    body: AdminBrandRejectRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.reject_seller_brand(
            str(seller_brand_id), admin_id, reason=body.reason
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/product-approvals")
async def list_admin_product_approvals(
    approval_status: Optional[ProductApprovalStatus] = Query(default=None),
    seller_id: Optional[UUID] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await company_svc.list_admin_product_approvals(
        approval_status=approval_status,
        seller_id=str(seller_id) if seller_id else None,
        q=q,
        limit=limit,
        offset=offset,
    )


@router.get("/product-approvals/{product_id}", responses=_READ_ITEM_RESPONSES)
async def get_admin_product_approval_detail(
    product_id: UUID,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.get_admin_product_approval_detail(str(product_id))
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/product-approvals/{product_id}/approve", responses=_MUTATE_RESPONSES)
async def approve_admin_company_product(
    product_id: UUID,
    body: AdminProductApproveRequest = AdminProductApproveRequest(),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.approve_company_product(
            str(product_id),
            admin_id,
            note=body.note,
            resolve_category_id=str(body.resolve_category_id) if body.resolve_category_id else None,
            create_suggested_category=body.create_suggested_category,
            new_category_parent_id=str(body.new_category_parent_id) if body.new_category_parent_id else None,
            new_category_slug=body.new_category_slug,
            confirm_reviewed=body.confirm_reviewed,
            delivery_policy_override=(
                body.delivery_policy_override.model_dump()
                if body.delivery_policy_override is not None
                else None
            ),
            clear_delivery_policy_override=body.clear_delivery_policy_override,
            coin_redemption=(
                body.coin_redemption.model_dump()
                if body.coin_redemption is not None
                else None
            ),
            purchase_reward=(
                body.purchase_reward.model_dump()
                if body.purchase_reward is not None
                else None
            ),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/product-approvals/{product_id}/request-changes", responses=_MUTATE_RESPONSES)
async def request_changes_admin_company_product(
    product_id: UUID,
    body: AdminProductFeedbackRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.request_changes_company_product(
            str(product_id), admin_id, note=body.note
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/product-approvals/{product_id}/reject", responses=_MUTATE_RESPONSES)
async def reject_admin_company_product(
    product_id: UUID,
    body: AdminProductFeedbackRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.reject_company_product(
            str(product_id), admin_id, reason=body.note
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/category-requests")
async def list_admin_category_requests(
    status: Optional[Literal["PENDING", "APPROVED", "MAPPED", "REJECTED"]] = Query(default=None),
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return await company_svc.list_admin_category_requests(
        status=status, q=q, limit=limit, offset=offset
    )


@router.post("/category-requests/{request_id}/approve", responses=_MUTATE_RESPONSES)
async def approve_admin_category_request(
    request_id: UUID,
    body: AdminCategoryRequestApprove = AdminCategoryRequestApprove(),
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.approve_or_map_category_request(
            str(request_id),
            admin_id,
            map_to_category_id=str(body.map_to_category_id) if body.map_to_category_id else None,
            slug=body.slug,
            note=body.note,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/category-requests/{request_id}/reject", responses=_MUTATE_RESPONSES)
async def reject_admin_category_request(
    request_id: UUID,
    body: AdminCategoryRequestReject,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await company_svc.reject_category_request(
            str(request_id), admin_id, reason=body.reason
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.get("/media-config")
async def get_admin_commerce_media_config(_admin_id: str = Depends(require_admin_role)):
    return await company_svc.get_company_commerce_config()


@router.get("/delivery-policy")
async def get_admin_global_delivery_policy(_admin_id: str = Depends(require_admin_role)):
    return await run_in_threadpool(dp_svc.get_global_delivery_and_fee_config)


@router.put("/delivery-policy", responses=_MUTATE_RESPONSES)
async def update_admin_global_delivery_policy(
    body: AdminGlobalDeliveryPolicyUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await run_in_threadpool(
            dp_svc.update_global_delivery_and_fee_config,
            admin_id,
            body.model_dump(),
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/sellers/{seller_id}/delivery-policy", responses=_MUTATE_RESPONSES)
async def update_admin_seller_delivery_policy(
    seller_id: UUID,
    body: AdminScopedDeliveryPolicyUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await run_in_threadpool(
            dp_svc.update_company_delivery_policy,
            str(seller_id),
            admin_id,
            inherit=body.inherit,
            policy=body.policy.model_dump() if body.policy is not None else None,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/delivery-policy", responses=_MUTATE_RESPONSES)
async def update_admin_product_delivery_policy(
    product_id: UUID,
    body: AdminScopedDeliveryPolicyUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await run_in_threadpool(
            dp_svc.update_product_delivery_policy,
            str(product_id),
            admin_id,
            inherit=body.inherit,
            policy=body.policy.model_dump() if body.policy is not None else None,
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/coin-redemption", responses=_MUTATE_RESPONSES)
async def update_admin_product_coin_redemption(
    product_id: UUID,
    body: AdminProductCoinRedemptionUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        actor = company_svc.cat_svc._canonical_admin_id(admin_id)
        return await run_in_threadpool(
            coin_svc.update_product_coin_redemption,
            str(product_id),
            actor,
            config=body.model_dump(exclude={"reason"}),
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/products/{product_id}/purchase-reward", responses=_MUTATE_RESPONSES)
async def update_admin_product_purchase_reward(
    product_id: UUID,
    body: AdminProductPurchaseRewardUpdate,
    admin_id: str = Depends(require_admin_role),
):
    try:
        actor = company_svc.cat_svc._canonical_admin_id(admin_id)
        return await run_in_threadpool(
            pr_svc.update_product_purchase_reward,
            str(product_id),
            actor,
            config=body.model_dump(exclude={"reason"}),
            reason=body.reason,
        )
    except CommerceError as exc:
        _raise_http(exc)


@router.put("/media-config")
async def update_admin_commerce_media_config(
    body: AdminCommerceMediaConfigUpdate,
    _admin_id: str = Depends(require_admin_role),
):
    return await company_svc.set_max_product_images(
        body.max_product_images,
        low_stock_threshold=body.low_stock_threshold,
    )


# --- Product Type Templates (PRD-017) ---

@router.get("/product-type-templates")
async def list_admin_product_type_templates(_admin_id: str = Depends(require_admin_role)):
    return {"items": tmpl_svc.list_product_type_templates()}


@router.post("/categories/{category_id}/templates/{template_key}/preview", responses=_READ_ITEM_RESPONSES)
async def preview_admin_category_template(
    category_id: UUID,
    template_key: str,
    _admin_id: str = Depends(require_admin_role),
):
    try:
        return await tmpl_svc.preview_template_for_category(str(category_id), template_key)
    except CommerceError as exc:
        _raise_http(exc)


@router.post("/categories/{category_id}/templates/{template_key}/apply", responses=_MUTATE_RESPONSES)
async def apply_admin_category_template(
    category_id: UUID,
    template_key: str,
    body: CommerceVersionRequest,
    admin_id: str = Depends(require_admin_role),
):
    try:
        return await tmpl_svc.apply_template_to_category(
            str(category_id), template_key, admin_id, expected_version=body.expected_version
        )
    except CommerceError as exc:
        _raise_http(exc)
