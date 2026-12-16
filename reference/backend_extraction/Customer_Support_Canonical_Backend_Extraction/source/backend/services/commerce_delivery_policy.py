"""Reusable Delivery Policy & Platform Fee Service (Product > Company > Global)."""
from __future__ import annotations

from typing import Any, Optional

from psycopg2.extras import Json, RealDictCursor

from repositories.commerce_catalog import (
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
    _write_audit,
)
from repositories.profiles import _get_connection
from services.commerce_inventory import _canonical_admin_id

_DELIVERY_MODES = {"FIXED", "ALWAYS_FREE", "FREE_ABOVE_THRESHOLD"}

_GLOBAL_MODE_KEY = "commerce_global_delivery_mode"
_GLOBAL_FEE_KEY = "commerce_global_delivery_fee_paise"
_GLOBAL_THRESHOLD_KEY = "commerce_global_free_delivery_threshold_paise"
_PLATFORM_FEE_KEY = "commerce_platform_fee_paise"

_DEFAULT_GLOBAL_CONFIG = {
    "mode": "FREE_ABOVE_THRESHOLD",
    "delivery_fee_paise": 4900,
    "free_delivery_threshold_paise": 99900,
    "platform_fee_paise": 0,
}


def format_policy_summary(policy: dict[str, Any]) -> str:
    mode = str(policy.get("mode") or "ALWAYS_FREE").upper()
    fee_paise = int(policy.get("delivery_fee_paise") or 0)
    threshold_paise = policy.get("free_delivery_threshold_paise")
    if mode == "ALWAYS_FREE" or fee_paise <= 0:
        if mode == "FREE_ABOVE_THRESHOLD" and fee_paise > 0 and threshold_paise:
            return f"₹{fee_paise / 100:.2f} (Free above ₹{int(threshold_paise) / 100:.2f})"
        return "Always Free Delivery"
    if mode == "FIXED":
        return f"Fixed ₹{fee_paise / 100:.2f} delivery"
    if mode == "FREE_ABOVE_THRESHOLD" and threshold_paise is not None:
        return f"₹{fee_paise / 100:.2f} (Free above ₹{int(threshold_paise) / 100:.2f})"
    return f"Fixed ₹{fee_paise / 100:.2f} delivery"


def normalize_policy_dict(raw: Any) -> Optional[dict[str, Any]]:
    """Validate and normalize a delivery policy rule dict; return None if unset/empty."""
    if raw is None or raw == {}:
        return None
    if not isinstance(raw, dict):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Delivery policy must be an object.")
    mode = str(raw.get("mode") or "").strip().upper()
    if mode not in _DELIVERY_MODES:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            f"Unsupported delivery policy mode '{mode}'. Use FIXED, ALWAYS_FREE, or FREE_ABOVE_THRESHOLD.",
        )
    if mode == "ALWAYS_FREE":
        return {
            "mode": "ALWAYS_FREE",
            "delivery_fee_paise": 0,
            "free_delivery_threshold_paise": None,
        }
    fee_paise = int(raw.get("delivery_fee_paise") or 0)
    if fee_paise < 0 or fee_paise > 500_000:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "delivery_fee_paise must be between 0 and 500000.",
        )
    if mode == "FIXED":
        return {
            "mode": "FIXED",
            "delivery_fee_paise": fee_paise,
            "free_delivery_threshold_paise": None,
        }
    raw_threshold = raw.get("free_delivery_threshold_paise")
    if raw_threshold is None or int(raw_threshold) <= 0:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "free_delivery_threshold_paise must be > 0 when mode is FREE_ABOVE_THRESHOLD.",
        )
    threshold_paise = int(raw_threshold)
    if threshold_paise > 50_000_000:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "free_delivery_threshold_paise cannot exceed 50000000.",
        )
    return {
        "mode": "FREE_ABOVE_THRESHOLD",
        "delivery_fee_paise": fee_paise,
        "free_delivery_threshold_paise": threshold_paise,
    }


def _safe_int(val: Any, default: int, *, low: int, high: int) -> int:
    try:
        parsed = int(str(val).strip())
        return max(low, min(high, parsed))
    except (TypeError, ValueError):
        return default


