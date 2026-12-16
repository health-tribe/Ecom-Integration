"""FastAPI routes for Phase 2B SLA, Business Calendars & Escalation endpoints (Python 3.9)."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase2b_schemas import (
    CalendarCreateBody,
    EscalationRuleCreateBody,
    SlaPolicyActionBody,
    SlaPolicyCreateBody,
    SlaPolicyUpdateDraftBody,
    SlaSimulateBody,
)
from customer_support.domain.enums import (
    PolicyLifecycleStatus,
    SlaState,
    SlaTimerType,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id


def _to_http(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _cal_view(cal: Any) -> Dict[str, Any]:
    return {
        "id": cal.id,
        "code": cal.code,
        "version": cal.version,
        "name": cal.name,
        "timezone": cal.timezone,
        "working_hours": cal.working_hours,
        "holidays": list(cal.holidays),
        "exceptions": list(cal.exceptions),
        "is_continuous_24x7": cal.is_continuous_24x7,
        "partner_id": cal.partner_id,
        "active": cal.active,
        "created_at": cal.created_at,
    }


def _pol_view(pol: Any) -> Dict[str, Any]:
    return {
        "id": pol.id,
        "code": pol.code,
        "version": pol.version,
        "name": pol.name,
        "status": pol.status.value,
        "priority": pol.priority.value if pol.priority else None,
        "severity": pol.severity.value if pol.severity else None,
        "domain_category": pol.domain_category.value if pol.domain_category else None,
        "category_id": pol.category_id,
        "partner_id": pol.partner_id,
        "calendar_id": pol.calendar_id,
        "calendar_version": pol.calendar_version,
        "continuous_clock": pol.continuous_clock,
        "timers_seconds": pol.timers_seconds,
        "warning_ratio_pct": pol.warning_ratio_pct,
        "pause_rules": pol.pause_rules,
        "recurrence_rules": pol.recurrence_rules,
        "approval_required": pol.approval_required,
        "escalation_policy_ref": pol.escalation_policy_ref,
        "effective_from": pol.effective_from,
        "effective_until": pol.effective_until,
        "row_version": pol.row_version,
        "published_by": pol.published_by,
        "published_at": pol.published_at,
        "created_at": pol.created_at,
    }


def _rule_view(r: Any) -> Dict[str, Any]:
    return {
        "id": r.id,
        "policy_id": r.policy_id,
        "timer_type": r.timer_type.value,
        "level": r.level,
        "threshold_seconds": r.threshold_seconds,
        "target_queue_id": r.target_queue_id,
        "target_partner_id": r.target_partner_id,
        "target_actor_id": r.target_actor_id,
        "notify_roles": list(r.notify_roles),
        "repeat_interval_seconds": r.repeat_interval_seconds,
        "active": r.active,
        "created_at": r.created_at,
    }


def _inst_view(i: Any) -> Dict[str, Any]:
    return {
        "id": i.id,
        "ticket_id": i.ticket_id,
        "partner_case_id": i.partner_case_id,
        "partner_id": i.partner_id,
        "timer_type": i.timer_type.value,
        "policy_id": i.policy_id,
        "policy_version": i.policy_version,
        "calendar_id": i.calendar_id,
        "calendar_version": i.calendar_version,
        "continuous_clock": i.continuous_clock,
        "started_at": i.started_at,
        "last_resumed_at": i.last_resumed_at,
        "deadline_at": i.deadline_at,
        "warning_at": i.warning_at,
        "paused_at": i.paused_at,
        "target_seconds": i.target_seconds,
        "remaining_seconds": i.remaining_seconds,
        "warning_triggered_at": i.warning_triggered_at,
        "breached_at": i.breached_at,
        "state": i.state.value,
        "generation": i.generation,
        "escalation_level": i.escalation_level,
        "cycle_count": i.cycle_count,
        "completed_at": i.completed_at,
        "row_version": i.row_version,
        "updated_at": i.updated_at,
    }


def _ev_view(e: Any) -> Dict[str, Any]:
    return {
        "id": e.id,
        "instance_id": e.instance_id,
        "ticket_id": e.ticket_id,
        "partner_case_id": e.partner_case_id,
        "event_type": e.event_type.value,
        "escalation_level": e.escalation_level,
        "idempotency_key": e.idempotency_key,
        "actor_id": e.actor_id,
        "reason": e.reason,
        "metadata": e.metadata,
        "occurred_at": e.occurred_at,
    }


def register_phase2b_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    sla_policy_service: Any = None,
    sla_engine: Any = None,
) -> None:
    """Register Group 7 & Partner SLA endpoints when Phase 2B services are wired."""
    if sla_policy_service is None or sla_engine is None:
        return

    @router.get("/admin/calendars")
    async def list_calendars(
        response: Response,
        partner_id: Optional[str] = None,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            rows = await sla_policy_service.list_calendars(principal, partner_id=partner_id)
            return [_cal_view(c) for c in rows]
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/calendars", status_code=201)
    async def create_calendar(
        body: CalendarCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            wh = {
                k: [(iv[0], iv[1]) for iv in v] for k, v in body.working_hours.items()
            }
            cal = await sla_policy_service.create_calendar(
                principal,
                code=body.code,
                name=body.name,
                timezone_name=body.timezone,
                working_hours=wh,
                holidays=tuple(body.holidays),
                exceptions=tuple(body.exceptions),
                is_continuous_24x7=body.is_continuous_24x7,
                partner_id=body.partner_id,
            )
            return _cal_view(cal)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/admin/sla-policies")
    async def list_sla_policies(
        response: Response,
        status: Optional[PolicyLifecycleStatus] = None,
        partner_id: Optional[str] = None,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            rows = await sla_policy_service.list_policies(
                principal, status=status, partner_id=partner_id
            )
            return [_pol_view(p) for p in rows]
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/sla-policies", status_code=201)
    async def create_sla_policy(
        body: SlaPolicyCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            pol = await sla_policy_service.create_policy(
                principal,
                code=body.code,
                name=body.name,
                timers_seconds=body.timers_seconds,
                warning_ratio_pct=body.warning_ratio_pct,
                priority=body.priority,
                severity=body.severity,
                domain_category=body.domain_category,
                category_id=body.category_id,
                partner_id=body.partner_id,
                calendar_id=body.calendar_id,
                continuous_clock=body.continuous_clock,
                pause_rules=body.pause_rules,
                recurrence_rules=body.recurrence_rules,
                approval_required=body.approval_required,
                escalation_policy_ref=body.escalation_policy_ref,
                effective_from=body.effective_from,
                effective_until=body.effective_until,
            )
            return _pol_view(pol)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.put("/admin/sla-policies/{policy_id}")
    async def update_draft_sla_policy(
        policy_id: str,
        body: SlaPolicyUpdateDraftBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(policy_id, "policy_id")
            pol = await sla_policy_service.update_draft_policy(
                principal,
                policy_id,
                expected_row_version=body.expected_row_version,
                name=body.name,
                timers_seconds=body.timers_seconds,
                warning_ratio_pct=body.warning_ratio_pct,
                pause_rules=body.pause_rules,
                recurrence_rules=body.recurrence_rules,
                calendar_id=body.calendar_id,
            )
            return _pol_view(pol)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/sla-policies/{policy_id}/publish")
    async def publish_sla_policy(
        policy_id: str,
        body: SlaPolicyActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(policy_id, "policy_id")
            pol = await sla_policy_service.publish_policy(
                principal, policy_id, expected_row_version=body.expected_row_version
            )
            return _pol_view(pol)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/sla-policies/{policy_id}/retire")
    async def retire_sla_policy(
        policy_id: str,
        body: SlaPolicyActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(policy_id, "policy_id")
            pol = await sla_policy_service.retire_policy(
                principal, policy_id, expected_row_version=body.expected_row_version
            )
            return _pol_view(pol)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/sla-policies/simulate")
    async def simulate_sla_policy(
        body: SlaSimulateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(body.policy_id, "policy_id")
            return await sla_policy_service.simulate_policy(
                principal, body.policy_id, started_at_utc=body.started_at_utc
            )
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/admin/escalation-rules")
    async def list_escalation_rules(
        response: Response,
        policy_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if policy_id is not None:
                validate_safe_id(policy_id, "policy_id")
            rows = await sla_policy_service.list_escalation_rules(
                principal, policy_id=policy_id, timer_type=timer_type
            )
            return [_rule_view(r) for r in rows]
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/escalation-rules", status_code=201)
    async def create_escalation_rule(
        body: EscalationRuleCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            rule = await sla_policy_service.create_escalation_rule(
                principal,
                policy_id=body.policy_id,
                timer_type=body.timer_type,
                level=body.level,
                threshold_seconds=body.threshold_seconds,
                target_queue_id=body.target_queue_id,
                target_partner_id=body.target_partner_id,
                target_actor_id=body.target_actor_id,
                notify_roles=tuple(body.notify_roles),
                repeat_interval_seconds=body.repeat_interval_seconds,
            )
            return _rule_view(rule)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/admin/tickets/{ticket_id}/slas")
    async def get_ticket_slas(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            data = await sla_engine.list_ticket_slas(principal, ticket_id)
            return {
                "ticket_id": data["ticket_id"],
                "instances": [_inst_view(i) for i in data["instances"]],
                "events": [_ev_view(e) for e in data["events"]],
                "config_alerts": [
                    {
                        "id": a.id,
                        "action": a.action,
                        "correlation_id": a.correlation_id,
                        "diff": a.diff,
                        "occurred_at": a.occurred_at,
                    }
                    for a in data.get("config_alerts", [])
                ],
            }
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/admin/sla/instances")
    async def list_sla_instances(
        response: Response,
        state: Optional[SlaState] = None,
        partner_id: Optional[str] = None,
        timer_type: Optional[SlaTimerType] = None,
        limit: int = Query(100, ge=1, le=500),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            rows = await sla_engine.list_sla_instances(
                principal,
                state=state,
                partner_id=partner_id,
                timer_type=timer_type,
                limit=limit,
            )
            return [_inst_view(i) for i in rows]
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/partners/{partner_id}/cases/{case_id}/slas")
    async def get_partner_case_slas(
        partner_id: str,
        case_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(partner_id, "partner_id")
            validate_safe_id(case_id, "case_id")
            data = await sla_engine.list_partner_case_slas(principal, partner_id, case_id)
            return {
                "ticket_id": data["ticket_id"],
                "partner_case_id": data["partner_case_id"],
                "partner_id": data["partner_id"],
                "instances": [_inst_view(i) for i in data["instances"]],
                "events": [_ev_view(e) for e in data["events"]],
            }
        except SupportError as exc:
            raise _to_http(exc) from None
