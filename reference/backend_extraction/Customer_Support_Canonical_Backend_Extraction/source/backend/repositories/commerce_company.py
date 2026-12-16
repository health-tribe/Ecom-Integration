"""PostgreSQL repository for Company-side Brand & Product Management.

Reuses commerce_catalog, commerce_inventory, commerce_sellers, commerce_seller_brands,
commerce_brands, commerce_products, commerce_skus, commerce_seller_listings, and
commerce_inventory_balances without duplicating core CRUD or validation logic.
"""
from __future__ import annotations

from typing import Any, Optional
import psycopg2
from psycopg2.extras import Json, RealDictCursor

from repositories import commerce_catalog as cat_repo
from repositories import commerce_inventory as inv_repo
from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceError,
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
    _write_audit,
)
from repositories.profiles import _get_connection
from schemas.commerce import slugify_name
from services import commerce_coin_redemption as coin_svc
from services import commerce_delivery_policy as dp_svc
from services import commerce_purchase_rewards as pr_svc
from services.wallet_service import get_active_currency_config


_EDITABLE_APPROVAL_STATES = ("DRAFT", "CHANGES_REQUESTED", "REJECTED")


def get_active_seller_for_user(user_id: str) -> dict[str, Any]:
    """Resolve active approved company (commerce_sellers) for an authenticated user."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT s.*,
                       m.member_role,
                       m.status AS member_status,
                       (SELECT count(*)::int FROM public.commerce_seller_brands sb
                         WHERE sb.seller_id = s.id AND sb.status = 'APPROVED') AS approved_brand_count,
                       (SELECT count(*)::int FROM public.commerce_seller_brands sb
                         WHERE sb.seller_id = s.id AND sb.status = 'PENDING') AS pending_brand_count,
                       (SELECT count(*)::int FROM public.commerce_products p
                         WHERE p.owner_seller_id = s.id AND p.deleted_at IS NULL) AS product_count
                  FROM public.commerce_seller_members m
                  JOIN public.commerce_sellers s ON s.id = m.seller_id
                 WHERE m.user_id = %s::uuid
                   AND m.status = 'ACTIVE'
                   AND s.deleted_at IS NULL
                   AND s.status = 'ACTIVE'
                 ORDER BY CASE m.member_role WHEN 'OWNER' THEN 0 WHEN 'MANAGER' THEN 1 ELSE 2 END,
                          m.created_at ASC
                 LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceError(
                    "COMPANY_NOT_APPROVED",
                    "Your account does not have an approved active company yet.",
                    status_code=403,
                )
            return _serialize(dict(row))
    finally:
        conn.close()


# --- Company Brands (commerce_seller_brands + commerce_brands) ---

def list_company_brands(seller_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT sb.*,
                       b.slug AS master_brand_slug,
                       b.is_active AS master_brand_is_active
                  FROM public.commerce_seller_brands sb
                  LEFT JOIN public.commerce_brands b ON b.id = sb.brand_id
                 WHERE sb.seller_id = %s::uuid
                 ORDER BY CASE sb.status
                            WHEN 'APPROVED' THEN 0
                            WHEN 'PENDING' THEN 1
                            WHEN 'REJECTED' THEN 2
                            ELSE 3
                          END,
                          sb.created_at DESC
                """,
                (seller_id,),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": len(items)}
    finally:
        conn.close()


def request_company_brand(
    seller_id: str,
    actor_id: str,
    *,
    brand_name: str,
    description: Optional[str] = None,
) -> dict[str, Any]:
    clean_name = brand_name.strip()
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_seller_brands
                     WHERE seller_id = %s::uuid
                       AND LOWER(btrim(brand_name)) = LOWER(btrim(%s))
                       FOR UPDATE
                    """,
                    (seller_id, clean_name),
                )
                existing = cur.fetchone()
                if existing:
                    if existing["status"] == "REJECTED":
                        cur.execute(
                            """
                            UPDATE public.commerce_seller_brands
                               SET brand_name = %s,
                                   description = %s,
                                   status = 'PENDING',
                                   review_note = NULL,
                                   reviewed_by = NULL,
                                   reviewed_at = NULL,
                                   submitted_by = %s::uuid,
                                   updated_at = NOW()
                             WHERE id = %s::uuid
                            RETURNING *
                            """,
                            (clean_name, description, actor_id, str(existing["id"])),
                        )
                        row = dict(cur.fetchone())
                        _write_audit(
                            cur,
                            entity_type="SELLER_BRAND",
                            entity_id=str(row["id"]),
                            actor_user_id=actor_id,
                            action="SUBMIT",
                            old_values={"status": "REJECTED"},
                            new_values={"status": "PENDING", "brand_name": clean_name},
                        )
                        return _serialize(row)
                    raise CommerceConflict(
                        "COMMERCE_DUPLICATE_BRAND",
                        f"Brand '{clean_name}' already exists for your company ({existing['status']}).",
                    )

                cur.execute(
                    """
                    INSERT INTO public.commerce_seller_brands
                        (seller_id, brand_name, description, status, submitted_by)
                    VALUES (%s::uuid, %s, %s, 'PENDING', %s::uuid)
                    RETURNING *
                    """,
                    (seller_id, clean_name, description, actor_id),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER_BRAND",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values={"seller_id": seller_id, "brand_name": clean_name, "status": "PENDING"},
                )
                return _serialize(row)
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict(
            "COMMERCE_DUPLICATE_BRAND",
            f"Brand '{clean_name}' already exists for your company.",
        ) from exc
    finally:
        conn.close()


def _find_or_create_master_brand_in_cur(cur, *, brand_name: str, actor_id: str, description: Optional[str] = None) -> str:
    """Link to existing commerce_brands row (activating if inactive) or create a new active brand."""
    cur.execute(
        """
        SELECT id::text AS id, is_active
          FROM public.commerce_brands
         WHERE deleted_at IS NULL
           AND LOWER(btrim(name)) = LOWER(btrim(%s))
           FOR UPDATE
        """,
        (brand_name,),
    )
    existing = cur.fetchone()
    if existing:
        if not existing["is_active"]:
            cur.execute(
                """
                UPDATE public.commerce_brands
                   SET is_active = true, updated_by = %s::uuid, version = version + 1, updated_at = NOW()
                 WHERE id = %s::uuid
                """,
                (actor_id, existing["id"]),
            )
        return str(existing["id"])

    base_slug = slugify_name(brand_name)
    candidate_slug = base_slug
    suffix = 2
    while True:
        cur.execute(
            "SELECT 1 FROM public.commerce_brands WHERE deleted_at IS NULL AND lower(slug) = lower(%s)",
            (candidate_slug,),
        )
        if not cur.fetchone():
            break
        suffix_str = f"-{suffix}"
        candidate_slug = f"{base_slug[: max(1, 120 - len(suffix_str))]}{suffix_str}"
        suffix += 1

    cur.execute(
        """
        INSERT INTO public.commerce_brands
            (slug, name, description, is_active, created_by, updated_by)
        VALUES (%s, %s, %s, true, %s::uuid, %s::uuid)
        RETURNING id::text AS id
        """,
        (candidate_slug, brand_name.strip(), description, actor_id, actor_id),
    )
    return str(cur.fetchone()["id"])


def ensure_approved_brand_linked(seller_id: str, seller_brand_id: str, actor_id: str) -> dict[str, Any]:
    """Ensure seller_brand_id belongs to seller_id, is APPROVED, and is linked to an active commerce_brands row."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_seller_brands
                     WHERE id = %s::uuid AND seller_id = %s::uuid
                       FOR UPDATE
                    """,
                    (seller_brand_id, seller_id),
                )
                sb = cur.fetchone()
                if not sb:
                    raise CommerceError(
                        "SELLER_BRAND_NOT_FOUND",
                        "Brand not found for your company.",
                        status_code=404,
                    )
                if sb["status"] != "APPROVED":
                    raise CommerceError(
                        "COMPANY_BRAND_NOT_APPROVED",
                        f"Brand '{sb['brand_name']}' is {sb['status']} and cannot be used for products until approved.",
                        status_code=422,
                    )
                brand_id = str(sb["brand_id"]) if sb.get("brand_id") else None
                if not brand_id:
                    brand_id = _find_or_create_master_brand_in_cur(
                        cur,
                        brand_name=sb["brand_name"],
                        actor_id=actor_id,
                        description=sb.get("description"),
                    )
                    cur.execute(
                        "UPDATE public.commerce_seller_brands SET brand_id = %s::uuid, updated_at = NOW() WHERE id = %s::uuid",
                        (brand_id, seller_brand_id),
                    )
                out = _serialize(dict(sb))
                out["brand_id"] = brand_id
                return out
    finally:
        conn.close()


def list_admin_seller_brands(
    *,
    status: Optional[str] = None,
    seller_id: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if status:
        clauses.append("sb.status = %s")
        params.append(status)
    if seller_id:
        clauses.append("sb.seller_id = %s::uuid")
        params.append(seller_id)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(sb.brand_name ILIKE %s OR s.display_name ILIKE %s OR s.seller_code ILIKE %s)")
        params.extend([like, like, like])
    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT count(*)::int AS total
                  FROM public.commerce_seller_brands sb
                  JOIN public.commerce_sellers s ON s.id = sb.seller_id
                  {where_sql}
                """,
                tuple(params),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT sb.*,
                       s.display_name AS seller_name,
                       s.seller_code,
                       b.slug AS master_brand_slug,
                       b.is_active AS master_brand_is_active
                  FROM public.commerce_seller_brands sb
                  JOIN public.commerce_sellers s ON s.id = sb.seller_id
                  LEFT JOIN public.commerce_brands b ON b.id = sb.brand_id
                  {where_sql}
                 ORDER BY CASE sb.status WHEN 'PENDING' THEN 0 WHEN 'APPROVED' THEN 1 ELSE 2 END,
                          sb.created_at DESC
                 LIMIT %s OFFSET %s
                """,
                tuple(params) + (limit, offset),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def approve_seller_brand(seller_brand_id: str, admin_id: str, *, note: Optional[str] = None) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_seller_brands WHERE id = %s::uuid FOR UPDATE",
                    (seller_brand_id,),
                )
                sb = cur.fetchone()
                if not sb:
                    raise CommerceNotFound("SELLER_BRAND_NOT_FOUND", "Company brand request not found")
                brand_id = str(sb["brand_id"]) if sb.get("brand_id") else _find_or_create_master_brand_in_cur(
                    cur,
                    brand_name=sb["brand_name"],
                    actor_id=admin_id,
                    description=sb.get("description"),
                )
                cur.execute(
                    """
                    UPDATE public.commerce_seller_brands
                       SET brand_id = %s::uuid,
                           status = 'APPROVED',
                           approved_by = %s::uuid,
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           review_note = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (brand_id, admin_id, admin_id, note, seller_brand_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER_BRAND",
                    entity_id=seller_brand_id,
                    actor_user_id=admin_id,
                    action="APPROVE",
                    old_values={"status": sb["status"]},
                    new_values={"status": "APPROVED", "brand_id": brand_id},
                    reason=note,
                )
                return _serialize(updated)
    finally:
        conn.close()


