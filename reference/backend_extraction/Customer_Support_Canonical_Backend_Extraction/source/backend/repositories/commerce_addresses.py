"""PostgreSQL repository for PRD-042 Delivery Address Management & Snapshots."""
from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Optional

from psycopg2.extras import RealDictCursor

from repositories.commerce_catalog import CommerceNotFound, _serialize
from repositories.profiles import _get_connection


def _format_address_display(row: dict[str, Any]) -> str:
    house = str(row.get("house") or "").strip()
    street = str(row.get("street") or "").strip()
    address_line = str(row.get("address_line") or "").strip()
    landmark = str(row.get("landmark") or "").strip()
    locality = str(row.get("locality") or "").strip()
    city = str(row.get("city") or "").strip()
    state = str(row.get("state") or "").strip()
    pin_code = str(row.get("pin_code") or "").strip()

    parts: list[str] = []
    if house:
        parts.append(house)
    if street:
        parts.append(street)
    elif address_line:
        parts.append(address_line)
    if locality and locality.lower() not in " ".join(parts).lower():
        parts.append(locality)
    if landmark:
        parts.append(f"Near {landmark}")
    if city and state and pin_code:
        parts.append(f"{city}, {state} - {pin_code}")
    elif city and pin_code:
        parts.append(f"{city} - {pin_code}")
    elif pin_code:
        parts.append(pin_code)
    return ", ".join(p for p in parts if p)


def format_address(row: dict[str, Any]) -> dict[str, Any]:
    out = _serialize(row)
    return {
        "id": out["id"],
        "user_id": out["user_id"],
        "full_name": out["full_name"],
        "mobile": out["mobile"],
        "address_line": out["address_line"],
        "house": out.get("house") or "",
        "street": out.get("street") or "",
        "landmark": out.get("landmark") or "",
        "locality": out.get("locality") or "",
        "city": out["city"],
        "state": out["state"],
        "pin_code": out["pin_code"],
        "latitude": float(out["latitude"]) if out.get("latitude") is not None else None,
        "longitude": float(out["longitude"]) if out.get("longitude") is not None else None,
        "type": str(out.get("address_type") or "HOME").upper(),
        "is_default": bool(out.get("is_default")),
        "is_selected": bool(out.get("is_selected")),
        "created_at": out.get("created_at"),
        "updated_at": out.get("updated_at"),
    }


def build_delivery_address_snapshot(row: dict[str, Any]) -> dict[str, Any]:
    """Build an immutable JSONB snapshot of a delivery address for checkouts and orders."""
    formatted = format_address(row)
    return {
        "address_id": formatted["id"],
        "full_name": formatted["full_name"],
        "mobile": formatted["mobile"],
        "address_line": formatted["address_line"],
        "house": formatted["house"],
        "street": formatted["street"],
        "landmark": formatted["landmark"],
        "locality": formatted["locality"],
        "city": formatted["city"],
        "state": formatted["state"],
        "pin_code": formatted["pin_code"],
        "latitude": formatted["latitude"],
        "longitude": formatted["longitude"],
        "type": formatted["type"],
        "formatted_display": _format_address_display(formatted),
        "snapshotted_at": datetime.now(timezone.utc).isoformat(),
    }


def _book_summary_in_cur(cur, user_id: str) -> dict[str, Any]:
    cur.execute(
        """
        SELECT *
          FROM public.commerce_user_addresses
         WHERE user_id = %s::uuid
           AND deleted_at IS NULL
         ORDER BY is_selected DESC, is_default DESC, updated_at DESC, id ASC
        """,
        (user_id,),
    )
    rows = [dict(r) for r in cur.fetchall()]
    addresses = [format_address(r) for r in rows]
    selected = next((a["id"] for a in addresses if a["is_selected"]), None)
    default_id = next((a["id"] for a in addresses if a["is_default"]), None)
    if selected is None and addresses:
        selected = default_id or addresses[0]["id"]
    return {
        "addresses": addresses,
        "selected_id": selected,
        "default_id": default_id,
    }


