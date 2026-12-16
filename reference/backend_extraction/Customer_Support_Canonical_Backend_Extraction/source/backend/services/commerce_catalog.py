"""Service layer for Universal Commerce Engine — Phase 1A (Categories & Brands)."""
from __future__ import annotations

from typing import Any, Optional
import logging
import uuid as uuid_mod

from starlette.concurrency import run_in_threadpool

from canonical_identity import CanonicalIdentityLookupError, resolve_many_to_canonical_strict
from integrations.storage import delete_object, put_object_bytes
from repositories import commerce_catalog as repo
from services.moderation_media import validate_media_signature

logger = logging.getLogger("healthtribe.commerce")

COMMERCE_MEDIA_BUCKET = "commerce-media"
_MAX_IMAGE_BYTES = 10 * 1024 * 1024
_MAX_VIDEO_BYTES = 50 * 1024 * 1024
_MEDIA_TYPE_MAP = {
    "image/jpeg": ("IMAGE", "jpg", _MAX_IMAGE_BYTES),
    "image/png": ("IMAGE", "png", _MAX_IMAGE_BYTES),
    "image/webp": ("IMAGE", "webp", _MAX_IMAGE_BYTES),
    "video/mp4": ("VIDEO", "mp4", _MAX_VIDEO_BYTES),
    "video/webm": ("VIDEO", "webm", _MAX_VIDEO_BYTES),
    "video/quicktime": ("VIDEO", "mov", _MAX_VIDEO_BYTES),
}


def _canonical_admin_id(admin_id: str) -> str:
    try:
        return resolve_many_to_canonical_strict([admin_id])[admin_id]
    except CanonicalIdentityLookupError as exc:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Administrator canonical identity unavailable",
            status_code=503,
        ) from exc


async def list_categories(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_categories, **kwargs)


async def list_category_tree(*, is_active: Optional[bool] = None) -> list[dict[str, Any]]:
    return await run_in_threadpool(repo.list_category_tree, is_active=is_active)


async def get_category(category_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_category, category_id, include_deleted=include_deleted)


async def create_category(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_category, actor, payload)


async def update_category(category_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_category, category_id, actor, payload)


async def set_category_status(
    category_id: str, admin_id: str, *, is_active: bool, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_category_status, category_id, actor, is_active=is_active, expected_version=expected_version
    )


async def soft_delete_category(category_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_category, category_id, actor, expected_version)


async def list_brands(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_brands, **kwargs)


async def get_brand(brand_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_brand, brand_id, include_deleted=include_deleted)


async def create_brand(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_brand, actor, payload)


async def update_brand(brand_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_brand, brand_id, actor, payload)


async def set_brand_status(
    brand_id: str, admin_id: str, *, is_active: bool, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_brand_status, brand_id, actor, is_active=is_active, expected_version=expected_version
    )


async def soft_delete_brand(brand_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_brand, brand_id, actor, expected_version)


async def list_audit_logs(
    *, entity_type: Optional[str] = None, entity_id: Optional[str] = None, limit: int = 50, offset: int = 0
) -> list[dict[str, Any]]:
    return await run_in_threadpool(
        repo.list_audit_logs, entity_type=entity_type, entity_id=entity_id, limit=limit, offset=offset
    )


async def list_attributes(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_attributes, **kwargs)


async def get_attribute(attribute_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_attribute, attribute_id, include_deleted=include_deleted)


async def create_attribute(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_attribute, actor, payload)


async def update_attribute(attribute_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_attribute, attribute_id, actor, payload)


async def set_attribute_status(
    attribute_id: str, admin_id: str, *, is_active: bool, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_attribute_status, attribute_id, actor, is_active=is_active, expected_version=expected_version
    )


async def soft_delete_attribute(attribute_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_attribute, attribute_id, actor, expected_version)


async def get_category_attributes(category_id: str, *, include_inherited: bool = True) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.get_category_attributes, category_id, include_inherited=include_inherited
    )


async def set_category_attributes(
    category_id: str, admin_id: str, *, expected_version: int, attributes: list[dict[str, Any]]
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_category_attributes,
        category_id,
        actor,
        expected_version=expected_version,
        attributes=attributes,
    )


async def validate_category_attribute_values(
    category_id: str, *, attributes: dict[str, Any], variant_attributes: dict[str, Any]
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.validate_category_attribute_values,
        category_id,
        attributes=attributes,
        variant_attributes=variant_attributes,
    )


async def list_products(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_products, **kwargs)


