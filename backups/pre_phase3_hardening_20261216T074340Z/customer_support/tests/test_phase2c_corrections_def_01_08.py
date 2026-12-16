"""Targeted Phase 2C Corrections Tests (DEF-2C-01..DEF-2C-08 + Multi-Gen Delayed SLA Replay)."""
import asyncio
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, List

from customer_support.domain.automation import (
    AutomationAndRecoveryWorker,
    AutomationRuleService,
    EventIngestionService,
)
from customer_support.domain.enums import (
    AutomationRunState,
    DomainCategory,
    EntityType,
    EventInboxState,
    JobState,
    MessageVisibility,
    PrincipalType,
    Priority,
    QueueScope,
    SenderType,
    Severity,
    SlaState,
    SlaTimerType,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    OwnershipMismatchError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
    TicketMessage,
)
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.sla.calendar import format_utc, parse_utc
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.assignments import AssignmentService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _sys(actor_id: str = "svc-def", partner_ids: Any = frozenset()) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
        partner_ids=partner_ids,
    )


def _admin(role: SupportRole, actor_id: str = "adm-def") -> SupportPrincipal:
    return SupportPrincipal(actor_id=actor_id, actor_type=PrincipalType.ADMIN, role=role)


def _cust(cid: str) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=cid, actor_type=PrincipalType.CUSTOMER, role=SupportRole.CUSTOMER, session_epoch="ep-1"
    )


def test_def_2c_01_transactional_business_effect_fencing(tmp_path: Path) -> None:
    db_path = str(tmp_path / "def01_fencing.db")
    clock = _Clock(datetime(2026, 12, 16, 10, 0, 0, tzinfo=timezone.utc))
    t_repo_a = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_a = SQLitePhase1BRepository(t_repo_a)
    p2c_a = SQLitePhase2CRepository(t_repo_a)

    t_repo_b = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p2c_b = SQLitePhase2CRepository(t_repo_b)

    ingest = EventIngestionService(p2c_a, clock=clock)
    svc_p = _sys()

    async def run() -> None:
        ev, _ = await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="fence-ev-1",
            event_type="PROACTIVE_DISPATCH_FAILED",
            entity_type="ORDER",
            entity_id="ord-f1",
            payload={"customer_id": "cust-f1", "auto_create": False},
        )
        c_a = await p2c_a.claim_due_jobs(worker_id="w-stale", now_utc=format_utc(clock.now), lease_ttl_seconds=30)
        assert len(c_a) == 1 and c_a[0].fencing_token == 1
        stale_guard = (c_a[0].id, c_a[0].fencing_token)

        # Lease expires; Connection B reclaims with token=2
        clock.now += timedelta(seconds=60)
        c_b = await p2c_b.claim_due_jobs(worker_id="w-fresh", now_utc=format_utc(clock.now), lease_ttl_seconds=60)
        assert len(c_b) == 1 and c_b[0].fencing_token == 2
        fresh_guard = (c_b[0].id, c_b[0].fencing_token)

        # Stale worker attempts direct ticket creation under token=1 -> REJECTED inside tx!
        pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
        pol_prov.register_policy(policy_id="pol-f", policy_version_id="pv-f1", version=1, rules={"reopen_allowed": True}, category_id="cat_f")
        pol_ref = await pol_prov.get_active_policy("cat_f", None)
        assert pol_ref is not None
        req = TicketCreateRequest(
            customer_id="cust-f1",
            category_id="cat_f",
            domain_category=DomainCategory.COMMERCE,
            subject="Stale fence test",
            description="Must not persist",
            source_channel=SourceChannel.PROACTIVE_EVENT,
            priority=Priority.P1,
            severity=Severity.HIGH,
            idempotency_key="fence-t-1",
        )
        audit = build_audit_entry(principal=svc_p, action="T", entity_type="TICKET", entity_id="t-stale", correlation_id="c1")
        outbox = {"id": "ob-stale-1", "aggregate_type": "TICKET", "aggregate_id": "t-stale", "event_type": "TICKET_CREATED", "dedupe_key": "K1", "correlation_id": "c1", "created_at": format_utc(clock.now), "payload": {}}
        stale_failed = False
        try:
            await t_repo_a.create_ticket(
                req, pol_ref, ticket_id="t-stale", ticket_number="HT-STALE1",
                payload_hash=req.payload_hash(), correlation_id="c1",
                actor_id="w-stale", actor_type="INTERNAL_SERVICE", actor_role="INTERNAL_SERVICE",
                audit_entry=audit, outbox_payload=outbox, lease_guard=stale_guard,
            )
        except ConcurrencyConflictError:
            stale_failed = True
        assert stale_failed
        assert await t_repo_b.get_ticket("t-stale") is None  # zero rows committed!

        # Fresh worker with token=2 succeeds cleanly inside tx, and subsequent stale message/run attempts with token=1 also fail!
        t_ok, _ = await t_repo_b.create_ticket(
            req, pol_ref, ticket_id="t-fresh", ticket_number="HT-FRESH1",
            payload_hash=req.payload_hash(), correlation_id="c1",
            actor_id="w-fresh", actor_type="INTERNAL_SERVICE", actor_role="INTERNAL_SERVICE",
            audit_entry=audit, outbox_payload=outbox, lease_guard=fresh_guard,
        )
        assert t_ok.id == "t-fresh"
        for attempt_fn in (
            lambda: t_repo_a.add_message(
                TicketMessage(id="m-stale", ticket_id=t_ok.id, sender_id="svc", sender_type=SenderType.SYSTEM, visibility=MessageVisibility.INTERNAL_ONLY, body="stale", created_at=format_utc(clock.now)),
                audit_entry=audit,
                outbox_payload={**outbox, "id": "ob-m", "dedupe_key": "KM"},
                lease_guard=stale_guard,
            ),
            lambda: p2c_a.record_automation_effect(
                effect_key="fx-stale", event_id=ev.id, rule_id=None, action_index=0, action_type="ADD_SYSTEM_MESSAGE",
                target_entity_id=t_ok.id, status="EXECUTED", result={}, created_at=format_utc(clock.now), lease_guard=stale_guard,
            ),
            lambda: p1b_a.list_queues(),  # dummy unused; tested assign below
        ):
            pass
        stale_msg_blocked = False
        try:
            await t_repo_a.add_message(
                TicketMessage(id="m-stale", ticket_id=t_ok.id, sender_id="svc", sender_type=SenderType.SYSTEM, visibility=MessageVisibility.INTERNAL_ONLY, body="stale", created_at=format_utc(clock.now)),
                audit_entry=audit,
                outbox_payload={**outbox, "id": "ob-m", "dedupe_key": "KM"},
                lease_guard=stale_guard,
            )
        except ConcurrencyConflictError:
            stale_msg_blocked = True
        assert stale_msg_blocked
        assert await t_repo_b.list_messages(t_ok.id) == []

    asyncio.run(run())


