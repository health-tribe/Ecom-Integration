"""Discover Offers & Commerce Card Management Router (Public + Admin)."""
from __future__ import annotations

from datetime import datetime, timezone
import json
import uuid
from typing import Any, List, Optional
from uuid import UUID

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile, status
from pydantic import BaseModel, Field, model_validator

from core.database import get_connection
from integrations.storage import put_object_bytes
from repositories import commerce_catalog as cat_repo
from repositories.commerce_catalog import CommerceError
from routers.admin import require_admin_role
from routers.commerce_admin_catalog import _raise_http, _serve_commerce_media
from services import commerce_offers as offer_svc
from services.commerce_catalog import COMMERCE_MEDIA_BUCKET, _MEDIA_TYPE_MAP
from services.moderation_media import validate_media_signature

public_router = APIRouter()
admin_router = APIRouter()

_TABLE_READY = False


def _ensure_table() -> None:
    global _TABLE_READY
    if _TABLE_READY:
        return
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS discover_offers (
                    id TEXT PRIMARY KEY,
                    is_active BOOLEAN NOT NULL DEFAULT TRUE,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    title TEXT NOT NULL,
                    subtitle TEXT NOT NULL DEFAULT '',
                    brand TEXT NOT NULL DEFAULT 'HealthTribe',
                    product_image_url TEXT NOT NULL DEFAULT '',
                    gallery_images JSONB NOT NULL DEFAULT '[]'::jsonb,
                    currency_symbol TEXT NOT NULL DEFAULT '₹',
                    offer_price NUMERIC(12, 2) NOT NULL DEFAULT 0,
                    original_price NUMERIC(12, 2) NOT NULL DEFAULT 0,
                    discount_label TEXT NOT NULL DEFAULT '',
                    gold_coins INTEGER NOT NULL DEFAULT 200,
                    silver_coins INTEGER NOT NULL DEFAULT 0,
                    is_coin_redeemable BOOLEAN NOT NULL DEFAULT TRUE,
                    allowed_coin_type TEXT NOT NULL DEFAULT 'BOTH',
                    max_coin_discount_bps INTEGER NOT NULL DEFAULT 2000,
                    member_badge TEXT NOT NULL DEFAULT 'Fit+',
                    rating NUMERIC(3, 2) NOT NULL DEFAULT 4.5,
                    rating_count INTEGER NOT NULL DEFAULT 0,
                    default_qty INTEGER NOT NULL DEFAULT 1,
                    max_qty INTEGER NOT NULL DEFAULT 5,
                    qty_options JSONB NOT NULL DEFAULT '[]'::jsonb,
                    action_type TEXT NOT NULL DEFAULT 'detail_page',
                    action_url TEXT NOT NULL DEFAULT '',
                    cta_text TEXT NOT NULL DEFAULT 'Add to cart',
                    details JSONB NOT NULL DEFAULT '{}'::jsonb,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                );
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS silver_coins INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS is_coin_redeemable BOOLEAN NOT NULL DEFAULT TRUE;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS allowed_coin_type TEXT NOT NULL DEFAULT 'BOTH';
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS max_coin_discount_bps INTEGER NOT NULL DEFAULT 2000;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS linked_product_ids JSONB NOT NULL DEFAULT '[]'::jsonb;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS card_image_key TEXT NULL;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS starts_at TIMESTAMPTZ NULL;
                ALTER TABLE discover_offers ADD COLUMN IF NOT EXISTS ends_at TIMESTAMPTZ NULL;

                CREATE TABLE IF NOT EXISTS commerce_coupons (
                    id TEXT PRIMARY KEY,
                    code TEXT NOT NULL UNIQUE,
                    title TEXT NOT NULL,
                    subtitle TEXT NOT NULL DEFAULT '',
                    scope TEXT NOT NULL DEFAULT 'ALL',
                    offer_id TEXT REFERENCES discover_offers(id) ON DELETE SET NULL,
                    discount_type TEXT NOT NULL DEFAULT 'FLAT',
                    discount_value NUMERIC(12, 2) NOT NULL DEFAULT 0,
                    max_discount_rupees NUMERIC(12, 2),
                    min_order_rupees NUMERIC(12, 2) NOT NULL DEFAULT 0,
                    stackable_with_coins BOOLEAN NOT NULL DEFAULT TRUE,
                    max_uses INTEGER,
                    used_count INTEGER NOT NULL DEFAULT 0,
                    is_active BOOLEAN NOT NULL DEFAULT TRUE,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                );
                """
            )
            conn.commit()
        _TABLE_READY = True
    finally:
        conn.close()


class OfferSpecIn(BaseModel):
    label: str
    value: str


class OfferQtyOptionIn(BaseModel):
    qty: int = Field(ge=1, le=99)
    offer_price: float = Field(ge=0)
    original_price: float = Field(ge=0)
    discount_label: str = ""


class DiscoverOfferUpsert(BaseModel):
    is_active: bool = True
    sort_order: int = 0
    title: str = Field(min_length=1, max_length=160)
    subtitle: str = ""
    brand: str = "HealthTribe"
    product_image_url: str = ""
    gallery_images: List[str] = Field(default_factory=list)
    currency_symbol: str = "₹"
    offer_price: float = Field(ge=0, default=0)
    original_price: float = Field(ge=0, default=0)
    discount_label: str = ""
    gold_coins: int = Field(ge=0, default=200)
    silver_coins: int = Field(ge=0, default=0)
    is_coin_redeemable: bool = True
    allowed_coin_type: str = "BOTH"  # GOLD | SILVER | BOTH
    max_coin_discount_bps: int = Field(ge=0, le=10000, default=2000)
    member_badge: str = "Fit+"
    rating: float = Field(ge=0, le=5, default=4.5)
    rating_count: int = Field(ge=0, default=0)
    default_qty: int = Field(ge=1, le=20, default=1)
    max_qty: int = Field(ge=1, le=20, default=5)
    qty_options: List[OfferQtyOptionIn] = Field(default_factory=list)
    action_type: str = "detail_page"
    action_url: str = ""
    cta_text: str = "Add to cart"
    description: str = ""
    highlights: List[str] = Field(default_factory=list)
    specs: List[OfferSpecIn] = Field(default_factory=list)
    terms: str = ""
    related_challenges: List[str] = Field(default_factory=list)
    linked_product_ids: List[UUID] = Field(default_factory=list)
    card_image_key: Optional[str] = None
    starts_at: Optional[datetime] = None
    ends_at: Optional[datetime] = None

    @model_validator(mode="after")
    def validate_schedule(self) -> "DiscoverOfferUpsert":
        if self.starts_at is not None and self.ends_at is not None:
            s = self.starts_at if self.starts_at.tzinfo else self.starts_at.replace(tzinfo=timezone.utc)
            e = self.ends_at if self.ends_at.tzinfo else self.ends_at.replace(tzinfo=timezone.utc)
            if e <= s:
                raise ValueError("ends_at must be after starts_at")
        return self


class OfferReorderRequest(BaseModel):
    offer_ids: List[str] = Field(min_length=1, max_length=200)


class CommerceCouponUpsert(BaseModel):
    code: Optional[str] = Field(default=None, max_length=40)
    title: str = Field(min_length=1, max_length=120)
    subtitle: str = ""
    application_mode: str = "COUPON"  # COUPON | AUTOMATIC
    scope: str = "GLOBAL"  # GLOBAL | ALL | COMPANY | BRAND | PRODUCT
    offer_id: Optional[str] = None
    eligible_seller_ids: List[UUID] = Field(default_factory=list)
    eligible_brand_ids: List[UUID] = Field(default_factory=list)
    eligible_product_ids: List[UUID] = Field(default_factory=list)
    discount_type: str = "FLAT"  # FLAT | PERCENT
    discount_value: float = Field(gt=0)
    max_discount_rupees: Optional[float] = Field(default=None, gt=0)
    min_order_rupees: float = Field(default=0, ge=0)
    valid_from: Optional[datetime] = None
    valid_until: Optional[datetime] = None
    max_uses: Optional[int] = Field(default=None, ge=1)
    per_user_limit: Optional[int] = Field(default=None, ge=1)
    stackable_with_coins: bool = True
    stackable_with_offers: bool = False
    funding_source: str = "HEALTH_TRIBE"  # BRAND | HEALTH_TRIBE | SHARED
    brand_contribution_pct: Optional[float] = Field(default=None, ge=0, le=100)
    health_tribe_contribution_pct: Optional[float] = Field(default=None, ge=0, le=100)
    is_active: bool = True


def _row_to_dict(row: tuple[Any, ...]) -> dict[str, Any]:
    (
        offer_id,
        is_active,
        sort_order,
        title,
        subtitle,
        brand,
        product_image_url,
        gallery_images,
        currency_symbol,
        offer_price,
        original_price,
        discount_label,
        gold_coins,
        silver_coins,
        is_coin_redeemable,
        allowed_coin_type,
        max_coin_discount_bps,
        member_badge,
        rating,
        rating_count,
        default_qty,
        max_qty,
        qty_options,
        action_type,
        action_url,
        cta_text,
        details,
        linked_product_ids,
        card_image_key,
        starts_at,
        ends_at,
        created_at,
        updated_at,
    ) = row

    details_map = details if isinstance(details, dict) else {}
    gallery = gallery_images if isinstance(gallery_images, list) else []
    linked_ids = [str(x) for x in linked_product_ids] if isinstance(linked_product_ids, list) else []
    img_url = product_image_url or (f"/api/offers/media/{card_image_key}" if card_image_key else "")
    return {
        "id": offer_id,
        "is_active": bool(is_active),
        "sort_order": int(sort_order),
        "title": title,
        "subtitle": subtitle or "",
        "brand": brand or "HealthTribe",
        "product_image_url": img_url,
        "card_image_key": card_image_key,
        "gallery_images": gallery,
        "currency_symbol": currency_symbol or "₹",
        "offer_price": float(offer_price or 0),
        "original_price": float(original_price or 0),
        "discount_label": discount_label or "",
        "gold_coins": int(gold_coins or 0),
        "silver_coins": int(silver_coins or 0),
        "is_coin_redeemable": bool(is_coin_redeemable),
        "allowed_coin_type": (allowed_coin_type or "BOTH").upper(),
        "max_coin_discount_bps": int(max_coin_discount_bps or 0),
        "member_badge": member_badge or "Fit+",
        "rating": float(rating or 0),
        "rating_count": int(rating_count or 0),
        "default_qty": int(default_qty or 1),
        "max_qty": int(max_qty or 5),
        "qty_options": qty_options if isinstance(qty_options, list) else [],
        "action_type": action_type or "detail_page",
        "action_url": action_url or "",
        "cta_text": cta_text or "Add to cart",
        "details": details_map,
        "description": details_map.get("description", ""),
        "highlights": details_map.get("highlights", []),
        "specs": details_map.get("specs", []),
        "terms": details_map.get("terms", ""),
        "related_challenges": details_map.get("related_challenges", []),
        "linked_product_ids": linked_ids,
        "starts_at": starts_at.isoformat() if starts_at else None,
        "ends_at": ends_at.isoformat() if ends_at else None,
        "created_at": created_at.isoformat() if created_at else None,
        "updated_at": updated_at.isoformat() if updated_at else None,
    }


_SELECT_COLS = """
    id, is_active, sort_order, title, subtitle, brand,
    product_image_url, gallery_images, currency_symbol,
    offer_price, original_price, discount_label,
    gold_coins, silver_coins, is_coin_redeemable, allowed_coin_type,
    max_coin_discount_bps, member_badge, rating, rating_count,
    default_qty, max_qty, qty_options,
    action_type, action_url, cta_text, details,
    linked_product_ids, card_image_key, starts_at, ends_at,
    created_at, updated_at
