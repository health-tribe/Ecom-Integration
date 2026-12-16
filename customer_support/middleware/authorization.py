"""Fail-closed RBAC, tenant isolation, visibility, and approval guards (SUPPORT_RBAC_MATRIX.md)."""
from typing import FrozenSet, List, Optional

from customer_support.domain.enums import (
    ActionType,
    AttachmentVisibility,
    MessageVisibility,
    PrincipalType,
    ScanStatus,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthenticationRequiredError,
    AuthorizationDeniedError,
    EntityNotFoundError,
    FinancialSafetyError,
    OwnershipMismatchError,
    SessionInvalidError,
)
from customer_support.domain.models import (
    PartnerCaseContract,
    ResolutionIntent,
    SupportPrincipal,
    Ticket,
    TicketMessage,
)


INTERNAL_AGENT_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.CUSTOMER_CARE,
    SupportRole.SUPPORT_SUPERVISOR,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.FINANCE_ADMIN,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

SUPERVISOR_AND_ADMIN_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.SUPPORT_SUPERVISOR,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.FINANCE_ADMIN,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

FINANCIAL_APPROVER_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.SUPPORT_SUPERVISOR,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.FINANCE_ADMIN,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

CLINICAL_EVIDENCE_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.CUSTOMER,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.SUPER_ADMIN,
})

PARTNER_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.PARTNER_ADMIN,
    SupportRole.PARTNER_AGENT,
})

AUDIT_READER_ROLES: FrozenSet[SupportRole] = frozenset({
    SupportRole.SUPPORT_SUPERVISOR,
    SupportRole.COMPLIANCE_OFFICER,
    SupportRole.TECHNICAL_ADMIN,
    SupportRole.SUPER_ADMIN,
})


def require_authenticated(principal: Optional[SupportPrincipal]) -> SupportPrincipal:
    """Fail closed when principal is absent or invalid."""
    if not isinstance(principal, SupportPrincipal) or not principal.actor_id:
        raise AuthenticationRequiredError("Authentication required")
    return principal


def require_human_principal(principal: Optional[SupportPrincipal]) -> SupportPrincipal:
    """Reject unauthenticated callers and SYSTEM/INTERNAL_SERVICE on human endpoints."""
    verified = require_authenticated(principal)
    if (
        verified.actor_id == "SYSTEM"
        or verified.actor_type == PrincipalType.INTERNAL_SERVICE
        or verified.role == SupportRole.INTERNAL_SERVICE
    ):
        raise AuthorizationDeniedError("Human actor required")
    return verified


def require_roles(
    principal: Optional[SupportPrincipal],
    allowed_roles: FrozenSet[SupportRole],
    *,
    allow_system: bool = False,
) -> SupportPrincipal:
    verified = require_authenticated(principal)
    if not allow_system and (
        verified.actor_id == "SYSTEM"
        or verified.actor_type == PrincipalType.INTERNAL_SERVICE
        or verified.role == SupportRole.INTERNAL_SERVICE
    ):
        raise AuthorizationDeniedError("Human actor required")
    if verified.role not in allowed_roles:
        raise AuthorizationDeniedError("Role not permitted for operation")
    return verified


def require_customer(
    principal: Optional[SupportPrincipal],
    *,
    expected_session_epoch: Optional[str] = None,
) -> SupportPrincipal:
    verified = require_human_principal(principal)
    if (
        verified.actor_type != PrincipalType.CUSTOMER
        or verified.role != SupportRole.CUSTOMER
    ):
        raise AuthorizationDeniedError("Customer identity required")
    if (
        expected_session_epoch is not None
        and verified.session_epoch != expected_session_epoch
    ):
        raise SessionInvalidError("Session epoch mismatch; re-authentication required")
    return verified


def require_customer_ticket_access(
    principal: Optional[SupportPrincipal],
    ticket: Optional[Ticket],
    *,
    expected_session_epoch: Optional[str] = None,
) -> Ticket:
    """Enforce INT-01: cross-customer isolation without revealing foreign ticket existence."""
    customer = require_customer(principal, expected_session_epoch=expected_session_epoch)
    if ticket is None or ticket.customer_id != customer.actor_id:
        raise EntityNotFoundError("Ticket not found")
    return ticket


def require_partner(
    principal: Optional[SupportPrincipal],
    partner_id: str,
) -> SupportPrincipal:
    """Enforce SEC-02: partner principal must explicitly own partner_id."""
    verified = require_human_principal(principal)
    if verified.role in PARTNER_ROLES:
        if partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")
        return verified
    if verified.role in INTERNAL_AGENT_ROLES:
        if verified.partner_ids and partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")
        return verified
    raise AuthorizationDeniedError("Partner access denied")


def require_partner_case_access(
    principal: Optional[SupportPrincipal],
    partner_id: str,
    case: Optional[PartnerCaseContract],
) -> PartnerCaseContract:
    require_partner(principal, partner_id)
    if case is None or case.partner_id != partner_id:
        raise EntityNotFoundError("Partner case not found")
    return case


def require_message_post_permission(
    principal: Optional[SupportPrincipal],
    ticket: Ticket,
    visibility: MessageVisibility,
    *,
    partner_case: Optional[PartnerCaseContract] = None,
) -> SupportPrincipal:
    verified = require_human_principal(principal)
    if verified.role == SupportRole.CUSTOMER:
        if ticket.customer_id != verified.actor_id:
            raise EntityNotFoundError("Ticket not found")
        if visibility != MessageVisibility.CUSTOMER_PUBLIC:
            raise AuthorizationDeniedError("Customers may post CUSTOMER_PUBLIC messages only")
        return verified
    if verified.role in PARTNER_ROLES:
        if partner_case is None or partner_case.ticket_id != ticket.id:
            raise AuthorizationDeniedError("Partner case scope required")
        if partner_case.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")
        if visibility != MessageVisibility.PARTNER_SHARED:
            raise AuthorizationDeniedError("Partners may post PARTNER_SHARED messages only")
        return verified
    if verified.role in INTERNAL_AGENT_ROLES:
        return verified
    raise AuthorizationDeniedError("Not permitted to post messages")


