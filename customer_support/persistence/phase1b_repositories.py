"""Repository Protocols for Customer Support Phase 1B persistence (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple

from customer_support.domain.enums import (
    AgentAvailabilityState,
    PartnerCaseStatus,
    RelationshipType,
    RoutingRuleStatus,
)
from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase1b_models import (
    AgentAvailability,
    ClassificationResult,
    PartnerCase,
    PartnerCaseHistoryEntry,
    PartnerProfile,
    QueueMember,
    RoutingRule,
    SupportQueue,
    TicketAssignment,
    TicketCategory,
    TicketParticipant,
    TicketRelationship,
)


class Phase1BRepository(Protocol):
    # --- Categories ---
    async def create_category(
        self, category: TicketCategory, *, audit_entry: AuditLogEntry
    ) -> TicketCategory:
        ...

    async def update_category(
        self, category: TicketCategory, *, audit_entry: AuditLogEntry
    ) -> TicketCategory:
        ...

    async def get_category(self, category_id: str) -> Optional[TicketCategory]:
        ...

    async def get_category_by_code(self, code: str) -> Optional[TicketCategory]:
        ...

    async def list_categories(
        self,
        *,
        active_only: bool = False,
        customer_visible_only: bool = False,
    ) -> List[TicketCategory]:
        ...

    async def count_tickets_for_category(self, category_id: str) -> int:
        ...

    # --- Queues & Membership & Agent Availability ---
    async def create_queue(
        self, queue: SupportQueue, *, audit_entry: AuditLogEntry
    ) -> SupportQueue:
        ...

    async def update_queue(
        self, queue: SupportQueue, *, audit_entry: AuditLogEntry
    ) -> SupportQueue:
        ...

    async def get_queue(self, queue_id: str) -> Optional[SupportQueue]:
        ...

    async def get_queue_by_code(self, code: str) -> Optional[SupportQueue]:
        ...

    async def list_queues(self, *, active_only: bool = False) -> List[SupportQueue]:
        ...

    async def count_active_tickets_in_queue(self, queue_id: str) -> int:
        ...

    async def upsert_queue_member(
        self, member: QueueMember, *, audit_entry: AuditLogEntry
    ) -> QueueMember:
        ...

    async def get_queue_member(
        self, queue_id: str, agent_id: str
    ) -> Optional[QueueMember]:
        ...

    async def list_queue_members(
        self, queue_id: str, *, active_only: bool = True
    ) -> List[QueueMember]:
        ...

    async def list_agent_queues(self, agent_id: str) -> List[QueueMember]:
        ...

    async def upsert_agent_availability(
        self,
        availability: AgentAvailability,
        *,
        expected_row_version: Optional[int] = None,
        audit_entry: AuditLogEntry,
    ) -> AgentAvailability:
        ...

    async def get_agent_availability(
        self, agent_id: str
    ) -> Optional[AgentAvailability]:
        ...

    async def list_agent_availability(
        self, *, state: Optional[AgentAvailabilityState] = None
    ) -> List[AgentAvailability]:
        ...

    # --- Routing Rules & Provenance ---
    async def create_routing_rule(
        self, rule: RoutingRule, *, audit_entry: AuditLogEntry
    ) -> RoutingRule:
        ...

    async def update_routing_rule_status(
        self,
        rule_id: str,
        *,
        status: RoutingRuleStatus,
        active: bool,
        published_at: Optional[str],
        audit_entry: AuditLogEntry,
    ) -> RoutingRule:
        ...

    async def get_routing_rule(self, rule_id: str) -> Optional[RoutingRule]:
        ...

    async def list_routing_rules(
        self, *, active_only: bool = False
    ) -> List[RoutingRule]:
        ...

    async def record_classification(
        self, result: ClassificationResult
    ) -> ClassificationResult:
        ...

    async def list_classifications(
        self, ticket_id: str
    ) -> List[ClassificationResult]:
        ...

    # --- Assignments & Concurrency ---
    async def assign_ticket(
        self,
        *,
        ticket_id: str,
        expected_row_version: int,
        queue_id: Optional[str],
        agent_id: Optional[str],
        assignment: TicketAssignment,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        simulate_post_update_error: bool = False,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[TicketAssignment, int]:
        ...

    async def get_active_assignment(
        self, ticket_id: str
    ) -> Optional[TicketAssignment]:
        ...

    async def list_assignment_history(
        self, ticket_id: str
    ) -> List[TicketAssignment]:
        ...

    # --- Partner Profiles & Partner Cases ---
    async def upsert_partner_profile(
        self, profile: PartnerProfile, *, audit_entry: AuditLogEntry
    ) -> PartnerProfile:
        ...

    async def get_partner_profile(
        self, partner_id: str
    ) -> Optional[PartnerProfile]:
        ...

    async def list_partner_profiles(
        self, *, active_only: bool = False
    ) -> List[PartnerProfile]:
        ...

    async def create_partner_case(
        self,
        case: PartnerCase,
        history: PartnerCaseHistoryEntry,
        *,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> PartnerCase:
        ...

    async def get_partner_case(self, case_id: str) -> Optional[PartnerCase]:
        ...

    async def list_partner_cases_for_ticket(
        self, ticket_id: str
    ) -> List[PartnerCase]:
        ...

    async def list_partner_cases_for_partner(
        self,
        partner_id: str,
        *,
        status: Optional[PartnerCaseStatus] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[PartnerCase]:
        ...

    async def update_partner_case(
        self,
        case: PartnerCase,
        *,
        expected_row_version: int,
        history: PartnerCaseHistoryEntry,
        audit_entry: AuditLogEntry,
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> PartnerCase:
        ...

    async def list_partner_case_history(
        self, partner_case_id: str
    ) -> List[PartnerCaseHistoryEntry]:
        ...

    # --- Relationships & Participants ---
    async def create_relationship(
        self,
        relationship: TicketRelationship,
        *,
        audit_entry: AuditLogEntry,
        check_cycle_types: Tuple[RelationshipType, ...] = (),
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> TicketRelationship:
        ...

    async def list_relationships(
        self, ticket_id: str
    ) -> List[TicketRelationship]:
        ...

    async def delete_relationship(
        self,
        relationship_id: str,
        *,
        audit_entry: AuditLogEntry,
    ) -> None:
        ...

    async def list_all_relationships_of_types(
        self, relation_types: Tuple[RelationshipType, ...]
    ) -> List[TicketRelationship]:
        ...

    async def add_participant(
        self,
        participant: TicketParticipant,
        *,
        audit_entry: AuditLogEntry,
    ) -> TicketParticipant:
        ...

    async def revoke_participant(
        self,
        participant_id: str,
        *,
        revoked_by: str,
        revoked_at: str,
        audit_entry: AuditLogEntry,
    ) -> TicketParticipant:
        ...

    async def list_participants(
        self, ticket_id: str, *, include_revoked: bool = False
    ) -> List[TicketParticipant]:
        ...

    async def get_participant(
        self, participant_id: str
    ) -> Optional[TicketParticipant]:
        ...
