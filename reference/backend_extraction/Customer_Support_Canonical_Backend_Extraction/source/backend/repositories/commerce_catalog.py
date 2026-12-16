"""PostgreSQL repository for Universal Commerce Engine — Phase 1A (Categories & Brands)."""

from __future__ import annotations

from datetime import datetime

import math
import re

from typing import Any, Optional

from uuid import UUID

import psycopg2

from psycopg2.extras import Json, RealDictCursor

from repositories.profiles import _get_connection

from schemas.commerce import _validate_attr_shape, slugify_name

from services.commerce_field_validators import validate_catalog_attr_value, validate_rule_ast
from services.commerce_seller_form_rules import evaluate_rule

_DISPLAY_SECTION_ORDER = (
    "HIGHLIGHTS",
    "SPECIFICATIONS",
    "MANUFACTURER_INFO",
    "NUTRITION",
    "WARRANTY",
    "GUARANTEE",
    "USAGE_AND_CARE",
    "GENERAL",
)

_DISPLAY_SECTION_LABELS = {
    "HIGHLIGHTS": "Highlights",
    "SPECIFICATIONS": "Specifications",
    "MANUFACTURER_INFO": "Manufacturer Information",
    "NUTRITION": "Nutrition & Ingredients",
    "WARRANTY": "Warranty",
    "GUARANTEE": "Guarantee",
    "USAGE_AND_CARE": "Usage & Care",
    "GENERAL": "Additional Information",
}


_BULLET_PREFIX_RE = re.compile(r"^[\s•\-–—*·]+")


def _clean_bullet_list(raw_val: Any) -> list[str]:
    if not isinstance(raw_val, list):
        return []
    out: list[str] = []
    for entry in raw_val:
        if entry is None:
            continue
        cleaned = _BULLET_PREFIX_RE.sub("", str(entry)).strip()
        if cleaned:
            out.append(cleaned)
    return out


def get_low_stock_threshold_in_cur(cur) -> int:
    cur.execute("SELECT value FROM public.platform_settings WHERE key = 'commerce_low_stock_threshold'")
    row = cur.fetchone()
    raw = row["value"] if isinstance(row, dict) else (row[0] if row else None)
    try:
        return max(1, min(1000, int(raw))) if raw is not None else 5
    except (TypeError, ValueError):
        return 5


def compute_stock_display_status(available_stock: int, threshold: int) -> str:
    if available_stock <= 0:
        return "OUT_OF_STOCK"
    if available_stock <= threshold:
        return "LOW_STOCK"
    return "IN_STOCK"


def build_configured_display_sections(
    effective_attrs: list[dict[str, Any]],
    values: dict[str, Any],
    *,
    details_json: Optional[dict[str, Any]] = None,
) -> list[dict[str, Any]]:
    """Build ordered display sections from configured category attributes plus product-specific custom_attributes."""
    vals = values or {}
    grouped: dict[str, list[dict[str, Any]]] = {}
    emitted_section_names: set[tuple[str, str]] = set()
    for spec in effective_attrs:
        if not spec.get("attribute_is_active", True) or not spec.get("is_enabled", True):
            continue
        if (spec.get("attribute_scope") or "PRODUCT") != "PRODUCT" or spec.get("is_variant_axis"):
            continue
        if not evaluate_rule(spec.get("visibility_rule_json"), vals):
            continue
        raw_val = vals.get(spec["code"])
        if raw_val is None or raw_val == "" or raw_val == []:
            continue
        if spec["data_type"] == "LIST" and isinstance(raw_val, list):
            raw_val = _clean_bullet_list(raw_val)
            if not raw_val:
                continue
        sec = spec.get("display_section") or spec.get("default_display_section") or "SPECIFICATIONS"
        grouped.setdefault(sec, []).append(
            {
                "code": spec["code"],
                "label": spec["label"],
                "value": raw_val,
                "unit": spec.get("unit"),
                "data_type": spec["data_type"],
            }
        )
        emitted_section_names.add((sec, str(spec["label"]).strip().lower()))

    custom_items = (details_json or {}).get("custom_attributes") or []
    if isinstance(custom_items, list):
        for idx, item in enumerate(custom_items):
            if not isinstance(item, dict):
                continue
            name = str(item.get("name") or "").strip()
            raw_val = item.get("value")
            if not name or raw_val is None or raw_val == "" or raw_val == []:
                continue
            if isinstance(raw_val, list):
                raw_val = _clean_bullet_list(raw_val)
                if not raw_val:
                    continue
            sec = str(item.get("display_section") or "SPECIFICATIONS").strip().upper()
            if sec not in _DISPLAY_SECTION_LABELS:
                sec = "SPECIFICATIONS"
            if (sec, name.lower()) in emitted_section_names:
                continue
            emitted_section_names.add((sec, name.lower()))
            grouped.setdefault(sec, []).append(
                {
                    "code": f"custom_{idx}",
                    "label": name,
                    "value": raw_val,
                    "unit": item.get("unit"),
                    "data_type": "LIST" if isinstance(raw_val, list) else "TEXT",
                    "is_custom": True,
                }
            )

    sections: list[dict[str, Any]] = []
    for sec in _DISPLAY_SECTION_ORDER:
        items = grouped.get(sec)
        if items:
            sections.append(
                {
                    "section_code": sec,
                    "section_label": _DISPLAY_SECTION_LABELS.get(sec, sec),
                    "items": items,
                }
            )
    return sections


def build_configured_sku_attributes(
    effective_attrs: list[dict[str, Any]],
    variant_attrs: dict[str, Any],
    sku_attrs: dict[str, Any],
    product_attrs: Optional[dict[str, Any]] = None,
) -> list[dict[str, Any]]:
    merged_ctx = {**(product_attrs or {}), **(variant_attrs or {}), **(sku_attrs or {})}
    out: list[dict[str, Any]] = []
    emitted_codes: set[str] = set()
    for spec in effective_attrs:
        if not spec.get("attribute_is_active", True) or not spec.get("is_enabled", True):
            continue
        if (spec.get("attribute_scope") or "PRODUCT") != "SKU" and not spec.get("is_variant_axis"):
            continue
        if not evaluate_rule(spec.get("visibility_rule_json"), merged_ctx):
            continue
        source = (variant_attrs or {}) if spec.get("is_variant_axis") else (sku_attrs or {})
        val = source.get(spec["code"])
        if val is None or val == "" or val == []:
            continue
        emitted_codes.add(spec["code"].lower())
        out.append(
            {
                "code": spec["code"],
                "label": spec["label"],
                "value": val,
                "unit": spec.get("unit"),
                "data_type": spec["data_type"],
                "is_variant_axis": bool(spec.get("is_variant_axis")),
            }
        )
    for k, val in (variant_attrs or {}).items():
        if val is None or val == "" or val == []:
            continue
        if str(k).lower() in emitted_codes:
            continue
        emitted_codes.add(str(k).lower())
        out.append(
            {
                "code": str(k),
                "label": str(k).replace("_", " ").title(),
                "value": val,
                "unit": None,
                "data_type": "TEXT",
                "is_variant_axis": True,
            }
        )
    by_code_lower = {a["code"].lower(): a for a in effective_attrs}
    for k, val in (sku_attrs or {}).items():
        if val is None or val == "" or val == []:
            continue
        if str(k).lower() in emitted_codes:
            continue
        spec = by_code_lower.get(str(k).lower())
        val_clean = _clean_bullet_list(val) if isinstance(val, list) else val
        if isinstance(val_clean, list) and not val_clean:
            continue
        out.append(
            {
                "code": spec["code"] if spec else str(k),
                "label": spec["label"] if spec else str(k).replace("_", " ").title(),
                "value": val_clean,
                "unit": spec.get("unit") if spec else None,
                "data_type": (
                    spec["data_type"]
                    if spec
                    else (
                        "LIST"
                        if isinstance(val_clean, list)
                        else ("TEXTAREA" if ("\n" in str(val_clean) or len(str(val_clean)) > 60) else "TEXT")
                    )
                ),
                "is_variant_axis": False,
            }
        )
    return out

class CommerceError(Exception):
    def __init__(
        self,
        code: str,
        message: str,
        status_code: int = 400,
        details: Optional[dict[str, Any]] = None,
    ):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status_code = status_code
        self.details = details

class CommerceNotFound(CommerceError):
    def __init__(self, code: str, message: str, details: Optional[dict[str, Any]] = None):
        super().__init__(code, message, 404, details=details)

class CommerceConflict(CommerceError):
    def __init__(self, code: str, message: str, details: Optional[dict[str, Any]] = None):
        super().__init__(code, message, 409, details=details)

class CommerceValidationError(CommerceError):
    def __init__(
        self,
        code: str,
        message: str,
        status_code: int = 422,
        details: Optional[dict[str, Any]] = None,
    ):
        super().__init__(code, message, status_code, details=details)

_CATEGORY_AUDIT_FIELDS = (
    "parent_id",
    "slug",
    "name",
    "description",
    "image_key",
    "display_order",
    "is_active",
    "version",
    "deleted_at",
)

_BRAND_AUDIT_FIELDS = (
    "slug",
    "name",
    "description",
    "logo_key",
    "is_active",
    "version",
    "deleted_at",
)

_ATTRIBUTE_AUDIT_FIELDS = (
    "code",
    "label",
    "data_type",
    "unit",
    "options_json",
    "is_active",
    "version",
    "deleted_at",
)

_PRODUCT_AUDIT_FIELDS = (
    "category_id",
    "brand_id",
    "slug",
    "name",
    "subtitle",
    "description",
    "product_type",
    "status",
    "attributes_json",
    "tax_rate_bps",
    "hsn_sac_code",
    "is_coin_redeemable",
    "allowed_coin_type",
    "max_coin_discount_bps",
    "version",
    "deleted_at",
)

_SKU_AUDIT_FIELDS = (
    "product_id",
    "sku_code",
    "barcode",
    "variant_name",
    "variant_attributes_json",
    "weight_grams",
    "dimensions_json",
    "is_default",
    "status",
    "version",
    "deleted_at",
)

_MEDIA_AUDIT_FIELDS = (
    "product_id",
    "sku_id",
    "media_type",
    "content_type",
    "file_size_bytes",
    "storage_key",
    "alt_text",
    "display_order",
    "is_primary",
)

_SELLER_AUDIT_FIELDS = (
    "seller_code",
    "display_name",
    "seller_type",
    "default_inventory_authority",
    "default_fulfilment_mode",
    "status",
    "version",
    "deleted_at",
)

_LISTING_AUDIT_FIELDS = (
    "seller_id",
    "sku_id",
    "seller_sku_code",
    "mrp_paise",
    "selling_price_paise",
    "currency",
    "is_coin_redeemable",
    "max_coin_redemption_silver",
    "inventory_authority",
    "fulfilment_mode",
    "lead_time_hours",
    "is_default_offer",
    "listing_status",
    "version",
    "deleted_at",
)

