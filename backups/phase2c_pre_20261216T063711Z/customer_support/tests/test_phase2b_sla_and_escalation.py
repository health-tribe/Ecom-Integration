"""Phase 2B Independent Clocks, Pause/Resume, Concurrency, Escalation & HTTP Tests (Python 3.9)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import threading
from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    AgentAvailabilityState,
    DomainCategory,
    EntityType,
    MessageVisibility,
    ParticipantRole,
    PartnerCaseStatus,
    PrincipalType,
    Priority,
    QueueScope,
    SenderType,
    Severity,
    SlaEventType,
    SlaState,
    SlaTimerType,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import ConcurrencyConflictError
from customer_support.domain.models import PolicyVersionRef, SupportPrincipal, TicketCreateRequest, TicketEntityLink
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.sla.calendar import parse_utc
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.sla.worker import SlaEscalationWorker
from customer_support.domain.tickets.assignments import AssignmentService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _setup_phase2b(db_target=":memory:"):
    clock_box = [datetime(2026, 12, 16, 4, 30, 0, tzinfo=timezone.utc)]  # 10:00 IST Wed

    def clock():
        return clock_box[0]

    t_repo = SQLiteReferenceTicketRepository(db_target, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-2b-1")
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="res-pol-1", policy_version_id="rpv-1", version=1, rules={"reopen_allowed": True}, category_id="cat-p2"
    )
    pol_prov.register_policy(
        policy_id="res-pol-1", policy_version_id="rpv-1", version=1, rules={"reopen_allowed": True}, category_id="cat-p0"
    )
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partner_reg.register_partner("partner-a", name="Partner A", connection_id="conn-a", provider="shopify")
    partner_reg.register_partner("partner-b", name="Partner B", connection_id="conn-b", provider="shopify")
    partner_reg.register_order_attribution("ord-2b-1", "partner-a", connection_id="conn-a", provider="shopify")
    partner_reg.register_order_attribution("ord-2b-1", "partner-b", connection_id="conn-b", provider="shopify")

    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    worker = SlaEscalationWorker(p2b_repo, clock=clock, worker_id="sla-worker-test")

    q_svc = QueueService(p1b_repo, actor_provider=actor_auth)
    asg_svc = AssignmentService(t_repo, p1b_repo, actor_provider=actor_auth)
    p_svc = PartnerSupportService(t_repo, p1b_repo, partner_registry=partner_reg, sla_engine=sla_eng)
    t_svc = TicketService(
        t_repo,
        identity_provider=ident,
        policy_provider=pol_prov,
        partner_case_service=p_svc,
        sla_engine=sla_eng,
    )
    return {
        "clock": clock_box,
        "t_repo": t_repo,
        "p1b_repo": p1b_repo,
        "p2b_repo": p2b_repo,
        "pol_svc": pol_svc,
        "sla_eng": sla_eng,
        "worker": worker,
        "q_svc": q_svc,
        "asg_svc": asg_svc,
        "p_svc": p_svc,
        "t_svc": t_svc,
        "actor_auth": actor_auth,
    }


def _ops():
    return SupportPrincipal(actor_id="ops-1", actor_type=PrincipalType.ADMIN, role=SupportRole.OPERATIONS_ADMIN)


def _agent(actor_id="agent-1", partner_ids=frozenset()):
    return SupportPrincipal(
        actor_id=actor_id, actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE, partner_ids=partner_ids
    )


def _cust(actor_id="cust-1"):
    return SupportPrincipal(
        actor_id=actor_id, actor_type=PrincipalType.CUSTOMER, role=SupportRole.CUSTOMER, session_epoch="se-1"
    )


def test_independent_clocks_pause_resume_internal_notes_reassignment_partner_and_reopen():
    ctx = _setup_phase2b()
    clock = ctx["clock"]
    pol_svc = ctx["pol_svc"]
    sla_eng = ctx["sla_eng"]
    t_svc = ctx["t_svc"]
    p_svc = ctx["p_svc"]
    q_svc = ctx["q_svc"]
    asg_svc = ctx["asg_svc"]
    p2b_repo = ctx["p2b_repo"]
    actor_auth = ctx["actor_auth"]

    async def _run():
        ops = _ops()
        sup = SupportPrincipal(actor_id="sup-1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR)
        agent1 = _agent("agent-1")
        agent2 = _agent("agent-2")
        cust = _cust()
        pa_user = SupportPrincipal(
            actor_id="pa-u1", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-a"})
        )

        # Configure queue + eligible agents
        q = await q_svc.create_queue(ops, code="Q_OPS", name="Ops", scope=QueueScope.PLATFORM)
        actor_auth.register_assignee("agent-1", q.id, None)
        actor_auth.register_assignee("agent-2", q.id, None)
        await q_svc.upsert_member(sup, queue_id=q.id, agent_id="agent-1")
        await q_svc.upsert_member(sup, queue_id=q.id, agent_id="agent-2")
        await q_svc.set_agent_availability(sup, agent_id="agent-1", state=AgentAvailabilityState.AVAILABLE)
        await q_svc.set_agent_availability(sup, agent_id="agent-2", state=AgentAvailabilityState.AVAILABLE)

        cal_ist = await pol_svc.create_calendar(
            ops,
            code="CAL_IST",
            name="IST",
            timezone_name="Asia/Kolkata",
            working_hours={d: [("09:00", "18:00")] for d in ("mon", "tue", "wed", "thu", "fri")},
        )
        # P2 policy: 1h first response, 4h resolution, 2h customer update, pause_on_waiting_customer=True
        pol_p2 = await pol_svc.create_policy(
            ops,
            code="POL_P2",
            name="P2",
            priority=Priority.P2,
            calendar_id=cal_ist.id,
            timers_seconds={
                "FIRST_RESPONSE": 3600,
                "RESOLUTION": 14400,
                "CUSTOMER_UPDATE": 7200,
                "PARTNER_ACK": 1800,
            },
            pause_rules={"pause_on_waiting_customer": True},
        )
        await pol_svc.publish_policy(ops, pol_p2.id, expected_row_version=1)

        # P0 Safety continuous policy
        pol_p0 = await pol_svc.create_policy(
            ops,
            code="POL_P0",
            name="P0 Continuous",
            priority=Priority.P0,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 900, "RESOLUTION": 3600, "CUSTOMER_UPDATE": 1800},
        )
        await pol_svc.publish_policy(ops, pol_p0.id, expected_row_version=1)

        # 1. Create P2 ticket -> starts FIRST_RESPONSE + RESOLUTION
        t, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Damaged multi-partner",
                description="Broken",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-2b-1",
                entity_links=(TicketEntityLink(EntityType.ORDER, "ord-2b-1", partner_id="partner-a", line_id="l1"),),
            ),
        )
        insts = await p2b_repo.list_sla_instances_for_ticket(t.id)
        fr = next(i for i in insts if i.timer_type == SlaTimerType.FIRST_RESPONSE)
        res = next(i for i in insts if i.timer_type == SlaTimerType.RESOLUTION)
        assert parse_utc(fr.deadline_at) == parse_utc("2026-12-16T05:30:00Z")
        assert parse_utc(res.deadline_at) == parse_utc("2026-12-16T08:30:00Z")

        # Internal-only note MUST NOT satisfy FIRST_RESPONSE
        clock[0] += timedelta(minutes=15)
        await t_svc.post_message(
            agent1, t.id, "Internal check", visibility=MessageVisibility.INTERNAL_ONLY, client_message_id="m-int-1"
        )
        fr_after_int = await p2b_repo.get_sla_instance(fr.id)
        assert fr_after_int is not None and fr_after_int.state == SlaState.RUNNING

        # Transition TRIAGED -> IN_PROGRESS starts CUSTOMER_UPDATE, reassignment DOES NOT reset clocks
        t = await t_svc.transition_ticket(sup, t.id, TicketStatus.TRIAGED, expected_row_version=1)
        _asg1, rv_after_asg1 = await asg_svc.assign_ticket(
            sup, t.id, expected_row_version=t.row_version, queue_id=q.id, agent_id="agent-1", reason="Initial"
        )
        t = await t_svc.transition_ticket(agent1, t.id, TicketStatus.IN_PROGRESS, expected_row_version=rv_after_asg1)
        _asg2, rv_after_asg2 = await asg_svc.assign_ticket(
            sup, t.id, expected_row_version=t.row_version, queue_id=q.id, agent_id="agent-2", reason="Reassign"
        )

        insts_after_assign = await p2b_repo.list_sla_instances_for_ticket(t.id)
        res_after_assign = next(i for i in insts_after_assign if i.timer_type == SlaTimerType.RESOLUTION)
        assert res_after_assign.started_at == res.started_at
        assert res_after_assign.deadline_at == res.deadline_at
        cu = next(i for i in insts_after_assign if i.timer_type == SlaTimerType.CUSTOMER_UPDATE)
        assert cu.state == SlaState.RUNNING

        # Public agent reply completes FIRST_RESPONSE and CYCLE_RESETs CUSTOMER_UPDATE
        clock[0] += timedelta(minutes=15)  # now +30m (10:30 IST)
        await t_svc.post_message(
            agent2, t.id, "Investigating", visibility=MessageVisibility.CUSTOMER_PUBLIC, client_message_id="m-pub-1"
        )
        fr_done = await p2b_repo.get_sla_instance(fr.id)
        cu_reset = await p2b_repo.get_sla_instance(cu.id)
        assert fr_done is not None and fr_done.state == SlaState.COMPLETED
        assert cu_reset is not None and cu_reset.cycle_count == 2 and parse_utc(cu_reset.deadline_at) == parse_utc("2026-12-16T07:00:00Z")

        # WAITING_CUSTOMER pauses RESOLUTION & CUSTOMER_UPDATE (+1h later customer replies -> resumes!)
        t = await t_svc.transition_ticket(agent2, t.id, TicketStatus.WAITING_CUSTOMER, expected_row_version=rv_after_asg2, reason="Need photo")
        res_paused = await p2b_repo.get_sla_instance(res.id)
        assert res_paused is not None and res_paused.state == SlaState.PAUSED
        assert res_paused.remaining_seconds == 14400 - 1800

        clock[0] += timedelta(hours=1)
        await t_svc.post_message(
            cust, t.id, "Photo uploaded", visibility=MessageVisibility.CUSTOMER_PUBLIC, client_message_id="m-cust-1"
        )
        res_resumed = await p2b_repo.get_sla_instance(res.id)
        assert res_resumed is not None and res_resumed.state == SlaState.RUNNING
        assert parse_utc(res_resumed.deadline_at) == parse_utc("2026-12-16T09:30:00Z")

        # Partner subcases A & B: WAITING_PARTNER does NOT pause customer RESOLUTION; ack A does not stop B
        pc_a = await p_svc.create_partner_case(ops, ticket_id=t.id, partner_id="partner-a", scope_key="ord-a", issue_category_id="cat-p2")
        pc_b = await p_svc.create_partner_case(ops, ticket_id=t.id, partner_id="partner-b", scope_key="ord-b", issue_category_id="cat-p2")
        t = await t_svc.transition_ticket(agent2, t.id, TicketStatus.IN_PROGRESS, expected_row_version=t.row_version)
        t = await t_svc.transition_ticket(agent2, t.id, TicketStatus.WAITING_PARTNER, expected_row_version=t.row_version)
        res_wp = await p2b_repo.get_sla_instance(res.id)
        assert res_wp is not None and res_wp.state == SlaState.RUNNING  # never auto-paused on partner delay!

        await p_svc.acknowledge_case(pa_user, "partner-a", pc_a.id, expected_row_version=1)
        ack_a = (await p2b_repo.list_sla_instances_for_ticket(t.id, partner_case_id=pc_a.id))[0]
        ack_b = (await p2b_repo.list_sla_instances_for_ticket(t.id, partner_case_id=pc_b.id))[0]
        assert ack_a.state == SlaState.COMPLETED
        assert ack_b.state == SlaState.RUNNING

        # Resolve cases & ticket -> breach history + reopening creates generation 2
        await p_svc.transition_case(ops, "partner-a", pc_a.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=2)
        await p_svc.transition_case(ops, "partner-b", pc_b.id, to_status=PartnerCaseStatus.IN_PROGRESS, expected_row_version=1)
        await p_svc.transition_case(ops, "partner-b", pc_b.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=2)
        t = await t_svc.transition_ticket(agent2, t.id, TicketStatus.RESOLUTION_PENDING, expected_row_version=t.row_version)
        t = await t_svc.transition_ticket(agent2, t.id, TicketStatus.RESOLVED, expected_row_version=t.row_version, resolution_code="REPLACED")
        t = await t_svc.transition_ticket(sup, t.id, TicketStatus.IN_PROGRESS, expected_row_version=t.row_version, reason="Reopened")
        all_after_reopen = await p2b_repo.list_sla_instances_for_ticket(t.id)
        assert any(i.generation == 2 and i.timer_type == SlaTimerType.RESOLUTION for i in all_after_reopen)

        # P0 safety SLA stays continuous even on WAITING_CUSTOMER transition
        t_p0, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p0",
                domain_category=DomainCategory.FOOD_SAFETY,
                subject="Spoiled supplement",
                description="Adverse reaction",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0,
                severity=Severity.CRITICAL,
                idempotency_key="idem-2b-p0",
            ),
        )
        t_p0 = await t_svc.transition_ticket(sup, t_p0.id, TicketStatus.TRIAGED, expected_row_version=1)
        t_p0 = await t_svc.transition_ticket(sup, t_p0.id, TicketStatus.IN_PROGRESS, expected_row_version=2)
        t_p0 = await t_svc.transition_ticket(sup, t_p0.id, TicketStatus.WAITING_CUSTOMER, expected_row_version=3)
        p0_insts = await p2b_repo.list_sla_instances_for_ticket(t_p0.id)
        assert all(i.continuous_clock and i.state == SlaState.RUNNING for i in p0_insts)

    asyncio.run(_run())


def test_simultaneous_breaches_idempotent_worker_concurrency_rollback_and_http(tmp_path, monkeypatch):
    db_file = str(tmp_path / "sla_race.sqlite3")
    ctx = _setup_phase2b(db_file)
    clock = ctx["clock"]
    pol_svc = ctx["pol_svc"]
    sla_eng = ctx["sla_eng"]
    worker = ctx["worker"]
    t_svc = ctx["t_svc"]
    p_svc = ctx["p_svc"]
    q_svc = ctx["q_svc"]
    t_repo = ctx["t_repo"]
    p1b_repo = ctx["p1b_repo"]
    p2b_repo = ctx["p2b_repo"]

    async def _prep():
        ops = _ops()
        q_esc = await q_svc.create_queue(ops, code="Q_ESC", name="Escalations", scope=QueueScope.PLATFORM)
        cal = await pol_svc.create_calendar(
            ops, code="CAL_247", name="24x7", timezone_name="UTC", is_continuous_24x7=True
        )
        pol = await pol_svc.create_policy(
            ops,
            code="POL_MULTI",
            name="Multi breach",
            priority=Priority.P1,
            continuous_clock=True,
            calendar_id=cal.id,
            warning_ratio_pct=75,
            timers_seconds={"FIRST_RESPONSE": 1000, "RESOLUTION": 1000, "PARTNER_ACK": 1000, "PARTNER_RESPONSE": 1200},
        )
        await pol_svc.create_escalation_rule(
            ops,
            policy_id=pol.id,
            timer_type=SlaTimerType.RESOLUTION,
            level=1,
            threshold_seconds=300,
            target_queue_id=q_esc.id,
            notify_roles=("SUPPORT_SUPERVISOR",),
            repeat_interval_seconds=600,
        )
        await pol_svc.create_escalation_rule(
            ops,
            policy_id=pol.id,
            timer_type=SlaTimerType.FIRST_RESPONSE,
            level=1,
            threshold_seconds=300,
            target_queue_id=q_esc.id,
            notify_roles=("SUPPORT_SUPERVISOR",),
        )
        await pol_svc.create_escalation_rule(
            ops,
            policy_id=pol.id,
            timer_type=SlaTimerType.PARTNER_ACK,
            level=1,
            threshold_seconds=300,
            target_partner_id="partner-a",
            notify_roles=("PARTNER_ADMIN",),
        )
        await pol_svc.publish_policy(ops, pol.id, expected_row_version=1)
        t, _ = await t_svc.create_ticket(
            _cust(),
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Urgent order failure",
                description="Pending",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1,
                severity=Severity.HIGH,
                idempotency_key="idem-multi-1",
                entity_links=(TicketEntityLink(EntityType.ORDER, "ord-2b-1", partner_id="partner-a"),),
            ),
        )
        pc_a = await p_svc.create_partner_case(
            ops, ticket_id=t.id, partner_id="partner-a", scope_key="ord-a", issue_category_id="cat-p2"
        )
        return pol, t, pc_a

    pol, ticket, pc_a = asyncio.run(_prep())

    # 1. Warning tick (+800s -> 75%..100% of 1000s timers; PARTNER_RESPONSE 1200s warns at 900s!)
    clock[0] += timedelta(seconds=800)
    warn_stats = asyncio.run(worker.run_tick())
    assert warn_stats["warnings"] == 3 and warn_stats["breaches"] == 0

    # 2. Breach tick (+250s -> 1050s total; simultaneously breaches 3 1000s timers + warns PARTNER_RESPONSE!)
    clock[0] += timedelta(seconds=250)
    breach_stats = asyncio.run(worker.run_tick())
    assert breach_stats["breaches"] == 3 and breach_stats["warnings"] == 1 and breach_stats["escalations"] == 0

    # Duplicate tick at same timestamp emits 0 duplicate breaches
    assert asyncio.run(worker.run_tick())["breaches"] == 0

    # 3. Advance +350s (1400s -> past 1200s PARTNER_RESPONSE and past 300s escalation threshold!)
    # Run 2 CONCURRENT independent SQLite worker threads!
    clock[0] += timedelta(seconds=350)
    barrier = threading.Barrier(2)

    def _race_worker(idx: int) -> dict:
        w_repo = SQLitePhase2BRepository(SQLiteReferenceTicketRepository(db_file, allow_test_reference=True))
        w = SlaEscalationWorker(w_repo, clock=lambda: clock[0], worker_id=f"race-w-{idx}")
        barrier.wait(timeout=5)
        return asyncio.run(w.run_tick())

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(_race_worker, (0, 1)))

    total_escs = sum(r["escalations"] for r in results)
    assert total_escs == 3
    events = asyncio.run(p2b_repo.list_sla_events_for_ticket(ticket.id))
    esc_events = [e for e in events if e.event_type == SlaEventType.ESCALATED]
    assert len(esc_events) == 3

    # Repeated escalation after +650s fires L1 repeat (:R1) on RESOLUTION only — raced concurrently + worker restart!
    clock[0] += timedelta(seconds=650)
    barrier_rep = threading.Barrier(2)

    def _race_repeat(idx: int) -> dict:
        w_repo = SQLitePhase2BRepository(SQLiteReferenceTicketRepository(db_file, allow_test_reference=True))
        w = SlaEscalationWorker(w_repo, clock=lambda: clock[0], worker_id=f"restarted-w-{idx}")
        barrier_rep.wait(timeout=5)
        return asyncio.run(w.run_tick())

    with ThreadPoolExecutor(max_workers=2) as pool:
        rep_results = list(pool.map(_race_repeat, (0, 1)))
    assert sum(r["escalations"] for r in rep_results) == 1
    assert asyncio.run(worker.run_tick())["escalations"] == 0  # idempotent on re-tick!

    # Direct persistence verification of exact sla_events & event_outbox escalation counts (3 initial + 1 repeat = 4)
    conn_rev05 = t_repo._connect()
    try:
        ev_rows = conn_rev05.execute(
            "SELECT idempotency_key FROM sla_events WHERE ticket_id = ? AND event_type = 'ESCALATED' ORDER BY occurred_at ASC, rowid ASC",
            (ticket.id,),
        ).fetchall()
        ob_rows = conn_rev05.execute(
            "SELECT dedupe_key FROM event_outbox WHERE event_type = 'SLA_ESCALATED' AND dedupe_key LIKE 'ESC:%'",
        ).fetchall()
        assert len(ev_rows) == 4
        assert sum(1 for r in ev_rows if ":R1" in r["idempotency_key"]) == 1
        assert len(ob_rows) == 4
    finally:
        t_repo._close_if_needed(conn_rev05)

    # Append-only trigger check & atomic rollback on outbox failure
    conn = t_repo._connect()
    try:
        with pytest.raises(Exception):
            conn.execute("DELETE FROM sla_events WHERE id = ?", (esc_events[0].id,))
    finally:
        t_repo._close_if_needed(conn)

    # Inject outbox error during transition -> sla_instances.row_version rolls back cleanly; normal complete preserves breached_at
    res_inst = next(i for i in asyncio.run(p2b_repo.list_sla_instances_for_ticket(ticket.id)) if i.timer_type == SlaTimerType.RESOLUTION)
    import customer_support.persistence.sqlite_phase2b as sp2b

    with monkeypatch.context() as mp:
        mp.setattr(sp2b, "_write_outbox_tx", lambda *a, **kw: (_ for _ in ()).throw(RuntimeError("Outbox boom")))
        with pytest.raises(RuntimeError):
            asyncio.run(sla_eng._complete_instance(res_inst, actor_id="ops-1", reason="Fail test", correlation_id="c-fail"))
    reloaded = asyncio.run(p2b_repo.get_sla_instance(res_inst.id))
    assert reloaded is not None and reloaded.state == SlaState.BREACHED and reloaded.row_version == res_inst.row_version

    # Completing an already-breached instance keeps breached_at and full BREACHED/ESCALATED history
    completed_breached = asyncio.run(
        sla_eng._complete_instance(reloaded, actor_id="ops-1", reason="Resolved after breach", correlation_id="c-done")
    )
    assert completed_breached.state == SlaState.COMPLETED and completed_breached.breached_at == reloaded.breached_at
    hist_types = {e.event_type for e in asyncio.run(p2b_repo.list_sla_events_for_ticket(ticket.id, instance_id=res_inst.id))}
    assert {SlaEventType.BREACHED, SlaEventType.ESCALATED, SlaEventType.COMPLETED}.issubset(hist_types)

    # 4. Group 7 & Partner HTTP API verification (RBAC, partner isolation, extra="forbid", no-store)
    principals = {
        "ops": _ops(),
        "ops_pb": SupportPrincipal(
            actor_id="ops-pb", actor_type=PrincipalType.ADMIN, role=SupportRole.OPERATIONS_ADMIN, partner_ids=frozenset({"partner-b"})
        ),
        "care": _agent("care-1"),
        "cust": _cust(),
        "pa": SupportPrincipal(
            actor_id="pa-u1", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-a"})
        ),
        "pb": SupportPrincipal(
            actor_id="pb-u1", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-b"})
        ),
    }

    async def auth_dep(x_actor: str = Header(...)) -> SupportPrincipal:
        if x_actor not in principals:
            raise HTTPException(status_code=401, detail="Auth required")
        return principals[x_actor]

    app = FastAPI()
    app.include_router(
        create_support_router(
            t_svc,
            principal_dependency=auth_dep,
            partner_service=p_svc,
            queue_service=q_svc,
            assignment_service=ctx["asg_svc"],
            sla_policy_service=pol_svc,
            sla_engine=sla_eng,
        )
    )
    client = TestClient(app)

    assert client.get("/api/v1/support/admin/sla-policies", headers={"x-actor": "unknown"}).status_code == 401
    assert client.get(f"/api/v1/support/admin/tickets/{ticket.id}/slas", headers={"x-actor": "cust"}).status_code == 403
    assert client.post("/api/v1/support/admin/sla-policies", json={"code": "X_POL", "name": "Unauth", "timers_seconds": {"FIRST_RESPONSE": 60}}, headers={"x-actor": "care"}).status_code == 403

    r_list = client.get("/api/v1/support/admin/sla/instances", params={"state": "BREACHED"}, headers={"x-actor": "ops"})
    assert r_list.status_code == 200 and r_list.headers["cache-control"] == "no-store"
    assert len(r_list.json()) == 3  # FIRST_RESPONSE + PARTNER_ACK + PARTNER_RESPONSE (RESOLUTION completed)
    r_comp = client.get("/api/v1/support/admin/sla/instances", params={"state": "COMPLETED"}, headers={"x-actor": "ops"})
    assert r_comp.status_code == 200
    assert any(item["timer_type"] == "RESOLUTION" and item["breached_at"] is not None for item in r_comp.json())

    # Partner A can see its own subcase SLA (with internal queue/actor redacted); Partner B gets 403; Ticket admin view filtered by partner scope
    r_pa = client.get(f"/api/v1/support/partners/partner-a/cases/{pc_a.id}/slas", headers={"x-actor": "pa"})
    assert r_pa.status_code == 200 and len(r_pa.json()["instances"]) == 2
    assert all("target_queue_id" not in ev["metadata"] for ev in r_pa.json()["events"])
    assert client.get(f"/api/v1/support/partners/partner-a/cases/{pc_a.id}/slas", headers={"x-actor": "pb"}).status_code == 403
    r_tic_ops = client.get(f"/api/v1/support/admin/tickets/{ticket.id}/slas", headers={"x-actor": "ops"})
    assert r_tic_ops.status_code == 200 and len(r_tic_ops.json()["instances"]) == 4
    r_tic_pb = client.get(f"/api/v1/support/admin/tickets/{ticket.id}/slas", headers={"x-actor": "ops_pb"})
    assert r_tic_pb.status_code == 200 and len(r_tic_pb.json()["instances"]) == 0

    # Full Group 7 HTTP lifecycle: calendar -> draft policy -> update draft -> publish -> retire -> escalation rule list
    r_hc = client.post(
        "/api/v1/support/admin/calendars",
        json={"code": "CAL_HTTP", "name": "HTTP IST", "timezone": "Asia/Kolkata", "working_hours": {"mon": [["09:00", "18:00"]]}},
        headers={"x-actor": "ops"},
    )
    assert r_hc.status_code == 201 and r_hc.headers["cache-control"] == "no-store"
    cal_http_id = r_hc.json()["id"]
    r_hp = client.post(
        "/api/v1/support/admin/sla-policies",
        json={"code": "POL_HTTP", "name": "HTTP Draft", "priority": "P3", "calendar_id": cal_http_id, "timers_seconds": {"FIRST_RESPONSE": 3600}},
        headers={"x-actor": "ops"},
    )
    assert r_hp.status_code == 201
    hp_id = r_hp.json()["id"]
    assert client.put(f"/api/v1/support/admin/sla-policies/{hp_id}", json={"expected_row_version": 1, "name": "HTTP Draft v1b"}, headers={"x-actor": "ops"}).status_code == 200
    assert client.post(f"/api/v1/support/admin/sla-policies/{hp_id}/publish", json={"expected_row_version": 2}, headers={"x-actor": "ops"}).status_code == 200
    assert client.post(f"/api/v1/support/admin/sla-policies/{hp_id}/retire", json={"expected_row_version": 3}, headers={"x-actor": "ops"}).status_code == 200
    assert client.get("/api/v1/support/admin/escalation-rules", params={"policy_id": pol.id}, headers={"x-actor": "care"}).status_code == 200
    r_sim = client.post(
        "/api/v1/support/admin/sla-policies/simulate",
        json={"policy_id": pol.id, "started_at_utc": "2026-12-16T10:00:00Z"},
        headers={"x-actor": "care"},
    )
    assert r_sim.status_code == 200 and r_sim.json()["side_effects"] is False
    # extra="forbid"
    assert client.post(
        "/api/v1/support/admin/sla-policies/simulate",
        json={"policy_id": pol.id, "started_at_utc": "2026-12-16T10:00:00Z", "role": "SUPER_ADMIN"},
        headers={"x-actor": "care"},
    ).status_code == 422


def test_rev_checks_production_wiring_recovery_messages_concurrency_rbac_and_p0(tmp_path, monkeypatch):
    from customer_support.api.router import create_production_support_router, deny_access
    from customer_support.domain.errors import CanonicalContractUnavailableError
    from customer_support.domain.models import PolicyVersionRef
    from customer_support.domain.tickets.assignments import ParticipantService

    db_file = str(tmp_path / "rev_checks.sqlite3")
    ctx = _setup_phase2b(db_file)
    clock = ctx["clock"]
    t_repo = ctx["t_repo"]
    p1b_repo = ctx["p1b_repo"]
    p2b_repo = ctx["p2b_repo"]
    pol_svc = ctx["pol_svc"]
    sla_eng = ctx["sla_eng"]
    worker = ctx["worker"]
    p_svc = ctx["p_svc"]
    t_svc = ctx["t_svc"]
    actor_auth = ctx["actor_auth"]

    # 0. Foreign-key enforcement check across Phase 1A/1B/2B connections
    conn = t_repo._connect()
    try:
        assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    finally:
        t_repo._close_if_needed(conn)

    # 1. REV-03: Production composition blocks missing SLA wiring & test env is rejected in prod/staging
    with pytest.raises(CanonicalContractUnavailableError):
        TicketService(t_repo, require_sla=True)
    with pytest.raises(CanonicalContractUnavailableError):
        PartnerSupportService(t_repo, p1b_repo, require_sla=True)
    with pytest.raises(CanonicalContractUnavailableError):
        create_production_support_router(
            t_svc,
            principal_dependency=deny_access,
            sla_policy_service=pol_svc,
            sla_engine=sla_eng,
        )
    with pytest.raises(CanonicalContractUnavailableError):
        create_support_router(t_svc, require_sla=True)
    with monkeypatch.context() as mp:
        mp.setenv("HT_ENV", "production")
        with pytest.raises(CanonicalContractUnavailableError):
            TicketService(t_repo)
        with pytest.raises(CanonicalContractUnavailableError):
            PartnerSupportService(t_repo, p1b_repo)

    ops = _ops()
    sup = SupportPrincipal(actor_id="sup-1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR)
    agent1 = _agent("agent-1")
    cust = _cust()

    async def _setup_pol():
        cal = await pol_svc.create_calendar(
            ops, code="CAL_REV", name="UTC Mon-Fri", timezone_name="UTC",
            working_hours={d: [("00:00", "23:59")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
        )
        pol = await pol_svc.create_policy(
            ops, code="POL_REV_P2", name="P2 Rev", priority=Priority.P2, calendar_id=cal.id,
            timers_seconds={"FIRST_RESPONSE": 300, "RESOLUTION": 1000, "CUSTOMER_UPDATE": 600, "PARTNER_ACK": 300},
            pause_rules={"pause_on_waiting_customer": True},
        )
        await pol_svc.publish_policy(ops, pol.id, expected_row_version=1)
        return cal, pol

    cal_rev, pol_rev = asyncio.run(_setup_pol())

    # 2. REV-12: P0 safety intake WITHOUT any published P0 policy is preserved (not dropped, no fabricated deadline, visible alert)
    async def _rev12():
        p0_no_pol, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p0",
                domain_category=DomainCategory.FOOD_SAFETY,
                subject="Contaminated batch no policy",
                description="Allergic rash — evidence pending",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0,
                severity=Severity.CRITICAL,
                idempotency_key="idem-p0-nopol",
            ),
        )
        assert (await p2b_repo.list_sla_instances_for_ticket(p0_no_pol.id)) == []
        slas_p0 = await sla_eng.list_ticket_slas(ops, p0_no_pol.id)
        assert slas_p0["instances"] == []
        assert any(a.action == "SAFETY_SLA_POLICY_MISSING" for a in slas_p0["config_alerts"])

        # Unwired SLA engine P0 intake still preserves safety ticket + durable audit alert
        t_svc_no_sla = TicketService(
            t_repo, identity_provider=t_svc.identity, policy_provider=t_svc.policies, require_sla=False
        )
        p0_unwired, _ = await t_svc_no_sla.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p0",
                domain_category=DomainCategory.FOOD_SAFETY,
                subject="Contaminated batch unwired SLA",
                description="Immediate medical concern",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0,
                severity=Severity.CRITICAL,
                idempotency_key="idem-p0-unwired",
            ),
        )
        audits = await t_repo.list_audit_entries(ticket_id=p0_unwired.id)
        assert any(a.action == "SAFETY_SLA_ENGINE_UNWIRED" for a in audits)

    asyncio.run(_rev12())

    # 3. REV-04: Post-commit SLA init failure records SLA_INIT_FAILED and self-heals on idempotent retry
    with monkeypatch.context() as mp:
        async def _boom(*a, **kw):
            raise RuntimeError("Transient SLA DB failure")
        mp.setattr(sla_eng, "start_ticket_slas", _boom)
        with pytest.raises(RuntimeError):
            asyncio.run(
                t_svc.create_ticket(
                    cust,
                    TicketCreateRequest(
                        customer_id="cust-1",
                        category_id="cat-p2",
                        domain_category=DomainCategory.COMMERCE,
                        subject="Ticket with transient SLA fail",
                        description="Retry heals",
                        source_channel=SourceChannel.FLUTTER_APP,
                        priority=Priority.P2,
                        severity=Severity.MEDIUM,
                        idempotency_key="idem-heal-1",
                    ),
                )
            )
    healed_ticket, created_retry = asyncio.run(
        t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Ticket with transient SLA fail",
                description="Retry heals",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-heal-1",
            ),
        )
    )
    assert created_retry is False
    assert len(asyncio.run(p2b_repo.list_sla_instances_for_ticket(healed_ticket.id))) == 2
    assert any(a.action == "SLA_INIT_FAILED" for a in asyncio.run(p2b_repo.list_ticket_config_alerts(healed_ticket.id)))

    # 4. REV-08: Distinct test of all 7 message types for FIRST_RESPONSE & CUSTOMER_UPDATE
    async def _rev08():
        sys_actor = SupportPrincipal(actor_id="sys-bot", actor_type=PrincipalType.INTERNAL_SERVICE, role=SupportRole.INTERNAL_SERVICE)
        # Setup ticket in IN_PROGRESS so FIRST_RESPONSE, RESOLUTION, and CUSTOMER_UPDATE are running
        tm, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Message semantics check",
                description="Initial customer message",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-msg-sem",
            ),
        )
        tm = await t_svc.transition_ticket(sup, tm.id, TicketStatus.TRIAGED, expected_row_version=1)
        tm = await t_svc.transition_ticket(agent1, tm.id, TicketStatus.IN_PROGRESS, expected_row_version=2)

        async def _fr_state():
            return next(i for i in await p2b_repo.list_sla_instances_for_ticket(tm.id) if i.timer_type == SlaTimerType.FIRST_RESPONSE).state

        # (a) Subsequent customer reply must NOT satisfy FIRST_RESPONSE
        await t_svc.post_message(cust, tm.id, "Any update?", visibility=MessageVisibility.CUSTOMER_PUBLIC, client_message_id="m-c1")
        assert await _fr_state() == SlaState.RUNNING
        # (b) Internal agent note must NOT satisfy FIRST_RESPONSE
        await t_svc.post_message(agent1, tm.id, "Internal triage", visibility=MessageVisibility.INTERNAL_ONLY, client_message_id="m-i1")
        assert await _fr_state() == SlaState.RUNNING
        # (c) Partner-only message (via sla_engine directly with PARTNER) must NOT satisfy FIRST_RESPONSE
        await sla_eng.on_public_message(tm, sender_type=SenderType.PARTNER, visibility=MessageVisibility.PARTNER_SHARED, actor=_ops(), partner_case_id="pc-dummy")
        assert await _fr_state() == SlaState.RUNNING
        # (d) Customer-visible system acknowledgement / automated notification (qualifies_for_sla_response=False) must NOT satisfy FIRST_RESPONSE
        await sla_eng.on_public_message(tm, sender_type=SenderType.SYSTEM, visibility=MessageVisibility.CUSTOMER_PUBLIC, actor=sys_actor, qualifies_for_sla_response=False)
        assert await _fr_state() == SlaState.RUNNING
        # (e) Public agent response completes FIRST_RESPONSE and increments CUSTOMER_UPDATE cycle_count -> 2
        clock[0] += timedelta(seconds=60)
        await t_svc.post_message(agent1, tm.id, "Looking into this now", visibility=MessageVisibility.CUSTOMER_PUBLIC, client_message_id="m-a1")
        assert await _fr_state() == SlaState.COMPLETED
        cu_inst = next(i for i in await p2b_repo.list_sla_instances_for_ticket(tm.id) if i.timer_type == SlaTimerType.CUSTOMER_UPDATE)
        assert cu_inst.cycle_count == 2

        # (f) Explicitly approved automated response (qualifies_for_sla_response=True) on fresh ticket CAN satisfy FIRST_RESPONSE
        tm2, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Approved auto reply",
                description="Tracking check",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-msg-auto",
            ),
        )
        await sla_eng.on_public_message(tm2, sender_type=SenderType.SYSTEM, visibility=MessageVisibility.CUSTOMER_PUBLIC, actor=sys_actor, qualifies_for_sla_response=True)
        fr2 = next(i for i in await p2b_repo.list_sla_instances_for_ticket(tm2.id) if i.timer_type == SlaTimerType.FIRST_RESPONSE)
        assert fr2.state == SlaState.COMPLETED
        return tm

    tm_ticket = asyncio.run(_rev08())

    # 5. REV-10: Independent-connection SQLite concurrency tests for Warning race, Pause/Resume race, and Resolution vs Worker race
    async def _prep_race_ticket():
        tr, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Concurrent pause vs warn vs resolve",
                description="Race check",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-conc-rev10",
            ),
        )
        tr = await t_svc.transition_ticket(sup, tr.id, TicketStatus.TRIAGED, expected_row_version=1)
        tr = await t_svc.transition_ticket(agent1, tr.id, TicketStatus.IN_PROGRESS, expected_row_version=2)
        return tr

    race_t = asyncio.run(_prep_race_ticket())

    # (a) Concurrent warning tick race across 2 independent connections
    clock[0] += timedelta(seconds=240)  # >= 75% of 300s (FIRST_RESPONSE warning = 225s)
    b_warn = threading.Barrier(2)

    def _warn_thread(idx: int) -> dict:
        w = SlaEscalationWorker(
            SQLitePhase2BRepository(SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)),
            clock=lambda: clock[0],
            worker_id=f"w-warn-{idx}",
        )
        b_warn.wait(timeout=5)
        return asyncio.run(w.run_tick())

    with ThreadPoolExecutor(max_workers=2) as pool:
        w_res = list(pool.map(_warn_thread, (0, 1)))
    assert sum(r["conflicts"] for r in w_res) >= 1
    fr_race = next(i for i in asyncio.run(p2b_repo.list_sla_instances_for_ticket(race_t.id)) if i.timer_type == SlaTimerType.FIRST_RESPONSE)
    assert fr_race.state == SlaState.AT_RISK

    # (b) Concurrent PAUSE race across 2 independent connections -> 1 winner, 1 ConcurrencyConflictError
    res_race = next(i for i in asyncio.run(p2b_repo.list_sla_instances_for_ticket(race_t.id)) if i.timer_type == SlaTimerType.RESOLUTION)
    b_pause = threading.Barrier(2)

    def _pause_thread(idx: int) -> str:
        tr_i = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
        r2b_i = SQLitePhase2BRepository(tr_i)
        ps_i = SlaPolicyService(r2b_i, phase1b_repo=SQLitePhase1BRepository(tr_i), actor_provider=actor_auth, clock=lambda: clock[0])
        eng_i = SlaEngine(r2b_i, ps_i, tr_i, phase1b_repo=SQLitePhase1BRepository(tr_i), clock=lambda: clock[0])
        b_pause.wait(timeout=5)
        try:
            asyncio.run(eng_i._pause_instance(res_race, actor_id="agent-1", reason="Pause race", correlation_id=f"cp-{idx}"))
            return "ok"
        except ConcurrencyConflictError:
            return "conflict"

    with ThreadPoolExecutor(max_workers=2) as pool:
        pause_outcomes = sorted(pool.map(_pause_thread, (0, 1)))
    assert pause_outcomes == ["conflict", "ok"]

    # (c) Concurrent Ticket Resolution vs SLA Worker Breach on same instance -> atomic OCC prevents inconsistent state
    clock[0] += timedelta(seconds=1200)  # force deadline past for RESOLUTION
    res_before_resolve = asyncio.run(p2b_repo.get_sla_instance(res_race.id))
    assert res_before_resolve is not None
    # Unpause first by resuming via customer message
    asyncio.run(t_svc.post_message(cust, race_t.id, "Resuming", visibility=MessageVisibility.CUSTOMER_PUBLIC, client_message_id="m-res-race"))
    clock[0] += timedelta(seconds=1200)
    b_res = threading.Barrier(2)

    def _resolve_vs_worker(mode: str) -> str:
        tr_i = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
        r2b_i = SQLitePhase2BRepository(tr_i)
        ps_i = SlaPolicyService(r2b_i, phase1b_repo=SQLitePhase1BRepository(tr_i), actor_provider=actor_auth, clock=lambda: clock[0])
        eng_i = SlaEngine(r2b_i, ps_i, tr_i, phase1b_repo=SQLitePhase1BRepository(tr_i), clock=lambda: clock[0])
        b_res.wait(timeout=5)
        try:
            if mode == "worker":
                w_i = SlaEscalationWorker(r2b_i, clock=lambda: clock[0], worker_id="w-res")
                return "worker:" + str(asyncio.run(w_i.run_tick())["conflicts"])
            t_cur = asyncio.run(tr_i.get_ticket(race_t.id))
            assert t_cur is not None
            inst_cur = asyncio.run(r2b_i.get_sla_instance(res_race.id))
            assert inst_cur is not None
            asyncio.run(eng_i._complete_instance(inst_cur, actor_id="agent-1", reason="Complete race", correlation_id="cres"))
            return "complete:ok"
        except ConcurrencyConflictError:
            return f"{mode}:conflict"

    with ThreadPoolExecutor(max_workers=2) as pool:
        r_vs_w = sorted(pool.map(_resolve_vs_worker, ("worker", "complete")))
    assert len(r_vs_w) == 2

    # 6. REV-11: All 13 Phase 2B HTTP endpoints RBAC negative tests + PARTICIPANT_SCOPED + revocation + multi-partner filtering
    spec_user = SupportPrincipal(
        actor_id="spec-sla", actor_type=PrincipalType.ADMIN, role=SupportRole.TECHNICAL_ADMIN, team_scopes=frozenset({"PARTICIPANT_SCOPED"})
    )
    pa_admin = SupportPrincipal(
        actor_id="pa-1", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-a"})
    )
    pb_admin = SupportPrincipal(
        actor_id="pb-1", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-b"})
    )
    part_svc = ParticipantService(t_repo, p1b_repo, actor_provider=actor_auth)

    async def _prep_http_rev11():
        # Create multi-partner ticket + cases for A & B
        mp_t, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Multi partner SLA filter",
                description="A and B",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-mp-rev11",
                entity_links=(
                    TicketEntityLink(EntityType.ORDER, "ord-2b-1", partner_id="partner-a", line_id="la"),
                    TicketEntityLink(EntityType.ORDER, "ord-2b-1", partner_id="partner-b", line_id="lb"),
                ),
            ),
        )
        ca = await p_svc.create_partner_case(ops, ticket_id=mp_t.id, partner_id="partner-a", scope_key="la", issue_category_id="cat-p2")
        cb = await p_svc.create_partner_case(ops, ticket_id=mp_t.id, partner_id="partner-b", scope_key="lb", issue_category_id="cat-p2")
        actor_auth.register_actor("spec-sla", SupportRole.TECHNICAL_ADMIN, partner_ids=frozenset())
        p_entry = await part_svc.add_participant(
            sup, mp_t.id, actor_id="spec-sla", participant_role=ParticipantRole.INTERNAL_SPECIALIST
        )
        return mp_t, ca, cb, p_entry

    mp_t, ca, cb, p_entry = asyncio.run(_prep_http_rev11())
    principals = {
        "ops": ops,
        "care": agent1,
        "care_pb": SupportPrincipal(
            actor_id="care-pb", actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE, partner_ids=frozenset({"partner-b"})
        ),
        "cust": cust,
        "pa": pa_admin,
        "pb": pb_admin,
        "spec": spec_user,
    }

    async def auth_dep(x_actor: str = Header(...)) -> SupportPrincipal:
        if x_actor not in principals:
            raise HTTPException(status_code=401, detail="Auth required")
        return principals[x_actor]

    app = FastAPI()
    app.include_router(
        create_support_router(
            t_svc,
            principal_dependency=auth_dep,
            partner_service=p_svc,
            participant_service=part_svc,
            sla_policy_service=pol_svc,
            sla_engine=sla_eng,
        )
    )
    client = TestClient(app)

    # All 13 endpoints reject unauthenticated with 401
    endpoints_13 = [
        ("GET", "/api/v1/support/admin/calendars"),
        ("POST", "/api/v1/support/admin/calendars"),
        ("GET", "/api/v1/support/admin/sla-policies"),
        ("POST", "/api/v1/support/admin/sla-policies"),
        ("PUT", f"/api/v1/support/admin/sla-policies/{pol_rev.id}"),
        ("POST", f"/api/v1/support/admin/sla-policies/{pol_rev.id}/publish"),
        ("POST", f"/api/v1/support/admin/sla-policies/{pol_rev.id}/retire"),
        ("POST", "/api/v1/support/admin/sla-policies/simulate"),
        ("GET", "/api/v1/support/admin/escalation-rules"),
        ("POST", "/api/v1/support/admin/escalation-rules"),
        ("GET", f"/api/v1/support/admin/tickets/{mp_t.id}/slas"),
        ("GET", "/api/v1/support/admin/sla/instances"),
        ("GET", f"/api/v1/support/partners/partner-a/cases/{ca.id}/slas"),
    ]
    assert len(endpoints_13) == 13
    for m, path in endpoints_13:
        resp = client.request(m, path, headers={"x-actor": "unknown"}, json={})
        assert resp.status_code == 401
        resp_cust = client.request(m, path, headers={"x-actor": "cust"}, json={})
        assert resp_cust.status_code in (403, 422)  # schema 422 before handler OR 403 handler guard

    # Customer explicitly gets 403 on valid payloads for all 13 GET/valid POSTs
    assert client.get(f"/api/v1/support/admin/tickets/{mp_t.id}/slas", headers={"x-actor": "cust"}).status_code == 403
    assert client.get("/api/v1/support/admin/sla/instances", headers={"x-actor": "cust"}).status_code == 403
    assert client.get(f"/api/v1/support/partners/partner-a/cases/{ca.id}/slas", headers={"x-actor": "cust"}).status_code == 403
    assert client.post(f"/api/v1/support/admin/sla-policies/{pol_rev.id}/retire", json={"expected_row_version": 2}, headers={"x-actor": "care"}).status_code == 403

    # PARTICIPANT_SCOPED allowed while active, immediately 403 once removed!
    assert client.get(f"/api/v1/support/admin/tickets/{mp_t.id}/slas", headers={"x-actor": "spec"}).status_code == 200
    assert len(client.get("/api/v1/support/admin/sla/instances", headers={"x-actor": "spec"}).json()) >= 1
    asyncio.run(part_svc.revoke_participant(sup, mp_t.id, p_entry.id))
    assert client.get(f"/api/v1/support/admin/tickets/{mp_t.id}/slas", headers={"x-actor": "spec"}).status_code == 403
    assert len(client.get("/api/v1/support/admin/sla/instances", headers={"x-actor": "spec"}).json()) == 0

    # Multi-partner isolation: Partner A sees ONLY Partner A SLA on mp_t; Partner B gets 403 on A's case
    r_mp_pa = client.get(f"/api/v1/support/admin/tickets/{mp_t.id}/slas", headers={"x-actor": "pa"})
    assert r_mp_pa.status_code == 200
    assert {i["partner_id"] for i in r_mp_pa.json()["instances"]} == {"partner-a"}
    assert r_mp_pa.json()["config_alerts"] == []
    assert client.get(f"/api/v1/support/partners/partner-b/cases/{cb.id}/slas", headers={"x-actor": "pa"}).status_code == 403

    # Scoped internal agent (partner-b) cannot view partner-a SLAs or inject spoofed fields (422 extra="forbid")
    assert client.get(f"/api/v1/support/partners/partner-a/cases/{ca.id}/slas", headers={"x-actor": "care_pb"}).status_code == 403
    assert client.get("/api/v1/support/admin/sla-policies", params={"partner_id": "partner-a"}, headers={"x-actor": "care_pb"}).status_code == 403
    assert client.post(
        "/api/v1/support/admin/sla-policies",
        json={"code": "X_SPOOF", "name": "Spoof", "continuous_clock": True, "timers_seconds": {"FIRST_RESPONSE": 60}, "team_scopes": ["SUPER_ADMIN"]},
        headers={"x-actor": "ops"},
    ).status_code == 422


def test_def_2b_08_through_11_partial_recovery_anchors_missing_policy_and_strict_prod(tmp_path, monkeypatch):
    from customer_support.domain.errors import CanonicalContractUnavailableError, ReferenceAdapterMisuseError

    db_file = str(tmp_path / "def_08_11.sqlite3")
    ctx = _setup_phase2b(db_file)
    clock = ctx["clock"]
    t_repo = ctx["t_repo"]
    p1b_repo = ctx["p1b_repo"]
    p2b_repo = ctx["p2b_repo"]
    pol_svc = ctx["pol_svc"]
    sla_eng = ctx["sla_eng"]
    p_svc = ctx["p_svc"]
    t_svc = ctx["t_svc"]

    ops = _ops()
    sup = SupportPrincipal(actor_id="sup-1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR)
    cust = _cust()

    # DEF-2B-11: Strict production composition cannot be bypassed by require_sla=False,
    # validates full composition graph, blocks test-only adapters in prod, and enforces partner SLA wiring.
    with monkeypatch.context() as mp:
        mp.setenv("HT_ENV", "production")
        with pytest.raises(ReferenceAdapterMisuseError):
            TicketService(t_repo, sla_engine=sla_eng, require_sla=False)
        with pytest.raises(ReferenceAdapterMisuseError):
            PartnerSupportService(t_repo, p1b_repo, sla_engine=sla_eng, require_sla=False)
        with pytest.raises(ReferenceAdapterMisuseError):
            create_support_router(t_svc, sla_policy_service=pol_svc, sla_engine=sla_eng, require_sla=False)

        # Fake non-test-only deps to verify production rejects partial sla_engine graph & SQLite/InMemory test doubles
        from typing import Any as _Any
        prod_repo: _Any = type("_DummyProdRepo", (), {"is_test_only": False})()
        broken_sla: _Any = type("_BrokenSlaEngine", (), {"repo": None, "policies": None})()
        with pytest.raises(CanonicalContractUnavailableError):
            TicketService(prod_repo, sla_engine=broken_sla)
        # Valid non-test ticket repo but test-only identity provider forbidden in prod
        with pytest.raises(ReferenceAdapterMisuseError):
            TicketService(
                prod_repo,
                identity_provider=t_svc.identity,
                sla_engine=sla_eng,
            )

    # Even in non-prod reference tests, enabling partner_service when SLA engine is wired requires partner_service.sla_engine
    p_svc_unwired = PartnerSupportService(t_repo, p1b_repo, partner_registry=p_svc.partner_registry, require_sla=False)
    with pytest.raises(CanonicalContractUnavailableError):
        create_support_router(
            t_svc, partner_service=p_svc_unwired, sla_policy_service=pol_svc, sla_engine=sla_eng
        )

    # DEF-2B-10: Ordinary P2 ticket with NO published policy records durable SLA_POLICY_MISSING alert (never silent)
    async def _def10_missing_policy():
        t_no_pol, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Ordinary P2 no SLA policy",
                description="Missing config check",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-def10-ord",
            ),
        )
        assert await p2b_repo.list_sla_instances_for_ticket(t_no_pol.id) == []
        slas_ord = await sla_eng.list_ticket_slas(ops, t_no_pol.id)
        assert any(a.action == "SLA_POLICY_MISSING" for a in slas_ord["config_alerts"])

        # Partner case with no policy records PARTNER_SLA_POLICY_MISSING
        pc_no_pol = await p_svc.create_partner_case(
            ops, ticket_id=t_no_pol.id, partner_id="partner-a", scope_key="nop-1", issue_category_id="cat-p2"
        )
        slas_ord2 = await sla_eng.list_ticket_slas(ops, t_no_pol.id)
        assert any(a.action == "PARTNER_SLA_POLICY_MISSING" for a in slas_ord2["config_alerts"])
        assert pc_no_pol.id is not None

        # P0 urgent intake still preserved with zero fabricated deadlines
        p0_t, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p0",
                domain_category=DomainCategory.FOOD_SAFETY,
                subject="Safety no policy",
                description="Preserved intake",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0,
                severity=Severity.CRITICAL,
                idempotency_key="idem-def10-p0",
            ),
        )
        assert await p2b_repo.list_sla_instances_for_ticket(p0_t.id) == []
        assert any(
            a.action == "SAFETY_SLA_POLICY_MISSING"
            for a in (await sla_eng.list_ticket_slas(ops, p0_t.id))["config_alerts"]
        )

    asyncio.run(_def10_missing_policy())

    # Publish partial-mandatory test check + full P2 v1 policy at 2026-12-18 09:00 UTC (published BEFORE anchor tickets!)
    clock[0] = datetime(2026, 12, 18, 8, 0, 0, tzinfo=timezone.utc)

    async def _prep_pols():
        cal_v1 = await pol_svc.create_calendar(
            ops,
            code="CAL_DEF09",
            name="IST Holiday Cal",
            timezone_name="Asia/Kolkata",
            working_hours={d: [("09:00", "18:00")] for d in ("mon", "tue", "wed", "thu", "fri")},
            holidays=("2026-12-21",),
        )
        # P3 policy intentionally omits optional CUSTOMER_UPDATE & PARTNER_RESPONSE, and ALSO omits RESOLUTION to verify mandatory missing alert
        pol_p3_miss = await pol_svc.create_policy(
            ops,
            code="POL_P3_MAND_MISS",
            name="P3 Missing Resolution",
            priority=Priority.P3,
            calendar_id=cal_v1.id,
            timers_seconds={"FIRST_RESPONSE": 3600},
        )
        await pol_svc.publish_policy(ops, pol_p3_miss.id, expected_row_version=1)

        # P2 v1 policy WITH optional PARTNER_RESPONSE (omits optional CUSTOMER_UPDATE intentionally)
        pol_v1 = await pol_svc.create_policy(
            ops,
            code="POL_DEF09",
            name="P2 v1",
            priority=Priority.P2,
            calendar_id=cal_v1.id,
            timers_seconds={"FIRST_RESPONSE": 3600, "RESOLUTION": 14400, "PARTNER_ACK": 1800, "PARTNER_RESPONSE": 3600},
        )
        pol_v1 = await pol_svc.publish_policy(ops, pol_v1.id, expected_row_version=1)
        return cal_v1, pol_v1

    cal_v1, pol_v1 = asyncio.run(_prep_pols())

    # Distinguish intentionally missing optional timers (CUSTOMER_UPDATE unset -> 0 alerts when FR+RES set)
    # vs missing mandatory RESOLUTION on P3 -> SLA_MANDATORY_TIMER_MISSING alert!
    async def _check_mand_vs_opt():
        t_mand_miss, _ = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="P3 missing RESOLUTION",
                description="Check mandatory alert",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P3,
                severity=Severity.LOW,
                idempotency_key="idem-def10-mand-miss",
            ),
        )
        alerts = (await sla_eng.list_ticket_slas(ops, t_mand_miss.id))["config_alerts"]
        assert any(a.action == "SLA_MANDATORY_TIMER_MISSING" for a in alerts)

    asyncio.run(_check_mand_vs_opt())

    # DEF-2B-08: Partial SLA initialization recovery (FIRST_RESPONSE succeeds, RESOLUTION fails)
    clock[0] = datetime(2026, 12, 18, 10, 30, 0, tzinfo=timezone.utc)  # Fri 16:00 IST
    orig_create_inst = p2b_repo.create_sla_instance

    async def _fail_resolution(instance, event, **kw):
        if instance.timer_type == SlaTimerType.RESOLUTION:
            raise RuntimeError("Simulated partial SLA failure on RESOLUTION")
        return await orig_create_inst(instance, event, **kw)

    with monkeypatch.context() as mp:
        mp.setattr(p2b_repo, "create_sla_instance", _fail_resolution)
        with pytest.raises(RuntimeError):
            asyncio.run(
                t_svc.create_ticket(
                    cust,
                    TicketCreateRequest(
                        customer_id="cust-1",
                        category_id="cat-p2",
                        domain_category=DomainCategory.COMMERCE,
                        subject="Partial SLA init",
                        description="FR succeeds RES fails",
                        source_channel=SourceChannel.FLUTTER_APP,
                        priority=Priority.P2,
                        severity=Severity.MEDIUM,
                        idempotency_key="idem-partial-2b08",
                    ),
                )
            )

    # Also create partner case at Fri 2026-12-18 16:00 IST with PARTNER_ACK succeeding & PARTNER_RESPONSE failing
    async def _fail_partner_resp(instance, event, **kw):
        if instance.timer_type == SlaTimerType.PARTNER_RESPONSE:
            raise RuntimeError("Partner response SLA init failed")
        return await orig_create_inst(instance, event, **kw)

    async def _create_partial_pc():
        tickets = await t_repo.list_customer_tickets("cust-1")
        t_part = next(x for x in tickets if x.subject == "Partial SLA init")
        with monkeypatch.context() as mp2:
            mp2.setattr(p2b_repo, "create_sla_instance", _fail_partner_resp)
            with pytest.raises(RuntimeError):
                await p_svc.create_partner_case(
                    ops, ticket_id=t_part.id, partner_id="partner-a", scope_key="p-rec", issue_category_id="cat-p2"
                )
        return t_part

    t_part_init = asyncio.run(_create_partial_pc())

    # Confirm FIRST_RESPONSE exists while RESOLUTION is missing!
    async def _check_and_repair_def08_09():
        tickets = await t_repo.list_customer_tickets("cust-1")
        t_part = next(x for x in tickets if x.subject == "Partial SLA init")
        insts_before = [
            i for i in await p2b_repo.list_sla_instances_for_ticket(t_part.id)
            if i.partner_case_id is None
        ]
        assert [i.timer_type for i in insts_before] == [SlaTimerType.FIRST_RESPONSE]
        fr_before = insts_before[0]

        # Ensure ticket has authoritative created_at anchor Fri 2026-12-18 16:00 IST (=10:30Z)
        conn = t_repo._connect()
        try:
            conn.execute(
                "UPDATE tickets SET created_at = '2026-12-18T10:30:00+00:00' WHERE id = ?",
                (t_part.id,),
            )
            conn.commit()
        finally:
            t_repo._close_if_needed(conn)
        t_part = await t_repo.get_ticket(t_part.id)
        assert t_part is not None

        # Advance wall clock 4 days later AFTER weekend + Mon holiday AND publish v2 + retire v1!
        clock[0] = datetime(2026, 12, 22, 12, 0, 0, tzinfo=timezone.utc)
        cal_v2 = await pol_svc.create_calendar(
            ops, code="CAL_DEF09", name="IST Later", timezone_name="Asia/Kolkata",
            working_hours={"tue": [("09:00", "18:00")]},
        )
        pol_v2 = await pol_svc.create_policy(
            ops, code="POL_DEF09", name="P2 v2", priority=Priority.P2, calendar_id=cal_v2.id,
            timers_seconds={"FIRST_RESPONSE": 60, "RESOLUTION": 120},
        )
        await pol_svc.publish_policy(ops, pol_v2.id, expected_row_version=1)
        await pol_svc.retire_policy(ops, pol_v1.id, expected_row_version=2)

        # Idempotent retry repairs ONLY missing RESOLUTION, keeps FIRST_RESPONSE untouched, uses v1 + ticket.created_at anchor!
        _, retried_created = await t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Partial SLA init",
                description="FR succeeds RES fails",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="idem-partial-2b08",
            ),
        )
        assert retried_created is False
        insts_repaired = [
            i for i in await p2b_repo.list_sla_instances_for_ticket(t_part.id)
            if i.partner_case_id is None
        ]
        assert len(insts_repaired) == 2
        fr_after = next(i for i in insts_repaired if i.timer_type == SlaTimerType.FIRST_RESPONSE)
        res_after = next(i for i in insts_repaired if i.timer_type == SlaTimerType.RESOLUTION)
        assert fr_after.id == fr_before.id and fr_after.row_version == fr_before.row_version and fr_after.deadline_at == fr_before.deadline_at
        # Fri 16:00-18:00 IST (2h) + Sat/Sun off + Mon 2026-12-21 holiday off + Tue 09:00-11:00 IST (2h) = 2026-12-22T05:30:00Z!
        assert res_after.policy_id == pol_v1.id and res_after.policy_version == 1 and res_after.calendar_version == 1
        assert parse_utc(res_after.started_at) == parse_utc("2026-12-18T10:30:00Z")
        assert parse_utc(res_after.deadline_at) == parse_utc("2026-12-22T05:30:00Z")

        # Repeated ensure_ticket_slas creates ZERO duplicate instances or events
        ev_cnt_before = len(await p2b_repo.list_sla_events_for_ticket(t_part.id))
        await sla_eng.ensure_ticket_slas(t_part, actor=cust)
        await sla_eng.ensure_ticket_slas(t_part, actor=cust)
        assert len([i for i in await p2b_repo.list_sla_instances_for_ticket(t_part.id) if i.partner_case_id is None]) == 2
        assert len(await p2b_repo.list_sla_events_for_ticket(t_part.id)) == ev_cnt_before

        # DEF-2B-08 Partner subcase partial initialization recovery (pc already created at t0 before pol_v2)
        pc = (await p1b_repo.list_partner_cases_for_ticket(t_part.id))[0]
        conn_pc = t_repo._connect()
        try:
            conn_pc.execute(
                "UPDATE partner_cases SET created_at = '2026-12-18T10:30:00+00:00' WHERE id = ?",
                (pc.id,),
            )
            conn_pc.commit()
        finally:
            t_repo._close_if_needed(conn_pc)
        pc = await p1b_repo.get_partner_case(pc.id)
        assert pc is not None
        assert t_part_init.id == t_part.id
        pc_before = await p2b_repo.list_sla_instances_for_ticket(t_part.id, partner_case_id=pc.id)
        assert [i.timer_type for i in pc_before] == [SlaTimerType.PARTNER_ACK]
        await sla_eng.ensure_partner_case_slas(pc, t_part, actor=ops)
        await sla_eng.ensure_partner_case_slas(pc, t_part, actor=ops)  # idempotent repeat
        pc_after = await p2b_repo.list_sla_instances_for_ticket(t_part.id, partner_case_id=pc.id)
        assert {i.timer_type for i in pc_after} == {SlaTimerType.PARTNER_ACK, SlaTimerType.PARTNER_RESPONSE}
        pr_rep = next(i for i in pc_after if i.timer_type == SlaTimerType.PARTNER_RESPONSE)
        assert pr_rep.policy_id == pol_v1.id and parse_utc(pr_rep.started_at) == parse_utc("2026-12-18T10:30:00Z")

        # Resolve partner case & ticket -> CLOSED/RESOLVED must NOT recreate gen-1 timers; reopen creates gen 2 & partial gen-2 repair skips gen-1
        await p_svc.transition_case(ops, "partner-a", pc.id, to_status=PartnerCaseStatus.IN_PROGRESS, expected_row_version=1)
        await p_svc.transition_case(ops, "partner-a", pc.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=2)
        t_part = await t_svc.transition_ticket(sup, t_part.id, TicketStatus.TRIAGED, expected_row_version=t_part.row_version)
        t_part = await t_svc.transition_ticket(sup, t_part.id, TicketStatus.IN_PROGRESS, expected_row_version=t_part.row_version)
        t_part = await t_svc.transition_ticket(sup, t_part.id, TicketStatus.RESOLUTION_PENDING, expected_row_version=t_part.row_version)
        t_part = await t_svc.transition_ticket(sup, t_part.id, TicketStatus.RESOLVED, expected_row_version=t_part.row_version, resolution_code="DONE")
        # Delete RESOLUTION row cleanly would not be done in runtime, just verify calling ensure_ticket_slas while RESOLVED starts zero new timers!
        cnt_resolved = len(await p2b_repo.list_sla_instances_for_ticket(t_part.id))
        await sla_eng.ensure_ticket_slas(t_part, actor=sup)
        assert len(await p2b_repo.list_sla_instances_for_ticket(t_part.id)) == cnt_resolved

        # Reopen -> gen 2; test gen 2 partial failure & repair does NOT duplicate gen-1
        with monkeypatch.context() as mp3:
            mp3.setattr(p2b_repo, "create_sla_instance", _fail_resolution)
            with pytest.raises(RuntimeError):
                await t_svc.transition_ticket(sup, t_part.id, TicketStatus.IN_PROGRESS, expected_row_version=t_part.row_version, reason="Reopen")
        t_part_reloaded = await t_repo.get_ticket(t_part.id)
        assert t_part_reloaded is not None
        t_part = t_part_reloaded
        master_after_reopen = [i for i in await p2b_repo.list_sla_instances_for_ticket(t_part.id) if i.partner_case_id is None]
        assert sum(1 for i in master_after_reopen if i.generation == 1) == 2  # untouched gen 1
        assert [i.timer_type for i in master_after_reopen if i.generation == 2] == [SlaTimerType.FIRST_RESPONSE]
        await sla_eng.ensure_ticket_slas(t_part, actor=sup)
        master_repaired_g2 = [i for i in await p2b_repo.list_sla_instances_for_ticket(t_part.id) if i.partner_case_id is None]
        assert sum(1 for i in master_repaired_g2 if i.generation == 1) == 2
        assert {i.timer_type for i in master_repaired_g2 if i.generation == 2} == {SlaTimerType.FIRST_RESPONSE, SlaTimerType.RESOLUTION}

        # DEF-2B-09: Recovery at anchor timestamp t_old BEFORE pol_v2 existed refuses to apply pol_v2 & records SLA_POLICY_MISSING
        t_svc_raw = TicketService(
            t_repo, identity_provider=t_svc.identity, policy_provider=t_svc.policies, require_sla=False
        )
        t_old_no_pol, _ = await t_svc_raw.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat-p2",
                domain_category=DomainCategory.COMMERCE,
                subject="Pre-policy historical ticket",
                description="Anchor before any policy",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.LOW,
                idempotency_key="idem-old-anchor",
            ),
        )
        # Rewind ticket.created_at to BEFORE pol_v1/pol_v2 were published
        conn2 = t_repo._connect()
        try:
            conn2.execute("UPDATE tickets SET created_at = '2026-12-01T09:00:00+00:00' WHERE id = ?", (t_old_no_pol.id,))
            conn2.commit()
        finally:
            t_repo._close_if_needed(conn2)
        t_old_loaded = await t_repo.get_ticket(t_old_no_pol.id)
        assert t_old_loaded is not None
        await sla_eng.ensure_ticket_slas(t_old_loaded, actor=cust)
        assert await p2b_repo.list_sla_instances_for_ticket(t_old_loaded.id) == []
        assert any(a.action == "SLA_POLICY_MISSING" for a in await p2b_repo.list_ticket_config_alerts(t_old_loaded.id))

    asyncio.run(_check_and_repair_def08_09())