def filter_visible_messages(
    principal: Optional[SupportPrincipal],
    ticket: Ticket,
    messages: List[TicketMessage],
    *,
    partner_case: Optional[PartnerCaseContract] = None,
    allow_internal_via_participant: bool = False,
    participant_can_view_internal: bool = True,
) -> List[TicketMessage]:
    """Enforce SEC-01 and SEC-02 message audience filtering."""
    verified = require_human_principal(principal)
    if verified.role == SupportRole.CUSTOMER:
        if ticket.customer_id != verified.actor_id:
            raise EntityNotFoundError("Ticket not found")
        return [m for m in messages if m.visibility == MessageVisibility.CUSTOMER_PUBLIC]
    if verified.role in PARTNER_ROLES:
        linked_partners = {link.partner_id for link in ticket.entity_links if link.partner_id}
        if partner_case is not None:
            if partner_case.ticket_id != ticket.id or partner_case.partner_id not in verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope denied")
        elif not linked_partners.intersection(verified.partner_ids):
            raise AuthorizationDeniedError("Partner scope denied")
        return [
            m
            for m in messages
            if m.visibility == MessageVisibility.CUSTOMER_PUBLIC
            or (
                m.visibility == MessageVisibility.PARTNER_SHARED
                and (
                    m.partner_case_id is None
                    or (partner_case is not None and m.partner_case_id == partner_case.id)
                )
            )
        ]
    if verified.role in INTERNAL_AGENT_ROLES:
        if verified.partner_ids and not allow_internal_via_participant:
            linked_partners = {link.partner_id for link in ticket.entity_links if link.partner_id}
            if not linked_partners.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied")
        if not participant_can_view_internal:
            return [m for m in messages if m.visibility != MessageVisibility.INTERNAL_ONLY]
        return list(messages)
    raise AuthorizationDeniedError("Not permitted to read messages")


def require_attachment_access(
    principal: Optional[SupportPrincipal],
    ticket: Ticket,
    visibility: AttachmentVisibility,
    scan_status: ScanStatus,
    *,
    partner_id: Optional[str] = None,
    allow_internal_via_participant: bool = False,
) -> SupportPrincipal:
    """Enforce SEC-03 quarantine and SEC-04 clinical restriction."""
    verified = require_human_principal(principal)
    if scan_status != ScanStatus.CLEAN:
        raise AuthorizationDeniedError("Attachment is quarantined or unavailable")
    if verified.role == SupportRole.CUSTOMER:
        if ticket.customer_id != verified.actor_id:
            raise EntityNotFoundError("Ticket not found")
        if visibility not in {
            AttachmentVisibility.CUSTOMER_PUBLIC,
            AttachmentVisibility.CLINICAL_RESTRICTED,
        }:
            raise AuthorizationDeniedError("Attachment visibility denied")
        return verified
    if verified.role in PARTNER_ROLES:
        if not partner_id or partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")
        if visibility != AttachmentVisibility.PARTNER_SHARED:
            raise AuthorizationDeniedError("Attachment visibility denied for partner")
        return verified
    if visibility == AttachmentVisibility.CLINICAL_RESTRICTED:
        if verified.role not in CLINICAL_EVIDENCE_ROLES:
            raise AuthorizationDeniedError("Clinical evidence access restricted")
        return verified
    if verified.role in INTERNAL_AGENT_ROLES:
        if verified.partner_ids and not allow_internal_via_participant:
            linked_partners = {l.partner_id for l in ticket.entity_links if l.partner_id}
            effective_partners = {partner_id} if partner_id else linked_partners
            if not effective_partners.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied for attachment")
        return verified
    raise AuthorizationDeniedError("Attachment access denied")


def require_financial_approval_permission(
    principal: Optional[SupportPrincipal],
    intent: ResolutionIntent,
    *,
    payload_hash: str,
) -> SupportPrincipal:
    """Enforce ACT-02 maker-checker, role restriction, and payload_hash binding."""
    verified = require_roles(principal, FINANCIAL_APPROVER_ROLES)
    if verified.actor_id == intent.proposed_by:
        raise FinancialSafetyError("Maker-checker violation: proposer cannot approve own action")
    if payload_hash != intent.payload_hash:
        raise FinancialSafetyError("Approval payload_hash mismatch; approval invalidated")
    if intent.action_type in {
        ActionType.CUSTOMER_REFUND,
        ActionType.PROVIDER_REFUND_MIRROR,
        ActionType.SETTLEMENT_ADJUSTMENT,
    }:
        if verified.role not in {
            SupportRole.FINANCE_ADMIN,
            SupportRole.SUPER_ADMIN,
            SupportRole.SUPPORT_SUPERVISOR,
        }:
            raise AuthorizationDeniedError("Finance or supervisor approval role required")
    return verified


def assert_ticket_mutation_allowed(
    principal: Optional[SupportPrincipal],
    ticket: Ticket,
    *,
    allow_customer_dispute: bool = False,
) -> SupportPrincipal:
    verified = require_human_principal(principal)
    if verified.role == SupportRole.CUSTOMER:
        if not allow_customer_dispute or ticket.customer_id != verified.actor_id:
            raise AuthorizationDeniedError("Customer cannot perform this ticket mutation")
        return verified
    if verified.role in INTERNAL_AGENT_ROLES:
        return verified
    raise OwnershipMismatchError("Actor not authorized to mutate ticket")
