"""Phase 2C Trusted Event Ingestion Service (AUT-01, AUT-02)."""
from datetime import datetime, timezone
from typing import Any, Callable, Dict, FrozenSet, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    EntityType,
    EventInboxState,
    EventSource,
    JobState,
    PrincipalType,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    IdempotencyConflictError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    canonical_json_hash,
    validate_non_empty_text,
    validate_safe_id,
)
from customer_support.domain.phase1b_models import reject_executable_payload, validate_safe_code
from customer_support.domain.phase2c_models import EventInboxEntry, SupportJob
from customer_support.domain.sla.calendar import format_utc, parse_utc
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import require_roles
from customer_support.persistence.phase2c_repositories import Phase2CRepository


_INTERNAL_INGEST_ROLES = frozenset({SupportRole.INTERNAL_SERVICE})
_INTERNAL_INSPECT_ROLES = frozenset({
    SupportRole.INTERNAL_SERVICE,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})

SUPPORTED_EVENT_SCHEMA_VERSIONS = frozenset({1})

ALLOWED_EVENT_TYPES_BY_SOURCE = {
    EventSource.SHOPIFY_PROJECTION: frozenset({
        "ORDER_SNAPSHOT",
        "SHIPMENT_SNAPSHOT",
        "DELIVERY_MILESTONE",
        "SHIPMENT_DELIVERED",
        "REFUND_SNAPSHOT",
        "RETURN_SNAPSHOT",
        "INVENTORY_SYNC_FAILED",
        "ORDER_CREATION_FAILED",
        "INVENTORY_LEVELS_UPDATE",
        "PROACTIVE_DISPATCH_FAILED",
    }),
    EventSource.INCIDENT_SYNC: frozenset({
        "ORDER_CREATION_FAILED",
        "PROACTIVE_DISPATCH_FAILED",
        "PROACTIVE_PARTNER_ACK_OVERDUE",
        "PROACTIVE_DELIVERY_DELAYED",
        "PROACTIVE_INVENTORY_MISMATCH",
        "PROACTIVE_WEBHOOK_DEAD_LETTER",
        "WEBHOOK_DEAD_LETTER",
        "PROACTIVE_PARTNER_RECALL",
        "PARTNER_RECALL_REPORTED",
        "PROACTIVE_EXPIRED_PRODUCT",
        "INTEGRATION_INCIDENT_CREATED",
    }),
    EventSource.PAYMENTS: frozenset({
        "PAYMENT_CAPTURED_ORDER_MISSING",
        "PROACTIVE_PAYMENT_NO_ORDER",
        "REFUND_INITIATED",
        "REFUND_COMPLETED",
        "REFUND_FAILED",
        "PROACTIVE_REFUND_FAILED",
        "PROACTIVE_REFUND_OVERDUE",
    }),
    EventSource.REWARDS: frozenset({
        "REWARD_TX_FAILED",
        "PROACTIVE_REWARD_FAILED",
        "CHALLENGE_MILESTONE_FAILED",
    }),
    EventSource.DIAGNOSTICS: frozenset({
        "DIAGNOSTIC_BOOKING_DELAYED",
        "DIAGNOSTIC_REPORT_DELAYED",
        "ADVERSE_DEVICE_OR_LAB_REPORT",
    }),
    EventSource.DEVICES: frozenset({
        "DEVICE_OFFLINE",
        "DEVICE_FAULT_ALERT",
        "FIRMWARE_UPDATE_FAILED",
    }),
    EventSource.INTERNAL_SUPPORT: None,  # explicit internal automation / test rules
    EventSource.INTERNAL_SLA: frozenset({"SLA_WARNING", "SLA_BREACHED", "SLA_ESCALATED"}),
}