def reject_seller_brand(seller_brand_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_seller_brands WHERE id = %s::uuid FOR UPDATE",
                    (seller_brand_id,),
                )
                sb = cur.fetchone()
                if not sb:
                    raise CommerceNotFound("SELLER_BRAND_NOT_FOUND", "Company brand request not found")
                cur.execute(
                    """
                    UPDATE public.commerce_seller_brands
                       SET status = 'REJECTED',
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           review_note = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (admin_id, reason, seller_brand_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="SELLER_BRAND",
                    entity_id=seller_brand_id,
                    actor_user_id=admin_id,
                    action="REJECT",
                    old_values={"status": sb["status"]},
                    new_values={"status": "REJECTED"},
                    reason=reason,
                )
                return _serialize(updated)
    finally:
        conn.close()


# --- Company Products & Approvals (reusing commerce_products, commerce_skus, commerce_seller_listings, commerce_inventory_balances) ---

def _assert_company_product_row(cur, product_id: str, seller_id: Optional[str] = None, *, for_update: bool = False) -> dict[str, Any]:
    lock_sql = "FOR UPDATE OF p" if for_update else ""
    cur.execute(
        f"""
        SELECT p.*,
               b.name AS brand_name,
               c.name AS category_name,
               cr.requested_name AS suggested_category_name,
               cr.parent_category_id::text AS suggested_category_parent_id,
               cr.description AS suggested_category_description,
               cr.status AS category_request_status,
               cr.resolved_category_id::text AS category_request_resolved_category_id,
               s.display_name AS seller_name,
               s.seller_code
          FROM public.commerce_products p
          LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
          LEFT JOIN public.commerce_categories c ON c.id = p.category_id
          LEFT JOIN public.commerce_category_requests cr ON cr.id = p.category_request_id
          LEFT JOIN public.commerce_sellers s ON s.id = p.owner_seller_id
         WHERE p.id = %s::uuid AND p.deleted_at IS NULL
         {lock_sql}
        """,
        (product_id,),
    )
    row = cur.fetchone()
    if not row or (seller_id is not None and str(row.get("owner_seller_id") or "") != seller_id):
        raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
    return dict(row)


def assert_company_product_editable(seller_id: str, product_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            row = _assert_company_product_row(cur, product_id, seller_id=seller_id)
            if row["approval_status"] not in _EDITABLE_APPROVAL_STATES:
                raise CommerceError(
                    "COMPANY_PRODUCT_NOT_EDITABLE",
                    f"Product cannot be edited while in {row['approval_status']} status.",
                    status_code=409,
                )
            return _serialize(row)
    finally:
        conn.close()


def assert_company_product_owned(seller_id: str, product_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            return _serialize(_assert_company_product_row(cur, product_id, seller_id=seller_id))
    finally:
        conn.close()


def list_company_products(
    seller_id: str,
    *,
    approval_status: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses = ["p.deleted_at IS NULL", "p.owner_seller_id = %s::uuid"]
    params: list[Any] = [seller_id]
    if approval_status:
        clauses.append("p.approval_status = %s")
        params.append(approval_status)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(p.name ILIKE %s OR p.slug ILIKE %s)")
        params.extend([like, like])
    where_sql = " AND ".join(clauses)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(f"SELECT count(*)::int AS total FROM public.commerce_products p WHERE {where_sql}", tuple(params))
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT p.*,
                       b.name AS brand_name,
                       c.name AS category_name,
                       cr.requested_name AS suggested_category_name,
                       cr.parent_category_id::text AS suggested_category_parent_id,
                       cr.description AS suggested_category_description,
                       cr.status AS category_request_status,
                       cr.resolved_category_id::text AS category_request_resolved_category_id,
                       (SELECT sb.id::text FROM public.commerce_seller_brands sb
                         WHERE sb.seller_id = p.owner_seller_id AND sb.brand_id = p.brand_id
                         LIMIT 1) AS seller_brand_id,
                       (SELECT count(*)::int FROM public.commerce_skus sk
                         WHERE sk.product_id = p.id AND sk.deleted_at IS NULL) AS sku_count,
                       (SELECT MIN(l.selling_price_paise)::bigint
                          FROM public.commerce_skus sk
                          JOIN public.commerce_seller_listings l ON l.sku_id = sk.id AND l.seller_id = p.owner_seller_id AND l.deleted_at IS NULL
                         WHERE sk.product_id = p.id AND sk.deleted_at IS NULL) AS min_selling_price_paise,
                       (SELECT COALESCE(SUM(GREATEST(0, inv.on_hand - inv.reserved)), 0)::int
                          FROM public.commerce_skus sk
                          JOIN public.commerce_seller_listings l ON l.sku_id = sk.id AND l.seller_id = p.owner_seller_id AND l.deleted_at IS NULL
                          LEFT JOIN public.commerce_inventory_balances inv ON inv.listing_id = l.id
                         WHERE sk.product_id = p.id AND sk.deleted_at IS NULL) AS total_available_stock,
                       (SELECT m.storage_key FROM public.commerce_product_media m
                         WHERE m.product_id = p.id
                         ORDER BY m.is_primary DESC, m.display_order ASC, m.created_at ASC
                         LIMIT 1) AS primary_media_key
                  FROM public.commerce_products p
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_categories c ON c.id = p.category_id
                  LEFT JOIN public.commerce_category_requests cr ON cr.id = p.category_request_id
                 WHERE {where_sql}
                 ORDER BY p.updated_at DESC, p.created_at DESC
                 LIMIT %s OFFSET %s
                """,
                tuple(params) + (limit, offset),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def get_product_detail_for_workflow(product_id: str, *, seller_id: Optional[str] = None) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            product = _assert_company_product_row(cur, product_id, seller_id=seller_id)
            owner_sid = str(product.get("owner_seller_id") or "")
            seller_delivery_policy = None
            if owner_sid:
                cur.execute(
                    "SELECT delivery_policy_json FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL",
                    (owner_sid,),
                )
                sel_dp = cur.fetchone()
                if sel_dp:
                    seller_delivery_policy = sel_dp.get("delivery_policy_json")
            if owner_sid and product.get("brand_id"):
                cur.execute(
                    "SELECT id::text AS id FROM public.commerce_seller_brands WHERE seller_id = %s::uuid AND brand_id = %s::uuid LIMIT 1",
                    (owner_sid, str(product["brand_id"])),
                )
                sb_row = cur.fetchone()
                product["seller_brand_id"] = str(sb_row["id"]) if sb_row else None
            cur.execute(
                """
                SELECT sk.*,
                       l.id::text AS listing_id,
                       l.mrp_paise,
                       l.selling_price_paise,
                       l.is_coin_redeemable,
                       l.max_coin_redemption_silver,
                       l.listing_status,
                       l.version AS listing_version,
                       COALESCE(inv.on_hand, 0)::int AS stock_on_hand,
                       COALESCE(inv.reserved, 0)::int AS stock_reserved,
                       GREATEST(0, COALESCE(inv.on_hand, 0) - COALESCE(inv.reserved, 0))::int AS stock_available,
                       inv.version AS inventory_version
                  FROM public.commerce_skus sk
                  LEFT JOIN public.commerce_seller_listings l
                    ON l.sku_id = sk.id AND l.seller_id = %s::uuid AND l.deleted_at IS NULL
                  LEFT JOIN public.commerce_inventory_balances inv
                    ON inv.listing_id = l.id
                 WHERE sk.product_id = %s::uuid AND sk.deleted_at IS NULL
                 ORDER BY sk.is_default DESC, sk.created_at ASC
                """,
                (owner_sid or seller_id, product_id),
            )
            skus = [_serialize(dict(r)) for r in cur.fetchall()]
            curr_cfg = get_active_currency_config(cur=cur)
            resolved_delivery_policy = dp_svc.resolve_product_delivery_policy_in_cur(
                cur,
                product_policy=product.get("delivery_policy_json"),
                seller_policy=seller_delivery_policy,
            )
            publish_validation = _evaluate_product_publish_readiness_in_cur(
                cur,
                product=product,
                final_category_id=str(product["category_id"]) if product.get("category_id") else None,
                allow_pending_category_request=True,
            )
    finally:
        conn.close()

    if product.get("category_id"):
        cat_attrs = cat_repo.get_category_attributes(str(product["category_id"]), include_inherited=True)
        effective_attrs = cat_attrs.get("effective_attributes", [])
    else:
        effective_attrs = []
    media = cat_repo.list_product_media(product_id)
    product_ser = _serialize(product)
    low_stock_threshold = get_low_stock_threshold()
    product_ser["low_stock_threshold"] = low_stock_threshold
    product_ser["configured_sections"] = cat_repo.build_configured_display_sections(
        effective_attrs,
        product_ser.get("attributes_json") or {},
        details_json=product_ser.get("details_json") or {},
    )
    for sk in skus:
        sk["stock_display_status"] = cat_repo.compute_stock_display_status(
            int(sk.get("stock_available") or 0), low_stock_threshold
        )
        sk["configured_sku_attributes"] = cat_repo.build_configured_sku_attributes(
            effective_attrs,
            sk.get("variant_attributes_json") or {},
            sk.get("sku_attributes_json") or {},
            product_ser.get("attributes_json") or {},
        )
    coin_redemption = coin_svc.build_product_coin_summary(product_ser, skus, cfg=curr_cfg)
    purchase_reward = pr_svc.build_product_purchase_reward_summary(product_ser, skus, cfg=curr_cfg)
    return {
        "product": product_ser,
        "category_attributes": effective_attrs,
        "skus": skus,
        "media": media,
        "delivery_policy": resolved_delivery_policy,
        "coin_redemption": coin_redemption,
        "purchase_reward": purchase_reward,
        "publish_validation": publish_validation,
    }


def get_sku_listing_inventory_context(seller_id: str, product_id: str, sku_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            product = _assert_company_product_row(cur, product_id, seller_id=seller_id)
            cur.execute(
                """
                SELECT sk.id::text AS sku_id,
                       sk.version AS sku_version,
                       l.id::text AS listing_id,
                       l.version AS listing_version,
                       l.mrp_paise,
                       l.selling_price_paise,
                       inv.on_hand AS inv_on_hand,
                       inv.version AS inv_version
                  FROM public.commerce_skus sk
                  LEFT JOIN public.commerce_seller_listings l
                    ON l.sku_id = sk.id AND l.seller_id = %s::uuid AND l.deleted_at IS NULL
                  LEFT JOIN public.commerce_inventory_balances inv
                    ON inv.listing_id = l.id
                 WHERE sk.id = %s::uuid AND sk.product_id = %s::uuid AND sk.deleted_at IS NULL
                """,
                (seller_id, sku_id, product_id),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_SKU_NOT_FOUND", "SKU not found for product")
            out = _serialize(dict(row))
            out["product_approval_status"] = product["approval_status"]
            return out
    finally:
        conn.close()


def submit_company_product(seller_id: str, actor_id: str, product_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                product = _assert_company_product_row(cur, product_id, seller_id=seller_id, for_update=True)
                if product["approval_status"] not in _EDITABLE_APPROVAL_STATES:
                    raise CommerceError(
                        "COMPANY_PRODUCT_NOT_EDITABLE",
                        f"Product in {product['approval_status']} status cannot be submitted.",
                        status_code=409,
                    )
                if not product.get("brand_id"):
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Product must belong to an approved brand.")
                cur.execute(
                    """
                    SELECT sb.status AS sb_status, b.is_active AS b_active, b.deleted_at AS b_deleted
                      FROM public.commerce_seller_brands sb
                      JOIN public.commerce_brands b ON b.id = sb.brand_id
                     WHERE sb.seller_id = %s::uuid AND sb.brand_id = %s::uuid
                    """,
                    (seller_id, str(product["brand_id"])),
                )
                brand_row = cur.fetchone()
                if not brand_row or brand_row["sb_status"] != "APPROVED" or not brand_row["b_active"] or brand_row["b_deleted"] is not None:
                    raise CommerceError(
                        "COMPANY_BRAND_NOT_APPROVED",
                        "Selected brand is not currently approved.",
                        status_code=422,
                    )
                resolved_cat_id = str(product["category_id"]) if product.get("category_id") else None
                if not resolved_cat_id and product.get("category_request_id"):
                    cur.execute(
                        "SELECT id::text AS id, status, resolved_category_id::text AS resolved_category_id FROM public.commerce_category_requests WHERE id = %s::uuid",
                        (str(product["category_request_id"]),),
                    )
                    cr = cur.fetchone()
                    if not cr:
                        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Suggested category request not found.")
                    if cr["status"] == "REJECTED":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "The suggested category request was rejected. Select an existing category or suggest a new one.",
                        )
                    if cr["status"] in ("APPROVED", "MAPPED") and cr.get("resolved_category_id"):
                        resolved_cat_id = str(cr["resolved_category_id"])
                elif not resolved_cat_id:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Select a category or suggest a new category before submitting.",
                    )

                cur.execute(
                    """
                    SELECT sk.id::text AS sku_id, sk.variant_attributes_json, sk.sku_attributes_json,
                           l.id::text AS listing_id, l.mrp_paise, l.selling_price_paise
                      FROM public.commerce_skus sk
                      JOIN public.commerce_seller_listings l
                        ON l.sku_id = sk.id AND l.seller_id = %s::uuid AND l.deleted_at IS NULL
                     WHERE sk.product_id = %s::uuid AND sk.deleted_at IS NULL
                    """,
                    (seller_id, product_id),
                )
                skus = cur.fetchall()
                if not skus:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "Add at least one SKU with MRP and selling price before submitting.",
                    )
                sku_attrs_list = [sk.get("sku_attributes_json") or {} for sk in skus]

                norm_attrs = product.get("attributes_json") or {}
                if resolved_cat_id:
                    cur.execute(
                        "SELECT is_active, deleted_at FROM public.commerce_categories WHERE id = %s::uuid",
                        (resolved_cat_id,),
                    )
                    cat_row = cur.fetchone()
                    if not cat_row or not cat_row["is_active"] or cat_row["deleted_at"] is not None:
                        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Selected category is not active.")
                    norm_attrs = cat_repo._validate_product_attrs_in_cur(
                        cur, resolved_cat_id, norm_attrs, sku_attrs_list=sku_attrs_list
                    )
                else:
                    cat_repo._assert_no_contradictory_product_sku_attrs(norm_attrs, sku_attrs_list)

                for sk in skus:
                    if int(sk["mrp_paise"]) <= 0 or int(sk["selling_price_paise"]) <= 0 or int(sk["selling_price_paise"]) > int(sk["mrp_paise"]):
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "Every SKU must have MRP > 0 and 0 < Selling Price <= MRP.",
                        )
                    norm_vars = cat_repo._validate_sku_variant_attrs_in_cur(
                        cur,
                        resolved_cat_id,
                        sk.get("variant_attributes_json") or {},
                        allow_company_variants=True,
                    )
                    if resolved_cat_id:
                        cat_repo._validate_sku_extra_attrs_in_cur(
                            cur,
                            resolved_cat_id,
                            sk.get("sku_attributes_json") or {},
                            product_attrs=norm_attrs,
                            variant_attrs=norm_vars,
                            allow_company_variants=True,
                        )

                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET category_id = COALESCE(%s::uuid, category_id),
                           attributes_json = %s,
                           approval_status = 'SUBMITTED',
                           submitted_at = NOW(),
                           review_note = NULL,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (resolved_cat_id, Json(norm_attrs), actor_id, product_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=actor_id,
                    action="SUBMIT",
                    old_values={"approval_status": product["approval_status"]},
                    new_values={"approval_status": "SUBMITTED"},
                )
                return _serialize(updated)
    finally:
        conn.close()


