"""Phase 2C Automation Rule Governance, Dry-Run Simulation, Kill Switch & DLQ Replay (AUT-04)."""
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    AutomationRuleStatus,
    AutomationRunState,
    SupportRole,
)
from customer_support.domain.errors import (
    EntityNotFoundError,
    PolicyViolationError,
)
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.phase1b_models import (
    evaluate_declarative_condition,
    validate_safe_code,
)
from customer_support.domain.phase2c_models import (
    AutomationGlobalControl,
    AutomationRule,
    AutomationRun,
    DeadLetterJob,
    EventInboxEntry,
    SupportJob,
)
from customer_support.domain.sla.calendar import format_utc
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import require_roles
from customer_support.persistence.phase2c_repositories import Phase2CRepository


_AUTOMATION_READ_WRITE_ROLES = frozenset({
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.SUPER_ADMIN,
})
_AUTOMATION_PUBLISH_ROLES = frozenset({
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})
_KILL_SWITCH_ROLES = frozenset({
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})
_DLQ_ROLES = frozenset({
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})


def _default_clock() -> datetime:
    return datetime.now(timezone.utc)


def _event_to_eval_context(entry: Dict[str, Any]) -> Dict[str, Any]:
    """Flatten EventInboxEntry or synthetic sample event dict into condition evaluation context."""
    payload = dict(entry.get("payload") or {})
    ctx: Dict[str, Any] = {}
    for k, v in payload.items():
        if isinstance(k, str):
            ctx[k] = v
    for key in (
        "event_type",
        "source",
        "entity_type",
        "entity_id",
        "partner_id",
        "source_version",
        "correlation_id",
        "schema_version",
    ):
        if key in entry and entry[key] is not None:
            ctx[key] = entry[key]
    return ctx