"""


def _dedupe_product_ids(raw_ids: list[UUID]) -> list[str]:
    seen: set[str] = set()
    out: list[str] = []
    for item in raw_ids:
        s = str(item)
        if s not in seen:
            seen.add(s)
            out.append(s)
    return out


def _validate_linked_products(product_ids: list[str]) -> dict[str, dict[str, Any]]:
    """Enforce that every linked product is LIVE, approved, and has purchasable available stock."""
    if not product_ids:
        return {}
    res = cat_repo.list_public_catalog_products(
        product_ids=product_ids,
        in_stock_only=True,
        limit=len(product_ids),
    )
    by_id = {str(p["id"]): p for p in res.get("items", [])}
    ineligible = [pid for pid in product_ids if pid not in by_id]
    if ineligible:
        raise HTTPException(
            status_code=422,
            detail=(
                "Only LIVE, approved, purchasable (in-stock) products can be linked to an offer card. "
                f"Ineligible product ID(s): {', '.join(ineligible)}"
            ),
        )
    return by_id


def _enrich_offers_with_catalog(offers: list[dict[str, Any]]) -> list[dict[str, Any]]:
    now_utc = datetime.now(timezone.utc)
    all_pids: list[str] = []
    seen_pids: set[str] = set()
    for off in offers:
        for pid in off.get("linked_product_ids") or []:
            if pid not in seen_pids:
                seen_pids.add(pid)
                all_pids.append(pid)

    eligible_by_id: dict[str, dict[str, Any]] = {}
    if all_pids:
        res = cat_repo.list_public_catalog_products(
            product_ids=all_pids,
            in_stock_only=True,
            limit=max(len(all_pids), 1),
        )
        eligible_by_id = {str(p["id"]): p for p in res.get("items", [])}

    enriched: list[dict[str, Any]] = []
    for off in offers:
        item = dict(off)
        linked_ids = item.get("linked_product_ids") or []
        eligible_products: list[dict[str, Any]] = []
        for pid in linked_ids:
            prod = eligible_by_id.get(pid)
            if prod:
                eligible_products.append(
                    {
                        "id": prod["id"],
                        "slug": prod["slug"],
                        "name": prod["name"],
                        "subtitle": prod.get("subtitle"),
                        "brand_name": prod.get("brand_name"),
                        "category_name": prod.get("category_name"),
                        "min_selling_price_paise": prod.get("min_selling_price_paise"),
                        "min_mrp_paise": prod.get("min_mrp_paise"),
                        "total_available_stock": prod.get("total_available_stock", 0),
                        "primary_media_url": prod.get("primary_media_url"),
                        "is_coin_redeemable": bool(prod.get("is_coin_redeemable")),
                        "allowed_coin_type": prod.get("allowed_coin_type") or "BOTH",
                        "max_coin_discount_bps": int(prod.get("max_coin_discount_bps") or 0),
                    }
                )

        starts_dt = datetime.fromisoformat(item["starts_at"]) if item.get("starts_at") else None
        ends_dt = datetime.fromisoformat(item["ends_at"]) if item.get("ends_at") else None
        if starts_dt and starts_dt.tzinfo is None:
            starts_dt = starts_dt.replace(tzinfo=timezone.utc)
        if ends_dt and ends_dt.tzinfo is None:
            ends_dt = ends_dt.replace(tzinfo=timezone.utc)

        if not item["is_active"]:
            sched_status = "INACTIVE"
        elif starts_dt and starts_dt > now_utc:
            sched_status = "SCHEDULED"
        elif ends_dt and ends_dt <= now_utc:
            sched_status = "EXPIRED"
        elif linked_ids and not eligible_products:
            sched_status = "UNAVAILABLE"
        else:
            sched_status = "LIVE"

        item["eligible_products"] = eligible_products
        item["schedule_status"] = sched_status
        item["is_publicly_visible"] = sched_status == "LIVE"
        if len(eligible_products) == 1:
            item["target_type"] = "product"
            item["target_product_id"] = eligible_products[0]["id"]
        elif len(eligible_products) > 1:
            item["target_type"] = "collection"
            item["target_product_id"] = eligible_products[0]["id"]
        else:
            item["target_type"] = "offer"
            item["target_product_id"] = None

        if eligible_products:
            first_prod = eligible_products[0]
            if not item["product_image_url"] and first_prod.get("primary_media_url"):
                item["product_image_url"] = first_prod["primary_media_url"]
            if item["offer_price"] <= 0 and first_prod.get("min_selling_price_paise"):
                item["offer_price"] = round(int(first_prod["min_selling_price_paise"]) / 100.0, 2)
            if item["original_price"] <= 0 and first_prod.get("min_mrp_paise"):
                item["original_price"] = round(int(first_prod["min_mrp_paise"]) / 100.0, 2)
            if not item["discount_label"] and item["original_price"] > item["offer_price"] > 0:
                pct = round(((item["original_price"] - item["offer_price"]) / item["original_price"]) * 100)
                if pct > 0:
                    item["discount_label"] = f"{pct}% OFF"
            if first_prod.get("brand_name") and item["brand"] == "HealthTribe":
                item["brand"] = first_prod["brand_name"]
            item["is_coin_redeemable"] = bool(first_prod.get("is_coin_redeemable"))
            item["allowed_coin_type"] = first_prod.get("allowed_coin_type") or "BOTH"
            item["max_coin_discount_bps"] = int(first_prod.get("max_coin_discount_bps") or 0)

        enriched.append(item)
    return enriched


@public_router.get("/active")
def get_active_offers():
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                SELECT {_SELECT_COLS}
                FROM discover_offers
                WHERE is_active = TRUE
                  AND (starts_at IS NULL OR starts_at <= NOW())
                  AND (ends_at IS NULL OR ends_at > NOW())
                ORDER BY sort_order ASC, created_at DESC
                """
            )
            raw_offers = [_row_to_dict(r) for r in cur.fetchall()]
        offers = [o for o in _enrich_offers_with_catalog(raw_offers) if o["is_publicly_visible"]]
        return {
            "offers": offers,
            "data": offers[0] if offers else None,
        }
    finally:
        conn.close()