def is_company_product_media_accessible(seller_id: str, storage_key: str) -> bool:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1
                  FROM public.commerce_product_media m
                  JOIN public.commerce_products p ON p.id = m.product_id
                 WHERE m.storage_key = %s
                   AND p.owner_seller_id = %s::uuid
                   AND p.deleted_at IS NULL
                 LIMIT 1
                """,
                (storage_key, seller_id),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def list_admin_product_approvals(
    *,
    approval_status: Optional[str] = None,
    seller_id: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses = ["p.deleted_at IS NULL", "p.owner_seller_id IS NOT NULL"]
    params: list[Any] = []
    if approval_status:
        clauses.append("p.approval_status = %s")
        params.append(approval_status)
    if seller_id:
        clauses.append("p.owner_seller_id = %s::uuid")
        params.append(seller_id)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(p.name ILIKE %s OR p.slug ILIKE %s OR s.display_name ILIKE %s OR b.name ILIKE %s OR COALESCE(cr.requested_name, '') ILIKE %s)")
        params.extend([like, like, like, like, like])
    where_sql = " AND ".join(clauses)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT count(*)::int AS total
                  FROM public.commerce_products p
                  JOIN public.commerce_sellers s ON s.id = p.owner_seller_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_category_requests cr ON cr.id = p.category_request_id
                 WHERE {where_sql}
                """,
                tuple(params),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT p.*,
                       s.display_name AS seller_name,
                       s.seller_code,
                       b.name AS brand_name,
                       c.name AS category_name,
                       cr.requested_name AS suggested_category_name,
                       cr.parent_category_id::text AS suggested_category_parent_id,
                       cr.description AS suggested_category_description,
                       cr.status AS category_request_status,
                       cr.resolved_category_id::text AS category_request_resolved_category_id,
                       (SELECT count(*)::int FROM public.commerce_skus sk
                         WHERE sk.product_id = p.id AND sk.deleted_at IS NULL) AS sku_count,
                       (SELECT MIN(l.selling_price_paise)::bigint
                          FROM public.commerce_skus sk
                          JOIN public.commerce_seller_listings l ON l.sku_id = sk.id AND l.seller_id = p.owner_seller_id AND l.deleted_at IS NULL
                         WHERE sk.product_id = p.id AND sk.deleted_at IS NULL) AS min_selling_price_paise
                  FROM public.commerce_products p
                  JOIN public.commerce_sellers s ON s.id = p.owner_seller_id
                  LEFT JOIN public.commerce_brands b ON b.id = p.brand_id
                  LEFT JOIN public.commerce_categories c ON c.id = p.category_id
                  LEFT JOIN public.commerce_category_requests cr ON cr.id = p.category_request_id
                 WHERE {where_sql}
                 ORDER BY CASE p.approval_status
                            WHEN 'SUBMITTED' THEN 0
                            WHEN 'CHANGES_REQUESTED' THEN 1
                            WHEN 'APPROVED' THEN 2
                            WHEN 'DRAFT' THEN 3
                            ELSE 4
                          END,
                          COALESCE(p.submitted_at, p.updated_at) DESC
                 LIMIT %s OFFSET %s
                """,
                tuple(params) + (limit, offset),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def _evaluate_product_publish_readiness_in_cur(
    cur,
    *,
    product: dict[str, Any],
    final_category_id: Optional[str],
    allow_pending_category_request: bool = False,
) -> dict[str, Any]:
    """Single reusable pre-publish validator used in admin inspection and product approval."""
    product_id = str(product["id"])
    seller_id = str(product.get("owner_seller_id") or "")
    checks: list[dict[str, Any]] = []
    blocking_errors: list[str] = []

    # 1. Company & Brand Eligibility
    company_brand_ok = False
    company_brand_msg = "Company and brand are active and approved."
    if not seller_id:
        company_brand_msg = "Missing owning company."
    else:
        cur.execute(
            "SELECT status, deleted_at, delivery_policy_json FROM public.commerce_sellers WHERE id = %s::uuid",
            (seller_id,),
        )
        seller_row = cur.fetchone()
        if not seller_row or seller_row["deleted_at"] is not None or seller_row["status"] != "ACTIVE":
            company_brand_msg = "Owning company is not active."
        elif not product.get("brand_id"):
            company_brand_msg = "Brand is missing."
        else:
            cur.execute(
                """
                SELECT sb.status AS sb_status, b.is_active AS b_active, b.deleted_at AS b_deleted
                  FROM public.commerce_seller_brands sb
                  JOIN public.commerce_brands b ON b.id = sb.brand_id
                 WHERE sb.seller_id = %s::uuid AND sb.brand_id = %s::uuid
                """,
                (seller_id, str(product["brand_id"])),
            )
            brand_row = cur.fetchone()
            if not brand_row or brand_row["sb_status"] != "APPROVED" or not brand_row["b_active"] or brand_row["b_deleted"] is not None:
                company_brand_msg = "Brand is not approved/active for this company."
            else:
                company_brand_ok = True
    checks.append({
        "key": "company_brand",
        "label": "Company & Brand Eligibility",
        "passed": company_brand_ok,
        "message": company_brand_msg,
    })
    if not company_brand_ok:
        blocking_errors.append(company_brand_msg)

    # 2. Mandatory Product Information
    prod_name = str(product.get("name") or "").strip()
    info_ok = len(prod_name) >= 2
    info_msg = "Product title is provided." if info_ok else "Product name must be at least 2 characters."
    checks.append({
        "key": "mandatory_info",
        "label": "Mandatory Product Info",
        "passed": info_ok,
        "message": info_msg,
    })
    if not info_ok:
        blocking_errors.append(info_msg)

    # 3. Category Readiness
    category_ok = False
    category_msg = "Category is active."
    if final_category_id:
        cur.execute(
            "SELECT is_active, deleted_at FROM public.commerce_categories WHERE id = %s::uuid",
            (final_category_id,),
        )
        cat_row = cur.fetchone()
        if cat_row and cat_row["deleted_at"] is None and cat_row["is_active"]:
            category_ok = True
        else:
            category_msg = "Target category is inactive or deleted."
    elif allow_pending_category_request and product.get("category_request_id"):
        category_msg = "Suggested category will be created or mapped on approval."
        category_ok = True
    else:
        category_msg = "Category is unresolved."
    checks.append({
        "key": "category",
        "label": "Category",
        "passed": category_ok,
        "message": category_msg,
    })
    if not category_ok:
        blocking_errors.append(category_msg)

    # 4. Product Images
    cur.execute(
        "SELECT count(*)::int AS cnt FROM public.commerce_product_media WHERE product_id = %s::uuid AND media_type = 'IMAGE'",
        (product_id,),
    )
    img_count = int(cur.fetchone()["cnt"])
    images_ok = img_count >= 1
    images_msg = f"{img_count} product image(s) attached." if images_ok else "At least 1 product image is required before publishing."
    checks.append({
        "key": "images",
        "label": "Product Images",
        "passed": images_ok,
        "message": images_msg,
    })
    if not images_ok:
        blocking_errors.append(images_msg)

    # 5. SKU Listings & Pricing
    cur.execute(
        """
        SELECT sk.id::text AS sku_id, sk.variant_attributes_json, sk.sku_attributes_json,
               l.id::text AS listing_id, l.mrp_paise, l.selling_price_paise
          FROM public.commerce_skus sk
          JOIN public.commerce_seller_listings l
            ON l.sku_id = sk.id AND l.seller_id = %s::uuid AND l.deleted_at IS NULL
         WHERE sk.product_id = %s::uuid AND sk.deleted_at IS NULL
        """,
        (seller_id, product_id),
    )
    sku_listings = list(cur.fetchall())
    sku_ok = False
    sku_msg = ""
    if not sku_listings:
        sku_msg = "Product has no SKU listings to activate."
    else:
        bad_price = [
            r for r in sku_listings
            if int(r["mrp_paise"]) <= 0 or int(r["selling_price_paise"]) <= 0 or int(r["selling_price_paise"]) > int(r["mrp_paise"])
        ]
        if bad_price:
            sku_msg = "SKU listing has invalid MRP/selling price."
        else:
            sku_ok = True
            sku_msg = f"{len(sku_listings)} valid SKU listing(s) verified."
    checks.append({
        "key": "skus_pricing",
        "label": "SKUs & Pricing",
        "passed": sku_ok,
        "message": sku_msg,
    })
    if not sku_ok:
        blocking_errors.append(sku_msg)

    # 6. Compliance & Category Attributes
    compliance_ok = True
    compliance_msg = "Mandatory attributes and compliance verified."
    norm_prod_attrs: dict[str, Any] = dict(product.get("attributes_json") or {})
    if final_category_id:
        try:
            sku_attrs_list = [row.get("sku_attributes_json") or {} for row in sku_listings]
            norm_prod_attrs = cat_repo._validate_product_attrs_in_cur(
                cur,
                final_category_id,
                product.get("attributes_json") or {},
                sku_attrs_list=sku_attrs_list,
            )
            for row in sku_listings:
                norm_vars = cat_repo._validate_sku_variant_attrs_in_cur(
                    cur,
                    final_category_id,
                    row.get("variant_attributes_json") or {},
                    allow_company_variants=True,
                )
                cat_repo._validate_sku_extra_attrs_in_cur(
                    cur,
                    final_category_id,
                    row.get("sku_attributes_json") or {},
                    product_attrs=norm_prod_attrs,
                    variant_attrs=norm_vars,
                    allow_company_variants=True,
                )
        except CommerceError as exc:
            compliance_ok = False
            compliance_msg = exc.message
    elif allow_pending_category_request:
        compliance_msg = "Validated once category is resolved on approval."
    checks.append({
        "key": "compliance_attributes",
        "label": "Compliance & Attributes",
        "passed": compliance_ok,
        "message": compliance_msg,
    })
    if not compliance_ok:
        blocking_errors.append(compliance_msg)

    return {
        "can_approve": len(blocking_errors) == 0,
        "checks": checks,
        "blocking_errors": blocking_errors,
        "norm_prod_attrs": norm_prod_attrs,
        "sku_listings": sku_listings,
    }


def approve_company_product(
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
    if not confirm_reviewed:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Admin review confirmation is required before approving and publishing.",
        )
    if resolve_category_id and create_suggested_category:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Choose either resolve_category_id or create_suggested_category, not both.",
        )
    if clear_delivery_policy_override and delivery_policy_override is not None:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Cannot provide both clear_delivery_policy_override and delivery_policy_override.",
        )
    norm_override = (
        dp_svc.normalize_policy_dict(delivery_policy_override)
        if delivery_policy_override is not None
        else None
    )
    norm_coin = (
        coin_svc.normalize_product_coin_config(coin_redemption)
        if coin_redemption is not None
        else None
    )
    has_reward_arg = purchase_reward is not None
    norm_reward = (
        pr_svc.normalize_purchase_reward_config(purchase_reward)
        if has_reward_arg
        else None
    )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                product = _assert_company_product_row(cur, product_id, for_update=True)
                seller_id = product.get("owner_seller_id")
                if not seller_id:
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Only company-owned products use this approval endpoint.")
                if product["approval_status"] != "SUBMITTED":
                    raise CommerceConflict(
                        "COMPANY_PRODUCT_NOT_EDITABLE",
                        f"Only SUBMITTED products can be approved (current: {product['approval_status']}).",
                    )

                cur.execute(
                    """
                    SELECT sb.status AS sb_status, b.is_active AS b_active, b.deleted_at AS b_deleted,
                           s.delivery_policy_json AS seller_delivery_policy_json
                      FROM public.commerce_seller_brands sb
                      JOIN public.commerce_brands b ON b.id = sb.brand_id
                      JOIN public.commerce_sellers s ON s.id = sb.seller_id
                     WHERE sb.seller_id = %s::uuid AND sb.brand_id = %s::uuid
                    """,
                    (str(seller_id), str(product["brand_id"])),
                )
                brand_row = cur.fetchone()
                if not brand_row or brand_row["sb_status"] != "APPROVED" or not brand_row["b_active"] or brand_row["b_deleted"] is not None:
                    raise CommerceError("COMPANY_BRAND_NOT_APPROVED", "Brand is not approved/active for this company.", status_code=422)
                seller_delivery_policy = brand_row.get("seller_delivery_policy_json")

                final_category_id = str(product["category_id"]) if product.get("category_id") else None
                cat_req_id = str(product["category_request_id"]) if product.get("category_request_id") else None

                if resolve_category_id:
                    final_category_id = resolve_category_id
                    if cat_req_id:
                        cur.execute(
                            "SELECT status FROM public.commerce_category_requests WHERE id = %s::uuid FOR UPDATE",
                            (cat_req_id,),
                        )
                        cr_row = cur.fetchone()
                        if cr_row and cr_row["status"] == "PENDING":
                            cur.execute(
                                """
                                UPDATE public.commerce_category_requests
                                   SET status = 'MAPPED',
                                       resolved_category_id = %s::uuid,
                                       review_note = %s,
                                       reviewed_by = %s::uuid,
                                       reviewed_at = NOW(),
                                       updated_at = NOW()
                                 WHERE id = %s::uuid
                                """,
                                (final_category_id, note, admin_id, cat_req_id),
                            )
                            _write_audit(
                                cur,
                                entity_type="CATEGORY_REQUEST",
                                entity_id=cat_req_id,
                                actor_user_id=admin_id,
                                action="APPROVE",
                                old_values={"status": "PENDING"},
                                new_values={"status": "MAPPED", "resolved_category_id": final_category_id},
                                reason=note,
                            )
                elif create_suggested_category:
                    if not cat_req_id:
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            "No suggested category request is attached to this product.",
                        )
                    cur.execute(
                        "SELECT * FROM public.commerce_category_requests WHERE id = %s::uuid FOR UPDATE",
                        (cat_req_id,),
                    )
                    cr_row = cur.fetchone()
                    if not cr_row:
                        raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Suggested category request not found.")
                    if cr_row["status"] in ("APPROVED", "MAPPED") and cr_row.get("resolved_category_id"):
                        final_category_id = str(cr_row["resolved_category_id"])
                    elif cr_row["status"] != "PENDING":
                        raise CommerceValidationError(
                            "COMMERCE_VALIDATION_ERROR",
                            f"Suggested category request is {cr_row['status']}.",
                        )
                    else:
                        target_parent = new_category_parent_id or (
                            str(cr_row["parent_category_id"]) if cr_row.get("parent_category_id") else None
                        )
                        if target_parent:
                            cur.execute(
                                "SELECT id, is_active FROM public.commerce_categories WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                                (target_parent,),
                            )
                            p_row = cur.fetchone()
                            if not p_row:
                                raise CommerceNotFound("COMMERCE_PARENT_CATEGORY_NOT_FOUND", "Parent category not found.")
                            if not p_row["is_active"]:
                                raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Parent category is inactive.")

                        cat_name = str(cr_row["requested_name"]).strip()
                        cat_slug = new_category_slug or slugify_name(cat_name)
                        cur.execute(
                            """
                            SELECT id, name, slug FROM public.commerce_categories
                             WHERE deleted_at IS NULL
                               AND (
                                   lower(slug) = lower(%s)
                                   OR (COALESCE(parent_id, '00000000-0000-0000-0000-000000000000'::uuid)
                                       = COALESCE(%s::uuid, '00000000-0000-0000-0000-000000000000'::uuid)
                                       AND lower(btrim(name)) = lower(btrim(%s)))
                               )
                             LIMIT 1
                            """,
                            (cat_slug, target_parent, cat_name),
                        )
                        dup_cat = cur.fetchone()
                        if dup_cat:
                            raise CommerceConflict(
                                "COMMERCE_DUPLICATE_CATEGORY",
                                f"Category '{dup_cat['name']}' (slug '{dup_cat['slug']}') already exists. Map to it instead.",
                            )
                        try:
                            cur.execute(
                                """
                                INSERT INTO public.commerce_categories
                                    (parent_id, slug, name, description, display_order, is_active, created_by, updated_by)
                                VALUES (%s::uuid, %s, %s, %s, 0, true, %s::uuid, %s::uuid)
                                RETURNING *
                                """,
                                (target_parent, cat_slug, cat_name, cr_row.get("description"), admin_id, admin_id),
                            )
                        except psycopg2.errors.UniqueViolation as exc:
                            raise CommerceConflict("COMMERCE_DUPLICATE_CATEGORY", "Category name or slug already exists.") from exc
                        created_cat = dict(cur.fetchone())
                        final_category_id = str(created_cat["id"])
                        _write_audit(
                            cur,
                            entity_type="CATEGORY",
                            entity_id=final_category_id,
                            actor_user_id=admin_id,
                            action="CREATE",
                            old_values=None,
                            new_values={"name": cat_name, "slug": cat_slug, "parent_id": target_parent, "is_active": True},
                        )
                        cur.execute(
                            """
                            UPDATE public.commerce_category_requests
                               SET status = 'APPROVED',
                                   resolved_category_id = %s::uuid,
                                   review_note = %s,
                                   reviewed_by = %s::uuid,
                                   reviewed_at = NOW(),
                                   updated_at = NOW()
                             WHERE id = %s::uuid
                            """,
                            (final_category_id, note, admin_id, cat_req_id),
                        )
                        _write_audit(
                            cur,
                            entity_type="CATEGORY_REQUEST",
                            entity_id=cat_req_id,
                            actor_user_id=admin_id,
                            action="APPROVE",
                            old_values={"status": "PENDING"},
                            new_values={"status": "APPROVED", "resolved_category_id": final_category_id},
                            reason=note,
                        )
                elif not final_category_id and cat_req_id:
                    cur.execute(
                        "SELECT status, resolved_category_id::text AS resolved_category_id FROM public.commerce_category_requests WHERE id = %s::uuid",
                        (cat_req_id,),
                    )
                    cr_row = cur.fetchone()
                    if cr_row and cr_row["status"] in ("APPROVED", "MAPPED") and cr_row.get("resolved_category_id"):
                        final_category_id = str(cr_row["resolved_category_id"])

                if not final_category_id:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "This product has an unresolved suggested category. Create the suggested category or map it to an existing category before approving.",
                    )

                cat_repo._lock_and_check_category_and_brand(
                    cur,
                    category_id=final_category_id,
                    brand_id=str(product["brand_id"]),
                    require_active=True,
                )
                readiness = _evaluate_product_publish_readiness_in_cur(
                    cur,
                    product=product,
                    final_category_id=final_category_id,
                    allow_pending_category_request=False,
                )
                if readiness["blocking_errors"]:
                    raise CommerceValidationError(
                        "COMMERCE_VALIDATION_ERROR",
                        "; ".join(readiness["blocking_errors"]),
                    )
                cur.execute(
                    """
                    SELECT sk.id::text AS sku_id, l.id::text AS listing_id
                      FROM public.commerce_skus sk
                      JOIN public.commerce_seller_listings l
                        ON l.sku_id = sk.id AND l.seller_id = %s::uuid AND l.deleted_at IS NULL
                     WHERE sk.product_id = %s::uuid AND sk.deleted_at IS NULL
                       FOR UPDATE OF sk, l
                    """,
                    (str(seller_id), product_id),
                )
                sku_listings = cur.fetchall()
                norm_prod_attrs = readiness["norm_prod_attrs"]

                if clear_delivery_policy_override:
                    final_prod_policy = None
                elif norm_override is not None:
                    final_prod_policy = norm_override
                else:
                    final_prod_policy = product.get("delivery_policy_json")

                resolved_dp = dp_svc.resolve_product_delivery_policy_in_cur(
                    cur,
                    product_policy=final_prod_policy,
                    seller_policy=seller_delivery_policy,
                )

                final_coin_enabled = (
                    norm_coin["is_coin_redeemable"]
                    if norm_coin is not None
                    else bool(product.get("is_coin_redeemable"))
                )
                final_coin_type = (
                    norm_coin["allowed_coin_type"]
                    if norm_coin is not None
                    else (product.get("allowed_coin_type") or "GOLD")
                )
                final_coin_bps = (
                    norm_coin["max_coin_discount_bps"]
                    if norm_coin is not None
                    else int(product.get("max_coin_discount_bps") or 0)
                )
                final_coin_silver = (
                    norm_coin["max_coin_redemption_silver"]
                    if norm_coin is not None
                    else int(product.get("max_coin_redemption_silver") or 0)
                )
                final_reward_policy = (
                    norm_reward
                    if has_reward_arg
                    else product.get("purchase_reward_policy_json")
                )

                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET category_id = %s::uuid,
                           attributes_json = %s,
                           delivery_policy_json = %s,
                           is_coin_redeemable = %s,
                           allowed_coin_type = %s,
                           max_coin_discount_bps = %s,
                           max_coin_redemption_silver = %s,
                           purchase_reward_policy_json = %s::jsonb,
                           approval_status = 'APPROVED',
                           status = 'ACTIVE',
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           review_note = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (
                        final_category_id,
                        Json(norm_prod_attrs),
                        Json(final_prod_policy) if final_prod_policy is not None else None,
                        final_coin_enabled,
                        final_coin_type,
                        final_coin_bps,
                        final_coin_silver,
                        Json(final_reward_policy) if final_reward_policy is not None else None,
                        admin_id,
                        note,
                        admin_id,
                        product_id,
                    ),
                )
                updated_product = dict(cur.fetchone())

                for row in sku_listings:
                    cur.execute(
                        """
                        UPDATE public.commerce_skus
                           SET status = 'ACTIVE', updated_by = %s::uuid, version = version + 1, updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (admin_id, row["sku_id"]),
                    )
                    cur.execute(
                        "SELECT 1 FROM public.commerce_seller_listings WHERE sku_id = %s::uuid AND is_default_offer = true AND deleted_at IS NULL",
                        (row["sku_id"],),
                    )
                    has_default = cur.fetchone() is not None
                    cur.execute(
                        """
                        UPDATE public.commerce_seller_listings
                           SET listing_status = 'ACTIVE',
                               is_default_offer = CASE WHEN %s THEN is_default_offer ELSE true END,
                               is_coin_redeemable = CASE WHEN %s THEN %s ELSE is_coin_redeemable END,
                               max_coin_redemption_silver = CASE WHEN %s THEN %s ELSE max_coin_redemption_silver END,
                               updated_by = %s::uuid,
                               version = version + 1,
                               updated_at = NOW()
                         WHERE id = %s::uuid
                        """,
                        (
                            has_default,
                            norm_coin is not None,
                            final_coin_enabled,
                            norm_coin is not None,
                            final_coin_silver,
                            admin_id,
                            row["listing_id"],
                        ),
                    )

                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=admin_id,
                    action="APPROVE",
                    old_values={"approval_status": product["approval_status"], "status": product["status"], "category_id": str(product["category_id"]) if product.get("category_id") else None, "delivery_policy": product.get("delivery_policy_json"), "is_coin_redeemable": bool(product.get("is_coin_redeemable")), "max_coin_discount_bps": int(product.get("max_coin_discount_bps") or 0), "max_coin_redemption_silver": int(product.get("max_coin_redemption_silver") or 0), "purchase_reward_policy": product.get("purchase_reward_policy_json")},
                    new_values={"approval_status": "APPROVED", "status": "ACTIVE", "category_id": final_category_id, "review_confirmed": True, "delivery_policy_source": resolved_dp["effective"]["source"], "effective_delivery_policy": resolved_dp["effective"], "is_coin_redeemable": final_coin_enabled, "max_coin_discount_bps": final_coin_bps, "max_coin_redemption_silver": final_coin_silver, "purchase_reward_policy": final_reward_policy},
                    reason=note,
                )
                out = _serialize(updated_product)
                out["delivery_policy"] = resolved_dp
                curr_cfg = get_active_currency_config(cur=cur)
                out["coin_redemption"] = coin_svc.build_product_coin_summary(updated_product, [], cfg=curr_cfg)
                out["purchase_reward"] = pr_svc.build_product_purchase_reward_summary(updated_product, [], cfg=curr_cfg)
                return out
    finally:
        conn.close()


