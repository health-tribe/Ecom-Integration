"""Phase 2C Leased Automation, Retry/DLQ & Mandatory Durable SLA Recovery Worker (DEF-2C-01..08)."""
from datetime import datetime, timedelta, timezone
import hashlib
import os
import re
from typing import Any, Callable, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    AutomationActionType,
    AutomationRuleStatus,
    AutomationRunState,
    DomainCategory,
    EntityType,
    EventInboxState,
    MessageVisibility,
    PrincipalType,
    Priority,
    RelationshipType,
    SenderType,
    Severity,
    SlaEventType,
    SlaTimerType,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    OwnershipMismatchError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.lifecycle import validate_transition
from customer_support.domain.models import (
    PolicyVersionRef,
    SupportPrincipal,
    Ticket,
    TicketCreateRequest,
    TicketEntityLink,
    TicketMessage,
    canonical_json_hash,
)
from customer_support.domain.phase1b_models import (
    TicketRelationship,
    evaluate_declarative_condition,
)
from customer_support.domain.phase2c_models import (
    AutomationRule,
    AutomationRun,
    EventInboxEntry,
    EventOutboxEntry,
    SupportJob,
)
from customer_support.domain.sla.calendar import format_utc, parse_utc
from customer_support.integrations.contracts import (
    CustomerIdentityProvider,
    PolicyVersionProvider,
    TechnicalIncidentBridge,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import require_roles
from customer_support.persistence.phase1b_repositories import Phase1BRepository
from customer_support.persistence.phase2c_repositories import Phase2CRepository
from customer_support.persistence.repositories import TicketRepository


_WORKER_TRIGGER_ROLES = frozenset({
    SupportRole.INTERNAL_SERVICE,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})

_SECRET_PATTERN = re.compile(
    r"(bearer\s+[a-z0-9._-]+|token\s*=\s*[^\s,;]+|secret\s*=\s*[^\s,;]+|password\s*=\s*[^\s,;]+)",
    re.IGNORECASE,
)
_EMAIL_PATTERN = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")

SLA_RECOVERY_CONSUMER = "SLA_RECOVERY"

_LIFECYCLE_RECOVERY_EVENTS: Tuple[str, ...] = (
    "TICKET_CREATED",
    "TICKET_STATUS_CHANGED",
    "MESSAGE_POSTED",
    "support.partner_case.created",
    "support.partner_case.transitioned",
    "support.partner_case.CREATED",
    "support.partner_case.ACKNOWLEDGED",
    "support.partner_case.RESOLVED",
    "support.partner_case.MESSAGE",
)


def _default_clock() -> datetime:
    return datetime.now(timezone.utc)


def _is_staging_or_prod_env() -> bool:
    env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
    return env in {"prod", "production", "staging"}


def sanitize_dlq_error(exc: Exception) -> str:
    msg = f"{type(exc).__name__}: {exc}"
    msg = _SECRET_PATTERN.sub("[REDACTED]", msg)
    msg = _EMAIL_PATTERN.sub("[REDACTED_EMAIL]", msg)
    return msg[:240]


def _worker_system_principal() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="automation-worker",
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
    )


def _stable_hash(seed: str, *, length: int = 24) -> str:
    return hashlib.sha256(seed.encode("utf-8")).hexdigest()[:length]


def _event_context(entry: EventInboxEntry) -> Dict[str, Any]:
    ctx: Dict[str, Any] = {}
    for k, v in entry.payload.items():
        if isinstance(k, str):
            ctx[k] = v
    ctx["event_id"] = entry.id
    ctx["event_type"] = entry.event_type
    ctx["source"] = entry.source.value
    ctx["entity_type"] = entry.entity_type.value
    ctx["entity_id"] = entry.entity_id
    if entry.partner_id is not None:
        ctx["partner_id"] = entry.partner_id
    if entry.source_version is not None:
        ctx["source_version"] = entry.source_version
    return ctx


_PROACTIVE_DEFAULTS: Dict[str, Dict[str, Any]] = {
    "PROACTIVE_DISPATCH_FAILED": {
        "domain_category": DomainCategory.COMMERCE,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Order dispatch exception detected",
    },
    "ORDER_CREATION_FAILED": {
        "domain_category": DomainCategory.COMMERCE,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Order creation failure detected",
    },
    "PROACTIVE_PARTNER_ACK_OVERDUE": {
        "domain_category": DomainCategory.COMMERCE,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Partner acknowledgement overdue",
    },
    "PROACTIVE_PAYMENT_NO_ORDER": {
        "domain_category": DomainCategory.PAYMENTS,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Payment captured without corresponding order",
    },
    "PAYMENT_CAPTURED_ORDER_MISSING": {
        "domain_category": DomainCategory.PAYMENTS,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Payment captured without corresponding order",
    },
    "PROACTIVE_DELIVERY_DELAYED": {
        "domain_category": DomainCategory.DELIVERY,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Delivery delay detected",
    },
    "DELIVERY_MILESTONE": {
        "domain_category": DomainCategory.DELIVERY,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Delivery exception milestone received",
    },
    "PROACTIVE_INVENTORY_MISMATCH": {
        "domain_category": DomainCategory.COMMERCE,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Inventory synchronization mismatch",
    },
    "PROACTIVE_REFUND_FAILED": {
        "domain_category": DomainCategory.REFUNDS,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Refund execution failure alert",
    },
    "REFUND_FAILED": {
        "domain_category": DomainCategory.REFUNDS,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Refund execution failure alert",
    },
    "PROACTIVE_REFUND_OVERDUE": {
        "domain_category": DomainCategory.REFUNDS,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Pending refund exceeded threshold",
    },
    "PROACTIVE_WEBHOOK_DEAD_LETTER": {
        "domain_category": DomainCategory.TECHNICAL,
        "priority": Priority.P1,
        "severity": Severity.HIGH,
        "subject": "Connector webhook dead-letter incident",
    },
    "PROACTIVE_PARTNER_RECALL": {
        "domain_category": DomainCategory.FOOD_SAFETY,
        "priority": Priority.P0,
        "severity": Severity.CRITICAL,
        "subject": "URGENT: Partner product recall notification",
    },
    "PARTNER_RECALL_REPORTED": {
        "domain_category": DomainCategory.FOOD_SAFETY,
        "priority": Priority.P0,
        "severity": Severity.CRITICAL,
        "subject": "URGENT: Partner product recall notification",
    },
    "PROACTIVE_EXPIRED_PRODUCT": {
        "domain_category": DomainCategory.FOOD_SAFETY,
        "priority": Priority.P0,
        "severity": Severity.CRITICAL,
        "subject": "URGENT: Expired product safety alert",
    },
    "PROACTIVE_REWARD_FAILED": {
        "domain_category": DomainCategory.REWARDS,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Reward transaction failure alert",
    },
    "REWARD_TX_FAILED": {
        "domain_category": DomainCategory.REWARDS,
        "priority": Priority.P2,
        "severity": Severity.MEDIUM,
        "subject": "Reward transaction failure alert",
    },
}


def _is_safety_ticket(ticket: Ticket) -> bool:
    return (
        ticket.priority == Priority.P0
        or ticket.domain_category == DomainCategory.FOOD_SAFETY
        or bool(ticket.metadata.get("is_safety_incident"))
    )


def _is_dnr_dispute(ticket: Ticket) -> bool:
    cat = (ticket.category_id or "").upper()
    sub = (ticket.subcategory_id or "").upper()
    subj = (ticket.subject or "").upper()
    flag = bool(ticket.metadata.get("is_dnr_dispute"))
    return (
        flag
        or "DNR" in cat
        or "DNR" in sub
        or "NON_RECEIPT" in cat
        or "DELIVERED_NOT_RECEIVED" in cat
        or "DELIVERED NOT RECEIVED" in subj
        or "NOT RECEIVED" in subj
    )


