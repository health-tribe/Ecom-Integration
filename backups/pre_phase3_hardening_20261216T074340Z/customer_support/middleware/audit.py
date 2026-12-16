"""Immutable audit recorder and PII redaction helper for support.audit_log."""
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from customer_support.domain.models import AuditLogEntry, SupportPrincipal


REDACTED_FIELDS = frozenset({
    "access_token",
    "refresh_token",
    "client_secret",
    "password",
    "otp",
    "card_number",
    "cvv",
    "phone",
    "email",
    "address",
    "shipping_address",
    "billing_address",
    "authorization",
    "cookie",
})


def redact_diff(value: Any, depth: int = 0) -> Any:
    if depth > 12:
        return "[DEPTH_LIMIT]"
    if isinstance(value, list):
        return [redact_diff(item, depth + 1) for item in value]
    if isinstance(value, dict):
        cleaned: Dict[str, Any] = {}
        for k, v in value.items():
            if str(k).lower() in REDACTED_FIELDS:
                cleaned[k] = "[REDACTED]"
            else:
                cleaned[k] = redact_diff(v, depth + 1)
        return cleaned
    return value


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def build_audit_entry(
    *,
    principal: Optional[SupportPrincipal],
    action: str,
    entity_type: str,
    entity_id: str,
    correlation_id: str,
    diff: Optional[Dict[str, Any]] = None,
    ticket_id: Optional[str] = None,
    partner_id: Optional[str] = None,
) -> AuditLogEntry:
    actor_id = principal.actor_id if principal is not None else None
    actor_type = principal.actor_type.value if principal is not None else "SYSTEM"
    actor_role = principal.role.value if principal is not None else "SYSTEM"
    return AuditLogEntry(
        id=str(uuid.uuid4()),
        actor_id=actor_id,
        actor_type=actor_type,
        actor_role=actor_role,
        action=action,
        entity_type=entity_type,
        entity_id=entity_id,
        correlation_id=correlation_id,
        diff=redact_diff(diff or {}),
        occurred_at=utc_now_iso(),
        ticket_id=ticket_id,
        partner_id=partner_id,
    )