def _review_company_product_feedback(
    product_id: str,
    admin_id: str,
    *,
    target_approval_status: str,
    target_product_status: str,
    audit_action: str,
    note: str,
) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                product = _assert_company_product_row(cur, product_id, for_update=True)
                if not product.get("owner_seller_id"):
                    raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Only company-owned products use this review endpoint.")
                if product["approval_status"] != "SUBMITTED":
                    raise CommerceConflict(
                        "COMPANY_PRODUCT_NOT_EDITABLE",
                        f"Only SUBMITTED products can be reviewed (current: {product['approval_status']}).",
                    )
                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET approval_status = %s,
                           status = %s,
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           review_note = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (target_approval_status, target_product_status, admin_id, note, admin_id, product_id),
                )
                updated = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=admin_id,
                    action=audit_action,
                    old_values={"approval_status": product["approval_status"], "status": product["status"]},
                    new_values={"approval_status": target_approval_status, "status": target_product_status},
                    reason=note,
                )
                return _serialize(updated)
    finally:
        conn.close()


def request_changes_company_product(product_id: str, admin_id: str, *, note: str) -> dict[str, Any]:
    return _review_company_product_feedback(
        product_id,
        admin_id,
        target_approval_status="CHANGES_REQUESTED",
        target_product_status="DRAFT",
        audit_action="REQUEST_CHANGES",
        note=note,
    )


