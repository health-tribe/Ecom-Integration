"""PostgreSQL repository for Phase 2A — Minimal Inventory Management."""
from __future__ import annotations

from typing import Any, Optional

import psycopg2
from psycopg2.extras import RealDictCursor

from repositories.commerce_catalog import (
    CommerceConflict,
    CommerceNotFound,
    CommerceValidationError,
    _serialize,
)
from repositories.profiles import _get_connection


def _format_balance(row: dict[str, Any]) -> dict[str, Any]:
    out = _serialize(row)
    out["available"] = int(out["on_hand"]) - int(out["reserved"])
    return out


def _insert_ledger(
    cur,
    *,
    balance_id: str,
    reservation_id: Optional[str],
    action: str,
    delta_on_hand: int,
    delta_reserved: int,
    on_hand_after: int,
    reserved_after: int,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
    order_id: Optional[str] = None,
) -> None:
    cur.execute(
        """
        INSERT INTO public.commerce_inventory_ledger
            (balance_id, reservation_id, order_id, action, delta_on_hand, delta_reserved,
             on_hand_after, reserved_after, actor_user_id, reason)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s::uuid, %s)
        """,
        (
            balance_id,
            reservation_id,
            order_id,
            action,
            delta_on_hand,
            delta_reserved,
            on_hand_after,
            reserved_after,
            actor_user_id,
            reason,
        ),
    )


