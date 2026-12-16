"""Phase 2B SLA Warning, Breach, and Idempotent Escalation Worker (Python 3.9)."""
from datetime import datetime, timezone
from typing import Callable, Dict, List, Optional
import uuid

from customer_support.domain.enums import SlaEventType, SlaState
from customer_support.domain.errors import ConcurrencyConflictError
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase2b_models import EscalationRule, SlaEvent, SlaInstance
from customer_support.domain.sla.calendar import elapsed_business_seconds, format_utc, parse_utc
from customer_support.persistence.phase2b_repositories import Phase2BRepository


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


class SlaEscalationWorker:
    """Deterministic SLA scanner emitting warning, breach, and escalation events atomically."""

    def __init__(
        self,
        repo: Phase2BRepository,
        *,
        clock: Callable[[], datetime] = _utc_now,
        worker_id: str = "sla-worker-1",
    ) -> None:
        self.repo = repo
        self.clock = clock
        self.worker_id = worker_id

    async def run_tick(
        self,
        *,
        batch_limit: int = 200,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, int]:
        """Scan due timers once using injectable clock; safe & idempotent across concurrent workers."""
        now_dt = self.clock()
        now_str = format_utc(now_dt)
        corr = correlation_id or uuid.uuid4().hex

        counts = {
            "scanned": 0,
            "warnings": 0,
            "breaches": 0,
            "escalations": 0,
            "conflicts": 0,
        }

        candidates = await self.repo.list_sla_instances_by_state(
            states=(SlaState.RUNNING, SlaState.AT_RISK, SlaState.BREACHED),
            limit=batch_limit,
        )
        for inst in candidates:
            counts["scanned"] += 1
            current = inst

            # 1. Approaching-breach warning detection (RUNNING -> AT_RISK)
            if (
                current.state == SlaState.RUNNING
                and current.warning_at is not None
                and current.warning_triggered_at is None
                and now_dt >= parse_utc(current.warning_at)
                and now_dt < parse_utc(current.deadline_at)
            ):
                updated = SlaInstance(
                    id=current.id,
                    ticket_id=current.ticket_id,
                    partner_case_id=current.partner_case_id,
                    partner_id=current.partner_id,
                    timer_type=current.timer_type,
                    policy_id=current.policy_id,
                    policy_version=current.policy_version,
                    calendar_id=current.calendar_id,
                    calendar_version=current.calendar_version,
                    continuous_clock=current.continuous_clock,
                    started_at=current.started_at,
                    last_resumed_at=current.last_resumed_at,
                    deadline_at=current.deadline_at,
                    warning_at=current.warning_at,
                    paused_at=current.paused_at,
                    target_seconds=current.target_seconds,
                    remaining_seconds=current.remaining_seconds,
                    warning_triggered_at=now_str,
                    breached_at=current.breached_at,
                    state=SlaState.AT_RISK,
                    generation=current.generation,
                    escalation_level=current.escalation_level,
                    cycle_count=current.cycle_count,
                    completed_at=None,
                    row_version=current.row_version,
                    updated_at=now_str,
                )
                warn_ev = SlaEvent(
                    id="slae_" + uuid.uuid4().hex[:12],
                    instance_id=current.id,
                    ticket_id=current.ticket_id,
                    partner_case_id=current.partner_case_id,
                    event_type=SlaEventType.WARNING_TRIGGERED,
                    idempotency_key=f"WARN:{current.id}:{current.generation}:{current.cycle_count}",
                    actor_id=self.worker_id,
                    reason=f"SLA {current.timer_type.value} reached warning threshold",
                    metadata={"warning_at": current.warning_at, "deadline_at": current.deadline_at},
                    occurred_at=now_str,
                )
                outbox = {
                    "id": str(uuid.uuid4()),
                    "event_type": "SLA_WARNING",
                    "dedupe_key": f"SLA_WARN:{current.id}:{current.generation}:{current.cycle_count}",
                    "correlation_id": corr,
                    "ticket_id": current.ticket_id,
                    "partner_case_id": current.partner_case_id,
                    "partner_id": current.partner_id,
                    "timer_type": current.timer_type.value,
                }
                try:
                    current, created = await self.repo.transition_sla_instance(
                        updated,
                        warn_ev,
                        expected_row_version=current.row_version,
                        outbox_payload=outbox,
                    )
                    if created:
                        counts["warnings"] += 1
                except ConcurrencyConflictError:
                    counts["conflicts"] += 1
                    continue

            # 2. Breach detection (RUNNING / AT_RISK -> BREACHED)
            dl_dt = parse_utc(current.deadline_at)
            if current.state in {SlaState.RUNNING, SlaState.AT_RISK} and now_dt >= dl_dt:
                updated_b = SlaInstance(
                    id=current.id,
                    ticket_id=current.ticket_id,
                    partner_case_id=current.partner_case_id,
                    partner_id=current.partner_id,
                    timer_type=current.timer_type,
                    policy_id=current.policy_id,
                    policy_version=current.policy_version,
                    calendar_id=current.calendar_id,
                    calendar_version=current.calendar_version,
                    continuous_clock=current.continuous_clock,
                    started_at=current.started_at,
                    last_resumed_at=current.last_resumed_at,
                    deadline_at=current.deadline_at,
                    warning_at=current.warning_at,
                    paused_at=current.paused_at,
                    target_seconds=current.target_seconds,
                    remaining_seconds=0,
                    warning_triggered_at=current.warning_triggered_at or now_str,
                    breached_at=current.deadline_at,
                    state=SlaState.BREACHED,
                    generation=current.generation,
                    escalation_level=current.escalation_level,
                    cycle_count=current.cycle_count,
                    completed_at=None,
                    row_version=current.row_version,
                    updated_at=now_str,
                )
                breach_ev = SlaEvent(
                    id="slae_" + uuid.uuid4().hex[:12],
                    instance_id=current.id,
                    ticket_id=current.ticket_id,
                    partner_case_id=current.partner_case_id,
                    event_type=SlaEventType.BREACHED,
                    idempotency_key=f"BREACH:{current.id}:{current.generation}",
                    actor_id=self.worker_id,
                    reason=f"SLA {current.timer_type.value} breached deadline {current.deadline_at}",
                    metadata={"deadline_at": current.deadline_at},
                    occurred_at=now_str,
                )
                outbox_b = {
                    "id": str(uuid.uuid4()),
                    "event_type": "SLA_BREACHED",
                    "dedupe_key": f"SLA_BREACH:{current.id}:{current.generation}",
                    "correlation_id": corr,
                    "ticket_id": current.ticket_id,
                    "partner_case_id": current.partner_case_id,
                    "partner_id": current.partner_id,
                    "timer_type": current.timer_type.value,
                }
                try:
                    current, created = await self.repo.transition_sla_instance(
                        updated_b,
                        breach_ev,
                        expected_row_version=current.row_version,
                        outbox_payload=outbox_b,
                    )
                    if created:
                        counts["breaches"] += 1
                except ConcurrencyConflictError:
                    counts["conflicts"] += 1
                    continue

            # 3. Escalation ladder evaluation (only when BREACHED, idempotent per level/repeat)
            if current.state == SlaState.BREACHED and current.breached_at is not None:
                breach_dt = parse_utc(current.breached_at)
                cal = (
                    await self.repo.get_calendar(current.calendar_id)
                    if current.calendar_id
                    else None
                )
                overdue_secs = elapsed_business_seconds(
                    breach_dt,
                    now_dt,
                    timezone_name=cal.timezone if cal else "UTC",
                    working_hours=cal.working_hours if cal else {},
                    holidays=cal.holidays if cal else (),
                    exceptions=cal.exceptions if cal else (),
                    continuous_clock=current.continuous_clock,
                )
                rules: List[EscalationRule] = await self.repo.list_escalation_rules(
                    policy_id=current.policy_id, timer_type=current.timer_type, active_only=True
                )
                for rule in rules:
                    if rule.target_partner_id and current.partner_id and rule.target_partner_id != current.partner_id:
                        # Escalation must never cross partner boundary.
                        continue
                    if overdue_secs < rule.threshold_seconds:
                        continue

                    keys_to_emit: List[str] = [
                        f"ESC:{current.id}:{current.generation}:{rule.level}"
                    ]
                    if rule.repeat_interval_seconds:
                        extra_repeats = (overdue_secs - rule.threshold_seconds) // rule.repeat_interval_seconds
                        for rep_idx in range(1, extra_repeats + 1):
                            keys_to_emit.append(
                                f"ESC:{current.id}:{current.generation}:{rule.level}:R{rep_idx}"
                            )

                    for esc_key in keys_to_emit:
                        new_level = max(current.escalation_level, rule.level)
                        upd_e = SlaInstance(
                            id=current.id,
                            ticket_id=current.ticket_id,
                            partner_case_id=current.partner_case_id,
                            partner_id=current.partner_id,
                            timer_type=current.timer_type,
                            policy_id=current.policy_id,
                            policy_version=current.policy_version,
                            calendar_id=current.calendar_id,
                            calendar_version=current.calendar_version,
                            continuous_clock=current.continuous_clock,
                            started_at=current.started_at,
                            last_resumed_at=current.last_resumed_at,
                            deadline_at=current.deadline_at,
                            warning_at=current.warning_at,
                            paused_at=current.paused_at,
                            target_seconds=current.target_seconds,
                            remaining_seconds=0,
                            warning_triggered_at=current.warning_triggered_at,
                            breached_at=current.breached_at,
                            state=SlaState.BREACHED,
                            generation=current.generation,
                            escalation_level=new_level,
                            cycle_count=current.cycle_count,
                            completed_at=None,
                            row_version=current.row_version,
                            updated_at=now_str,
                        )
                        esc_ev = SlaEvent(
                            id="slae_" + uuid.uuid4().hex[:12],
                            instance_id=current.id,
                            ticket_id=current.ticket_id,
                            partner_case_id=current.partner_case_id,
                            event_type=SlaEventType.ESCALATED,
                            escalation_level=rule.level,
                            idempotency_key=esc_key,
                            actor_id=self.worker_id,
                            reason=f"Escalation L{rule.level} triggered on {current.timer_type.value}",
                            metadata={
                                "rule_id": rule.id,
                                "target_queue_id": rule.target_queue_id,
                                "target_actor_id": rule.target_actor_id,
                                "notify_roles": list(rule.notify_roles),
                            },
                            occurred_at=now_str,
                        )
                        audit = AuditLogEntry(
                            id=str(uuid.uuid4()),
                            actor_id=self.worker_id,
                            actor_type="SYSTEM",
                            actor_role="INTERNAL_SERVICE",
                            action="SLA_ESCALATED",
                            entity_type="SLA_INSTANCE",
                            entity_id=current.id,
                            correlation_id=corr,
                            diff={
                                "timer_type": current.timer_type.value,
                                "level": rule.level,
                                "target_queue_id": rule.target_queue_id,
                                "idempotency_key": esc_key,
                            },
                            occurred_at=now_str,
                            ticket_id=current.ticket_id,
                            partner_id=current.partner_id,
                        )
                        outbox_e = {
                            "id": str(uuid.uuid4()),
                            "event_type": "SLA_ESCALATED",
                            "dedupe_key": esc_key,
                            "correlation_id": corr,
                            "ticket_id": current.ticket_id,
                            "partner_case_id": current.partner_case_id,
                            "partner_id": current.partner_id,
                            "level": rule.level,
                            "target_queue_id": rule.target_queue_id,
                            "notify_roles": list(rule.notify_roles),
                            "dispatch_deferred_to_phase_3c": True,
                        }
                        try:
                            current, created = await self.repo.transition_sla_instance(
                                upd_e,
                                esc_ev,
                                expected_row_version=current.row_version,
                                audit_entry=audit,
                                outbox_payload=outbox_e,
                                update_ticket_escalation_level=new_level,
                            )
                            if created:
                                counts["escalations"] += 1
                        except ConcurrencyConflictError:
                            counts["conflicts"] += 1
                            break

        return counts
