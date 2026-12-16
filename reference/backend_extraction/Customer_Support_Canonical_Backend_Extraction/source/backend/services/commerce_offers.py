"""Shared Coupons & Automatic Discounts Engine (PRD-045)."""
from __future__ import annotations

from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation, ROUND_DOWN, ROUND_HALF_UP
import json
import re
from typing import Any, Optional
import uuid

from psycopg2.extras import RealDictCursor

from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
)
from repositories.profiles import _get_connection

_CODE_RE = re.compile(r"^[A-Z0-9_-]{2,40}$")
_VALID_MODES = ("COUPON", "AUTOMATIC")
_VALID_SCOPES = ("GLOBAL", "COMPANY", "BRAND", "PRODUCT")
_VALID_DISCOUNT_TYPES = ("FLAT", "PERCENT")
_VALID_FUNDING_SOURCES = ("BRAND", "HEALTH_TRIBE", "SHARED")

_OFFER_SELECT_COLS = """
    id,
    code,
    title,
    subtitle,
    application_mode,
    scope,
    offer_id,
    eligible_seller_ids,
    eligible_brand_ids,
    eligible_product_ids,
    discount_type,
    discount_value,
    max_discount_rupees,
    min_order_rupees,
    valid_from,
    valid_until,
    max_uses,
    per_user_limit,
    used_count,
    stackable_with_coins,
    stackable_with_offers,
    funding_source,
    brand_contribution_pct,
    health_tribe_contribution_pct,
    is_active,
    created_by,
    updated_by,
    created_at,
    updated_at
"""


def _now_utc() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def _to_decimal(raw: Any, field_name: str) -> Decimal:
    try:
        d = Decimal(str(raw))
    except (InvalidOperation, TypeError, ValueError) as exc:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", f"{field_name} must be a valid number"
        ) from exc
    if not d.is_finite():
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", f"{field_name} must be finite"
        )
    return d


def _rupees_to_paise(val: Any) -> int:
    if val is None:
        return 0
    d = Decimal(str(val))
    return int((d * Decimal("100")).to_integral_value(rounding=ROUND_HALF_UP))


def _format_rupees_from_paise(paise: int) -> str:
    if paise % 100 == 0:
        return f"₹{paise // 100}"
    return f"₹{paise / 100:.2f}".rstrip("0").rstrip(".")


def _normalize_uuid_list(raw: Any, field_name: str) -> list[str]:
    if raw is None:
        return []
    if not isinstance(raw, list):
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", f"{field_name} must be a list of UUIDs"
        )
    seen: set[str] = set()
    out: list[str] = []
    for item in raw:
        s = str(item or "").strip()
        if not s:
            continue
        try:
            normalized = str(uuid.UUID(s))
        except ValueError as exc:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID", f"Invalid UUID in {field_name}: {s}"
            ) from exc
        if normalized not in seen:
            seen.add(normalized)
            out.append(normalized)
    return out