async def get_product(product_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_product, product_id, include_deleted=include_deleted)


async def create_product(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_product, actor, payload)


async def update_product(product_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_product, product_id, actor, payload)


async def set_product_status(
    product_id: str, admin_id: str, *, status: str, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_product_status, product_id, actor, status=status, expected_version=expected_version
    )


async def soft_delete_product(product_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_product, product_id, actor, expected_version)


async def list_skus(product_id: str, **kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_skus, product_id, **kwargs)


async def get_sku(sku_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_sku, sku_id, include_deleted=include_deleted)


async def create_sku(product_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_sku, product_id, actor, payload)


async def update_sku(sku_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_sku, sku_id, actor, payload)


async def set_sku_status(
    sku_id: str, admin_id: str, *, status: str, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_sku_status, sku_id, actor, status=status, expected_version=expected_version
    )


async def soft_delete_sku(sku_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_sku, sku_id, actor, expected_version)


def _admin_media_url(storage_key: str) -> str:
    return f"/api/admin/commerce/media/file/{storage_key}"


def _with_admin_media_url(row: dict[str, Any]) -> dict[str, Any]:
    return {**row, "url": _admin_media_url(row["storage_key"])}


async def list_product_media(product_id: str, *, sku_id: Optional[str] = None) -> list[dict[str, Any]]:
    rows = await run_in_threadpool(repo.list_product_media, product_id, sku_id=sku_id)
    return [_with_admin_media_url(r) for r in rows]


async def upload_product_media(
    product_id: str,
    admin_id: str,
    *,
    contents: bytes,
    content_type: str,
    sku_id: Optional[str] = None,
    alt_text: Optional[str] = None,
    display_order: int = 0,
    is_primary: bool = False,
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    ctype = (content_type or "").split(";", 1)[0].strip().lower()
    spec = _MEDIA_TYPE_MAP.get(ctype)
    if spec is None:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"Unsupported media content type: {ctype}",
            status_code=400,
        )
    media_type, ext, max_bytes = spec
    if not contents or len(contents) > max_bytes:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"File size must be between 1 byte and {max_bytes // (1024 * 1024)}MB",
            status_code=400,
        )
    if is_primary and media_type != "IMAGE":
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Only IMAGE media can be marked as primary",
        )
    sig_ok, sig_err = validate_media_signature(contents, ctype)
    if not sig_ok:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            sig_err or "Invalid media file signature",
            status_code=400,
        )

    await run_in_threadpool(repo.assert_product_and_optional_sku_owned, product_id, sku_id)

    object_key = f"products/{product_id}/{uuid_mod.uuid4().hex}.{ext}"
    try:
        await run_in_threadpool(
            put_object_bytes,
            COMMERCE_MEDIA_BUCKET,
            object_key,
            contents,
            ctype,
            private=True,
        )
    except Exception as exc:
        logger.error("Commerce media upload failed for %s: %s", object_key, exc)
        raise repo.CommerceError(
            "COMMERCE_MEDIA_UPLOAD_FAILED",
            "Failed to upload media to storage",
            status_code=500,
        ) from exc

    try:
        row = await run_in_threadpool(
            repo.create_product_media,
            product_id,
            actor,
            sku_id=sku_id,
            media_type=media_type,
            content_type=ctype,
            file_size_bytes=len(contents),
            storage_key=object_key,
            alt_text=alt_text,
            display_order=display_order,
            is_primary=is_primary,
        )
        return _with_admin_media_url(row)
    except Exception:
        try:
            await run_in_threadpool(delete_object, COMMERCE_MEDIA_BUCKET, object_key, private=True)
        except Exception as cleanup_exc:
            logger.warning("Failed to clean up orphaned commerce media %s: %s", object_key, cleanup_exc)
        raise