def list_user_addresses(user_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            return _book_summary_in_cur(cur, user_id)
    finally:
        conn.close()


def create_user_address(user_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id::text AS id, is_default, is_selected
                      FROM public.commerce_user_addresses
                     WHERE user_id = %s::uuid
                       AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                existing_rows = list(cur.fetchall())
                is_first = len(existing_rows) == 0

                want_default = bool(payload.get("is_default")) or is_first
                want_selected = bool(payload.get("select")) or is_first or not any(
                    r["is_selected"] for r in existing_rows
                )

                if want_default:
                    cur.execute(
                        """
                        UPDATE public.commerce_user_addresses
                           SET is_default = FALSE, updated_at = NOW()
                         WHERE user_id = %s::uuid AND is_default = TRUE AND deleted_at IS NULL
                        """,
                        (user_id,),
                    )
                if want_selected:
                    cur.execute(
                        """
                        UPDATE public.commerce_user_addresses
                           SET is_selected = FALSE, updated_at = NOW()
                         WHERE user_id = %s::uuid AND is_selected = TRUE AND deleted_at IS NULL
                        """,
                        (user_id,),
                    )

                cur.execute(
                    """
                    INSERT INTO public.commerce_user_addresses (
                        user_id, full_name, mobile, address_line,
                        house, street, landmark, locality,
                        city, state, pin_code, latitude, longitude,
                        address_type, is_default, is_selected
                    )
                    VALUES (
                        %s::uuid, %s, %s, %s,
                        %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s
                    )
                    RETURNING *
                    """,
                    (
                        user_id,
                        payload["full_name"],
                        payload["mobile"],
                        payload["address_line"],
                        payload.get("house") or "",
                        payload.get("street") or "",
                        payload.get("landmark") or "",
                        payload.get("locality") or "",
                        payload["city"],
                        payload["state"],
                        payload["pin_code"],
                        payload.get("latitude"),
                        payload.get("longitude"),
                        payload["type"],
                        want_default,
                        want_selected,
                    ),
                )
                created = format_address(dict(cur.fetchone()))
                book = _book_summary_in_cur(cur, user_id)
                return {
                    "address": created,
                    "selected_id": book["selected_id"],
                    "default_id": book["default_id"],
                }
    finally:
        conn.close()


def update_user_address(user_id: str, address_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_user_addresses
                     WHERE user_id = %s::uuid
                       AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                rows = [dict(r) for r in cur.fetchall()]
                target = next((r for r in rows if str(r["id"]) == str(address_id)), None)
                if not target:
                    raise CommerceNotFound("COMMERCE_ADDRESS_NOT_FOUND", "Delivery address not found")

                want_default = bool(payload.get("is_default"))
                if not want_default and bool(target["is_default"]) and len(rows) == 1:
                    want_default = True
                want_selected = bool(target["is_selected"]) or bool(payload.get("select"))

                if want_default:
                    cur.execute(
                        """
                        UPDATE public.commerce_user_addresses
                           SET is_default = FALSE, updated_at = NOW()
                         WHERE user_id = %s::uuid
                           AND id <> %s::uuid
                           AND is_default = TRUE
                           AND deleted_at IS NULL
                        """,
                        (user_id, address_id),
                    )
                if want_selected:
                    cur.execute(
                        """
                        UPDATE public.commerce_user_addresses
                           SET is_selected = FALSE, updated_at = NOW()
                         WHERE user_id = %s::uuid
                           AND id <> %s::uuid
                           AND is_selected = TRUE
                           AND deleted_at IS NULL
                        """,
                        (user_id, address_id),
                    )

                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET full_name = %s,
                           mobile = %s,
                           address_line = %s,
                           house = %s,
                           street = %s,
                           landmark = %s,
                           locality = %s,
                           city = %s,
                           state = %s,
                           pin_code = %s,
                           latitude = %s,
                           longitude = %s,
                           address_type = %s,
                           is_default = %s,
                           is_selected = %s,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND user_id = %s::uuid AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (
                        payload["full_name"],
                        payload["mobile"],
                        payload["address_line"],
                        payload.get("house") or "",
                        payload.get("street") or "",
                        payload.get("landmark") or "",
                        payload.get("locality") or "",
                        payload["city"],
                        payload["state"],
                        payload["pin_code"],
                        payload.get("latitude"),
                        payload.get("longitude"),
                        payload["type"],
                        want_default,
                        want_selected,
                        address_id,
                        user_id,
                    ),
                )
                updated = format_address(dict(cur.fetchone()))
                book = _book_summary_in_cur(cur, user_id)
                return {
                    "address": updated,
                    "selected_id": book["selected_id"],
                    "default_id": book["default_id"],
                }
    finally:
        conn.close()


def select_user_address(user_id: str, address_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_user_addresses
                     WHERE user_id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                rows = [dict(r) for r in cur.fetchall()]
                if not any(str(r["id"]) == str(address_id) for r in rows):
                    raise CommerceNotFound("COMMERCE_ADDRESS_NOT_FOUND", "Delivery address not found")

                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET is_selected = FALSE, updated_at = NOW()
                     WHERE user_id = %s::uuid
                       AND id <> %s::uuid
                       AND is_selected = TRUE
                       AND deleted_at IS NULL
                    """,
                    (user_id, address_id),
                )
                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET is_selected = TRUE, updated_at = NOW()
                     WHERE id = %s::uuid AND user_id = %s::uuid AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (address_id, user_id),
                )
                selected = format_address(dict(cur.fetchone()))
                book = _book_summary_in_cur(cur, user_id)
                return {
                    "address": selected,
                    "selected_id": book["selected_id"],
                    "default_id": book["default_id"],
                }
    finally:
        conn.close()


def set_default_user_address(user_id: str, address_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_user_addresses
                     WHERE user_id = %s::uuid AND deleted_at IS NULL
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                rows = [dict(r) for r in cur.fetchall()]
                if not any(str(r["id"]) == str(address_id) for r in rows):
                    raise CommerceNotFound("COMMERCE_ADDRESS_NOT_FOUND", "Delivery address not found")

                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET is_default = FALSE, updated_at = NOW()
                     WHERE user_id = %s::uuid
                       AND id <> %s::uuid
                       AND is_default = TRUE
                       AND deleted_at IS NULL
                    """,
                    (user_id, address_id),
                )
                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET is_default = TRUE, updated_at = NOW()
                     WHERE id = %s::uuid AND user_id = %s::uuid AND deleted_at IS NULL
                    RETURNING *
                    """,
                    (address_id, user_id),
                )
                updated = format_address(dict(cur.fetchone()))
                book = _book_summary_in_cur(cur, user_id)
                return {
                    "address": updated,
                    "selected_id": book["selected_id"],
                    "default_id": book["default_id"],
                }
    finally:
        conn.close()


def delete_user_address(user_id: str, address_id: str) -> dict[str, Any]:
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT *
                      FROM public.commerce_user_addresses
                     WHERE user_id = %s::uuid AND deleted_at IS NULL
                     ORDER BY updated_at DESC, id ASC
                       FOR UPDATE
                    """,
                    (user_id,),
                )
                rows = [dict(r) for r in cur.fetchall()]
                target = next((r for r in rows if str(r["id"]) == str(address_id)), None)
                if not target:
                    raise CommerceNotFound("COMMERCE_ADDRESS_NOT_FOUND", "Delivery address not found")

                was_default = bool(target["is_default"])
                was_selected = bool(target["is_selected"])

                cur.execute(
                    """
                    UPDATE public.commerce_user_addresses
                       SET deleted_at = NOW(),
                           is_default = FALSE,
                           is_selected = FALSE,
                           updated_at = NOW()
                     WHERE id = %s::uuid AND user_id = %s::uuid
                    """,
                    (address_id, user_id),
                )

                remaining = [r for r in rows if str(r["id"]) != str(address_id)]
                if remaining:
                    fallback = next((r for r in remaining if r["is_default"]), remaining[0])
                    if was_default and not any(r["is_default"] for r in remaining):
                        cur.execute(
                            """
                            UPDATE public.commerce_user_addresses
                               SET is_default = TRUE, updated_at = NOW()
                             WHERE id = %s::uuid
                            """,
                            (str(remaining[0]["id"]),),
                        )
                    if was_selected and not any(r["is_selected"] for r in remaining):
                        cur.execute(
                            """
                            UPDATE public.commerce_user_addresses
                               SET is_selected = TRUE, updated_at = NOW()
                             WHERE id = %s::uuid
                            """,
                            (str(fallback["id"]),),
                        )

                book = _book_summary_in_cur(cur, user_id)
                return {
                    "deleted": True,
                    "id": str(address_id),
                    "selected_id": book["selected_id"],
                    "default_id": book["default_id"],
                    "addresses": book["addresses"],
                }
    finally:
        conn.close()


def get_user_address_snapshot(
    user_id: str,
    *,
    address_id: Optional[str] = None,
    cur=None,
) -> tuple[Optional[str], Optional[dict[str, Any]]]:
    """Fetch and build an immutable delivery address snapshot for checkouts and orders."""
    def _run(c) -> tuple[Optional[str], Optional[dict[str, Any]]]:
        if address_id is not None:
            c.execute(
                """
                SELECT *
                  FROM public.commerce_user_addresses
                 WHERE id = %s::uuid AND user_id = %s::uuid AND deleted_at IS NULL
                """,
                (address_id, user_id),
            )
            row = c.fetchone()
            if not row:
                raise CommerceNotFound("COMMERCE_ADDRESS_NOT_FOUND", "Delivery address not found")
            return str(row["id"]), build_delivery_address_snapshot(dict(row))

        c.execute(
            """
            SELECT *
              FROM public.commerce_user_addresses
             WHERE user_id = %s::uuid AND deleted_at IS NULL
             ORDER BY is_selected DESC, is_default DESC, updated_at DESC, id ASC
             LIMIT 1
            """,
            (user_id,),
        )
        row = c.fetchone()
        if not row:
            return None, None
        return str(row["id"]), build_delivery_address_snapshot(dict(row))

    if cur is not None:
        return _run(cur)

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as own_cur:
            return _run(own_cur)
    finally:
        conn.close()