class AutomationAndRecoveryWorker:
    """Executes fenced automation jobs, safe event rules, and independent durable SLA recovery."""

    def __init__(
        self,
        phase2c_repo: Phase2CRepository,
        ticket_repo: TicketRepository,
        *,
        sla_engine: Any = None,
        phase1b_repo: Optional[Phase1BRepository] = None,
        policy_provider: Optional[PolicyVersionProvider] = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        incident_bridge: Optional[TechnicalIncidentBridge] = None,
        assignment_service: Any = None,
        partner_case_service: Any = None,
        notification_dispatcher: Any = None,
        resolution_service: Any = None,
        evidence_service: Any = None,
        chat_service: Any = None,
        partner_resolver: Any = None,
        clock: Callable[[], datetime] = _default_clock,
        base_backoff_seconds: int = 10,
    ) -> None:
        if _is_staging_or_prod_env():
            if getattr(phase2c_repo, "is_test_only", False) or getattr(ticket_repo, "is_test_only", False):
                raise ReferenceAdapterMisuseError(
                    "Test-only repositories forbidden in AutomationAndRecoveryWorker in staging/production"
                )
            if identity_provider is None:
                raise CanonicalContractUnavailableError(
                    "Production AutomationAndRecoveryWorker requires canonical identity_provider"
                )
            if getattr(identity_provider, "is_test_only", False):
                raise ReferenceAdapterMisuseError(
                    "Test-only identity_provider forbidden in staging/production worker"
                )
        self.phase2c_repo = phase2c_repo
        self.ticket_repo = ticket_repo
        self.sla_engine = sla_engine
        self.phase1b_repo = phase1b_repo
        self.policy_provider = policy_provider
        self.identity_provider = identity_provider
        self.incident_bridge = incident_bridge
        self.assignment_service = assignment_service
        self.partner_case_service = partner_case_service
        self.notification_dispatcher = notification_dispatcher
        self.resolution_service = resolution_service
        self.evidence_service = evidence_service
        self.chat_service = chat_service
        self.partner_resolver = partner_resolver
        self.clock = clock
        self.base_backoff_seconds = max(1, base_backoff_seconds)

    async def run_once(
        self,
        principal: Optional[SupportPrincipal],
        *,
        worker_id: str = "support-worker-1",
        lease_ttl_seconds: int = 60,
        limit: int = 50,
        include_sla_recovery: bool = True,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, _WORKER_TRIGGER_ROLES, allow_system=True)
        now_str = format_utc(self.clock())

        recovery_summary: Dict[str, Any] = {
            "inspected_outbox": 0,
            "repaired_count": 0,
            "published_count": 0,
            "failed_count": 0,
        }
        if include_sla_recovery:
            recovery_summary = await self.reconcile_sla_lifecycle_recovery(
                limit=limit, actor=verified
            )
        evidence_summary: Dict[str, int] = {
            "inspected": 0,
            "promoted": 0,
            "retried": 0,
            "failed_manual_review": 0,
        }
        if self.evidence_service is not None:
            evidence_summary = await self.evidence_service.reconcile_pending_promotions(limit=limit)
        p0_chat_summary: Dict[str, int] = {
            "inspected": 0,
            "escalated": 0,
            "failed": 0,
        }
        if self.chat_service is not None and hasattr(self.chat_service, "reconcile_pending_p0_escalations"):
            p0_chat_summary = await self.chat_service.reconcile_pending_p0_escalations(limit=limit)

        jobs = await self.phase2c_repo.claim_due_jobs(
            worker_id=worker_id,
            now_utc=now_str,
            lease_ttl_seconds=lease_ttl_seconds,
            limit=limit,
        )

        completed_jobs = 0
        retried_jobs = 0
        dead_lettered_jobs = 0
        stale_worker_rejected = 0
        processed_events = 0
        stale_events = 0
        skipped_events = 0
        rules_executed = 0

        for job in jobs:
            try:
                outcome = await self._execute_claimed_job(job, actor=verified)
                await self.phase2c_repo.complete_leased_job(
                    job.id, fencing_token=job.fencing_token, now_utc=format_utc(self.clock())
                )
                completed_jobs += 1
                if outcome.get("inbox_state") == EventInboxState.PROCESSED.value:
                    processed_events += 1
                elif outcome.get("inbox_state") == EventInboxState.STALE.value:
                    stale_events += 1
                elif outcome.get("inbox_state") == EventInboxState.SKIPPED.value:
                    skipped_events += 1
                rules_executed += int(outcome.get("rules_executed", 0))
            except ConcurrencyConflictError:
                stale_worker_rejected += 1
            except Exception as exc:
                sanitized = sanitize_dlq_error(exc)
                delay = self.base_backoff_seconds * (2 ** min(max(job.attempts, 0), 5))
                next_run = format_utc(self.clock() + timedelta(seconds=delay))
                audit = build_audit_entry(
                    principal=verified,
                    action="AUTOMATION_JOB_FAILED",
                    entity_type="SUPPORT_JOB",
                    entity_id=job.id,
                    correlation_id=str(job.payload.get("correlation_id") or job.id),
                    diff={
                        "kind": job.kind,
                        "attempts": job.attempts + 1,
                        "max_attempts": job.max_attempts,
                        "error_code": type(exc).__name__,
                    },
                )
                dlq_outbox = None
                if job.attempts + 1 >= job.max_attempts:
                    dlq_outbox = {
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "SUPPORT_JOB",
                        "aggregate_id": job.id,
                        "event_type": "AUTOMATION_JOB_DEAD_LETTERED",
                        "dedupe_key": f"DLQ:{job.id}:{job.attempts}",
                        "correlation_id": str(job.payload.get("correlation_id") or job.id),
                        "created_at": format_utc(self.clock()),
                        "payload": {
                            "job_id": job.id,
                            "kind": job.kind,
                            "failure_code": type(exc).__name__,
                        },
                    }
                try:
                    _upd_job, dlq = await self.phase2c_repo.fail_or_dead_letter_job(
                        job.id,
                        fencing_token=job.fencing_token,
                        now_utc=format_utc(self.clock()),
                        next_run_at=next_run,
                        failure_code=type(exc).__name__,
                        sanitized_error=sanitized,
                        audit_entry=audit,
                        dlq_outbox_payload=dlq_outbox,
                    )
                    if dlq is not None:
                        dead_lettered_jobs += 1
                        ev_id = job.payload.get("event_id")
                        if isinstance(ev_id, str) and ev_id:
                            await self.phase2c_repo.mark_inbox_event_state(
                                ev_id,
                                EventInboxState.DEAD_LETTER,
                                processed_at=format_utc(self.clock()),
                                last_error=sanitized,
                            )
                    else:
                        retried_jobs += 1
                except ConcurrencyConflictError:
                    stale_worker_rejected += 1

        return {
            "worker_id": worker_id,
            "claimed_jobs": len(jobs),
            "completed_jobs": completed_jobs,
            "retried_jobs": retried_jobs,
            "dead_lettered_jobs": dead_lettered_jobs,
            "stale_worker_rejected": stale_worker_rejected,
            "processed_events": processed_events,
            "stale_events": stale_events,
            "skipped_events": skipped_events,
            "rules_executed": rules_executed,
            "sla_recovery": recovery_summary,
            "evidence_promotion": evidence_summary,
            "p0_chat_escalation": p0_chat_summary,
        }

    async def reconcile_sla_lifecycle_recovery(
        self,
        *,
        limit: int = 100,
        actor: Optional[SupportPrincipal] = None,
    ) -> Dict[str, Any]:
        """Consume SLA-relevant outbox rows via independent SLA_RECOVERY consumer cursor (DEF-2C-02/03)."""
        eff_actor = actor or _worker_system_principal()
        now_dt = self.clock()
        now_str = format_utc(now_dt)
        if self.sla_engine is None:
            return {
                "inspected_outbox": 0,
                "repaired_count": 0,
                "published_count": 0,
                "failed_count": 0,
            }

        outbox_rows = await self.phase2c_repo.list_due_outbox_for_consumer(
            SLA_RECOVERY_CONSUMER,
            event_types=_LIFECYCLE_RECOVERY_EVENTS,
            now_utc=now_str,
            limit=limit,
        )
        repaired_count = 0
        published_count = 0
        failed_count = 0

        for row in outbox_rows:
            try:
                changed = await self._recover_single_lifecycle_outbox(row, actor=eff_actor)
                if changed:
                    repaired_count += 1
                await self.phase2c_repo.mark_outbox_consumer_processed(
                    row.id,
                    consumer_name=SLA_RECOVERY_CONSUMER,
                    processed_at=now_str,
                )
                published_count += 1
            except Exception as exc:
                failed_count += 1
                next_try = format_utc(self.clock() + timedelta(seconds=self.base_backoff_seconds))
                await self.phase2c_repo.record_outbox_consumer_failure(
                    row.id,
                    consumer_name=SLA_RECOVERY_CONSUMER,
                    now_utc=now_str,
                    next_attempt_at=next_try,
                    last_error=sanitize_dlq_error(exc),
                    max_attempts=5,
                )

        return {
            "inspected_outbox": len(outbox_rows),
            "repaired_count": repaired_count,
            "published_count": published_count,
            "failed_count": failed_count,
        }

    async def _newest_master_generation_start(self, ticket_id: str) -> Tuple[int, Optional[datetime]]:
        assert self.sla_engine is not None
        instances = await self.sla_engine.repo.list_sla_instances_for_ticket(ticket_id)
        master = [i for i in instances if i.partner_case_id is None]
        if not master:
            return 1, None
        max_gen = max(i.generation for i in master)
        if max_gen <= 1:
            return 1, None
        history = await self.ticket_repo.list_status_history(ticket_id)
        reopens = [
            h
            for h in history
            if h.from_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
            and h.to_status == TicketStatus.IN_PROGRESS
        ]
        idx = max_gen - 2
        if 0 <= idx < len(reopens):
            return max_gen, parse_utc(reopens[idx].occurred_at)
        starts = [parse_utc(i.started_at) for i in master if i.generation == max_gen]
        return max_gen, (min(starts) if starts else None)

    async def _recover_single_lifecycle_outbox(
        self,
        row: EventOutboxEntry,
        *,
        actor: SupportPrincipal,
    ) -> bool:
        """Idempotently replay SLA effect for one committed lifecycle outbox row preserving timestamps & generations."""
        assert self.sla_engine is not None
        p = row.payload
        corr = row.correlation_id or uuid.uuid4().hex
        ev_type = row.event_type
        ticket_id = str(p.get("ticket_id") or row.aggregate_id)

        if ev_type == "TICKET_CREATED":
            ticket = await self.ticket_repo.get_ticket(ticket_id)
            if ticket is None:
                return False
            before = len(await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id))
            await self.sla_engine.ensure_ticket_slas(ticket, actor=actor, correlation_id=corr)
            after = len(await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id))
            return after > before

        if ev_type in {"support.partner_case.created", "support.partner_case.CREATED"}:
            if self.phase1b_repo is None:
                return False
            case_id = str(p.get("partner_case_id") or row.aggregate_id)
            case = await self.phase1b_repo.get_partner_case(case_id)
            if case is None:
                return False
            ticket = await self.ticket_repo.get_ticket(case.ticket_id)
            if ticket is None:
                return False
            before = len(
                await self.sla_engine.repo.list_sla_instances_for_ticket(
                    ticket.id, partner_case_id=case.id
                )
            )
            await self.sla_engine.ensure_partner_case_slas(
                case, ticket, actor=actor, correlation_id=corr
            )
            after = len(
                await self.sla_engine.repo.list_sla_instances_for_ticket(
                    ticket.id, partner_case_id=case.id
                )
            )
            return after > before

        if ev_type == "support.partner_case.transitioned":
            if self.phase1b_repo is None:
                return False
            case_id = str(p.get("partner_case_id") or row.aggregate_id)
            case = await self.phase1b_repo.get_partner_case(case_id)
            if case is None:
                return False
            ticket = await self.ticket_repo.get_ticket(case.ticket_id)
            if ticket is None:
                return False
            to_st = str(p.get("to_status") or "").upper()
            ev_dt = parse_utc(str(p.get("occurred_at") or row.created_at))
            await self.sla_engine.ensure_partner_case_slas(
                case, ticket, actor=actor, correlation_id=corr
            )
            if to_st == "ACKNOWLEDGED":
                await self.sla_engine.on_partner_case_acknowledged(
                    case, actor=actor, correlation_id=corr, occurred_at=ev_dt
                )
                return True
            if to_st in {"RESOLVED", "CLOSED"}:
                await self.sla_engine.on_partner_case_resolved(
                    case, actor=actor, correlation_id=corr, occurred_at=ev_dt
                )
                return True
            return False

        if ev_type == "support.partner_case.ACKNOWLEDGED":
            if self.phase1b_repo is None:
                return False
            case_id = str(p.get("partner_case_id") or row.aggregate_id)
            case = await self.phase1b_repo.get_partner_case(case_id)
            if case is None:
                return False
            ticket = await self.ticket_repo.get_ticket(case.ticket_id)
            if ticket is None:
                return False
            await self.sla_engine.ensure_partner_case_slas(
                case, ticket, actor=actor, correlation_id=corr
            )
            ack_dt = parse_utc(str(p.get("occurred_at") or row.created_at))
            await self.sla_engine.on_partner_case_acknowledged(
                case, actor=actor, correlation_id=corr, occurred_at=ack_dt
            )
            return True

        if ev_type == "support.partner_case.RESOLVED":
            if self.phase1b_repo is None:
                return False
            case_id = str(p.get("partner_case_id") or row.aggregate_id)
            case = await self.phase1b_repo.get_partner_case(case_id)
            if case is None:
                return False
            res_dt = parse_utc(str(p.get("occurred_at") or row.created_at))
            await self.sla_engine.on_partner_case_resolved(
                case, actor=actor, correlation_id=corr, occurred_at=res_dt
            )
            return True

        if ev_type == "support.partner_case.MESSAGE":
            if self.phase1b_repo is None:
                return False
            case_id = str(p.get("partner_case_id") or row.aggregate_id)
            case = await self.phase1b_repo.get_partner_case(case_id)
            if case is None:
                return False
            ticket = await self.ticket_repo.get_ticket(case.ticket_id)
            if ticket is None:
                return False
            await self.sla_engine.ensure_partner_case_slas(
                case, ticket, actor=actor, correlation_id=corr
            )
            msg_dt = parse_utc(str(p.get("occurred_at") or row.created_at))
            sender_raw = str(p.get("sender_type") or SenderType.PARTNER.value)
            vis_raw = str(p.get("visibility") or MessageVisibility.PARTNER_SHARED.value)
            await self.sla_engine.on_public_message(
                ticket,
                sender_type=SenderType(sender_raw),
                visibility=MessageVisibility(vis_raw),
                actor=actor,
                partner_case_id=case.id,
                correlation_id=corr,
                occurred_at=msg_dt,
            )
            return True

        if ev_type == "MESSAGE_POSTED":
            ticket = await self.ticket_repo.get_ticket(ticket_id)
            if ticket is None:
                return False
            before_cnt = len(await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id))
            await self.sla_engine.ensure_ticket_slas(ticket, actor=actor, correlation_id=corr)
            after_cnt = len(await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id))
            repaired = after_cnt > before_cnt

            pc_id = p.get("partner_case_id")
            if isinstance(pc_id, str) and pc_id and self.phase1b_repo is not None:
                p_case = await self.phase1b_repo.get_partner_case(pc_id)
                if p_case is not None:
                    await self.sla_engine.ensure_partner_case_slas(
                        p_case, ticket, actor=actor, correlation_id=corr
                    )

            vis = MessageVisibility(str(p.get("visibility") or MessageVisibility.INTERNAL_ONLY.value))
            if vis == MessageVisibility.INTERNAL_ONLY:
                return repaired
            sender_type = SenderType(str(p.get("sender_type") or SenderType.SYSTEM.value))
            qualifies = bool(p.get("qualifies_for_sla_response", False))
            msg_dt = parse_utc(str(p.get("occurred_at") or row.created_at))
            msg_ts = format_utc(msg_dt)

            instances = await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id)
            events = await self.sla_engine.repo.list_sla_events_for_ticket(ticket.id)

            if (
                vis == MessageVisibility.PARTNER_SHARED
                and sender_type == SenderType.PARTNER
                and isinstance(pc_id, str)
                and pc_id
            ):
                for inst in instances:
                    if (
                        inst.partner_case_id == pc_id
                        and inst.timer_type in {SlaTimerType.PARTNER_ACK, SlaTimerType.PARTNER_RESPONSE}
                        and inst.state.value not in {"COMPLETED", "CANCELLED"}
                    ):
                        await self.sla_engine._complete_instance(
                            inst,
                            actor_id=str(p.get("sender_id") or actor.actor_id),
                            reason="Recovered partner SLA completion from shared partner message",
                            correlation_id=corr,
                            occurred_at=msg_dt,
                        )
                        repaired = True
                return repaired

            # Multi-generation protection: an older-generation message must NOT complete/reset newer reopened clocks
            max_gen, max_gen_start = await self._newest_master_generation_start(ticket.id)
            if max_gen > 1 and max_gen_start is not None and msg_dt < max_gen_start:
                return repaired

            target_gen = max_gen
            if vis == MessageVisibility.CUSTOMER_PUBLIC and (
                sender_type == SenderType.AGENT or (sender_type == SenderType.SYSTEM and qualifies)
            ):
                for inst in instances:
                    if inst.partner_case_id is not None or inst.generation != target_gen:
                        continue
                    if inst.timer_type == SlaTimerType.FIRST_RESPONSE and inst.state.value not in {
                        "COMPLETED",
                        "CANCELLED",
                    }:
                        await self.sla_engine._complete_instance(
                            inst,
                            actor_id=str(p.get("sender_id") or actor.actor_id),
                            reason="Recovered FIRST_RESPONSE completion from public reply",
                            correlation_id=corr,
                            occurred_at=msg_dt,
                        )
                        repaired = True
                    elif inst.timer_type == SlaTimerType.CUSTOMER_UPDATE and inst.state.value not in {
                        "COMPLETED",
                        "CANCELLED",
                    }:
                        already_reset = any(
                            ev.instance_id == inst.id
                            and ev.event_type == SlaEventType.CYCLE_RESET
                            and ev.occurred_at >= msg_ts
                            for ev in events
                        )
                        last_res = inst.last_resumed_at or inst.started_at
                        if not already_reset and last_res < msg_ts:
                            pol = await self.sla_engine.repo.get_sla_policy(inst.policy_id)
                            await self.sla_engine._reset_customer_update_cycle(
                                inst,
                                pol,
                                actor_id=str(p.get("sender_id") or actor.actor_id),
                                reason="Recovered CUSTOMER_UPDATE cycle reset from public reply",
                                correlation_id=corr,
                                occurred_at=msg_dt,
                            )
                            repaired = True
            elif sender_type == SenderType.CUSTOMER:
                for inst in instances:
                    if inst.partner_case_id is None and inst.generation == target_gen and inst.state.value == "PAUSED":
                        if inst.paused_at is None or inst.paused_at <= msg_ts:
                            pol = await self.sla_engine.repo.get_sla_policy(inst.policy_id)
                            await self.sla_engine._resume_instance(
                                inst,
                                pol,
                                actor_id=str(p.get("sender_id") or actor.actor_id),
                                reason="Recovered SLA resume from customer reply",
                                correlation_id=corr,
                                occurred_at=msg_dt,
                            )
                            repaired = True
            return repaired

        if ev_type == "TICKET_STATUS_CHANGED":
            ticket = await self.ticket_repo.get_ticket(ticket_id)
            if ticket is None:
                return False
            from_status = TicketStatus(str(p.get("from_status")))
            to_status = TicketStatus(str(p.get("to_status")))
            trans_dt = parse_utc(str(p.get("occurred_at") or row.created_at))

            if (
                from_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
                and to_status == TicketStatus.IN_PROGRESS
            ):
                history = await self.ticket_repo.list_status_history(ticket.id)
                cutoff_dt = trans_dt + timedelta(seconds=1)
                reopen_idx = 0
                for h in history:
                    if (
                        h.from_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
                        and h.to_status == TicketStatus.IN_PROGRESS
                        and parse_utc(h.occurred_at) <= cutoff_dt
                    ):
                        reopen_idx += 1
                target_gen = 1 + max(1, reopen_idx)
                before_cnt = len(
                    [
                        i
                        for i in await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id)
                        if i.partner_case_id is None and i.generation == target_gen
                    ]
                )
                await self.sla_engine.recover_ticket_reopen(
                    ticket,
                    generation=target_gen,
                    anchor_dt=trans_dt,
                    actor=actor,
                    correlation_id=corr,
                )
                after_cnt = len(
                    [
                        i
                        for i in await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id)
                        if i.partner_case_id is None and i.generation == target_gen
                    ]
                )
                return after_cnt > before_cnt

            # Multi-generation guard: older-gen status transition must never pause/complete newer reopened generation clocks!
            max_gen, max_gen_start = await self._newest_master_generation_start(ticket.id)
            is_older_than_latest_gen = (
                max_gen > 1 and max_gen_start is not None and trans_dt < max_gen_start
            )
            if is_older_than_latest_gen or (
                to_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
                and ticket.status not in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
            ):
                if to_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
                    instances = await self.sla_engine.repo.list_sla_instances_for_ticket(ticket.id)
                    prior_gen_open = [
                        i
                        for i in instances
                        if i.partner_case_id is None
                        and i.generation < max_gen
                        and i.state.value not in {"COMPLETED", "CANCELLED"}
                    ]
                    for inst in prior_gen_open:
                        await self.sla_engine._complete_instance(
                            inst,
                            actor_id=actor.actor_id,
                            reason=f"Recovered prior-generation completion ({to_status.value})",
                            correlation_id=corr,
                            occurred_at=trans_dt,
                        )
                    return len(prior_gen_open) > 0
                return False

            if to_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
                await self.sla_engine.on_ticket_transition(
                    ticket,
                    from_status=from_status,
                    to_status=to_status,
                    actor=actor,
                    reason=p.get("reason"),
                    correlation_id=corr,
                    occurred_at=trans_dt,
                )
                return True

            await self.sla_engine.ensure_ticket_slas(ticket, actor=actor, correlation_id=corr)
            if to_status in {TicketStatus.WAITING_CUSTOMER, TicketStatus.WAITING_PARTNER}:
                if ticket.status != to_status:
                    return False
                await self.sla_engine.on_ticket_transition(
                    ticket,
                    from_status=from_status,
                    to_status=to_status,
                    actor=actor,
                    reason=p.get("reason"),
                    correlation_id=corr,
                    occurred_at=trans_dt,
                )
                return True

            await self.sla_engine.on_ticket_transition(
                ticket,
                from_status=from_status,
                to_status=to_status,
                actor=actor,
                reason=p.get("reason"),
                correlation_id=corr,
                occurred_at=trans_dt,
            )
            return True

        return False

    async def _verify_event_ownership_and_scope(self, entry: EventInboxEntry) -> None:
        """DEF-2C-05: Never trust event payload IDs for authorization; verify canonical ownership & partner scope."""
        payload = entry.payload
        cust_id = payload.get("customer_id") if isinstance(payload.get("customer_id"), str) else None
        tid = payload.get("ticket_id") if isinstance(payload.get("ticket_id"), str) else None

        if tid is not None:
            target_ticket = await self.ticket_repo.get_ticket(tid)
            if target_ticket is None:
                raise EntityNotFoundError(f"Referenced ticket not found: {tid}")
            if cust_id is not None and target_ticket.customer_id != cust_id:
                raise OwnershipMismatchError(
                    f"Event customer_id '{cust_id}' does not own referenced ticket '{tid}'"
                )
            if entry.partner_id is not None:
                ticket_partners = {l.partner_id for l in target_ticket.entity_links if l.partner_id}
                if self.phase1b_repo is not None:
                    cases = await self.phase1b_repo.list_partner_cases_for_ticket(target_ticket.id)
                    ticket_partners |= {c.partner_id for c in cases}
                if entry.partner_id not in ticket_partners:
                    raise AuthorizationDeniedError(
                        f"Event partner '{entry.partner_id}' is not authorized on ticket '{tid}'"
                    )

        if cust_id is not None and entry.entity_type != EntityType.GENERAL:
            if self.identity_provider is not None:
                owned = await self.identity_provider.verify_entity_ownership(
                    cust_id, entry.entity_type, entry.entity_id
                )
                if not owned:
                    raise OwnershipMismatchError(
                        f"Canonical ownership verification failed for {entry.entity_type.value}:{entry.entity_id}"
                    )

        if (
            self.partner_resolver is not None
            and entry.partner_id is not None
            and entry.entity_type == EntityType.ORDER
        ):
            attr = await self.partner_resolver.partner_registry.get_order_partner_attribution(
                entry.entity_id, entry.partner_id
            )
            if attr and attr.get("partner_id") != entry.partner_id:
                raise AuthorizationDeniedError(
                    f"Order '{entry.entity_id}' does not belong to event partner '{entry.partner_id}'"
                )

    async def _execute_claimed_job(
        self, job: SupportJob, *, actor: SupportPrincipal
    ) -> Dict[str, Any]:
        lease_guard: Tuple[str, int] = (job.id, job.fencing_token)

        if job.kind == "SLA_LIFECYCLE_RECOVERY":
            await self.reconcile_sla_lifecycle_recovery(limit=50, actor=actor)
            return {"inbox_state": None, "rules_executed": 0}

        if job.kind != "PROCESS_INBOX_EVENT":
            raise ValidationError("Unsupported support job kind: " + job.kind)

        event_id = str(job.payload.get("event_id") or "")
        entry = await self.phase2c_repo.get_inbox_event(event_id)
        if entry is None:
            raise EntityNotFoundError(f"Inbox event missing for job: {event_id}")

        ctrl = await self.phase2c_repo.get_global_control()
        if ctrl.global_kill_switch:
            # DEF-2C-06: Global automation kill switch must NOT silently drop mandatory P0 safety intake
            is_mandatory_safety = (
                entry.event_type in {"PROACTIVE_PARTNER_RECALL", "PARTNER_RECALL_REPORTED", "PROACTIVE_EXPIRED_PRODUCT"}
                or bool(entry.payload.get("is_safety_incident"))
            )
            if not is_mandatory_safety:
                await self.phase2c_repo.mark_inbox_event_state(
                    entry.id,
                    EventInboxState.SKIPPED,
                    processed_at=format_utc(self.clock()),
                    last_error="GLOBAL_KILL_SWITCH_ACTIVE",
                    audit_entry=build_audit_entry(
                        principal=actor,
                        action="AUTOMATION_SKIPPED_KILL_SWITCH",
                        entity_type="EVENT_INBOX",
                        entity_id=entry.id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        diff={"event_type": entry.event_type},
                    ),
                    lease_guard=lease_guard,
                )
                return {"inbox_state": EventInboxState.SKIPPED.value, "rules_executed": 0}

        # DEF-2C-05: Validate ownership & canonical partner scope before mutating or advancing cursor
        await self._verify_event_ownership_and_scope(entry)

        # DEF-2C-08: Serialized transactional cursor check & advance per partner/provider/entity/event_type
        allowed, cursor_reason = await self.phase2c_repo.check_and_advance_entity_cursor(
            entry, now_utc=format_utc(self.clock()), lease_guard=lease_guard
        )
        if not allowed:
            await self.phase2c_repo.mark_inbox_event_state(
                entry.id,
                EventInboxState.STALE,
                processed_at=format_utc(self.clock()),
                last_error=f"Out-of-order or conflicting event skipped ({cursor_reason})",
                audit_entry=build_audit_entry(
                    principal=actor,
                    action="EVENT_INBOX_MARKED_STALE",
                    entity_type="EVENT_INBOX",
                    entity_id=entry.id,
                    partner_id=entry.partner_id,
                    correlation_id=entry.correlation_id,
                    diff={
                        "reason": cursor_reason,
                        "source": entry.source.value,
                        "entity_id": entry.entity_id,
                        "partner_id": entry.partner_id,
                        "source_version": entry.source_version,
                        "source_occurred_at": entry.source_occurred_at,
                    },
                ),
                lease_guard=lease_guard,
            )
            return {"inbox_state": EventInboxState.STALE.value, "rules_executed": 0}

        executed_count = 0
        # 1. Execute built-in safety/delivery/partner guards + proactive defaults
        affected_ticket_id = await self._apply_builtin_event_handling(
            entry, actor=actor, lease_guard=lease_guard
        )

        # 2. Evaluate configured PUBLISHED rules matching event_type
        active_rules = await self.phase2c_repo.list_automation_rules(
            status=AutomationRuleStatus.PUBLISHED,
            event_type=entry.event_type,
            active_only=True,
        )
        ctx = _event_context(entry)
        for rule in active_rules:
            # Re-evaluate kill switches right at execution boundary (DEF-2C-06)
            latest_ctrl = await self.phase2c_repo.get_global_control()
            fresh_rule = await self.phase2c_repo.get_automation_rule(rule.id)
            if latest_ctrl.global_kill_switch or fresh_rule is None or fresh_rule.kill_switch or not fresh_rule.active:
                continue
            if not evaluate_declarative_condition(fresh_rule.conditions, ctx):
                continue
            target_ticket_id = affected_ticket_id or (
                str(entry.payload.get("ticket_id")) if entry.payload.get("ticket_id") else None
            )
            if not await self._within_rule_limits(fresh_rule, target_ticket_id):
                await self.phase2c_repo.record_automation_run(
                    AutomationRun(
                        id="arun_" + _stable_hash(f"SKIP:{fresh_rule.id}:{entry.id}:{target_ticket_id}", length=14),
                        rule_id=fresh_rule.id,
                        event_id=entry.id,
                        ticket_id=target_ticket_id,
                        state=AutomationRunState.SKIPPED,
                        result={"reason": "cooldown_or_max_executions_reached"},
                        executed_at=format_utc(self.clock()),
                    ),
                    lease_guard=lease_guard,
                )
                continue
            action_ticket_id, action_results, halted_mid = await self._execute_rule_actions(
                fresh_rule,
                entry,
                default_ticket_id=target_ticket_id,
                actor=actor,
                lease_guard=lease_guard,
            )
            executed_count += 1 if action_results else 0
            await self.phase2c_repo.record_automation_run(
                AutomationRun(
                    id="arun_" + _stable_hash(f"RUN:{fresh_rule.id}:{entry.id}:{action_ticket_id or target_ticket_id}", length=14),
                    rule_id=fresh_rule.id,
                    event_id=entry.id,
                    ticket_id=action_ticket_id or target_ticket_id,
                    state=AutomationRunState.SKIPPED if halted_mid and not action_results else AutomationRunState.EXECUTED,
                    result={"actions": action_results, "halted_mid_execution": halted_mid},
                    executed_at=format_utc(self.clock()),
                ),
                audit_entry=build_audit_entry(
                    principal=actor,
                    action="AUTOMATION_RULE_EXECUTED",
                    entity_type="AUTOMATION_RULE",
                    entity_id=fresh_rule.id,
                    ticket_id=action_ticket_id or target_ticket_id,
                    partner_id=entry.partner_id,
                    correlation_id=entry.correlation_id,
                    diff={
                        "event_id": entry.id,
                        "rule_code": fresh_rule.code,
                        "version": fresh_rule.version,
                        "halted_mid_execution": halted_mid,
                    },
                ),
                lease_guard=lease_guard,
            )

        await self.phase2c_repo.mark_inbox_event_state(
            entry.id,
            EventInboxState.PROCESSED,
            processed_at=format_utc(self.clock()),
            lease_guard=lease_guard,
        )
        return {"inbox_state": EventInboxState.PROCESSED.value, "rules_executed": executed_count}

    async def _within_rule_limits(
        self, rule: AutomationRule, ticket_id: Optional[str]
    ) -> bool:
        if ticket_id is None:
            return True
        count = await self.phase2c_repo.count_rule_executions_for_ticket(rule.id, ticket_id)
        if count >= rule.max_executions_per_ticket:
            return False
        if rule.cooldown_seconds > 0:
            last_run = await self.phase2c_repo.get_last_rule_execution_for_ticket(rule.id, ticket_id)
            if last_run is not None:
                elapsed = (self.clock() - parse_utc(last_run.executed_at)).total_seconds()
                if elapsed < rule.cooldown_seconds:
                    return False
        return True

    async def _apply_builtin_event_handling(
        self,
        entry: EventInboxEntry,
        *,
        actor: SupportPrincipal,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Optional[str]:
        """Handle SHIPMENT_DELIVERED DNR guard, partner non-closure guard, and proactive triggers."""
        ev_type = entry.event_type
        payload = entry.payload
        now_str = format_utc(self.clock())

        # STA-03 Guard: SHIPMENT_DELIVERED / DELIVERY_MILESTONE(DELIVERED) updates tracking only; NEVER closes disputes!
        if ev_type == "SHIPMENT_DELIVERED" or (
            ev_type == "DELIVERY_MILESTONE"
            and str(payload.get("delivery_status") or "").upper() == "DELIVERED"
        ):
            cust_id = payload.get("customer_id")
            if isinstance(cust_id, str) and cust_id:
                active = await self.ticket_repo.find_active_tickets_for_customer(
                    cust_id, entity_refs=[(entry.entity_type.value, entry.entity_id)]
                )
                for t in active:
                    cmsg_id = "dlv_" + _stable_hash(f"{entry.source.value}:{entry.source_event_id}:{t.id}")
                    msg = TicketMessage(
                        id="msg_" + _stable_hash(f"DELIV:{entry.id}:{t.id}", length=14),
                        ticket_id=t.id,
                        sender_id=actor.actor_id,
                        sender_type=SenderType.SYSTEM,
                        visibility=MessageVisibility.INTERNAL_ONLY,
                        body=(
                            f"Shipment delivered milestone observed ({entry.entity_id}). "
                            + (
                                "DNR dispute remains open pending evidence/investigation."
                                if _is_dnr_dispute(t)
                                else "Tracking milestone recorded; awaiting agent resolution."
                            )
                        ),
                        created_at=now_str,
                        channel="AUTOMATION",
                        client_message_id=cmsg_id,
                    )
                    audit = build_audit_entry(
                        principal=actor,
                        action="SHIPMENT_DELIVERED_NOTE_RECORDED",
                        entity_type="TICKET",
                        entity_id=t.id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        ticket_id=t.id,
                        diff={"dnr_protected": _is_dnr_dispute(t), "event_id": entry.id},
                    )
                    await self.ticket_repo.add_message(
                        msg,
                        audit_entry=audit,
                        outbox_payload={
                            "id": str(uuid.uuid4()),
                            "aggregate_type": "TICKET",
                            "aggregate_id": t.id,
                            "event_type": "TRACKING_DELIVERED_OBSERVED",
                            "dedupe_key": f"TRK_DLV:{t.id}:{entry.source_event_id}",
                            "correlation_id": entry.correlation_id,
                            "created_at": now_str,
                            "payload": {"ticket_id": t.id, "entity_id": entry.entity_id},
                        },
                        lease_guard=lease_guard,
                    )
                return active[0].id if active else None
            return None

        if ev_type in {"PARTNER_CASE_RESOLVED", "support.partner_case.RESOLVED"}:
            return str(payload.get("ticket_id")) if payload.get("ticket_id") else None

        trigger_code = str(payload.get("trigger_code") or ev_type).upper()
        if trigger_code in _PROACTIVE_DEFAULTS and payload.get("auto_create", True):
            return await self._create_or_dedupe_proactive_ticket(
                trigger_code=trigger_code,
                entry=entry,
                spec=_PROACTIVE_DEFAULTS[trigger_code],
                actor=actor,
                lease_guard=lease_guard,
            )
        return str(payload.get("ticket_id")) if payload.get("ticket_id") else None

    async def _resolve_policy_ref(
        self, category_id: str, partner_id: Optional[str]
    ) -> PolicyVersionRef:
        if self.policy_provider is not None:
            pol = await self.policy_provider.get_active_policy(category_id, partner_id)
            if pol is not None:
                return pol
        return PolicyVersionRef(
            policy_id="policy-proactive",
            policy_version_id="policy-proactive-v1",
            version=1,
            checksum=canonical_json_hash({"policy_id": "policy-proactive", "version": 1}),
        )

    async def _create_or_dedupe_proactive_ticket(
        self,
        *,
        trigger_code: str,
        entry: EventInboxEntry,
        spec: Dict[str, Any],
        actor: SupportPrincipal,
        action_index: int = 0,
        rule_id: Optional[str] = None,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Optional[str]:
        payload = entry.payload
        cust_id = payload.get("customer_id")
        if not isinstance(cust_id, str) or not cust_id.strip():
            return None
        cust_id = cust_id.strip()

        is_safety = (
            spec.get("priority") == Priority.P0
            or spec.get("domain_category") == DomainCategory.FOOD_SAFETY
            or bool(payload.get("is_safety_incident"))
        )
        category_id = str(payload.get("category_id") or trigger_code.lower())
        now_str = format_utc(self.clock())
        incident_id = payload.get("incident_id")
        entity_refs: List[Tuple[str, str]] = [(entry.entity_type.value, entry.entity_id)]

        # INT-04 Business-issue deduplication (never suppress distinct safety/recall incidents)
        if not is_safety:
            active_matches = await self.ticket_repo.find_active_tickets_for_customer(
                cust_id, entity_refs=entity_refs
            )
            matching_active = [
                t
                for t in active_matches
                if t.status not in {TicketStatus.RESOLVED, TicketStatus.CLOSED}
            ]
            if matching_active:
                target = matching_active[0]
                dedupe_cmsg = "ded_" + _stable_hash(
                    f"{entry.source.value}:{entry.source_event_id}:{rule_id or 'builtin'}:{action_index}:{target.id}"
                )
                msg = TicketMessage(
                    id="msg_" + _stable_hash(f"DED:{entry.id}:{target.id}:{action_index}", length=14),
                    ticket_id=target.id,
                    sender_id=actor.actor_id,
                    sender_type=SenderType.SYSTEM,
                    visibility=MessageVisibility.INTERNAL_ONLY,
                    body=f"Correlated proactive event {trigger_code} ({entry.event_type}) on {entry.entity_type.value}:{entry.entity_id}",
                    created_at=now_str,
                    channel="AUTOMATION",
                    client_message_id=dedupe_cmsg,
                )
                audit = build_audit_entry(
                    principal=actor,
                    action="PROACTIVE_ISSUE_DEDUPED",
                    entity_type="TICKET",
                    entity_id=target.id,
                    partner_id=entry.partner_id,
                    correlation_id=entry.correlation_id,
                    ticket_id=target.id,
                    diff={"trigger_code": trigger_code, "event_id": entry.id},
                )
                await self.ticket_repo.add_message(
                    msg,
                    audit_entry=audit,
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": target.id,
                        "event_type": "PROACTIVE_ISSUE_APPENDED",
                        "dedupe_key": f"DEDUPE_APPEND:{target.id}:{entry.source_event_id}:{action_index}",
                        "correlation_id": entry.correlation_id,
                        "created_at": now_str,
                        "payload": {"ticket_id": target.id, "event_id": entry.id},
                    },
                    lease_guard=lease_guard,
                )
                if isinstance(incident_id, str) and incident_id:
                    already_linked = any(
                        l.entity_type == EntityType.INTEGRATION_INCIDENT and l.entity_id == incident_id
                        for l in target.entity_links
                    )
                    if not already_linked:
                        latest_t = await self.ticket_repo.get_ticket(target.id) or target
                        inc_link = TicketEntityLink(
                            entity_type=EntityType.INTEGRATION_INCIDENT,
                            entity_id=incident_id,
                            partner_id=entry.partner_id,
                        )
                        await self.ticket_repo.link_entity(
                            latest_t.id,
                            inc_link,
                            expected_row_version=latest_t.row_version,
                            correlation_id=entry.correlation_id,
                            audit_entry=build_audit_entry(
                                principal=actor,
                                action="INCIDENT_LINKED",
                                entity_type="TICKET",
                                entity_id=latest_t.id,
                                ticket_id=latest_t.id,
                                partner_id=entry.partner_id,
                                correlation_id=entry.correlation_id,
                                diff={"incident_id": incident_id},
                            ),
                            outbox_payload={
                                "id": str(uuid.uuid4()),
                                "aggregate_type": "TICKET",
                                "aggregate_id": latest_t.id,
                                "event_type": "TICKET_INCIDENT_LINKED",
                                "dedupe_key": f"INC_LNK:{latest_t.id}:{incident_id}",
                                "correlation_id": entry.correlation_id,
                                "created_at": now_str,
                                "payload": {"ticket_id": latest_t.id, "incident_id": incident_id},
                            },
                            lease_guard=lease_guard,
                        )
                return target.id

        prior_closed: Optional[Ticket] = None
        if not is_safety:
            cust_tickets = await self.ticket_repo.list_customer_tickets(cust_id, limit=100)
            for ct in cust_tickets:
                if ct.status not in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
                    continue
                if any(
                    l.entity_type == entry.entity_type and l.entity_id == entry.entity_id
                    for l in ct.entity_links
                ):
                    prior_closed = ct
                    break

        idem_key = "pro_" + _stable_hash(
            f"{entry.source.value}:{entry.source_event_id}:{rule_id or 'builtin'}:{action_index}:{trigger_code}:{cust_id}:{entry.entity_id}"
        )
        ticket_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"ht:proactive:{idem_key}"))
        ticket_number = "HT-" + _stable_hash(idem_key, length=8).upper()
        links: List[TicketEntityLink] = [
            TicketEntityLink(
                entity_type=entry.entity_type,
                entity_id=entry.entity_id,
                partner_id=entry.partner_id,
            )
        ]
        if isinstance(incident_id, str) and incident_id:
            links.append(
                TicketEntityLink(
                    entity_type=EntityType.INTEGRATION_INCIDENT,
                    entity_id=incident_id,
                    partner_id=entry.partner_id,
                )
            )
        domain_cat = spec.get("domain_category")
        if not isinstance(domain_cat, DomainCategory):
            domain_cat = DomainCategory.GENERAL
        priority = spec.get("priority")
        if not isinstance(priority, Priority):
            priority = Priority.P2
        severity = spec.get("severity")
        if not isinstance(severity, Severity):
            severity = Severity.MEDIUM

        req = TicketCreateRequest(
            customer_id=cust_id,
            category_id=category_id,
            subcategory_id=None,
            domain_category=domain_cat,
            subject=str(payload.get("subject") or spec.get("subject") or f"Proactive support: {trigger_code}"),
            description=str(payload.get("description") or f"Triggered by {trigger_code} on {entry.entity_type.value}:{entry.entity_id}"),
            source_channel=SourceChannel.PROACTIVE_EVENT,
            priority=priority,
            severity=severity,
            idempotency_key=idem_key,
            intake_verified=True,
            entity_links=tuple(links),
            metadata={
                "source_event_key": f"{trigger_code}:{entry.entity_type.value}:{entry.entity_id}:{entry.partner_id or 'none'}",
                "trigger_code": trigger_code,
                "is_safety_incident": is_safety,
                "incident_id": incident_id,
                "recurrence_of_ticket_id": prior_closed.id if prior_closed else None,
            },
        )
        pol_ref = await self._resolve_policy_ref(category_id, entry.partner_id)
        audit = build_audit_entry(
            principal=actor,
            action="PROACTIVE_TICKET_CREATED",
            entity_type="TICKET",
            entity_id=ticket_id,
            partner_id=entry.partner_id,
            correlation_id=entry.correlation_id,
            ticket_id=ticket_id,
            diff={
                "trigger_code": trigger_code,
                "event_id": entry.id,
                "incident_id": incident_id,
                "recurrence_of": prior_closed.id if prior_closed else None,
            },
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET",
            "aggregate_id": ticket_id,
            "event_type": "TICKET_CREATED",
            "dedupe_key": "TICKET_CREATED:" + ticket_id,
            "correlation_id": entry.correlation_id,
            "created_at": now_str,
            "payload": {
                "ticket_id": ticket_id,
                "ticket_number": ticket_number,
                "customer_id": cust_id,
                "status": TicketStatus.NEW.value,
                "priority": priority.value,
                "policy_version_id": pol_ref.policy_version_id,
            },
        }
        ticket, created = await self.ticket_repo.create_ticket(
            req,
            pol_ref,
            ticket_id=ticket_id,
            ticket_number=ticket_number,
            payload_hash=req.payload_hash(),
            correlation_id=entry.correlation_id,
            actor_id=actor.actor_id,
            actor_type=actor.actor_type.value,
            actor_role=actor.role.value,
            audit_entry=audit,
            outbox_payload=outbox_payload,
            lease_guard=lease_guard,
        )
        if created and prior_closed is not None and self.phase1b_repo is not None:
            rel = TicketRelationship(
                id="rel_" + _stable_hash(f"REC:{ticket.id}:{prior_closed.id}", length=12),
                ticket_id=ticket.id,
                related_ticket_id=prior_closed.id,
                relation_type=RelationshipType.RECURRENCE,
                incident_ref=None,
                created_by=actor.actor_id,
                created_at=now_str,
            )
            await self.phase1b_repo.create_relationship(
                rel,
                audit_entry=build_audit_entry(
                    principal=actor,
                    action="TICKET_RECURRENCE_LINKED",
                    entity_type="TICKET_RELATIONSHIP",
                    entity_id=rel.id,
                    ticket_id=ticket.id,
                    correlation_id=entry.correlation_id,
                    diff={"prior_ticket_id": prior_closed.id},
                ),
                lease_guard=lease_guard,
            )
        if self.sla_engine is not None:
            await self.sla_engine.ensure_ticket_slas(
                ticket, actor=actor, correlation_id=entry.correlation_id
            )
        return ticket.id

    async def _execute_rule_actions(
        self,
        rule: AutomationRule,
        entry: EventInboxEntry,
        *,
        default_ticket_id: Optional[str],
        actor: SupportPrincipal,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[Optional[str], List[Dict[str, Any]], bool]:
        ticket_id = default_ticket_id
        results: List[Dict[str, Any]] = []
        halted_mid = False
        now_str = format_utc(self.clock())

        for idx, act in enumerate(rule.actions):
            # DEF-2C-06: Re-evaluate kill switches immediately before each business-effect action
            ctrl = await self.phase2c_repo.get_global_control()
            fresh_rule = await self.phase2c_repo.get_automation_rule(rule.id)
            if ctrl.global_kill_switch or fresh_rule is None or fresh_rule.kill_switch or not fresh_rule.active:
                halted_mid = True
                break

            act_type = AutomationActionType(str(act["type"]))
            target_ref = ticket_id or entry.entity_id
            effect_key = _stable_hash(
                f"FX:{entry.id}:{rule.id}:{rule.version}:{idx}:{act_type.value}:{target_ref}",
                length=40,
            )
            existing_fx = await self.phase2c_repo.get_automation_effect(effect_key)
            if existing_fx is not None:
                cached = dict(existing_fx["result"])
                cached["idempotent_replay"] = True
                if cached.get("ticket_id"):
                    ticket_id = str(cached["ticket_id"])
                results.append(cached)
                continue

            outcome_dict: Dict[str, Any]
            if act_type == AutomationActionType.CREATE_PROACTIVE_TICKET:
                trig = str(act.get("trigger_code") or rule.code)
                spec = {
                    "domain_category": DomainCategory(str(act.get("domain_category") or DomainCategory.COMMERCE.value)),
                    "priority": Priority(str(act.get("priority") or Priority.P2.value)),
                    "severity": Severity(str(act.get("severity") or Severity.MEDIUM.value)),
                    "subject": str(act.get("subject") or rule.name),
                }
                created_id = await self._create_or_dedupe_proactive_ticket(
                    trigger_code=trig,
                    entry=entry,
                    spec=spec,
                    actor=actor,
                    action_index=idx,
                    rule_id=rule.id,
                    lease_guard=lease_guard,
                )
                ticket_id = created_id or ticket_id
                outcome_dict = {
                    "type": act_type.value,
                    "status": "EXECUTED" if created_id else "SKIPPED",
                    "ticket_id": created_id,
                }

            elif act_type == AutomationActionType.ADD_SYSTEM_MESSAGE:
                if ticket_id is None:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "no_ticket_id"}
                    results.append(outcome_dict)
                    continue
                body = str(act.get("body") or f"Automation rule {rule.code} applied")
                vis = MessageVisibility(str(act.get("visibility") or MessageVisibility.INTERNAL_ONLY.value))
                qualifies = bool(act.get("qualifies_for_sla_response", False))
                cmsg_id = "automsg_" + _stable_hash(f"{effect_key}:{ticket_id}")
                msg = TicketMessage(
                    id="msg_" + _stable_hash(effect_key, length=14),
                    ticket_id=ticket_id,
                    sender_id=actor.actor_id,
                    sender_type=SenderType.SYSTEM,
                    visibility=vis,
                    body=body,
                    created_at=now_str,
                    channel="AUTOMATION",
                    client_message_id=cmsg_id,
                )
                saved_msg, _ = await self.ticket_repo.add_message(
                    msg,
                    audit_entry=build_audit_entry(
                        principal=actor,
                        action="AUTOMATION_MESSAGE_POSTED",
                        entity_type="TICKET_MESSAGE",
                        entity_id=msg.id,
                        ticket_id=ticket_id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        diff={"rule_code": rule.code, "visibility": vis.value, "effect_key": effect_key},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": ticket_id,
                        "event_type": "MESSAGE_POSTED",
                        "dedupe_key": f"AUTO_MSG:{cmsg_id}",
                        "correlation_id": entry.correlation_id,
                        "created_at": now_str,
                        "payload": {
                            "ticket_id": ticket_id,
                            "message_id": msg.id,
                            "sender_id": actor.actor_id,
                            "sender_type": SenderType.SYSTEM.value,
                            "visibility": vis.value,
                            "qualifies_for_sla_response": qualifies,
                            "occurred_at": now_str,
                        },
                    },
                    lease_guard=lease_guard,
                )
                outcome_dict = {
                    "type": act_type.value,
                    "status": "EXECUTED",
                    "ticket_id": ticket_id,
                    "message_id": saved_msg.id,
                }

            elif act_type == AutomationActionType.TRANSITION_STATUS:
                if ticket_id is None:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "no_ticket_id"}
                    results.append(outcome_dict)
                    continue
                target_ticket = await self.ticket_repo.get_ticket(ticket_id)
                if target_ticket is None:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "ticket_not_found"}
                    results.append(outcome_dict)
                    continue
                to_status = TicketStatus(str(act["to_status"]))
                if to_status in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
                    if _is_safety_ticket(target_ticket) or _is_dnr_dispute(target_ticket):
                        raise PolicyViolationError(
                            "Safety or DNR disputes cannot be automatically resolved/closed"
                        )
                validate_transition(target_ticket.status, to_status)
                updated_t = await self.ticket_repo.transition_ticket(
                    target_ticket.id,
                    to_status,
                    expected_row_version=target_ticket.row_version,
                    actor_id=actor.actor_id,
                    actor_role=actor.role.value,
                    reason=str(act.get("reason") or f"Automation rule {rule.code}"),
                    correlation_id=entry.correlation_id,
                    audit_entry=build_audit_entry(
                        principal=actor,
                        action="AUTOMATION_TICKET_TRANSITIONED",
                        entity_type="TICKET",
                        entity_id=target_ticket.id,
                        ticket_id=target_ticket.id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        diff={"from": target_ticket.status.value, "to": to_status.value, "effect_key": effect_key},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": target_ticket.id,
                        "event_type": "TICKET_STATUS_CHANGED",
                        "dedupe_key": f"AUTO_TR:{effect_key}",
                        "correlation_id": entry.correlation_id,
                        "created_at": now_str,
                        "payload": {
                            "ticket_id": target_ticket.id,
                            "from_status": target_ticket.status.value,
                            "to_status": to_status.value,
                            "actor_id": actor.actor_id,
                            "actor_role": actor.role.value,
                            "occurred_at": now_str,
                        },
                    },
                    lease_guard=lease_guard,
                )
                if self.sla_engine is not None:
                    await self.sla_engine.on_ticket_transition(
                        updated_t,
                        from_status=target_ticket.status,
                        to_status=to_status,
                        actor=actor,
                        reason=f"Automation rule {rule.code}",
                        correlation_id=entry.correlation_id,
                        occurred_at=parse_utc(now_str),
                    )
                outcome_dict = {
                    "type": act_type.value,
                    "status": "EXECUTED",
                    "ticket_id": target_ticket.id,
                    "to_status": to_status.value,
                }

            elif act_type == AutomationActionType.ASSIGN_QUEUE:
                queue_id = str(act.get("queue_id") or "")
                if ticket_id is None or not queue_id:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "missing_ticket_or_queue"}
                    results.append(outcome_dict)
                    continue
                if self.assignment_service is None:
                    outcome_dict = {"type": act_type.value, "status": "INTENT_RECORDED", "queue_id": queue_id, "ticket_id": ticket_id}
                else:
                    t_cur = await self.ticket_repo.get_ticket(ticket_id)
                    if t_cur is None:
                        raise EntityNotFoundError(f"Ticket not found for ASSIGN_QUEUE: {ticket_id}")
                    asg, new_rv = await self.assignment_service.assign_ticket(
                        actor,
                        ticket_id,
                        expected_row_version=t_cur.row_version,
                        queue_id=queue_id,
                        agent_id=act.get("agent_id"),
                        reason=str(act.get("reason") or f"Automation rule {rule.code}"),
                        assignment_type="AUTOMATIC",
                        is_automatic=True,
                        correlation_id=entry.correlation_id,
                        allow_internal=True,
                        lease_guard=lease_guard,
                    )
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "EXECUTED",
                        "ticket_id": ticket_id,
                        "queue_id": queue_id,
                        "assignment_id": asg.id,
                        "row_version": new_rv,
                    }

            elif act_type == AutomationActionType.START_PARTNER_CASE:
                p_id = str(act.get("partner_id") or entry.partner_id or "")
                if ticket_id is None or not p_id:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "missing_ticket_or_partner"}
                    results.append(outcome_dict)
                    continue
                if self.partner_case_service is None:
                    outcome_dict = {"type": act_type.value, "status": "INTENT_RECORDED", "partner_id": p_id, "ticket_id": ticket_id}
                else:
                    case = await self.partner_case_service.create_partner_case(
                        actor,
                        ticket_id=ticket_id,
                        partner_id=p_id,
                        scope_key=str(act.get("scope_key") or f"AUTO-{_stable_hash(effect_key, length=10)}"),
                        issue_category_id=str(act.get("issue_category_id") or entry.event_type.lower()),
                        summary=str(act.get("summary") or f"Automated partner case via {rule.code}"),
                        order_id=entry.entity_id if entry.entity_type == EntityType.ORDER else entry.payload.get("order_id"),
                        assigned_queue_id=act.get("queue_id"),
                        linked_incident_id=entry.payload.get("incident_id"),
                        is_blocking=bool(act.get("is_blocking", True)),
                        correlation_id=entry.correlation_id,
                        allow_internal=True,
                        lease_guard=lease_guard,
                    )
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "EXECUTED",
                        "ticket_id": ticket_id,
                        "partner_case_id": case.id,
                        "partner_id": p_id,
                    }

            elif act_type == AutomationActionType.ENQUEUE_NOTIFICATION:
                template_code = str(act.get("template_code") or "AUTOMATION_UPDATE")
                if self.notification_dispatcher is not None and ticket_id is not None:
                    deliv = await self.notification_dispatcher.enqueue_for_ticket(
                        actor,
                        ticket_id=ticket_id,
                        template_code=template_code,
                        channel=str(act.get("channel") or "IN_APP"),
                        dedupe_key=f"NOTIF_AUTO:{effect_key}",
                        context=dict(entry.payload),
                        lease_guard=lease_guard,
                    )
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "EXECUTED",
                        "ticket_id": ticket_id,
                        "delivery_id": deliv.id,
                    }
                else:
                    # Honest status distinction: intent recorded when NotificationDispatcher not wired
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "INTENT_RECORDED",
                        "ticket_id": ticket_id,
                        "template_code": template_code,
                    }

            elif act_type == AutomationActionType.LINK_SHARED_INCIDENT:
                inc_id = str(act.get("incident_id") or entry.payload.get("incident_id") or "")
                if ticket_id is None or not inc_id:
                    outcome_dict = {"type": act_type.value, "status": "SKIPPED", "reason": "missing_ticket_or_incident"}
                    results.append(outcome_dict)
                    continue
                if self.incident_bridge is not None and entry.partner_id is not None:
                    inc = await self.incident_bridge.get_incident(entry.partner_id, inc_id)
                    if inc is None:
                        raise EntityNotFoundError(f"Incident verification failed for '{inc_id}'")
                t_cur = await self.ticket_repo.get_ticket(ticket_id)
                if t_cur is None:
                    raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
                await self.ticket_repo.link_entity(
                    t_cur.id,
                    TicketEntityLink(
                        entity_type=EntityType.INTEGRATION_INCIDENT,
                        entity_id=inc_id,
                        partner_id=entry.partner_id,
                    ),
                    expected_row_version=t_cur.row_version,
                    correlation_id=entry.correlation_id,
                    audit_entry=build_audit_entry(
                        principal=actor,
                        action="AUTOMATION_INCIDENT_LINKED",
                        entity_type="TICKET",
                        entity_id=t_cur.id,
                        ticket_id=t_cur.id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        diff={"incident_id": inc_id, "effect_key": effect_key},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": t_cur.id,
                        "event_type": "TICKET_INCIDENT_LINKED",
                        "dedupe_key": f"LNK_INC:{effect_key}",
                        "correlation_id": entry.correlation_id,
                        "created_at": now_str,
                        "payload": {"ticket_id": t_cur.id, "incident_id": inc_id},
                    },
                    lease_guard=lease_guard,
                )
                outcome_dict = {
                    "type": act_type.value,
                    "status": "EXECUTED",
                    "ticket_id": ticket_id,
                    "incident_id": inc_id,
                }

            elif act_type == AutomationActionType.PROPOSE_ACTION:
                proposed_kind = str(act.get("proposal_action_type") or "MANUAL_REVIEW")
                if self.resolution_service is not None and ticket_id is not None:
                    prop = await self.resolution_service.propose_action(
                        actor,
                        ticket_id=ticket_id,
                        action_type=proposed_kind,
                        command_key=f"AUTOPROP:{effect_key}",
                        reason=str(act.get("reason") or f"Automated proposal from {rule.code}"),
                        amount=act.get("amount"),
                        currency=act.get("currency"),
                        order_id=entry.entity_id if entry.entity_type == EntityType.ORDER else entry.payload.get("order_id"),
                        allow_internal=True,
                        lease_guard=lease_guard,
                    )
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "EXECUTED",
                        "executed_financial_mutation": False,
                        "approval_state": prop.approval_state.value,
                        "action_id": prop.id,
                        "ticket_id": ticket_id,
                    }
                else:
                    outcome_dict = {
                        "type": act_type.value,
                        "status": "INTENT_RECORDED",
                        "executed_financial_mutation": False,
                        "proposal_action_type": proposed_kind,
                        "ticket_id": ticket_id,
                    }
            else:
                outcome_dict = {"type": act_type.value, "status": "INTENT_RECORDED", "ticket_id": ticket_id}

            await self.phase2c_repo.record_automation_effect(
                effect_key=effect_key,
                event_id=entry.id,
                rule_id=rule.id,
                action_index=idx,
                action_type=act_type.value,
                target_entity_id=target_ref,
                status=str(outcome_dict.get("status") or "EXECUTED"),
                result=outcome_dict,
                created_at=now_str,
                lease_guard=lease_guard,
            )
            results.append(outcome_dict)

        return ticket_id, results, halted_mid