def _distribute_exact(total: int, weights: list[int]) -> list[int]:
    if total <= 0 or not weights:
        return [0] * len(weights)
    weight_sum = sum(w for w in weights if w > 0)
    if weight_sum <= 0:
        return [0] * len(weights)
    shares = [(total * w) // weight_sum if w > 0 else 0 for w in weights]
    rem = total - sum(shares)
    if rem > 0:
        ranked = sorted(
            (i for i, w in enumerate(weights) if w > 0),
            key=lambda i: (-((total * weights[i]) % weight_sum), -weights[i], i),
        )
        for idx in ranked[:rem]:
            shares[idx] += 1
    return shares


def _compute_funding_split_paise(
    discount_paise: int,
    brand_pct: Decimal | float | int,
) -> tuple[int, int]:
    if discount_paise <= 0:
        return 0, 0
    bp = Decimal(str(brand_pct))
    brand_share = int(
        (Decimal(discount_paise) * bp / Decimal("100")).to_integral_value(
            rounding=ROUND_HALF_UP
        )
    )
    brand_share = max(0, min(discount_paise, brand_share))
    return brand_share, discount_paise - brand_share


def _runtime_status(
    row: dict[str, Any],
    now: Optional[datetime] = None,
    *,
    held_count: int = 0,
) -> str:
    ref = now or _now_utc()
    if not bool(row.get("is_active")):
        return "INACTIVE"
    vf = _as_utc(row.get("valid_from"))
    vu = _as_utc(row.get("valid_until"))
    if vf is not None and ref < vf:
        return "SCHEDULED"
    if vu is not None and ref > vu:
        return "EXPIRED"
    max_uses = row.get("max_uses")
    used_count = int(row.get("used_count") or 0) + max(0, int(held_count))
    if max_uses is not None and used_count >= int(max_uses):
        return "EXHAUSTED"
    return "ACTIVE"


def _build_offer_summary_label(row: dict[str, Any]) -> str:
    dtype = str(row.get("discount_type") or "FLAT").upper()
    dval = Decimal(str(row.get("discount_value") or 0))
    if dtype == "PERCENT":
        pct_str = str(dval.normalize())
        if "." in pct_str:
            pct_str = pct_str.rstrip("0").rstrip(".")
        head = f"{pct_str}% off"
        max_r = row.get("max_discount_rupees")
        if max_r is not None and Decimal(str(max_r)) > 0:
            head += f" up to {_format_rupees_from_paise(_rupees_to_paise(max_r))}"
    else:
        head = f"Flat {_format_rupees_from_paise(_rupees_to_paise(dval))} off"
    min_r = row.get("min_order_rupees")
    if min_r is not None and Decimal(str(min_r)) > 0:
        head += f" (min {_format_rupees_from_paise(_rupees_to_paise(min_r))})"
    return head


def format_offer_row(
    row: dict[str, Any],
    *,
    now: Optional[datetime] = None,
    target_names: Optional[dict[str, dict[str, str]]] = None,
) -> dict[str, Any]:
    out = _serialize(dict(row))
    raw_scope = str(out.get("scope") or "GLOBAL").upper()
    scope = "GLOBAL" if raw_scope == "ALL" else raw_scope
    mode = str(out.get("application_mode") or "COUPON").upper()
    dtype = str(out.get("discount_type") or "FLAT").upper()
    dval = Decimal(str(row["discount_value"])) if row.get("discount_value") is not None else Decimal("0")
    max_r = row.get("max_discount_rupees")
    min_r = row["min_order_rupees"] if row.get("min_order_rupees") is not None else 0
    brand_pct = (
        float(row["brand_contribution_pct"])
        if row.get("brand_contribution_pct") is not None
        else 0.0
    )
    ht_pct = (
        float(row["health_tribe_contribution_pct"])
        if row.get("health_tribe_contribution_pct") is not None
        else 100.0
    )

    seller_ids = [str(x) for x in (row.get("eligible_seller_ids") or [])]
    brand_ids = [str(x) for x in (row.get("eligible_brand_ids") or [])]
    product_ids = [str(x) for x in (row.get("eligible_product_ids") or [])]

    names_map = target_names or {}
    seller_map = names_map.get("sellers", {})
    brand_map = names_map.get("brands", {})
    product_map = names_map.get("products", {})

    return {
        "id": out["id"],
        "code": out["code"],
        "title": out["title"],
        "subtitle": out.get("subtitle") or "",
        "application_mode": mode,
        "scope": scope,
        "offer_id": out.get("offer_id"),
        "eligible_seller_ids": seller_ids,
        "eligible_brand_ids": brand_ids,
        "eligible_product_ids": product_ids,
        "eligible_seller_names": [seller_map[sid] for sid in seller_ids if sid in seller_map],
        "eligible_brand_names": [brand_map[bid] for bid in brand_ids if bid in brand_map],
        "eligible_product_names": [product_map[pid] for pid in product_ids if pid in product_map],
        "discount_type": dtype,
        "discount_value": float(dval),
        "discount_value_paise": _rupees_to_paise(dval) if dtype == "FLAT" else None,
        "max_discount_rupees": float(max_r) if max_r is not None else None,
        "max_discount_paise": _rupees_to_paise(max_r) if max_r is not None else None,
        "min_order_rupees": float(min_r),
        "min_purchase_paise": _rupees_to_paise(min_r),
        "valid_from": out.get("valid_from"),
        "valid_until": out.get("valid_until"),
        "max_uses": int(row["max_uses"]) if row.get("max_uses") is not None else None,
        "per_user_limit": int(row["per_user_limit"]) if row.get("per_user_limit") is not None else None,
        "used_count": int(row.get("used_count") or 0),
        "stackable_with_coins": bool(row.get("stackable_with_coins", True)),
        "stackable_with_offers": bool(row.get("stackable_with_offers", False)),
        "funding_source": str(row.get("funding_source") or "HEALTH_TRIBE").upper(),
        "brand_contribution_pct": brand_pct,
        "health_tribe_contribution_pct": ht_pct,
        "is_active": bool(row.get("is_active", True)),
        "runtime_status": _runtime_status(row, now=now),
        "summary_label": _build_offer_summary_label(row),
        "created_at": out.get("created_at"),
        "updated_at": out.get("updated_at"),
    }


def _fetch_target_names_in_cur(cur, rows: list[dict[str, Any]]) -> dict[str, dict[str, str]]:
    seller_ids: set[str] = set()
    brand_ids: set[str] = set()
    product_ids: set[str] = set()
    for r in rows:
        seller_ids.update(str(x) for x in (r.get("eligible_seller_ids") or []))
        brand_ids.update(str(x) for x in (r.get("eligible_brand_ids") or []))
        product_ids.update(str(x) for x in (r.get("eligible_product_ids") or []))

    out: dict[str, dict[str, str]] = {"sellers": {}, "brands": {}, "products": {}}
    if seller_ids:
        cur.execute(
            "SELECT id::text AS id, display_name FROM public.commerce_sellers WHERE id = ANY(%s::uuid[])",
            (list(seller_ids),),
        )
        out["sellers"] = {r["id"]: r["display_name"] for r in cur.fetchall()}
    if brand_ids:
        cur.execute(
            "SELECT id::text AS id, name FROM public.commerce_brands WHERE id = ANY(%s::uuid[])",
            (list(brand_ids),),
        )
        out["brands"] = {r["id"]: r["name"] for r in cur.fetchall()}
    if product_ids:
        cur.execute(
            "SELECT id::text AS id, name FROM public.commerce_products WHERE id = ANY(%s::uuid[])",
            (list(product_ids),),
        )
        out["products"] = {r["id"]: r["name"] for r in cur.fetchall()}
    return out


def _validate_target_ids_exist_in_cur(
    cur,
    *,
    scope: str,
    seller_ids: list[str],
    brand_ids: list[str],
    product_ids: list[str],
) -> None:
    if scope == "COMPANY" and seller_ids:
        cur.execute(
            "SELECT id::text AS id FROM public.commerce_sellers WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL",
            (seller_ids,),
        )
        found = {r["id"] for r in cur.fetchall()}
        missing = [s for s in seller_ids if s not in found]
        if missing:
            raise CommerceNotFound(
                "COMMERCE_SELLER_NOT_FOUND",
                f"Company not found: {', '.join(missing)}",
            )
    elif scope == "BRAND" and brand_ids:
        cur.execute(
            "SELECT id::text AS id FROM public.commerce_brands WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL",
            (brand_ids,),
        )
        found = {r["id"] for r in cur.fetchall()}
        missing = [b for b in brand_ids if b not in found]
        if missing:
            raise CommerceNotFound(
                "COMMERCE_BRAND_NOT_FOUND",
                f"Brand not found: {', '.join(missing)}",
            )
    elif scope == "PRODUCT" and product_ids:
        cur.execute(
            "SELECT id::text AS id FROM public.commerce_products WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL",
            (product_ids,),
        )
        found = {r["id"] for r in cur.fetchall()}
        missing = [p for p in product_ids if p not in found]
        if missing:
            raise CommerceNotFound(
                "COMMERCE_PRODUCT_NOT_FOUND",
                f"Product not found: {', '.join(missing)}",
            )


def normalize_offer_payload_in_cur(cur, raw: dict[str, Any]) -> dict[str, Any]:
    """Validate and normalize admin coupon/automatic discount payload."""
    mode = str(raw.get("application_mode") or "COUPON").strip().upper()
    if mode not in _VALID_MODES:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "application_mode must be COUPON or AUTOMATIC"
        )

    raw_code = str(raw.get("code") or "").strip().upper()
    if mode == "COUPON":
        if not raw_code or not _CODE_RE.match(raw_code):
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "code must be 2-40 uppercase alphanumeric, '_' or '-' characters",
            )
        code = raw_code
    else:
        if raw_code:
            if not _CODE_RE.match(raw_code):
                raise CommerceValidationError(
                    "COMMERCE_COUPON_INVALID",
                    "code must be 2-40 uppercase alphanumeric, '_' or '-' characters",
                )
            code = raw_code
        else:
            code = f"AUTO-{uuid.uuid4().hex[:8].upper()}"

    title = str(raw.get("title") or "").strip()
    if not title or len(title) > 120:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "title is required (max 120 characters)"
        )
    subtitle = str(raw.get("subtitle") or "").strip()

    raw_scope = str(raw.get("scope") or "GLOBAL").strip().upper()
    scope = "GLOBAL" if raw_scope == "ALL" else raw_scope
    if scope not in _VALID_SCOPES:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID",
            "scope must be GLOBAL, COMPANY, BRAND, or PRODUCT",
        )

    seller_ids = _normalize_uuid_list(raw.get("eligible_seller_ids"), "eligible_seller_ids")
    brand_ids = _normalize_uuid_list(raw.get("eligible_brand_ids"), "eligible_brand_ids")
    product_ids = _normalize_uuid_list(raw.get("eligible_product_ids"), "eligible_product_ids")
    legacy_offer_id = (str(raw.get("offer_id") or "").strip()) or None

    if scope == "GLOBAL":
        seller_ids, brand_ids, product_ids, legacy_offer_id = [], [], [], None
    elif scope == "COMPANY":
        if not seller_ids:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "Select at least one company when scope is COMPANY",
            )
        brand_ids, product_ids, legacy_offer_id = [], [], None
    elif scope == "BRAND":
        if not brand_ids:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "Select at least one brand when scope is BRAND",
            )
        seller_ids, product_ids, legacy_offer_id = [], [], None
    elif scope == "PRODUCT":
        if not product_ids and not legacy_offer_id:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "Select at least one product when scope is PRODUCT",
            )
        seller_ids, brand_ids = [], []

    _validate_target_ids_exist_in_cur(
        cur,
        scope=scope,
        seller_ids=seller_ids,
        brand_ids=brand_ids,
        product_ids=product_ids,
    )

    dtype = str(raw.get("discount_type") or "FLAT").strip().upper()
    if dtype not in _VALID_DISCOUNT_TYPES:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "discount_type must be FLAT or PERCENT"
        )

    dval = _to_decimal(raw.get("discount_value"), "discount_value").quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )
    if dval <= 0:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "discount_value must be greater than 0"
        )
    if dtype == "PERCENT" and dval > Decimal("100"):
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "Percentage discount cannot exceed 100%"
        )

    max_disc_raw = raw.get("max_discount_rupees")
    max_disc: Optional[Decimal] = None
    if max_disc_raw is not None and str(max_disc_raw).strip() != "":
        max_disc = _to_decimal(max_disc_raw, "max_discount_rupees").quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
        if max_disc <= 0:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID", "max_discount_rupees must be > 0 when set"
            )
    if dtype == "FLAT":
        max_disc = None

    min_order_raw = raw.get("min_order_rupees")
    min_order = (
        Decimal("0.00")
        if min_order_raw is None or str(min_order_raw).strip() == ""
        else _to_decimal(min_order_raw, "min_order_rupees").quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
    )
    if min_order < 0:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "min_order_rupees cannot be negative"
        )

    valid_from = _as_utc(raw.get("valid_from"))
    valid_until = _as_utc(raw.get("valid_until"))
    if valid_from is not None and valid_until is not None and valid_until <= valid_from:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID", "valid_until must be after valid_from"
        )

    max_uses = raw.get("max_uses")
    if max_uses is not None:
        max_uses = int(max_uses)
        if max_uses < 1:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID", "max_uses must be >= 1"
            )

    per_user_limit = raw.get("per_user_limit")
    if per_user_limit is not None:
        per_user_limit = int(per_user_limit)
        if per_user_limit < 1:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID", "per_user_limit must be >= 1"
            )

    funding_source = str(raw.get("funding_source") or "HEALTH_TRIBE").strip().upper()
    if funding_source not in _VALID_FUNDING_SOURCES:
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID",
            "funding_source must be BRAND, HEALTH_TRIBE, or SHARED",
        )
    if funding_source == "BRAND":
        brand_pct = Decimal("100.00")
        ht_pct = Decimal("0.00")
    elif funding_source == "HEALTH_TRIBE":
        brand_pct = Decimal("0.00")
        ht_pct = Decimal("100.00")
    else:
        raw_bp = raw.get("brand_contribution_pct")
        if raw_bp is None:
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "brand_contribution_pct is required when funding_source is SHARED",
            )
        brand_pct = _to_decimal(raw_bp, "brand_contribution_pct").quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
        raw_ht = raw.get("health_tribe_contribution_pct")
        ht_pct = (
            (Decimal("100.00") - brand_pct)
            if raw_ht is None
            else _to_decimal(raw_ht, "health_tribe_contribution_pct").quantize(
                Decimal("0.01"), rounding=ROUND_HALF_UP
            )
        )
        if brand_pct <= 0 or ht_pct <= 0 or (brand_pct + ht_pct) != Decimal("100.00"):
            raise CommerceValidationError(
                "COMMERCE_COUPON_INVALID",
                "For SHARED funding, Brand and Health Tribe contributions must both be > 0 and sum to 100%",
            )

    return {
        "code": code,
        "title": title,
        "subtitle": subtitle,
        "application_mode": mode,
        "scope": scope,
        "offer_id": legacy_offer_id,
        "eligible_seller_ids": seller_ids,
        "eligible_brand_ids": brand_ids,
        "eligible_product_ids": product_ids,
        "discount_type": dtype,
        "discount_value": dval,
        "max_discount_rupees": max_disc,
        "min_order_rupees": min_order,
        "valid_from": valid_from,
        "valid_until": valid_until,
        "max_uses": max_uses,
        "per_user_limit": per_user_limit,
        "stackable_with_coins": bool(raw.get("stackable_with_coins", True)),
        "stackable_with_offers": bool(raw.get("stackable_with_offers", False)),
        "funding_source": funding_source,
        "brand_contribution_pct": brand_pct,
        "health_tribe_contribution_pct": ht_pct,
        "is_active": bool(raw.get("is_active", True)),
    }


