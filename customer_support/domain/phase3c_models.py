"""Phase 3C Notification Templates, Deliveries & Zero-PII Deep-Link Models (Python 3.9)."""
import base64
from dataclasses import dataclass, field
import hashlib
import hmac
import json
import re
from typing import Any, Dict, Optional

from customer_support.domain.enums import NotificationChannel, NotificationDeliveryState
from customer_support.domain.errors import AuthorizationDeniedError, ValidationError


_PLACEHOLDER_RE = re.compile(r"\{\{\s*([a-zA-Z0-9_]+)\s*\}\}")
_FORBIDDEN_TEMPLATE_PATTERNS = ("<%", "${", "__class__", "__mro__", "eval(", "exec(", "<script")
_SAFE_PUBLIC_CONTEXT_KEYS = frozenset({
    "ticket_number",
    "ticket_id",
    "status",
    "status_label",
    "priority",
    "partner_case_id",
    "action_type",
    "event_type",
    "target_screen",
    "deep_link",
    "reason_code",
})


def validate_safe_template(text: Optional[str], *, label: str) -> Optional[str]:
    if text is None:
        return None
    low = text.lower()
    for pat in _FORBIDDEN_TEMPLATE_PATTERNS:
        if pat in low:
            raise ValidationError(f"Unsafe script/expression sequence '{pat}' forbidden in {label}")
    return text


def render_safe_template(template_text: str, context: Dict[str, Any]) -> str:
    """Strictly allowlisted flat placeholder substitution with clinical/PII scrubbing."""
    safe_ctx: Dict[str, str] = {}
    for k in _SAFE_PUBLIC_CONTEXT_KEYS:
        if k in context and context[k] is not None:
            safe_ctx[k] = str(context[k])

    def _sub(match: re.Match) -> str:  # type: ignore[type-arg]
        key = match.group(1)
        return safe_ctx.get(key, "")

    return _PLACEHOLDER_RE.sub(_sub, template_text)


def sanitize_notification_context(raw: Dict[str, Any]) -> Dict[str, Any]:
    """Strip PII, clinical details, raw emails/phones, internal notes & secrets before storage."""
    clean: Dict[str, Any] = {}
    for k in _SAFE_PUBLIC_CONTEXT_KEYS:
        if k in raw and raw[k] is not None:
            clean[k] = str(raw[k])[:160]
    return clean


def sign_deep_link_token(claims: Dict[str, Any], *, secret: bytes) -> str:
    body_b64 = base64.urlsafe_b64encode(
        json.dumps(claims, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).decode("ascii").rstrip("=")
    sig = hmac.new(secret, body_b64.encode("ascii"), hashlib.sha256).hexdigest()
    return f"{body_b64}.{sig}"


def verify_deep_link_token(token: str, *, secret: bytes) -> Dict[str, Any]:
    if "." not in token:
        raise AuthorizationDeniedError("Malformed deep-link token")
    body_b64, sig = token.rsplit(".", 1)
    expected = hmac.new(secret, body_b64.encode("ascii"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(sig, expected):
        raise AuthorizationDeniedError("Invalid deep-link token signature")
    pad = "=" * ((4 - len(body_b64) % 4) % 4)
    try:
        decoded = base64.urlsafe_b64decode(body_b64 + pad).decode("utf-8")
        obj = json.loads(decoded)
    except Exception as exc:
        raise AuthorizationDeniedError("Corrupt deep-link token") from exc
    if not isinstance(obj, dict):
        raise AuthorizationDeniedError("Invalid deep-link claims")
    return obj


@dataclass(frozen=True)
class NotificationTemplate:
    id: str
    code: str
    locale: str
    version: int
    channel: NotificationChannel
    subject_template: Optional[str]
    body_template: str
    active: bool
    created_at: str


@dataclass(frozen=True)
class NotificationDelivery:
    id: str
    ticket_id: str
    partner_case_id: Optional[str]
    template_id: str
    channel: NotificationChannel
    recipient_ref: str
    recipient_type: str
    recipient_id: str
    partner_id: Optional[str]
    state: NotificationDeliveryState
    dedupe_key: str
    attempts: int
    max_attempts: int
    next_attempt_at: Optional[str]
    provider_message_id: Optional[str]
    sanitized_error: Optional[str]
    deep_link_token: Optional[str]
    metadata: Dict[str, Any] = field(default_factory=dict)
    created_at: str = ""
    sent_at: Optional[str] = None
    updated_at: str = ""
    claim_owner: Optional[str] = None
    lease_expires_at: Optional[str] = None
    fencing_token: int = 0
    operation_id: Optional[str] = None
    idempotency_key: str = ""
    provider_ack_status: Optional[str] = None
    delivery_confirmation_status: Optional[str] = None
    correlation_id: Optional[str] = None
    row_version: int = 1
    provider_name: Optional[str] = None
