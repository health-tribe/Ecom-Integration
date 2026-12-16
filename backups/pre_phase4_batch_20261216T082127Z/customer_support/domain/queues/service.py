"""Phase 1B QueueService enforcing QUE-01..QUE-06 and fail-closed agent verification."""
from typing import Optional, Tuple
import uuid

from customer_support.domain.enums import (
    AgentAvailabilityState,
    AssignmentStrategy,
    Priority,
    QueueMemberRole,
    QueueScope,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase1b_models import (
    AgentAvailability,
    QueueMember,
    SupportQueue,
)
from customer_support.integrations.contracts import (
    ActorAuthorizationProvider,
    FailClosedActorAuthorizationProvider,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository


_ELIGIBLE_AUTO_STATES = frozenset({
    AgentAvailabilityState.AVAILABLE,
    AgentAvailabilityState.ONLINE,
})


class QueueService:
    """Manages support queues, membership, skills, capacity, and agent availability."""

    def __init__(
        self,
        repository: Phase1BRepository,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
    ) -> None:
        self.repository = repository
        self.actor_provider = actor_provider or FailClosedActorAuthorizationProvider()

    async def create_queue(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        scope: QueueScope,
        assignment_strategy: AssignmentStrategy = AssignmentStrategy.MANUAL,
        partner_id: Optional[str] = None,
        team_name: Optional[str] = None,
        description: Optional[str] = None,
        default_priority: Priority = Priority.P2,
        max_capacity_per_agent: int = 15,
        escalation_policy_id: Optional[str] = None,
        fallback_queue_id: Optional[str] = None,
        queue_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> SupportQueue:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        if verified.partner_ids:
            if not partner_id or partner_id not in verified.partner_ids or scope != QueueScope.PARTNER:
                raise AuthorizationDeniedError("Partner-scoped admin can manage only own PARTNER queues")
        corr = correlation_id or uuid.uuid4().hex
        if await self.repository.get_queue_by_code(code) is not None:
            raise ValidationError(f"Duplicate queue code: {code}")
        if fallback_queue_id is not None:
            fb = await self.repository.get_queue(fallback_queue_id)
            if fb is None:
                raise EntityNotFoundError(f"Fallback queue not found: {fallback_queue_id}")
        qid = queue_id or f"que_{uuid.uuid4().hex[:12]}"
        now = utc_now_iso()
        queue = SupportQueue(
            id=qid,
            code=code,
            name=name,
            scope=scope,
            assignment_strategy=assignment_strategy,
            partner_id=partner_id,
            team_name=team_name,
            description=description,
            default_priority=default_priority,
            max_capacity_per_agent=max_capacity_per_agent,
            escalation_policy_id=escalation_policy_id,
            fallback_queue_id=fallback_queue_id,
            active=True,
            created_at=now,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="QUEUE_CREATED",
            entity_type="SUPPORT_QUEUE",
            entity_id=qid,
            partner_id=partner_id,
            correlation_id=corr,
            diff={"code": code, "scope": scope.value},
        )
        return await self.repository.create_queue(queue, audit_entry=audit)

    async def deactivate_queue(
        self,
        principal: Optional[SupportPrincipal],
        queue_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> SupportQueue:
        """Prevent queue deactivation from silently orphaning active tickets."""
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        queue = await self.repository.get_queue(queue_id)
        if queue is None:
            raise EntityNotFoundError(f"Queue not found: {queue_id}")
        if verified.partner_ids and queue.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for queue")
        active_tickets = await self.repository.count_active_tickets_in_queue(queue_id)
        if active_tickets > 0:
            if queue.fallback_queue_id is None:
                raise PolicyViolationError(
                    "Cannot deactivate queue with active tickets unless an active fallback_queue_id is configured"
                )
            fb = await self.repository.get_queue(queue.fallback_queue_id)
            if fb is None or not fb.active:
                raise PolicyViolationError("Configured fallback queue is missing or inactive")
        now = utc_now_iso()
        updated = SupportQueue(
            id=queue.id,
            code=queue.code,
            name=queue.name,
            scope=queue.scope,
            assignment_strategy=queue.assignment_strategy,
            partner_id=queue.partner_id,
            team_name=queue.team_name,
            description=queue.description,
            default_priority=queue.default_priority,
            max_capacity_per_agent=queue.max_capacity_per_agent,
            escalation_policy_id=queue.escalation_policy_id,
            fallback_queue_id=queue.fallback_queue_id,
            active=False,
            created_at=queue.created_at,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="QUEUE_DEACTIVATED",
            entity_type="SUPPORT_QUEUE",
            entity_id=queue.id,
            partner_id=queue.partner_id,
            correlation_id=corr,
            diff={"active_tickets_count": active_tickets},
        )
        return await self.repository.update_queue(updated, audit_entry=audit)

    async def list_queues(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ):
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        rows = await self.repository.list_queues(active_only=active_only)
        if verified.partner_ids:
            return [q for q in rows if q.partner_id in verified.partner_ids]
        return rows

    async def get_queue(
        self, principal: Optional[SupportPrincipal], queue_id: str
    ) -> SupportQueue:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        q = await self.repository.get_queue(queue_id)
        if q is None:
            raise EntityNotFoundError(f"Queue not found: {queue_id}")
        if verified.partner_ids and q.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for queue")
        return q

    async def upsert_member(
        self,
        principal: Optional[SupportPrincipal],
        queue_id: str,
        *,
        agent_id: str,
        role_in_queue: QueueMemberRole = QueueMemberRole.AGENT,
        skills: Tuple[str, ...] = (),
        partner_scope_id: Optional[str] = None,
        max_concurrent: int = 10,
        is_supervisor: bool = False,
        active: bool = True,
        correlation_id: Optional[str] = None,
    ) -> QueueMember:
        """QUE-01, QUE-02, QUE-06: Validate partner isolation & canonical agent identity."""
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        queue = await self.repository.get_queue(queue_id)
        if queue is None:
            raise EntityNotFoundError(f"Queue not found: {queue_id}")
        if verified.partner_ids and queue.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for queue membership")
        if queue.scope == QueueScope.PARTNER and partner_scope_id and partner_scope_id != queue.partner_id:
            raise AuthorizationDeniedError("QUE-02: Agent partner scope mismatches partner queue")

        effective_partner = partner_scope_id or queue.partner_id
        # QUE-06: Fail closed when canonical agent verification is unavailable or denies agent
        if not await self.actor_provider.validate_assignee(agent_id, queue_id, effective_partner):
            raise AuthorizationDeniedError(
                "QUE-06: Canonical actor authorization provider failed or rejected agent membership"
            )

        now = utc_now_iso()
        member = QueueMember(
            id=f"qm_{uuid.uuid4().hex[:12]}",
            queue_id=queue_id,
            agent_id=agent_id,
            role_in_queue=role_in_queue,
            skills=skills,
            partner_scope_id=effective_partner,
            max_concurrent=max_concurrent,
            is_supervisor=is_supervisor,
            active=active,
            joined_at=now,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="QUEUE_MEMBER_UPSERTED",
            entity_type="QUEUE_MEMBER",
            entity_id=f"{queue_id}:{agent_id}",
            partner_id=effective_partner,
            correlation_id=corr,
            diff={"role_in_queue": role_in_queue.value, "active": active, "max_concurrent": max_concurrent},
        )
        return await self.repository.upsert_queue_member(member, audit_entry=audit)

    async def remove_member(
        self,
        principal: Optional[SupportPrincipal],
        queue_id: str,
        agent_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> QueueMember:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        existing = await self.repository.get_queue_member(queue_id, agent_id)
        if existing is None:
            raise EntityNotFoundError("Queue membership not found")
        if verified.partner_ids:
            queue = await self.repository.get_queue(queue_id)
            if queue is None or queue.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied for queue membership")
        now = utc_now_iso()
        deactivated = QueueMember(
            id=existing.id,
            queue_id=existing.queue_id,
            agent_id=existing.agent_id,
            role_in_queue=existing.role_in_queue,
            skills=existing.skills,
            partner_scope_id=existing.partner_scope_id,
            max_concurrent=existing.max_concurrent,
            is_supervisor=existing.is_supervisor,
            active=False,
            joined_at=existing.joined_at,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="QUEUE_MEMBER_REMOVED",
            entity_type="QUEUE_MEMBER",
            entity_id=f"{queue_id}:{agent_id}",
            partner_id=existing.partner_scope_id,
            correlation_id=corr,
            diff={"active": False},
        )
        return await self.repository.upsert_queue_member(deactivated, audit_entry=audit)

    async def list_members(
        self,
        principal: Optional[SupportPrincipal],
        queue_id: str,
        *,
        active_only: bool = True,
    ):
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        queue = await self.repository.get_queue(queue_id)
        if queue is None:
            raise EntityNotFoundError(f"Queue not found: {queue_id}")
        if verified.partner_ids and queue.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for queue members")
        return await self.repository.list_queue_members(queue_id, active_only=active_only)

    async def set_agent_availability(
        self,
        principal: Optional[SupportPrincipal],
        agent_id: str,
        *,
        state: AgentAvailabilityState,
        capacity: Optional[int] = None,
        partner_scope_id: Optional[str] = None,
        shift_end_at: Optional[str] = None,
        expected_row_version: Optional[int] = None,
        correlation_id: Optional[str] = None,
    ) -> AgentAvailability:
        """QUE-05: Changing availability never removes existing ticket ownership."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if verified.actor_id != agent_id and verified.role not in SUPERVISOR_AND_ADMIN_ROLES:
            raise AuthorizationDeniedError("Cannot modify another agent's availability")
        corr = correlation_id or uuid.uuid4().hex
        existing = await self.repository.get_agent_availability(agent_id)
        eff_capacity = capacity if capacity is not None else (existing.capacity if existing else 10)
        eff_partner = (
            partner_scope_id
            if partner_scope_id is not None
            else (existing.partner_scope_id if existing else None)
        )
        if verified.partner_ids and eff_partner not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner-scoped principal denied availability mutation outside own partner")
        now = utc_now_iso()
        availability = AgentAvailability(
            agent_id=agent_id,
            state=state,
            capacity=eff_capacity,
            active_tickets_count=existing.active_tickets_count if existing else 0,
            partner_scope_id=eff_partner,
            shift_end_at=shift_end_at,
            updated_at=now,
            row_version=existing.row_version if existing else 1,
        )
        audit = build_audit_entry(
            principal=verified,
            action="AGENT_AVAILABILITY_UPDATED",
            entity_type="AGENT_AVAILABILITY",
            entity_id=agent_id,
            partner_id=eff_partner,
            correlation_id=corr,
            diff={"state": state.value, "capacity": eff_capacity},
        )
        return await self.repository.upsert_agent_availability(
            availability,
            expected_row_version=expected_row_version,
            audit_entry=audit,
        )

    async def list_agent_availability(
        self,
        principal: Optional[SupportPrincipal],
        *,
        state: Optional[AgentAvailabilityState] = None,
    ):
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        rows = await self.repository.list_agent_availability(state=state)
        if verified.partner_ids:
            return [r for r in rows if r.partner_scope_id in verified.partner_ids]
        return rows

    async def select_auto_assignee(
        self,
        queue: SupportQueue,
        *,
        ticket_partner_id: Optional[str] = None,
    ) -> Optional[str]:
        """Select least-loaded / available eligible agent respecting QUE-01..QUE-06."""
        members = await self.repository.list_queue_members(queue.id, active_only=True)
        candidates: list = []
        for member in members:
            if queue.scope == QueueScope.PARTNER and member.partner_scope_id != queue.partner_id:
                continue
            if ticket_partner_id and member.partner_scope_id and member.partner_scope_id != ticket_partner_id:
                continue
            avail = await self.repository.get_agent_availability(member.agent_id)
            if avail is None or avail.state not in _ELIGIBLE_AUTO_STATES:
                continue
            effective_cap = min(member.max_concurrent, avail.capacity, queue.max_capacity_per_agent)
            if avail.active_tickets_count >= effective_cap:
                continue
            eff_partner = queue.partner_id if queue.scope == QueueScope.PARTNER else None
            if not await self.actor_provider.validate_assignee(member.agent_id, queue.id, eff_partner):
                continue
            candidates.append((avail.active_tickets_count, member.agent_id))
        if not candidates:
            return None
        candidates.sort(key=lambda item: (item[0], item[1]))
        return str(candidates[0][1])
