"""FastAPI router mounting Phase 1B Customer Support endpoints under /api/v1/support."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase1b_schemas import (
    AvailabilityUpdateBody,
    CategoryCreateBody,
    CategoryUpdateBody,
    ParticipantAddBody,
    PartnerCaseAcknowledgeBody,
    PartnerCaseCreateBody,
    PartnerCaseProposeResolutionBody,
    PartnerCaseTransitionBody,
    PartnerProfileUpsertBody,
    QueueCreateBody,
    QueueMemberUpsertBody,
    QueueUpdateBody,
    RelationshipCreateBody,
    RoutingRuleCreateBody,
    RoutingSimulateBody,
    TicketAssignBody,
    TicketClaimBody,
    TicketRouteBody,
)
from customer_support.api.schemas import MessagePostBody, MessageView
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    AgentAvailabilityState,
    MessageVisibility,
    PartnerCaseStatus,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.partner_cases.service import (
    PartnerSupportService,
    to_partner_case_contract,
)
from customer_support.domain.phase1b_models import (
    AgentAvailability,
    PartnerCase,
    PartnerProfile,
    QueueMember,
    RoutingRule,
    SupportQueue,
    TicketAssignment,
    TicketCategory,
    TicketParticipant,
    TicketRelationship,
)
from customer_support.domain.queues.service import QueueService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.tickets.assignments import (
    AssignmentService,
    ParticipantService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService


def _to_http(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _cat_view(cat: TicketCategory, *, customer_view: bool = False) -> Dict[str, Any]:
    base: Dict[str, Any] = {
        "id": cat.id,
        "code": cat.code,
        "name": cat.name,
        "parent_id": cat.parent_id,
        "level": cat.level,
        "domain_category": cat.domain_category.value,
        "evidence_required": cat.evidence_required,
        "display_order": cat.display_order,
        "form_schema_version": cat.form_schema_version,
        "form_schema": cat.form_schema.to_dict() if cat.form_schema else None,
    }
    if not customer_view:
        base.update({
            "default_priority": cat.default_priority.value,
            "default_severity": cat.default_severity.value,
            "default_queue_id": cat.default_queue_id,
            "default_policy_id": cat.default_policy_id,
            "is_customer_visible": cat.is_customer_visible,
            "is_internal_only": cat.is_internal_only,
            "is_safety_critical": cat.is_safety_critical,
            "active": cat.active,
            "metadata": cat.metadata,
            "created_at": cat.created_at,
            "updated_at": cat.updated_at,
        })
    return base


def _queue_view(q: SupportQueue) -> Dict[str, Any]:
    return {
        "id": q.id,
        "code": q.code,
        "name": q.name,
        "scope": q.scope.value,
        "assignment_strategy": q.assignment_strategy.value,
        "partner_id": q.partner_id,
        "team_name": q.team_name,
        "description": q.description,
        "default_priority": q.default_priority.value,
        "max_capacity_per_agent": q.max_capacity_per_agent,
        "escalation_policy_id": q.escalation_policy_id,
        "fallback_queue_id": q.fallback_queue_id,
        "active": q.active,
        "created_at": q.created_at,
        "updated_at": q.updated_at,
    }


def _member_view(m: QueueMember) -> Dict[str, Any]:
    return {
        "id": m.id,
        "queue_id": m.queue_id,
        "agent_id": m.agent_id,
        "role_in_queue": m.role_in_queue.value,
        "skills": list(m.skills),
        "partner_scope_id": m.partner_scope_id,
        "max_concurrent": m.max_concurrent,
        "is_supervisor": m.is_supervisor,
        "active": m.active,
        "joined_at": m.joined_at,
        "updated_at": m.updated_at,
    }


def _avail_view(a: AgentAvailability) -> Dict[str, Any]:
    return {
        "agent_id": a.agent_id,
        "state": a.state.value,
        "capacity": a.capacity,
        "active_tickets_count": a.active_tickets_count,
        "partner_scope_id": a.partner_scope_id,
        "shift_end_at": a.shift_end_at,
        "updated_at": a.updated_at,
        "row_version": a.row_version,
    }


def _rule_view(r: RoutingRule) -> Dict[str, Any]:
    return {
        "id": r.id,
        "code": r.code,
        "version": r.version,
        "name": r.name,
        "priority": r.priority,
        "conditions": r.conditions,
        "target_queue_id": r.target_queue_id,
        "assignment_strategy": r.assignment_strategy.value,
        "is_safety_override": r.is_safety_override,
        "status": r.status.value,
        "active": r.active,
        "partner_id": r.partner_id,
        "notes": r.notes,
        "created_by": r.created_by,
        "created_at": r.created_at,
        "published_at": r.published_at,
    }


def _assign_view(a: TicketAssignment, *, row_version: Optional[int] = None) -> Dict[str, Any]:
    out: Dict[str, Any] = {
        "id": a.id,
        "ticket_id": a.ticket_id,
        "queue_id": a.queue_id,
        "agent_id": a.agent_id,
        "assigned_by": a.assigned_by,
        "assignment_type": a.assignment_type,
        "reason": a.reason,
        "assigned_at": a.assigned_at,
        "ended_at": a.ended_at,
    }
    if row_version is not None:
        out["row_version"] = row_version
    return out


def _profile_view(p: PartnerProfile) -> Dict[str, Any]:
    return {
        "id": p.id,
        "partner_id": p.partner_id,
        "partner_name": p.partner_name,
        "portal_mode": p.portal_mode.value,
        "supported_categories": list(p.supported_categories),
        "supported_resolution_types": list(p.supported_resolution_types),
        "default_queue_id": p.default_queue_id,
        "support_contacts": list(p.support_contacts),
        "escalation_contacts": list(p.escalation_contacts),
        "business_calendar_ref": p.business_calendar_ref,
        "sla_policy_ref": p.sla_policy_ref,
        "evidence_requirements": p.evidence_requirements,
        "active": p.active,
        "created_at": p.created_at,
        "updated_at": p.updated_at,
    }


def _partner_case_view(c: PartnerCase) -> Dict[str, Any]:
    return {
        "id": c.id,
        "ticket_id": c.ticket_id,
        "partner_id": c.partner_id,
        "scope_key": c.scope_key,
        "issue_category_id": c.issue_category_id,
        "status": c.status.value,
        "order_id": c.order_id,
        "fulfilment_unit_id": c.fulfilment_unit_id,
        "connection_id": c.connection_id,
        "provider": c.provider,
        "assigned_queue_id": c.assigned_queue_id,
        "assigned_partner_actor_id": c.assigned_partner_actor_id,
        "linked_incident_id": c.linked_incident_id,
        "entity_refs": list(c.entity_refs),
        "summary": c.summary,
        "is_blocking": c.is_blocking,
        "proposed_resolution": c.proposed_resolution,
        "acknowledged_at": c.acknowledged_at,
        "responded_at": c.responded_at,
        "resolved_at": c.resolved_at,
        "sla_policy_ref": c.sla_policy_ref,
        "first_response_due_at": c.first_response_due_at,
        "resolution_due_at": c.resolution_due_at,
        "row_version": c.row_version,
        "created_at": c.created_at,
        "updated_at": c.updated_at,
    }


def _rel_view(r: TicketRelationship) -> Dict[str, Any]:
    return {
        "id": r.id,
        "ticket_id": r.ticket_id,
        "related_ticket_id": r.related_ticket_id,
        "relation_type": r.relation_type.value,
        "created_by": r.created_by,
        "notes": r.notes,
        "incident_ref": r.incident_ref,
        "created_at": r.created_at,
    }


def _part_view(p: TicketParticipant) -> Dict[str, Any]:
    return {
        "id": p.id,
        "ticket_id": p.ticket_id,
        "actor_id": p.actor_id,
        "participant_role": p.participant_role.value,
        "partner_id": p.partner_id,
        "can_view_internal_notes": p.can_view_internal_notes,
        "can_reply": p.can_reply,
        "added_by": p.added_by,
        "added_at": p.added_at,
        "revoked_at": p.revoked_at,
        "revoked_by": p.revoked_by,
    }


def register_phase1b_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    ticket_service: TicketService,
    category_service: Optional[CategoryService] = None,
    queue_service: Optional[QueueService] = None,
    routing_engine: Optional[RoutingEngine] = None,
    assignment_service: Optional[AssignmentService] = None,
    partner_service: Optional[PartnerSupportService] = None,
    relationship_service: Optional[RelationshipService] = None,
    participant_service: Optional[ParticipantService] = None,
) -> None:
    """Attach Phase 1B endpoints to the /api/v1/support router when configured."""

    if category_service is not None:
        cat_svc = category_service

        @router.get("/customer/categories")
        async def list_customer_categories(
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await cat_svc.list_customer_categories(principal)
                return [_cat_view(c, customer_view=True) for c in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/categories")
        async def list_admin_categories(
            response: Response,
            active_only: bool = False,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await cat_svc.list_admin_categories(principal, active_only=active_only)
                return [_cat_view(c, customer_view=False) for c in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/categories", status_code=201)
        async def create_category(
            body: CategoryCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                cat = await cat_svc.create_category(
                    principal,
                    code=body.code,
                    name=body.name,
                    domain_category=body.domain_category,
                    default_priority=body.default_priority,
                    default_severity=body.default_severity,
                    parent_id=body.parent_id,
                    description=body.description,
                    default_queue_id=body.default_queue_id,
                    default_policy_id=body.default_policy_id,
                    form_schema=body.form_schema,
                    evidence_required=body.evidence_required,
                    is_customer_visible=body.is_customer_visible,
                    is_internal_only=body.is_internal_only,
                    is_safety_critical=body.is_safety_critical,
                    display_order=body.display_order,
                    metadata=body.metadata,
                )
                return _cat_view(cat)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.put("/admin/categories/{category_id}")
        async def update_category(
            category_id: str,
            body: CategoryUpdateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(category_id, "category_id")
                cat = await cat_svc.update_category(
                    principal,
                    category_id,
                    name=body.name,
                    parent_id=body.parent_id,
                    clear_parent=body.clear_parent,
                    default_priority=body.default_priority,
                    default_severity=body.default_severity,
                    description=body.description,
                    default_queue_id=body.default_queue_id,
                    default_policy_id=body.default_policy_id,
                    form_schema=body.form_schema,
                    evidence_required=body.evidence_required,
                    is_customer_visible=body.is_customer_visible,
                    is_internal_only=body.is_internal_only,
                    is_safety_critical=body.is_safety_critical,
                    active=body.active,
                    display_order=body.display_order,
                    metadata=body.metadata,
                )
                return _cat_view(cat)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.delete("/admin/categories/{category_id}")
        async def delete_category(
            category_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(category_id, "category_id")
                await cat_svc.delete_category(principal, category_id)
                return {"deleted": True}
            except SupportError as exc:
                raise _to_http(exc) from None

    if queue_service is not None:
        q_svc = queue_service

        @router.get("/admin/queues")
        async def list_queues(
            response: Response,
            active_only: bool = False,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await q_svc.list_queues(principal, active_only=active_only)
                return [_queue_view(q) for q in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/queues", status_code=201)
        async def create_queue(
            body: QueueCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                q = await q_svc.create_queue(
                    principal,
                    code=body.code,
                    name=body.name,
                    scope=body.scope,
                    assignment_strategy=body.assignment_strategy,
                    partner_id=body.partner_id,
                    team_name=body.team_name,
                    description=body.description,
                    default_priority=body.default_priority,
                    max_capacity_per_agent=body.max_capacity_per_agent,
                    escalation_policy_id=body.escalation_policy_id,
                    fallback_queue_id=body.fallback_queue_id,
                )
                return _queue_view(q)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.put("/admin/queues/{queue_id}")
        async def update_queue(
            queue_id: str,
            body: QueueUpdateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(queue_id, "queue_id")
                if not body.active:
                    q = await q_svc.deactivate_queue(principal, queue_id)
                else:
                    q = await q_svc.get_queue(principal, queue_id)
                return _queue_view(q)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/queues/{queue_id}/members")
        async def list_queue_members(
            queue_id: str,
            response: Response,
            active_only: bool = True,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(queue_id, "queue_id")
                rows = await q_svc.list_members(principal, queue_id, active_only=active_only)
                return [_member_view(m) for m in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/queues/{queue_id}/members", status_code=201)
        async def upsert_queue_member(
            queue_id: str,
            body: QueueMemberUpsertBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(queue_id, "queue_id")
                m = await q_svc.upsert_member(
                    principal,
                    queue_id,
                    agent_id=body.agent_id,
                    role_in_queue=body.role_in_queue,
                    skills=tuple(body.skills),
                    partner_scope_id=body.partner_scope_id,
                    max_concurrent=body.max_concurrent,
                    is_supervisor=body.is_supervisor,
                    active=body.active,
                )
                return _member_view(m)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.delete("/admin/queues/{queue_id}/members/{agent_id}")
        async def remove_queue_member(
            queue_id: str,
            agent_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(queue_id, "queue_id")
                validate_safe_id(agent_id, "agent_id")
                m = await q_svc.remove_member(principal, queue_id, agent_id)
                return _member_view(m)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/agents/availability")
        async def list_agent_availability(
            response: Response,
            state: Optional[AgentAvailabilityState] = None,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await q_svc.list_agent_availability(principal, state=state)
                return [_avail_view(a) for a in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.put("/admin/agents/me/availability")
        async def update_my_availability(
            body: AvailabilityUpdateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                avail = await q_svc.set_agent_availability(
                    principal,
                    getattr(principal, "actor_id", ""),
                    state=body.state,
                    capacity=body.capacity,
                    partner_scope_id=body.partner_scope_id,
                    shift_end_at=body.shift_end_at,
                    expected_row_version=body.expected_row_version,
                )
                return _avail_view(avail)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.put("/admin/agents/{agent_id}/availability")
        async def update_agent_availability(
            agent_id: str,
            body: AvailabilityUpdateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(agent_id, "agent_id")
                avail = await q_svc.set_agent_availability(
                    principal,
                    agent_id,
                    state=body.state,
                    capacity=body.capacity,
                    partner_scope_id=body.partner_scope_id,
                    shift_end_at=body.shift_end_at,
                    expected_row_version=body.expected_row_version,
                )
                return _avail_view(avail)
            except SupportError as exc:
                raise _to_http(exc) from None

    if routing_engine is not None:
        r_eng = routing_engine

        @router.get("/admin/routing-rules")
        async def list_routing_rules(
            response: Response,
            active_only: bool = False,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rows = await r_eng.list_rules(principal, active_only=active_only)
                return [_rule_view(r) for r in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/routing-rules", status_code=201)
        async def create_routing_rule(
            body: RoutingRuleCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                rule = await r_eng.create_rule(
                    principal,
                    code=body.code,
                    version=body.version,
                    name=body.name,
                    priority=body.priority,
                    conditions=body.conditions,
                    target_queue_id=body.target_queue_id,
                    assignment_strategy=body.assignment_strategy,
                    is_safety_override=body.is_safety_override,
                    partner_id=body.partner_id,
                    notes=body.notes,
                    publish=body.publish,
                )
                return _rule_view(rule)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/routing-rules/simulate")
        async def simulate_routing(
            body: RoutingSimulateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                dec = await r_eng.simulate(
                    principal,
                    context=body.context,
                    fallback_queue_id=body.fallback_queue_id,
                )
                return {
                    "matched": dec.matched,
                    "rule_id": dec.rule_id,
                    "rule_code": dec.rule_code,
                    "rule_version": dec.rule_version,
                    "target_queue_id": dec.target_queue_id,
                    "assignment_strategy": dec.assignment_strategy.value,
                    "used_fallback": dec.used_fallback,
                    "safety_override_applied": dec.safety_override_applied,
                    "reason": dec.reason,
                    "evaluated_rule_count": dec.evaluated_rule_count,
                    "candidate_agent_id": dec.candidate_agent_id,
                }
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/routing-rules/{rule_id}/simulate")
        async def simulate_routing_for_rule(
            rule_id: str,
            body: RoutingSimulateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(rule_id, "rule_id")
                dec = await r_eng.simulate(
                    principal,
                    context=body.context,
                    fallback_queue_id=body.fallback_queue_id,
                )
                return {
                    "matched": dec.matched,
                    "rule_id": dec.rule_id,
                    "rule_code": dec.rule_code,
                    "rule_version": dec.rule_version,
                    "target_queue_id": dec.target_queue_id,
                    "assignment_strategy": dec.assignment_strategy.value,
                    "used_fallback": dec.used_fallback,
                    "safety_override_applied": dec.safety_override_applied,
                    "reason": dec.reason,
                    "evaluated_rule_count": dec.evaluated_rule_count,
                    "candidate_agent_id": dec.candidate_agent_id,
                }
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/routing-rules/{rule_id}/publish")
        async def publish_routing_rule(
            rule_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(rule_id, "rule_id")
                rule = await r_eng.publish_rule(principal, rule_id)
                return _rule_view(rule)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/routing-rules/{rule_id}/retire")
        async def retire_routing_rule(
            rule_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(rule_id, "rule_id")
                rule = await r_eng.retire_rule(principal, rule_id)
                return _rule_view(rule)
            except SupportError as exc:
                raise _to_http(exc) from None

    if routing_engine is not None and assignment_service is not None:
        r_eng_t = routing_engine
        a_svc_t = assignment_service

        @router.post("/admin/tickets/{ticket_id}/route")
        async def route_ticket_endpoint(
            ticket_id: str,
            body: TicketRouteBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                ticket = await ticket_service.get_admin_ticket(principal, ticket_id)
                dec = await r_eng_t.route_ticket(
                    ticket,
                    fallback_queue_id=body.fallback_queue_id,
                    extra_context=body.extra_context or None,
                    record=True,
                )
                asg, new_ver = await a_svc_t.assign_ticket(
                    principal,
                    ticket.id,
                    expected_row_version=ticket.row_version,
                    queue_id=dec.target_queue_id,
                    agent_id=dec.candidate_agent_id,
                    reason=dec.reason,
                    assignment_type="AUTO_ROUTED",
                    is_automatic=True,
                )
                return {
                    "decision": {
                        "matched": dec.matched,
                        "rule_id": dec.rule_id,
                        "rule_code": dec.rule_code,
                        "rule_version": dec.rule_version,
                        "target_queue_id": dec.target_queue_id,
                        "used_fallback": dec.used_fallback,
                        "safety_override_applied": dec.safety_override_applied,
                        "reason": dec.reason,
                    },
                    "assignment": _assign_view(asg, row_version=new_ver),
                }
            except SupportError as exc:
                raise _to_http(exc) from None

    if assignment_service is not None:
        a_svc = assignment_service

        @router.post("/admin/tickets/{ticket_id}/assign")
        async def assign_ticket(
            ticket_id: str,
            body: TicketAssignBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                asg, new_ver = await a_svc.assign_ticket(
                    principal,
                    ticket_id,
                    expected_row_version=body.expected_row_version,
                    queue_id=body.queue_id,
                    agent_id=body.agent_id,
                    reason=body.reason,
                    assignment_type=body.assignment_type,
                )
                return _assign_view(asg, row_version=new_ver)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/admin/tickets/{ticket_id}/claim")
        async def claim_ticket(
            ticket_id: str,
            body: TicketClaimBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                asg, new_ver = await a_svc.claim_ticket(
                    principal,
                    ticket_id,
                    expected_row_version=body.expected_row_version,
                    queue_id=body.queue_id,
                    reason=body.reason,
                )
                return _assign_view(asg, row_version=new_ver)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/tickets/{ticket_id}/assignments")
        async def list_ticket_assignments(
            ticket_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                rows = await a_svc.list_assignment_history(principal, ticket_id)
                return [_assign_view(a) for a in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

    if partner_service is not None:
        p_svc = partner_service

        @router.get("/partners/{partner_id}/profile")
        async def get_partner_profile(
            partner_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                prof = await p_svc.get_partner_profile(principal, partner_id)
                return _profile_view(prof)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.put("/partners/{partner_id}/profile")
        async def upsert_partner_profile(
            partner_id: str,
            body: PartnerProfileUpsertBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                prof = await p_svc.upsert_partner_profile(
                    principal,
                    partner_id=partner_id,
                    partner_name=body.partner_name,
                    portal_mode=body.portal_mode,
                    supported_categories=tuple(body.supported_categories),
                    supported_resolution_types=tuple(body.supported_resolution_types),
                    default_queue_id=body.default_queue_id,
                    support_contacts=tuple(body.support_contacts),
                    escalation_contacts=tuple(body.escalation_contacts),
                    business_calendar_ref=body.business_calendar_ref,
                    sla_policy_ref=body.sla_policy_ref,
                    evidence_requirements=body.evidence_requirements,
                    active=body.active,
                )
                return _profile_view(prof)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/partners/{partner_id}/cases")
        async def list_partner_cases(
            partner_id: str,
            response: Response,
            status: Optional[PartnerCaseStatus] = None,
            limit: int = Query(50, ge=1, le=200),
            offset: int = Query(0, ge=0),
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                rows = await p_svc.list_partner_cases(
                    principal, partner_id, status=status, limit=limit, offset=offset
                )
                return [_partner_case_view(c) for c in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/partners/{partner_id}/cases", status_code=201)
        async def create_partner_case(
            partner_id: str,
            body: PartnerCaseCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(body.ticket_id, "ticket_id")
                c = await p_svc.create_partner_case(
                    principal,
                    ticket_id=body.ticket_id,
                    partner_id=partner_id,
                    scope_key=body.scope_key,
                    issue_category_id=body.issue_category_id,
                    summary=body.summary,
                    order_id=body.order_id,
                    fulfilment_unit_id=body.fulfilment_unit_id,
                    assigned_queue_id=body.assigned_queue_id,
                    linked_incident_id=body.linked_incident_id,
                    is_blocking=body.is_blocking,
                    sla_policy_ref=body.sla_policy_ref,
                )
                return _partner_case_view(c)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/partners/{partner_id}/cases/{case_id}")
        async def get_partner_case(
            partner_id: str,
            case_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                c = await p_svc.get_partner_case(principal, partner_id, case_id)
                return _partner_case_view(c)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/partners/{partner_id}/cases/{case_id}/acknowledge")
        async def acknowledge_partner_case(
            partner_id: str,
            case_id: str,
            body: PartnerCaseAcknowledgeBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                c = await p_svc.acknowledge_case(
                    principal,
                    partner_id,
                    case_id,
                    expected_row_version=body.expected_row_version,
                    note=body.note,
                )
                return _partner_case_view(c)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/partners/{partner_id}/cases/{case_id}/propose-resolution")
        async def propose_partner_resolution(
            partner_id: str,
            case_id: str,
            body: PartnerCaseProposeResolutionBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                c = await p_svc.propose_resolution(
                    principal,
                    partner_id,
                    case_id,
                    expected_row_version=body.expected_row_version,
                    proposed_action=body.proposed_action,
                    amount=body.amount,
                    currency=body.currency,
                    reason=body.reason,
                )
                return _partner_case_view(c)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post("/partners/{partner_id}/cases/{case_id}/transition")
        async def transition_partner_case(
            partner_id: str,
            case_id: str,
            body: PartnerCaseTransitionBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                c = await p_svc.transition_case(
                    principal,
                    partner_id,
                    case_id,
                    to_status=body.to_status,
                    expected_row_version=body.expected_row_version,
                    note=body.note,
                )
                return _partner_case_view(c)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/partners/{partner_id}/cases/{case_id}/history")
        async def get_partner_case_history(
            partner_id: str,
            case_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                rows = await p_svc.list_case_history(principal, partner_id, case_id)
                return [
                    {
                        "id": h.id,
                        "partner_case_id": h.partner_case_id,
                        "ticket_id": h.ticket_id,
                        "partner_id": h.partner_id,
                        "from_status": h.from_status.value if h.from_status else None,
                        "to_status": h.to_status.value,
                        "actor_id": h.actor_id,
                        "actor_role": h.actor_role,
                        "note": h.note,
                        "changed_at": h.changed_at,
                    }
                    for h in rows
                ]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get(
            "/partners/{partner_id}/cases/{case_id}/messages",
            response_model=List[MessageView],
        )
        async def list_partner_case_messages(
            partner_id: str,
            case_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                case = await p_svc.get_partner_case(principal, partner_id, case_id)
                msgs = await ticket_service.list_messages(
                    principal,
                    case.ticket_id,
                    partner_case=to_partner_case_contract(case),
                )
                return [
                    {
                        "id": m.id,
                        "ticket_id": m.ticket_id,
                        "sender_id": m.sender_id,
                        "sender_type": m.sender_type.value,
                        "visibility": m.visibility.value,
                        "body": m.body,
                        "channel": m.channel,
                        "created_at": m.created_at,
                    }
                    for m in msgs
                ]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.post(
            "/partners/{partner_id}/cases/{case_id}/messages",
            status_code=201,
            response_model=MessageView,
        )
        async def post_partner_case_message(
            partner_id: str,
            case_id: str,
            body: MessagePostBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(partner_id, "partner_id")
                validate_safe_id(case_id, "case_id")
                case = await p_svc.get_partner_case(principal, partner_id, case_id)
                vis = body.visibility
                if vis == MessageVisibility.CUSTOMER_PUBLIC:
                    # Partner replies via case endpoint default to PARTNER_SHARED unless agent
                    vis = MessageVisibility.PARTNER_SHARED
                msg, _created = await ticket_service.post_message(
                    principal,
                    case.ticket_id,
                    body.body,
                    visibility=vis,
                    client_message_id=body.client_message_id,
                    partner_case=to_partner_case_contract(case),
                    channel=body.channel,
                )
                return {
                    "id": msg.id,
                    "ticket_id": msg.ticket_id,
                    "sender_id": msg.sender_id,
                    "sender_type": msg.sender_type.value,
                    "visibility": msg.visibility.value,
                    "body": msg.body,
                    "channel": msg.channel,
                    "created_at": msg.created_at,
                }
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/tickets/{ticket_id}/partner-cases")
        async def list_ticket_partner_cases(
            ticket_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                rows = await p_svc.list_ticket_partner_cases(principal, ticket_id)
                return [_partner_case_view(c) for c in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

    if relationship_service is not None:
        rel_svc = relationship_service

        @router.post("/admin/tickets/{ticket_id}/relationships", status_code=201)
        async def create_ticket_relationship(
            ticket_id: str,
            body: RelationshipCreateBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                validate_safe_id(body.related_ticket_id, "related_ticket_id")
                rel = await rel_svc.create_relationship(
                    principal,
                    ticket_id,
                    related_ticket_id=body.related_ticket_id,
                    relation_type=body.relation_type,
                    notes=body.notes,
                    incident_ref=body.incident_ref,
                )
                return _rel_view(rel)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/tickets/{ticket_id}/relationships")
        async def list_ticket_relationships(
            ticket_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                rows = await rel_svc.list_relationships(principal, ticket_id)
                return [_rel_view(r) for r in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.delete("/admin/tickets/{ticket_id}/relationships/{relationship_id}")
        async def delete_ticket_relationship(
            ticket_id: str,
            relationship_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                validate_safe_id(relationship_id, "relationship_id")
                await rel_svc.delete_relationship(
                    principal, relationship_id, ticket_id=ticket_id
                )
                return {"deleted": True, "id": relationship_id}
            except SupportError as exc:
                raise _to_http(exc) from None

    if participant_service is not None:
        part_svc = participant_service

        @router.post("/admin/tickets/{ticket_id}/participants", status_code=201)
        async def add_ticket_participant(
            ticket_id: str,
            body: ParticipantAddBody,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                part = await part_svc.add_participant(
                    principal,
                    ticket_id,
                    actor_id=body.actor_id,
                    participant_role=body.participant_role,
                    partner_id=body.partner_id,
                    can_view_internal_notes=body.can_view_internal_notes,
                    can_reply=body.can_reply,
                )
                return _part_view(part)
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.get("/admin/tickets/{ticket_id}/participants")
        async def list_ticket_participants(
            ticket_id: str,
            response: Response,
            include_revoked: bool = False,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> List[Dict[str, Any]]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                rows = await part_svc.list_participants(
                    principal, ticket_id, include_revoked=include_revoked
                )
                return [_part_view(p) for p in rows]
            except SupportError as exc:
                raise _to_http(exc) from None

        @router.delete("/admin/tickets/{ticket_id}/participants/{participant_id}")
        async def revoke_ticket_participant(
            ticket_id: str,
            participant_id: str,
            response: Response,
            principal: SupportPrincipal = Depends(principal_dependency),
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            try:
                validate_safe_id(ticket_id, "ticket_id")
                validate_safe_id(participant_id, "participant_id")
                part = await part_svc.revoke_participant(principal, ticket_id, participant_id)
                return _part_view(part)
            except SupportError as exc:
                raise _to_http(exc) from None
