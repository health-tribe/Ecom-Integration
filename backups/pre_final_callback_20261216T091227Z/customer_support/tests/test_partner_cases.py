"""Phase 1B tests for Partner Profiles, Partner Subcases (PAR-01..PAR-10), and Isolation."""
import asyncio
import sqlite3
import pytest

from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    MessageVisibility,
    PartnerCaseStatus,
    PortalMode,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    IdempotencyConflictError,
    InvalidTransitionError,
    OwnershipMismatchError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.partner_cases.service import (
    PartnerSupportService,
    to_partner_case_contract,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import FailClosedPartnerRegistryProvider
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _ops() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="ops-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
    )


def _cust() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def _partner_user(partner_id: str, actor_id: str) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_ADMIN,
        partner_ids=frozenset({partner_id}),
    )


def test_fail_closed_partner_registry_and_adapter_guards(monkeypatch):
    fc = FailClosedPartnerRegistryProvider()
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(fc.get_partner("partner-a"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(fc.is_partner_active("partner-a"))
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferencePartnerProvider()
    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferencePartnerProvider(allow_test_reference=True)


def test_multi_partner_subcases_isolation_blocking_history_and_attribution():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-pa")
    ident.register_entity("cust-1", EntityType.ORDER, "ord-pb")
    ident.register_entity("cust-1", EntityType.ORDER_LINE, "line-a1")
    ident.register_entity("cust-1", EntityType.ORDER_LINE, "line-b1")

    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="pol-c", policy_version_id="pv-c1", version=1, rules={}, category_id="cat_order")

    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partner_reg.register_partner("partner-a", name="Brand Alpha", provider="shopify", connection_id="conn-a-v1")
    partner_reg.register_partner("partner-b", name="Brand Beta", provider="custom_api", connection_id="conn-b-v1")
    partner_reg.register_order_attribution(
        "ord-pa", "partner-a", connection_id="conn-a-v1", provider="shopify", fulfilment_unit_id="fu-a1"
    )
    partner_reg.register_order_attribution(
        "ord-pb", "partner-b", connection_id="conn-b-v1", provider="custom_api", fulfilment_unit_id="fu-b1"
    )

    p_svc = PartnerSupportService(repo, repo1b, partner_registry=partner_reg)
    t_svc = TicketService(
        repo,
        identity_provider=ident,
        policy_provider=pol,
        partner_case_service=p_svc,
    )
    ops = _ops()
    pa_admin = _partner_user("partner-a", "pa-user-1")
    pb_admin = _partner_user("partner-b", "pb-user-1")

    async def _run():
        await p_svc.upsert_partner_profile(
            ops,
            partner_id="partner-a",
            partner_name="Brand Alpha",
            portal_mode=PortalMode.PORTAL,
            supported_categories=("ORDER_ISSUE",),
            supported_resolution_types=("REPLACEMENT", "REFUND_RECOMMENDATION"),
        )
        # Multi-partner master ticket linking orders from partner-a and partner-b
        ticket, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_order",
                domain_category=DomainCategory.COMMERCE,
                subject="Split checkout damaged",
                description="Both shipments arrived damaged",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1,
                severity=Severity.HIGH,
                idempotency_key="ik-mp-1",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-pa", partner_id="partner-a", line_id="line-a1"),
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-pb", partner_id="partner-b", line_id="line-b1"),
                ),
            ),
        )
        t_triaged = await t_svc.transition_ticket(
            ops, ticket.id, TicketStatus.TRIAGED, expected_row_version=ticket.row_version
        )
        t_in_prog = await t_svc.transition_ticket(
            ops, ticket.id, TicketStatus.IN_PROGRESS, expected_row_version=t_triaged.row_version
        )

        # PAR-02: Creating subcase for partner-a against order belonging to partner-b fails
        with pytest.raises(AuthorizationDeniedError):
            await p_svc.create_partner_case(
                ops,
                ticket_id=ticket.id,
                partner_id="partner-a",
                scope_key="bad_order",
                issue_category_id="cat_order",
                order_id="ord-pb",
            )

        case_a = await p_svc.create_partner_case(
            ops,
            ticket_id=ticket.id,
            partner_id="partner-a",
            scope_key="fulfilment_a1",
            issue_category_id="cat_order",
            order_id="ord-pa",
            summary="Damaged line-a1",
        )
        case_b = await p_svc.create_partner_case(
            ops,
            ticket_id=ticket.id,
            partner_id="partner-b",
            scope_key="fulfilment_b1",
            issue_category_id="cat_order",
            order_id="ord-pb",
            summary="Damaged line-b1",
        )

        # PAR-02: entity_refs strictly isolated per partner
        assert len(case_a.entity_refs) == 1
        assert case_a.entity_refs[0]["partner_id"] == "partner-a"
        assert len(case_b.entity_refs) == 1
        assert case_b.entity_refs[0]["partner_id"] == "partner-b"

        # PAR-06: Duplicate (ticket_id, partner_id, scope_key) rejected
        with pytest.raises(IdempotencyConflictError):
            await p_svc.create_partner_case(
                ops,
                ticket_id=ticket.id,
                partner_id="partner-a",
                scope_key="fulfilment_a1",
                issue_category_id="cat_order",
                order_id="ord-pa",
            )

        # PAR-01 + PAR-08: Cross-partner access denied & listing filters by caller partner
        with pytest.raises(EntityNotFoundError):
            await p_svc.get_partner_case(pa_admin, "partner-a", case_b.id)
        with pytest.raises(AuthorizationDeniedError):
            await p_svc.get_partner_case(pa_admin, "partner-b", case_b.id)
        pa_visible = await p_svc.list_ticket_partner_cases(pa_admin, ticket.id)
        assert [c.id for c in pa_visible] == [case_a.id]

        # PAR-02 Message visibility isolation
        await t_svc.post_message(ops, ticket.id, "Internal health note", visibility=MessageVisibility.INTERNAL_ONLY)
        await t_svc.post_message(
            ops,
            ticket.id,
            "Note for Partner A",
            visibility=MessageVisibility.PARTNER_SHARED,
            partner_case=to_partner_case_contract(case_a),
        )
        await t_svc.post_message(
            ops,
            ticket.id,
            "Note for Partner B",
            visibility=MessageVisibility.PARTNER_SHARED,
            partner_case=to_partner_case_contract(case_b),
        )
        msgs_for_a = await t_svc.list_messages(pa_admin, ticket.id, partner_case=to_partner_case_contract(case_a))
        bodies_a = [m.body for m in msgs_for_a]
        assert "Note for Partner A" in bodies_a
        assert "Internal health note" not in bodies_a
        assert "Note for Partner B" not in bodies_a

        # PAR-03: Partner cannot close/resolve master ticket OR unilaterally mark partner case RESOLVED
        with pytest.raises((AuthorizationDeniedError, OwnershipMismatchError)):
            await t_svc.transition_ticket(
                pa_admin, ticket.id, TicketStatus.CLOSED, expected_row_version=t_in_prog.row_version
            )
        case_a = await p_svc.acknowledge_case(pa_admin, "partner-a", case_a.id, expected_row_version=case_a.row_version)
        with pytest.raises(AuthorizationDeniedError):
            await p_svc.transition_case(
                pa_admin, "partner-a", case_a.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=case_a.row_version
            )

        # PAR-09: Monetary INR validation & advisory resolution proposal on subcase only
        with pytest.raises(ValidationError):
            await p_svc.propose_resolution(
                pa_admin, "partner-a", case_a.id, expected_row_version=case_a.row_version,
                proposed_action="REFUND", amount="-100.00", currency="INR", reason="Invalid negative",
            )
        with pytest.raises(ValidationError):
            await p_svc.propose_resolution(
                pa_admin, "partner-a", case_a.id, expected_row_version=case_a.row_version,
                proposed_action="REFUND", amount="100.00", currency=None, reason="Missing currency",
            )
        with pytest.raises(ValidationError):
            await p_svc.propose_resolution(
                pa_admin, "partner-a", case_a.id, expected_row_version=case_a.row_version,
                proposed_action="REFUND", amount="0.00", currency="INR", reason="Zero monetary refund",
            )
        case_a = await p_svc.propose_resolution(
            pa_admin,
            "partner-a",
            case_a.id,
            expected_row_version=case_a.row_version,
            proposed_action="REPLACEMENT",
            amount="499.00",
            currency="INR",
            reason="Vendor verified transit damage",
        )
        assert case_a.status == PartnerCaseStatus.PROPOSED_RESOLUTION
        assert case_a.proposed_resolution is not None
        assert case_a.proposed_resolution["advisory_only"] is True
        assert case_a.proposed_resolution["amount"] == "499.00"
        assert case_a.proposed_resolution["currency"] == "INR"

        # PAR-05: Resolving case_a leaves case_b OPEN
        case_a = await p_svc.transition_case(
            ops, "partner-a", case_a.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=case_a.row_version
        )
        reloaded_b = await p_svc.get_partner_case(ops, "partner-b", case_b.id)
        assert reloaded_b.status == PartnerCaseStatus.OPEN

        # PAR-04: Blocking case_b prevents master ticket RESOLVED transition until case_b resolves
        with pytest.raises((PolicyViolationError, InvalidTransitionError)):
            await t_svc.transition_ticket(
                ops, ticket.id, TicketStatus.RESOLVED, expected_row_version=t_in_prog.row_version
            )

        case_b = await p_svc.acknowledge_case(pb_admin, "partner-b", case_b.id, expected_row_version=case_b.row_version)
        case_b = await p_svc.transition_case(
            ops, "partner-b", case_b.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=case_b.row_version
        )
        resolved_master = await t_svc.transition_ticket(
            ops, ticket.id, TicketStatus.RESOLVED, expected_row_version=t_in_prog.row_version, resolution_code="PARTNERS_RESOLVED"
        )
        assert resolved_master.status == TicketStatus.RESOLVED

        # PAR-07: Active provider switch on registry does not mutate historical pinned attribution
        partner_reg.register_order_attribution(
            "ord-pa", "partner-a", connection_id="conn-a-v2-new", provider="woocommerce", fulfilment_unit_id="fu-a2"
        )
        persisted_a = await p_svc.get_partner_case(ops, "partner-a", case_a.id)
        assert persisted_a.connection_id == "conn-a-v1"
        assert persisted_a.provider == "shopify"

        # PAR-10: Append-only partner_case_history trigger rejects UPDATE and DELETE
        hist = await p_svc.list_case_history(ops, "partner-a", case_a.id)
        assert len(hist) == 4
        conn = repo._connect()
        with pytest.raises(sqlite3.DatabaseError):
            conn.execute("UPDATE partner_case_history SET note = 'tampered' WHERE id = ?", (hist[0].id,))
        with pytest.raises(sqlite3.DatabaseError):
            conn.execute("DELETE FROM partner_case_history WHERE id = ?", (hist[0].id,))

    asyncio.run(_run())
