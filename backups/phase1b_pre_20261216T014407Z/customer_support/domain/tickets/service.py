"""Phase 1A core TicketService enforcing ownership, policy pinning, RBAC, and safety."""
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    ActionType,
    ApprovalState,
    EntityType,
    ExecutionState,
    FinancialState,
    MessageVisibility,
    PartnerRecoveryState,
    SenderType,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    FinancialSafetyError,
    OwnershipMismatchError,
    ValidationError,
)
from customer_support.domain.lifecycle import project_customer_status, validate_transition
from customer_support.domain.models import (
    ActionApprovalRecord,
    AuditLogEntry,
    PartnerCaseContract,
    ResolutionIntent,
    SupportPrincipal,
    Ticket,
    TicketCreateRequest,
    TicketMessage,
    TicketStatusHistoryEntry,
    canonical_json_hash,
    validate_money_string,
)
from customer_support.integrations.contracts import (
    CustomerIdentityProvider,
    FailClosedIdentityProvider,
    FailClosedPolicyVersionProvider,
    PolicyVersionProvider,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    AUDIT_READER_ROLES,
    INTERNAL_AGENT_ROLES,
    assert_ticket_mutation_allowed,
    filter_visible_messages,
    require_customer,
    require_customer_ticket_access,
    require_financial_approval_permission,
    require_human_principal,
    require_message_post_permission,
    require_roles,
)
from customer_support.persistence.repositories import TicketRepository