def reject_company_product(product_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    return _review_company_product_feedback(
        product_id,
        admin_id,
        target_approval_status="REJECTED",
        target_product_status="INACTIVE",
        audit_action="REJECT",
        note=reason,
    )


# --- PRD-003: Automatic Unique SKU Code Generation ---

def generate_unique_sku_code(product_id: str, seller_code: str) -> str:
    """Generate a unique uppercase SKU code guaranteed not to collide with active commerce_skus."""
    import re
    import uuid as uuid_mod

    prefix = re.sub(r"[^A-Za-z0-9]+", "", (seller_code or "SLR").upper())[:8] or "SLR"
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            for _ in range(10):
                candidate = f"{prefix}-{uuid_mod.uuid4().hex[:8].upper()}"
                cur.execute(
                    "SELECT 1 FROM public.commerce_skus WHERE lower(sku_code) = lower(%s) AND deleted_at IS NULL",
                    (candidate,),
                )
                if not cur.fetchone():
                    return candidate
            return f"{prefix}-{uuid_mod.uuid4().hex[:12].upper()}"
    finally:
        conn.close()


# --- PRD-006: Reopen Approved Product for Structural Edits (Requires Re-approval) ---

def reopen_approved_product_for_edit(seller_id: str, actor_id: str, product_id: str) -> dict[str, Any]:
    """Move an APPROVED product back to CHANGES_REQUESTED/DRAFT and pause live listings until re-approved."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                product = _assert_company_product_row(cur, product_id, seller_id=seller_id, for_update=True)
                if product["approval_status"] != "APPROVED":
                    raise CommerceConflict(
                        "COMPANY_PRODUCT_NOT_EDITABLE",
                        f"Only APPROVED products can be reopened for edit (current: {product['approval_status']}).",
                    )
                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET approval_status = 'CHANGES_REQUESTED',
                           status = 'DRAFT',
                           review_note = 'Reopened by company for editing (requires admin re-approval)',
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (actor_id, product_id),
                )
                updated = dict(cur.fetchone())
                cur.execute(
                    """
                    UPDATE public.commerce_skus
                       SET status = 'DRAFT', updated_by = %s::uuid, version = version + 1, updated_at = NOW()
                     WHERE product_id = %s::uuid AND deleted_at IS NULL
                    """,
                    (actor_id, product_id),
                )
                cur.execute(
                    """
                    UPDATE public.commerce_seller_listings
                       SET listing_status = 'PAUSED',
                           is_default_offer = false,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE seller_id = %s::uuid
                       AND deleted_at IS NULL
                       AND sku_id IN (SELECT id FROM public.commerce_skus WHERE product_id = %s::uuid AND deleted_at IS NULL)
                    """,
                    (actor_id, seller_id, product_id),
                )
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=actor_id,
                    action="REQUEST_CHANGES",
                    old_values={"approval_status": "APPROVED", "status": product["status"]},
                    new_values={"approval_status": "CHANGES_REQUESTED", "status": "DRAFT"},
                    reason="Reopened by company for edit",
                )
                return _serialize(updated)
    finally:
        conn.close()


# --- PRD-008: Configurable Max Product Images (via platform_settings) ---

_MAX_IMAGES_KEY = "commerce_max_product_images"
_LOW_STOCK_THRESHOLD_KEY = "commerce_low_stock_threshold"


def get_low_stock_threshold() -> int:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            return cat_repo.get_low_stock_threshold_in_cur(cur)
    finally:
        conn.close()


def set_low_stock_threshold(threshold: int) -> int:
    clamped = max(1, min(1000, int(threshold)))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.platform_settings (key, value)
                    VALUES (%s, %s)
                    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                    """,
                    (_LOW_STOCK_THRESHOLD_KEY, str(clamped)),
                )
        return clamped
    finally:
        conn.close()


