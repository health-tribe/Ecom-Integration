import hashlib
import hmac
import logging
import os
from datetime import datetime, timezone
from typing import Any, Optional

import httpx

from repositories.community_compat import final_db_table


logger = logging.getLogger("healthtribe.payments")

RAZORPAY_API_BASE = "https://api.razorpay.com/v1"


def _key_id() -> str:
    return (os.environ.get("RAZORPAY_KEY_ID") or "").strip()


def _key_secret() -> str:
    return (os.environ.get("RAZORPAY_KEY_SECRET") or "").strip()


def _webhook_secret() -> str:
    return (os.environ.get("RAZORPAY_WEBHOOK_SECRET") or "").strip()


def _require_keys(*, test_mode_only: bool = False) -> tuple[str, str]:
    key_id = _key_id()
    key_secret = _key_secret()

    if not key_id or not key_secret:
        raise RuntimeError("Razorpay keys not configured on server")
    if test_mode_only and not key_id.startswith("rzp_test_"):
        raise RuntimeError("Only Razorpay test mode (rzp_test_*) is permitted")

    return key_id, key_secret


def ensure_razorpay_test_mode() -> tuple[str, str]:
    return _require_keys(test_mode_only=True)


def verify_signature(
    *,
    order_id: str,
    payment_id: str,
    signature: str,
    test_mode_only: bool = False,
) -> bool:
    _, secret = _require_keys(test_mode_only=test_mode_only)

    message = f"{order_id}|{payment_id}".encode("utf-8")

    expected = hmac.new(
        secret.encode("utf-8"),
        message,
        hashlib.sha256,
    ).hexdigest()

    return hmac.compare_digest(expected, signature)


def verify_webhook_signature(
    *,
    raw_body: bytes,
    signature: Optional[str],
) -> bool:
    secret = _webhook_secret()
    sig = (signature or "").strip()
    if not secret or not sig:
        return False
    expected = hmac.new(
        secret.encode("utf-8"),
        raw_body,
        hashlib.sha256,
    ).hexdigest()
    return hmac.compare_digest(expected, sig)


def _parse_datetime(value: Any) -> Optional[datetime]:
    if not value:
        return None

    parsed = datetime.fromisoformat(
        str(value).replace("Z", "+00:00")
    )

    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)

    return parsed


def _get_program(program_id: str) -> dict[str, Any]:
    res = (
        final_db_table("programs")
        .select("id, title, price, gst_percent")
        .eq("id", program_id)
        .execute()
    )

    if not res.data:
        raise ValueError("Program not found")

    return res.data[0]


def _get_pricing_tier(
    *,
    program_id: str,
    pricing_tier_id: Optional[str],
) -> Optional[dict[str, Any]]:
    if not pricing_tier_id:
        return None

    res = (
        final_db_table("program_pricing_tiers")
        .select("id, price, program_id")
        .eq("id", pricing_tier_id)
        .eq("program_id", program_id)
        .execute()
    )

    if not res.data:
        raise ValueError("Invalid pricing tier")

    return res.data[0]


def _get_discount(
    *,
    program_id: str,
    discount_code_id: Optional[str],
) -> Optional[dict[str, Any]]:
    if not discount_code_id:
        return None

    res = (
        final_db_table("discount_codes")
        .select("*")
        .eq("id", discount_code_id)
        .eq("is_active", True)
        .execute()
    )

    if not res.data:
        return None

    discount = res.data[0]
    now = datetime.now(timezone.utc)

    valid_from = _parse_datetime(discount.get("valid_from"))
    if valid_from and valid_from > now:
        raise ValueError("Discount not yet valid")

    valid_until = _parse_datetime(discount.get("valid_until"))
    if valid_until and valid_until < now:
        raise ValueError("Discount expired")

    max_uses = discount.get("max_uses")
    used_count = int(discount.get("used_count") or 0)

    if max_uses and used_count >= int(max_uses):
        raise ValueError("Discount usage limit reached")

    scope = discount.get("scope")
    discount_program_id = discount.get("program_id")

    if (
        scope in ("program", "user_program")
        and str(discount_program_id) != str(program_id)
    ):
        raise ValueError("Discount not valid for this program")

    return discount