class TicketService:
    """Provider-independent Phase 1A ticket workflow service."""

    def __init__(
        self,
        repository: TicketRepository,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        policy_provider: Optional[PolicyVersionProvider] = None,
    ) -> None:
        self.repository = repository
        self.identity = identity_provider or FailClosedIdentityProvider()
        self.policies = policy_provider or FailClosedPolicyVersionProvider()

    async def create_ticket(
        self,
        principal: Optional[SupportPrincipal],
        request: TicketCreateRequest,
        *,
        correlation_id: Optional[str] = None,
    ) -> Tuple[Ticket, bool]:
        verified = require_human_principal(principal)
        corr = correlation_id or uuid.uuid4().hex

        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified)
            if request.customer_id != verified.actor_id:
                raise OwnershipMismatchError("Customer cannot create ticket for another account")
            if not request.intake_verified:
                raise ValidationError("Authenticated customer cannot submit unverified intake")
        elif verified.role == SupportRole.UNVERIFIED_INTAKE:
            if request.intake_verified:
                raise ValidationError("Unverified intake must mark intake_verified=False")
            if request.customer_id != verified.actor_id:
                raise OwnershipMismatchError("Intake identity mismatch")
            if any(link.entity_type != EntityType.GENERAL for link in request.entity_links):
                raise AuthorizationDeniedError(
                    "Unverified intake cannot link orders, payments, diagnostics, or account entities"
                )
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Not authorized to create support tickets")

        # Verify ownership of every linked entity against canonical CustomerIdentityProvider (INT-01).
        if request.intake_verified:
            for link in request.entity_links:
                owned = await self.identity.verify_entity_ownership(
                    request.customer_id, link.entity_type, link.entity_id
                )
                if not owned:
                    raise OwnershipMismatchError("Entity ownership verification failed")

        partner_hint: Optional[str] = None
        for link in request.entity_links:
            if link.partner_id is not None:
                partner_hint = link.partner_id
                break

        policy_ref = await self.policies.get_active_policy(request.category_id, partner_hint)
        if policy_ref is None:
            raise CanonicalContractUnavailableError(
                "Active policy version unavailable for category"
            )

        ticket_id = str(uuid.uuid4())
        ticket_number = "HT-" + uuid.uuid4().hex[:8].upper()
        payload_hash = request.payload_hash()
        now = utc_now_iso()

        audit_entry = build_audit_entry(
            principal=verified,
            action="TICKET_CREATED",
            entity_type="TICKET",
            entity_id=ticket_id,
            correlation_id=corr,
            diff={
                "ticket_number": ticket_number,
                "domain_category": request.domain_category.value,
                "policy_version_id": policy_ref.policy_version_id,
                "entity_count": len(request.entity_links),
                "orderless": not any(
                    link.entity_type == EntityType.ORDER for link in request.entity_links
                ),
            },
            ticket_id=ticket_id,
            partner_id=partner_hint,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET",
            "aggregate_id": ticket_id,
            "event_type": "TICKET_CREATED",
            "dedupe_key": "TICKET_CREATED:" + ticket_id,
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket_id,
                "ticket_number": ticket_number,
                "status": TicketStatus.NEW.value,
                "priority": request.priority.value,
                "policy_version_id": policy_ref.policy_version_id,
            },
        }
        return await self.repository.create_ticket(
            request,
            policy_ref,
            ticket_id=ticket_id,
            ticket_number=ticket_number,
            payload_hash=payload_hash,
            correlation_id=corr,
            actor_id=verified.actor_id,
            actor_type=verified.actor_type.value,
            actor_role=verified.role.value,
            audit_entry=audit_entry,
            outbox_payload=outbox_payload,
        )

    async def get_customer_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        expected_session_epoch: Optional[str] = None,
    ) -> Dict[str, Any]:
        ticket = await self.repository.get_ticket(ticket_id)
        owned = require_customer_ticket_access(
            principal, ticket, expected_session_epoch=expected_session_epoch
        )
        return {
            "id": owned.id,
            "ticket_number": owned.ticket_number,
            "domain_category": owned.domain_category.value,
            "subject": owned.subject,
            "status_label": project_customer_status(owned.status),
            "status": owned.status.value,
            "priority": owned.priority.value,
            "policy_version_id": owned.policy_version_id,
            "row_version": owned.row_version,
            "created_at": owned.created_at,
            "updated_at": owned.updated_at,
            "entity_links": [
                {
                    "entity_type": link.entity_type.value,
                    "entity_id": link.entity_id,
                    "line_id": link.line_id,
                }
                for link in owned.entity_links
            ],
        }

    async def list_customer_tickets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        limit: int = 50,
        offset: int = 0,
        expected_session_epoch: Optional[str] = None,
    ) -> List[Dict[str, Any]]:
        customer = require_customer(principal, expected_session_epoch=expected_session_epoch)
        rows = await self.repository.list_customer_tickets(
            customer.actor_id, limit=limit, offset=offset
        )
        return [
            {
                "id": t.id,
                "ticket_number": t.ticket_number,
                "domain_category": t.domain_category.value,
                "subject": t.subject,
                "status_label": project_customer_status(t.status),
                "status": t.status.value,
                "updated_at": t.updated_at,
            }
            for t in rows
        ]

    async def get_admin_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> Ticket:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if verified.partner_ids:
            linked_partners = {link.partner_id for link in ticket.entity_links if link.partner_id}
            if not linked_partners.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied")
        return ticket

    async def list_admin_tickets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[TicketStatus] = None,
        partner_id: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[Ticket]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if verified.partner_ids:
            if partner_id is not None:
                if partner_id not in verified.partner_ids:
                    raise AuthorizationDeniedError("Partner scope denied")
            elif len(verified.partner_ids) == 1:
                partner_id = next(iter(verified.partner_ids))
            else:
                rows = await self.repository.list_admin_tickets(
                    status=status, partner_id=None, limit=limit, offset=offset
                )
                return [
                    t
                    for t in rows
                    if {link.partner_id for link in t.entity_links if link.partner_id}.intersection(
                        verified.partner_ids
                    )
                ]
        return await self.repository.list_admin_tickets(
            status=status, partner_id=partner_id, limit=limit, offset=offset
        )

    def _assert_agent_partner_scope(
        self, verified: SupportPrincipal, ticket: Ticket
    ) -> None:
        if verified.partner_ids:
            linked_partners = {link.partner_id for link in ticket.entity_links if link.partner_id}
            if not linked_partners.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied")

    async def transition_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        to_status: TicketStatus,
        *,
        expected_row_version: int,
        reason: Optional[str] = None,
        resolution_code: Optional[str] = None,
        has_pending_mandatory_partner_cases: bool = False,
        has_unconfirmed_financial_actions: bool = False,
        has_unresolved_safety_hold: bool = False,
        allow_customer_dispute: bool = False,
        correlation_id: Optional[str] = None,
    ) -> Ticket:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        verified = assert_ticket_mutation_allowed(
            principal, ticket, allow_customer_dispute=allow_customer_dispute
        )
        if verified.role in INTERNAL_AGENT_ROLES:
            self._assert_agent_partner_scope(verified, ticket)
        if verified.role == SupportRole.CUSTOMER and to_status not in {
            TicketStatus.IN_PROGRESS,
            TicketStatus.CLOSED,
        }:
            raise AuthorizationDeniedError("Customer can only confirm closure or dispute reopen")

        policy_ref = await self.policies.get_policy_version(ticket.policy_version_id)
        reopen_allowed = True if policy_ref is None else bool(
            policy_ref.rules.get("reopen_allowed", True)
        )

        validate_transition(
            ticket.status,
            to_status,
            expected_row_version=expected_row_version,
            actual_row_version=ticket.row_version,
            has_pending_mandatory_partner_cases=has_pending_mandatory_partner_cases,
            has_unconfirmed_financial_actions=has_unconfirmed_financial_actions,
            has_unresolved_safety_hold=has_unresolved_safety_hold,
            reopen_permitted_by_policy=reopen_allowed,
        )

        corr = correlation_id or uuid.uuid4().hex
        now = utc_now_iso()
        audit_entry = build_audit_entry(
            principal=verified,
            action="TICKET_STATUS_CHANGED",
            entity_type="TICKET",
            entity_id=ticket.id,
            correlation_id=corr,
            diff={
                "from_status": ticket.status.value,
                "to_status": to_status.value,
                "reason": reason,
            },
            ticket_id=ticket.id,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET",
            "aggregate_id": ticket.id,
            "event_type": "TICKET_STATUS_CHANGED",
            "dedupe_key": f"TICKET_STATUS:{ticket.id}:{expected_row_version}->{to_status.value}",
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket.id,
                "from_status": ticket.status.value,
                "to_status": to_status.value,
            },
        }
        return await self.repository.transition_ticket(
            ticket.id,
            to_status,
            expected_row_version=expected_row_version,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            reason=reason,
            correlation_id=corr,
            audit_entry=audit_entry,
            outbox_payload=outbox_payload,
            resolution_code=resolution_code,
        )

    async def post_message(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        body: str,
        *,
        visibility: MessageVisibility,
        client_message_id: Optional[str] = None,
        partner_case: Optional[PartnerCaseContract] = None,
        channel: str = "APP",
        correlation_id: Optional[str] = None,
    ) -> Tuple[TicketMessage, bool]:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        verified = require_message_post_permission(
            principal, ticket, visibility, partner_case=partner_case
        )
        sender_type = (
            SenderType.CUSTOMER
            if verified.role == SupportRole.CUSTOMER
            else SenderType.PARTNER
            if partner_case is not None and verified.role.value.startswith("PARTNER_")
            else SenderType.AGENT
        )
        msg_id = str(uuid.uuid4())
        corr = correlation_id or uuid.uuid4().hex
        now = utc_now_iso()
        message = TicketMessage(
            id=msg_id,
            ticket_id=ticket.id,
            sender_id=verified.actor_id,
            sender_type=sender_type,
            visibility=visibility,
            body=body,
            created_at=now,
            partner_case_id=partner_case.id if partner_case is not None else None,
            channel=channel,
            client_message_id=client_message_id,
        )
        audit_entry = build_audit_entry(
            principal=verified,
            action="MESSAGE_POSTED",
            entity_type="TICKET_MESSAGE",
            entity_id=msg_id,
            correlation_id=corr,
            diff={"visibility": visibility.value, "sender_type": sender_type.value},
            ticket_id=ticket.id,
            partner_id=partner_case.partner_id if partner_case is not None else None,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET_MESSAGE",
            "aggregate_id": msg_id,
            "event_type": "MESSAGE_POSTED",
            "dedupe_key": "MSG:" + (client_message_id or msg_id),
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket.id,
                "message_id": msg_id,
                "visibility": visibility.value,
            },
        }
        return await self.repository.add_message(
            message, audit_entry=audit_entry, outbox_payload=outbox_payload
        )

    async def list_messages(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        partner_case: Optional[PartnerCaseContract] = None,
    ) -> List[TicketMessage]:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        messages = await self.repository.list_messages(ticket_id)
        return filter_visible_messages(principal, ticket, messages, partner_case=partner_case)

    async def propose_resolution_intent(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        action_type: ActionType,
        command_key: str,
        payload: Dict[str, Any],
        amount: Optional[str] = None,
        currency: Optional[str] = None,
        partner_case_id: Optional[str] = None,
    ) -> ResolutionIntent:
        """Create a Phase 1A resolution intent contract without executing financial state."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        self._assert_agent_partner_scope(verified, ticket)

        policy_ref = await self.policies.get_policy_version(ticket.policy_version_id)
        if policy_ref is None:
            raise CanonicalContractUnavailableError("Pinned policy version unavailable")

        if amount is not None and currency is not None:
            norm_amount, norm_currency = validate_money_string(amount, currency)
        else:
            norm_amount, norm_currency = None, None

        bound_payload = {
            "ticket_id": ticket.id,
            "policy_version_id": ticket.policy_version_id,
            "action_type": action_type.value,
            "amount": norm_amount,
            "currency": norm_currency,
            "partner_case_id": partner_case_id,
            "details": payload,
        }
        p_hash = canonical_json_hash(bound_payload)
        requires_approval = bool(policy_ref.rules.get("requires_approval", True))
        return ResolutionIntent(
            id=str(uuid.uuid4()),
            ticket_id=ticket.id,
            policy_version_id=ticket.policy_version_id,
            action_type=action_type,
            command_key=command_key,
            proposed_by=verified.actor_id,
            payload=bound_payload,
            payload_hash=p_hash,
            approval_state=(
                ApprovalState.PENDING if requires_approval else ApprovalState.NOT_REQUIRED
            ),
            execution_state=ExecutionState.PROPOSED,
            financial_state=FinancialState.NONE,
            partner_recovery_state=PartnerRecoveryState.NOT_APPLICABLE,
            amount=norm_amount,
            currency=norm_currency,
            partner_case_id=partner_case_id,
        )

    def record_approval_decision(
        self,
        principal: Optional[SupportPrincipal],
        intent: ResolutionIntent,
        *,
        decision: Any,
        payload_hash: str,
        remarks: Optional[str] = None,
    ) -> ActionApprovalRecord:
        verified = require_financial_approval_permission(
            principal, intent, payload_hash=payload_hash
        )
        if intent.execution_state in {ExecutionState.UNCERTAIN, ExecutionState.SUBMITTED}:
            raise FinancialSafetyError(
                "Cannot approve or retry action while execution is UNCERTAIN or SUBMITTED"
            )
        return ActionApprovalRecord(
            id=str(uuid.uuid4()),
            action_id=intent.id,
            reviewer_id=verified.actor_id,
            reviewer_role=verified.role,
            decision=decision,
            payload_hash=payload_hash,
            decided_at=utc_now_iso(),
            remarks=remarks,
        )

    async def list_audit_log(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[AuditLogEntry]:
        verified = require_roles(principal, AUDIT_READER_ROLES)
        if verified.partner_ids:
            if partner_id is not None:
                if partner_id not in verified.partner_ids:
                    raise AuthorizationDeniedError("Partner scope denied")
            elif len(verified.partner_ids) == 1:
                partner_id = next(iter(verified.partner_ids))
            else:
                raise AuthorizationDeniedError("Explicit partner_id filter required for scoped actor")
        return await self.repository.list_audit_entries(
            ticket_id=ticket_id, partner_id=partner_id, limit=limit
        )

    async def list_status_history(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[TicketStatusHistoryEntry]:
        verified = require_human_principal(principal)
        ticket = await self.repository.get_ticket(ticket_id)
        if verified.role == SupportRole.CUSTOMER:
            require_customer_ticket_access(verified, ticket)
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Not authorized to view status history")
        elif ticket is None:
            raise EntityNotFoundError("Ticket not found")
        else:
            self._assert_agent_partner_scope(verified, ticket)
        return await self.repository.list_status_history(ticket_id)