@public_router.get("/media/{object_path:path}")
def get_offer_card_media(object_path: str):
    clean = (object_path or "").strip().lstrip("/")
    if not clean or not clean.startswith("offer-cards/") or ".." in clean.split("/") or "\\" in clean:
        raise HTTPException(status_code=400, detail="Invalid offer media path")
    return _serve_commerce_media(clean)


@public_router.get("/coupons")
def get_active_coupons(product_id: Optional[str] = None, offer_id: Optional[str] = None):
    _ensure_table()
    try:
        coupons = offer_svc.list_public_active_offers(product_id=product_id)
        if offer_id and not product_id:
            coupons = [
                c for c in coupons
                if c.get("scope") == "GLOBAL" or c.get("offer_id") == offer_id
            ]
        return {"coupons": coupons}
    except CommerceError as exc:
        _raise_http(exc)


@public_router.get("/{offer_id}")
def get_offer_detail(offer_id: str):
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"SELECT {_SELECT_COLS} FROM discover_offers WHERE id = %s",
                (offer_id,),
            )
            row = cur.fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Offer not found")
            item = _enrich_offers_with_catalog([_row_to_dict(row)])[0]
            if not item["is_publicly_visible"]:
                raise HTTPException(status_code=404, detail="Offer is not currently available")
        return {"offer": item, "data": item}
    finally:
        conn.close()


