"""Phase 1B RoutingEngine enforcing RTE-01..RTE-08 (zero eval, deterministic)."""
from typing import Any, Dict, List, Optional
import uuid

from customer_support.domain.enums import (
    AssignmentStrategy,
    QueueScope,
    RoutingRuleStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, Ticket, canonical_json_hash
from customer_support.domain.phase1b_models import (
    ClassificationResult,
    RoutingDecision,
    RoutingRule,
    evaluate_declarative_condition,
    validate_declarative_condition,
)
from customer_support.domain.queues.service import QueueService
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository


class RoutingEngine:
    """Deterministic, declarative ticket routing and simulation engine."""

    def __init__(
        self,
        repository: Phase1BRepository,
        queue_service: Optional[QueueService] = None,
    ) -> None:
        self.repository = repository
        self.queue_service = queue_service

    async def create_rule(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        version: int,
        name: str,
        priority: int,
        conditions: Dict[str, Any],
        target_queue_id: str,
        assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL,
        is_safety_override: bool = False,
        partner_id: Optional[str] = None,
        notes: Optional[str] = None,
        publish: bool = False,
        rule_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> RoutingRule:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        validate_declarative_condition(conditions)

        target_queue = await self.repository.get_queue(target_queue_id)
        if target_queue is None or not target_queue.active:
            raise EntityNotFoundError(f"Active target queue not found: {target_queue_id}")
        if verified.partner_ids:
            if not partner_id or partner_id not in verified.partner_ids or target_queue.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner-scoped admin cannot manage rules outside own partner")
        if target_queue.scope == QueueScope.PARTNER and partner_id and partner_id != target_queue.partner_id:
            raise ValidationError("Routing rule partner_id mismatches partner queue")

        await self._check_rule_conflicts(
            code=code,
            priority=priority,
            is_safety_override=is_safety_override,
            partner_id=partner_id,
            conditions=conditions,
            target_queue_id=target_queue_id,
        )

        rid = rule_id or f"rr_{uuid.uuid4().hex[:12]}"
        now = utc_now_iso()
        status = RoutingRuleStatus.PUBLISHED if publish else RoutingRuleStatus.DRAFT
        rule = RoutingRule(
            id=rid,
            code=code,
            version=version,
            name=name,
            priority=priority,
            conditions=conditions,
            target_queue_id=target_queue_id,
            assignment_strategy=assignment_strategy,
            is_safety_override=is_safety_override,
            status=status,
            active=publish,
            partner_id=partner_id,
            notes=notes,
            created_by=verified.actor_id,
            created_at=now,
            published_at=now if publish else None,
        )
        audit = build_audit_entry(
            principal=verified,
            action="ROUTING_RULE_CREATED",
            entity_type="ROUTING_RULE",
            entity_id=rid,
            partner_id=partner_id,
            correlation_id=corr,
            diff={"code": code, "version": version, "priority": priority, "publish": publish},
        )
        return await self.repository.create_routing_rule(rule, audit_entry=audit)

    async def publish_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> RoutingRule:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        rule = await self.repository.get_routing_rule(rule_id)
        if rule is None:
            raise EntityNotFoundError(f"Routing rule not found: {rule_id}")
        if verified.partner_ids and rule.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for routing rule")
        target_queue = await self.repository.get_queue(rule.target_queue_id)
        if target_queue is None or not target_queue.active:
            raise PolicyViolationError("Cannot publish rule targeting missing or inactive queue")
        await self._check_rule_conflicts(
            code=rule.code,
            priority=rule.priority,
            is_safety_override=rule.is_safety_override,
            partner_id=rule.partner_id,
            conditions=rule.conditions,
            target_queue_id=rule.target_queue_id,
            exclude_rule_id=rule.id,
        )
        now = utc_now_iso()
        audit = build_audit_entry(
            principal=verified,
            action="ROUTING_RULE_PUBLISHED",
            entity_type="ROUTING_RULE",
            entity_id=rule.id,
            partner_id=rule.partner_id,
            correlation_id=corr,
            diff={"code": rule.code, "version": rule.version},
        )
        return await self.repository.update_routing_rule_status(
            rule_id,
            status=RoutingRuleStatus.PUBLISHED,
            active=True,
            published_at=now,
            audit_entry=audit,
        )

    async def retire_rule(
        self,
        principal: Optional[SupportPrincipal],
        rule_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> RoutingRule:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        rule = await self.repository.get_routing_rule(rule_id)
        if rule is None:
            raise EntityNotFoundError(f"Routing rule not found: {rule_id}")
        if verified.partner_ids and rule.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for routing rule")
        audit = build_audit_entry(
            principal=verified,
            action="ROUTING_RULE_RETIRED",
            entity_type="ROUTING_RULE",
            entity_id=rule.id,
            partner_id=rule.partner_id,
            correlation_id=corr,
            diff={"code": rule.code, "version": rule.version},
        )
        return await self.repository.update_routing_rule_status(
            rule_id,
            status=RoutingRuleStatus.RETIRED,
            active=False,
            published_at=None,
            audit_entry=audit,
        )

    async def list_rules(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ) -> List[RoutingRule]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        rows = await self.repository.list_routing_rules(active_only=active_only)
        if verified.partner_ids:
            return [r for r in rows if r.partner_id in verified.partner_ids]
        return rows

    async def simulate(
        self,
        principal: Optional[SupportPrincipal],
        *,
        context: Dict[str, Any],
        fallback_queue_id: str,
    ) -> RoutingDecision:
        """RTE-08: Pure simulation with zero persistence, assignment, notification, or financial side effects."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if verified.partner_ids:
            ctx_partner = context.get("partner_id")
            if not ctx_partner or ctx_partner not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner-scoped simulation requires matching partner_id")
            fb = await self.repository.get_queue(fallback_queue_id)
            if fb is None or fb.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner-scoped simulation fallback queue must match partner scope")
        return await self._evaluate(context=context, fallback_queue_id=fallback_queue_id)

    async def route_ticket(
        self,
        ticket: Ticket,
        *,
        fallback_queue_id: str,
        extra_context: Optional[Dict[str, Any]] = None,
        record: bool = True,
    ) -> RoutingDecision:
        """RTE-01..RTE-07: Deterministically evaluate routing rules and record provenance."""
        linked_types = sorted({link.entity_type.value for link in ticket.entity_links})
        linked_partners = sorted({link.partner_id for link in ticket.entity_links if link.partner_id})
        category_code = None
        is_safety = False
        cat = await self.repository.get_category(ticket.category_id)
        if cat is not None:
            category_code = cat.code
            is_safety = cat.is_safety_critical

        ctx: Dict[str, Any] = {
            "category_id": ticket.category_id,
            "category_code": category_code,
            "subcategory_id": ticket.subcategory_id,
            "domain_category": ticket.domain_category.value,
            "priority": ticket.priority.value,
            "severity": ticket.severity.value,
            "source_channel": ticket.source_channel.value,
            "partner_id": linked_partners[0] if len(linked_partners) == 1 else None,
            "linked_entity_types": linked_types,
            "entity_type": linked_types[0] if len(linked_types) == 1 else None,
            "intake_verified": ticket.intake_verified,
            "is_safety_incident": is_safety or ticket.domain_category.value == "FOOD_SAFETY",
            "is_compliance_incident": is_safety or ticket.domain_category.value == "FOOD_SAFETY",
        }
        if isinstance(ticket.metadata, dict):
            for key in ("product_category", "fulfilment_unit_id", "customer_tier", "country_code"):
                if key in ticket.metadata:
                    ctx[key] = ticket.metadata[key]
        if extra_context:
            ctx.update(extra_context)

        decision = await self._evaluate(context=ctx, fallback_queue_id=fallback_queue_id)
        if record:
            await self.repository.record_classification(
                ClassificationResult(
                    id=f"cls_{uuid.uuid4().hex[:12]}",
                    ticket_id=ticket.id,
                    rule_id=decision.rule_id,
                    rule_code=decision.rule_code,
                    rule_version=decision.rule_version,
                    selected_queue_id=decision.target_queue_id,
                    used_fallback=decision.used_fallback,
                    safety_override_applied=decision.safety_override_applied,
                    reason=decision.reason,
                    simulated=False,
                    created_at=utc_now_iso(),
                )
            )
        return decision

    async def _evaluate(
        self,
        *,
        context: Dict[str, Any],
        fallback_queue_id: str,
    ) -> RoutingDecision:
        fallback = await self.repository.get_queue(fallback_queue_id)
        if fallback is None or not fallback.active:
            raise EntityNotFoundError(f"Active fallback queue not found: {fallback_queue_id}")

        rules = await self.repository.list_routing_rules(active_only=True)
        rules.sort(key=lambda r: (0 if r.is_safety_override else 1, r.priority, r.id))

        evaluated = 0
        resolved_partner = context.get("partner_id")

        for rule in rules:
            if not rule.active or rule.status != RoutingRuleStatus.PUBLISHED:
                continue
            evaluated += 1
            if not evaluate_declarative_condition(rule.conditions, context):
                continue

            queue = await self.repository.get_queue(rule.target_queue_id)
            if queue is None or not queue.active:
                continue

            # RTE-04: Never route missing or mismatched partner context into a partner-scoped queue.
            if queue.scope == QueueScope.PARTNER:
                if not resolved_partner or queue.partner_id != resolved_partner:
                    continue

            candidate_agent = None
            if self.queue_service is not None:
                candidate_agent = await self.queue_service.select_auto_assignee(
                    queue,
                    ticket_partner_id=resolved_partner if isinstance(resolved_partner, str) else None,
                )

            return RoutingDecision(
                matched=True,
                rule_id=rule.id,
                rule_code=rule.code,
                rule_version=rule.version,
                target_queue_id=queue.id,
                assignment_strategy=rule.assignment_strategy,
                used_fallback=False,
                safety_override_applied=rule.is_safety_override,
                reason=f"Matched rule {rule.code} v{rule.version} (priority={rule.priority})",
                evaluated_rule_count=evaluated,
                candidate_agent_id=candidate_agent,
            )

        return RoutingDecision(
            matched=False,
            rule_id=None,
            rule_code=None,
            rule_version=None,
            target_queue_id=fallback.id,
            assignment_strategy=fallback.assignment_strategy,
            used_fallback=True,
            safety_override_applied=False,
            reason=f"RTE-05: No routing rule matched; defaulted to fallback queue {fallback.code}",
            evaluated_rule_count=evaluated,
            candidate_agent_id=None,
        )

    async def _check_rule_conflicts(
        self,
        *,
        code: str,
        priority: int,
        is_safety_override: bool,
        partner_id: Optional[str],
        conditions: Dict[str, Any],
        target_queue_id: str,
        exclude_rule_id: Optional[str] = None,
    ) -> None:
        existing_rules = await self.repository.list_routing_rules(active_only=False)
        new_hash = canonical_json_hash(conditions)
        for existing in existing_rules:
            if existing.id == exclude_rule_id or existing.code == code:
                continue
            if existing.status == RoutingRuleStatus.RETIRED:
                continue
            if existing.is_safety_override != is_safety_override:
                continue
            if existing.priority != priority:
                continue
            if (
                partner_id is not None
                and existing.partner_id is not None
                and partner_id != existing.partner_id
            ):
                continue
            if existing.target_queue_id != target_queue_id or canonical_json_hash(existing.conditions) == new_hash:
                raise PolicyViolationError(
                    f"RTE-03: Routing rule conflict with '{existing.code}' v{existing.version} at priority {priority}"
                )