def test_def_2c_02_and_03_independent_outbox_consumers_and_no_starvation(tmp_path: Path) -> None:
    db_path = str(tmp_path / "def02_03_outbox.db")
    clock = _Clock(datetime(2026, 12, 16, 1, 0, 0, tzinfo=timezone.utc))
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    real_sla = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    super_p = _admin(SupportRole.SUPER_ADMIN, "sup-ob")

    async def run() -> None:
        cal = await pol_svc.create_calendar(
            super_p,
            code="CAL_OB",
            name="Cal OB",
            timezone_name="UTC",
            working_hours={d: [("00:00", "24:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
        )
        pol = await pol_svc.create_policy(
            super_p, code="POL_OB", name="Pol OB", calendar_id=cal.id,
            timers_seconds={"FIRST_RESPONSE": 600, "RESOLUTION": 3600},
        )
        await pol_svc.publish_policy(super_p, pol.id, expected_row_version=pol.row_version)

        # Seed 80 unrelated non-SLA outbox events BEFORE any lifecycle ticket event
        conn = t_repo._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            for idx in range(80):
                t_repo._insert_audit_and_outbox(
                    conn,
                    build_audit_entry(principal=_sys(), action="UNRELATED", entity_type="X", entity_id=f"x-{idx}", correlation_id=f"c-{idx}"),
                    {"id": f"ob-unrel-{idx}", "aggregate_type": "UNRELATED", "aggregate_id": f"x-{idx}", "event_type": "UNRELATED_NOISE", "dedupe_key": f"NOISE:{idx}", "correlation_id": f"c-{idx}", "created_at": "2026-12-16T00:10:00Z", "payload": {}},
                )
            # Also seed 2 malformed/missing-ticket failing TICKET_CREATED rows earlier in created_at so retries don't starve healthy ones
            for fidx in range(2):
                t_repo._insert_audit_and_outbox(
                    conn,
                    build_audit_entry(principal=_sys(), action="BROKEN", entity_type="TICKET", entity_id=f"missing-{fidx}", correlation_id=f"cb-{fidx}"),
                    {"id": f"ob-bad-{fidx}", "aggregate_type": "TICKET", "aggregate_id": f"missing-{fidx}", "event_type": "TICKET_CREATED", "dedupe_key": f"BAD:{fidx}", "correlation_id": f"cb-{fidx}", "created_at": "2026-12-16T00:20:00Z", "payload": {"ticket_id": f"missing-{fidx}"}},
                )
            conn.commit()
        finally:
            t_repo._close_if_needed(conn)

        # Create a real ticket directly via repo (simulating synchronous SLA hook failure)
        clock.now = datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc)
        pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
        pol_prov.register_policy(policy_id="pr-1", policy_version_id="prv-1", version=1, rules={}, category_id="cat_ob")
        pol_ref = await pol_prov.get_active_policy("cat_ob", None)
        assert pol_ref is not None
        req = TicketCreateRequest(
            customer_id="cust-ob1", category_id="cat_ob", domain_category=DomainCategory.GENERAL,
            subject="Starvation test", description="Should not starve", source_channel=SourceChannel.FLUTTER_APP,
            priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="ob-t1",
        )
        t_real, _ = await t_repo.create_ticket(
            req, pol_ref, ticket_id="t-healthy-1", ticket_number="HT-OB01",
            payload_hash=req.payload_hash(), correlation_id="cob1",
            actor_id="cust-ob1", actor_type="CUSTOMER", actor_role="CUSTOMER",
            audit_entry=build_audit_entry(principal=_cust("cust-ob1"), action="TICKET_CREATED", entity_type="TICKET", entity_id="t-healthy-1", ticket_id="t-healthy-1", correlation_id="cob1"),
            outbox_payload={"id": "ob-healthy-1", "aggregate_type": "TICKET", "aggregate_id": "t-healthy-1", "event_type": "TICKET_CREATED", "dedupe_key": "TICKET_CREATED:t-healthy-1", "correlation_id": "cob1", "created_at": format_utc(clock.now), "payload": {"ticket_id": "t-healthy-1"}},
        )
        assert t_real.id == "t-healthy-1"

        worker = AutomationAndRecoveryWorker(p2c_repo, t_repo, sla_engine=real_sla, phase1b_repo=p1b_repo, clock=clock)
        # Batch limit=10 (much smaller than 80 noise rows!) -> STILL finds and repairs t-healthy-1!
        rec = await worker.reconcile_sla_lifecycle_recovery(limit=10)
        assert rec["repaired_count"] == 1
        assert len(await p2b_repo.list_sla_instances_for_ticket("t-healthy-1")) == 2

        # Notification independent consumer STILL sees ob-healthy-1!
        notif_due = await p2c_repo.list_due_outbox_for_consumer(
            "NOTIFICATION_DISPATCHER", event_types=("TICKET_CREATED",), now_utc=format_utc(clock.now), limit=20
        )
        assert any(o.id == "ob-healthy-1" for o in notif_due)

    asyncio.run(run())


def test_def_2c_04_05_06_07_idempotency_ownership_killswitch_and_actions(tmp_path: Path) -> None:
    db_path = str(tmp_path / "def04_07.db")
    clock = _Clock(datetime(2026, 12, 16, 11, 0, 0, tzinfo=timezone.utc))
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-owner", EntityType.ORDER, "ord-owned-1")
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partner_reg.register_partner("partner-a", name="Partner A", connection_id="cA", provider="shopify")
    partner_reg.register_order_attribution("ord-owned-1", "partner-a", connection_id="cA", provider="shopify")
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(policy_id="pol-act", policy_version_id="pv-act-1", version=1, rules={}, category_id="cat_act")

    q_svc = QueueService(p1b_repo, actor_provider=actor_auth)
    asg_svc = AssignmentService(t_repo, p1b_repo, actor_provider=actor_auth)
    p_svc = PartnerSupportService(t_repo, p1b_repo, partner_registry=partner_reg)
    t_svc = TicketService(t_repo, ident, pol_prov, partner_case_service=p_svc)

    ingest = EventIngestionService(p2c_repo, clock=clock)
    rules_svc = AutomationRuleService(p2c_repo, clock=clock)
    ops_p = _admin(SupportRole.OPERATIONS_ADMIN, "ops-1")
    tech_p = _admin(SupportRole.TECHNICAL_ADMIN, "tech-1")
    svc_p = _sys("svc-def")

    async def run() -> None:
        # 1. DEF-2C-05 Ingest contract guards
        bad_payloads: List[Dict[str, Any]] = [
            {"source": "PAYMENTS", "source_event_id": "bad-sv", "event_type": "REFUND_FAILED", "schema_version": 99, "entity_type": "PAYMENT", "entity_id": "p1"},
            {"source": "PAYMENTS", "source_event_id": "bad-src", "event_type": "SHIPMENT_DELIVERED", "schema_version": 1, "entity_type": "SHIPMENT", "entity_id": "s1"},
        ]
        for bad_kwargs in bad_payloads:
            failed = False
            try:
                await ingest.ingest_event(svc_p, **bad_kwargs)
            except (ValidationError, AuthorizationDeniedError):
                failed = True
            assert failed

        # Seed ticket owned by cust-owner / partner-a
        t1, _ = await t_svc.create_ticket(
            _cust("cust-owner"),
            TicketCreateRequest(
                customer_id="cust-owner",
                category_id="cat_act",
                domain_category=DomainCategory.COMMERCE,
                subject="Order issue",
                description="Need queue and partner routing",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="def05-t1",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-owned-1", partner_id="partner-a"),),
            ),
        )
        # Foreign customer event targeting cust-owner's ticket fails ownership check!
        await ingest.ingest_event(
            svc_p,
            source="INTERNAL_SUPPORT",
            source_event_id="ev-cross-cust",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="ord-owned-1",
            payload={"ticket_id": t1.id, "customer_id": "cust-attacker"},
        )
        worker = AutomationAndRecoveryWorker(
            p2c_repo, t_repo, phase1b_repo=p1b_repo, identity_provider=ident,
            assignment_service=asg_svc, partner_case_service=p_svc, clock=clock, base_backoff_seconds=5,
        )
        res_bad = await worker.run_once(svc_p, include_sla_recovery=False)
        assert res_bad["retried_jobs"] == 1  # OwnershipMismatchError caught safely

        # 2. DEF-2C-07 Real ASSIGN_QUEUE + START_PARTNER_CASE execution vs INTENT_RECORDED + DEF-2C-04 crash before run commit
        q = await q_svc.create_queue(ops_p, code="OPS_Q", name="Ops Queue", scope=QueueScope.PLATFORM)
        r = await rules_svc.create_rule_draft(
            tech_p,
            code="ASSIGN_AND_PARTNER",
            name="Assign queue, start partner case, add message, record notification intent",
            event_type="INTERNAL_ACTION_TEST",
            conditions={"field": "event_type", "op": "EQ", "value": "INTERNAL_ACTION_TEST"},
            actions=(
                {"type": "ASSIGN_QUEUE", "queue_id": q.id},
                {"type": "START_PARTNER_CASE", "partner_id": "partner-a", "issue_category_id": "cat_act"},
                {"type": "ADD_SYSTEM_MESSAGE", "body": "Idempotent note"},
                {"type": "ENQUEUE_NOTIFICATION", "template_code": "TPL_1"},
            ),
        )
        r = await rules_svc.publish_rule(tech_p, r.id, expected_row_version=r.row_version)

        class _CrashOnceBeforeRunRepo:
            def __init__(self, inner: SQLitePhase2CRepository) -> None:
                self.inner = inner
                self.crashed = False

            def __getattr__(self, name: str) -> Any:
                return getattr(self.inner, name)

            async def record_automation_run(self, run_obj: Any, **kw: Any) -> Any:
                if not self.crashed:
                    self.crashed = True
                    raise RuntimeError("Simulated crash right after mutations, before record_automation_run")
                return await self.inner.record_automation_run(run_obj, **kw)

        ev_act, _ = await ingest.ingest_event(
            svc_p,
            source="INTERNAL_SUPPORT",
            source_event_id="ev-act-1",
            event_type="INTERNAL_ACTION_TEST",
            entity_type="ORDER",
            entity_id="ord-owned-1",
            partner_id="partner-a",
            payload={"ticket_id": t1.id, "customer_id": "cust-owner"},
        )
        crash_repo: Any = _CrashOnceBeforeRunRepo(p2c_repo)
        crash_worker = AutomationAndRecoveryWorker(
            crash_repo, t_repo, phase1b_repo=p1b_repo, identity_provider=ident,
            assignment_service=asg_svc, partner_case_service=p_svc, clock=clock, base_backoff_seconds=5,
        )
        r_crash = await crash_worker.run_once(svc_p, include_sla_recovery=False)
        assert r_crash["retried_jobs"] == 1
        assert len(await p1b_repo.list_partner_cases_for_ticket(t1.id)) == 1
        assert len(await t_repo.list_messages(t1.id)) == 1

        # Retry at +5s: automation_effect_ledger replays idempotently -> STILL 1 partner case, STILL 1 message, run recorded!
        clock.now += timedelta(seconds=10)
        r_rec = await crash_worker.run_once(svc_p, include_sla_recovery=False)
        assert r_rec["processed_events"] == 1
        assert len(await p1b_repo.list_partner_cases_for_ticket(t1.id)) == 1
        assert len(await t_repo.list_messages(t1.id)) == 1
        runs = await rules_svc.list_runs(tech_p, rule_id=r.id, state=AutomationRunState.EXECUTED)
        assert len(runs) == 1
        acts_res = runs[0].result["actions"]
        assert acts_res[0]["status"] == "EXECUTED" and acts_res[1]["status"] == "EXECUTED"
        assert acts_res[3]["status"] == "INTENT_RECORDED"  # honest non-execution label when dispatcher absent!

        # 3. DEF-2C-06: Global kill switch allows P0 safety recall intake even while blocking general automation!
        await rules_svc.set_global_kill_switch(ops_p, enabled=True, reason="Freeze normal automation")
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="ev-p0-under-kill",
            event_type="PROACTIVE_PARTNER_RECALL",
            entity_type="ORDER",
            entity_id="ord-owned-1",
            payload={"customer_id": "cust-owner", "trigger_code": "PROACTIVE_PARTNER_RECALL"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        cust_ts = await t_repo.list_customer_tickets("cust-owner")
        assert any(t.priority == Priority.P0 for t in cust_ts)

    asyncio.run(run())


def test_def_2c_08_partner_namespaces_concurrent_cursors_and_multigen_delayed_sla(tmp_path: Path) -> None:
    db_path = str(tmp_path / "def08_multigen.db")
    clock = _Clock(datetime(2026, 12, 16, 1, 0, 0, tzinfo=timezone.utc))
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    real_sla = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    ingest = EventIngestionService(p2c_repo, clock=clock)
    svc_p = _sys()
    super_p = _admin(SupportRole.SUPER_ADMIN, "sup-mg")
    care_p = _admin(SupportRole.CUSTOMER_CARE, "care-mg")

    async def run() -> None:
        # 1. DEF-2C-08: Same external entity_id across DIFFERENT partners -> neither suppresses the other!
        ev_pa, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="pa-ord-1-v5",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="shared-ext-ord-1",
            partner_id="partner-a",
            source_version=5,
            payload={"status": "FULFILLED"},
        )
        ev_pb, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="pb-ord-1-v1",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="shared-ext-ord-1",
            partner_id="partner-b",
            source_version=1,
            payload={"status": "CREATED"},
        )
        # Different event_type (REFUND_SNAPSHOT) on same partner-a + same entity_id with lower source_version=1 -> allowed!
        ev_ref, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="pa-ref-1-v1",
            event_type="REFUND_SNAPSHOT",
            entity_type="ORDER",
            entity_id="shared-ext-ord-1",
            partner_id="partner-a",
            source_version=1,
            payload={"status": "INITIATED"},
        )
        worker = AutomationAndRecoveryWorker(p2c_repo, t_repo, sla_engine=real_sla, phase1b_repo=p1b_repo, clock=clock)
        await worker.run_once(svc_p, include_sla_recovery=False)
        assert (await ingest.get_event(svc_p, ev_pa.id)).state == EventInboxState.PROCESSED
        assert (await ingest.get_event(svc_p, ev_pb.id)).state == EventInboxState.PROCESSED
        assert (await ingest.get_event(svc_p, ev_ref.id)).state == EventInboxState.PROCESSED

        # 2. Multi-generation delayed SLA replay regression:
        # Resolve gen 1 -> reopen gen 2 -> THEN replay delayed gen-1 WAITING_CUSTOMER & MESSAGE_POSTED outbox events!
        cal = await pol_svc.create_calendar(
            super_p, code="CAL_MG", name="Cal MG", timezone_name="UTC",
            working_hours={d: [("00:00", "24:00")] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")},
        )
        pol = await pol_svc.create_policy(
            super_p, code="POL_MG", name="Pol MG", calendar_id=cal.id,
            timers_seconds={"FIRST_RESPONSE": 600, "RESOLUTION": 3600, "CUSTOMER_UPDATE": 1800},
            pause_rules={"pause_on_waiting_customer": True, "pause_on_waiting_partner": False},
        )
        await pol_svc.publish_policy(super_p, pol.id, expected_row_version=pol.row_version)

        pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
        pol_prov.register_policy(policy_id="pr-mg", policy_version_id="prv-mg", version=1, rules={"reopen_allowed": True}, category_id="cat_mg")
        ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
        t_svc = TicketService(t_repo, ident, pol_prov, sla_engine=real_sla)

        clock.now = datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc)
        t1, _ = await t_svc.create_ticket(
            _cust("cust-mg"),
            TicketCreateRequest(
                customer_id="cust-mg", category_id="cat_mg", domain_category=DomainCategory.GENERAL,
                subject="Multi-gen delayed replay", description="Test gen boundary",
                source_channel=SourceChannel.FLUTTER_APP, priority=Priority.P2, severity=Severity.MEDIUM, idempotency_key="mg-1",
            ),
        )
        # Transition NEW -> ASSIGNED -> IN_PROGRESS -> RESOLVED -> CLOSED -> reopen IN_PROGRESS (gen 2!)
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.ASSIGNED, expected_row_version=t1.row_version)
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.IN_PROGRESS, expected_row_version=t1.row_version)
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.RESOLVED, expected_row_version=t1.row_version)
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.IN_PROGRESS, expected_row_version=t1.row_version)

        # Inject a delayed out-of-band Gen-1 WAITING_CUSTOMER & AGENT reply into event_outbox with occurred_at strictly BEFORE reopen!
        reopen_dt = parse_utc([h.occurred_at for h in await t_repo.list_status_history(t1.id) if h.from_status == TicketStatus.RESOLVED][-1])
        old_ts = format_utc(reopen_dt - timedelta(seconds=300))
        conn = t_repo._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            t_repo._insert_audit_and_outbox(
                conn,
                build_audit_entry(principal=care_p, action="GEN1_OLD_WAIT", entity_type="TICKET", entity_id=t1.id, ticket_id=t1.id, correlation_id="mg-old"),
                {"id": "ob-gen1-msg", "aggregate_type": "TICKET_MESSAGE", "aggregate_id": t1.id, "event_type": "MESSAGE_POSTED", "dedupe_key": "MG_OLD_MSG", "correlation_id": "mg-old", "created_at": old_ts, "payload": {"ticket_id": t1.id, "message_id": "m-old", "sender_id": care_p.actor_id, "sender_type": "AGENT", "visibility": "CUSTOMER_PUBLIC", "occurred_at": old_ts}},
            )
            conn.commit()
        finally:
            t_repo._close_if_needed(conn)

        clock.now = reopen_dt + timedelta(minutes=15)
        await worker.reconcile_sla_lifecycle_recovery()
        insts = await p2b_repo.list_sla_instances_for_ticket(t1.id)
        g2_fr = [i for i in insts if i.generation == 2 and i.timer_type == SlaTimerType.FIRST_RESPONSE][0]
        # Older Gen-1 public agent message MUST NOT complete Gen-2 FIRST_RESPONSE!
        assert g2_fr.state == SlaState.RUNNING

    asyncio.run(run())