@admin_router.get("/eligible-products")
def admin_list_eligible_offer_products(
    q: Optional[str] = Query(default=None, max_length=120),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _admin_id: str = Depends(require_admin_role),
):
    return cat_repo.list_public_catalog_products(
        q=q,
        in_stock_only=True,
        limit=limit,
        offset=offset,
    )


@admin_router.post("/upload-image", status_code=status.HTTP_201_CREATED)
async def admin_upload_offer_image(
    file: UploadFile = File(...),
    _admin_id: str = Depends(require_admin_role),
):
    contents = await file.read()
    ctype = (file.content_type or "").split(";", 1)[0].strip().lower()
    spec = _MEDIA_TYPE_MAP.get(ctype)
    if spec is None or spec[0] != "IMAGE":
        raise HTTPException(status_code=400, detail=f"Unsupported image type: {ctype}. Use JPEG, PNG, or WebP.")
    _, ext, max_bytes = spec
    if not contents or len(contents) > max_bytes:
        raise HTTPException(
            status_code=400,
            detail=f"Image size must be between 1 byte and {max_bytes // (1024 * 1024)}MB",
        )
    sig_ok, sig_err = validate_media_signature(contents, ctype)
    if not sig_ok:
        raise HTTPException(status_code=400, detail=sig_err or "Invalid image file signature")

    object_key = f"offer-cards/{uuid.uuid4().hex}.{ext}"
    put_object_bytes(COMMERCE_MEDIA_BUCKET, object_key, contents, ctype, private=True)
    return {
        "card_image_key": object_key,
        "product_image_url": f"/api/offers/media/{object_key}",
    }


