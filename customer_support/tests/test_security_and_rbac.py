"""Phase 1A RBAC, cross-customer/cross-partner isolation, visibility, and maker-checker tests."""
import asyncio
import pytest

from customer_support.domain.enums import (
    ActionType,
    AttachmentVisibility,
    DomainCategory,
    EntityType,
    MessageVisibility,
    PartnerCaseStatus,
    PrincipalType,
    Priority,
    ScanStatus,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthenticationRequiredError,
    AuthorizationDeniedError,
    EntityNotFoundError,
    FinancialSafetyError,
    SessionInvalidError,
)
from customer_support.domain.models import (
    PartnerCaseContract,
    ResolutionIntent,
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
    canonical_json_hash,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.middleware.authorization import (
    require_attachment_access,
    require_customer,
    require_financial_approval_permission,
    require_human_principal,
    require_partner_case_access,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _setup():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-1",
        policy_version_id="pv-1",
        version=1,
        rules={"requires_approval": True},
        category_id="cat-1",
    )
    svc = TicketService(repo, identity_provider=ident, policy_provider=policies)
    return svc, ident


def test_unauthenticated_and_system_actor_rejected():
    with pytest.raises(AuthenticationRequiredError):
        require_human_principal(None)

    system_actor = SupportPrincipal(
        actor_id="SYSTEM",
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
    )
    with pytest.raises(AuthorizationDeniedError):
        require_human_principal(system_actor)


def test_cross_customer_isolation_and_session_epoch():
    svc, ident = _setup()
    c1 = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="epoch-1",
    )
    c2 = SupportPrincipal(
        actor_id="cust-2",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="epoch-2",
    )
    ident.register_entity("cust-1", EntityType.ORDER, "ord-1")
    req = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-1",
        domain_category=DomainCategory.COMMERCE,
        subject="Missing item",
        description="One bottle missing",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-c1",
        entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="p-A"),),
    )
    ticket, _ = asyncio.run(svc.create_ticket(c1, req))

    with pytest.raises(EntityNotFoundError):
        asyncio.run(svc.get_customer_ticket(c2, ticket.id))

    with pytest.raises(SessionInvalidError):
        require_customer(c1, expected_session_epoch="epoch-new")