def _serialize(row: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    if row is None:
        return None
    out: dict[str, Any] = {}
    for k, v in row.items():
        if isinstance(v, UUID):
            out[k] = str(v)
        elif isinstance(v, datetime):
            out[k] = v.isoformat()
        else:
            out[k] = v
    return out

def _audit_snapshot(row: Optional[dict[str, Any]], fields: tuple[str, ...]) -> Optional[dict[str, Any]]:
    if row is None:
        return None
    s = _serialize(row)
    return {k: s.get(k) for k in fields if k in s}

def _write_audit(
    cur,
    *,
    entity_type: str,
    entity_id: str,
    actor_user_id: str,
    action: str,
    old_values: Optional[dict[str, Any]],
    new_values: Optional[dict[str, Any]],
    reason: Optional[str] = None,
) -> None:
    cur.execute(
        """
        INSERT INTO public.commerce_catalog_audit_log
            (entity_type, entity_id, actor_user_id, action, old_values, new_values, reason)
        VALUES (%s, %s::uuid, %s::uuid, %s, %s, %s, %s)
        """,
        (
            entity_type,
            entity_id,
            actor_user_id,
            action,
            Json(old_values) if old_values is not None else None,
            Json(new_values) if new_values is not None else None,
            reason,
        ),
    )

def _map_unique_violation(exc: psycopg2.IntegrityError, entity_label: str, code: str) -> CommerceConflict:
    constraint = getattr(getattr(exc, "diag", None), "constraint_name", "") or ""
    if "slug" in constraint:
        return CommerceConflict(code, f"{entity_label} slug already exists")
    if "name" in constraint:
        return CommerceConflict(code, f"{entity_label} name already exists")
    return CommerceConflict(code, f"Duplicate {entity_label.lower()} record")

def list_categories(
    *,
    q: Optional[str] = None,
    parent_id: Optional[str] = None,
    root_only: bool = False,
    is_active: Optional[bool] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if root_only:
        clauses.append("parent_id IS NULL")
    elif parent_id is not None:
        clauses.append("parent_id = %s::uuid")
        params.append(parent_id)
    if is_active is not None:
        clauses.append("is_active = %s")
        params.append(is_active)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(name ILIKE %s OR slug ILIKE %s)")
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_categories {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_categories
                 {where_sql}
                 ORDER BY display_order ASC, name ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def list_category_tree(*, is_active: Optional[bool] = None) -> list[dict[str, Any]]:
    clauses = ["deleted_at IS NULL"]
    params: list[Any] = []
    if is_active is not None:
        clauses.append("is_active = %s")
        params.append(is_active)
    where_sql = f"WHERE {' AND '.join(clauses)}"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_categories
                 {where_sql}
                 ORDER BY display_order ASC, name ASC, id ASC
                """,
                params,
            )
            rows = [_serialize(r) for r in cur.fetchall()]
    finally:
        conn.close()

    by_id: dict[str, dict[str, Any]] = {}
    for r in rows:
        r["children"] = []
        by_id[r["id"]] = r

    roots: list[dict[str, Any]] = []
    for r in rows:
        pid = r.get("parent_id")
        if pid is None:
            roots.append(r)
        elif pid in by_id:
            by_id[pid]["children"].append(r)
        # If pid is not in by_id (e.g. parent is inactive when is_active=True),
        # do not promote the child to root.
    return roots

def get_category(category_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_categories WHERE id = %s::uuid {deleted_clause}",
                (category_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
            return _serialize(row)
    finally:
        conn.close()

def create_category(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    parent_id = str(payload["parent_id"]) if payload.get("parent_id") else None
    name = payload["name"]
    slug = payload.get("slug") or slugify_name(name)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if parent_id is not None:
                    cur.execute(
                        """
                        SELECT id FROM public.commerce_categories
                         WHERE id = %s::uuid AND deleted_at IS NULL
                           FOR UPDATE
                        """,
                        (parent_id,),
                    )
                    if not cur.fetchone():
                        raise CommerceNotFound(
                            "COMMERCE_PARENT_CATEGORY_NOT_FOUND",
                            "Parent category not found",
                        )

                cur.execute(
                    """
                    INSERT INTO public.commerce_categories
                        (parent_id, slug, name, description, image_key, display_order,
                         is_active, created_by, updated_by)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        parent_id,
                        slug,
                        name,
                        payload.get("description"),
                        payload.get("image_key"),
                        payload.get("display_order", 0),
                        payload.get("is_active", True),
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="CATEGORY",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _CATEGORY_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.IntegrityError as exc:
        raise _map_unique_violation(exc, "Category", "COMMERCE_DUPLICATE_CATEGORY") from exc
    finally:
        conn.close()

def update_category(category_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    parent_provided = "parent_id" in payload
    new_parent_id = str(payload["parent_id"]) if payload.get("parent_id") else None

    if parent_provided and new_parent_id == category_id:
        raise CommerceValidationError(
            "COMMERCE_CIRCULAR_HIERARCHY",
            "Category cannot be its own parent",
        )

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Deterministic lock ordering when both category and new parent are involved.
                lock_ids = sorted({category_id, *([new_parent_id] if parent_provided and new_parent_id else [])})
                cur.execute(
                    """
                    SELECT * FROM public.commerce_categories
                     WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL
                     ORDER BY id ASC
                       FOR UPDATE
                    """,
                    (lock_ids,),
                )
                locked_rows = {str(r["id"]): dict(r) for r in cur.fetchall()}
                current = locked_rows.get(category_id)
                if not current:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                if parent_provided and new_parent_id is not None:
                    if new_parent_id not in locked_rows:
                        raise CommerceNotFound(
                            "COMMERCE_PARENT_CATEGORY_NOT_FOUND",
                            "Parent category not found",
                        )
                    descendant_ids = _fetch_descendant_ids(cur, category_id)
                    if new_parent_id in descendant_ids:
                        raise CommerceValidationError(
                            "COMMERCE_CIRCULAR_HIERARCHY",
                            "Cannot move a category under one of its descendants",
                        )
                    new_ancestors = _fetch_ancestor_chain_ids(cur, new_parent_id)
                    anc_rows = _fetch_mappings_for_categories(cur, new_ancestors)
                    sub_rows = _fetch_mappings_for_categories(cur, [category_id, *descendant_ids])
                    anc_by_attr: dict[str, dict[str, Any]] = {}
                    for ar in anc_rows:
                        aid = ar["attribute_id"]
                        if aid not in anc_by_attr:
                            anc_by_attr[aid] = dict(ar)
                        else:
                            anc_by_attr[aid]["is_required"] = bool(
                                anc_by_attr[aid]["is_required"] or ar["is_required"]
                            )
                    for sr in sub_rows:
                        anc = anc_by_attr.get(sr["attribute_id"])
                        if anc is not None:
                            _assert_no_inheritance_conflict(anc, sr, sr["code"])

                updates: list[str] = []
                params: list[Any] = []
                for field in ("name", "slug", "description", "image_key", "display_order", "is_active"):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if parent_provided:
                    updates.append("parent_id = %s::uuid")
                    params.append(new_parent_id)

                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, category_id, expected_version])

                cur.execute(
                    f"""
                    UPDATE public.commerce_categories
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="CATEGORY",
                    entity_id=category_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _CATEGORY_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _CATEGORY_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.IntegrityError as exc:
        raise _map_unique_violation(exc, "Category", "COMMERCE_DUPLICATE_CATEGORY") from exc
    finally:
        conn.close()

def set_category_status(
    category_id: str,
    actor_id: str,
    *,
    is_active: bool,
    expected_version: int,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_categories
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (category_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                cur.execute(
                    """
                    UPDATE public.commerce_categories
                       SET is_active = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (is_active, actor_id, category_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="CATEGORY",
                    entity_id=category_id,
                    actor_user_id=actor_id,
                    action="ACTIVATE" if is_active else "DEACTIVATE",
                    old_values=_audit_snapshot(current, _CATEGORY_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _CATEGORY_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_category(category_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_categories
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (category_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_categories
                     WHERE parent_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (category_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_CATEGORY_HAS_CHILDREN",
                        "Cannot delete category with active subcategories",
                    )

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_products
                     WHERE category_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (category_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_CATEGORY_IN_USE",
                        "Cannot delete category referenced by active products",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_categories
                       SET is_active = FALSE,
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, category_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="CATEGORY",
                    entity_id=category_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _CATEGORY_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _CATEGORY_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def assert_product_and_optional_sku_owned(product_id: str, sku_id: Optional[str] = None) -> None:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL",
                (product_id,),
            )
            if not cur.fetchone():
                raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
            if sku_id is not None:
                cur.execute(
                    "SELECT product_id::text AS product_id FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL",
                    (sku_id,),
                )
                sku = cur.fetchone()
                if not sku:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                if sku["product_id"] != product_id:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "SKU does not belong to the specified product",
                    )
    finally:
        conn.close()

def list_product_media(product_id: str, *, sku_id: Optional[str] = None) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL",
                (product_id,),
            )
            if not cur.fetchone():
                raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
            if sku_id is not None:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_product_media
                     WHERE product_id = %s::uuid AND sku_id = %s::uuid
                     ORDER BY display_order ASC, created_at ASC, id ASC
                    """,
                    (product_id, sku_id),
                )
            else:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_product_media
                     WHERE product_id = %s::uuid
                     ORDER BY display_order ASC, created_at ASC, id ASC
                    """,
                    (product_id,),
                )
            return [_serialize(r) for r in cur.fetchall()]
    finally:
        conn.close()

def _clear_existing_primary_media(
    cur,
    product_id: str,
    sku_id: Optional[str],
    actor_id: str,
    exclude_media_id: Optional[str] = None,
) -> None:
    """Remove existing primary flags and audit each modification."""

    cur.execute(
        """
        SELECT *
        FROM public.commerce_product_media
        WHERE product_id = %s::uuid
          AND sku_id IS NOT DISTINCT FROM %s::uuid
          AND is_primary = TRUE
          AND (%s::uuid IS NULL OR id <> %s::uuid)
        ORDER BY id
        FOR UPDATE
        """,
        (
            product_id,
            sku_id,
            exclude_media_id,
            exclude_media_id,
        ),
    )

    existing = [dict(row) for row in cur.fetchall()]

    for old in existing:

        cur.execute(
            """
            UPDATE public.commerce_product_media
               SET is_primary = FALSE,
                   updated_at = NOW()
             WHERE id = %s::uuid
               AND product_id = %s::uuid
               AND is_primary = TRUE
            RETURNING *
            """,
            (str(old["id"]), product_id),
        )

        row = cur.fetchone()

        if not row:
            raise CommerceConflict(
                "COMMERCE_MEDIA_CONFLICT",
                "Existing primary media changed concurrently",
            )

        new = dict(row)

        _write_audit(
            cur,
            entity_type="PRODUCT_MEDIA",
            entity_id=str(old["id"]),
            actor_user_id=actor_id,
            action="UPDATE",
            old_values=_audit_snapshot(
                old, _MEDIA_AUDIT_FIELDS
            ),
            new_values=_audit_snapshot(
                new, _MEDIA_AUDIT_FIELDS
            ),
        )


def create_product_media(
    product_id: str,
    actor_id: str,
    *,
    sku_id: Optional[str],
    media_type: str,
    content_type: str,
    file_size_bytes: int,
    storage_key: str,
    alt_text: Optional[str],
    display_order: int,
    is_primary: bool,
) -> dict[str, Any]:
    if is_primary and media_type != "IMAGE":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Only IMAGE media can be marked as primary",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (product_id,),
                )
                if not cur.fetchone():
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                if sku_id is not None:
                    cur.execute(
                        "SELECT product_id::text AS product_id FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                        (sku_id,),
                    )
                    sku = cur.fetchone()
                    if not sku:
                        raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                    if sku["product_id"] != product_id:
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "SKU does not belong to the specified product",
                        )

                if is_primary:
                    _clear_existing_primary_media(
                        cur,
                        product_id,
                        sku_id,
                        actor_id,
                    )

                cur.execute(
                    """
                    INSERT INTO public.commerce_product_media
                        (product_id, sku_id, media_type, content_type, file_size_bytes,
                         storage_key, alt_text, display_order, is_primary, created_by)
                    VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s::uuid)
                    RETURNING *
                    """,
                    (
                        product_id,
                        sku_id,
                        media_type,
                        content_type,
                        file_size_bytes,
                        storage_key,
                        alt_text,
                        display_order,
                        is_primary,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT_MEDIA",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="MEDIA_ADD",
                    old_values=None,
                    new_values=_audit_snapshot(row, _MEDIA_AUDIT_FIELDS),
                )
                return _serialize(row)
    finally:
        conn.close()

def update_product_media(
    product_id: str,
    media_id: str,
    actor_id: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (product_id,),
                )
                if not cur.fetchone():
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    """
                    SELECT * FROM public.commerce_product_media
                     WHERE id = %s::uuid AND product_id = %s::uuid
                       FOR UPDATE
                    """,
                    (media_id, product_id),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_MEDIA_NOT_FOUND", "Product media not found")
                current = dict(current)

                if payload.get("is_primary") is True:
                    if current["media_type"] != "IMAGE":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Only IMAGE media can be marked as primary",
                        )
                    _clear_existing_primary_media(
                        cur,
                        product_id,
                        (
                            str(current["sku_id"])
                            if current.get("sku_id") is not None
                            else None
                        ),
                        actor_id,
                        exclude_media_id=media_id,
                    )

                updates: list[str] = []
                params: list[Any] = []
                for field in ("alt_text", "display_order", "is_primary"):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")
                updates.append("updated_at = NOW()")
                params.extend([media_id, product_id])

                cur.execute(
                    f"""
                    UPDATE public.commerce_product_media
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND product_id = %s::uuid
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT_MEDIA",
                    entity_id=media_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _MEDIA_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _MEDIA_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def reorder_product_media(product_id: str, actor_id: str, media_ids: list[str]) -> list[dict[str, Any]]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (product_id,),
                )
                if not cur.fetchone():
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    """
                    SELECT *
                    FROM public.commerce_product_media
                    WHERE product_id = %s::uuid
                    ORDER BY id ASC
                    FOR UPDATE
                    """,
                    (product_id,),
                )

                existing_rows = {
                    str(row["id"]): dict(row)
                    for row in cur.fetchall()
                }

                if len(media_ids) != len(set(media_ids)):
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Duplicate media IDs are not allowed",
                    )

                for mid in media_ids:
                    if mid not in existing_rows:
                        raise CommerceNotFound(
                            "COMMERCE_MEDIA_NOT_FOUND",
                            f"Media item {mid} not found on product",
                        )

                if set(media_ids) != set(existing_rows):
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Reorder must include all media IDs belonging to the product",
                    )

                for idx, mid in enumerate(media_ids):

                    old = existing_rows[mid]

                    cur.execute(
                        """
                        UPDATE public.commerce_product_media
                           SET display_order = %s,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                           AND product_id = %s::uuid
                        RETURNING *
                        """,
                        (idx, mid, product_id),
                    )

                    row = cur.fetchone()

                    if not row:
                        raise CommerceNotFound(
                            "COMMERCE_MEDIA_NOT_FOUND",
                            f"Media item {mid} not found on product",
                        )

                    updated = dict(row)

                    _write_audit(
                        cur,
                        entity_type="PRODUCT_MEDIA",
                        entity_id=mid,
                        actor_user_id=actor_id,
                        action="MEDIA_REORDER",
                        old_values=_audit_snapshot(
                            old, _MEDIA_AUDIT_FIELDS
                        ),
                        new_values=_audit_snapshot(
                            updated, _MEDIA_AUDIT_FIELDS
                        ),
                    )

                    existing_rows[mid] = updated

                cur.execute(
                    """
                    SELECT * FROM public.commerce_product_media
                     WHERE product_id = %s::uuid
                     ORDER BY display_order ASC, created_at ASC, id ASC
                    """,
                    (product_id,),
                )
                return [_serialize(r) for r in cur.fetchall()]
    finally:
        conn.close()

def replace_product_media(
    product_id: str,
    media_id: str,
    actor_id: str,
    *,
    content_type: str,
    file_size_bytes: int,
    storage_key: str,
) -> dict[str, Any]:
    """Replace the file backing an existing product media row while preserving id, display_order, and is_primary."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (product_id,),
                )
                if not cur.fetchone():
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    """
                    SELECT * FROM public.commerce_product_media
                     WHERE id = %s::uuid AND product_id = %s::uuid
                       FOR UPDATE
                    """,
                    (media_id, product_id),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_MEDIA_NOT_FOUND", "Product media not found")
                current = dict(current)

                cur.execute(
                    """
                    UPDATE public.commerce_product_media
                       SET content_type = %s,
                           file_size_bytes = %s,
                           storage_key = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND product_id = %s::uuid
                    RETURNING *
                    """,
                    (content_type, file_size_bytes, storage_key, media_id, product_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT_MEDIA",
                    entity_id=media_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _MEDIA_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _MEDIA_AUDIT_FIELDS),
                )
                return {"old_storage_key": current["storage_key"], "media": _serialize(updated)}
    finally:
        conn.close()


def delete_product_media(product_id: str, media_id: str, actor_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (product_id,),
                )
                if not cur.fetchone():
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    """
                    DELETE FROM public.commerce_product_media
                     WHERE id = %s::uuid AND product_id = %s::uuid
                    RETURNING *
                    """,
                    (media_id, product_id),
                )
                deleted = cur.fetchone()
                if not deleted:
                    raise CommerceNotFound("COMMERCE_MEDIA_NOT_FOUND", "Product media not found")
                deleted = dict(deleted)
                if deleted.get("is_primary"):
                    cur.execute(
                        """
                        SELECT id::text AS id
                          FROM public.commerce_product_media
                         WHERE product_id = %s::uuid
                           AND media_type = 'IMAGE'
                           AND sku_id IS NOT DISTINCT FROM %s::uuid
                         ORDER BY display_order ASC, created_at ASC, id ASC
                         LIMIT 1
                           FOR UPDATE
                        """,
                        (product_id, deleted.get("sku_id")),
                    )
                    next_img = cur.fetchone()
                    if next_img:
                        cur.execute(
                            "UPDATE public.commerce_product_media SET is_primary = true, updated_at = NOW() WHERE id = %s::uuid",
                            (next_img["id"],),
                        )
                _write_audit(
                    cur,
                    entity_type="PRODUCT_MEDIA",
                    entity_id=media_id,
                    actor_user_id=actor_id,
                    action="MEDIA_DELETE",
                    old_values=_audit_snapshot(deleted, _MEDIA_AUDIT_FIELDS),
                    new_values=None,
                )
                return _serialize(deleted)
    finally:
        conn.close()

_ACTIVE_CATEGORY_TREE_CTE = """
WITH RECURSIVE active_category_tree AS (
    SELECT id
      FROM public.commerce_categories
     WHERE parent_id IS NULL
       AND deleted_at IS NULL
       AND is_active = true
    UNION ALL
    SELECT c.id
      FROM public.commerce_categories c
      JOIN active_category_tree act ON c.parent_id = act.id
     WHERE c.deleted_at IS NULL
       AND c.is_active = true
)
"""

_ELIGIBLE_LISTING_WHERE = """
l.deleted_at IS NULL
AND l.listing_status = 'ACTIVE'
AND l.mrp_paise > 0
AND l.selling_price_paise > 0
AND l.selling_price_paise <= l.mrp_paise
AND sel.deleted_at IS NULL
AND sel.status = 'ACTIVE'
AND s.deleted_at IS NULL
AND s.status = 'ACTIVE'
AND p.deleted_at IS NULL
AND p.status = 'ACTIVE'
AND p.approval_status = 'APPROVED'
AND (b.id IS NULL OR (b.deleted_at IS NULL AND b.is_active = true))
AND (
    p.owner_seller_id IS NULL
    OR EXISTS (
        SELECT 1
          FROM public.commerce_seller_brands sb
         WHERE sb.seller_id = p.owner_seller_id
           AND sb.brand_id = p.brand_id
           AND sb.status = 'APPROVED'
    )
)
AND p.category_id IN (SELECT id FROM active_category_tree)
"""


def list_eligible_listings(
    *,
    product_id: Optional[str] = None,
    sku_id: Optional[str] = None,
    listing_id: Optional[str] = None,
    cur=None,
) -> list[dict[str, Any]]:
    """Return effectively eligible customer-facing listings without mutating configured listing_status."""
    clauses = [_ELIGIBLE_LISTING_WHERE]
    params: list[Any] = []
    if product_id is not None:
        clauses.append("p.id = %s::uuid")
        params.append(product_id)
    if sku_id is not None:
        clauses.append("s.id = %s::uuid")
        params.append(sku_id)
    if listing_id is not None:
        clauses.append("l.id = %s::uuid")
        params.append(listing_id)

    sql = f"""
        {_ACTIVE_CATEGORY_TREE_CTE}
        SELECT l.*,
               p.id AS product_id,
               sel.seller_code,
               sel.display_name AS seller_display_name,
               sel.seller_type
          FROM public.commerce_seller_listings l
          JOIN public.commerce_sellers sel ON sel.id = l.seller_id
          JOIN public.commerce_skus s ON s.id = l.sku_id
          JOIN public.commerce_products p ON p.id = s.product_id
          LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
         WHERE {' AND '.join(clauses)}
         ORDER BY l.is_default_offer DESC, l.selling_price_paise ASC, l.created_at ASC
    """

    if cur is not None:
        cur.execute(sql, params)
        return [_serialize(r) for r in cur.fetchall()]

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as local_cur:
            local_cur.execute(sql, params)
            return [_serialize(r) for r in local_cur.fetchall()]
    finally:
        conn.close()


def is_listing_effectively_eligible(listing_id: str, *, cur=None) -> bool:
    """Return True only when listing and every active catalog/seller dependency are eligible."""
    return bool(list_eligible_listings(listing_id=listing_id, cur=cur))


def is_public_product_media_accessible(storage_key: str) -> bool:
    """Return True only if storage_key belongs to a product/SKU with at least one effectively eligible listing."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                {_ACTIVE_CATEGORY_TREE_CTE}
                SELECT 1
                  FROM public.commerce_product_media m
                  JOIN public.commerce_products p ON p.id = m.product_id
                  JOIN public.commerce_skus s ON s.product_id = p.id
                  JOIN public.commerce_seller_listings l ON l.sku_id = s.id
                  JOIN public.commerce_sellers sel ON sel.id = l.seller_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                 WHERE m.storage_key = %s
                   AND (m.sku_id IS NULL OR m.sku_id = s.id)
                   AND {_ELIGIBLE_LISTING_WHERE}
                 LIMIT 1
                """,
                (storage_key,),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def list_public_catalog_products(
    *,
    category_id: Optional[str] = None,
    brand_id: Optional[str] = None,
    q: Optional[str] = None,
    product_ids: Optional[list[str]] = None,
    in_stock_only: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    """Customer-facing catalog list returning only products with at least one effectively eligible listing."""
    clauses = [_ELIGIBLE_LISTING_WHERE]
    params: list[Any] = []
    if category_id:
        clauses.append("p.category_id = %s::uuid")
        params.append(category_id)
    if brand_id:
        clauses.append("p.brand_id = %s::uuid")
        params.append(brand_id)
    if product_ids is not None:
        if not product_ids:
            return {"items": [], "total": 0, "limit": limit, "offset": offset}
        clauses.append("p.id = ANY(%s::uuid[])")
        params.append(product_ids)
    if in_stock_only:
        clauses.append("GREATEST(0, COALESCE(inv.on_hand, 0) - COALESCE(inv.reserved, 0)) > 0")
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(p.name ILIKE %s OR p.slug ILIKE %s OR COALESCE(b.name, '') ILIKE %s)")
        params.extend([like, like, like])
    where_sql = " AND ".join(clauses)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                {_ACTIVE_CATEGORY_TREE_CTE}
                SELECT count(DISTINCT p.id)::int AS total
                  FROM public.commerce_seller_listings l
                  JOIN public.commerce_sellers sel ON sel.id = l.seller_id
                  JOIN public.commerce_skus s ON s.id = l.sku_id
                  JOIN public.commerce_products p ON p.id = s.product_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
                 WHERE {where_sql}
                """,
                tuple(params),
            )
            total = int(cur.fetchone()["total"])

            cur.execute(
                f"""
                {_ACTIVE_CATEGORY_TREE_CTE}
                SELECT p.id::text AS id,
                       p.slug,
                       p.name,
                       p.subtitle,
                       p.description,
                       p.product_type,
                       p.category_id::text AS category_id,
                       c.name AS category_name,
                       p.brand_id::text AS brand_id,
                       b.name AS brand_name,
                       p.is_coin_redeemable,
                       p.allowed_coin_type,
                       p.max_coin_discount_bps,
                       p.attributes_json,
                       p.details_json,
                       MIN(l.selling_price_paise)::bigint AS min_selling_price_paise,
                       MIN(l.mrp_paise)::bigint AS min_mrp_paise,
                       COALESCE(SUM(GREATEST(0, COALESCE(inv.on_hand, 0) - COALESCE(inv.reserved, 0))), 0)::int AS total_available_stock
                  FROM public.commerce_seller_listings l
                  JOIN public.commerce_sellers sel ON sel.id = l.seller_id
                  JOIN public.commerce_skus s ON s.id = l.sku_id
                  JOIN public.commerce_products p ON p.id = s.product_id
                  JOIN public.commerce_categories c ON c.id = p.category_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
                 WHERE {where_sql}
                 GROUP BY p.id, c.name, b.name
                 ORDER BY p.updated_at DESC, p.created_at DESC
                 LIMIT %s OFFSET %s
                """,
                tuple(params) + (limit, offset),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            if items:
                pids = [item["id"] for item in items]
                cur.execute(
                    """
                    SELECT id::text AS id, product_id::text AS product_id, storage_key, alt_text, display_order, is_primary
                      FROM public.commerce_product_media
                     WHERE product_id = ANY(%s::uuid[]) AND media_type = 'IMAGE'
                     ORDER BY display_order ASC, created_at ASC, id ASC
                    """,
                    (pids,),
                )
                media_by_prod: dict[str, list[dict[str, Any]]] = {}
                for m in cur.fetchall():
                    m_dict = _serialize(dict(m))
                    m_dict["url"] = f"/api/commerce/media/file/{m_dict['storage_key']}"
                    media_by_prod.setdefault(m_dict["product_id"], []).append(m_dict)
                for item in items:
                    gallery = media_by_prod.get(item["id"], [])
                    primary = next((g for g in gallery if g.get("is_primary")), gallery[0] if gallery else None)
                    item["primary_media_url"] = primary["url"] if primary else None
                    item["gallery_images"] = [g["url"] for g in gallery]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_public_catalog_product_detail(product_id_or_slug: str) -> dict[str, Any]:
    """Customer-facing product detail with ordered gallery media and active eligible SKUs."""
    import uuid as _uuid_mod

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            is_uuid = False
            try:
                _uuid_mod.UUID(product_id_or_slug)
                is_uuid = True
            except ValueError:
                is_uuid = False
            match_col = "p.id = %s::uuid" if is_uuid else "lower(p.slug) = lower(%s)"
            cur.execute(
                f"""
                {_ACTIVE_CATEGORY_TREE_CTE}
                SELECT p.id::text AS id,
                       p.slug,
                       p.name,
                       p.subtitle,
                       p.description,
                       p.product_type,
                       p.category_id::text AS category_id,
                       c.name AS category_name,
                       p.brand_id::text AS brand_id,
                       b.name AS brand_name,
                       p.is_coin_redeemable,
                       p.allowed_coin_type,
                       p.max_coin_discount_bps,
                       p.max_coin_redemption_silver,
                       p.purchase_reward_policy_json,
                       p.attributes_json,
                       p.details_json,
                       l.id::text AS listing_id,
                       l.seller_id::text AS seller_id,
                       l.mrp_paise,
                       l.selling_price_paise,
                       l.currency,
                       l.is_coin_redeemable AS listing_is_coin_redeemable,
                       l.max_coin_redemption_silver AS listing_max_coin_redemption_silver,
                       l.fulfilment_mode,
                       l.lead_time_hours,
                       s.id::text AS sku_id,
                       s.sku_code,
                       s.variant_name,
                       s.variant_attributes_json,
                       s.sku_attributes_json,
                       s.is_default,
                       GREATEST(0, COALESCE(inv.on_hand, 0) - COALESCE(inv.reserved, 0))::int AS available_stock
                  FROM public.commerce_seller_listings l
                  JOIN public.commerce_sellers sel ON sel.id = l.seller_id
                  JOIN public.commerce_skus s ON s.id = l.sku_id
                  JOIN public.commerce_products p ON p.id = s.product_id
                  JOIN public.commerce_categories c ON c.id = p.category_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
                 WHERE {match_col}
                   AND {_ELIGIBLE_LISTING_WHERE}
                 ORDER BY s.is_default DESC, s.created_at ASC
                """,
                (product_id_or_slug,),
            )
            rows = cur.fetchall()
            if not rows:
                raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found or not currently available")
            first = dict(rows[0])
            from services.commerce_coin_redemption import (
                build_product_coin_summary,
                compute_sku_gold_benefit,
                validate_currency_for_gold_redemption,
            )
            from services.wallet_service import get_active_currency_config

            curr_cfg = get_active_currency_config(cur=cur)
            curr_valid, spg, ppg, _curr_err = validate_currency_for_gold_redemption(curr_cfg)
            product = {
                "id": first["id"],
                "slug": first["slug"],
                "name": first["name"],
                "subtitle": first["subtitle"],
                "description": first["description"],
                "product_type": first["product_type"],
                "category_id": first["category_id"],
                "category_name": first["category_name"],
                "brand_id": first["brand_id"],
                "brand_name": first["brand_name"],
                "is_coin_redeemable": bool(first.get("is_coin_redeemable")),
                "allowed_coin_type": first.get("allowed_coin_type") or "BOTH",
                "max_coin_discount_bps": int(first.get("max_coin_discount_bps") or 0),
                "max_coin_redemption_silver": int(first.get("max_coin_redemption_silver") or 0),
                "purchase_reward_policy_json": first.get("purchase_reward_policy_json"),
                "attributes_json": first["attributes_json"] or {},
                "details_json": first["details_json"] or {},
            }
            resolved_attrs = _resolve_category_attributes_in_cur(
                cur, product["category_id"], include_inherited=True
            )["effective_attributes"]
            low_stock_threshold = get_low_stock_threshold_in_cur(cur)
            product["low_stock_threshold"] = low_stock_threshold
            product["configured_sections"] = build_configured_display_sections(
                resolved_attrs, product["attributes_json"], details_json=product["details_json"]
            )
            skus = []
            for r in rows:
                listing_silver = int(
                    r.get("listing_max_coin_redemption_silver")
                    or product["max_coin_redemption_silver"]
                    or 0
                )
                sku_coin_enabled = bool(product["is_coin_redeemable"]) and bool(
                    r.get("listing_is_coin_redeemable")
                )
                max_gc, benefit_paise, eff_paise = compute_sku_gold_benefit(
                    selling_price_paise=int(r["selling_price_paise"] or 0),
                    is_coin_redeemable=sku_coin_enabled,
                    allowed_coin_type=product["allowed_coin_type"],
                    max_coin_discount_bps=product["max_coin_discount_bps"],
                    max_coin_redemption_silver=listing_silver,
                    quantity=1,
                    currency_valid=curr_valid,
                    silver_per_gold=spg or 1000,
                    paise_per_gold=ppg or 100,
                )
                skus.append(
                    _serialize(
                        {
                            "sku_id": r["sku_id"],
                            "listing_id": r["listing_id"],
                            "sku_code": r["sku_code"],
                            "variant_name": r["variant_name"],
                            "variant_attributes_json": r["variant_attributes_json"] or {},
                            "sku_attributes_json": r["sku_attributes_json"] or {},
                            "configured_sku_attributes": build_configured_sku_attributes(
                                resolved_attrs,
                                r["variant_attributes_json"] or {},
                                r["sku_attributes_json"] or {},
                                product["attributes_json"],
                            ),
                            "is_default": r["is_default"],
                            "mrp_paise": r["mrp_paise"],
                            "selling_price_paise": r["selling_price_paise"],
                            "currency": r["currency"],
                            "fulfilment_mode": r["fulfilment_mode"],
                            "lead_time_hours": r["lead_time_hours"],
                            "available_stock": r["available_stock"],
                            "stock_display_status": compute_stock_display_status(
                                int(r["available_stock"] or 0), low_stock_threshold
                            ),
                            "is_coin_redeemable": sku_coin_enabled,
                            "max_coin_redemption_silver": listing_silver,
                            "max_redeemable_gold_coins": max_gc,
                            "coin_benefit_paise": benefit_paise,
                            "effective_price_paise": eff_paise,
                        }
                    )
                )
            coin_summary = build_product_coin_summary(product, skus, cfg=curr_cfg)
            product["coin_redemption"] = coin_summary
            product["coin_redemption_enabled"] = bool(
                curr_valid and coin_summary["is_coin_redeemable"] and coin_summary["max_redeemable_gold_coins"] > 0
            )
            from services.commerce_offers import list_applicable_offers_for_product_in_cur
            from services.commerce_purchase_rewards import build_product_purchase_reward_summary

            seller_ids = sorted({str(r["seller_id"]) for r in rows if r.get("seller_id")})
            product["applicable_offers"] = list_applicable_offers_for_product_in_cur(
                cur,
                product_id=str(product["id"]),
                brand_id=product.get("brand_id"),
                seller_ids=seller_ids,
            )
            reward_summary = build_product_purchase_reward_summary(product, skus, cfg=curr_cfg)
            product["purchase_reward"] = (
                reward_summary
                if reward_summary["reward_type"] in ("SILVER", "GOLD")
                and reward_summary["max_estimated_coins"] > 0
                else None
            )
            product.pop("purchase_reward_policy_json", None)
            cur.execute(
                """
                SELECT id::text AS id, product_id::text AS product_id, sku_id::text AS sku_id,
                       media_type, content_type, file_size_bytes, storage_key, alt_text,
                       display_order, is_primary
                  FROM public.commerce_product_media
                 WHERE product_id = %s::uuid
                 ORDER BY display_order ASC, created_at ASC, id ASC
                """,
                (product["id"],),
            )
            media = []
            for m in cur.fetchall():
                m_dict = _serialize(dict(m))
                m_dict["url"] = f"/api/commerce/media/file/{m_dict['storage_key']}"
                media.append(m_dict)
            return {"product": product, "skus": skus, "media": media}
    finally:
        conn.close()

def _norm_variant_combo_key(variant_attrs: dict[str, Any]) -> tuple[tuple[str, str], ...]:
    return tuple(
        sorted(
            (str(k).strip().lower(), str(v).strip().lower())
            for k, v in (variant_attrs or {}).items()
            if v is not None and str(v).strip() != ""
        )
    )


def _assert_sku_variant_combo_unique_in_cur(
    cur,
    product_id: str,
    norm_vars: dict[str, Any],
    *,
    exclude_sku_id: Optional[str] = None,
) -> None:
    target = _norm_variant_combo_key(norm_vars)
    cur.execute(
        """
        SELECT id::text AS id, variant_attributes_json
          FROM public.commerce_skus
         WHERE product_id = %s::uuid
           AND deleted_at IS NULL
        """,
        (product_id,),
    )
    for row in cur.fetchall():
        if exclude_sku_id and str(row["id"]) == str(exclude_sku_id):
            continue
        if _norm_variant_combo_key(row.get("variant_attributes_json") or {}) == target:
            raise CommerceConflict(
                "COMMERCE_DUPLICATE_SKU_VARIANT",
                "Duplicate variant combination for this product",
            )


def _validate_sku_variant_attrs_in_cur(
    cur,
    category_id: Optional[str],
    variant_attributes_json: dict[str, Any],
    *,
    allow_company_variants: bool = False,
) -> dict[str, Any]:
    effective: list[dict[str, Any]] = []
    if category_id:
        resolved = _resolve_category_attributes_in_cur(cur, category_id, include_inherited=True)
        effective = [
            a for a in resolved["effective_attributes"]
            if a["attribute_is_active"] and a.get("is_enabled", True)
        ]
    elif not allow_company_variants:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Product category is required")

    by_code = {a["code"]: a for a in effective}
    by_code_lower = {a["code"].lower(): a for a in effective}

    norm_vars: dict[str, Any] = {}
    for raw_code, val in (variant_attributes_json or {}).items():
        if val is None or val == "" or val == []:
            continue
        code_clean = str(raw_code).strip()
        spec = by_code.get(code_clean) or by_code_lower.get(
            re.sub(r"[^a-z0-9]+", "_", code_clean.lower()).strip("_")
        )
        if spec is None:
            if not allow_company_variants:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Variant attribute '{raw_code}' is not mapped or inactive for this category",
                )
            norm_key = re.sub(r"[^a-z0-9]+", "_", code_clean.lower()).strip("_")
            if not norm_key or len(norm_key) > 64:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Invalid variation type '{raw_code}'",
                )
            val_str = str(val).strip()
            if not val_str or len(val_str) > 120:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Invalid variation value for '{raw_code}'",
                )
            if norm_key in norm_vars:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Duplicate variation type '{norm_key}'",
                )
            norm_vars[norm_key] = val_str
            continue

        if not spec["is_variant_axis"]:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Attribute '{spec['code']}' is not configured as a variant axis for this category",
            )
        if allow_company_variants and spec["data_type"] in ("ENUM", "MULTI_ENUM", "TEXT"):
            val_str = str(val).strip()
            if not val_str or len(val_str) > 120:
                raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"Invalid variant value for '{spec['code']}'")
            norm_vars[spec["code"]] = val_str
            continue
        ok, norm_val, err = _validate_single_attr_value(spec, val)
        if not ok:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", err or "Invalid variant attribute value")
        norm_vars[spec["code"]] = norm_val

    for spec in effective:
        if spec["is_variant_axis"] and (spec.get("requirement_mode") == "MANDATORY" or spec["is_required"]) and spec["code"] not in norm_vars:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Missing required variant attribute '{spec['code']}'",
            )
    return norm_vars


def _assert_no_contradictory_product_sku_attrs(
    product_attrs: dict[str, Any],
    sku_attrs_list: list[dict[str, Any]],
    by_code: Optional[dict[str, dict[str, Any]]] = None,
) -> None:
    p_vals = product_attrs or {}
    for s_attrs in sku_attrs_list:
        for code, s_val in (s_attrs or {}).items():
            if s_val is None or s_val == "" or s_val == []:
                continue
            p_val = p_vals.get(code)
            if p_val is None or p_val == "" or p_val == []:
                continue
            if str(p_val).strip() != str(s_val).strip():
                label = (by_code or {}).get(code, {}).get("label") or code
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Contradictory value for '{label}': defined at both product level and SKU level. "
                    "Keep shared attributes at product level or per-variant attributes on each SKU.",
                )


def _validate_sku_extra_attrs_in_cur(
    cur,
    category_id: Optional[str],
    sku_attributes_json: dict[str, Any],
    *,
    product_attrs: Optional[dict[str, Any]] = None,
    variant_attrs: Optional[dict[str, Any]] = None,
    allow_company_variants: bool = False,
) -> dict[str, Any]:
    effective: list[dict[str, Any]] = []
    if category_id:
        resolved = _resolve_category_attributes_in_cur(cur, category_id, include_inherited=True)
        effective = [
            a for a in resolved["effective_attributes"]
            if a["attribute_is_active"] and a.get("is_enabled", True)
        ]
    by_code = {a["code"]: a for a in effective}
    merged_ctx = {**(product_attrs or {}), **(variant_attrs or {}), **(sku_attributes_json or {})}

    norm_sku: dict[str, Any] = {}
    for code, val in (sku_attributes_json or {}).items():
        if val is None or val == "" or val == []:
            continue
        spec = by_code.get(code)
        if spec is None:
            if not allow_company_variants:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Attribute '{code}' is not configured as a SKU-level attribute for this category",
                )
            norm_key = re.sub(r"[^a-z0-9]+", "_", str(code).strip().lower()).strip("_")
            if not norm_key or len(norm_key) > 64:
                raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"Invalid SKU attribute '{code}'")
            norm_sku[norm_key] = str(val).strip()
            continue
        if spec.get("is_variant_axis"):
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Variant axis '{code}' must be stored in variant_attributes_json",
            )
        if spec.get("attribute_scope") != "SKU" and not allow_company_variants:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Attribute '{code}' is not configured as a SKU-level attribute for this category",
            )
        if not evaluate_rule(spec.get("visibility_rule_json"), merged_ctx):
            continue
        ok, norm_val, err = _validate_single_attr_value(spec, val)
        if not ok:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", err or "Invalid SKU attribute value")
        norm_sku[code] = norm_val

    if allow_company_variants:
        _assert_no_contradictory_product_sku_attrs(product_attrs or {}, [norm_sku], by_code)

    for spec in effective:
        if spec.get("attribute_scope") != "SKU" or spec.get("is_variant_axis"):
            continue
        if not evaluate_rule(spec.get("visibility_rule_json"), merged_ctx):
            continue
        req_mode = spec.get("requirement_mode") or ("MANDATORY" if spec["is_required"] else "OPTIONAL")
        must_require = req_mode == "MANDATORY" or (
            req_mode == "CONDITIONAL" and evaluate_rule(spec.get("required_rule_json"), merged_ctx)
        )
        if must_require and spec["code"] not in norm_sku:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Missing required SKU attribute '{spec['code']}'",
            )
    return norm_sku

def _map_sku_unique_violation(exc: psycopg2.errors.UniqueViolation) -> CommerceConflict:
    constraint = getattr(getattr(exc, "diag", None), "constraint_name", "") or ""
    if "barcode" in constraint:
        return CommerceConflict("COMMERCE_DUPLICATE_BARCODE", "SKU barcode already exists")
    if "variant_combo" in constraint:
        return CommerceConflict(
            "COMMERCE_DUPLICATE_SKU_VARIANT",
            "Duplicate variant combination for this product",
        )
    return CommerceConflict("COMMERCE_DUPLICATE_SKU", "SKU code already exists")

def list_skus(
    product_id: str,
    *,
    q: Optional[str] = None,
    status: Optional[str] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = ["product_id = %s::uuid"]
    params: list[Any] = [product_id]
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if status is not None:
        clauses.append("status = %s")
        params.append(status)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(sku_code ILIKE %s OR variant_name ILIKE %s OR barcode ILIKE %s)")
        params.extend([like, like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT 1 FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL",
                (product_id,),
            )
            if not cur.fetchone():
                raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_skus {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_skus
                 {where_sql}
                 ORDER BY is_default DESC, created_at ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_sku(sku_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_skus WHERE id = %s::uuid {deleted_clause}",
                (sku_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
            return _serialize(row)
    finally:
        conn.close()

def create_sku(
    product_id: str,
    actor_id: str,
    payload: dict[str, Any],
    *,
    allow_company_variants: bool = False,
) -> dict[str, Any]:
    status = payload.get("status", "DRAFT")
    is_default = bool(payload.get("is_default", False))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_products
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (product_id,),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                product = dict(product)
                product_cat_id = str(product["category_id"]) if product.get("category_id") else None
                if status == "ACTIVE":
                    if product["status"] == "ARCHIVED":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Cannot activate SKU for an archived product",
                        )
                    if not product_cat_id:
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Cannot activate SKU before the product category is resolved",
                        )
                    _lock_and_check_category_and_brand(
                        cur,
                        category_id=product_cat_id,
                        brand_id=str(product["brand_id"]) if product.get("brand_id") else None,
                        require_active=True,
                    )

                norm_vars = _validate_sku_variant_attrs_in_cur(
                    cur,
                    product_cat_id,
                    payload.get("variant_attributes_json") or {},
                    allow_company_variants=allow_company_variants,
                )
                _assert_sku_variant_combo_unique_in_cur(cur, product_id, norm_vars)
                if product_cat_id or allow_company_variants:
                    norm_sku_attrs = _validate_sku_extra_attrs_in_cur(
                        cur,
                        product_cat_id,
                        payload.get("sku_attributes_json") or {},
                        product_attrs=product.get("attributes_json") or {},
                        variant_attrs=norm_vars,
                        allow_company_variants=allow_company_variants,
                    )
                else:
                    norm_sku_attrs = {}

                if is_default:
                    _clear_existing_default_skus(cur, product_id, actor_id)

                dims = payload.get("dimensions_json")
                cur.execute(
                    """
                    INSERT INTO public.commerce_skus
                        (product_id, sku_code, barcode, variant_name, variant_attributes_json,
                         sku_attributes_json, weight_grams, dimensions_json, is_default, status, created_by, updated_by)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        product_id,
                        payload["sku_code"],
                        payload.get("barcode"),
                        payload.get("variant_name"),
                        Json(norm_vars),
                        Json(norm_sku_attrs),
                        payload.get("weight_grams"),
                        Json(dims) if dims is not None else None,
                        is_default,
                        status,
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SKU",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _SKU_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.errors.UniqueViolation as exc:
        raise _map_sku_unique_violation(exc) from exc
    finally:
        conn.close()


def _clear_existing_default_skus(
    cur,
    product_id: str,
    actor_id: str,
) -> None:
    """
    Clear existing default SKUs with version control
    and individual audit records.

    Runs inside the caller's database transaction.
    """

    cur.execute(
        """
        SELECT *
        FROM public.commerce_skus
        WHERE product_id = %s::uuid
          AND is_default = TRUE
          AND deleted_at IS NULL
        ORDER BY id
        FOR UPDATE
        """,
        (product_id,),
    )

    existing_defaults = [
        dict(row) for row in cur.fetchall()
    ]

    for old in existing_defaults:

        cur.execute(
            """
            UPDATE public.commerce_skus
               SET is_default = FALSE,
                   updated_by = %s::uuid,
                   version = version + 1,
                   updated_at = NOW()
             WHERE id = %s::uuid
               AND version = %s
               AND is_default = TRUE
               AND deleted_at IS NULL
            RETURNING *
            """,
            (
                actor_id,
                str(old["id"]),
                old["version"],
            ),
        )

        row = cur.fetchone()

        if not row:
            raise CommerceConflict(
                "COMMERCE_VERSION_CONFLICT",
                "Existing default SKU changed concurrently",
            )

        new = dict(row)

        _write_audit(
            cur,
            entity_type="SKU",
            entity_id=str(old["id"]),
            actor_user_id=actor_id,
            action="UPDATE",
            old_values=_audit_snapshot(
                old, _SKU_AUDIT_FIELDS
            ),
            new_values=_audit_snapshot(
                new, _SKU_AUDIT_FIELDS
            ),
        )


def update_sku(
    sku_id: str,
    actor_id: str,
    payload: dict[str, Any],
    *,
    allow_company_variants: bool = False,
) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT product_id::text AS product_id FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL",
                    (sku_id,),
                )
                pre = cur.fetchone()
                if not pre:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                cur.execute(
                    "SELECT category_id::text AS category_id, attributes_json FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["product_id"],),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    """
                    SELECT * FROM public.commerce_skus
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (sku_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                product_cat_id = product["category_id"] if product.get("category_id") else None
                raw_vars = (
                    payload["variant_attributes_json"]
                    if "variant_attributes_json" in payload
                    else (current.get("variant_attributes_json") or {})
                )
                norm_vars = _validate_sku_variant_attrs_in_cur(
                    cur,
                    product_cat_id,
                    raw_vars,
                    allow_company_variants=allow_company_variants,
                )
                if "variant_attributes_json" in payload:
                    _assert_sku_variant_combo_unique_in_cur(
                        cur,
                        str(current["product_id"]),
                        norm_vars,
                        exclude_sku_id=sku_id,
                    )

                if payload.get("is_default") is True and not current["is_default"]:
                    _clear_existing_default_skus(cur, str(current["product_id"]), actor_id)

                updates: list[str] = []
                params: list[Any] = []
                for field in ("sku_code", "barcode", "variant_name", "weight_grams", "is_default"):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if "variant_attributes_json" in payload:
                    updates.append("variant_attributes_json = %s")
                    params.append(Json(norm_vars))
                if "sku_attributes_json" in payload and (product_cat_id or allow_company_variants):
                    norm_sku_attrs = _validate_sku_extra_attrs_in_cur(
                        cur,
                        str(product_cat_id) if product_cat_id else None,
                        payload["sku_attributes_json"] or {},
                        product_attrs=product.get("attributes_json") or {},
                        variant_attrs=norm_vars if "variant_attributes_json" in payload else (current.get("variant_attributes_json") or {}),
                        allow_company_variants=allow_company_variants,
                    )
                    updates.append("sku_attributes_json = %s")
                    params.append(Json(norm_sku_attrs))
                if "dimensions_json" in payload:
                    updates.append("dimensions_json = %s")
                    params.append(Json(payload["dimensions_json"]) if payload["dimensions_json"] is not None else None)

                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, sku_id, expected_version])

                cur.execute(
                    f"""
                    UPDATE public.commerce_skus
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SKU",
                    entity_id=sku_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _SKU_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _SKU_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.errors.UniqueViolation as exc:
        raise _map_sku_unique_violation(exc) from exc
    finally:
        conn.close()

def set_sku_status(
    sku_id: str,
    actor_id: str,
    *,
    status: str,
    expected_version: int,
) -> dict[str, Any]:
    if status == "ARCHIVED":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Use DELETE /skus/{sku_id} to archive a SKU",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if status == "ACTIVE":
                    cur.execute(
                        """
                        SELECT
                            p.category_id::text AS category_id,
                            p.brand_id::text AS brand_id,
                            p.status
                        FROM public.commerce_products p
                        JOIN public.commerce_skus s
                          ON s.product_id = p.id
                        WHERE s.id = %s::uuid
                          AND s.deleted_at IS NULL
                          AND p.deleted_at IS NULL
                        FOR UPDATE OF p
                        """,
                        (sku_id,),
                    )
                    product = cur.fetchone()

                cur.execute(
                    """
                    SELECT * FROM public.commerce_skus
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (sku_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived SKU cannot change status",
                    )

                if status == "ACTIVE":
                    if not product or product["status"] == "ARCHIVED":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Cannot activate SKU for an archived or missing product",
                        )
                    _lock_and_check_category_and_brand(
                        cur,
                        category_id=product["category_id"],
                        brand_id=product.get("brand_id"),
                        require_active=True,
                    )
                    _validate_sku_variant_attrs_in_cur(
                        cur, product["category_id"], current.get("variant_attributes_json") or {}
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_skus
                       SET status = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (status, actor_id, sku_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SKU",
                    entity_id=sku_id,
                    actor_user_id=actor_id,
                    action="STATUS_CHANGE",
                    old_values=_audit_snapshot(current, _SKU_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _SKU_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_sku(sku_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_skus
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (sku_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_seller_listings
                     WHERE sku_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (sku_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_SKU_IN_USE",
                        "Cannot delete SKU while active seller listings exist",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_skus
                       SET status = 'ARCHIVED',
                           is_default = FALSE,
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, sku_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SKU",
                    entity_id=sku_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _SKU_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _SKU_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def list_brands(
    *,
    q: Optional[str] = None,
    is_active: Optional[bool] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if is_active is not None:
        clauses.append("is_active = %s")
        params.append(is_active)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(name ILIKE %s OR slug ILIKE %s)")
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_brands {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_brands
                 {where_sql}
                 ORDER BY name ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_brand(brand_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_brands WHERE id = %s::uuid {deleted_clause}",
                (brand_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_BRAND_NOT_FOUND", "Brand not found")
            return _serialize(row)
    finally:
        conn.close()

def create_brand(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    name = payload["name"]
    slug = payload.get("slug") or slugify_name(name)

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.commerce_brands
                        (slug, name, description, logo_key, is_active, created_by, updated_by)
                    VALUES (%s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        slug,
                        name,
                        payload.get("description"),
                        payload.get("logo_key"),
                        payload.get("is_active", True),
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="BRAND",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _BRAND_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.IntegrityError as exc:
        raise _map_unique_violation(exc, "Brand", "COMMERCE_DUPLICATE_BRAND") from exc
    finally:
        conn.close()

def update_brand(brand_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_brands
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (brand_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_BRAND_NOT_FOUND", "Brand not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                updates: list[str] = []
                params: list[Any] = []
                for field in ("name", "slug", "description", "logo_key", "is_active"):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, brand_id, expected_version])

                cur.execute(
                    f"""
                    UPDATE public.commerce_brands
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="BRAND",
                    entity_id=brand_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _BRAND_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _BRAND_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.IntegrityError as exc:
        raise _map_unique_violation(exc, "Brand", "COMMERCE_DUPLICATE_BRAND") from exc
    finally:
        conn.close()

def set_brand_status(
    brand_id: str,
    actor_id: str,
    *,
    is_active: bool,
    expected_version: int,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_brands
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (brand_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_BRAND_NOT_FOUND", "Brand not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                cur.execute(
                    """
                    UPDATE public.commerce_brands
                       SET is_active = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (is_active, actor_id, brand_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="BRAND",
                    entity_id=brand_id,
                    actor_user_id=actor_id,
                    action="ACTIVATE" if is_active else "DEACTIVATE",
                    old_values=_audit_snapshot(current, _BRAND_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _BRAND_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_brand(brand_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_brands
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (brand_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_BRAND_NOT_FOUND", "Brand not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_products
                     WHERE brand_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (brand_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_BRAND_IN_USE",
                        "Cannot delete brand referenced by active products",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_brands
                       SET is_active = FALSE,
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, brand_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="BRAND",
                    entity_id=brand_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _BRAND_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _BRAND_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def list_audit_logs(
    *,
    entity_type: Optional[str] = None,
    entity_id: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> list[dict[str, Any]]:
    clauses: list[str] = []
    params: list[Any] = []
    if entity_type:
        clauses.append("entity_type = %s")
        params.append(entity_type)
    if entity_id:
        clauses.append("entity_id = %s::uuid")
        params.append(entity_id)
    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_catalog_audit_log
                 {where_sql}
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            return [_serialize(r) for r in cur.fetchall()]
    finally:
        conn.close()

def list_attributes(
    *,
    q: Optional[str] = None,
    data_type: Optional[str] = None,
    is_active: Optional[bool] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if data_type is not None:
        clauses.append("data_type = %s")
        params.append(data_type)
    if is_active is not None:
        clauses.append("is_active = %s")
        params.append(is_active)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(code ILIKE %s OR label ILIKE %s)")
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT COUNT(*)::int AS total FROM public.commerce_attribute_definitions {where_sql}",
                params,
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_attribute_definitions
                 {where_sql}
                 ORDER BY code ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_attribute(attribute_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_attribute_definitions WHERE id = %s::uuid {deleted_clause}",
                (attribute_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_ATTRIBUTE_NOT_FOUND", "Attribute definition not found")
            return _serialize(row)
    finally:
        conn.close()

def create_attribute(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.commerce_attribute_definitions
                        (code, label, data_type, unit, options_json, validation_rules_json,
                         default_display_section, is_active, created_by, updated_by)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        payload["code"],
                        payload["label"],
                        payload["data_type"],
                        payload.get("unit"),
                        Json(payload.get("options_json", [])),
                        Json(payload.get("validation_rules_json") or {}),
                        payload.get("default_display_section") or "SPECIFICATIONS",
                        payload.get("is_active", True),
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="ATTRIBUTE",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _ATTRIBUTE_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.IntegrityError as exc:
        raise CommerceConflict("COMMERCE_DUPLICATE_ATTRIBUTE", "Attribute code already exists") from exc
    finally:
        conn.close()

def update_attribute(attribute_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_attribute_definitions
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (attribute_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_ATTRIBUTE_NOT_FOUND", "Attribute definition not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                new_data_type = payload.get("data_type", current["data_type"])
                new_unit = payload["unit"] if "unit" in payload else current.get("unit")
                new_options = payload["options_json"] if "options_json" in payload else list(current.get("options_json") or [])

                try:
                    _validate_attr_shape(new_data_type, new_unit, new_options)
                except ValueError as exc:
                    raise CommerceValidationError("COMMERCE_ATTRIBUTE_CONFIG_CONFLICT", str(exc)) from exc

                if new_data_type != current["data_type"]:
                    cur.execute(
                        "SELECT 1 FROM public.commerce_category_attributes WHERE attribute_id = %s::uuid LIMIT 1",
                        (attribute_id,),
                    )
                    if cur.fetchone():
                        raise CommerceConflict(
                            "COMMERCE_ATTRIBUTE_IN_USE",
                            "Cannot change data_type of an attribute mapped to categories",
                        )

                if "options_json" in payload and current["data_type"] in ("ENUM", "MULTI_ENUM"):
                    removed_opts = set(current.get("options_json") or []) - set(new_options)
                    if removed_opts:
                        # Lock order: Products -> SKUs (consistent with product/SKU/listing operations)
                        cur.execute(
                            """
                            SELECT p.id::text AS id, p.attributes_json
                              FROM public.commerce_products p
                             WHERE p.deleted_at IS NULL
                               AND p.status = 'ACTIVE'
                               AND p.attributes_json ? %s
                             ORDER BY p.id ASC
                               FOR UPDATE OF p
                            """,
                            (current["code"],),
                        )
                        for aprod in cur.fetchall():
                            val = (aprod.get("attributes_json") or {}).get(current["code"])
                            if isinstance(val, list):
                                bad = [x for x in val if x in removed_opts]
                                if bad:
                                    raise CommerceConflict(
                                        "COMMERCE_ATTRIBUTE_IN_USE",
                                        f"Cannot remove option {bad[0]!r} used by active product {aprod['id']}",
                                    )
                            elif val in removed_opts:
                                raise CommerceConflict(
                                    "COMMERCE_ATTRIBUTE_IN_USE",
                                    f"Cannot remove option {val!r} used by active product {aprod['id']}",
                                )
                        cur.execute(
                            """
                            SELECT s.id::text AS id, s.variant_attributes_json
                              FROM public.commerce_skus s
                             WHERE s.deleted_at IS NULL
                               AND s.variant_attributes_json ? %s
                             ORDER BY s.id ASC
                               FOR UPDATE OF s
                            """,
                            (current["code"],),
                        )
                        for asku in cur.fetchall():
                            val = (asku.get("variant_attributes_json") or {}).get(current["code"])
                            if val in removed_opts:
                                raise CommerceConflict(
                                    "COMMERCE_ATTRIBUTE_IN_USE",
                                    f"Cannot remove option {val!r} used by SKU {asku['id']}",
                                )

                updates: list[str] = []
                params: list[Any] = []
                for field in ("label", "data_type", "unit", "default_display_section", "is_active"):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if "options_json" in payload:
                    updates.append("options_json = %s")
                    params.append(Json(payload["options_json"]))
                if "validation_rules_json" in payload:
                    updates.append("validation_rules_json = %s")
                    params.append(Json(payload["validation_rules_json"] or {}))
                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, attribute_id, expected_version])

                cur.execute(
                    f"""
                    UPDATE public.commerce_attribute_definitions
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="ATTRIBUTE",
                    entity_id=attribute_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _ATTRIBUTE_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _ATTRIBUTE_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def set_attribute_status(
    attribute_id: str,
    actor_id: str,
    *,
    is_active: bool,
    expected_version: int,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_attribute_definitions
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (attribute_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_ATTRIBUTE_NOT_FOUND", "Attribute definition not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                cur.execute(
                    """
                    UPDATE public.commerce_attribute_definitions
                       SET is_active = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (is_active, actor_id, attribute_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="ATTRIBUTE",
                    entity_id=attribute_id,
                    actor_user_id=actor_id,
                    action="ACTIVATE" if is_active else "DEACTIVATE",
                    old_values=_audit_snapshot(current, _ATTRIBUTE_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _ATTRIBUTE_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_attribute(attribute_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_attribute_definitions
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (attribute_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_ATTRIBUTE_NOT_FOUND", "Attribute definition not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )


                cur.execute(
                    """
                    SELECT 1
                      FROM public.commerce_category_attributes ca
                      JOIN public.commerce_categories c ON c.id = ca.category_id
                     WHERE ca.attribute_id = %s::uuid AND c.deleted_at IS NULL
                     LIMIT 1
                    """,
                    (attribute_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_ATTRIBUTE_IN_USE",
                        "Cannot delete attribute while mapped to active categories",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_attribute_definitions
                       SET is_active = FALSE,
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, attribute_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="ATTRIBUTE",
                    entity_id=attribute_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _ATTRIBUTE_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _ATTRIBUTE_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def _fetch_descendant_ids(cur, category_id: str) -> list[str]:
    cur.execute(
        """
        WITH RECURSIVE descendants AS (
            SELECT id FROM public.commerce_categories
             WHERE parent_id = %s::uuid AND deleted_at IS NULL
            UNION ALL
            SELECT c.id FROM public.commerce_categories c
              JOIN descendants d ON c.parent_id = d.id
             WHERE c.deleted_at IS NULL
        )
        SELECT id::text AS id FROM descendants
        """,
        (category_id,),
    )
    return [r["id"] for r in cur.fetchall()]

def _assert_no_inheritance_conflict(
    parent_item: dict[str, Any], child_item: dict[str, Any], code: str
) -> None:
    if parent_item["is_required"] and not child_item["is_required"]:
        raise CommerceConflict(
            "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT",
            f"Attribute '{code}' cannot have is_required=false under an ancestor with is_required=true",
        )
    if bool(parent_item["is_variant_axis"]) != bool(child_item["is_variant_axis"]):
        raise CommerceConflict(
            "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT",
            f"Attribute '{code}' cannot change variant_axis relative to ancestor/descendant mapping",
        )

def _fetch_ancestor_chain_ids(cur, category_id: str) -> list[str]:
    """Return [root_id, ..., parent_id, category_id] for a non-deleted category."""
    cur.execute(
        """
        WITH RECURSIVE chain AS (
            SELECT id, parent_id, 0 AS depth
              FROM public.commerce_categories
             WHERE id = %s::uuid AND deleted_at IS NULL
            UNION ALL
            SELECT c.id, c.parent_id, ch.depth + 1
              FROM public.commerce_categories c
              JOIN chain ch ON c.id = ch.parent_id
             WHERE c.deleted_at IS NULL
        )
        SELECT id::text AS id FROM chain ORDER BY depth DESC
        """,
        (category_id,),
    )
    return [r["id"] for r in cur.fetchall()]

def _fetch_mappings_for_categories(cur, category_ids: list[str]) -> list[dict[str, Any]]:
    if not category_ids:
        return []
    cur.execute(
        """
        SELECT ca.id::text AS mapping_id,
               ca.category_id::text AS category_id,
               ca.attribute_id::text AS attribute_id,
               ca.is_required,
               ca.is_filterable,
               ca.is_variant_axis,
               ca.display_order,
               ca.attribute_scope,
               ca.requirement_mode,
               ca.display_section,
               ca.is_enabled,
               ca.visibility_rule_json,
               ca.required_rule_json,
               ad.code,
               ad.label,
               ad.data_type,
               ad.unit,
               ad.options_json,
               ad.validation_rules_json,
               ad.default_display_section,
               ad.is_active AS attribute_is_active
          FROM public.commerce_category_attributes ca
          JOIN public.commerce_attribute_definitions ad
            ON ad.id = ca.attribute_id
         WHERE ca.category_id = ANY(%s::uuid[])
           AND ad.deleted_at IS NULL
         ORDER BY ca.display_order ASC, ad.code ASC
        """,
        (category_ids,),
    )
    return [_serialize(dict(r)) for r in cur.fetchall()]

def _resolve_category_attributes_in_cur(
    cur,
    category_id: str,
    *,
    include_inherited: bool = True,
) -> dict[str, Any]:
    chain_ids = _fetch_ancestor_chain_ids(cur, category_id)
    if not chain_ids:
        raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")

    rows = _fetch_mappings_for_categories(cur, chain_ids if include_inherited else [category_id])
    depth_by_cat = {cid: idx for idx, cid in enumerate(chain_ids)}
    rows.sort(key=lambda r: (depth_by_cat.get(r["category_id"], 0), r["display_order"], r["code"]))

    direct: list[dict[str, Any]] = []
    inherited: list[dict[str, Any]] = []
    effective_by_attr: dict[str, dict[str, Any]] = {}

    for row in rows:
        is_inh = row["category_id"] != category_id
        entry = {
            **row,
            "source_category_id": row["category_id"],
            "is_inherited": is_inh,
        }
        if is_inh:
            inherited.append(entry)
        else:
            direct.append(entry)

        aid = row["attribute_id"]
        if aid not in effective_by_attr:
            effective_by_attr[aid] = dict(entry)
        else:
            prev = effective_by_attr[aid]
            effective_by_attr[aid] = {
                **entry,
                "is_required": bool(prev["is_required"] or entry["is_required"]),
                "is_inherited": False,
                "inherited_from_category_id": prev["source_category_id"],
            }

    effective = sorted(
        effective_by_attr.values(),
        key=lambda r: (r["display_order"], r["code"]),
    )
    return {
        "category_id": category_id,
        "direct_attributes": direct,
        "inherited_attributes": inherited,
        "effective_attributes": effective,
    }

def get_category_attributes(category_id: str, *, include_inherited: bool = True) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            return _resolve_category_attributes_in_cur(
                cur, category_id, include_inherited=include_inherited
            )
    finally:
        conn.close()

def set_category_attributes(
    category_id: str,
    actor_id: str,
    *,
    expected_version: int,
    attributes: list[dict[str, Any]],
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_categories
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (category_id,),
                )
                category = cur.fetchone()
                if not category:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
                category = dict(category)
                if int(category["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {category['version']}",
                    )

                chain_ids = _fetch_ancestor_chain_ids(cur, category_id)
                ancestor_ids = [cid for cid in chain_ids if cid != category_id]
                ancestor_rows = _fetch_mappings_for_categories(cur, ancestor_ids)
                ancestor_by_attr: dict[str, dict[str, Any]] = {}
                for ar in ancestor_rows:
                    aid = ar["attribute_id"]
                    if aid not in ancestor_by_attr:
                        ancestor_by_attr[aid] = dict(ar)
                    else:
                        ancestor_by_attr[aid]["is_required"] = bool(
                            ancestor_by_attr[aid]["is_required"] or ar["is_required"]
                        )

                attr_ids = sorted({str(item["attribute_id"]) for item in attributes})
                attr_defs: dict[str, dict[str, Any]] = {}
                if attr_ids:
                    cur.execute(
                        """
                        SELECT * FROM public.commerce_attribute_definitions
                         WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL
                         ORDER BY id ASC
                           FOR UPDATE
                        """,
                        (attr_ids,),
                    )
                    for row in cur.fetchall():
                        attr_defs[str(row["id"])] = dict(row)

                descendant_ids = _fetch_descendant_ids(cur, category_id)
                descendant_rows = _fetch_mappings_for_categories(cur, descendant_ids)

                for item in attributes:
                    aid = str(item["attribute_id"])
                    ad = attr_defs.get(aid)
                    if not ad:
                        raise CommerceNotFound(
                            "COMMERCE_ATTRIBUTE_NOT_FOUND",
                            f"Attribute definition not found: {aid}",
                        )
                    if not ad["is_active"]:
                        raise CommerceValidationError(
                            "COMMERCE_ATTRIBUTE_CONFIG_CONFLICT",
                            f"Cannot map inactive attribute '{ad['code']}'",
                        )
                    if item["is_variant_axis"] and ad["data_type"] in ("BOOLEAN", "MULTI_ENUM", "TEXTAREA", "LIST"):
                        raise CommerceValidationError(
                            "COMMERCE_ATTRIBUTE_CONFIG_CONFLICT",
                            f"Attribute '{ad['code']}' of type {ad['data_type']} cannot be a variant axis",
                        )
                    for rule_key in ("visibility_rule_json", "required_rule_json"):
                        rule_val = item.get(rule_key)
                        if rule_val is not None:
                            try:
                                validate_rule_ast(rule_val)
                            except ValueError as exc:
                                raise CommerceValidationError(
                                    "COMMERCE_VALIDATION_ERROR",
                                    f"Invalid {rule_key} on '{ad['code']}': {exc}",
                                ) from exc
                    anc = ancestor_by_attr.get(aid)
                    if anc is not None:
                        _assert_no_inheritance_conflict(anc, item, ad["code"])
                    for desc in descendant_rows:
                        if desc["attribute_id"] == aid:
                            _assert_no_inheritance_conflict(item, desc, ad["code"])

                old_direct = _fetch_mappings_for_categories(cur, [category_id])
                old_snapshot = {
                    "attributes": [
                        {
                            "attribute_id": r["attribute_id"],
                            "is_required": r["is_required"],
                            "is_filterable": r["is_filterable"],
                            "is_variant_axis": r["is_variant_axis"],
                            "display_order": r["display_order"],
                        }
                        for r in old_direct
                    ]
                }

                cur.execute(
                    "DELETE FROM public.commerce_category_attributes WHERE category_id = %s::uuid",
                    (category_id,),
                )
                for item in attributes:
                    ad = attr_defs[str(item["attribute_id"])]
                    scope = "SKU" if item["is_variant_axis"] else (item.get("attribute_scope") or "PRODUCT")
                    req_mode = item.get("requirement_mode") or ("MANDATORY" if item["is_required"] else "OPTIONAL")
                    is_req_bool = req_mode == "MANDATORY"
                    disp_sec = item.get("display_section") or ad.get("default_display_section") or "SPECIFICATIONS"
                    vis_rule = item.get("visibility_rule_json")
                    req_rule = item.get("required_rule_json")
                    cur.execute(
                        """
                        INSERT INTO public.commerce_category_attributes
                            (category_id, attribute_id, is_required, is_filterable,
                             is_variant_axis, display_order, attribute_scope, requirement_mode,
                             display_section, is_enabled, visibility_rule_json, required_rule_json,
                             created_by, updated_by)
                        VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                        """,
                        (
                            category_id,
                            str(item["attribute_id"]),
                            is_req_bool,
                            item["is_filterable"],
                            item["is_variant_axis"],
                            item["display_order"],
                            scope,
                            req_mode,
                            disp_sec,
                            item.get("is_enabled", True),
                            Json(vis_rule) if vis_rule is not None else None,
                            Json(req_rule) if req_rule is not None else None,
                            actor_id,
                            actor_id,
                        ),
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_categories
                       SET version = version + 1,
                           updated_by = %s::uuid,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    """,
                    (actor_id, category_id, expected_version),
                )

                new_snapshot = {
                    "attributes": [
                        {
                            "attribute_id": str(item["attribute_id"]),
                            "is_required": item["is_required"],
                            "is_filterable": item["is_filterable"],
                            "is_variant_axis": item["is_variant_axis"],
                            "display_order": item["display_order"],
                        }
                        for item in attributes
                    ]
                }
                _write_audit(
                    cur,
                    entity_type="CATEGORY_ATTRIBUTE",
                    entity_id=category_id,
                    actor_user_id=actor_id,
                    action="MAP_SET",
                    old_values=old_snapshot,
                    new_values=new_snapshot,
                )
                # Ensure no existing ACTIVE product in this category subtree becomes invalid.
                subtree_ids = [category_id, *descendant_ids]
                cur.execute(
                    """
                    SELECT id::text AS id, category_id::text AS category_id, attributes_json
                      FROM public.commerce_products
                     WHERE category_id = ANY(%s::uuid[])
                       AND (status = 'ACTIVE' OR approval_status IN ('APPROVED', 'SUBMITTED'))
                       AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (subtree_ids,),
                )
                for aprod in cur.fetchall():
                    try:
                        _validate_product_attrs_in_cur(
                            cur, aprod["category_id"], aprod.get("attributes_json") or {}
                        )
                    except CommerceValidationError as exc:
                        raise CommerceConflict(
                            "COMMERCE_ATTRIBUTE_IN_USE",
                            f"Category attribute change invalidates active product {aprod['id']}: {exc.message}",
                        ) from exc

                cur.execute(
                    """
                    SELECT s.id::text AS id, p.category_id::text AS category_id, s.variant_attributes_json
                      FROM public.commerce_skus s
                      JOIN public.commerce_products p ON p.id = s.product_id
                     WHERE p.category_id = ANY(%s::uuid[])
                       AND p.deleted_at IS NULL
                       AND s.deleted_at IS NULL
                       FOR UPDATE OF s
                    """,
                    (subtree_ids,),
                )
                for asku in cur.fetchall():
                    try:
                        _validate_sku_variant_attrs_in_cur(
                            cur, asku["category_id"], asku.get("variant_attributes_json") or {}
                        )
                    except CommerceValidationError as exc:
                        raise CommerceConflict(
                            "COMMERCE_ATTRIBUTE_IN_USE",
                            f"Category attribute change invalidates SKU {asku['id']}: {exc.message}",
                        ) from exc

                result = _resolve_category_attributes_in_cur(cur, category_id, include_inherited=True)
                result["category_version"] = expected_version + 1
                return result
    finally:
        conn.close()

def _validate_single_attr_value(spec: dict[str, Any], value: Any) -> tuple[bool, Any, Optional[str]]:
    return validate_catalog_attr_value(
        spec["data_type"],
        spec["code"],
        value,
        list(spec.get("options_json") or []),
        validation_rules=spec.get("validation_rules_json") or {},
    )

def validate_category_attribute_values(
    category_id: str,
    *,
    attributes: dict[str, Any],
    variant_attributes: dict[str, Any],
) -> dict[str, Any]:
    resolved = get_category_attributes(category_id, include_inherited=True)
    effective = [a for a in resolved["effective_attributes"] if a["attribute_is_active"]]
    by_code = {a["code"]: a for a in effective}

    errors: list[str] = []
    norm_attrs: dict[str, Any] = {}
    norm_vars: dict[str, Any] = {}

    for code, val in attributes.items():
        spec = by_code.get(code)
        if spec is None:
            errors.append(f"Unknown or unmapped attribute '{code}'")
            continue
        if spec["is_variant_axis"]:
            errors.append(f"Variant-axis attribute '{code}' must be supplied in variant_attributes")
            continue
        ok, norm_val, err = _validate_single_attr_value(spec, val)
        if not ok:
            errors.append(err)
        else:
            norm_attrs[code] = norm_val

    for code, val in variant_attributes.items():
        spec = by_code.get(code)
        if spec is None:
            errors.append(f"Unknown or unmapped variant attribute '{code}'")
            continue
        if not spec["is_variant_axis"]:
            errors.append(f"Attribute '{code}' is not configured as a variant axis for this category")
            continue
        ok, norm_val, err = _validate_single_attr_value(spec, val)
        if not ok:
            errors.append(err)
        else:
            norm_vars[code] = norm_val

    for spec in effective:
        code = spec["code"]
        if not spec["is_required"]:
            continue
        if spec["is_variant_axis"]:
            if code not in variant_attributes:
                errors.append(f"Missing required variant attribute '{code}'")
        elif code not in attributes:
            errors.append(f"Missing required attribute '{code}'")

    return {
        "valid": len(errors) == 0,
        "errors": errors,
        "normalized_attributes": norm_attrs,
        "normalized_variant_attributes": norm_vars,
    }

def _validate_product_attrs_in_cur(
    cur,
    category_id: str,
    attributes_json: dict[str, Any],
    *,
    sku_attrs_list: Optional[list[dict[str, Any]]] = None,
    allow_defer_mandatory_to_skus: bool = False,
) -> dict[str, Any]:
    resolved = _resolve_category_attributes_in_cur(cur, category_id, include_inherited=True)
    effective = [
        a for a in resolved["effective_attributes"]
        if a["attribute_is_active"] and a.get("is_enabled", True)
    ]
    by_code = {a["code"]: a for a in effective}
    raw_vals = attributes_json or {}

    norm_attrs: dict[str, Any] = {}
    for code, val in raw_vals.items():
        if val is None or val == "" or val == []:
            continue
        spec = by_code.get(code)
        if spec is None:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"Attribute '{code}' is not mapped or inactive for this category",
            )
        if spec["is_variant_axis"] or (spec.get("attribute_scope") or "PRODUCT") == "SKU":
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                f"SKU-level attribute '{code}' cannot be stored on product master",
            )
        if not evaluate_rule(spec.get("visibility_rule_json"), raw_vals):
            continue
        ok, norm_val, err = _validate_single_attr_value(spec, val)
        if not ok:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", err or "Invalid attribute value")
        norm_attrs[code] = norm_val

    if sku_attrs_list:
        _assert_no_contradictory_product_sku_attrs(norm_attrs, sku_attrs_list, by_code)

    for spec in effective:
        if spec["is_variant_axis"] or (spec.get("attribute_scope") or "PRODUCT") == "SKU":
            continue
        if not evaluate_rule(spec.get("visibility_rule_json"), raw_vals):
            continue
        req_mode = spec.get("requirement_mode") or ("MANDATORY" if spec["is_required"] else "OPTIONAL")
        must_require = (req_mode == "MANDATORY" and not allow_defer_mandatory_to_skus) or (
            req_mode == "CONDITIONAL" and evaluate_rule(spec.get("required_rule_json"), raw_vals)
        )
        if must_require and spec["code"] not in norm_attrs:
            all_skus_have = bool(sku_attrs_list) and all(
                (s or {}).get(spec["code"]) not in (None, "", [])
                for s in (sku_attrs_list or [])
            )
            if not all_skus_have:
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    f"Missing required category attribute '{spec['code']}'",
                )
    return norm_attrs

def _lock_and_check_category_and_brand(
    cur,
    *,
    category_id: Optional[str],
    brand_id: Optional[str],
    require_active: bool,
) -> None:
    if category_id is not None:
        cur.execute(
            """
            SELECT id, is_active FROM public.commerce_categories
             WHERE id = %s::uuid AND deleted_at IS NULL
               FOR UPDATE
            """,
            (category_id,),
        )
        cat = cur.fetchone()
        if not cat:
            raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category not found")
        if require_active and not cat["is_active"]:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Cannot activate product in an inactive category")
        if require_active:
            cur.execute(
                """
                WITH RECURSIVE anc AS (
                    SELECT id, parent_id, is_active, deleted_at
                      FROM public.commerce_categories
                     WHERE id = %s::uuid
                    UNION ALL
                    SELECT c.id, c.parent_id, c.is_active, c.deleted_at
                      FROM public.commerce_categories c
                      JOIN anc a ON c.id = a.parent_id
                )
                SELECT 1 FROM anc WHERE is_active = false OR deleted_at IS NOT NULL LIMIT 1
                """,
                (category_id,),
            )
            if cur.fetchone():
                raise CommerceValidationError(
                    "COMMERCE_VALIDATION_ERROR",
                    "Cannot activate product under an inactive ancestor category",
                )
    elif require_active:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Cannot activate product without a category")

    if brand_id is not None:
        cur.execute(
            """
            SELECT id, is_active FROM public.commerce_brands
             WHERE id = %s::uuid AND deleted_at IS NULL
               FOR UPDATE
            """,
            (brand_id,),
        )
        brand = cur.fetchone()
        if not brand:
            raise CommerceNotFound("COMMERCE_BRAND_NOT_FOUND", "Brand not found")
        if require_active and not brand["is_active"]:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Cannot activate product with an inactive brand")

def list_products(
    *,
    q: Optional[str] = None,
    category_id: Optional[str] = None,
    brand_id: Optional[str] = None,
    product_type: Optional[str] = None,
    status: Optional[str] = None,
    allowed_coin_type: Optional[str] = None,
    owner_seller_id: Optional[str] = None,
    approval_status: Optional[str] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if category_id is not None:
        clauses.append("category_id = %s::uuid")
        params.append(category_id)
    if brand_id is not None:
        clauses.append("brand_id = %s::uuid")
        params.append(brand_id)
    if product_type is not None:
        clauses.append("product_type = %s")
        params.append(product_type)
    if status is not None:
        clauses.append("status = %s")
        params.append(status)
    if allowed_coin_type is not None:
        clauses.append("allowed_coin_type = %s")
        params.append(allowed_coin_type)
    if owner_seller_id is not None:
        clauses.append("owner_seller_id = %s::uuid")
        params.append(owner_seller_id)
    if approval_status is not None:
        clauses.append("approval_status = %s")
        params.append(approval_status)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(name ILIKE %s OR slug ILIKE %s)")
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_products {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_products
                 {where_sql}
                 ORDER BY created_at DESC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_product(product_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_products WHERE id = %s::uuid {deleted_clause}",
                (product_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
            return _serialize(row)
    finally:
        conn.close()

def create_product(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    category_id = str(payload["category_id"]) if payload.get("category_id") else None
    category_request_id = str(payload["category_request_id"]) if payload.get("category_request_id") else None
    brand_id = str(payload["brand_id"]) if payload.get("brand_id") else None
    name = payload["name"]
    slug = payload.get("slug") or slugify_name(name)
    status = payload.get("status", "DRAFT")
    if not category_id and not category_request_id:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "category_id or category_request_id is required")

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                _lock_and_check_category_and_brand(
                    cur,
                    category_id=category_id,
                    brand_id=brand_id,
                    require_active=(status == "ACTIVE"),
                )
                owner_seller_id = str(payload["owner_seller_id"]) if payload.get("owner_seller_id") else None
                approval_status = payload.get("approval_status", "APPROVED")
                norm_attrs = (
                    _validate_product_attrs_in_cur(
                        cur,
                        category_id,
                        payload.get("attributes_json") or {},
                        allow_defer_mandatory_to_skus=(status == "DRAFT" and bool(owner_seller_id)),
                    )
                    if category_id
                    else {}
                )
                details_json = payload.get("details_json") or {}
                cur.execute(
                    """
                    INSERT INTO public.commerce_products
                        (category_id, category_request_id, brand_id, slug, name, subtitle, description,
                         product_type, status, attributes_json, details_json, tax_rate_bps,
                         hsn_sac_code, is_coin_redeemable, allowed_coin_type, max_coin_discount_bps,
                         owner_seller_id, approval_status,
                         created_by, updated_by)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s, %s, %s,
                            %s::uuid, %s,
                            %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        category_id,
                        category_request_id,
                        brand_id,
                        slug,
                        name,
                        payload.get("subtitle"),
                        payload.get("description"),
                        payload.get("product_type", "PHYSICAL"),
                        status,
                        Json(norm_attrs),
                        Json(details_json),
                        payload.get("tax_rate_bps", 0),
                        payload.get("hsn_sac_code"),
                        payload.get("is_coin_redeemable", False),
                        payload.get("allowed_coin_type", "BOTH"),
                        payload.get("max_coin_discount_bps", 0),
                        owner_seller_id,
                        approval_status,
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _PRODUCT_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict("COMMERCE_DUPLICATE_PRODUCT", "Product slug already exists") from exc
    finally:
        conn.close()

def update_product(product_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_products
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (product_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                target_cat = (
                    (str(payload["category_id"]) if payload["category_id"] is not None else None)
                    if "category_id" in payload
                    else (str(current["category_id"]) if current.get("category_id") else None)
                )
                target_cat_req = (
                    (str(payload["category_request_id"]) if payload["category_request_id"] is not None else None)
                    if "category_request_id" in payload
                    else (str(current["category_request_id"]) if current.get("category_request_id") else None)
                )
                if not target_cat and not target_cat_req:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Product must retain a category or suggested category request",
                    )
                target_brand = (
                    (str(payload["brand_id"]) if payload["brand_id"] is not None else None)
                    if "brand_id" in payload
                    else (str(current["brand_id"]) if current.get("brand_id") else None)
                )
                _lock_and_check_category_and_brand(
                    cur,
                    category_id=target_cat,
                    brand_id=target_brand,
                    require_active=(current["status"] == "ACTIVE"),
                )

                cur.execute(
                    "SELECT sku_attributes_json FROM public.commerce_skus WHERE product_id = %s::uuid AND deleted_at IS NULL",
                    (product_id,),
                )
                existing_sku_attrs = [r.get("sku_attributes_json") or {} for r in cur.fetchall()]
                raw_attrs = payload["attributes_json"] if "attributes_json" in payload else (current.get("attributes_json") or {})
                norm_attrs = (
                    _validate_product_attrs_in_cur(
                        cur,
                        target_cat,
                        raw_attrs,
                        sku_attrs_list=existing_sku_attrs,
                        allow_defer_mandatory_to_skus=(current["status"] == "DRAFT" and bool(current.get("owner_seller_id"))),
                    )
                    if target_cat
                    else {}
                )

                if "category_id" in payload and target_cat and target_cat != (str(current["category_id"]) if current.get("category_id") else None):
                    cur.execute(
                        """
                        SELECT id::text AS id, variant_attributes_json
                          FROM public.commerce_skus
                         WHERE product_id = %s::uuid AND deleted_at IS NULL
                           FOR UPDATE
                        """,
                        (product_id,),
                    )
                    allow_comp = bool(current.get("owner_seller_id"))
                    for sku_row in cur.fetchall():
                        try:
                            _validate_sku_variant_attrs_in_cur(
                                cur,
                                target_cat,
                                sku_row.get("variant_attributes_json") or {},
                                allow_company_variants=allow_comp,
                            )
                        except CommerceValidationError as exc:
                            raise CommerceConflict(
                                "COMMERCE_ATTRIBUTE_IN_USE",
                                f"Category change invalidates existing SKU {sku_row['id']}: {exc.message}",
                            ) from exc

                if "allowed_coin_type" in payload and payload["allowed_coin_type"] is None:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "allowed_coin_type cannot be null; must be GOLD, SILVER, or BOTH",
                    )

                updates: list[str] = []
                params: list[Any] = []
                for field in (
                    "name",
                    "slug",
                    "subtitle",
                    "description",
                    "product_type",
                    "tax_rate_bps",
                    "hsn_sac_code",
                    "is_coin_redeemable",
                    "allowed_coin_type",
                    "max_coin_discount_bps",
                ):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if "category_id" in payload:
                    updates.append("category_id = %s::uuid")
                    params.append(target_cat)
                if "category_request_id" in payload:
                    updates.append("category_request_id = %s::uuid")
                    params.append(target_cat_req)
                if "brand_id" in payload:
                    updates.append("brand_id = %s::uuid")
                    params.append(target_brand)
                if "attributes_json" in payload or "category_id" in payload:
                    updates.append("attributes_json = %s")
                    params.append(Json(norm_attrs))
                if "details_json" in payload:
                    updates.append("details_json = %s")
                    params.append(Json(payload["details_json"] or {}))

                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, product_id, expected_version])

                cur.execute(
                    f"""
                    UPDATE public.commerce_products
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _PRODUCT_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _PRODUCT_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict("COMMERCE_DUPLICATE_PRODUCT", "Product slug already exists") from exc
    finally:
        conn.close()

def set_product_status(
    product_id: str,
    actor_id: str,
    *,
    status: str,
    expected_version: int,
) -> dict[str, Any]:
    if status == "ARCHIVED":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Use DELETE /products/{product_id} to archive a product",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_products
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (product_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived product cannot change status",
                    )

                if status == "ACTIVE":
                    _lock_and_check_category_and_brand(
                        cur,
                        category_id=str(current["category_id"]),
                        brand_id=str(current["brand_id"]) if current.get("brand_id") else None,
                        require_active=True,
                    )
                    _validate_product_attrs_in_cur(
                        cur, str(current["category_id"]), current.get("attributes_json") or {}
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET status = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (status, actor_id, product_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=actor_id,
                    action="STATUS_CHANGE",
                    old_values=_audit_snapshot(current, _PRODUCT_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _PRODUCT_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_product(product_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT * FROM public.commerce_products
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (product_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_skus
                     WHERE product_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (product_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_PRODUCT_HAS_SKUS",
                        "Cannot delete product while active SKUs exist",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET status = 'ARCHIVED',
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, product_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _PRODUCT_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _PRODUCT_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def list_sellers(
    *,
    q: Optional[str] = None,
    seller_type: Optional[str] = None,
    status: Optional[str] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if seller_type is not None:
        clauses.append("seller_type = %s")
        params.append(seller_type)
    if status is not None:
        clauses.append("status = %s")
        params.append(status)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(seller_code ILIKE %s OR display_name ILIKE %s)")
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_sellers {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_sellers
                 {where_sql}
                 ORDER BY display_name ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_seller(seller_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_sellers WHERE id = %s::uuid {deleted_clause}",
                (seller_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
            return _serialize(row)
    finally:
        conn.close()

def create_seller(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    seller_type = payload.get("seller_type", "FIRST_PARTY")
    if seller_type == "THIRD_PARTY":
        raise CommerceValidationError(
            "COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED",
            "THIRD_PARTY sellers must be activated through seller registration approval",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO public.commerce_sellers
                        (seller_code, display_name, seller_type, default_inventory_authority,
                         default_fulfilment_mode, status, metadata_json, created_by, updated_by)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        payload["seller_code"],
                        payload["display_name"],
                        payload.get("seller_type", "FIRST_PARTY"),
                        payload.get("default_inventory_authority", "LOCAL"),
                        payload.get("default_fulfilment_mode", "HEALTH_TRIBE"),
                        payload.get("status", "ACTIVE"),
                        Json(payload.get("metadata_json") or {}),
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _SELLER_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict("COMMERCE_DUPLICATE_SELLER", "Seller code already exists") from exc
    finally:
        conn.close()

_ALLOWED_SELLER_TRANSITIONS: dict[str, set[str]] = {
    "ACTIVE": {"ACTIVE", "SUSPENDED"},
    "SUSPENDED": {"SUSPENDED", "ACTIVE"},
    "ARCHIVED": set(),
}

_ALLOWED_LISTING_TRANSITIONS: dict[str, set[str]] = {
    "DRAFT": {"DRAFT", "ACTIVE", "PAUSED", "OUT_OF_STOCK"},
    "ACTIVE": {"ACTIVE", "PAUSED", "OUT_OF_STOCK"},
    "PAUSED": {"PAUSED", "ACTIVE", "OUT_OF_STOCK"},
    "OUT_OF_STOCK": {"OUT_OF_STOCK", "ACTIVE", "PAUSED"},
    "ARCHIVED": set(),
}

_SELLER_NON_NULLABLE_PATCH_FIELDS = (
    "display_name",
    "seller_type",
    "default_inventory_authority",
    "default_fulfilment_mode",
    "metadata_json",
)

_LISTING_NON_NULLABLE_PATCH_FIELDS = (
    "mrp_paise",
    "selling_price_paise",
    "is_coin_redeemable",
    "max_coin_redemption_silver",
    "inventory_authority",
    "fulfilment_mode",
    "lead_time_hours",
    "is_default_offer",
)


def update_seller(seller_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    for field in _SELLER_NON_NULLABLE_PATCH_FIELDS:
        if field in payload and payload[field] is None:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"{field} cannot be null")
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (seller_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived seller cannot be modified",
                    )
                if payload.get("seller_type") == "THIRD_PARTY" and current["seller_type"] != "THIRD_PARTY":
                    raise CommerceValidationError(
                        "COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED",
                        "Cannot convert seller to THIRD_PARTY outside seller registration approval",
                    )

                updates: list[str] = []
                params: list[Any] = []
                for field in (
                    "display_name",
                    "seller_type",
                    "default_inventory_authority",
                    "default_fulfilment_mode",
                ):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if "metadata_json" in payload:
                    updates.append("metadata_json = %s")
                    params.append(Json(payload["metadata_json"]))
                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, seller_id, expected_version])
                cur.execute(
                    f"""
                    UPDATE public.commerce_sellers
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=seller_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _SELLER_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _SELLER_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def set_seller_status(
    seller_id: str, actor_id: str, *, status: str, expected_version: int
) -> dict[str, Any]:
    if status == "ARCHIVED":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Use DELETE /sellers/{seller_id} to archive a seller after removing active listings",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (seller_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived seller cannot be reactivated or modified",
                    )
                if status not in _ALLOWED_SELLER_TRANSITIONS.get(current["status"], set()):
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        f"Invalid seller status transition: {current['status']} -> {status}",
                    )
                if (
                    current["seller_type"] == "THIRD_PARTY"
                    and status == "ACTIVE"
                    and not current.get("approved_application_id")
                ):
                    raise CommerceValidationError(
                        "COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED",
                        "THIRD_PARTY seller cannot be activated without an approved registration application",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_sellers
                       SET status = %s, updated_by = %s::uuid, version = version + 1, updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (status, actor_id, seller_id, expected_version),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=seller_id,
                    actor_user_id=actor_id,
                    action="STATUS_CHANGE",
                    old_values=_audit_snapshot(current, _SELLER_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _SELLER_AUDIT_FIELDS),
                )
                return _serialize(updated)
    finally:
        conn.close()

def soft_delete_seller(seller_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (seller_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_seller_listings
                     WHERE seller_id = %s::uuid AND deleted_at IS NULL
                     LIMIT 1
                    """,
                    (seller_id,),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_SELLER_IN_USE",
                        "Cannot delete seller while active listings exist",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_sellers
                       SET status = 'ARCHIVED',
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, seller_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=seller_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _SELLER_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _SELLER_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()

def _assert_listing_publishable(
    cur,
    *,
    product: dict[str, Any],
    seller: dict[str, Any],
    sku: dict[str, Any],
    mrp_paise: int,
    selling_price_paise: int,
) -> None:
    """Validate listing publishability using already-locked Product, SKU, and Seller rows."""
    if seller["status"] != "ACTIVE":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Cannot activate listing for a non-active seller",
        )
    if sku["status"] != "ACTIVE":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Cannot activate listing for a non-active SKU",
        )
    if mrp_paise <= 0 or selling_price_paise <= 0:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Active listing requires mrp_paise > 0 and selling_price_paise > 0",
        )
    if product["status"] != "ACTIVE":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Cannot activate listing for a non-active product",
        )
    _lock_and_check_category_and_brand(
        cur,
        category_id=str(product["category_id"]),
        brand_id=str(product["brand_id"]) if product.get("brand_id") else None,
        require_active=True,
    )

def _clear_existing_default_listings(
    cur,
    sku_id: str,
    actor_id: str,
    exclude_listing_id: Optional[str] = None,
) -> None:
    """Clear existing default offers for a SKU with version control and individual audit records."""
    cur.execute(
        """
        SELECT *
          FROM public.commerce_seller_listings
         WHERE sku_id = %s::uuid
           AND is_default_offer = TRUE
           AND deleted_at IS NULL
           AND (%s::uuid IS NULL OR id <> %s::uuid)
         ORDER BY id ASC
           FOR UPDATE
        """,
        (sku_id, exclude_listing_id, exclude_listing_id),
    )
    existing_defaults = [dict(r) for r in cur.fetchall()]
    for old in existing_defaults:
        cur.execute(
            """
            UPDATE public.commerce_seller_listings
               SET is_default_offer = FALSE,
                   updated_by = %s::uuid,
                   version = version + 1,
                   updated_at = NOW()
             WHERE id = %s::uuid
               AND version = %s
               AND is_default_offer = TRUE
               AND deleted_at IS NULL
            RETURNING *
            """,
            (actor_id, str(old["id"]), old["version"]),
        )
        row = cur.fetchone()
        if not row:
            raise CommerceConflict(
                "COMMERCE_VERSION_CONFLICT",
                "Existing default offer changed concurrently",
            )
        new = dict(row)
        _write_audit(
            cur,
            entity_type="LISTING",
            entity_id=str(old["id"]),
            actor_user_id=actor_id,
            action="UPDATE",
            old_values=_audit_snapshot(old, _LISTING_AUDIT_FIELDS),
            new_values=_audit_snapshot(new, _LISTING_AUDIT_FIELDS),
        )

def _map_listing_unique_violation(exc: psycopg2.errors.UniqueViolation) -> CommerceConflict:
    constraint = getattr(getattr(exc, "diag", None), "constraint_name", "") or ""
    if "seller_sku" in constraint:
        return CommerceConflict(
            "COMMERCE_DUPLICATE_LISTING",
            "A listing already exists for this seller and SKU",
        )
    if "default" in constraint:
        return CommerceConflict(
            "COMMERCE_DUPLICATE_LISTING",
            "Another default offer already exists for this SKU; retry with latest version",
        )
    return CommerceConflict("COMMERCE_DUPLICATE_LISTING", "Duplicate listing conflict")

def list_listings(
    *,
    sku_id: Optional[str] = None,
    seller_id: Optional[str] = None,
    listing_status: Optional[str] = None,
    inventory_authority: Optional[str] = None,
    fulfilment_mode: Optional[str] = None,
    include_deleted: bool = False,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if not include_deleted:
        clauses.append("deleted_at IS NULL")
    if sku_id is not None:
        clauses.append("sku_id = %s::uuid")
        params.append(sku_id)
    if seller_id is not None:
        clauses.append("seller_id = %s::uuid")
        params.append(seller_id)
    if listing_status is not None:
        clauses.append("listing_status = %s")
        params.append(listing_status)
    if inventory_authority is not None:
        clauses.append("inventory_authority = %s")
        params.append(inventory_authority)
    if fulfilment_mode is not None:
        clauses.append("fulfilment_mode = %s")
        params.append(fulfilment_mode)

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT COUNT(*)::int AS total FROM public.commerce_seller_listings {where_sql}", params)
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT *
                  FROM public.commerce_seller_listings
                 {where_sql}
                 ORDER BY is_default_offer DESC, selling_price_paise ASC, id ASC
                 LIMIT %s OFFSET %s
                """,
                [*params, limit, offset],
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()

def get_listing(listing_id: str, *, include_deleted: bool = False) -> dict[str, Any]:
    deleted_clause = "" if include_deleted else "AND deleted_at IS NULL"
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"SELECT * FROM public.commerce_seller_listings WHERE id = %s::uuid {deleted_clause}",
                (listing_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
            return _serialize(row)
    finally:
        conn.close()

def create_listing(actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    seller_id = str(payload["seller_id"])
    sku_id = str(payload["sku_id"])
    mrp = int(payload["mrp_paise"])
    selling = int(payload["selling_price_paise"])
    listing_status = payload.get("listing_status", "DRAFT")
    is_default_offer = bool(payload.get("is_default_offer", False))

    if listing_status == "ARCHIVED":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Cannot create a listing directly in ARCHIVED status",
        )
    if is_default_offer and listing_status != "ACTIVE":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Only an ACTIVE listing can be marked as the default offer",
        )

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Global lock order: Product -> SKU -> Seller -> Listings -> Category -> Brand
                cur.execute(
                    "SELECT product_id::text AS product_id FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL",
                    (sku_id,),
                )
                pre_sku = cur.fetchone()
                if not pre_sku:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")

                cur.execute(
                    "SELECT * FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre_sku["product_id"],),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                product = dict(product)

                cur.execute(
                    "SELECT * FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (sku_id,),
                )
                sku = cur.fetchone()
                if not sku:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                sku = dict(sku)

                cur.execute(
                    "SELECT * FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (seller_id,),
                )
                seller = cur.fetchone()
                if not seller:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
                seller = dict(seller)

                if product["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Cannot create listing for an archived product",
                    )
                if sku["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Cannot create listing for an archived SKU",
                    )
                if seller["status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Cannot create listing for an archived seller",
                    )

                if listing_status == "ACTIVE":
                    _assert_listing_publishable(
                        cur,
                        product=product,
                        seller=seller,
                        sku=sku,
                        mrp_paise=mrp,
                        selling_price_paise=selling,
                    )

                inv_auth = payload.get("inventory_authority") or seller["default_inventory_authority"]
                fulfil_mode = payload.get("fulfilment_mode") or seller["default_fulfilment_mode"]

                if is_default_offer:
                    _clear_existing_default_listings(cur, sku_id, actor_id)

                cur.execute(
                    """
                    INSERT INTO public.commerce_seller_listings
                        (seller_id, sku_id, seller_sku_code, mrp_paise, selling_price_paise,
                         currency, is_coin_redeemable, max_coin_redemption_silver,
                         inventory_authority, fulfilment_mode, lead_time_hours,
                         is_default_offer, listing_status, created_by, updated_by)
                    VALUES (%s::uuid, %s::uuid, %s, %s, %s,
                            %s, %s, %s,
                            %s, %s, %s,
                            %s, %s, %s::uuid, %s::uuid)
                    RETURNING *
                    """,
                    (
                        seller_id,
                        sku_id,
                        payload.get("seller_sku_code"),
                        mrp,
                        selling,
                        payload.get("currency", "INR"),
                        payload.get("is_coin_redeemable") if "is_coin_redeemable" in payload else bool(product.get("is_coin_redeemable")),
                        payload.get("max_coin_redemption_silver") if "max_coin_redemption_silver" in payload else int(product.get("max_coin_redemption_silver") or 0),
                        inv_auth,
                        fulfil_mode,
                        payload.get("lead_time_hours", 24),
                        is_default_offer,
                        listing_status,
                        actor_id,
                        actor_id,
                    ),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="LISTING",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values=_audit_snapshot(row, _LISTING_AUDIT_FIELDS),
                )
                return _serialize(row)
    except psycopg2.errors.UniqueViolation as exc:
        raise _map_listing_unique_violation(exc) from exc
    finally:
        conn.close()

def update_listing(listing_id: str, actor_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    expected_version = payload["expected_version"]
    for field in _LISTING_NON_NULLABLE_PATCH_FIELDS:
        if field in payload and payload[field] is None:
            raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"{field} cannot be null")
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Global lock order: Product -> SKU -> Target Listing -> Existing Default Listings
                cur.execute(
                    """
                    SELECT l.sku_id::text AS sku_id, s.product_id::text AS product_id
                      FROM public.commerce_seller_listings l
                      JOIN public.commerce_skus s ON s.id = l.sku_id
                     WHERE l.id = %s::uuid AND l.deleted_at IS NULL
                    """,
                    (listing_id,),
                )
                pre = cur.fetchone()
                if not pre:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")

                cur.execute(
                    "SELECT * FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["product_id"],),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")

                cur.execute(
                    "SELECT * FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["sku_id"],),
                )
                sku = cur.fetchone()
                if not sku:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")

                cur.execute(
                    "SELECT * FROM public.commerce_seller_listings WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (listing_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["listing_status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived listing cannot be modified",
                    )

                new_mrp = int(payload.get("mrp_paise", current["mrp_paise"]))
                new_selling = int(payload.get("selling_price_paise", current["selling_price_paise"]))
                if new_selling > new_mrp:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "selling_price_paise cannot exceed mrp_paise",
                    )
                if current["listing_status"] == "ACTIVE" and (new_mrp <= 0 or new_selling <= 0):
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Active listing requires mrp_paise > 0 and selling_price_paise > 0",
                    )

                if payload.get("is_default_offer") is True:
                    if current["listing_status"] != "ACTIVE":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Only an ACTIVE listing can be marked as the default offer",
                        )
                    if not current["is_default_offer"]:
                        _clear_existing_default_listings(
                            cur, str(current["sku_id"]), actor_id, exclude_listing_id=listing_id
                        )

                updates: list[str] = []
                params: list[Any] = []
                for field in (
                    "seller_sku_code",
                    "mrp_paise",
                    "selling_price_paise",
                    "is_coin_redeemable",
                    "max_coin_redemption_silver",
                    "inventory_authority",
                    "fulfilment_mode",
                    "lead_time_hours",
                    "is_default_offer",
                ):
                    if field in payload:
                        updates.append(f"{field} = %s")
                        params.append(payload[field])
                if not updates:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "No updatable fields supplied")

                updates.extend(["updated_by = %s::uuid", "version = version + 1", "updated_at = NOW()"])
                params.extend([actor_id, listing_id, expected_version])
                cur.execute(
                    f"""
                    UPDATE public.commerce_seller_listings
                       SET {', '.join(updates)}
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    params,
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="LISTING",
                    entity_id=listing_id,
                    actor_user_id=actor_id,
                    action="UPDATE",
                    old_values=_audit_snapshot(current, _LISTING_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _LISTING_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.errors.UniqueViolation as exc:
        raise _map_listing_unique_violation(exc) from exc
    finally:
        conn.close()

def set_listing_status(
    listing_id: str, actor_id: str, *, listing_status: str, expected_version: int
) -> dict[str, Any]:
    if listing_status == "ARCHIVED":
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Use DELETE /listings/{listing_id} to archive a listing",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Global lock order: Product -> SKU -> Seller -> Listing -> Category -> Brand
                cur.execute(
                    """
                    SELECT l.sku_id::text AS sku_id,
                           l.seller_id::text AS seller_id,
                           s.product_id::text AS product_id
                      FROM public.commerce_seller_listings l
                      JOIN public.commerce_skus s ON s.id = l.sku_id
                     WHERE l.id = %s::uuid AND l.deleted_at IS NULL
                    """,
                    (listing_id,),
                )
                pre = cur.fetchone()
                if not pre:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")

                cur.execute(
                    "SELECT * FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["product_id"],),
                )
                product = cur.fetchone()
                if not product:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                product = dict(product)

                cur.execute(
                    "SELECT * FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["sku_id"],),
                )
                sku = cur.fetchone()
                if not sku:
                    raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found")
                sku = dict(sku)

                cur.execute(
                    "SELECT * FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["seller_id"],),
                )
                seller = cur.fetchone()
                if not seller:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Seller not found")
                seller = dict(seller)

                cur.execute(
                    "SELECT * FROM public.commerce_seller_listings WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (listing_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )
                if current["listing_status"] == "ARCHIVED":
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Archived listing cannot be reactivated or modified",
                    )
                if listing_status not in _ALLOWED_LISTING_TRANSITIONS.get(current["listing_status"], set()):
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        f"Invalid listing status transition: {current['listing_status']} -> {listing_status}",
                    )

                if listing_status == "ACTIVE":
                    _assert_listing_publishable(
                        cur,
                        product=product,
                        seller=seller,
                        sku=sku,
                        mrp_paise=int(current["mrp_paise"]),
                        selling_price_paise=int(current["selling_price_paise"]),
                    )

                clear_default = listing_status != "ACTIVE" and bool(current["is_default_offer"])
                if clear_default:
                    cur.execute(
                        """
                        UPDATE public.commerce_seller_listings
                           SET listing_status = %s,
                               is_default_offer = FALSE,
                               updated_by = %s::uuid,
                               version = version + 1,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                        RETURNING *
                        """,
                        (listing_status, actor_id, listing_id, expected_version),
                    )
                else:
                    cur.execute(
                        """
                        UPDATE public.commerce_seller_listings
                           SET listing_status = %s,
                               updated_by = %s::uuid,
                               version = version + 1,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                        RETURNING *
                        """,
                        (listing_status, actor_id, listing_id, expected_version),
                    )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="LISTING",
                    entity_id=listing_id,
                    actor_user_id=actor_id,
                    action="STATUS_CHANGE",
                    old_values=_audit_snapshot(current, _LISTING_AUDIT_FIELDS),
                    new_values=_audit_snapshot(updated, _LISTING_AUDIT_FIELDS),
                )
                return _serialize(updated)
    except psycopg2.errors.UniqueViolation as exc:
        raise _map_listing_unique_violation(exc) from exc
    finally:
        conn.close()

def soft_delete_listing(listing_id: str, actor_id: str, expected_version: int) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                # Global lock order: Product -> SKU -> Listing
                cur.execute(
                    """
                    SELECT l.sku_id::text AS sku_id, s.product_id::text AS product_id
                      FROM public.commerce_seller_listings l
                      JOIN public.commerce_skus s ON s.id = l.sku_id
                     WHERE l.id = %s::uuid AND l.deleted_at IS NULL
                    """,
                    (listing_id,),
                )
                pre = cur.fetchone()
                if not pre:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")

                cur.execute(
                    "SELECT id FROM public.commerce_products WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["product_id"],),
                )
                cur.execute(
                    "SELECT id FROM public.commerce_skus WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (pre["sku_id"],),
                )
                cur.execute(
                    "SELECT * FROM public.commerce_seller_listings WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (listing_id,),
                )
                current = cur.fetchone()
                if not current:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")
                current = dict(current)
                if int(current["version"]) != expected_version:
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Version conflict: expected {expected_version}, current is {current['version']}",
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_seller_listings
                       SET listing_status = 'ARCHIVED',
                           is_default_offer = FALSE,
                           deleted_at = NOW(),
                           deleted_by = %s::uuid,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND version = %s AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (actor_id, actor_id, listing_id, expected_version),
                )
                deleted = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="LISTING",
                    entity_id=listing_id,
                    actor_user_id=actor_id,
                    action="SOFT_DELETE",
                    old_values=_audit_snapshot(current, _LISTING_AUDIT_FIELDS),
                    new_values=_audit_snapshot(deleted, _LISTING_AUDIT_FIELDS),
                )
                return _serialize(deleted)
    finally:
        conn.close()
