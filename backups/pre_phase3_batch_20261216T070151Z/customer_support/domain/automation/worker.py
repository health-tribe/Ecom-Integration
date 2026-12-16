"""Phase 2C Leased Automation, Retry/DLQ & Mandatory Durable SLA Recovery Worker (M02, M04)."""
from datetime import datetime, timedelta, timezone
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
    ConcurrencyConflictError,
    EntityNotFoundError,
    PolicyViolationError,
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


def _default_clock() -> datetime:
    return datetime.now(timezone.utc)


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
    """Executes leased event automation jobs and durable SLA lifecycle recovery."""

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
        clock: Callable[[], datetime] = _default_clock,
        base_backoff_seconds: int = 10,
    ) -> None:
        self.phase2c_repo = phase2c_repo
        self.ticket_repo = ticket_repo
        self.sla_engine = sla_engine
        self.phase1b_repo = phase1b_repo
        self.policy_provider = policy_provider
        self.identity_provider = identity_provider
        self.incident_bridge = incident_bridge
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
        now_dt = self.clock()
        now_str = format_utc(now_dt)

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
        }

    async def reconcile_sla_lifecycle_recovery(
        self,
        *,
        limit: int = 100,
        actor: Optional[SupportPrincipal] = None,
    ) -> Dict[str, Any]:
        """Consume committed lifecycle outbox rows to repair failed/partial SLA hooks cleanly."""
        eff_actor = actor or _worker_system_principal()
        outbox_rows = await self.phase2c_repo.list_unpublished_outbox(limit=limit)
        repaired_count = 0
        published_count = 0
        failed_count = 0
        now_str = format_utc(self.clock())

        lifecycle_events = {
            "TICKET_CREATED",
            "TICKET_STATUS_CHANGED",
            "MESSAGE_POSTED",
            "support.partner_case.created",
            "support.partner_case.transitioned",
            "support.partner_case.CREATED",
            "support.partner_case.ACKNOWLEDGED",
            "support.partner_case.RESOLVED",
            "support.partner_case.MESSAGE",
        }

        for row in outbox_rows:
            if row.event_type not in lifecycle_events:
                continue
            if self.sla_engine is None:
                continue
            try:
                changed = await self._recover_single_lifecycle_outbox(row, actor=eff_actor)
                if changed:
                    repaired_count += 1
                await self.phase2c_repo.mark_outbox_published(row.id, published_at=now_str)
                published_count += 1
            except Exception:
                failed_count += 1

        return {
            "inspected_outbox": len(outbox_rows),
            "repaired_count": repaired_count,
            "published_count": published_count,
            "failed_count": failed_count,
        }

    async def _recover_single_lifecycle_outbox(
        self,
        row: EventOutboxEntry,
        *,
        actor: SupportPrincipal,
    ) -> bool:
        """Idempotently replay SLA effect for one committed lifecycle outbox row preserving timestamps."""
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

            if vis == MessageVisibility.PARTNER_SHARED and sender_type == SenderType.PARTNER and isinstance(pc_id, str) and pc_id:
                for inst in instances:
                    if inst.partner_case_id == pc_id and inst.timer_type in {
                        SlaTimerType.PARTNER_ACK,
                        SlaTimerType.PARTNER_RESPONSE,
                    } and inst.state.value not in {"COMPLETED", "CANCELLED"}:
                        await self.sla_engine._complete_instance(
                            inst,
                            actor_id=str(p.get("sender_id") or actor.actor_id),
                            reason="Recovered partner SLA completion from shared partner message",
                            correlation_id=corr,
                            occurred_at=msg_dt,
                        )
                        repaired = True
                return repaired

            if vis == MessageVisibility.CUSTOMER_PUBLIC and (
                sender_type == SenderType.AGENT or (sender_type == SenderType.SYSTEM and qualifies)
            ):
                for inst in instances:
                    if inst.partner_case_id is not None:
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
                    if inst.partner_case_id is None and inst.state.value == "PAUSED":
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
            trans_ts = format_utc(trans_dt)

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
                # Avoid stale pause if ticket has already progressed onward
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

    async def _execute_claimed_job(
        self, job: SupportJob, *, actor: SupportPrincipal
    ) -> Dict[str, Any]:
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
            )
            return {"inbox_state": EventInboxState.SKIPPED.value, "rules_executed": 0}

        if await self._is_stale_or_conflicting(entry):
            await self.phase2c_repo.mark_inbox_event_state(
                entry.id,
                EventInboxState.STALE,
                processed_at=format_utc(self.clock()),
                last_error="Stale or out-of-order event skipped (AUT-02)",
                audit_entry=build_audit_entry(
                    principal=actor,
                    action="EVENT_INBOX_MARKED_STALE",
                    entity_type="EVENT_INBOX",
                    entity_id=entry.id,
                    partner_id=entry.partner_id,
                    correlation_id=entry.correlation_id,
                    diff={
                        "source": entry.source.value,
                        "entity_id": entry.entity_id,
                        "source_version": entry.source_version,
                        "source_occurred_at": entry.source_occurred_at,
                    },
                ),
            )
            return {"inbox_state": EventInboxState.STALE.value, "rules_executed": 0}

        executed_count = 0
        # 1. Execute built-in safety/delivery/partner guards + proactive defaults
        affected_ticket_id = await self._apply_builtin_event_handling(entry, actor=actor)

        # 2. Evaluate configured PUBLISHED rules matching event_type
        active_rules = await self.phase2c_repo.list_automation_rules(
            status=AutomationRuleStatus.PUBLISHED,
            event_type=entry.event_type,
            active_only=True,
        )
        ctx = _event_context(entry)
        for rule in active_rules:
            if rule.kill_switch:
                continue
            if not evaluate_declarative_condition(rule.conditions, ctx):
                continue
            target_ticket_id = affected_ticket_id or (
                str(entry.payload.get("ticket_id")) if entry.payload.get("ticket_id") else None
            )
            if not await self._within_rule_limits(rule, target_ticket_id):
                await self.phase2c_repo.record_automation_run(
                    AutomationRun(
                        id="arun_" + uuid.uuid4().hex[:14],
                        rule_id=rule.id,
                        event_id=entry.id,
                        ticket_id=target_ticket_id,
                        state=AutomationRunState.SKIPPED,
                        result={"reason": "cooldown_or_max_executions_reached"},
                        executed_at=format_utc(self.clock()),
                    )
                )
                continue
            action_ticket_id, action_results = await self._execute_rule_actions(
                rule, entry, default_ticket_id=target_ticket_id, actor=actor
            )
            executed_count += 1
            await self.phase2c_repo.record_automation_run(
                AutomationRun(
                    id="arun_" + uuid.uuid4().hex[:14],
                    rule_id=rule.id,
                    event_id=entry.id,
                    ticket_id=action_ticket_id or target_ticket_id,
                    state=AutomationRunState.EXECUTED,
                    result={"actions": action_results},
                    executed_at=format_utc(self.clock()),
                ),
                audit_entry=build_audit_entry(
                    principal=actor,
                    action="AUTOMATION_RULE_EXECUTED",
                    entity_type="AUTOMATION_RULE",
                    entity_id=rule.id,
                    ticket_id=action_ticket_id or target_ticket_id,
                    partner_id=entry.partner_id,
                    correlation_id=entry.correlation_id,
                    diff={"event_id": entry.id, "rule_code": rule.code, "version": rule.version},
                ),
            )

        await self.phase2c_repo.mark_inbox_event_state(
            entry.id,
            EventInboxState.PROCESSED,
            processed_at=format_utc(self.clock()),
        )
        return {"inbox_state": EventInboxState.PROCESSED.value, "rules_executed": executed_count}

    async def _is_stale_or_conflicting(self, entry: EventInboxEntry) -> bool:
        latest = await self.phase2c_repo.get_latest_processed_cursor(
            source=entry.source,
            entity_type=entry.entity_type,
            entity_id=entry.entity_id,
        )
        if latest is None or latest.id == entry.id:
            return False

        in_ts = entry.source_occurred_at or (
            entry.payload.get("created_at") if isinstance(entry.payload.get("created_at"), str) else None
        )
        lat_ts = latest.source_occurred_at or (
            latest.payload.get("created_at") if isinstance(latest.payload.get("created_at"), str) else None
        )

        if entry.source_version is not None and latest.source_version is not None:
            if entry.source_version < latest.source_version:
                return True
            if entry.source_version == latest.source_version and entry.payload_hash != latest.payload_hash:
                return True
            if entry.source_version > latest.source_version:
                return False

        if in_ts and lat_ts:
            if parse_utc(in_ts) < parse_utc(lat_ts):
                return True
        return False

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
        self, entry: EventInboxEntry, *, actor: SupportPrincipal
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
                    msg = TicketMessage(
                        id="msg_" + uuid.uuid4().hex[:14],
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
                    )
                return active[0].id if active else None
            return None

        # Partner subcase closure guard: NEVER auto-resolve master ticket or unrelated partner subcases
        if ev_type in {"PARTNER_CASE_RESOLVED", "support.partner_case.RESOLVED"}:
            return str(payload.get("ticket_id")) if payload.get("ticket_id") else None

        # Built-in proactive creation triggers when customer_id is provided and trigger matches catalog
        trigger_code = str(payload.get("trigger_code") or ev_type).upper()
        if trigger_code in _PROACTIVE_DEFAULTS and payload.get("auto_create", True):
            return await self._create_or_dedupe_proactive_ticket(
                trigger_code=trigger_code,
                entry=entry,
                spec=_PROACTIVE_DEFAULTS[trigger_code],
                actor=actor,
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
    ) -> Optional[str]:
        payload = entry.payload
        cust_id = payload.get("customer_id")
        if not isinstance(cust_id, str) or not cust_id.strip():
            # Cannot fabricate customer ownership if canonical customer_id absent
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
                msg = TicketMessage(
                    id="msg_" + uuid.uuid4().hex[:14],
                    ticket_id=target.id,
                    sender_id=actor.actor_id,
                    sender_type=SenderType.SYSTEM,
                    visibility=MessageVisibility.INTERNAL_ONLY,
                    body=f"Correlated proactive event {trigger_code} ({entry.event_type}) on {entry.entity_type.value}:{entry.entity_id}",
                    created_at=now_str,
                    channel="AUTOMATION",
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
                        "dedupe_key": f"DEDUPE_APPEND:{target.id}:{entry.source_event_id}",
                        "correlation_id": entry.correlation_id,
                        "created_at": now_str,
                        "payload": {"ticket_id": target.id, "event_id": entry.id},
                    },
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
                        )
                return target.id

        # Check for closed prior tickets referencing the same entity -> legitimate recurrence link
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

        ticket_id = str(uuid.uuid4())
        ticket_number = "HT-" + uuid.uuid4().hex[:8].upper()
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

        idem_key = f"pro-{entry.id}"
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
        )
        if created and prior_closed is not None and self.phase1b_repo is not None:
            rel = TicketRelationship(
                id="rel_" + uuid.uuid4().hex[:12],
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
    ) -> Tuple[Optional[str], List[Dict[str, Any]]]:
        ticket_id = default_ticket_id
        results: List[Dict[str, Any]] = []
        now_str = format_utc(self.clock())

        for act in rule.actions:
            act_type = AutomationActionType(str(act["type"]))
            if act_type == AutomationActionType.CREATE_PROACTIVE_TICKET:
                trig = str(act.get("trigger_code") or rule.code)
                spec = {
                    "domain_category": DomainCategory(str(act.get("domain_category") or DomainCategory.COMMERCE.value)),
                    "priority": Priority(str(act.get("priority") or Priority.P2.value)),
                    "severity": Severity(str(act.get("severity") or Severity.MEDIUM.value)),
                    "subject": str(act.get("subject") or rule.name),
                }
                created_id = await self._create_or_dedupe_proactive_ticket(
                    trigger_code=trig, entry=entry, spec=spec, actor=actor
                )
                ticket_id = created_id or ticket_id
                results.append({"type": act_type.value, "ticket_id": created_id})

            elif act_type == AutomationActionType.ADD_SYSTEM_MESSAGE:
                if ticket_id is None:
                    results.append({"type": act_type.value, "skipped": "no_ticket_id"})
                    continue
                body = str(act.get("body") or f"Automation rule {rule.code} applied")
                vis = MessageVisibility(str(act.get("visibility") or MessageVisibility.INTERNAL_ONLY.value))
                qualifies = bool(act.get("qualifies_for_sla_response", False))
                msg = TicketMessage(
                    id="msg_" + uuid.uuid4().hex[:14],
                    ticket_id=ticket_id,
                    sender_id=actor.actor_id,
                    sender_type=SenderType.SYSTEM,
                    visibility=vis,
                    body=body,
                    created_at=now_str,
                    channel="AUTOMATION",
                )
                await self.ticket_repo.add_message(
                    msg,
                    audit_entry=build_audit_entry(
                        principal=actor,
                        action="AUTOMATION_MESSAGE_POSTED",
                        entity_type="TICKET_MESSAGE",
                        entity_id=msg.id,
                        ticket_id=ticket_id,
                        partner_id=entry.partner_id,
                        correlation_id=entry.correlation_id,
                        diff={"rule_code": rule.code, "visibility": vis.value},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": ticket_id,
                        "event_type": "MESSAGE_POSTED",
                        "dedupe_key": f"AUTO_MSG:{msg.id}",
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
                )
                results.append({"type": act_type.value, "message_id": msg.id})

            elif act_type == AutomationActionType.TRANSITION_STATUS:
                if ticket_id is None:
                    results.append({"type": act_type.value, "skipped": "no_ticket_id"})
                    continue
                target_ticket = await self.ticket_repo.get_ticket(ticket_id)
                if target_ticket is None:
                    results.append({"type": act_type.value, "skipped": "ticket_not_found"})
                    continue
                to_status = TicketStatus(str(act["to_status"]))
                # Enforce safety, DNR, and closure protections even if rule misconfigured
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
                        diff={"from": target_ticket.status.value, "to": to_status.value},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "TICKET",
                        "aggregate_id": target_ticket.id,
                        "event_type": "TICKET_STATUS_CHANGED",
                        "dedupe_key": f"AUTO_TR:{target_ticket.id}:{target_ticket.row_version}:{to_status.value}",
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
                results.append({"type": act_type.value, "to_status": to_status.value})

            else:
                # ASSIGN_QUEUE, START_PARTNER_CASE, ENQUEUE_NOTIFICATION, PROPOSE_ACTION (Phase 3A intent only)
                results.append(
                    {
                        "type": act_type.value,
                        "recorded_intent": True,
                        "ticket_id": ticket_id,
                    }
                )
        return ticket_id, results