def _validate_event_contract(
    source: EventSource,
    event_type: str,
    schema_version: int,
    entity_type: EntityType,
    payload: Dict[str, Any],
    partner_id: Optional[str],
    verified_partner_ids: FrozenSet[str],
) -> None:
    if schema_version not in SUPPORTED_EVENT_SCHEMA_VERSIONS:
        raise ValidationError(
            f"Unsupported event schema_version={schema_version}; supported={sorted(SUPPORTED_EVENT_SCHEMA_VERSIONS)}"
        )
    allowed_types = ALLOWED_EVENT_TYPES_BY_SOURCE.get(source)
    if allowed_types is not None and event_type not in allowed_types:
        raise AuthorizationDeniedError(
            f"Event type '{event_type}' not permitted for source '{source.value}'"
        )
    if event_type in {"SHIPMENT_DELIVERED", "SHIPMENT_SNAPSHOT", "DELIVERY_MILESTONE"} and entity_type not in {
        EntityType.SHIPMENT,
        EntityType.ORDER,
    }:
        raise ValidationError(f"Event '{event_type}' requires SHIPMENT or ORDER entity_type")
    if event_type in {"REFUND_SNAPSHOT", "REFUND_FAILED", "REFUND_COMPLETED", "REFUND_INITIATED"} and entity_type not in {
        EntityType.REFUND,
        EntityType.PAYMENT,
        EntityType.ORDER,
    }:
        raise ValidationError(f"Event '{event_type}' requires REFUND, PAYMENT, or ORDER entity_type")
    if event_type == "DELIVERY_MILESTONE":
        status_val = payload.get("delivery_status")
        if status_val is not None and not isinstance(status_val, str):
            raise ValidationError("DELIVERY_MILESTONE delivery_status must be a string")
    for id_key in ("ticket_id", "customer_id", "partner_id", "incident_id"):
        if payload.get(id_key) is not None:
            val = payload.get(id_key)
            if not isinstance(val, str):
                raise ValidationError(f"payload.{id_key} must be a string")
            validate_safe_id(val, f"payload.{id_key}")
    p_pid = payload.get("partner_id")
    if p_pid is not None:
        if partner_id is not None and p_pid != partner_id:
            raise AuthorizationDeniedError("Conflicting partner_id between envelope and payload")
        if verified_partner_ids and p_pid not in verified_partner_ids:
            raise AuthorizationDeniedError("Producer partner scope denied for payload.partner_id")


def _default_clock() -> datetime:
    return datetime.now(timezone.utc)


def _normalize_optional_utc(raw: Optional[str], label: str) -> Optional[str]:
    if raw is None:
        return None
    text = raw.strip()
    if not text:
        return None
    try:
        dt = parse_utc(text)
    except Exception as exc:
        raise ValidationError(f"{label} must be a valid ISO-8601 UTC timestamp") from exc
    return format_utc(dt)