def get_global_delivery_and_fee_config_in_cur(cur) -> dict[str, Any]:
    cur.execute(
        """
        SELECT key, value
          FROM public.platform_settings
         WHERE key = ANY(%s)
        """,
        ([_GLOBAL_MODE_KEY, _GLOBAL_FEE_KEY, _GLOBAL_THRESHOLD_KEY, _PLATFORM_FEE_KEY],),
    )
    kv = {
        (r["key"] if isinstance(r, dict) else r[0]): (r["value"] if isinstance(r, dict) else r[1])
        for r in cur.fetchall()
    }

    raw_mode = str(kv.get(_GLOBAL_MODE_KEY) or _DEFAULT_GLOBAL_CONFIG["mode"]).strip().upper()
    if raw_mode not in _DELIVERY_MODES:
        raw_mode = _DEFAULT_GLOBAL_CONFIG["mode"]

    fee_paise = _safe_int(
        kv.get(_GLOBAL_FEE_KEY),
        _DEFAULT_GLOBAL_CONFIG["delivery_fee_paise"],
        low=0,
        high=500_000,
    )
    threshold_paise: Optional[int] = _safe_int(
        kv.get(_GLOBAL_THRESHOLD_KEY),
        _DEFAULT_GLOBAL_CONFIG["free_delivery_threshold_paise"],
        low=1,
        high=50_000_000,
    )
    if raw_mode == "ALWAYS_FREE":
        fee_paise = 0
        threshold_paise = None
    elif raw_mode == "FIXED":
        threshold_paise = None

    platform_fee_paise = _safe_int(
        kv.get(_PLATFORM_FEE_KEY),
        _DEFAULT_GLOBAL_CONFIG["platform_fee_paise"],
        low=0,
        high=100_000,
    )
    policy = {
        "mode": raw_mode,
        "delivery_fee_paise": fee_paise,
        "free_delivery_threshold_paise": threshold_paise,
    }
    return {
        **policy,
        "summary": format_policy_summary(policy),
        "platform_fee_paise": platform_fee_paise,
    }


def get_global_delivery_and_fee_config() -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            return get_global_delivery_and_fee_config_in_cur(cur)
    finally:
        conn.close()


def _evaluate_rule_for_group_subtotal(
    effective: dict[str, Any],
    group_subtotal_paise: int,
) -> tuple[int, int]:
    """Return (original_fee_paise, payable_fee_paise) for a resolved rule against a group subtotal."""
    mode = str(effective.get("mode") or "ALWAYS_FREE").upper()
    fee_paise = max(0, int(effective.get("delivery_fee_paise") or 0))
    if mode == "ALWAYS_FREE" or fee_paise <= 0:
        return 0, 0
    if mode == "FIXED":
        return fee_paise, fee_paise
    threshold_paise = int(effective.get("free_delivery_threshold_paise") or 0)
    if threshold_paise > 0 and group_subtotal_paise >= threshold_paise:
        return fee_paise, 0
    return fee_paise, fee_paise


