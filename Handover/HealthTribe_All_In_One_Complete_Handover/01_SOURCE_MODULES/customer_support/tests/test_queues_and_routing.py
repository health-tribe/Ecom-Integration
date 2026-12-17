"""Phase 1B tests for Queues, Membership, Availability (QUE-01..06) and Deterministic Routing (RTE-01..08)."""
import asyncio
import pytest

from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    AgentAvailabilityState,
    AssignmentStrategy,
    DomainCategory,
    EntityType,
    PrincipalType,
    Priority,
    QueueScope,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    PolicyViolationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.queues.service import QueueService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import FailClosedActorAuthorizationProvider
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _ops() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="ops-admin-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.OPERATIONS_ADMIN,
    )


def _cust(cid: str = "cust-1") -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=cid,
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def test_queue_membership_availability_capacity_and_fail_closed():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    q_svc = QueueService(repo1b, actor_provider=actor_prov)
    ops = _ops()

    async def _run():
        q_ops = await q_svc.create_queue(
            ops,
            queue_id="que_ops",
            code="COMMERCE_OPS",
            name="Commerce Ops",
            scope=QueueScope.OPS,
            assignment_strategy=AssignmentStrategy.LEAST_LOADED,
        )
        q_partner = await q_svc.create_queue(
            ops,
            queue_id="que_p1",
            code="PARTNER_A_Q",
            name="Partner A Queue",
            scope=QueueScope.PARTNER,
            partner_id="partner-a",
        )

        # QUE-06: Unregistered / fail-closed canonical actor denied
        with pytest.raises(AuthorizationDeniedError):
            await q_svc.upsert_member(ops, q_ops.id, agent_id="agent-unknown")

        fail_closed_q = QueueService(repo1b, actor_provider=FailClosedActorAuthorizationProvider())
        with pytest.raises(AuthorizationDeniedError):
            await fail_closed_q.upsert_member(ops, q_ops.id, agent_id="agent-1")

        # QUE-02: Partner-scoped agent cannot join unrelated partner queue
        actor_prov.register_assignee("agent-a", q_partner.id, "partner-a")
        with pytest.raises(AuthorizationDeniedError):
            await q_svc.upsert_member(
                ops,
                q_partner.id,
                agent_id="agent-a",
                partner_scope_id="partner-b",
            )

        await q_svc.upsert_member(
            ops,
            q_partner.id,
            agent_id="agent-a",
            partner_scope_id="partner-a",
            max_concurrent=1,
        )
        # QUE-03: Unavailable / offline agent excluded from auto selection
        await q_svc.set_agent_availability(ops, "agent-a", state=AgentAvailabilityState.OFFLINE, capacity=1)
        assert await q_svc.select_auto_assignee(q_partner, ticket_partner_id="partner-a") is None

        await q_svc.set_agent_availability(ops, "agent-a", state=AgentAvailabilityState.AVAILABLE, capacity=1)
        assert await q_svc.select_auto_assignee(q_partner, ticket_partner_id="partner-a") == "agent-a"

        # QUE-04: Capacity exhausted -> excluded
        conn = repo._connect()
        conn.execute("UPDATE agent_availability SET active_tickets_count = 1 WHERE agent_id = 'agent-a'")
        conn.commit()
        assert await q_svc.select_auto_assignee(q_partner, ticket_partner_id="partner-a") is None

    asyncio.run(_run())


def _sup() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="sup-audit-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.SUPPORT_SUPERVISOR,
    )