def get_max_product_images() -> int:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT value FROM public.platform_settings WHERE key = %s", (_MAX_IMAGES_KEY,))
            row = cur.fetchone()
            if not row or row[0] is None:
                return 10
            try:
                val = int(str(row[0]).strip())
                return max(1, min(50, val))
            except ValueError:
                return 10
    finally:
        conn.close()


def set_max_product_images(max_images: int) -> int:
    clamped = max(1, min(50, int(max_images)))
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.platform_settings (key, value)
                    VALUES (%s, %s)
                    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                    """,
                    (_MAX_IMAGES_KEY, str(clamped)),
                )
        return clamped
    finally:
        conn.close()


def count_product_media(product_id: str) -> int:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT count(*)::int FROM public.commerce_product_media WHERE product_id = %s::uuid",
                (product_id,),
            )
            return int(cur.fetchone()[0])
    finally:
        conn.close()


# --- PRD-001: Company Category Requests & Admin Approval / Mapping ---

def list_company_category_requests(seller_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT cr.*,
                       pc.name AS parent_category_name,
                       rc.name AS resolved_category_name
                  FROM public.commerce_category_requests cr
                  LEFT JOIN public.commerce_categories pc ON pc.id = cr.parent_category_id
                  LEFT JOIN public.commerce_categories rc ON rc.id = cr.resolved_category_id
                 WHERE cr.seller_id = %s::uuid
                 ORDER BY cr.created_at DESC
                """,
                (seller_id,),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": len(items)}
    finally:
        conn.close()