def list_applicable_discounts(
    *,
    program_id: str,
) -> list[dict[str, Any]]:
    res = (
        final_db_table("discount_codes")
        .select("*")
        .eq("is_active", True)
        .execute()
    )

    applicable: list[dict[str, Any]] = []

    for discount in res.data or []:
        try:
            discount_id = str(discount.get("id") or "").strip()

            if not discount_id:
                continue

            validated = _get_discount(
                program_id=program_id,
                discount_code_id=discount_id,
            )

            if validated:
                applicable.append(validated)

        except ValueError:
            continue

    return applicable


def validate_discount_code(
    *,
    program_id: str,
    code: str,
) -> Optional[dict[str, Any]]:
    normalized = code.strip().upper()

    if not normalized:
        return None

    res = (
        final_db_table("discount_codes")
        .select("*")
        .eq("code", normalized)
        .eq("is_active", True)
        .execute()
    )

    for discount in res.data or []:
        discount_id = str(discount.get("id") or "").strip()

        if not discount_id:
            continue

        try:
            validated = _get_discount(
                program_id=program_id,
                discount_code_id=discount_id,
            )
        except ValueError:
            continue

        if validated:
            return validated

    return None


def calculate_amount(
    *,
    program_id: str,
    pricing_tier_id: Optional[str] = None,
    discount_code_id: Optional[str] = None,
) -> dict[str, Any]:
    program = _get_program(program_id)

    tier = _get_pricing_tier(
        program_id=program_id,
        pricing_tier_id=pricing_tier_id,
    )

    base_price = float(
        tier.get("price")
        if tier
        else (program.get("price") or 0)
    )

    discount = _get_discount(
        program_id=program_id,
        discount_code_id=discount_code_id,
    )

    discount_amount = 0.0

    if discount:
        discount_value = float(
            discount.get("discount_value") or 0
        )

        if discount.get("discount_type") == "percent":
            discount_amount = round(
                base_price * discount_value / 100
            )
        else:
            discount_amount = min(
                discount_value,
                base_price,
            )

    price_after_discount = max(
        0.0,
        base_price - discount_amount,
    )

    gst_percent = float(
        program.get("gst_percent") or 0
    )

    gst_amount = round(
        price_after_discount * gst_percent / 100
    )

    total_amount = (
        price_after_discount + gst_amount
    )

    return {
        "program": program,
        "tier": tier,
        "discount": discount,
        "base_price": base_price,
        "discount_amount": discount_amount,
        "gst_amount": gst_amount,
        "total_amount": total_amount,
    }


def create_razorpay_order_paise(
    *,
    amount_paise: int,
    receipt: str,
    notes: dict[str, Any],
    currency: str = "INR",
    test_mode_only: bool = False,
) -> dict[str, Any]:
    if amount_paise <= 0:
        raise ValueError("amount_paise must be positive")
    key_id, key_secret = _require_keys(test_mode_only=test_mode_only)

    payload = {
        "amount": int(amount_paise),
        "currency": currency,
        "receipt": receipt[:40],
        "notes": notes,
    }

    with httpx.Client(timeout=20.0) as client:
        response = client.post(
            f"{RAZORPAY_API_BASE}/orders",
            auth=(key_id, key_secret),
            json=payload,
        )

    if response.status_code >= 400:
        logger.error(
            "Razorpay order creation failed: status=%s body=%s",
            response.status_code,
            response.text[:500],
        )
        raise RuntimeError(
            "Failed to create Razorpay order"
        )

    order = response.json()

    return {
        "order_id": order["id"],
        "amount": order["amount"],
        "currency": order["currency"],
        "key_id": key_id,
    }


def create_razorpay_order(
    *,
    amount_rupees: float,
    receipt: str,
    notes: dict[str, Any],
) -> dict[str, Any]:
    return create_razorpay_order_paise(
        amount_paise=int(round(amount_rupees * 100)),
        receipt=receipt,
        notes=notes,
    )


def _normalize_razorpay_payment(item: dict[str, Any]) -> dict[str, Any]:
    raw_amt = item.get("amount")
    return {
        "id": str(item.get("id") or "").strip(),
        "order_id": str(item.get("order_id") or "").strip(),
        "status": str(item.get("status") or "").strip().lower(),
        "captured": bool(item.get("captured") is True),
        "amount": int(raw_amt) if raw_amt is not None and not isinstance(raw_amt, bool) else 0,
        "currency": str(item.get("currency") or "").strip().upper(),
        "method": str(item.get("method") or "").strip().lower() or None,
        "error_code": item.get("error_code"),
        "error_description": item.get("error_description"),
    }