class AutomationRuleService:
    """Manages versioned non-financial automation rules, simulation, kill switches, and DLQ replay."""

    def __init__(
        self,
        repository: Phase2CRepository,
        *,
        clock: Callable[[], datetime] = _default_clock,
    ) -> None:
        self.repository = repository
        self.clock = clock

    async def list_rules(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[AutomationRuleStatus] = None,
        event_type: Optional[str] = None,
        active_only: bool = False,
    ) -> List[AutomationRule]:
        require_roles(principal, _AUTOMATION_READ_WRITE_ROLES)
        return await self.repository.list_automation_rules(
            status=status, event_type=event_type, active_only=active_only
        )

    async def create_rule_draft(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        event_type: str,
        conditions: Dict[str, Any],
        actions: Tuple[Dict[str, Any], ...],
        cooldown_seconds: int = 0,
        max_executions_per_ticket: int = 5,
        correlation_id: Optional[str] = None,
    ) -> AutomationRule:
        verified = require_roles(principal, _AUTOMATION_READ_WRITE_ROLES)
        validate_safe_code(code, "code")
        latest = await self.repository.get_automation_rule_by_code(code)
        next_version = (latest.version + 1) if latest is not None else 1
        now_str = format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        rule_id = "arule_" + uuid.uuid4().hex[:14]
        rule = AutomationRule(
            id=rule_id,
            code=code.strip().upper(),
            version=next_version,
            name=name.strip(),
            event_type=event_type.strip(),
            conditions=dict(conditions),
            actions=tuple(dict(a) for a in actions),
            cooldown_seconds=cooldown_seconds,
            max_executions_per_ticket=max_executions_per_ticket,
            status=AutomationRuleStatus.DRAFT,
            active=False,
            kill_switch=False,
            row_version=1,
            created_by=verified.actor_id,
            published_by=None,
            published_at=None,
            created_at=now_str,
        )
        audit = build_audit_entry(
            principal=verified,
            action="AUTOMATION_RULE_DRAFT_CREATED",
            entity_type="AUTOMATION_RULE",
            entity_id=rule_id,
            correlation_id=corr,
            diff={"code": rule.code, "version": next_version, "event_type": rule.event_type},
        )
        return await self.repository.create_automation_rule(rule, audit_entry=audit)

    async def publish_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> AutomationRule:
        verified = require_roles(principal, _AUTOMATION_PUBLISH_ROLES)
        validate_safe_id(rule_id, "rule_id")
        existing = await self.repository.get_automation_rule(rule_id)
        if existing is None:
            raise EntityNotFoundError(f"Automation rule not found: {rule_id}")
        if existing.status != AutomationRuleStatus.DRAFT:
            raise PolicyViolationError(
                f"Published or retired automation rule version ({existing.status.value}) is immutable; create a new DRAFT version"
            )
        exp_ver = expected_row_version if expected_row_version is not None else existing.row_version
        now_str = format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        updated = AutomationRule(
            id=existing.id,
            code=existing.code,
            version=existing.version,
            name=existing.name,
            event_type=existing.event_type,
            conditions=existing.conditions,
            actions=existing.actions,
            cooldown_seconds=existing.cooldown_seconds,
            max_executions_per_ticket=existing.max_executions_per_ticket,
            status=AutomationRuleStatus.PUBLISHED,
            active=True,
            kill_switch=existing.kill_switch,
            row_version=existing.row_version + 1,
            created_by=existing.created_by,
            published_by=verified.actor_id,
            published_at=now_str,
            created_at=existing.created_at,
        )
        audit = build_audit_entry(
            principal=verified,
            action="AUTOMATION_RULE_PUBLISHED",
            entity_type="AUTOMATION_RULE",
            entity_id=existing.id,
            correlation_id=corr,
            diff={"code": existing.code, "version": existing.version},
        )
        return await self.repository.update_automation_rule(
            updated, expected_row_version=exp_ver, audit_entry=audit
        )

    async def toggle_rule_kill_switch(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        enabled: bool,
        reason: Optional[str] = None,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, _KILL_SWITCH_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        if rule_id == "global":
            ctrl = await self.set_global_kill_switch(
                verified, enabled=enabled, reason=reason, correlation_id=corr
            )
            return {
                "scope": "GLOBAL",
                "global_kill_switch": ctrl.global_kill_switch,
                "updated_by": ctrl.updated_by,
                "updated_at": ctrl.updated_at,
                "reason": ctrl.reason,
            }

        validate_safe_id(rule_id, "rule_id")
        existing = await self.repository.get_automation_rule(rule_id)
        if existing is None:
            raise EntityNotFoundError(f"Automation rule not found: {rule_id}")
        exp_ver = expected_row_version if expected_row_version is not None else existing.row_version
        updated = AutomationRule(
            id=existing.id,
            code=existing.code,
            version=existing.version,
            name=existing.name,
            event_type=existing.event_type,
            conditions=existing.conditions,
            actions=existing.actions,
            cooldown_seconds=existing.cooldown_seconds,
            max_executions_per_ticket=existing.max_executions_per_ticket,
            status=existing.status,
            active=existing.active,
            kill_switch=enabled,
            row_version=existing.row_version + 1,
            created_by=existing.created_by,
            published_by=existing.published_by,
            published_at=existing.published_at,
            created_at=existing.created_at,
        )
        audit = build_audit_entry(
            principal=verified,
            action="AUTOMATION_RULE_KILL_SWITCH_SET",
            entity_type="AUTOMATION_RULE",
            entity_id=existing.id,
            correlation_id=corr,
            diff={"kill_switch": enabled, "reason": reason},
        )
        saved = await self.repository.update_automation_rule(
            updated, expected_row_version=exp_ver, audit_entry=audit
        )
        return {
            "scope": "RULE",
            "rule_id": saved.id,
            "code": saved.code,
            "version": saved.version,
            "kill_switch": saved.kill_switch,
            "row_version": saved.row_version,
        }

    async def set_global_kill_switch(
        self,
        principal: Optional[SupportPrincipal],
        *,
        enabled: bool,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> AutomationGlobalControl:
        verified = require_roles(principal, _KILL_SWITCH_ROLES)
        now_str = format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        ctrl = AutomationGlobalControl(
            global_kill_switch=enabled,
            updated_by=verified.actor_id,
            updated_at=now_str,
            reason=reason,
        )
        audit = build_audit_entry(
            principal=verified,
            action="AUTOMATION_GLOBAL_KILL_SWITCH_SET",
            entity_type="AUTOMATION_CONTROLS",
            entity_id="GLOBAL",
            correlation_id=corr,
            diff={"global_kill_switch": enabled, "reason": reason},
        )
        return await self.repository.set_global_control(ctrl, audit_entry=audit)

    async def simulate_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        sample_events: Optional[List[Dict[str, Any]]] = None,
        limit: int = 25,
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Dry-run rule conditions against historical inbox or sample events with zero side effects."""
        verified = require_roles(principal, _AUTOMATION_READ_WRITE_ROLES)
        validate_safe_id(rule_id, "rule_id")
        rule = await self.repository.get_automation_rule(rule_id)
        if rule is None:
            raise EntityNotFoundError(f"Automation rule not found: {rule_id}")
        corr = correlation_id or uuid.uuid4().hex
        now_str = format_utc(self.clock())

        candidates: List[Dict[str, Any]] = []
        if sample_events:
            for idx, item in enumerate(sample_events[:limit]):
                candidates.append(
                    {
                        "event_id": str(item.get("event_id") or f"sample_{idx}"),
                        "event_type": str(item.get("event_type") or rule.event_type),
                        "source": item.get("source") or "INTERNAL_SUPPORT",
                        "entity_type": item.get("entity_type") or "GENERAL",
                        "entity_id": item.get("entity_id") or f"sample-ent-{idx}",
                        "partner_id": item.get("partner_id"),
                        "payload": dict(item.get("payload") or {}),
                        "persisted_inbox": False,
                    }
                )
        else:
            inbox_rows: List[EventInboxEntry] = await self.repository.list_inbox_events(limit=limit)
            for row in inbox_rows:
                if row.event_type != rule.event_type:
                    continue
                candidates.append(
                    {
                        "event_id": row.id,
                        "event_type": row.event_type,
                        "source": row.source.value,
                        "entity_type": row.entity_type.value,
                        "entity_id": row.entity_id,
                        "partner_id": row.partner_id,
                        "payload": row.payload,
                        "persisted_inbox": True,
                    }
                )

        results: List[Dict[str, Any]] = []
        matched_count = 0
        for cand in candidates:
            if cand["event_type"] != rule.event_type:
                matched = False
            else:
                ctx = _event_to_eval_context(cand)
                matched = evaluate_declarative_condition(rule.conditions, ctx)
            if matched:
                matched_count += 1
            planned_actions = [dict(a) for a in rule.actions] if matched else []
            results.append(
                {
                    "event_id": cand["event_id"],
                    "event_type": cand["event_type"],
                    "matched": matched,
                    "would_execute_actions": planned_actions,
                }
            )
            if cand.get("persisted_inbox"):
                run = AutomationRun(
                    id="arun_" + uuid.uuid4().hex[:14],
                    rule_id=rule.id,
                    event_id=str(cand["event_id"]),
                    ticket_id=None,
                    state=AutomationRunState.SIMULATED,
                    result={
                        "matched": matched,
                        "planned_actions": planned_actions,
                        "side_effects": False,
                    },
                    executed_at=now_str,
                )
                await self.repository.record_automation_run(run)

        return {
            "rule_id": rule.id,
            "code": rule.code,
            "version": rule.version,
            "evaluated_count": len(candidates),
            "matched_count": matched_count,
            "side_effects": False,
            "correlation_id": corr,
            "simulated_by": verified.actor_id,
            "evaluations": results,
        }

    async def list_runs(
        self,
        principal: Optional[SupportPrincipal],
        *,
        rule_id: Optional[str] = None,
        ticket_id: Optional[str] = None,
        state: Optional[AutomationRunState] = None,
        limit: int = 100,
    ) -> List[AutomationRun]:
        require_roles(principal, _AUTOMATION_READ_WRITE_ROLES)
        if rule_id is not None:
            validate_safe_id(rule_id, "rule_id")
        if ticket_id is not None:
            validate_safe_id(ticket_id, "ticket_id")
        return await self.repository.list_automation_runs(
            rule_id=rule_id, ticket_id=ticket_id, state=state, limit=limit
        )

    async def list_dlq(
        self,
        principal: Optional[SupportPrincipal],
        *,
        limit: int = 100,
    ) -> List[DeadLetterJob]:
        require_roles(principal, _DLQ_ROLES)
        return await self.repository.list_dead_letter_jobs(limit=limit)

    async def replay_dlq(
        self,
        principal: Optional[SupportPrincipal],
        dlq_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> SupportJob:
        verified = require_roles(principal, _DLQ_ROLES)
        validate_safe_id(dlq_id, "dlq_id")
        existing = await self.repository.get_dead_letter_job(dlq_id)
        if existing is None:
            raise EntityNotFoundError(f"Dead-letter job not found: {dlq_id}")
        if existing.replayed_at is not None:
            raise PolicyViolationError("Dead-letter job has already been replayed")
        now_str = format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        audit = build_audit_entry(
            principal=verified,
            action="DLQ_JOB_REPLAYED",
            entity_type="DEAD_LETTER_JOB",
            entity_id=dlq_id,
            correlation_id=corr,
            diff={
                "original_job_id": existing.job_id,
                "original_dedupe_key": existing.original_dedupe_key,
                "kind": existing.kind,
            },
        )
        return await self.repository.replay_dead_letter_job(
            dlq_id,
            actor_id=verified.actor_id,
            now_utc=now_str,
            audit_entry=audit,
        )