def find_or_create_inline_category_request(
    seller_id: str,
    actor_id: str,
    *,
    requested_name: str,
    parent_category_id: Optional[str] = None,
    description: Optional[str] = None,
) -> dict[str, Any]:
    """Find an existing seller PENDING request or create one, rejecting duplicate existing categories."""
    clean_name = requested_name.strip()
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, name FROM public.commerce_categories
                 WHERE deleted_at IS NULL
                   AND (
                       lower(slug) = lower(%s)
                       OR (COALESCE(parent_id, '00000000-0000-0000-0000-000000000000'::uuid)
                           = COALESCE(%s::uuid, '00000000-0000-0000-0000-000000000000'::uuid)
                           AND lower(btrim(name)) = lower(btrim(%s)))
                   )
                 LIMIT 1
                """,
                (slugify_name(clean_name), parent_category_id, clean_name),
            )
            existing_cat = cur.fetchone()
            if existing_cat:
                raise CommerceConflict(
                    "COMMERCE_DUPLICATE_CATEGORY",
                    f"Category '{existing_cat['name']}' already exists. Select it from the category list instead.",
                )

            cur.execute(
                """
                SELECT * FROM public.commerce_category_requests
                 WHERE seller_id = %s::uuid
                   AND status = 'PENDING'
                   AND lower(btrim(requested_name)) = lower(btrim(%s))
                 ORDER BY created_at DESC
                 LIMIT 1
                """,
                (seller_id, clean_name),
            )
            existing_req = cur.fetchone()
            if existing_req:
                return _serialize(dict(existing_req))
    finally:
        conn.close()
    return create_company_category_request(
        seller_id,
        actor_id,
        requested_name=clean_name,
        parent_category_id=parent_category_id,
        description=description,
    )


def create_company_category_request(
    seller_id: str,
    actor_id: str,
    *,
    requested_name: str,
    parent_category_id: Optional[str] = None,
    description: Optional[str] = None,
) -> dict[str, Any]:
    clean_name = requested_name.strip()
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                if parent_category_id:
                    cur.execute(
                        "SELECT 1 FROM public.commerce_categories WHERE id = %s::uuid AND deleted_at IS NULL",
                        (parent_category_id,),
                    )
                    if not cur.fetchone():
                        raise CommerceNotFound("COMMERCE_PARENT_CATEGORY_NOT_FOUND", "Parent category not found")

                cur.execute(
                    """
                    SELECT 1 FROM public.commerce_category_requests
                     WHERE seller_id = %s::uuid
                       AND status = 'PENDING'
                       AND LOWER(btrim(requested_name)) = LOWER(btrim(%s))
                    """,
                    (seller_id, clean_name),
                )
                if cur.fetchone():
                    raise CommerceConflict(
                        "COMMERCE_DUPLICATE_CATEGORY",
                        f"You already have a pending request for '{clean_name}'.",
                    )

                cur.execute(
                    """
                    INSERT INTO public.commerce_category_requests
                        (seller_id, requested_name, parent_category_id, description, status, submitted_by)
                    VALUES (%s::uuid, %s, %s::uuid, %s, 'PENDING', %s::uuid)
                    RETURNING *
                    """,
                    (seller_id, clean_name, parent_category_id, description, actor_id),
                )
                row = dict(cur.fetchone())
                _write_audit(
                    cur,
                    entity_type="CATEGORY_REQUEST",
                    entity_id=str(row["id"]),
                    actor_user_id=actor_id,
                    action="CREATE",
                    old_values=None,
                    new_values={"seller_id": seller_id, "requested_name": clean_name, "status": "PENDING"},
                )
                return _serialize(row)
    finally:
        conn.close()


def list_admin_category_requests(
    *,
    status: Optional[str] = None,
    q: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    clauses: list[str] = []
    params: list[Any] = []
    if status:
        clauses.append("cr.status = %s")
        params.append(status)
    if q and q.strip():
        like = f"%{q.strip()}%"
        clauses.append("(cr.requested_name ILIKE %s OR s.display_name ILIKE %s)")
        params.extend([like, like])
    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                f"""
                SELECT count(*)::int AS total
                  FROM public.commerce_category_requests cr
                  JOIN public.commerce_sellers s ON s.id = cr.seller_id
                  {where_sql}
                """,
                tuple(params),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                f"""
                SELECT cr.*,
                       s.display_name AS seller_name,
                       s.seller_code,
                       pc.name AS parent_category_name,
                       rc.name AS resolved_category_name
                  FROM public.commerce_category_requests cr
                  JOIN public.commerce_sellers s ON s.id = cr.seller_id
                  LEFT JOIN public.commerce_categories pc ON pc.id = cr.parent_category_id
                  LEFT JOIN public.commerce_categories rc ON rc.id = cr.resolved_category_id
                  {where_sql}
                 ORDER BY CASE cr.status WHEN 'PENDING' THEN 0 ELSE 1 END, cr.created_at DESC
                 LIMIT %s OFFSET %s
                """,
                tuple(params) + (limit, offset),
            )
            items = [_serialize(dict(r)) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def approve_or_map_category_request(
    request_id: str,
    admin_id: str,
    *,
    map_to_category_id: Optional[str] = None,
    slug: Optional[str] = None,
    note: Optional[str] = None,
) -> dict[str, Any]:
    """Approve a category request by creating a new active category or mapping to an existing category."""
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_category_requests WHERE id = %s::uuid FOR UPDATE",
                    (request_id,),
                )
                req = cur.fetchone()
                if not req:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category request not found")
                if req["status"] != "PENDING":
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Category request is already {req['status']}.",
                    )

        if map_to_category_id:
            target_cat = cat_repo.get_category(map_to_category_id, include_deleted=False)
            if not target_cat.get("is_active"):
                raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Target category must be active")
            resolved_id = str(target_cat["id"])
            new_status = "MAPPED"
        else:
            created_cat = cat_repo.create_category(
                admin_id,
                {
                    "parent_id": str(req["parent_category_id"]) if req.get("parent_category_id") else None,
                    "name": req["requested_name"],
                    "slug": slug or slugify_name(req["requested_name"]),
                    "description": req.get("description"),
                    "is_active": True,
                },
            )
            resolved_id = str(created_cat["id"])
            new_status = "APPROVED"

        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    UPDATE public.commerce_category_requests
                       SET status = %s,
                           resolved_category_id = %s::uuid,
                           review_note = %s,
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (new_status, resolved_id, note, admin_id, request_id),
                )
                updated = dict(cur.fetchone())
                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET category_id = %s::uuid,
                           updated_by = %s::uuid,
                           updated_at = NOW()
                     WHERE category_request_id = %s::uuid
                       AND category_id IS NULL
                       AND deleted_at IS NULL
                    """,
                    (resolved_id, admin_id, request_id),
                )
                _write_audit(
                    cur,
                    entity_type="CATEGORY_REQUEST",
                    entity_id=request_id,
                    actor_user_id=admin_id,
                    action="APPROVE",
                    old_values={"status": "PENDING"},
                    new_values={"status": new_status, "resolved_category_id": resolved_id},
                    reason=note,
                )
                return _serialize(updated)
    finally:
        conn.close()