def list_admin_offers() -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT {_OFFER_SELECT_COLS} FROM public.commerce_coupons ORDER BY created_at DESC"
            )
            rows = [dict(r) for r in cur.fetchall()]
            names = _fetch_target_names_in_cur(cur, rows)
            return [format_offer_row(r, target_names=names) for r in rows]
    finally:
        conn.close()


def create_admin_offer(payload: dict[str, Any], *, admin_id: Optional[str] = None) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                norm = normalize_offer_payload_in_cur(cur, payload)
                cur.execute(
                    "SELECT 1 FROM public.commerce_coupons WHERE upper(btrim(code)) = upper(btrim(%s))",
                    (norm["code"],),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_DUPLICATE_COUPON",
                        f"Offer code '{norm['code']}' already exists",
                    )
                offer_id = f"cpn-{uuid.uuid4().hex[:12]}"
                cur.execute(
                    f"""
                    INSERT INTO public.commerce_coupons (
                        id, code, title, subtitle, application_mode, scope, offer_id,
                        eligible_seller_ids, eligible_brand_ids, eligible_product_ids,
                        discount_type, discount_value, max_discount_rupees, min_order_rupees,
                        valid_from, valid_until, max_uses, per_user_limit,
                        stackable_with_coins, stackable_with_offers,
                        funding_source, brand_contribution_pct, health_tribe_contribution_pct,
                        is_active, created_by, updated_by
                    ) VALUES (
                        %s, %s, %s, %s, %s, %s, %s,
                        %s::jsonb, %s::jsonb, %s::jsonb,
                        %s, %s, %s, %s,
                        %s, %s, %s, %s,
                        %s, %s,
                        %s, %s, %s,
                        %s, %s::uuid, %s::uuid
                    )
                    RETURNING {_OFFER_SELECT_COLS}
                    """,
                    (
                        offer_id,
                        norm["code"],
                        norm["title"],
                        norm["subtitle"],
                        norm["application_mode"],
                        norm["scope"],
                        norm["offer_id"],
                        json.dumps(norm["eligible_seller_ids"]),
                        json.dumps(norm["eligible_brand_ids"]),
                        json.dumps(norm["eligible_product_ids"]),
                        norm["discount_type"],
                        norm["discount_value"],
                        norm["max_discount_rupees"],
                        norm["min_order_rupees"],
                        norm["valid_from"],
                        norm["valid_until"],
                        norm["max_uses"],
                        norm["per_user_limit"],
                        norm["stackable_with_coins"],
                        norm["stackable_with_offers"],
                        norm["funding_source"],
                        norm["brand_contribution_pct"],
                        norm["health_tribe_contribution_pct"],
                        norm["is_active"],
                        admin_id,
                        admin_id,
                    ),
                )
                row = dict(cur.fetchone())
                names = _fetch_target_names_in_cur(cur, [row])
                return format_offer_row(row, target_names=names)
    finally:
        conn.close()


def update_admin_offer(
    coupon_id: str,
    payload: dict[str, Any],
    *,
    admin_id: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    f"SELECT {_OFFER_SELECT_COLS} FROM public.commerce_coupons WHERE id = %s FOR UPDATE",
                    (coupon_id,),
                )
                existing = cur.fetchone()
                if not existing:
                    raise CommerceNotFound("COMMERCE_COUPON_NOT_FOUND", "Coupon or offer not found")
                merged = dict(payload)
                if not str(merged.get("code") or "").strip():
                    merged["code"] = existing["code"]
                norm = normalize_offer_payload_in_cur(cur, merged)
                cur.execute(
                    "SELECT 1 FROM public.commerce_coupons WHERE upper(btrim(code)) = upper(btrim(%s)) AND id <> %s",
                    (norm["code"], coupon_id),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_DUPLICATE_COUPON",
                        f"Offer code '{norm['code']}' already exists",
                    )
                cur.execute(
                    f"""
                    UPDATE public.commerce_coupons SET
                        code = %s,
                        title = %s,
                        subtitle = %s,
                        application_mode = %s,
                        scope = %s,
                        offer_id = %s,
                        eligible_seller_ids = %s::jsonb,
                        eligible_brand_ids = %s::jsonb,
                        eligible_product_ids = %s::jsonb,
                        discount_type = %s,
                        discount_value = %s,
                        max_discount_rupees = %s,
                        min_order_rupees = %s,
                        valid_from = %s,
                        valid_until = %s,
                        max_uses = %s,
                        per_user_limit = %s,
                        stackable_with_coins = %s,
                        stackable_with_offers = %s,
                        funding_source = %s,
                        brand_contribution_pct = %s,
                        health_tribe_contribution_pct = %s,
                        is_active = %s,
                        updated_by = %s::uuid,
                        updated_at = NOW()
                    WHERE id = %s
                    RETURNING {_OFFER_SELECT_COLS}
                    """,
                    (
                        norm["code"],
                        norm["title"],
                        norm["subtitle"],
                        norm["application_mode"],
                        norm["scope"],
                        norm["offer_id"],
                        json.dumps(norm["eligible_seller_ids"]),
                        json.dumps(norm["eligible_brand_ids"]),
                        json.dumps(norm["eligible_product_ids"]),
                        norm["discount_type"],
                        norm["discount_value"],
                        norm["max_discount_rupees"],
                        norm["min_order_rupees"],
                        norm["valid_from"],
                        norm["valid_until"],
                        norm["max_uses"],
                        norm["per_user_limit"],
                        norm["stackable_with_coins"],
                        norm["stackable_with_offers"],
                        norm["funding_source"],
                        norm["brand_contribution_pct"],
                        norm["health_tribe_contribution_pct"],
                        norm["is_active"],
                        admin_id,
                        coupon_id,
                    ),
                )
                row = dict(cur.fetchone())
                names = _fetch_target_names_in_cur(cur, [row])
                return format_offer_row(row, target_names=names)
    finally:
        conn.close()