@admin_router.put("/reorder")
def admin_reorder_offers(
    body: OfferReorderRequest,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            for idx, oid in enumerate(body.offer_ids):
                cur.execute(
                    "UPDATE discover_offers SET sort_order = %s, updated_at = NOW() WHERE id = %s",
                    (idx, oid),
                )
            cur.execute(
                f"SELECT {_SELECT_COLS} FROM discover_offers ORDER BY sort_order ASC, created_at DESC"
            )
            offers = _enrich_offers_with_catalog([_row_to_dict(r) for r in cur.fetchall()])
            conn.commit()
        return {"offers": offers}
    finally:
        conn.close()


@admin_router.get("")
def admin_list_offers(_admin_id: str = Depends(require_admin_role)):
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                SELECT {_SELECT_COLS}
                FROM discover_offers
                ORDER BY sort_order ASC, created_at DESC
                """
            )
            offers = _enrich_offers_with_catalog([_row_to_dict(r) for r in cur.fetchall()])
        return {"offers": offers}
    finally:
        conn.close()


@admin_router.post("", status_code=status.HTTP_201_CREATED)
def admin_create_offer(
    body: DiscoverOfferUpsert,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    linked_ids = _dedupe_product_ids(body.linked_product_ids)
    _validate_linked_products(linked_ids)

    offer_id = f"offer-{uuid.uuid4().hex[:12]}"
    details = {
        "description": body.description.strip(),
        "highlights": [h.strip() for h in body.highlights if h.strip()],
        "specs": [s.model_dump() for s in body.specs if s.label.strip() and s.value.strip()],
        "terms": body.terms.strip(),
        "related_challenges": [c.strip() for c in body.related_challenges if c.strip()],
    }
    gallery = [u.strip() for u in body.gallery_images if u.strip()]
    qty_opts = [q.model_dump() for q in body.qty_options]
    card_img_key = (body.card_image_key or "").strip() or None
    img_url = body.product_image_url.strip() or (f"/api/offers/media/{card_img_key}" if card_img_key else "")

    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                INSERT INTO discover_offers (
                    id, is_active, sort_order, title, subtitle, brand,
                    product_image_url, gallery_images, currency_symbol,
                    offer_price, original_price, discount_label,
                    gold_coins, silver_coins, is_coin_redeemable, allowed_coin_type,
                    max_coin_discount_bps, member_badge, rating, rating_count,
                    default_qty, max_qty, qty_options,
                    action_type, action_url, cta_text, details,
                    linked_product_ids, card_image_key, starts_at, ends_at
                ) VALUES (
                    %s, %s, %s, %s, %s, %s,
                    %s, %s::jsonb, %s,
                    %s, %s, %s,
                    %s, %s, %s, %s, %s, %s, %s, %s,
                    %s, %s, %s::jsonb,
                    %s, %s, %s, %s::jsonb,
                    %s::jsonb, %s, %s, %s
                )
                RETURNING {_SELECT_COLS}
                """,
                (
                    offer_id,
                    body.is_active,
                    body.sort_order,
                    body.title.strip(),
                    body.subtitle.strip(),
                    body.brand.strip() or "HealthTribe",
                    img_url,
                    json.dumps(gallery),
                    body.currency_symbol.strip() or "₹",
                    body.offer_price,
                    body.original_price,
                    body.discount_label.strip(),
                    body.gold_coins,
                    body.silver_coins,
                    body.is_coin_redeemable,
                    body.allowed_coin_type.strip().upper() or "BOTH",
                    body.max_coin_discount_bps,
                    body.member_badge.strip() or "Fit+",
                    body.rating,
                    body.rating_count,
                    body.default_qty,
                    body.max_qty,
                    json.dumps(qty_opts),
                    body.action_type,
                    body.action_url.strip(),
                    body.cta_text.strip() or "Add to cart",
                    json.dumps(details),
                    json.dumps(linked_ids),
                    card_img_key,
                    body.starts_at,
                    body.ends_at,
                ),
            )
            created = _enrich_offers_with_catalog([_row_to_dict(cur.fetchone())])[0]
            conn.commit()
        return {"offer": created}
    finally:
        conn.close()