def test_cross_partner_isolation_and_visibility():
    svc, ident = _setup()
    c1 = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )
    agent = SupportPrincipal(
        actor_id="agent-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
    )
    p_a_user = SupportPrincipal(
        actor_id="partner-a-user",
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_ADMIN,
        partner_ids=frozenset({"p-A"}),
    )
    p_b_user = SupportPrincipal(
        actor_id="partner-b-user",
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_ADMIN,
        partner_ids=frozenset({"p-B"}),
    )
    ident.register_entity("cust-1", EntityType.ORDER, "ord-multi")
    req = TicketCreateRequest(
        customer_id="cust-1",
        category_id="cat-1",
        domain_category=DomainCategory.PRODUCT,
        subject="Damaged",
        description="Damaged item",
        source_channel=SourceChannel.FLUTTER_APP,
        priority=Priority.P2,
        severity=Severity.HIGH,
        idempotency_key="idem-multi-1",
        entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-multi", partner_id="p-A"),),
    )
    ticket, _ = asyncio.run(svc.create_ticket(c1, req))

    case_a = PartnerCaseContract(
        id="pc-A",
        ticket_id=ticket.id,
        partner_id="p-A",
        status=PartnerCaseStatus.OPEN,
        scope_key="ord-multi:p-A",
        scope={"lines": ["line-1"]},
        row_version=1,
    )

    assert require_partner_case_access(p_a_user, "p-A", case_a).id == "pc-A"
    with pytest.raises(AuthorizationDeniedError):
        require_partner_case_access(p_b_user, "p-A", case_a)

    # Messages: customer public, partner shared, internal only
    asyncio.run(svc.post_message(c1, ticket.id, "Public msg", visibility=MessageVisibility.CUSTOMER_PUBLIC))
    asyncio.run(svc.post_message(agent, ticket.id, "Internal note", visibility=MessageVisibility.INTERNAL_ONLY))
    asyncio.run(
        svc.post_message(
            p_a_user,
            ticket.id,
            "Partner reply",
            visibility=MessageVisibility.PARTNER_SHARED,
            partner_case=case_a,
        )
    )

    cust_msgs = asyncio.run(svc.list_messages(c1, ticket.id))
    assert [m.body for m in cust_msgs] == ["Public msg"]

    partner_msgs = asyncio.run(svc.list_messages(p_a_user, ticket.id, partner_case=case_a))
    assert [m.body for m in partner_msgs] == ["Public msg", "Partner reply"]

    # Cross-partner isolation: Partner B cannot list Partner A's messages or ticket
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(svc.list_messages(p_b_user, ticket.id))
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(svc.list_messages(p_b_user, ticket.id, partner_case=case_a))

    # Partner-scoped internal supervisor cannot list/audit tickets outside partner_ids
    scoped_sup = SupportPrincipal(
        actor_id="sup-a",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.SUPPORT_SUPERVISOR,
        partner_ids=frozenset({"p-B"}),
    )
    assert asyncio.run(svc.list_admin_tickets(scoped_sup)) == []
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(svc.list_audit_log(scoped_sup, partner_id="p-A"))

    agent_msgs = asyncio.run(svc.list_messages(agent, ticket.id))
    assert len(agent_msgs) == 3

    # Attachments: quarantined blocked, clinical restricted to customer/compliance/super_admin
    with pytest.raises(AuthorizationDeniedError):
        require_attachment_access(
            c1, ticket, AttachmentVisibility.CUSTOMER_PUBLIC, ScanStatus.QUARANTINED
        )
    with pytest.raises(AuthorizationDeniedError):
        require_attachment_access(
            agent, ticket, AttachmentVisibility.CLINICAL_RESTRICTED, ScanStatus.CLEAN
        )
    with pytest.raises(AuthorizationDeniedError):
        require_attachment_access(
            p_a_user,
            ticket,
            AttachmentVisibility.CLINICAL_RESTRICTED,
            ScanStatus.CLEAN,
            partner_id="p-A",
        )
    compliance = SupportPrincipal(
        actor_id="comp-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.COMPLIANCE_OFFICER,
    )
    require_attachment_access(
        compliance, ticket, AttachmentVisibility.CLINICAL_RESTRICTED, ScanStatus.CLEAN
    )


def test_financial_approval_rbac_and_maker_checker():
    payload = {"ticket_id": "t-1", "amount": "649.00"}
    p_hash = canonical_json_hash(payload)
    intent = ResolutionIntent(
        id="res-1",
        ticket_id="t-1",
        policy_version_id="pv-1",
        action_type=ActionType.CUSTOMER_REFUND,
        command_key="cmd-1",
        proposed_by="fin-1",
        payload=payload,
        payload_hash=p_hash,
        amount="649.00",
        currency="INR",
    )

    # Customer care cannot approve financial actions
    agent = SupportPrincipal(
        actor_id="agent-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
    )
    with pytest.raises(AuthorizationDeniedError):
        require_financial_approval_permission(agent, intent, payload_hash=p_hash)

    # Operations admin cannot approve CUSTOMER_REFUND
    ops = SupportPrincipal(
        actor_id="ops-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
    )
    with pytest.raises(AuthorizationDeniedError):
        require_financial_approval_permission(ops, intent, payload_hash=p_hash)

    # Maker-checker: proposer cannot approve own action even if FINANCE_ADMIN
    fin_maker = SupportPrincipal(
        actor_id="fin-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.FINANCE_ADMIN,
    )
    with pytest.raises(FinancialSafetyError):
        require_financial_approval_permission(fin_maker, intent, payload_hash=p_hash)

    # Second finance admin can approve if payload_hash matches
    fin_checker = SupportPrincipal(
        actor_id="fin-2",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.FINANCE_ADMIN,
    )
    with pytest.raises(FinancialSafetyError):
        require_financial_approval_permission(
            fin_checker, intent, payload_hash=canonical_json_hash({"tampered": True})
        )
    assert require_financial_approval_permission(fin_checker, intent, payload_hash=p_hash).actor_id == "fin-2"