class EventIngestionService:
    """Authenticates trusted producers, validates normalized envelopes, and persists event_inbox before ACK."""

    def __init__(
        self,
        repository: Phase2CRepository,
        *,
        clock: Callable[[], datetime] = _default_clock,
    ) -> None:
        self.repository = repository
        self.clock = clock

    async def ingest_event(
        self,
        principal: Optional[SupportPrincipal],
        *,
        source: str,
        source_event_id: Optional[str] = None,
        event_id: Optional[str] = None,
        event_type: str,
        schema_version: int = 1,
        entity_type: str,
        entity_id: str,
        correlation_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        source_version: Optional[int] = None,
        source_occurred_at: Optional[str] = None,
        occurred_at: Optional[str] = None,
        payload: Optional[Dict[str, Any]] = None,
    ) -> Tuple[EventInboxEntry, str]:
        """Validate envelope & atomically insert event_inbox + durable job before returning ACK."""
        verified = require_roles(principal, _INTERNAL_INGEST_ROLES, allow_system=True)
        if verified.actor_type != PrincipalType.INTERNAL_SERVICE:
            raise AuthorizationDeniedError("INTERNAL_SERVICE principal required for event ingestion")

        try:
            parsed_source = EventSource(source.strip())
        except ValueError as exc:
            raise ValidationError("Unsupported event source: " + source) from exc

        eff_source_event_id = (source_event_id or event_id or "").strip()
        if not eff_source_event_id:
            raise ValidationError("source_event_id (or event_id) is required")
        validate_non_empty_text(eff_source_event_id, "source_event_id", max_len=255)

        eff_event_type = event_type.strip()
        validate_safe_code(eff_event_type, "event_type")

        if type(schema_version) is not int or schema_version < 1:
            raise ValidationError("schema_version must be an integer >= 1")

        try:
            parsed_entity_type = EntityType(entity_type.strip())
        except ValueError as exc:
            raise ValidationError("Unsupported entity_type: " + entity_type) from exc

        eff_entity_id = entity_id.strip()
        validate_non_empty_text(eff_entity_id, "entity_id", max_len=255)

        if partner_id is not None:
            validate_safe_id(partner_id, "partner_id")
            if verified.partner_ids and partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Producer partner scope denied for event partner_id")
        elif verified.partner_ids:
            # Partner-scoped service credentials cannot emit unscoped cross-partner events unless unambiguous
            if len(verified.partner_ids) != 1:
                raise AuthorizationDeniedError("Partner-scoped producer must specify partner_id")
            partner_id = next(iter(verified.partner_ids))

        if source_version is not None:
            if type(source_version) is not int or source_version < 0:
                raise ValidationError("source_version must be a non-negative integer")

        raw_payload = dict(payload or {})
        reject_executable_payload(raw_payload, "event.payload")
        _validate_event_contract(
            parsed_source,
            eff_event_type,
            schema_version,
            parsed_entity_type,
            raw_payload,
            partner_id,
            verified.partner_ids,
        )

        raw_ts = source_occurred_at or occurred_at
        if raw_ts is None and isinstance(raw_payload.get("created_at"), str):
            # AUT-02 fallback for snapshots without source_updated_at (e.g., REFUND_SNAPSHOT)
            raw_ts = raw_payload.get("created_at")
        norm_occurred = _normalize_optional_utc(raw_ts, "occurred_at")

        corr = (correlation_id or uuid.uuid4().hex).strip()
        validate_non_empty_text(corr, "correlation_id", max_len=128)

        payload_hash = canonical_json_hash(
            {
                "event_type": eff_event_type,
                "schema_version": schema_version,
                "entity_type": parsed_entity_type.value,
                "entity_id": eff_entity_id,
                "partner_id": partner_id,
                "source_version": source_version,
                "source_occurred_at": norm_occurred,
                "payload": raw_payload,
            }
        )
        now_str = format_utc(self.clock())
        inbox_id = "ev_" + uuid.uuid4().hex[:16]
        entry = EventInboxEntry(
            id=inbox_id,
            source=parsed_source,
            source_event_id=eff_source_event_id,
            event_type=eff_event_type,
            schema_version=schema_version,
            entity_type=parsed_entity_type,
            entity_id=eff_entity_id,
            partner_id=partner_id,
            source_version=source_version,
            source_occurred_at=norm_occurred,
            correlation_id=corr,
            payload_hash=payload_hash,
            payload=raw_payload,
            state=EventInboxState.PENDING,
            attempts=0,
            last_error=None,
            received_at=now_str,
            processed_at=None,
        )
        job = SupportJob(
            id="job_" + uuid.uuid4().hex[:16],
            kind="PROCESS_INBOX_EVENT",
            dedupe_key=f"INBOX:{parsed_source.value}:{eff_source_event_id}",
            state=JobState.PENDING,
            run_at=now_str,
            payload={"event_id": inbox_id},
            max_attempts=5,
            created_at=now_str,
            updated_at=now_str,
        )
        audit = build_audit_entry(
            principal=verified,
            action="EVENT_INBOX_INGESTED",
            entity_type="EVENT_INBOX",
            entity_id=inbox_id,
            partner_id=partner_id,
            correlation_id=corr,
            diff={
                "source": parsed_source.value,
                "source_event_id": eff_source_event_id,
                "event_type": eff_event_type,
                "entity_type": parsed_entity_type.value,
                "entity_id": eff_entity_id,
            },
        )
        stored, outcome = await self.repository.ingest_event_and_enqueue_job(
            entry, job, audit_entry=audit
        )
        if outcome == "CONFLICT":
            raise IdempotencyConflictError(
                f"Conflicting payload_hash for existing event ({parsed_source.value}, {eff_source_event_id})"
            )
        return stored, outcome

    async def get_event(
        self,
        principal: Optional[SupportPrincipal],
        event_id: str,
    ) -> EventInboxEntry:
        verified = require_roles(principal, _INTERNAL_INSPECT_ROLES, allow_system=True)
        validate_safe_id(event_id, "event_id")
        entry = await self.repository.get_inbox_event(event_id)
        if entry is None:
            from customer_support.domain.errors import EntityNotFoundError
            raise EntityNotFoundError(f"Inbox event not found: {event_id}")
        if verified.partner_ids and entry.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for inbox event")
        return entry