@admin_router.put("/{offer_id}")
def admin_update_offer(
    offer_id: str,
    body: DiscoverOfferUpsert,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    linked_ids = _dedupe_product_ids(body.linked_product_ids)
    _validate_linked_products(linked_ids)

    details = {
        "description": body.description.strip(),
        "highlights": [h.strip() for h in body.highlights if h.strip()],
        "specs": [s.model_dump() for s in body.specs if s.label.strip() and s.value.strip()],
        "terms": body.terms.strip(),
        "related_challenges": [c.strip() for c in body.related_challenges if c.strip()],
    }
    gallery = [u.strip() for u in body.gallery_images if u.strip()]
    qty_opts = [q.model_dump() for q in body.qty_options]
    card_img_key = (body.card_image_key or "").strip() or None
    img_url = body.product_image_url.strip() or (f"/api/offers/media/{card_img_key}" if card_img_key else "")

    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                UPDATE discover_offers SET
                    is_active = %s,
                    sort_order = %s,
                    title = %s,
                    subtitle = %s,
                    brand = %s,
                    product_image_url = %s,
                    gallery_images = %s::jsonb,
                    currency_symbol = %s,
                    offer_price = %s,
                    original_price = %s,
                    discount_label = %s,
                    gold_coins = %s,
                    silver_coins = %s,
                    is_coin_redeemable = %s,
                    allowed_coin_type = %s,
                    max_coin_discount_bps = %s,
                    member_badge = %s,
                    rating = %s,
                    rating_count = %s,
                    default_qty = %s,
                    max_qty = %s,
                    qty_options = %s::jsonb,
                    action_type = %s,
                    action_url = %s,
                    cta_text = %s,
                    details = %s::jsonb,
                    linked_product_ids = %s::jsonb,
                    card_image_key = %s,
                    starts_at = %s,
                    ends_at = %s,
                    updated_at = NOW()
                WHERE id = %s
                RETURNING {_SELECT_COLS}
                """,
                (
                    body.is_active,
                    body.sort_order,
                    body.title.strip(),
                    body.subtitle.strip(),
                    body.brand.strip() or "HealthTribe",
                    img_url,
                    json.dumps(gallery),
                    body.currency_symbol.strip() or "₹",
                    body.offer_price,
                    body.original_price,
                    body.discount_label.strip(),
                    body.gold_coins,
                    body.silver_coins,
                    body.is_coin_redeemable,
                    body.allowed_coin_type.strip().upper() or "BOTH",
                    body.max_coin_discount_bps,
                    body.member_badge.strip() or "Fit+",
                    body.rating,
                    body.rating_count,
                    body.default_qty,
                    body.max_qty,
                    json.dumps(qty_opts),
                    body.action_type,
                    body.action_url.strip(),
                    body.cta_text.strip() or "Add to cart",
                    json.dumps(details),
                    json.dumps(linked_ids),
                    card_img_key,
                    body.starts_at,
                    body.ends_at,
                    offer_id,
                ),
            )
            row = cur.fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Offer not found")
            updated = _enrich_offers_with_catalog([_row_to_dict(row)])[0]
            conn.commit()
        return {"offer": updated}
    finally:
        conn.close()


@admin_router.patch("/{offer_id}/toggle")
def admin_toggle_offer(
    offer_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                UPDATE discover_offers
                SET is_active = NOT is_active, updated_at = NOW()
                WHERE id = %s
                RETURNING {_SELECT_COLS}
                """,
                (offer_id,),
            )
            row = cur.fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Offer not found")
            updated = _enrich_offers_with_catalog([_row_to_dict(row)])[0]
            conn.commit()
        return {"offer": updated}
    finally:
        conn.close()


