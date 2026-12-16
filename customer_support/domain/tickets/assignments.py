"""Phase 1B Assignment, Relationship, and Participant domain services."""
from collections import deque
from typing import Any, Dict, List, Optional, Set, Tuple
import uuid

from customer_support.domain.enums import (
    AgentAvailabilityState,
    EntityType,
    ParticipantRole,
    QueueScope,
    RelationshipType,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    EntityNotFoundError,
    OwnershipMismatchError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, Ticket, validate_safe_id
from customer_support.domain.phase1b_models import (
    TicketAssignment,
    TicketParticipant,
    TicketRelationship,
)
from customer_support.integrations.contracts import (
    ActorAuthorizationProvider,
    CustomerIdentityProvider,
    FailClosedActorAuthorizationProvider,
    FailClosedIdentityProvider,
    FailClosedTechnicalIncidentBridge,
    TechnicalIncidentBridge,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository
from customer_support.persistence.repositories import TicketRepository


_HIERARCHICAL_TYPES = (
    RelationshipType.PARENT,
    RelationshipType.CHILD,
    RelationshipType.DUPLICATE,
)


def _assert_ticket_partner_scope(verified: SupportPrincipal, ticket: Ticket) -> None:
    if verified.partner_ids:
        linked_partners = {l.partner_id for l in ticket.entity_links if l.partner_id}
        if not linked_partners.intersection(verified.partner_ids):
            raise AuthorizationDeniedError("Partner scope denied for ticket")


class AssignmentService:
    """Enforces ASN-01..ASN-08 and QUE-01..QUE-06 on ticket assignments and self-claims."""

    def __init__(
        self,
        ticket_repository: TicketRepository,
        phase1b_repository: Phase1BRepository,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
    ) -> None:
        self.ticket_repo = ticket_repository
        self.repo = phase1b_repository
        self.actor_provider = actor_provider or FailClosedActorAuthorizationProvider()

    async def assign_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        expected_row_version: int,
        queue_id: Optional[str],
        agent_id: Optional[str] = None,
        reason: str,
        assignment_type: str = "MANUAL",
        is_automatic: bool = False,
        simulate_post_update_error: bool = False,
        correlation_id: Optional[str] = None,
        allow_internal: bool = False,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[TicketAssignment, int]:
        """Assign or reassign ticket to queue and/or eligible agent with OCC."""
        allowed = (
            INTERNAL_AGENT_ROLES | frozenset({SupportRole.INTERNAL_SERVICE})
            if allow_internal
            else INTERNAL_AGENT_ROLES
        )
        verified = require_roles(principal, allowed, allow_system=allow_internal)
        if verified.role in PARTNER_ROLES:
            raise AuthorizationDeniedError("Partners cannot assign master customer tickets")
        if queue_id is None and agent_id is None:
            raise ValidationError("Must specify queue_id or agent_id")

        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        if ticket.status == TicketStatus.CLOSED:
            raise PolicyViolationError("Cannot assign a closed ticket")

        # Supervisor required to reassign away from a different currently-assigned individual agent
        if (
            ticket.assigned_agent_id is not None
            and agent_id != ticket.assigned_agent_id
            and ticket.assigned_agent_id != verified.actor_id
            and verified.role not in SUPERVISOR_AND_ADMIN_ROLES
        ):
            raise AuthorizationDeniedError(
                "Supervisor or admin role required to reassign another agent's ticket"
            )

        target_queue_id = queue_id or ticket.assigned_queue_id
        ticket_partner_id = self._single_ticket_partner(ticket)

        if target_queue_id is not None:
            queue = await self.repo.get_queue(target_queue_id)
            if queue is None or not queue.active:
                raise EntityNotFoundError(f"Active queue not found: {target_queue_id}")
            if queue.scope == QueueScope.PARTNER and ticket_partner_id and queue.partner_id != ticket_partner_id:
                raise AuthorizationDeniedError("Partner queue mismatches ticket partner")
            if verified.partner_ids and queue.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner-scoped principal denied cross-partner queue")
            effective_partner = queue.partner_id or ticket_partner_id
        else:
            effective_partner = ticket_partner_id

        if agent_id is not None:
            if target_queue_id is None:
                raise ValidationError("Assigning an individual agent requires a target queue_id")
            q_obj = await self.repo.get_queue(target_queue_id)
            auth_partner = (
                q_obj.partner_id
                if (q_obj is not None and q_obj.scope == QueueScope.PARTNER)
                else None
            )
            await self._validate_agent_eligibility(
                agent_id=agent_id,
                queue_id=target_queue_id,
                partner_id=effective_partner,
                auth_partner_id=auth_partner,
                is_automatic=is_automatic,
                is_already_assigned=(ticket.assigned_agent_id == agent_id),
            )

        return await self._persist_assignment(
            verified=verified,
            ticket=ticket,
            expected_row_version=expected_row_version,
            queue_id=target_queue_id,
            agent_id=agent_id,
            assignment_type=assignment_type,
            reason=reason,
            partner_id=effective_partner,
            simulate_post_update_error=simulate_post_update_error,
            correlation_id=correlation_id,
            lease_guard=lease_guard,
        )

    async def claim_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        expected_row_version: int,
        queue_id: Optional[str] = None,
        reason: str = "Agent self-claim",
        correlation_id: Optional[str] = None,
    ) -> Tuple[TicketAssignment, int]:
        """ASN-02/03/06: Agent claims unassigned (or queue-pooled) ticket atomically."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        if ticket.status == TicketStatus.CLOSED:
            raise PolicyViolationError("Cannot claim a closed ticket")
        if ticket.assigned_agent_id is not None and ticket.assigned_agent_id != verified.actor_id:
            raise PolicyViolationError(
                f"Ticket is already assigned to {ticket.assigned_agent_id}"
            )

        target_queue_id = queue_id or ticket.assigned_queue_id
        if target_queue_id is None:
            raise ValidationError("Claim requires ticket to belong to a queue or specify queue_id")
        queue = await self.repo.get_queue(target_queue_id)
        if queue is None or not queue.active:
            raise EntityNotFoundError(f"Active queue not found: {target_queue_id}")
        if verified.partner_ids and queue.partner_id is not None and queue.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for queue on claim")

        ticket_partner_id = self._single_ticket_partner(ticket)
        if queue.scope == QueueScope.PARTNER and ticket_partner_id and queue.partner_id != ticket_partner_id:
            raise AuthorizationDeniedError("Partner scope mismatch on claim")
        effective_partner = queue.partner_id or ticket_partner_id

        auth_partner = queue.partner_id if queue.scope == QueueScope.PARTNER else None
        await self._validate_agent_eligibility(
            agent_id=verified.actor_id,
            queue_id=target_queue_id,
            partner_id=effective_partner,
            auth_partner_id=auth_partner,
            is_automatic=False,
            is_already_assigned=(ticket.assigned_agent_id == verified.actor_id),
        )

        return await self._persist_assignment(
            verified=verified,
            ticket=ticket,
            expected_row_version=expected_row_version,
            queue_id=target_queue_id,
            agent_id=verified.actor_id,
            assignment_type="SELF_CLAIM",
            reason=reason,
            partner_id=effective_partner,
            simulate_post_update_error=False,
            correlation_id=correlation_id,
        )

    async def get_active_assignment(
        self, principal: Optional[SupportPrincipal], ticket_id: str
    ) -> Optional[TicketAssignment]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        return await self.repo.get_active_assignment(ticket_id)

    async def list_assignment_history(
        self, principal: Optional[SupportPrincipal], ticket_id: str
    ) -> List[TicketAssignment]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        return await self.repo.list_assignment_history(ticket_id)

    async def _validate_agent_eligibility(
        self,
        *,
        agent_id: str,
        queue_id: str,
        partner_id: Optional[str],
        auth_partner_id: Optional[str],
        is_automatic: bool,
        is_already_assigned: bool,
    ) -> None:
        member = await self.repo.get_queue_member(queue_id, agent_id)
        if member is None or not member.active:
            raise AuthorizationDeniedError(
                f"QUE-01/ASN-04: Agent '{agent_id}' is not an active member of queue '{queue_id}'"
            )
        if partner_id and member.partner_scope_id and member.partner_scope_id != partner_id:
            raise AuthorizationDeniedError(
                "QUE-02: Agent partner scope excludes this partner ticket"
            )
        if not await self.actor_provider.validate_assignee(agent_id, queue_id, auth_partner_id):
            raise AuthorizationDeniedError(
                "QUE-06: Canonical assignee authorization failed (fail-closed)"
            )
        avail = await self.repo.get_agent_availability(agent_id)
        if avail is not None:
            if avail.partner_scope_id and partner_id and avail.partner_scope_id != partner_id:
                raise AuthorizationDeniedError("Agent availability partner scope mismatch")
            if avail.state in (
                AgentAvailabilityState.OFFLINE,
                AgentAvailabilityState.UNAVAILABLE,
                AgentAvailabilityState.AWAY,
            ):
                if is_automatic or avail.state == AgentAvailabilityState.UNAVAILABLE:
                    raise PolicyViolationError(
                        f"QUE-03: Agent '{agent_id}' is '{avail.state.value}' and ineligible for assignment"
                    )
            if is_automatic and avail.state == AgentAvailabilityState.BUSY:
                raise PolicyViolationError(
                    f"QUE-03: Agent '{agent_id}' is BUSY and ineligible for automatic assignment"
                )
            effective_cap = min(member.max_concurrent, avail.capacity)
            if not is_already_assigned and avail.active_tickets_count >= effective_cap:
                raise PolicyViolationError(
                    f"QUE-04: Agent '{agent_id}' has reached active ticket capacity ({effective_cap})"
                )

    async def _persist_assignment(
        self,
        *,
        verified: SupportPrincipal,
        ticket: Ticket,
        expected_row_version: int,
        queue_id: Optional[str],
        agent_id: Optional[str],
        assignment_type: str,
        reason: str,
        partner_id: Optional[str],
        simulate_post_update_error: bool,
        correlation_id: Optional[str],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[TicketAssignment, int]:
        now = utc_now_iso()
        corr = correlation_id or uuid.uuid4().hex
        aid = f"asg_{uuid.uuid4().hex[:12]}"
        assignment = TicketAssignment(
            id=aid,
            ticket_id=ticket.id,
            queue_id=queue_id,
            agent_id=agent_id,
            assigned_by=verified.actor_id,
            assignment_type=assignment_type,
            reason=reason,
            assigned_at=now,
            ended_at=None,
        )
        audit = build_audit_entry(
            principal=verified,
            action="TICKET_ASSIGNED",
            entity_type="TICKET_ASSIGNMENT",
            entity_id=aid,
            ticket_id=ticket.id,
            partner_id=partner_id,
            correlation_id=corr,
            diff={
                "from_queue_id": ticket.assigned_queue_id,
                "to_queue_id": queue_id,
                "from_agent_id": ticket.assigned_agent_id,
                "to_agent_id": agent_id,
                "assignment_type": assignment_type,
                "reason": reason,
            },
        )
        outbox = {
            "event_type": "support.ticket.assigned",
            "ticket_id": ticket.id,
            "queue_id": queue_id,
            "agent_id": agent_id,
            "assigned_by": verified.actor_id,
            "assignment_type": assignment_type,
            "correlation_id": corr,
        }
        return await self.repo.assign_ticket(
            ticket_id=ticket.id,
            expected_row_version=expected_row_version,
            queue_id=queue_id,
            agent_id=agent_id,
            assignment=assignment,
            audit_entry=audit,
            outbox_payload=outbox,
            simulate_post_update_error=simulate_post_update_error,
            lease_guard=lease_guard,
        )

    @staticmethod
    def _single_ticket_partner(ticket: Ticket) -> Optional[str]:
        partners = {l.partner_id for l in ticket.entity_links if l.partner_id}
        return next(iter(partners)) if len(partners) == 1 else None


_PARENT_CHILD_TYPES = (
    RelationshipType.PARENT,
    RelationshipType.CHILD,
)
_DUPLICATE_TYPES = (RelationshipType.DUPLICATE,)


class RelationshipService:
    """Manages ticket relationships (PARENT/CHILD/DUPLICATE/RELATED/RECURRENCE/MASS_INCIDENT_ROOT)."""

    def __init__(
        self,
        ticket_repository: TicketRepository,
        phase1b_repository: Phase1BRepository,
        incident_bridge: Optional[TechnicalIncidentBridge] = None,
    ) -> None:
        self.ticket_repo = ticket_repository
        self.repo = phase1b_repository
        self.incident_bridge = incident_bridge or FailClosedTechnicalIncidentBridge()

    async def create_relationship(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        related_ticket_id: str,
        relation_type: RelationshipType,
        notes: Optional[str] = None,
        incident_ref: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> TicketRelationship:
        """Internal-only linking; prevents self-links, cross-customer leaks, and cycles."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if ticket_id == related_ticket_id:
            raise ValidationError("Self-referencing ticket relationship rejected")

        t1 = await self.ticket_repo.get_ticket(ticket_id)
        t2 = await self.ticket_repo.get_ticket(related_ticket_id)
        if t1 is None or t2 is None:
            raise EntityNotFoundError("One or both tickets not found for relationship")
        _assert_ticket_partner_scope(verified, t1)
        _assert_ticket_partner_scope(verified, t2)

        if t1.customer_id != t2.customer_id:
            if relation_type != RelationshipType.MASS_INCIDENT_ROOT:
                raise OwnershipMismatchError(
                    "Cross-customer ticket relationships are forbidden except MASS_INCIDENT_ROOT"
                )
            if not incident_ref:
                raise ValidationError(
                    "Cross-customer MASS_INCIDENT_ROOT relationship requires incident_ref"
                )

        if relation_type == RelationshipType.MASS_INCIDENT_ROOT or incident_ref is not None:
            if not incident_ref:
                raise ValidationError("MASS_INCIDENT_ROOT relationship requires incident_ref")
            validate_safe_id(incident_ref, "incident_ref")
            partners = {
                l.partner_id
                for t in (t1, t2)
                for l in t.entity_links
                if l.partner_id
            }
            inc_partner = next(iter(partners)) if len(partners) == 1 else "PLATFORM"
            inc = await self.incident_bridge.get_incident(inc_partner, incident_ref)
            if inc is None:
                raise EntityNotFoundError(
                    f"Canonical incident verification failed: '{incident_ref}' not found"
                )

        cycle_types: Tuple[RelationshipType, ...] = ()
        if relation_type in _PARENT_CHILD_TYPES:
            cycle_types = _PARENT_CHILD_TYPES
        elif relation_type in _DUPLICATE_TYPES:
            cycle_types = _DUPLICATE_TYPES

        corr = correlation_id or uuid.uuid4().hex
        rid = f"rel_{uuid.uuid4().hex[:12]}"
        rel = TicketRelationship(
            id=rid,
            ticket_id=ticket_id,
            related_ticket_id=related_ticket_id,
            relation_type=relation_type,
            created_by=verified.actor_id,
            notes=notes,
            incident_ref=incident_ref,
            created_at=utc_now_iso(),
        )
        audit = build_audit_entry(
            principal=verified,
            action="TICKET_RELATIONSHIP_CREATED",
            entity_type="TICKET_RELATIONSHIP",
            entity_id=rid,
            ticket_id=ticket_id,
            correlation_id=corr,
            diff={
                "related_ticket_id": related_ticket_id,
                "relation_type": relation_type.value,
                "incident_ref": incident_ref,
            },
        )
        return await self.repo.create_relationship(
            rel, audit_entry=audit, check_cycle_types=cycle_types
        )

    async def list_relationships(
        self, principal: Optional[SupportPrincipal], ticket_id: str
    ) -> List[TicketRelationship]:
        """Strictly internal to prevent cross-customer relationship disclosure."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        rows = await self.repo.list_relationships(ticket_id)
        if verified.partner_ids:
            filtered: List[TicketRelationship] = []
            for r in rows:
                other_id = r.related_ticket_id if r.ticket_id == ticket_id else r.ticket_id
                other = await self.ticket_repo.get_ticket(other_id)
                if other is not None:
                    linked = {l.partner_id for l in other.entity_links if l.partner_id}
                    if linked.intersection(verified.partner_ids):
                        filtered.append(r)
            return filtered
        return rows

    async def delete_relationship(
        self,
        principal: Optional[SupportPrincipal],
        relationship_id: str,
        *,
        ticket_id: str,
        correlation_id: Optional[str] = None,
    ) -> None:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        corr = correlation_id or uuid.uuid4().hex
        audit = build_audit_entry(
            principal=verified,
            action="TICKET_RELATIONSHIP_DELETED",
            entity_type="TICKET_RELATIONSHIP",
            entity_id=relationship_id,
            ticket_id=ticket_id,
            correlation_id=corr,
            diff={"relationship_id": relationship_id},
        )
        await self.repo.delete_relationship(relationship_id, audit_entry=audit)

    async def _assert_no_cycle(
        self,
        source_id: str,
        target_id: str,
        relation_types: Tuple[RelationshipType, ...],
    ) -> None:
        """Reject adding directed edge source_id -> target_id if target_id reaches source_id."""
        edges = await self.repo.list_all_relationships_of_types(relation_types)
        adj: Dict[str, Set[str]] = {}
        for edge in edges:
            # Normalize parent/child edge orientation: PARENT goes ticket->related; CHILD goes related->ticket
            if edge.relation_type == RelationshipType.CHILD:
                u, v = edge.related_ticket_id, edge.ticket_id
            else:
                u, v = edge.ticket_id, edge.related_ticket_id
            adj.setdefault(u, set()).add(v)

        # Adding edge u_new -> v_new must not find u_new reachable from v_new
        queue: deque = deque([target_id])
        visited: Set[str] = set()
        while queue:
            cur = queue.popleft()
            if cur == source_id:
                raise ValidationError("Circular ticket relationship hierarchy rejected")
            if cur in visited:
                continue
            visited.add(cur)
            for nxt in adj.get(cur, ()):
                queue.append(nxt)


class ParticipantService:
    """Manages ticket participants without overriding RBAC/customer/partner/financial/clinical isolation."""

    def __init__(
        self,
        ticket_repository: TicketRepository,
        phase1b_repository: Phase1BRepository,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
    ) -> None:
        self.ticket_repo = ticket_repository
        self.repo = phase1b_repository
        self.actor_provider = actor_provider or FailClosedActorAuthorizationProvider()
        self.identity_provider = identity_provider or FailClosedIdentityProvider()

    async def add_participant(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        actor_id: str,
        participant_role: ParticipantRole,
        partner_id: Optional[str] = None,
        can_view_internal_notes: bool = False,
        can_reply: bool = True,
        correlation_id: Optional[str] = None,
    ) -> TicketParticipant:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)

        if participant_role in (ParticipantRole.SUPERVISOR, ParticipantRole.COMPLIANCE_OFFICER):
            if verified.role not in SUPERVISOR_AND_ADMIN_ROLES and verified.role != SupportRole.COMPLIANCE_OFFICER:
                raise AuthorizationDeniedError(
                    "Supervisor, admin, or compliance role required to add this participant role"
                )

        linked_partners = {l.partner_id for l in ticket.entity_links if l.partner_id}
        cases = await self.repo.list_partner_cases_for_ticket(ticket_id)
        case_partners = {c.partner_id for c in cases}
        ticket_partners = frozenset(linked_partners | case_partners)

        if participant_role == ParticipantRole.PARTNER_REPRESENTATIVE:
            if not partner_id:
                raise ValidationError("Partner participant requires partner_id")
            if verified.partner_ids and partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied for participant partner_id")
            if partner_id not in ticket_partners:
                raise AuthorizationDeniedError(
                    "Cannot add partner participant unrelated to ticket entities or partner subcases"
                )
            can_view_internal_notes = False
        elif partner_id is not None and partner_id not in ticket_partners:
            raise AuthorizationDeniedError("Participant partner_id unrelated to ticket partners")

        if participant_role == ParticipantRole.CUSTOMER:
            if actor_id != ticket.customer_id:
                raise AuthorizationDeniedError(
                    "Cannot add another customer as participant to customer's ticket"
                )
            if not await self.identity_provider.verify_entity_ownership(
                actor_id, EntityType.ACCOUNT, actor_id
            ):
                raise AuthorizationDeniedError("Canonical customer identity verification failed (fail-closed)")
            can_view_internal_notes = False
        else:
            if not await self.actor_provider.validate_actor_role(
                actor_id,
                participant_role.value,
                partner_id=partner_id,
                ticket_partner_ids=ticket_partners,
            ):
                raise AuthorizationDeniedError(
                    f"Canonical identity, role, or partner scope rejected for actor '{actor_id}' as {participant_role.value}"
                )

        corr = correlation_id or uuid.uuid4().hex
        pid = f"ptp_{uuid.uuid4().hex[:12]}"
        participant = TicketParticipant(
            id=pid,
            ticket_id=ticket_id,
            actor_id=actor_id,
            participant_role=participant_role,
            partner_id=partner_id,
            can_view_internal_notes=can_view_internal_notes,
            can_reply=can_reply,
            added_by=verified.actor_id,
            added_at=utc_now_iso(),
        )
        audit = build_audit_entry(
            principal=verified,
            action="TICKET_PARTICIPANT_ADDED",
            entity_type="TICKET_PARTICIPANT",
            entity_id=pid,
            ticket_id=ticket_id,
            partner_id=partner_id,
            correlation_id=corr,
            diff={
                "actor_id": actor_id,
                "participant_role": participant_role.value,
                "can_view_internal_notes": can_view_internal_notes,
                "can_reply": can_reply,
            },
        )
        return await self.repo.add_participant(participant, audit_entry=audit)

    async def revoke_participant(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        participant_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> TicketParticipant:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        existing = await self.repo.get_participant(participant_id)
        if existing is None or existing.ticket_id != ticket_id:
            raise EntityNotFoundError("Ticket participant not found")
        if existing.revoked_at is not None:
            raise PolicyViolationError("Participant already revoked")
        if existing.participant_role in (ParticipantRole.SUPERVISOR, ParticipantRole.COMPLIANCE_OFFICER):
            if verified.role not in SUPERVISOR_AND_ADMIN_ROLES:
                raise AuthorizationDeniedError("Supervisor or admin required to remove supervisor/compliance participant")
        now = utc_now_iso()
        corr = correlation_id or uuid.uuid4().hex
        audit = build_audit_entry(
            principal=verified,
            action="TICKET_PARTICIPANT_REVOKED",
            entity_type="TICKET_PARTICIPANT",
            entity_id=participant_id,
            ticket_id=ticket_id,
            partner_id=existing.partner_id,
            correlation_id=corr,
            diff={"actor_id": existing.actor_id, "participant_role": existing.participant_role.value},
        )
        return await self.repo.revoke_participant(
            participant_id,
            revoked_by=verified.actor_id,
            revoked_at=now,
            audit_entry=audit,
        )

    async def list_participants(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        include_revoked: bool = False,
    ) -> List[TicketParticipant]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
        _assert_ticket_partner_scope(verified, ticket)
        return await self.repo.list_participants(ticket_id, include_revoked=include_revoked)

    async def get_active_participant_for_actor(
        self, ticket_id: str, actor_id: str
    ) -> Optional[TicketParticipant]:
        rows = await self.repo.list_participants(ticket_id, include_revoked=False)
        for p in rows:
            if p.actor_id == actor_id and p.revoked_at is None:
                return p
        return None