def calculate_cart_delivery_and_fees_in_cur(
    cur,
    cart_rows: list[dict[str, Any]],
    *,
    global_config: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """Resolve Product > Company > Global policies per cart item and calculate fees per fulfilment group.

    Grouping rules:
    - HEALTH_TRIBE fulfilment listings share one HEALTH_TRIBE group across sellers.
    - PARTNER fulfilment listings are grouped per seller_id so multiple items from the same partner incur at most one delivery charge.
    """
    cfg = global_config or get_global_delivery_and_fee_config_in_cur(cur)
    if not cart_rows:
        return {
            "delivery_fee_paise": 0,
            "delivery_original_fee_paise": 0,
            "delivery_saving_paise": 0,
            "platform_fee_paise": 0,
            "groups": [],
            "line_policies": {},
            "global_config": cfg,
        }

    line_policies: dict[str, dict[str, Any]] = {}
    grouped: dict[str, dict[str, Any]] = {}

    for row in cart_rows:
        line_id = str(row["id"])
        fulfilment_mode = str(row.get("fulfilment_mode") or "PARTNER").strip().upper()
        if fulfilment_mode == "HEALTH_TRIBE":
            group_key = "HEALTH_TRIBE"
            group_label = "Health Tribe Fulfilment"
        else:
            seller_id = str(row.get("seller_id") or "")
            group_key = f"PARTNER:{seller_id}"
            group_label = str(row.get("seller_name") or "Partner Fulfilment")

        resolved = resolve_product_delivery_policy_in_cur(
            cur,
            product_policy=row.get("product_delivery_policy_json"),
            seller_policy=row.get("seller_delivery_policy_json"),
            global_config=cfg,
        )
        effective = resolved["effective"]
        line_policies[line_id] = effective

        qty = int(row.get("quantity") or 0)
        unit_price = int(row.get("selling_price_paise") or 0)
        line_subtotal = int(row.get("line_subtotal_paise") if row.get("line_subtotal_paise") is not None else unit_price * qty)

        grp = grouped.setdefault(
            group_key,
            {
                "group_key": group_key,
                "fulfilment_mode": fulfilment_mode,
                "label": group_label,
                "seller_id": None if fulfilment_mode == "HEALTH_TRIBE" else str(row.get("seller_id") or ""),
                "subtotal_paise": 0,
                "item_ids": [],
                "effective_rules": [],
            },
        )
        grp["subtotal_paise"] += line_subtotal
        grp["item_ids"].append(line_id)
        grp["effective_rules"].append(effective)

    groups_out: list[dict[str, Any]] = []
    total_delivery = 0
    total_orig = 0
    total_saving = 0

    for grp in grouped.values():
        g_sub = int(grp["subtotal_paise"])
        orig_fees: list[int] = []
        payable_fees: list[int] = []
        for eff in grp["effective_rules"]:
            orig_f, pay_f = _evaluate_rule_for_group_subtotal(eff, g_sub)
            orig_fees.append(orig_f)
            payable_fees.append(pay_f)

        # Charge at most one delivery fee per fulfilment group (no duplicate item charges).
        group_fee = max(payable_fees) if payable_fees else 0
        group_orig = max(orig_fees) if orig_fees else 0
        group_saving = max(0, group_orig - group_fee)

        total_delivery += group_fee
        total_orig += group_orig
        total_saving += group_saving

        groups_out.append({
            "group_key": grp["group_key"],
            "fulfilment_mode": grp["fulfilment_mode"],
            "label": grp["label"],
            "seller_id": grp["seller_id"],
            "item_count": len(grp["item_ids"]),
            "subtotal_paise": g_sub,
            "delivery_fee_paise": group_fee,
            "original_delivery_fee_paise": group_orig,
            "delivery_saving_paise": group_saving,
        })

    return {
        "delivery_fee_paise": total_delivery,
        "delivery_original_fee_paise": total_orig,
        "delivery_saving_paise": total_saving,
        "platform_fee_paise": int(cfg["platform_fee_paise"]),
        "groups": groups_out,
        "line_policies": line_policies,
        "global_config": cfg,
    }


def resolve_product_delivery_policy_in_cur(
    cur,
    *,
    product_policy: Any,
    seller_policy: Any,
    global_config: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """Resolve effective delivery policy using strict Product > Company > Global priority."""
    cfg = global_config or get_global_delivery_and_fee_config_in_cur(cur)
    prod_norm = normalize_policy_dict(product_policy)
    comp_norm = normalize_policy_dict(seller_policy)
    glob_norm = {
        "mode": cfg["mode"],
        "delivery_fee_paise": cfg["delivery_fee_paise"],
        "free_delivery_threshold_paise": cfg["free_delivery_threshold_paise"],
    }

    if prod_norm is not None:
        source = "PRODUCT"
        effective_core = prod_norm
    elif comp_norm is not None:
        source = "COMPANY"
        effective_core = comp_norm
    else:
        source = "GLOBAL"
        effective_core = glob_norm

    return {
        "effective": {
            **effective_core,
            "source": source,
            "summary": format_policy_summary(effective_core),
        },
        "product_override": (
            {**prod_norm, "summary": format_policy_summary(prod_norm)}
            if prod_norm is not None
            else None
        ),
        "company_policy": (
            {**comp_norm, "summary": format_policy_summary(comp_norm)}
            if comp_norm is not None
            else None
        ),
        "global_policy": {
            **glob_norm,
            "summary": format_policy_summary(glob_norm),
        },
        "platform_fee_paise": int(cfg["platform_fee_paise"]),
    }


def update_global_delivery_and_fee_config(admin_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    _canonical_admin_id(admin_id)
    norm = normalize_policy_dict(payload)
    if norm is None:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "Global delivery policy is required.")
    platform_fee_paise = int(payload.get("platform_fee_paise") or 0)
    if platform_fee_paise < 0 or platform_fee_paise > 100_000:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "platform_fee_paise must be between 0 and 100000.",
        )

    pairs = [
        (_GLOBAL_MODE_KEY, norm["mode"]),
        (_GLOBAL_FEE_KEY, str(norm["delivery_fee_paise"])),
        (
            _GLOBAL_THRESHOLD_KEY,
            str(norm["free_delivery_threshold_paise"])
            if norm.get("free_delivery_threshold_paise") is not None
            else "",
        ),
        (_PLATFORM_FEE_KEY, str(platform_fee_paise)),
    ]
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                for key, val in pairs:
                    cur.execute(
                        """
                        INSERT INTO public.platform_settings (key, value)
                        VALUES (%s, %s)
                        ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                        """,
                        (key, val),
                    )
                return get_global_delivery_and_fee_config_in_cur(cur)
    finally:
        conn.close()


def update_company_delivery_policy(
    seller_id: str,
    admin_id: str,
    *,
    inherit: bool,
    policy: Optional[dict[str, Any]] = None,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = _canonical_admin_id(admin_id)
    norm = None if inherit else normalize_policy_dict(policy)
    if not inherit and norm is None:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Provide a delivery policy or set inherit=true.",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    "SELECT id, delivery_policy_json FROM public.commerce_sellers WHERE id = %s::uuid AND deleted_at IS NULL FOR UPDATE",
                    (seller_id,),
                )
                seller = cur.fetchone()
                if not seller:
                    raise CommerceNotFound("COMMERCE_SELLER_NOT_FOUND", "Company/seller not found")
                old_pol = seller.get("delivery_policy_json")
                cur.execute(
                    """
                    UPDATE public.commerce_sellers
                       SET delivery_policy_json = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (Json(norm) if norm is not None else None, canonical_admin, seller_id),
                )
                updated = _serialize(dict(cur.fetchone()))
                _write_audit(
                    cur,
                    entity_type="SELLER",
                    entity_id=seller_id,
                    actor_user_id=canonical_admin,
                    action="UPDATE",
                    old_values={"delivery_policy": old_pol},
                    new_values={"delivery_policy": norm},
                    reason=reason or "Updated company delivery policy",
                )
                cfg = get_global_delivery_and_fee_config_in_cur(cur)
                return {
                    "seller": updated,
                    "resolved": resolve_product_delivery_policy_in_cur(
                        cur,
                        product_policy=None,
                        seller_policy=norm,
                        global_config=cfg,
                    ),
                }
    finally:
        conn.close()


def update_product_delivery_policy(
    product_id: str,
    admin_id: str,
    *,
    inherit: bool,
    policy: Optional[dict[str, Any]] = None,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    canonical_admin = _canonical_admin_id(admin_id)
    norm = None if inherit else normalize_policy_dict(policy)
    if not inherit and norm is None:
        raise CommerceValidationError(
            "COMMERCE_VALIDATION_ERROR",
            "Provide a delivery policy or set inherit=true.",
        )
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT p.id, p.owner_seller_id, p.approval_status, p.delivery_policy_json,
                           s.delivery_policy_json AS seller_delivery_policy_json
                      FROM public.commerce_products p
                      LEFT JOIN public.commerce_sellers s ON s.id = p.owner_seller_id AND s.deleted_at IS NULL
                     WHERE p.id = %s::uuid AND p.deleted_at IS NULL
                       FOR UPDATE OF p
                    """,
                    (product_id,),
                )
                prod = cur.fetchone()
                if not prod:
                    raise CommerceNotFound("COMMERCE_PRODUCT_NOT_FOUND", "Product not found")
                old_pol = prod.get("delivery_policy_json")
                cur.execute(
                    """
                    UPDATE public.commerce_products
                       SET delivery_policy_json = %s,
                           updated_by = %s::uuid,
                           version = version + 1,
                           updated_at = NOW()
                     WHERE id = %s::uuid
                    RETURNING *
                    """,
                    (Json(norm) if norm is not None else None, canonical_admin, product_id),
                )
                updated = _serialize(dict(cur.fetchone()))
                _write_audit(
                    cur,
                    entity_type="PRODUCT",
                    entity_id=product_id,
                    actor_user_id=canonical_admin,
                    action="UPDATE",
                    old_values={"delivery_policy": old_pol},
                    new_values={"delivery_policy": norm},
                    reason=reason or "Updated product delivery policy",
                )
                resolved = resolve_product_delivery_policy_in_cur(
                    cur,
                    product_policy=norm,
                    seller_policy=prod.get("seller_delivery_policy_json"),
                )
                return {
                    "product": updated,
                    "delivery_policy": resolved,
                }
    finally:
        conn.close()
