"""Phase 1A lifecycle state machine, ticket workflows, idempotency, and financial safety tests."""
import asyncio
import pytest

from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    DomainCategory,
    EntityType,
    ExecutionState,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    FinancialSafetyError,
    IdempotencyConflictError,
    InvalidTransitionError,
    OwnershipMismatchError,
    PolicyViolationError,
)
from customer_support.domain.lifecycle import project_customer_status, validate_transition
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _setup_service():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-default",
        policy_version_id="pv-1",
        version=1,
        rules={"requires_approval": True, "reopen_allowed": True},
        category_id="cat-gen",
    )
    policies.register_policy(
        policy_id="pol-noreopen",
        policy_version_id="pv-2",
        version=1,
        rules={"requires_approval": True, "reopen_allowed": False},
        category_id="cat-closed-only",
    )
    svc = TicketService(repo, identity_provider=ident, policy_provider=policies)
    return svc, repo, ident, policies


def test_lifecycle_transitions_and_guards():
    validate_transition(TicketStatus.NEW, TicketStatus.TRIAGED)
    validate_transition(TicketStatus.TRIAGED, TicketStatus.ASSIGNED)
    validate_transition(TicketStatus.ASSIGNED, TicketStatus.IN_PROGRESS)
    validate_transition(TicketStatus.IN_PROGRESS, TicketStatus.RESOLUTION_PENDING)
    validate_transition(TicketStatus.RESOLUTION_PENDING, TicketStatus.RESOLVED)
    validate_transition(TicketStatus.RESOLVED, TicketStatus.CLOSED)
    validate_transition(TicketStatus.CLOSED, TicketStatus.IN_PROGRESS, reopen_permitted_by_policy=True)

    with pytest.raises(InvalidTransitionError):
        validate_transition(TicketStatus.NEW, TicketStatus.CLOSED)

    with pytest.raises(InvalidTransitionError):
        validate_transition(
            TicketStatus.IN_PROGRESS,
            TicketStatus.RESOLVED,
            has_pending_mandatory_partner_cases=True,
        )

    with pytest.raises(InvalidTransitionError):
        validate_transition(
            TicketStatus.RESOLUTION_PENDING,
            TicketStatus.RESOLVED,
            has_unconfirmed_financial_actions=True,
        )

    with pytest.raises(InvalidTransitionError):
        validate_transition(
            TicketStatus.IN_PROGRESS,
            TicketStatus.RESOLVED,
            has_unresolved_safety_hold=True,
        )

    with pytest.raises(PolicyViolationError):
        validate_transition(
            TicketStatus.CLOSED,
            TicketStatus.IN_PROGRESS,
            reopen_permitted_by_policy=False,
        )

    with pytest.raises(ConcurrencyConflictError):
        validate_transition(
            TicketStatus.IN_PROGRESS,
            TicketStatus.WAITING_CUSTOMER,
            expected_row_version=1,
            actual_row_version=2,
        )

    assert project_customer_status(TicketStatus.WAITING_PARTNER) == "Coordinating with partner"


def test_ticket_create_idempotency_and_ownership():
    svc, repo, ident, _ = _setup_service()
    cust = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="s-1",
    )
    ident.register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-1")

    req = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-gen",
        domain_category=DomainCategory.DIAGNOSTICS,
        subject="Report delayed",
        description="Diagnostic report not received",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-diag-1",
        entity_links=(TicketEntityLink(entity_type=EntityType.DIAGNOSTIC_BOOKING, entity_id="diag-1"),),
    )

    t1, created1 = asyncio.run(svc.create_ticket(cust, req))
    t2, created2 = asyncio.run(svc.create_ticket(cust, req))
    assert created1 is True
    assert created2 is False
    assert t1.id == t2.id
    assert repo.count_outbox_events(t1.id) == 1

    changed = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-gen",
        domain_category=DomainCategory.DIAGNOSTICS,
        subject="Different subject",
        description="Diagnostic report not received",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-diag-1",
        entity_links=(TicketEntityLink(entity_type=EntityType.DIAGNOSTIC_BOOKING, entity_id="diag-1"),),
    )
    with pytest.raises(IdempotencyConflictError):
        asyncio.run(svc.create_ticket(cust, changed))

    unowned = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-gen",
        domain_category=DomainCategory.COMMERCE,
        subject="Order missing",
        description="Not my order",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-foreign-order",
        entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-foreign"),),
    )
    with pytest.raises(OwnershipMismatchError):
        asyncio.run(svc.create_ticket(cust, unowned))


def test_unverified_intake_restriction():
    svc, _, _, _ = _setup_service()
    unverified = SupportPrincipal(
        actor_id="intake-anon-1",
        actor_type=PrincipalType.UNVERIFIED_INTAKE,
        role=SupportRole.UNVERIFIED_INTAKE,
    )
    bad_req = TicketCreateRequest(
        customer_id="intake-anon-1",
        category_id="cat-gen",
        domain_category=DomainCategory.COMMERCE,
        subject="Need order status",
        description="Tell me my order status",
        source_channel=SourceChannel.EMAIL,
        priority=Priority.P3,
        severity=Severity.MEDIUM,
        idempotency_key="idem-unver-1",
        intake_verified=False,
        entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1"),),
    )
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(svc.create_ticket(unverified, bad_req))

    ok_req = TicketCreateRequest(
        customer_id="intake-anon-1",
        category_id="cat-gen",
        domain_category=DomainCategory.GENERAL,
        subject="General enquiry",
        description="Question about delivery cities",
        source_channel=SourceChannel.EMAIL,
        priority=Priority.P4,
        severity=Severity.LOW,
        idempotency_key="idem-unver-2",
        intake_verified=False,
        entity_links=(),
    )
    t, created = asyncio.run(svc.create_ticket(unverified, ok_req))
    assert created is True
    assert t.intake_verified is False


def test_resolution_intent_and_uncertain_safety_block():
    svc, _, _, _ = _setup_service()
    cust = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="s-1",
    )
    agent = SupportPrincipal(
        actor_id="agent-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
    )
    finance = SupportPrincipal(
        actor_id="fin-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.FINANCE_ADMIN,
    )
    req = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-gen",
        domain_category=DomainCategory.REFUNDS,
        subject="Refund intent",
        description="Damaged item",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-res-1",
    )
    ticket, _ = asyncio.run(svc.create_ticket(cust, req))
    intent = asyncio.run(
        svc.propose_resolution_intent(
            agent,
            ticket.id,
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-refund-1",
            payload={"reason": "damaged"},
            amount="649.00",
            currency="INR",
        )
    )
    assert intent.approval_state == ApprovalState.PENDING
    assert intent.execution_state == ExecutionState.PROPOSED

    uncertain_intent = type(intent)(
        id=intent.id,
        ticket_id=intent.ticket_id,
        policy_version_id=intent.policy_version_id,
        action_type=intent.action_type,
        command_key=intent.command_key,
        proposed_by=intent.proposed_by,
        payload=intent.payload,
        payload_hash=intent.payload_hash,
        approval_state=intent.approval_state,
        execution_state=ExecutionState.UNCERTAIN,
        amount=intent.amount,
        currency=intent.currency,
    )
    with pytest.raises(FinancialSafetyError):
        svc.record_approval_decision(
            finance,
            uncertain_intent,
            decision=ApprovalDecision.APPROVED,
            payload_hash=uncertain_intent.payload_hash,
        )