def set_admin_offer_active(
    coupon_id: str,
    *,
    is_active: Optional[bool] = None,
    admin_id: Optional[str] = None,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if is_active is None:
                    cur.execute(
                        f"""
                        UPDATE public.commerce_coupons
                           SET is_active = NOT is_active,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s
                        RETURNING {_OFFER_SELECT_COLS}
                        """,
                        (admin_id, coupon_id),
                    )
                else:
                    cur.execute(
                        f"""
                        UPDATE public.commerce_coupons
                           SET is_active = %s,
                               updated_by = %s::uuid,
                               updated_at = NOW()
                         WHERE id = %s
                        RETURNING {_OFFER_SELECT_COLS}
                        """,
                        (bool(is_active), admin_id, coupon_id),
                    )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("COMMERCE_COUPON_NOT_FOUND", "Coupon or offer not found")
                d = dict(row)
                names = _fetch_target_names_in_cur(cur, [d])
                return format_offer_row(d, target_names=names)
    finally:
        conn.close()


def delete_admin_offer(coupon_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_coupon_redemptions WHERE coupon_id = %s LIMIT 1",
                    (coupon_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_COUPON_IN_USE",
                        "Cannot delete an offer with recorded redemptions; deactivate it instead.",
                    )
                cur.execute(
                    "DELETE FROM public.commerce_coupons WHERE id = %s RETURNING id",
                    (coupon_id,),
                )
                row = cur.fetchone()
                if not row:
                    raise CommerceNotFound("COMMERCE_COUPON_NOT_FOUND", "Coupon or offer not found")
                return {"deleted": True, "id": coupon_id}
    finally:
        conn.close()


def _offer_matches_item(offer: dict[str, Any], item: dict[str, Any]) -> bool:
    scope = str(offer.get("scope") or "GLOBAL").upper()
    if scope in ("GLOBAL", "ALL"):
        return True
    if scope == "COMPANY":
        sid = str(item.get("seller_id") or "")
        return bool(sid and sid in {str(x) for x in (offer.get("eligible_seller_ids") or [])})
    if scope == "BRAND":
        bid = str(item.get("brand_id") or "")
        return bool(bid and bid in {str(x) for x in (offer.get("eligible_brand_ids") or [])})
    if scope == "PRODUCT":
        pid = str(item.get("product_id") or "")
        return bool(pid and pid in {str(x) for x in (offer.get("eligible_product_ids") or [])})
    return False


def list_applicable_offers_for_product_in_cur(
    cur,
    *,
    product_id: str,
    brand_id: Optional[str],
    seller_ids: list[str],
    now: Optional[datetime] = None,
) -> list[dict[str, Any]]:
    """Return active, currently valid offers applicable to a product detail view."""
    ref = now or _now_utc()
    cur.execute(
        f"""
        SELECT {_OFFER_SELECT_COLS}
          FROM public.commerce_coupons
         WHERE is_active = TRUE
           AND (valid_from IS NULL OR valid_from <= %s)
           AND (valid_until IS NULL OR valid_until >= %s)
           AND (max_uses IS NULL OR used_count < max_uses)
         ORDER BY
           CASE application_mode WHEN 'AUTOMATIC' THEN 0 ELSE 1 END,
           created_at DESC
        """,
        (ref, ref),
    )
    rows = [dict(r) for r in cur.fetchall()]
    seller_set = {str(s) for s in seller_ids if s}
    out: list[dict[str, Any]] = []
    for row in rows:
        raw_scope = str(row.get("scope") or "GLOBAL").upper()
        scope = "GLOBAL" if raw_scope == "ALL" else raw_scope
        matches = False
        if scope == "GLOBAL":
            matches = True
        elif scope == "COMPANY":
            matches = bool(seller_set & {str(x) for x in (row.get("eligible_seller_ids") or [])})
        elif scope == "BRAND":
            matches = bool(brand_id and str(brand_id) in {str(x) for x in (row.get("eligible_brand_ids") or [])})
        elif scope == "PRODUCT":
            matches = str(product_id) in {str(x) for x in (row.get("eligible_product_ids") or [])}
        if not matches:
            continue
        fmt = format_offer_row(row, now=ref)
        out.append(
            {
                "id": fmt["id"],
                "code": fmt["code"],
                "title": fmt["title"],
                "subtitle": fmt["subtitle"],
                "application_mode": fmt["application_mode"],
                "scope": fmt["scope"],
                "discount_type": fmt["discount_type"],
                "discount_value": fmt["discount_value"],
                "discount_value_paise": fmt["discount_value_paise"],
                "max_discount_paise": fmt["max_discount_paise"],
                "min_purchase_paise": fmt["min_purchase_paise"],
                "stackable_with_coins": fmt["stackable_with_coins"],
                "stackable_with_offers": fmt["stackable_with_offers"],
                "funding_source": fmt["funding_source"],
                "valid_until": fmt["valid_until"],
                "summary_label": fmt["summary_label"],
            }
        )
    return out


def list_public_active_offers(product_id: Optional[str] = None) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            if product_id:
                cur.execute(
                    """
                    SELECT p.id::text AS product_id,
                           p.brand_id::text AS brand_id,
                           COALESCE(array_agg(DISTINCT l.seller_id::text) FILTER (WHERE l.id IS NOT NULL), ARRAY[]::text[]) AS seller_ids
                      FROM public.commerce_products p
                      LEFT JOIN public.commerce_skus s ON s.product_id = p.id AND s.deleted_at IS NULL
                      LEFT JOIN public.commerce_seller_listings l ON l.sku_id = s.id AND l.deleted_at IS NULL
                     WHERE p.id = %s::uuid AND p.deleted_at IS NULL
                     GROUP BY p.id, p.brand_id
                    """,
                    (product_id,),
                )
                prod = cur.fetchone()
                if not prod:
                    return []
                return list_applicable_offers_for_product_in_cur(
                    cur,
                    product_id=str(prod["product_id"]),
                    brand_id=prod["brand_id"],
                    seller_ids=list(prod["seller_ids"] or []),
                )
            ref = _now_utc()
            cur.execute(
                f"""
                SELECT {_OFFER_SELECT_COLS}
                  FROM public.commerce_coupons
                 WHERE is_active = TRUE
                   AND (valid_from IS NULL OR valid_from <= %s)
                   AND (valid_until IS NULL OR valid_until >= %s)
                   AND (max_uses IS NULL OR used_count < max_uses)
                 ORDER BY created_at DESC
                """,
                (ref, ref),
            )
            return [format_offer_row(dict(r), now=ref) for r in cur.fetchall()]
    finally:
        conn.close()


def _check_offer_eligibility_against_lines(
    offer: dict[str, Any],
    *,
    cart_rows: list[dict[str, Any]],
    rem_line_paise: list[int],
    user_used_count: int,
    now: datetime,
    held_count: int = 0,
) -> tuple[bool, Optional[str], list[int], int]:
    """Return (is_eligible, reason, matching_indices, computed_discount_paise)."""
    status = _runtime_status(offer, now=now, held_count=held_count)
    if status == "INACTIVE":
        return False, "Offer is inactive", [], 0
    if status == "SCHEDULED":
        return False, "Offer has not started yet", [], 0
    if status == "EXPIRED":
        return False, "Offer has expired", [], 0
    if status == "EXHAUSTED":
        return False, "Offer usage limit reached", [], 0

    per_user = offer.get("per_user_limit")
    if per_user is not None and user_used_count >= int(per_user):
        return False, "Per-user usage limit reached", [], 0

    matching_indices: list[int] = []
    eligible_base_paise = 0
    remaining_eligible_paise = 0
    for idx, row in enumerate(cart_rows):
        qty = int(row.get("quantity") or 0)
        avail = max(0, int(row.get("available_stock") or 0))
        purchasable = bool(row.get("is_eligible")) and qty > 0 and avail >= qty
        if not purchasable:
            continue
        if _offer_matches_item(offer, row):
            matching_indices.append(idx)
            eligible_base_paise += int(row.get("selling_price_paise") or 0) * qty
            remaining_eligible_paise += max(0, rem_line_paise[idx])

    if not matching_indices:
        return False, "Not applicable to items in your cart", [], 0

    min_purchase_paise = _rupees_to_paise(offer.get("min_order_rupees") or 0)
    if eligible_base_paise < min_purchase_paise:
        shortfall = min_purchase_paise - eligible_base_paise
        return (
            False,
            f"Add {_format_rupees_from_paise(shortfall)} more on eligible items",
            matching_indices,
            0,
        )

    if remaining_eligible_paise <= 0:
        return False, "No eligible item amount remaining", matching_indices, 0

    dtype = str(offer.get("discount_type") or "FLAT").upper()
    dval = Decimal(str(offer.get("discount_value") or 0))
    if dtype == "FLAT":
        raw_disc = _rupees_to_paise(dval)
    else:
        raw_disc = int(
            (Decimal(remaining_eligible_paise) * dval / Decimal("100")).to_integral_value(
                rounding=ROUND_DOWN
            )
        )
        max_r = offer.get("max_discount_rupees")
        if max_r is not None:
            raw_disc = min(raw_disc, _rupees_to_paise(max_r))

    discount_paise = max(0, min(raw_disc, remaining_eligible_paise))
    if discount_paise <= 0:
        return False, "Discount amount is ₹0 for current cart", matching_indices, 0

    return True, None, matching_indices, discount_paise


def _apply_offer_to_remaining_lines(
    offer: dict[str, Any],
    *,
    discount_paise: int,
    matching_indices: list[int],
    rem_line_paise: list[int],
    line_cash_discounts: list[int],
    now: datetime,
) -> dict[str, Any]:
    weights = [rem_line_paise[i] for i in matching_indices]
    shares = _distribute_exact(discount_paise, weights)
    for idx, share in zip(matching_indices, shares):
        rem_line_paise[idx] = max(0, rem_line_paise[idx] - share)
        line_cash_discounts[idx] += share

    brand_share, ht_share = _compute_funding_split_paise(
        discount_paise, offer.get("brand_contribution_pct") or 0
    )
    fmt = format_offer_row(offer, now=now)
    return {
        "id": fmt["id"],
        "code": fmt["code"],
        "title": fmt["title"],
        "subtitle": fmt["subtitle"],
        "application_mode": fmt["application_mode"],
        "scope": fmt["scope"],
        "discount_type": fmt["discount_type"],
        "discount_value": fmt["discount_value"],
        "discount_paise": discount_paise,
        "stackable_with_coins": fmt["stackable_with_coins"],
        "stackable_with_offers": fmt["stackable_with_offers"],
        "funding_source": fmt["funding_source"],
        "brand_contribution_pct": fmt["brand_contribution_pct"],
        "health_tribe_contribution_pct": fmt["health_tribe_contribution_pct"],
        "brand_share_paise": brand_share,
        "health_tribe_share_paise": ht_share,
        "summary_label": fmt["summary_label"],
    }


def evaluate_cart_offers_in_cur(
    cur,
    *,
    user_id: str,
    cart_rows: list[dict[str, Any]],
    clear_invalid_coupon: bool = True,
    now: Optional[datetime] = None,
) -> dict[str, Any]:
    """Server-authoritative revalidation and calculation of coupon + automatic discounts before Gold Coins.

    Never mutates coupon usage counts or debits wallet coins.
    """
    ref = now or _now_utc()
    rem_line_paise = [
        max(0, int(r.get("selling_price_paise") or 0) * int(r.get("quantity") or 0))
        if (bool(r.get("is_eligible")) and int(r.get("available_stock") or 0) >= int(r.get("quantity") or 0))
        else 0
        for r in cart_rows
    ]
    line_cash_discounts = [0] * len(cart_rows)
    notices: list[str] = []

    cur.execute(
        "SELECT coupon_id FROM public.commerce_cart_coupons WHERE user_id = %s::uuid",
        (user_id,),
    )
    stored_row = cur.fetchone()
    stored_coupon_id = str(stored_row["coupon_id"]) if stored_row else None

    if not cart_rows:
        if stored_coupon_id and clear_invalid_coupon:
            cur.execute(
                "DELETE FROM public.commerce_cart_coupons WHERE user_id = %s::uuid",
                (user_id,),
            )
        return {
            "applied_coupon": None,
            "applied_automatic_discounts": [],
            "available_coupons": [],
            "automatic_offers": [],
            "coupon_discount_paise": 0,
            "automatic_discount_paise": 0,
            "total_discount_paise": 0,
            "line_cash_discounts": line_cash_discounts,
            "line_remaining_paise": rem_line_paise,
            "coins_allowed": True,
            "coins_blocked_reason": None,
            "funding_summary": {"brand_share_paise": 0, "health_tribe_share_paise": 0},
            "notices": notices,
        }

    cur.execute(
        f"""
        SELECT {_OFFER_SELECT_COLS}
          FROM public.commerce_coupons
         WHERE is_active = TRUE
            OR (%s IS NOT NULL AND id = %s)
         ORDER BY created_at DESC
        """,
        (stored_coupon_id, stored_coupon_id),
    )
    all_offers = [dict(r) for r in cur.fetchall()]

    cur.execute(
        """
        SELECT coupon_id, COUNT(*)::int AS cnt
          FROM public.commerce_coupon_redemptions
         WHERE user_id = %s::uuid AND status IN ('HELD', 'REDEEMED')
         GROUP BY coupon_id
        """,
        (user_id,),
    )
    user_usage_map = {str(r["coupon_id"]): int(r["cnt"]) for r in cur.fetchall()}

    cur.execute(
        """
        SELECT coupon_id, COUNT(*)::int AS cnt
          FROM public.commerce_coupon_redemptions
         WHERE status = 'HELD'
         GROUP BY coupon_id
        """
    )
    held_usage_map = {str(r["coupon_id"]): int(r["cnt"]) for r in cur.fetchall()}

    applied_coupon_entry: Optional[dict[str, Any]] = None
    stored_offer_obj: Optional[dict[str, Any]] = None
    if stored_coupon_id:
        for o in all_offers:
            if str(o["id"]) == stored_coupon_id:
                stored_offer_obj = o
                break
        if stored_offer_obj is None or str(stored_offer_obj.get("application_mode")) != "COUPON":
            if clear_invalid_coupon:
                cur.execute(
                    "DELETE FROM public.commerce_cart_coupons WHERE user_id = %s::uuid",
                    (user_id,),
                )
            notices.append("Previously applied coupon is no longer available and was removed.")
        else:
            ok, reason, match_idx, disc_paise = _check_offer_eligibility_against_lines(
                stored_offer_obj,
                cart_rows=cart_rows,
                rem_line_paise=rem_line_paise,
                user_used_count=user_usage_map.get(stored_coupon_id, 0),
                now=ref,
                held_count=held_usage_map.get(stored_coupon_id, 0),
            )
            if ok and disc_paise > 0:
                applied_coupon_entry = _apply_offer_to_remaining_lines(
                    stored_offer_obj,
                    discount_paise=disc_paise,
                    matching_indices=match_idx,
                    rem_line_paise=rem_line_paise,
                    line_cash_discounts=line_cash_discounts,
                    now=ref,
                )
            else:
                if clear_invalid_coupon:
                    cur.execute(
                        "DELETE FROM public.commerce_cart_coupons WHERE user_id = %s::uuid",
                        (user_id,),
                    )
                notices.append(
                    f"Coupon {stored_offer_obj['code']} removed: {reason or 'Not applicable'}."
                )

    # Evaluate automatic offers against remaining eligible product amounts
    auto_offers = [
        o for o in all_offers
        if str(o.get("application_mode") or "").upper() == "AUTOMATIC"
        and _runtime_status(o, now=ref, held_count=held_usage_map.get(str(o["id"]), 0)) == "ACTIVE"
    ]
    applied_autos: list[dict[str, Any]] = []
    auto_ui_rows: list[dict[str, Any]] = []

    coupon_blocks_autos = bool(
        applied_coupon_entry is not None and not applied_coupon_entry["stackable_with_offers"]
    )

    candidate_autos: list[tuple[dict[str, Any], list[int], int]] = []
    ineligible_auto_reasons: dict[str, str] = {}

    for ao in auto_offers:
        aid = str(ao["id"])
        if coupon_blocks_autos:
            ineligible_auto_reasons[aid] = (
                f"Cannot be combined with coupon {applied_coupon_entry['code']}"
            )
            continue
        if applied_coupon_entry is not None and not bool(ao.get("stackable_with_offers")):
            ineligible_auto_reasons[aid] = (
                f"Cannot be combined with coupon {applied_coupon_entry['code']}"
            )
            continue

        ok, reason, match_idx, disc_paise = _check_offer_eligibility_against_lines(
            ao,
            cart_rows=cart_rows,
            rem_line_paise=rem_line_paise,
            user_used_count=user_usage_map.get(aid, 0),
            now=ref,
            held_count=held_usage_map.get(aid, 0),
        )
        if ok and disc_paise > 0:
            candidate_autos.append((ao, match_idx, disc_paise))
        elif reason:
            ineligible_auto_reasons[aid] = reason

    # Resolve stacking among eligible automatic offers:
    # - Stackable offers (stackable_with_offers=True) can combine up to remaining line amounts.
    # - Non-stackable offers (stackable_with_offers=False) compete as single best offer vs stackable sum.
    non_stackable = [c for c in candidate_autos if not bool(c[0].get("stackable_with_offers"))]
    stackable = [c for c in candidate_autos if bool(c[0].get("stackable_with_offers"))]

    chosen_auto_ids: set[str] = set()
    if non_stackable:
        best_single = max(non_stackable, key=lambda c: (c[2], str(c[0]["id"])))
        # Compare best single non-stackable offer vs total stackable group discount
        # (recompute sequential stackable sum safely without mutating rem_line_paise yet)
        tmp_rem = list(rem_line_paise)
        stackable_sum = 0
        for ao, _, _ in sorted(stackable, key=lambda c: (-c[2], str(c[0]["id"]))):
            ok2, _r2, idx2, d2 = _check_offer_eligibility_against_lines(
                ao,
                cart_rows=cart_rows,
                rem_line_paise=tmp_rem,
                user_used_count=user_usage_map.get(str(ao["id"]), 0),
                now=ref,
                held_count=held_usage_map.get(str(ao["id"]), 0),
            )
            if ok2 and d2 > 0:
                shares2 = _distribute_exact(d2, [tmp_rem[i] for i in idx2])
                for i, s in zip(idx2, shares2):
                    tmp_rem[i] = max(0, tmp_rem[i] - s)
                stackable_sum += d2

        if best_single[2] >= stackable_sum:
            chosen_auto_ids.add(str(best_single[0]["id"]))
            for ao, _, _ in candidate_autos:
                aid = str(ao["id"])
                if aid not in chosen_auto_ids:
                    ineligible_auto_reasons[aid] = (
                        f"Best automatic offer ({best_single[0]['title']}) already applied"
                    )
        else:
            for ao, _, _ in stackable:
                chosen_auto_ids.add(str(ao["id"]))
            for ao, _, _ in non_stackable:
                ineligible_auto_reasons[str(ao["id"])] = (
                    "Better combined automatic offers already applied"
                )
    else:
        for ao, _, _ in stackable:
            chosen_auto_ids.add(str(ao["id"]))

    for ao, _, _ in sorted(candidate_autos, key=lambda c: (-c[2], str(c[0]["id"]))):
        aid = str(ao["id"])
        if aid not in chosen_auto_ids:
            continue
        ok, reason, match_idx, disc_paise = _check_offer_eligibility_against_lines(
            ao,
            cart_rows=cart_rows,
            rem_line_paise=rem_line_paise,
            user_used_count=user_usage_map.get(aid, 0),
            now=ref,
            held_count=held_usage_map.get(aid, 0),
        )
        if ok and disc_paise > 0:
            applied_autos.append(
                _apply_offer_to_remaining_lines(
                    ao,
                    discount_paise=disc_paise,
                    matching_indices=match_idx,
                    rem_line_paise=rem_line_paise,
                    line_cash_discounts=line_cash_discounts,
                    now=ref,
                )
            )
        elif reason:
            ineligible_auto_reasons[aid] = reason

    applied_auto_by_id = {a["id"]: a for a in applied_autos}
    for ao in auto_offers:
        aid = str(ao["id"])
        fmt = format_offer_row(ao, now=ref)
        applied_entry = applied_auto_by_id.get(aid)
        if applied_entry is not None:
            auto_ui_rows.append(
                {
                    "id": aid,
                    "code": fmt["code"],
                    "title": fmt["title"],
                    "subtitle": f"Auto-applied · {_format_rupees_from_paise(applied_entry['discount_paise'])} off",
                    "kind": "CASH_DISCOUNT",
                    "eligible": True,
                    "selected": True,
                    "reason": None,
                    "discount_paise": applied_entry["discount_paise"],
                    "funding_source": fmt["funding_source"],
                    "stackable_with_coins": fmt["stackable_with_coins"],
                    "stackable_with_offers": fmt["stackable_with_offers"],
                }
            )
        else:
            auto_ui_rows.append(
                {
                    "id": aid,
                    "code": fmt["code"],
                    "title": fmt["title"],
                    "subtitle": fmt["summary_label"],
                    "kind": "CASH_DISCOUNT",
                    "eligible": False,
                    "selected": False,
                    "reason": ineligible_auto_reasons.get(aid, "Not eligible for current cart"),
                    "discount_paise": 0,
                    "funding_source": fmt["funding_source"],
                    "stackable_with_coins": fmt["stackable_with_coins"],
                    "stackable_with_offers": fmt["stackable_with_offers"],
                }
            )

    # Build available coupons list for UI
    coupon_ui_rows: list[dict[str, Any]] = []
    base_line_paise = [
        max(0, int(r.get("selling_price_paise") or 0) * int(r.get("quantity") or 0))
        if (bool(r.get("is_eligible")) and int(r.get("available_stock") or 0) >= int(r.get("quantity") or 0))
        else 0
        for r in cart_rows
    ]
    for co in all_offers:
        if str(co.get("application_mode") or "COUPON").upper() != "COUPON":
            continue
        cid = str(co["id"])
        if _runtime_status(co, now=ref, held_count=held_usage_map.get(cid, 0)) != "ACTIVE":
            continue
        fmt = format_offer_row(co, now=ref)
        if applied_coupon_entry is not None and applied_coupon_entry["id"] == cid:
            coupon_ui_rows.append(
                {
                    "id": cid,
                    "code": fmt["code"],
                    "title": fmt["code"],
                    "subtitle": f"{_format_rupees_from_paise(applied_coupon_entry['discount_paise'])} discount applied · {fmt['title']}",
                    "kind": "COUPON",
                    "eligible": True,
                    "selected": True,
                    "reason": None,
                    "discount_paise": applied_coupon_entry["discount_paise"],
                    "funding_source": fmt["funding_source"],
                    "stackable_with_coins": fmt["stackable_with_coins"],
                    "stackable_with_offers": fmt["stackable_with_offers"],
                }
            )
        else:
            ok, reason, _m, pot_disc = _check_offer_eligibility_against_lines(
                co,
                cart_rows=cart_rows,
                rem_line_paise=base_line_paise,
                user_used_count=user_usage_map.get(cid, 0),
                now=ref,
                held_count=held_usage_map.get(cid, 0),
            )
            coupon_ui_rows.append(
                {
                    "id": cid,
                    "code": fmt["code"],
                    "title": fmt["code"],
                    "subtitle": f"{fmt['summary_label']} · {fmt['title']}",
                    "kind": "COUPON",
                    "eligible": ok,
                    "selected": False,
                    "reason": None if ok else reason,
                    "discount_paise": pot_disc if ok else 0,
                    "funding_source": fmt["funding_source"],
                    "stackable_with_coins": fmt["stackable_with_coins"],
                    "stackable_with_offers": fmt["stackable_with_offers"],
                }
            )

    # Check Gold Coin combination eligibility across all applied offers
    coins_allowed = True
    coins_blocked_reason: Optional[str] = None
    for applied in ([applied_coupon_entry] if applied_coupon_entry else []) + applied_autos:
        if not applied["stackable_with_coins"]:
            coins_allowed = False
            label = (
                f"coupon {applied['code']}"
                if applied["application_mode"] == "COUPON"
                else applied["title"]
            )
            coins_blocked_reason = f"Cannot combine Gold Coins with {label}"
            break

    coupon_disc_paise = int(applied_coupon_entry["discount_paise"]) if applied_coupon_entry else 0
    auto_disc_paise = sum(int(a["discount_paise"]) for a in applied_autos)
    total_disc_paise = coupon_disc_paise + auto_disc_paise

    brand_share_total = (
        (applied_coupon_entry["brand_share_paise"] if applied_coupon_entry else 0)
        + sum(a["brand_share_paise"] for a in applied_autos)
    )
    ht_share_total = (
        (applied_coupon_entry["health_tribe_share_paise"] if applied_coupon_entry else 0)
        + sum(a["health_tribe_share_paise"] for a in applied_autos)
    )

    return {
        "applied_coupon": applied_coupon_entry,
        "applied_automatic_discounts": applied_autos,
        "available_coupons": coupon_ui_rows,
        "automatic_offers": auto_ui_rows,
        "coupon_discount_paise": coupon_disc_paise,
        "automatic_discount_paise": auto_disc_paise,
        "total_discount_paise": total_disc_paise,
        "line_cash_discounts": line_cash_discounts,
        "line_remaining_paise": rem_line_paise,
        "coins_allowed": coins_allowed,
        "coins_blocked_reason": coins_blocked_reason,
        "funding_summary": {
            "brand_share_paise": brand_share_total,
            "health_tribe_share_paise": ht_share_total,
        },
        "notices": notices,
    }


def apply_coupon_to_cart_in_cur(
    cur,
    *,
    user_id: str,
    code_or_id: str,
    cart_rows: list[dict[str, Any]],
    now: Optional[datetime] = None,
) -> dict[str, Any]:
    """Validate and attach one coupon to user's cart without consuming coupon usage."""
    ref = now or _now_utc()
    cleaned = (code_or_id or "").strip()
    if not cleaned:
        raise CommerceValidationError("COMMERCE_COUPON_INVALID", "Enter a valid coupon code")
    if not cart_rows:
        raise CommerceValidationError(
            "COMMERCE_CART_EMPTY", "Add items to your cart before applying a coupon"
        )

    cur.execute(
        f"""
        SELECT {_OFFER_SELECT_COLS}
          FROM public.commerce_coupons
         WHERE upper(btrim(code)) = upper(btrim(%s)) OR id = %s
         LIMIT 1
        """,
        (cleaned, cleaned),
    )
    row = cur.fetchone()
    if not row:
        raise CommerceNotFound("COMMERCE_COUPON_NOT_FOUND", "Coupon code not found")
    offer = dict(row)
    if str(offer.get("application_mode") or "COUPON").upper() != "COUPON":
        raise CommerceValidationError(
            "COMMERCE_COUPON_INVALID",
            "Automatic discounts are applied automatically and do not require a coupon code",
        )

    cur.execute(
        """
        SELECT COUNT(*)::int AS cnt
          FROM public.commerce_coupon_redemptions
         WHERE coupon_id = %s AND user_id = %s::uuid AND status IN ('HELD', 'REDEEMED')
        """,
        (str(offer["id"]), user_id),
    )
    user_used = int(cur.fetchone()["cnt"])

    cur.execute(
        """
        SELECT COUNT(*)::int AS cnt
          FROM public.commerce_coupon_redemptions
         WHERE coupon_id = %s AND status = 'HELD'
        """,
        (str(offer["id"]),),
    )
    held_cnt = int(cur.fetchone()["cnt"])

    base_line_paise = [
        max(0, int(r.get("selling_price_paise") or 0) * int(r.get("quantity") or 0))
        if (bool(r.get("is_eligible")) and int(r.get("available_stock") or 0) >= int(r.get("quantity") or 0))
        else 0
        for r in cart_rows
    ]
    ok, reason, _m, disc = _check_offer_eligibility_against_lines(
        offer,
        cart_rows=cart_rows,
        rem_line_paise=base_line_paise,
        user_used_count=user_used,
        now=ref,
        held_count=held_cnt,
    )
    if not ok or disc <= 0:
        raise CommerceConflict(
            "COMMERCE_COUPON_INELIGIBLE",
            reason or "Coupon cannot be applied to your current cart",
        )

    cur.execute(
        """
        INSERT INTO public.commerce_cart_coupons (user_id, coupon_id)
        VALUES (%s::uuid, %s)
        ON CONFLICT (user_id)
        DO UPDATE SET coupon_id = EXCLUDED.coupon_id, updated_at = NOW()
        """,
        (user_id, str(offer["id"])),
    )
    return format_offer_row(offer, now=ref)


def remove_coupon_from_cart_in_cur(cur, *, user_id: str) -> None:
    cur.execute(
        "DELETE FROM public.commerce_cart_coupons WHERE user_id = %s::uuid",
        (user_id,),
    )


def _extract_checkout_offers(snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    offers: list[dict[str, Any]] = []
    if isinstance(snapshot.get("applied_coupon"), dict) and snapshot["applied_coupon"].get("id"):
        offers.append(dict(snapshot["applied_coupon"]))
    for auto in snapshot.get("applied_automatic_discounts") or []:
        if isinstance(auto, dict) and auto.get("id"):
            offers.append(dict(auto))
    offers.sort(key=lambda o: str(o["id"]))
    return offers


def hold_checkout_offers_in_cur(
    cur,
    *,
    checkout_id: str,
    user_id: str,
    snapshot: dict[str, Any],
    now: Optional[datetime] = None,
) -> int:
    """Revalidate and atomically secure HELD rows for checkout coupon & automatic offers."""
    offers = _extract_checkout_offers(snapshot)
    if not offers:
        return 0
    ref = now or _now_utc()
    held_count = 0

    for offer_entry in offers:
        cid = str(offer_entry["id"])
        cur.execute(
            f"""
            SELECT {_OFFER_SELECT_COLS}
              FROM public.commerce_coupons
             WHERE id = %s
               FOR UPDATE
            """,
            (cid,),
        )
        offer_row = cur.fetchone()
        if not offer_row:
            raise CommerceConflict(
                "COMMERCE_COUPON_INELIGIBLE",
                f"Offer {offer_entry.get('code') or cid} is no longer available",
            )
        offer_row = dict(offer_row)

        cur.execute(
            """
            SELECT id, status
              FROM public.commerce_coupon_redemptions
             WHERE checkout_id = %s::uuid AND coupon_id = %s
               FOR UPDATE
            """,
            (checkout_id, cid),
        )
        existing_hold = cur.fetchone()
        if existing_hold and existing_hold["status"] in ("HELD", "REDEEMED"):
            held_count += 1
            continue

        cur.execute(
            """
            SELECT COUNT(*)::int AS cnt
              FROM public.commerce_coupon_redemptions
             WHERE coupon_id = %s
               AND status = 'HELD'
               AND (checkout_id IS NULL OR checkout_id <> %s::uuid)
            """,
            (cid, checkout_id),
        )
        other_held = int(cur.fetchone()["cnt"])
        runtime_st = _runtime_status(offer_row, now=ref, held_count=other_held)
        if runtime_st != "ACTIVE":
            raise CommerceConflict(
                "COMMERCE_COUPON_INELIGIBLE",
                f"Offer {offer_row['code']} is no longer eligible ({runtime_st.lower()})",
            )

        per_user = offer_row.get("per_user_limit")
        if per_user is not None:
            cur.execute(
                """
                SELECT COUNT(*)::int AS cnt
                  FROM public.commerce_coupon_redemptions
                 WHERE coupon_id = %s
                   AND user_id = %s::uuid
                   AND status IN ('HELD', 'REDEEMED')
                   AND (checkout_id IS NULL OR checkout_id <> %s::uuid)
                """,
                (cid, user_id, checkout_id),
            )
            user_cnt = int(cur.fetchone()["cnt"])
            if user_cnt >= int(per_user):
                raise CommerceConflict(
                    "COMMERCE_COUPON_INELIGIBLE",
                    f"Per-user usage limit reached for {offer_row['code']}",
                )

        mode = str(offer_entry.get("application_mode") or offer_row.get("application_mode") or "COUPON").upper()
        disc_paise = max(0, int(offer_entry.get("discount_paise") or 0))
        brand_share = max(0, int(offer_entry.get("brand_share_paise") or 0))
        ht_share = max(0, int(offer_entry.get("health_tribe_share_paise") or 0))

        if existing_hold:
            cur.execute(
                """
                UPDATE public.commerce_coupon_redemptions
                   SET status = 'HELD',
                       offer_mode = %s,
                       discount_paise = %s,
                       brand_share_paise = %s,
                       health_tribe_share_paise = %s,
                       updated_at = NOW()
                 WHERE id = %s::uuid
                """,
                (mode, disc_paise, brand_share, ht_share, str(existing_hold["id"])),
            )
        else:
            cur.execute(
                """
                INSERT INTO public.commerce_coupon_redemptions (
                    coupon_id, user_id, checkout_id, order_id, offer_mode,
                    discount_paise, brand_share_paise, health_tribe_share_paise, status
                )
                VALUES (%s, %s::uuid, %s::uuid, NULL, %s, %s, %s, %s, 'HELD')
                """,
                (cid, user_id, checkout_id, mode, disc_paise, brand_share, ht_share),
            )
        held_count += 1

    return held_count


def consume_checkout_offers_in_cur(
    cur,
    *,
    checkout_id: str,
    user_id: str,
    order_id: str,
    snapshot: dict[str, Any],
    now: Optional[datetime] = None,
) -> int:
    """Atomically consume held (or zero-payable) coupon & automatic offers once per checkout."""
    offers = _extract_checkout_offers(snapshot)
    if not offers:
        return 0
    ref = now or _now_utc()
    consumed = 0

    for offer_entry in offers:
        cid = str(offer_entry["id"])
        cur.execute(
            f"""
            SELECT {_OFFER_SELECT_COLS}
              FROM public.commerce_coupons
             WHERE id = %s
               FOR UPDATE
            """,
            (cid,),
        )
        offer_row = cur.fetchone()
        if not offer_row:
            raise CommerceConflict(
                "COMMERCE_COUPON_INELIGIBLE",
                f"Offer {offer_entry.get('code') or cid} not found during settlement",
            )
        offer_row = dict(offer_row)

        cur.execute(
            """
            SELECT id, status
              FROM public.commerce_coupon_redemptions
             WHERE checkout_id = %s::uuid AND coupon_id = %s
               FOR UPDATE
            """,
            (checkout_id, cid),
        )
        existing = cur.fetchone()
        if existing and existing["status"] == "REDEEMED":
            continue

        if existing and existing["status"] == "HELD":
            cur.execute(
                """
                UPDATE public.commerce_coupon_redemptions
                   SET status = 'REDEEMED',
                       order_id = %s::uuid,
                       updated_at = NOW()
                 WHERE id = %s::uuid
                """,
                (order_id, str(existing["id"])),
            )
        else:
            # Direct settlement without prior hold (e.g. zero-payable fast path)
            cur.execute(
                """
                SELECT COUNT(*)::int AS cnt
                  FROM public.commerce_coupon_redemptions
                 WHERE coupon_id = %s
                   AND status = 'HELD'
                   AND (checkout_id IS NULL OR checkout_id <> %s::uuid)
                """,
                (cid, checkout_id),
            )
            other_held = int(cur.fetchone()["cnt"])
            runtime_st = _runtime_status(offer_row, now=ref, held_count=other_held)
            if runtime_st != "ACTIVE":
                raise CommerceConflict(
                    "COMMERCE_COUPON_INELIGIBLE",
                    f"Offer {offer_row['code']} is no longer eligible ({runtime_st.lower()})",
                )
            per_user = offer_row.get("per_user_limit")
            if per_user is not None:
                cur.execute(
                    """
                    SELECT COUNT(*)::int AS cnt
                      FROM public.commerce_coupon_redemptions
                     WHERE coupon_id = %s
                       AND user_id = %s::uuid
                       AND status IN ('HELD', 'REDEEMED')
                       AND (checkout_id IS NULL OR checkout_id <> %s::uuid)
                    """,
                    (cid, user_id, checkout_id),
                )
                if int(cur.fetchone()["cnt"]) >= int(per_user):
                    raise CommerceConflict(
                        "COMMERCE_COUPON_INELIGIBLE",
                        f"Per-user usage limit reached for {offer_row['code']}",
                    )

            mode = str(offer_entry.get("application_mode") or offer_row.get("application_mode") or "COUPON").upper()
            disc_paise = max(0, int(offer_entry.get("discount_paise") or 0))
            brand_share = max(0, int(offer_entry.get("brand_share_paise") or 0))
            ht_share = max(0, int(offer_entry.get("health_tribe_share_paise") or 0))
            if existing:
                cur.execute(
                    """
                    UPDATE public.commerce_coupon_redemptions
                       SET status = 'REDEEMED',
                           order_id = %s::uuid,
                           offer_mode = %s,
                           discount_paise = %s,
                           brand_share_paise = %s,
                           health_tribe_share_paise = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    """,
                    (order_id, mode, disc_paise, brand_share, ht_share, str(existing["id"])),
                )
            else:
                cur.execute(
                    """
                    INSERT INTO public.commerce_coupon_redemptions (
                        coupon_id, user_id, checkout_id, order_id, offer_mode,
                        discount_paise, brand_share_paise, health_tribe_share_paise, status
                    )
                    VALUES (%s, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, 'REDEEMED')
                    """,
                    (cid, user_id, checkout_id, order_id, mode, disc_paise, brand_share, ht_share),
                )

        cur.execute(
            """
            UPDATE public.commerce_coupons
               SET used_count = used_count + 1,
                   updated_at = NOW()
             WHERE id = %s
            """,
            (cid,),
        )
        consumed += 1

    return consumed


def release_checkout_offers_in_cur(cur, *, checkout_id: str) -> int:
    """Release HELD coupon/offer reservations for a checkout exactly once."""
    cur.execute(
        """
        UPDATE public.commerce_coupon_redemptions
           SET status = 'RELEASED',
               updated_at = NOW()
         WHERE checkout_id = %s::uuid
           AND status = 'HELD'
        RETURNING id
        """,
        (checkout_id,),
    )
    return len(cur.fetchall())