def reject_category_request(request_id: str, admin_id: str, *, reason: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT * FROM public.commerce_category_requests WHERE id = %s::uuid FOR UPDATE",
                    (request_id,),
                )
                req = cur.fetchone()
                if not req:
                    raise CommerceNotFound("COMMERCE_CATEGORY_NOT_FOUND", "Category request not found")
                if req["status"] != "PENDING":
                    raise CommerceConflict(
                        "COMMERCE_VERSION_CONFLICT",
                        f"Category request is already {req['status']}.",
                    )
                cur.execute(
                    """
                    UPDATE public.commerce_category_requests
                       SET status = 'REJECTED',
                           review_note = %s,
                           reviewed_by = %s::uuid,
                           reviewed_at = NOW(),
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (reason, admin_id, request_id),
                )
                updated = dict(cur.fetchone())
                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET category_id = %s::uuid,
                           updated_by = %s::uuid,
                           updated_at = NOW()
                     WHERE category_request_id = %s::uuid
                       AND category_id IS NULL
                       AND deleted_at IS NULL
                    """,
                    (resolved_id, admin_id, request_id),
                )
                _write_audit(
                    cur,
                    entity_type="CATEGORY_REQUEST",
                    entity_id=request_id,
                    actor_user_id=admin_id,
                    action="REJECT",
                    old_values={"status": "PENDING"},
                    new_values={"status": "REJECTED"},
                    reason=reason,
                )
                return _serialize(updated)
    finally:
        conn.close()