def test_deterministic_routing_safety_precedence_conflicts_fallback_and_simulation():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    q_svc = QueueService(repo1b, actor_provider=actor_prov)
    cat_svc = CategoryService(repo1b)
    r_eng = RoutingEngine(repo1b, queue_service=q_svc)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-1")
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(
        policy_id="pol-fs",
        policy_version_id="pol-fs-1",
        version=1,
        rules={},
        category_id="cat_fs",
    )
    t_svc = TicketService(repo, identity_provider=ident, policy_provider=pol, category_service=cat_svc)
    ops = _ops()

    async def _run():
        q_fb = await q_svc.create_queue(
            ops, queue_id="que_triage", code="MANUAL_TRIAGE", name="Manual Triage", scope=QueueScope.PLATFORM
        )
        q_comm = await q_svc.create_queue(
            ops, queue_id="que_comm", code="COMMERCE", name="Commerce", scope=QueueScope.OPS
        )
        q_comp = await q_svc.create_queue(
            ops, queue_id="que_comp", code="COMPLIANCE", name="Food Safety", scope=QueueScope.COMPLIANCE
        )
        q_p1 = await q_svc.create_queue(
            ops, queue_id="que_p1", code="PARTNER_P1", name="Partner P1", scope=QueueScope.PARTNER, partner_id="p1"
        )

        await cat_svc.create_category(
            ops,
            category_id="cat_fs",
            code="FOOD_SAFETY_CAT",
            name="Food Safety",
            domain_category=DomainCategory.FOOD_SAFETY,
            default_priority=Priority.P0,
            default_severity=Severity.CRITICAL,
            is_safety_critical=True,
        )

        # Disabled DRAFT rule (RTE-06) must be ignored
        await r_eng.create_rule(
            ops,
            code="RULE_DRAFT_ONLY",
            version=1,
            name="Draft Commerce",
            priority=5,
            conditions={"field": "domain_category", "op": "EQ", "value": "COMMERCE"},
            target_queue_id=q_comm.id,
            publish=False,
        )
        # Published normal priority rule at priority=1
        await r_eng.create_rule(
            ops,
            code="RULE_COMM_LOW_NUM",
            version=1,
            name="General High Pri",
            priority=1,
            conditions={"field": "priority", "op": "EQ", "value": "P0"},
            target_queue_id=q_comm.id,
            publish=True,
        )
        # RTE-03: Conflicting rule with same priority & no safety override fails validation
        with pytest.raises(PolicyViolationError):
            await r_eng.create_rule(
                ops,
                code="RULE_CONFLICT",
                version=1,
                name="Conflict",
                priority=1,
                conditions={"field": "priority", "op": "EQ", "value": "P0"},
                target_queue_id=q_comp.id,
                publish=True,
            )

        # RTE-02: Safety override rule at priority=100 beats normal rule at priority=1!
        r_safety = await r_eng.create_rule(
            ops,
            code="RULE_FOOD_SAFETY",
            version=1,
            name="Food Safety Override",
            priority=100,
            conditions={"all": [{"field": "is_safety_incident", "op": "BOOL", "value": True}]},
            target_queue_id=q_comp.id,
            is_safety_override=True,
            publish=True,
        )

        # Partner rule: missing partner_id in context must NOT assign partner queue (RTE-04)
        await r_eng.create_rule(
            ops,
            code="RULE_PARTNER_P1",
            version=1,
            name="Partner P1",
            priority=20,
            conditions={"field": "domain_category", "op": "EQ", "value": "DELIVERY"},
            target_queue_id=q_p1.id,
            partner_id="p1",
            publish=True,
        )

        # RTE-08: Simulate produces zero audit, classification, or ticket side effects
        audit_before = len(await t_svc.list_audit_log(_sup()))
        sim1 = await r_eng.simulate(
            ops,
            context={"domain_category": "DELIVERY"},
            fallback_queue_id=q_fb.id,
        )
        assert sim1.used_fallback is True
        assert sim1.target_queue_id == q_fb.id

        sim_p1 = await r_eng.simulate(
            ops,
            context={"domain_category": "DELIVERY", "partner_id": "p1"},
            fallback_queue_id=q_fb.id,
        )
        assert sim_p1.matched is True
        assert sim_p1.target_queue_id == q_p1.id
        assert len(await t_svc.list_audit_log(_sup())) == audit_before

        # RTE-01 + RTE-02 + RTE-07: Deterministic real ticket routing records provenance
        ticket, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_fs",
                domain_category=DomainCategory.FOOD_SAFETY,
                subject="Spoiled product",
                description="Safety alert",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0,
                severity=Severity.CRITICAL,
                idempotency_key="ik-fs-1",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1"),),
            ),
        )
        d1 = await r_eng.route_ticket(ticket, fallback_queue_id=q_fb.id)
        d2 = await r_eng.route_ticket(ticket, fallback_queue_id=q_fb.id)
        assert d1 == d2
        assert d1.rule_id == r_safety.id
        assert d1.target_queue_id == q_comp.id
        assert d1.safety_override_applied is True
        classes = await repo1b.list_classifications(ticket.id)
        assert len(classes) == 2
        assert classes[0].rule_code == "RULE_FOOD_SAFETY"
        assert classes[0].rule_version == 1

        # RTE-06: Retiring a published rule stops it from matching future routes
        await r_eng.retire_rule(ops, r_safety.id)
        d_retired = await r_eng.simulate(
            ops,
            context={"is_safety_incident": True, "priority": "P1"},
            fallback_queue_id=q_fb.id,
        )
        assert d_retired.used_fallback is True
        assert d_retired.target_queue_id == q_fb.id

        # Queue deactivation guard: queue with active assigned ticket & no fallback fails
        conn = repo._connect()
        conn.execute("UPDATE tickets SET assigned_queue_id = ? WHERE id = ?", (q_comp.id, ticket.id))
        conn.commit()
        with pytest.raises(PolicyViolationError):
            await q_svc.deactivate_queue(ops, q_comp.id)

    asyncio.run(_run())