@admin_router.delete("/{offer_id}")
def admin_delete_offer(
    offer_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    conn = get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM discover_offers WHERE id = %s RETURNING id", (offer_id,))
            row = cur.fetchone()
            if not row:
                raise HTTPException(status_code=404, detail="Offer not found")
            conn.commit()
        return {"deleted": True, "id": offer_id}
    finally:
        conn.close()


# --- Admin Coupons & Automatic Discounts (Global, Company, Brand, Product) ---

@admin_router.get("/coupons")
def admin_list_coupons(_admin_id: str = Depends(require_admin_role)):
    _ensure_table()
    try:
        return {"coupons": offer_svc.list_admin_offers()}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.post("/coupons", status_code=status.HTTP_201_CREATED)
def admin_create_coupon(
    body: CommerceCouponUpsert,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        created = offer_svc.create_admin_offer(body.model_dump(), admin_id=_admin_id)
        return {"coupon": created}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.put("/coupons/{coupon_id}")
def admin_update_coupon(
    coupon_id: str,
    body: CommerceCouponUpsert,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        updated = offer_svc.update_admin_offer(coupon_id, body.model_dump(), admin_id=_admin_id)
        return {"coupon": updated}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.patch("/coupons/{coupon_id}/toggle")
def admin_toggle_coupon(
    coupon_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        updated = offer_svc.set_admin_offer_active(coupon_id, is_active=None, admin_id=_admin_id)
        return {"coupon": updated}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.patch("/coupons/{coupon_id}/activate")
def admin_activate_coupon(
    coupon_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        updated = offer_svc.set_admin_offer_active(coupon_id, is_active=True, admin_id=_admin_id)
        return {"coupon": updated}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.patch("/coupons/{coupon_id}/deactivate")
def admin_deactivate_coupon(
    coupon_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        updated = offer_svc.set_admin_offer_active(coupon_id, is_active=False, admin_id=_admin_id)
        return {"coupon": updated}
    except CommerceError as exc:
        _raise_http(exc)


@admin_router.delete("/coupons/{coupon_id}")
def admin_delete_coupon(
    coupon_id: str,
    _admin_id: str = Depends(require_admin_role),
):
    _ensure_table()
    try:
        return offer_svc.delete_admin_offer(coupon_id)
    except CommerceError as exc:
        _raise_http(exc)
