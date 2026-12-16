"""Phase 1B tests for Assignment Concurrency, Optimistic Locking, History, and Atomic Rollback."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import threading
import pytest

from customer_support.domain.enums import (
    AgentAvailabilityState,
    DomainCategory,
    PrincipalType,
    Priority,
    QueueScope,
    RelationshipType,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, TicketCreateRequest
from customer_support.domain.queues.service import QueueService
from customer_support.domain.tickets.assignments import (
    AssignmentService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _ops() -> SupportPrincipal:
    return SupportPrincipal(actor_id="sup-1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR)


def _agent(aid: str) -> SupportPrincipal:
    return SupportPrincipal(actor_id=aid, actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE)


def _cust() -> SupportPrincipal:
    return SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def test_concurrent_claims_on_temp_sqlite_file_yield_exactly_one_winner(tmp_path: Path):
    """True concurrent multi-connection SQLite reference test using temp DB file."""
    db_file = str(tmp_path / "support_concurrency.sqlite3")
    repo = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)

    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actor_prov.register_assignee("agent-1", "que_c")
    actor_prov.register_assignee("agent-2", "que_c")
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="p1", policy_version_id="pv1", version=1, rules={}, category_id="cat1")

    q_svc = QueueService(repo1b, actor_provider=actor_prov)
    t_svc = TicketService(repo, identity_provider=ident, policy_provider=pol)

    async def _seed():
        await q_svc.create_queue(_ops(), queue_id="que_c", code="CONC_Q", name="Concurrency Q", scope=QueueScope.OPS)
        await q_svc.upsert_member(_ops(), "que_c", agent_id="agent-1")
        await q_svc.upsert_member(_ops(), "que_c", agent_id="agent-2")
        t, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat1",
                domain_category=DomainCategory.GENERAL,
                subject="Race ticket",
                description="Two agents try to claim concurrently",
                source_channel=SourceChannel.WEB,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="ik-race-1",
            ),
        )
        return t

    ticket = asyncio.run(_seed())
    barrier = threading.Barrier(2)

    def _claim_in_independent_connection(agent_id: str) -> str:
        # Each worker uses its own independent SQLite repository / connection
        local_repo = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
        local_1b = SQLitePhase1BRepository(local_repo)
        asg_svc = AssignmentService(local_repo, local_1b, actor_provider=actor_prov)
        barrier.wait(timeout=5)
        try:
            asg, new_ver = asyncio.run(
                asg_svc.claim_ticket(
                    _agent(agent_id),
                    ticket.id,
                    expected_row_version=ticket.row_version,
                    queue_id="que_c",
                )
            )
            return f"WON:{asg.agent_id}:v{new_ver}"
        except (ConcurrencyConflictError, Exception) as exc:
            return f"LOST:{type(exc).__name__}"

    with ThreadPoolExecutor(max_workers=2) as pool:
        r1 = pool.submit(_claim_in_independent_connection, "agent-1")
        r2 = pool.submit(_claim_in_independent_connection, "agent-2")
        outcomes = [r1.result(), r2.result()]

    winners = [o for o in outcomes if o.startswith("WON:")]
    losers = [o for o in outcomes if o.startswith("LOST:")]
    assert len(winners) == 1, outcomes
    assert len(losers) == 1, outcomes

    async def _verify():
        active = await repo1b.get_active_assignment(ticket.id)
        hist = await repo1b.list_assignment_history(ticket.id)
        assert active is not None
        assert len(hist) == 1
        assert f"WON:{active.agent_id}:v2" in winners

    asyncio.run(_verify())


def test_stale_version_reassignment_history_availability_and_atomic_rollback():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)
    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actor_prov.register_assignee("agent-1", "que_1")
    actor_prov.register_assignee("agent-2", "que_1")
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="p1", policy_version_id="pv1", version=1, rules={}, category_id="cat1")

    q_svc = QueueService(repo1b, actor_provider=actor_prov)
    t_svc = TicketService(repo, identity_provider=ident, policy_provider=pol)
    asg_svc = AssignmentService(repo, repo1b, actor_provider=actor_prov)

    async def _run():
        await q_svc.create_queue(_ops(), queue_id="que_1", code="Q1", name="Q1", scope=QueueScope.OPS)
        await q_svc.upsert_member(_ops(), "que_1", agent_id="agent-1")
        await q_svc.upsert_member(_ops(), "que_1", agent_id="agent-2")
        await q_svc.set_agent_availability(_ops(), "agent-1", state=AgentAvailabilityState.AVAILABLE, capacity=5)

        t, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat1",
                domain_category=DomainCategory.GENERAL,
                subject="Assignment flow",
                description="Body",
                source_channel=SourceChannel.WEB,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="ik-asg-1",
            ),
        )

        # ASN-06: Non-member cannot claim
        with pytest.raises(AuthorizationDeniedError):
            await asg_svc.claim_ticket(
                _agent("agent-outsider"),
                t.id,
                expected_row_version=t.row_version,
                queue_id="que_1",
            )

        # ASN-08: Failure mid-transaction rolls back assignment, ticket row_version, audit, outbox
        audits_before = len(await t_svc.list_audit_log(_ops(), ticket_id=t.id))
        with pytest.raises(RuntimeError):
            await asg_svc.assign_ticket(
                _ops(),
                t.id,
                expected_row_version=t.row_version,
                queue_id="que_1",
                agent_id="agent-1",
                reason="Simulated crash",
                simulate_post_update_error=True,
            )
        reloaded_after_fail = await t_svc.get_admin_ticket(_ops(), t.id)
        assert reloaded_after_fail.assigned_agent_id is None
        assert reloaded_after_fail.row_version == 1
        assert await repo1b.get_active_assignment(t.id) is None
        assert len(await t_svc.list_audit_log(_ops(), ticket_id=t.id)) == audits_before

        # Valid claim by agent-1
        a1, ver2 = await asg_svc.claim_ticket(
            _agent("agent-1"), t.id, expected_row_version=1, queue_id="que_1"
        )
        assert ver2 == 2

        # QUE-05: Going OFFLINE does NOT remove existing assignment ownership
        await q_svc.set_agent_availability(_agent("agent-1"), "agent-1", state=AgentAvailabilityState.OFFLINE)
        still_owned = await t_svc.get_admin_ticket(_ops(), t.id)
        assert still_owned.assigned_agent_id == "agent-1"

        # ASN-03: Stale row version conflict rejected
        with pytest.raises(ConcurrencyConflictError):
            await asg_svc.assign_ticket(
                _ops(), t.id, expected_row_version=1, queue_id="que_1", agent_id="agent-2", reason="Stale"
            )

        # Non-supervisor agent cannot reassign away from agent-1
        with pytest.raises(AuthorizationDeniedError):
            await asg_svc.assign_ticket(
                _agent("agent-2"), t.id, expected_row_version=2, queue_id="que_1", agent_id="agent-2", reason="Steal"
            )

        # Supervisor reassigns to agent-2; preserves immutable assignment history (ASN-05)
        a2, ver3 = await asg_svc.assign_ticket(
            _ops(), t.id, expected_row_version=2, queue_id="que_1", agent_id="agent-2", reason="Shift handoff"
        )
        assert ver3 == 3
        history = await asg_svc.list_assignment_history(_ops(), t.id)
        assert len(history) == 2
        assert history[0].id == a1.id and history[0].ended_at is not None
        assert history[1].id == a2.id and history[1].ended_at is None

    asyncio.run(_run())


def test_concurrent_relationship_cycle_prevention_on_temp_sqlite_file(tmp_path: Path):
    """Concurrent connections adding closing cycle edges must leave graph acyclic."""
    db_file = str(tmp_path / "relationship_cycles.sqlite3")
    repo = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="p1", policy_version_id="pv1", version=1, rules={}, category_id="cat1")
    t_svc = TicketService(repo, identity_provider=ident, policy_provider=pol)
    rel_svc = RelationshipService(repo, repo1b)

    async def _seed():
        t1, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="Node 1", description="N1", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-cy-1",
            ),
        )
        t2, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="Node 2", description="N2", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-cy-2",
            ),
        )
        t3, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat1", domain_category=DomainCategory.GENERAL,
                subject="Node 3", description="N3", source_channel=SourceChannel.WEB,
                priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ik-cy-3",
            ),
        )
        # Base edge: t1 -> t2
        await rel_svc.create_relationship(
            _ops(), t1.id, related_ticket_id=t2.id, relation_type=RelationshipType.PARENT
        )
        return t1.id, t2.id, t3.id

    t1_id, t2_id, t3_id = asyncio.run(_seed())
    barrier = threading.Barrier(2)

    def _link_in_independent_connection(src: str, dst: str) -> str:
        local_repo = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
        local_1b = SQLitePhase1BRepository(local_repo)
        local_rel = RelationshipService(local_repo, local_1b)
        barrier.wait(timeout=5)
        try:
            asyncio.run(
                local_rel.create_relationship(
                    _ops(), src, related_ticket_id=dst, relation_type=RelationshipType.PARENT
                )
            )
            return f"CREATED:{src}->{dst}"
        except ValidationError:
            return f"REJECTED:{src}->{dst}"

    # Two concurrent edges t2->t3 and t3->t1: both individually acyclic vs {t1->t2}, but together form cycle!
    with ThreadPoolExecutor(max_workers=2) as pool:
        f1 = pool.submit(_link_in_independent_connection, t2_id, t3_id)
        f2 = pool.submit(_link_in_independent_connection, t3_id, t1_id)
        results = [f1.result(), f2.result()]

    created = [r for r in results if r.startswith("CREATED:")]
    rejected = [r for r in results if r.startswith("REJECTED:")]
    assert len(created) == 1, results
    assert len(rejected) == 1, results

    async def _verify_acyclic():
        edges = await repo1b.list_all_relationships_of_types((RelationshipType.PARENT,))
        assert len(edges) == 2

    asyncio.run(_verify_acyclic())