async def update_product_media(
    product_id: str, media_id: str, admin_id: str, payload: dict[str, Any]
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    row = await run_in_threadpool(repo.update_product_media, product_id, media_id, actor, payload)
    return _with_admin_media_url(row)


async def reorder_product_media(
    product_id: str, admin_id: str, media_ids: list[str]
) -> list[dict[str, Any]]:
    actor = _canonical_admin_id(admin_id)
    rows = await run_in_threadpool(repo.reorder_product_media, product_id, actor, media_ids)
    return [_with_admin_media_url(r) for r in rows]


async def replace_product_media(
    product_id: str,
    media_id: str,
    admin_id: str,
    *,
    contents: bytes,
    content_type: str,
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    ctype = (content_type or "").split(";", 1)[0].strip().lower()
    spec = _MEDIA_TYPE_MAP.get(ctype)
    if spec is None or spec[0] != "IMAGE":
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"Unsupported image content type: {ctype}",
            status_code=400,
        )
    _, ext, max_bytes = spec
    if not contents or len(contents) > max_bytes:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"File size must be between 1 byte and {max_bytes // (1024 * 1024)}MB",
            status_code=400,
        )
    sig_ok, sig_err = validate_media_signature(contents, ctype)
    if not sig_ok:
        raise repo.CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            sig_err or "Invalid media file signature",
            status_code=400,
        )

    object_key = f"products/{product_id}/{uuid_mod.uuid4().hex}.{ext}"
    try:
        await run_in_threadpool(
            put_object_bytes,
            COMMERCE_MEDIA_BUCKET,
            object_key,
            contents,
            ctype,
            private=True,
        )
    except Exception as exc:
        logger.error("Commerce media replace upload failed for %s: %s", object_key, exc)
        raise repo.CommerceError(
            "COMMERCE_MEDIA_UPLOAD_FAILED",
            "Failed to upload replacement media",
            status_code=500,
        ) from exc

    try:
        res = await run_in_threadpool(
            repo.replace_product_media,
            product_id,
            media_id,
            actor,
            content_type=ctype,
            file_size_bytes=len(contents),
            storage_key=object_key,
        )
    except Exception:
        try:
            await run_in_threadpool(delete_object, COMMERCE_MEDIA_BUCKET, object_key, private=True)
        except Exception:
            pass
        raise

    old_key = res["old_storage_key"]
    if old_key and old_key != object_key:
        try:
            await run_in_threadpool(delete_object, COMMERCE_MEDIA_BUCKET, old_key, private=True)
        except Exception as exc:
            logger.warning("Post-replace cleanup failed for %s: %s", old_key, exc)
    return _with_admin_media_url(res["media"])


async def delete_product_media(product_id: str, media_id: str, admin_id: str) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    deleted = await run_in_threadpool(repo.delete_product_media, product_id, media_id, actor)
    try:
        await run_in_threadpool(delete_object, COMMERCE_MEDIA_BUCKET, deleted["storage_key"], private=True)
    except Exception as exc:
        logger.warning("Post-commit commerce media cleanup failed for %s: %s", deleted["storage_key"], exc)
    return {"status": "deleted", "id": media_id, "storage_key": deleted["storage_key"]}


async def is_public_product_media_accessible(storage_key: str) -> bool:
    return await run_in_threadpool(repo.is_public_product_media_accessible, storage_key)


async def list_public_catalog_products(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_public_catalog_products, **kwargs)


async def get_public_catalog_product_detail(product_id_or_slug: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_public_catalog_product_detail, product_id_or_slug)


async def list_eligible_listings(
    *,
    product_id: Optional[str] = None,
    sku_id: Optional[str] = None,
    listing_id: Optional[str] = None,
) -> list[dict[str, Any]]:
    return await run_in_threadpool(
        repo.list_eligible_listings,
        product_id=product_id,
        sku_id=sku_id,
        listing_id=listing_id,
    )


async def is_listing_effectively_eligible(listing_id: str) -> bool:
    return await run_in_threadpool(repo.is_listing_effectively_eligible, listing_id)


async def list_sellers(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_sellers, **kwargs)


async def get_seller(seller_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_seller, seller_id, include_deleted=include_deleted)


async def create_seller(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_seller, actor, payload)


async def update_seller(seller_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_seller, seller_id, actor, payload)


async def set_seller_status(
    seller_id: str, admin_id: str, *, status: str, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_seller_status, seller_id, actor, status=status, expected_version=expected_version
    )


async def soft_delete_seller(seller_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_seller, seller_id, actor, expected_version)


async def list_listings(**kwargs: Any) -> dict[str, Any]:
    return await run_in_threadpool(repo.list_listings, **kwargs)


async def get_listing(listing_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_listing, listing_id, include_deleted=include_deleted)


async def create_listing(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.create_listing, actor, payload)


async def update_listing(listing_id: str, admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.update_listing, listing_id, actor, payload)


async def set_listing_status(
    listing_id: str, admin_id: str, *, listing_status: str, expected_version: int
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.set_listing_status,
        listing_id,
        actor,
        listing_status=listing_status,
        expected_version=expected_version,
    )


async def soft_delete_listing(listing_id: str, admin_id: str, expected_version: int) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(repo.soft_delete_listing, listing_id, actor, expected_version)