def _expire_stale_reservations_in_cur(cur, balance: dict[str, Any]) -> dict[str, Any]:
    """Expire overdue ACTIVE reservations for an already-locked balance row."""
    cur.execute(
        """
        SELECT r.*
          FROM public.commerce_inventory_reservations r
         WHERE r.balance_id = %s::uuid
           AND r.status = 'ACTIVE'
           AND r.expires_at <= NOW()
           AND NOT EXISTS (
               SELECT 1
                 FROM public.commerce_checkouts c
                WHERE c.status = 'PENDING_PAYMENT'
                  AND c.payment_status = 'PAYMENT_PROCESSING'
                  AND (c.reservation_id = r.id OR c.reservation_ids_json ? r.id::text)
           )
         ORDER BY r.id ASC
           FOR UPDATE OF r
        """,
        (str(balance["id"]),),
    )
    stale = [dict(r) for r in cur.fetchall()]
    if not stale:
        return balance

    cur_reserved = int(balance["reserved"])
    cur_on_hand = int(balance["on_hand"])
    for res in stale:
        qty = int(res["quantity"])
        cur_reserved -= qty
        if cur_reserved < 0:
            raise CommerceConflict(
                "COMMERCE_RESERVATION_CONFLICT",
                "Inventory reserved counter inconsistency during expiry",
            )
        cur.execute(
            """
            UPDATE public.commerce_inventory_reservations
               SET status = 'EXPIRED', updated_at = NOW()
             WHERE id = %s::uuid
            """,
            (str(res["id"]),),
        )
        _insert_ledger(
            cur,
            balance_id=str(balance["id"]),
            reservation_id=str(res["id"]),
            action="EXPIRE",
            delta_on_hand=0,
            delta_reserved=-qty,
            on_hand_after=cur_on_hand,
            reserved_after=cur_reserved,
            actor_user_id=None,
            reason="Reservation TTL expired",
        )

    cur.execute(
        """
        UPDATE public.commerce_inventory_balances
           SET reserved = %s, version = version + 1, updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (cur_reserved, str(balance["id"])),
    )
    return dict(cur.fetchone())


def get_inventory_balance(listing_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT * FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid",
                (listing_id,),
            )
            row = cur.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_INVENTORY_NOT_FOUND", "Inventory balance not found for listing")
            return _format_balance(dict(row))
    finally:
        conn.close()


def adjust_inventory(
    listing_id: str,
    actor_id: str,
    *,
    delta: int,
    action: str,
    reason: Optional[str] = None,
    expected_version: Optional[int] = None,
) -> dict[str, Any]:
    if delta == 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "delta cannot be 0")
    if action == "RESTOCK" and delta < 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "RESTOCK requires delta > 0")
    if action not in ("RESTOCK", "ADJUSTMENT"):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"Invalid inventory adjust action: {action}")

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, sku_id::text AS sku_id, seller_id::text AS seller_id
                      FROM public.commerce_seller_listings
                     WHERE id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (listing_id,),
                )
                listing = cur.fetchone()
                if not listing:
                    raise CommerceNotFound("COMMERCE_LISTING_NOT_FOUND", "Seller listing not found")

                cur.execute(
                    "SELECT * FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid FOR UPDATE",
                    (listing_id,),
                )
                current = cur.fetchone()
                if current is None:
                    if expected_version is not None:
                        raise CommerceConflict(
                            "COMMERCE_VERSION_CONFLICT",
                            "Inventory balance does not exist yet; omit expected_version for initial restock",
                        )
                    if delta < 0:
                        raise CommerceConflict(
                            "COMMERCE_INSUFFICIENT_STOCK",
                            "Cannot apply negative adjustment to uninitialized inventory",
                        )
                    cur.execute(
                        """
                        INSERT INTO public.commerce_inventory_balances
                            (listing_id, sku_id, seller_id, on_hand, reserved, updated_by)
                        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, 0, %s::uuid)
                        RETURNING *
                        """,
                        (listing_id, listing["sku_id"], listing["seller_id"], delta, actor_id),
                    )
                    updated = dict(cur.fetchone())
                else:
                    current = dict(current)
                    if expected_version is not None and int(current["version"]) != expected_version:
                        raise CommerceConflict(
                            "COMMERCE_VERSION_CONFLICT",
                            f"Version conflict: expected {expected_version}, current is {current['version']}",
                        )
                    new_on_hand = int(current["on_hand"]) + delta
                    if new_on_hand < 0 or new_on_hand < int(current["reserved"]):
                        raise CommerceConflict(
                            "COMMERCE_INSUFFICIENT_STOCK",
                            "Adjustment would drop on_hand below reserved stock",
                        )
                    cur.execute(
                        """
                        UPDATE public.commerce_inventory_balances
                           SET on_hand = %s,
                               updated_by = %s::uuid,
                               version = version + 1,
                               updated_at = NOW()
                         WHERE id = %s::uuid AND version = %s
                        RETURNING *
                        """,
                        (new_on_hand, actor_id, str(current["id"]), current["version"]),
                    )
                    updated = dict(cur.fetchone())

                _insert_ledger(
                    cur,
                    balance_id=str(updated["id"]),
                    reservation_id=None,
                    action=action,
                    delta_on_hand=delta,
                    delta_reserved=0,
                    on_hand_after=int(updated["on_hand"]),
                    reserved_after=int(updated["reserved"]),
                    actor_user_id=actor_id,
                    reason=reason,
                )
                return _format_balance(updated)
    finally:
        conn.close()


def list_inventory_ledger(listing_id: str, *, limit: int = 50, offset: int = 0) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT id::text AS id FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid",
                (listing_id,),
            )
            bal = cur.fetchone()
            if not bal:
                raise CommerceNotFound("COMMERCE_INVENTORY_NOT_FOUND", "Inventory balance not found for listing")
            balance_id = bal["id"]

            cur.execute(
                "SELECT COUNT(*)::int AS total FROM public.commerce_inventory_ledger WHERE balance_id = %s::uuid",
                (balance_id,),
            )
            total = int(cur.fetchone()["total"])
            cur.execute(
                """
                SELECT *
                  FROM public.commerce_inventory_ledger
                 WHERE balance_id = %s::uuid
                 ORDER BY created_at DESC, id DESC
                 LIMIT %s OFFSET %s
                """,
                (balance_id, limit, offset),
            )
            items = [_serialize(r) for r in cur.fetchall()]
            return {"items": items, "total": total, "limit": limit, "offset": offset}
    finally:
        conn.close()


def _reserve_stock_in_cur(
    cur,
    listing_id: str,
    user_id: str,
    quantity: int,
    clean_key: str,
    ttl_minutes: int,
) -> dict[str, Any]:
    cur.execute(
        "SELECT * FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid FOR UPDATE",
        (listing_id,),
    )
    balance = cur.fetchone()
    if not balance:
        raise CommerceNotFound("COMMERCE_INVENTORY_NOT_FOUND", "Inventory balance not found for listing")
    balance = dict(balance)

    cur.execute(
        "SELECT * FROM public.commerce_inventory_reservations WHERE idempotency_key = %s FOR UPDATE",
        (clean_key,),
    )
    existing = cur.fetchone()
    if existing:
        existing = dict(existing)
        if (
            str(existing["listing_id"]) != str(listing_id)
            or str(existing["user_id"]) != str(user_id)
            or int(existing["quantity"]) != quantity
        ):
            raise CommerceConflict(
                "COMMERCE_RESERVATION_CONFLICT",
                "Idempotency key already used with different reservation parameters",
            )
        return {**_serialize(existing), "duplicate": True}

    balance = _expire_stale_reservations_in_cur(cur, balance)
    available = int(balance["on_hand"]) - int(balance["reserved"])
    if available < quantity:
        raise CommerceConflict(
            "COMMERCE_INSUFFICIENT_STOCK",
            f"Insufficient available stock: requested {quantity}, available {available}",
        )

    new_reserved = int(balance["reserved"]) + quantity
    cur.execute(
        """
        UPDATE public.commerce_inventory_balances
           SET reserved = %s, version = version + 1, updated_at = NOW()
         WHERE id = %s::uuid AND version = %s
        RETURNING *
        """,
        (new_reserved, str(balance["id"]), balance["version"]),
    )
    updated_bal = dict(cur.fetchone())

    cur.execute(
        """
        INSERT INTO public.commerce_inventory_reservations
            (balance_id, listing_id, user_id, idempotency_key, quantity, status, expires_at)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, 'ACTIVE', NOW() + make_interval(mins => %s))
        RETURNING *
        """,
        (str(balance["id"]), listing_id, user_id, clean_key, quantity, ttl_minutes),
    )
    res_row = dict(cur.fetchone())
    _insert_ledger(
        cur,
        balance_id=str(balance["id"]),
        reservation_id=str(res_row["id"]),
        action="RESERVE",
        delta_on_hand=0,
        delta_reserved=quantity,
        on_hand_after=int(updated_bal["on_hand"]),
        reserved_after=int(updated_bal["reserved"]),
        actor_user_id=user_id,
        reason=None,
    )
    return {**_serialize(res_row), "duplicate": False}


def reserve_stock(
    listing_id: str,
    user_id: str,
    quantity: int,
    idempotency_key: str,
    ttl_minutes: int = 10,
    *,
    cur=None,
) -> dict[str, Any]:
    if quantity <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "quantity must be > 0")
    if ttl_minutes <= 0:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "ttl_minutes must be > 0")
    clean_key = (idempotency_key or "").strip()
    if not clean_key or len(clean_key) > 200:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "idempotency_key must be 1-200 characters")

    if cur is not None:
        try:
            return _reserve_stock_in_cur(cur, listing_id, user_id, quantity, clean_key, ttl_minutes)
        except psycopg2.errors.UniqueViolation as exc:
            raise CommerceConflict(
                "COMMERCE_RESERVATION_CONFLICT",
                "Idempotency key already used for a different reservation",
            ) from exc

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as own_cur:
                return _reserve_stock_in_cur(own_cur, listing_id, user_id, quantity, clean_key, ttl_minutes)
    except psycopg2.errors.UniqueViolation as exc:
        raise CommerceConflict(
            "COMMERCE_RESERVATION_CONFLICT",
            "Idempotency key already used for a different reservation",
        ) from exc
    finally:
        conn.close()


def _commit_reservation_in_cur(
    cur,
    reservation_id: str,
    actor_user_id: Optional[str],
    *,
    allow_expired_active: bool = False,
) -> tuple[Optional[dict[str, Any]], bool]:
    """Commit reservation on caller's cursor; returns (row, expired_conflict)."""
    cur.execute(
        "SELECT balance_id::text AS balance_id FROM public.commerce_inventory_reservations WHERE id = %s::uuid",
        (reservation_id,),
    )
    pre = cur.fetchone()
    if not pre:
        raise CommerceNotFound("COMMERCE_RESERVATION_NOT_FOUND", "Inventory reservation not found")

    # Lock order: balance -> reservation
    cur.execute(
        "SELECT * FROM public.commerce_inventory_balances WHERE id = %s::uuid FOR UPDATE",
        (pre["balance_id"],),
    )
    balance = dict(cur.fetchone())
    cur.execute(
        """
        SELECT *, (expires_at <= NOW()) AS is_expired
          FROM public.commerce_inventory_reservations
         WHERE id = %s::uuid
           FOR UPDATE
        """,
        (reservation_id,),
    )
    res = dict(cur.fetchone())
    if res["status"] != "ACTIVE":
        raise CommerceConflict(
            "COMMERCE_RESERVATION_CONFLICT",
            f"Cannot commit reservation in status {res['status']}",
        )
    if res["is_expired"] and not allow_expired_active:
        _expire_stale_reservations_in_cur(cur, balance)
        return None, True

    qty = int(res["quantity"])
    new_on_hand = int(balance["on_hand"]) - qty
    new_reserved = int(balance["reserved"]) - qty
    if new_on_hand < 0 or new_reserved < 0:
        raise CommerceConflict(
            "COMMERCE_INSUFFICIENT_STOCK",
            "Insufficient balance to commit reservation",
        )

    cur.execute(
        """
        UPDATE public.commerce_inventory_balances
           SET on_hand = %s,
               reserved = %s,
               updated_by = %s::uuid,
               version = version + 1,
               updated_at = NOW()
         WHERE id = %s::uuid AND version = %s
        RETURNING *
        """,
        (new_on_hand, new_reserved, actor_user_id, str(balance["id"]), balance["version"]),
    )
    updated_bal = dict(cur.fetchone())
    cur.execute(
        """
        UPDATE public.commerce_inventory_reservations
           SET status = 'COMMITTED', updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (reservation_id,),
    )
    updated_res = dict(cur.fetchone())
    _insert_ledger(
        cur,
        balance_id=str(balance["id"]),
        reservation_id=reservation_id,
        action="COMMIT",
        delta_on_hand=-qty,
        delta_reserved=-qty,
        on_hand_after=int(updated_bal["on_hand"]),
        reserved_after=int(updated_bal["reserved"]),
        actor_user_id=actor_user_id,
        reason=None,
    )
    return _serialize(updated_res), False


def commit_reservation(
    reservation_id: str,
    actor_user_id: Optional[str],
    *,
    cur=None,
    allow_expired_active: bool = False,
) -> dict[str, Any]:
    if cur is not None:
        updated_res, expired_conflict = _commit_reservation_in_cur(
            cur,
            reservation_id,
            actor_user_id,
            allow_expired_active=allow_expired_active,
        )
        if expired_conflict:
            raise CommerceConflict("COMMERCE_RESERVATION_CONFLICT", "Reservation has expired")
        return updated_res

    conn = _get_connection()
    expired_conflict = False
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as own_cur:
                updated_res, expired_conflict = _commit_reservation_in_cur(
                    own_cur,
                    reservation_id,
                    actor_user_id,
                    allow_expired_active=allow_expired_active,
                )
                if not expired_conflict:
                    return updated_res
        raise CommerceConflict("COMMERCE_RESERVATION_CONFLICT", "Reservation has expired")
    finally:
        conn.close()


def _release_reservation_in_cur(
    cur,
    reservation_id: str,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
    *,
    allow_already_released: bool = False,
) -> dict[str, Any]:
    cur.execute(
        "SELECT balance_id::text AS balance_id FROM public.commerce_inventory_reservations WHERE id = %s::uuid",
        (reservation_id,),
    )
    pre = cur.fetchone()
    if not pre:
        raise CommerceNotFound("COMMERCE_RESERVATION_NOT_FOUND", "Inventory reservation not found")

    # Lock order: balance -> reservation
    cur.execute(
        "SELECT * FROM public.commerce_inventory_balances WHERE id = %s::uuid FOR UPDATE",
        (pre["balance_id"],),
    )
    balance = dict(cur.fetchone())
    cur.execute(
        "SELECT * FROM public.commerce_inventory_reservations WHERE id = %s::uuid FOR UPDATE",
        (reservation_id,),
    )
    res = dict(cur.fetchone())
    if res["status"] != "ACTIVE":
        if allow_already_released and res["status"] in ("EXPIRED", "RELEASED"):
            return _serialize(res)
        raise CommerceConflict(
            "COMMERCE_RESERVATION_CONFLICT",
            f"Cannot release reservation in status {res['status']}",
        )

    qty = int(res["quantity"])
    new_reserved = int(balance["reserved"]) - qty
    if new_reserved < 0:
        raise CommerceConflict(
            "COMMERCE_RESERVATION_CONFLICT",
            "Reserved balance inconsistency during release",
        )

    cur.execute(
        """
        UPDATE public.commerce_inventory_balances
           SET reserved = %s,
               updated_by = %s::uuid,
               version = version + 1,
               updated_at = NOW()
         WHERE id = %s::uuid AND version = %s
        RETURNING *
        """,
        (new_reserved, actor_user_id, str(balance["id"]), balance["version"]),
    )
    updated_bal = dict(cur.fetchone())
    cur.execute(
        """
        UPDATE public.commerce_inventory_reservations
           SET status = 'RELEASED', updated_at = NOW()
         WHERE id = %s::uuid
        RETURNING *
        """,
        (reservation_id,),
    )
    updated_res = dict(cur.fetchone())
    _insert_ledger(
        cur,
        balance_id=str(balance["id"]),
        reservation_id=reservation_id,
        action="RELEASE",
        delta_on_hand=0,
        delta_reserved=-qty,
        on_hand_after=int(updated_bal["on_hand"]),
        reserved_after=int(updated_bal["reserved"]),
        actor_user_id=actor_user_id,
        reason=reason,
    )
    return _serialize(updated_res)


def release_reservation(
    reservation_id: str,
    actor_user_id: Optional[str],
    reason: Optional[str] = None,
    *,
    cur=None,
    allow_already_released: bool = False,
) -> dict[str, Any]:
    if cur is not None:
        return _release_reservation_in_cur(
            cur,
            reservation_id,
            actor_user_id,
            reason,
            allow_already_released=allow_already_released,
        )

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as own_cur:
                return _release_reservation_in_cur(
                    own_cur,
                    reservation_id,
                    actor_user_id,
                    reason,
                    allow_already_released=allow_already_released,
                )
    finally:
        conn.close()


def _restock_order_items_in_cur(
    cur,
    items: list[dict[str, Any]],
    order_id: str,
    actor_user_id: Optional[str],
    *,
    action: str = "CANCEL_RESTOCK",
    reason: Optional[str] = None,
) -> list[dict[str, Any]]:
    if action not in ("CANCEL_RESTOCK", "RETURN_RESTOCK"):
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", f"Invalid restock action: {action}")
    if not items:
        raise CommerceValidationError("COMMERCE_VALIDATION_ERROR", "items cannot be empty")

    normalized: list[tuple[str, int, str]] = []
    for item in items:
        lid = str(item.get("listing_id") or "").strip()
        raw_qty = item.get("quantity")
        if not lid or isinstance(raw_qty, bool) or raw_qty is None or int(raw_qty) <= 0:
            raise CommerceValidationError(
                "COMMERCE_VALIDATION_ERROR",
                "Each order item must have a valid listing_id and quantity > 0",
            )
        normalized.append((lid, int(raw_qty), str(item.get("id") or "")))

    normalized.sort(key=lambda entry: (entry[0], entry[2]))
    sorted_lids = sorted({entry[0] for entry in normalized})

    # Lock inventory balances strictly in listing_id ASC order.
    balances: dict[str, dict[str, Any]] = {}
    for lid in sorted_lids:
        cur.execute(
            "SELECT * FROM public.commerce_inventory_balances WHERE listing_id = %s::uuid FOR UPDATE",
            (lid,),
        )
        row = cur.fetchone()
        if not row:
            raise CommerceNotFound(
                "COMMERCE_INVENTORY_NOT_FOUND",
                f"Inventory balance not found for listing {lid}",
            )
        balances[lid] = dict(row)

    clean_order_id = str(order_id).strip() if order_id else None
    default_reason = (
        f"Order return: {clean_order_id}" if action == "RETURN_RESTOCK" else f"Order cancelled: {clean_order_id}"
    )
    ledger_reason = reason or (default_reason if clean_order_id else action)

    for lid, qty, _ in normalized:
        bal = balances[lid]
        new_on_hand = int(bal["on_hand"]) + qty
        cur.execute(
            """
            UPDATE public.commerce_inventory_balances
               SET on_hand = %s,
                   updated_by = %s::uuid,
                   version = version + 1,
                   updated_at = NOW()
             WHERE id = %s::uuid AND version = %s
            RETURNING *
            """,
            (new_on_hand, actor_user_id, str(bal["id"]), bal["version"]),
        )
        updated_bal = dict(cur.fetchone())
        balances[lid] = updated_bal
        _insert_ledger(
            cur,
            balance_id=str(updated_bal["id"]),
            reservation_id=None,
            order_id=clean_order_id,
            action=action,
            delta_on_hand=qty,
            delta_reserved=0,
            on_hand_after=int(updated_bal["on_hand"]),
            reserved_after=int(updated_bal["reserved"]),
            actor_user_id=actor_user_id,
            reason=ledger_reason,
        )

    return [_format_balance(balances[lid]) for lid in sorted_lids]


def restock_order_items(
    items: list[dict[str, Any]],
    order_id: str,
    actor_user_id: Optional[str],
    cur=None,
    *,
    action: str = "CANCEL_RESTOCK",
    reason: Optional[str] = None,
) -> list[dict[str, Any]]:
    if cur is not None:
        return _restock_order_items_in_cur(
            cur, items, order_id, actor_user_id, action=action, reason=reason
        )

    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as own_cur:
                return _restock_order_items_in_cur(
                    own_cur, items, order_id, actor_user_id, action=action, reason=reason
                )
    finally:
        conn.close()