def fetch_razorpay_payment(
    payment_id: str,
    *,
    test_mode_only: bool = False,
) -> dict[str, Any]:
    clean_pid = (payment_id or "").strip()
    if not clean_pid.startswith("pay_") or "/" in clean_pid or any(ch.isspace() for ch in clean_pid):
        raise ValueError("Valid Razorpay payment_id (pay_...) is required")
    key_id, key_secret = _require_keys(test_mode_only=test_mode_only)

    with httpx.Client(timeout=20.0) as client:
        response = client.get(
            f"{RAZORPAY_API_BASE}/payments/{clean_pid}",
            auth=(key_id, key_secret),
        )

    if response.status_code >= 400:
        logger.error(
            "Razorpay payment fetch failed: payment_id=%s status=%s body=%s",
            clean_pid,
            response.status_code,
            response.text[:500],
        )
        raise RuntimeError(f"Failed to fetch Razorpay payment (HTTP {response.status_code})")

    data = response.json()
    if not isinstance(data, dict):
        raise RuntimeError("Invalid Razorpay payment response")
    return _normalize_razorpay_payment(data)


def fetch_razorpay_order_payments(
    razorpay_order_id: str,
    *,
    test_mode_only: bool = False,
) -> list[dict[str, Any]]:
    clean_oid = (razorpay_order_id or "").strip()
    if not clean_oid.startswith("order_") or "/" in clean_oid or any(ch.isspace() for ch in clean_oid):
        raise ValueError("Valid Razorpay order_id (order_...) is required")
    key_id, key_secret = _require_keys(test_mode_only=test_mode_only)

    with httpx.Client(timeout=20.0) as client:
        response = client.get(
            f"{RAZORPAY_API_BASE}/orders/{clean_oid}/payments",
            auth=(key_id, key_secret),
        )

    if response.status_code >= 400:
        logger.error(
            "Razorpay order payments fetch failed: order_id=%s status=%s body=%s",
            clean_oid,
            response.status_code,
            response.text[:500],
        )
        raise RuntimeError(f"Failed to fetch Razorpay payments for order (HTTP {response.status_code})")

    items = response.json().get("items") or []
    return [_normalize_razorpay_payment(item) for item in items if isinstance(item, dict)]


def fetch_captured_payment_id_for_order(razorpay_order_id: str) -> str:
    clean_oid = (razorpay_order_id or "").strip()
    for item in fetch_razorpay_order_payments(clean_oid):
        pid = item.get("id") or ""
        if pid.startswith("pay_") and (item.get("status") == "captured" or item.get("captured") is True):
            return pid

    raise RuntimeError(f"No captured Razorpay payment found for order {clean_oid}")


def create_razorpay_refund_paise(
    payment_id: str,
    amount_paise: int,
    notes: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    clean_pid = (payment_id or "").strip()
    if not clean_pid.startswith("pay_") or "/" in clean_pid or any(ch.isspace() for ch in clean_pid):
        raise ValueError("Valid Razorpay payment_id (pay_...) is required")
    if isinstance(amount_paise, bool) or int(amount_paise) <= 0:
        raise ValueError("amount_paise must be positive")
    key_id, key_secret = _require_keys()

    payload: dict[str, Any] = {
        "amount": int(amount_paise),
        "notes": notes or {},
    }

    with httpx.Client(timeout=20.0) as client:
        response = client.post(
            f"{RAZORPAY_API_BASE}/payments/{clean_pid}/refund",
            auth=(key_id, key_secret),
            json=payload,
        )

    if response.status_code >= 400:
        logger.error(
            "Razorpay refund creation failed: payment_id=%s status=%s body=%s",
            clean_pid,
            response.status_code,
            response.text[:500],
        )
        raise RuntimeError(f"Failed to create Razorpay refund (HTTP {response.status_code})")

    refund = response.json()
    return {
        "refund_id": refund["id"],
        "payment_id": refund.get("payment_id") or clean_pid,
        "amount": refund.get("amount", int(amount_paise)),
        "currency": refund.get("currency", "INR"),
        "status": refund.get("status", "processed"),
    }


def increment_discount_usage(
    discount_code_id: Optional[str],
) -> None:
    if not discount_code_id:
        return

    res = (
        final_db_table("discount_codes")
        .select("used_count")
        .eq("id", discount_code_id)
        .execute()
    )

    if not res.data:
        return

    current = int(
        res.data[0].get("used_count") or 0
    )

    (
        final_db_table("discount_codes")
        .update({"used_count": current + 1})
        .eq("id", discount_code_id)
        .execute()
    )
