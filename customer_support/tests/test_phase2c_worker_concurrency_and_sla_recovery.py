"""Phase 2C Tests: Concurrency, Lease Fencing (M02), Event Safety, Proactive Correlation & Durable SLA Recovery."""
import asyncio
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI
from fastapi.testclient import TestClient

from customer_support.api.router import create_production_support_router, create_support_router
from customer_support.domain.automation import (
    AutomationAndRecoveryWorker,
    AutomationRuleService,
    EventIngestionService,
)
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    EventInboxState,
    JobState,
    MessageVisibility,
    PartnerCaseStatus,
    PrincipalType,
    Priority,
    RelationshipType,
    Severity,
    SlaState,
    SlaTimerType,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    ReferenceAdapterMisuseError,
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
from customer_support.domain.sla.calendar import parse_utc
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _MutableClock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


class _FaultySlaEngineProxy:
    """Wraps real SlaEngine to inject deterministic pre/post/partial failures on SLA hooks."""

    def __init__(self, real: SlaEngine) -> None:
        self.real = real
        self.repo = real.repo
        self.fail_on: Dict[str, int] = {}

    def arm_fail(self, hook_name: str, count: int = 1) -> None:
        self.fail_on[hook_name] = count

    def _maybe_fail(self, hook_name: str) -> None:
        rem = self.fail_on.get(hook_name, 0)
        if rem > 0:
            self.fail_on[hook_name] = rem - 1
            raise RuntimeError(f"Injected failure in {hook_name}")

    async def start_ticket_slas(self, ticket: Any, **kwargs: Any) -> Any:
        self._maybe_fail("start_ticket_slas")
        if self.fail_on.get("partial_first_only", 0) > 0:
            self.fail_on["partial_first_only"] -= 1
            pol = await self.real.policies.resolve_applicable_policy(
                priority=ticket.priority,
                severity=ticket.severity,
                domain_category=ticket.domain_category,
                category_id=ticket.category_id,
            )
            assert pol is not None
            cal = await self.real._load_calendar_for_policy(pol)
            await self.real._start_single_timer(
                ticket=ticket,
                partner_case_id=None,
                partner_id=None,
                timer_type=SlaTimerType.FIRST_RESPONSE,
                policy=pol,
                calendar=cal,
                generation=kwargs.get("generation", 1),
                actor_id=kwargs["actor"].actor_id if kwargs.get("actor") else None,
                correlation_id="partial-hook",
                anchor_dt=kwargs.get("anchor_dt") or parse_utc(ticket.created_at),
            )
            raise RuntimeError("Simulated crash mid-SLA initialization after FIRST_RESPONSE")
        return await self.real.start_ticket_slas(ticket, **kwargs)

    async def ensure_ticket_slas(self, ticket: Any, **kwargs: Any) -> Any:
        return await self.real.ensure_ticket_slas(ticket, **kwargs)

    async def start_partner_case_sla(self, partner_case: Any, ticket: Any, **kwargs: Any) -> Any:
        self._maybe_fail("start_partner_case_sla")
        return await self.real.start_partner_case_sla(partner_case, ticket, **kwargs)

    async def on_ticket_transition(self, ticket: Any, **kwargs: Any) -> Any:
        self._maybe_fail("on_ticket_transition")
        return await self.real.on_ticket_transition(ticket, **kwargs)

    async def on_public_message(self, ticket: Any, **kwargs: Any) -> Any:
        self._maybe_fail("on_public_message")
        return await self.real.on_public_message(ticket, **kwargs)

    async def on_partner_case_acknowledged(self, partner_case: Any, **kwargs: Any) -> Any:
        self._maybe_fail("on_partner_case_acknowledged")
        return await self.real.on_partner_case_acknowledged(partner_case, **kwargs)

    async def on_partner_case_resolved(self, partner_case: Any, **kwargs: Any) -> Any:
        self._maybe_fail("on_partner_case_resolved")
        return await self.real.on_partner_case_resolved(partner_case, **kwargs)

    async def record_sla_init_failure(self, ticket: Any, **kwargs: Any) -> Any:
        return await self.real.record_sla_init_failure(ticket, **kwargs)


def _sys_principal(actor_id: str = "svc-1") -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
    )


def _admin(role: SupportRole, actor_id: str = "adm-1") -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.ADMIN,
        role=role,
    )


def _cust(cid: str) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=cid,
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )


def _seed_calendar_and_policy(
    pol_svc: SlaPolicyService,
    admin_p: SupportPrincipal,
    *,
    code: str,
    first_response_sec: int,
    resolution_sec: int,
    customer_update_sec: int = 3600,
    partner_ack_sec: int = 1800,
    pause_waiting_customer: bool = True,
) -> Any:
    full_week = {
        "mon": [("00:00", "24:00")],
        "tue": [("00:00", "24:00")],
        "wed": [("00:00", "24:00")],
        "thu": [("00:00", "24:00")],
        "fri": [("00:00", "24:00")],
        "sat": [("00:00", "24:00")],
        "sun": [("00:00", "24:00")],
    }

    async def _go() -> Any:
        cal = await pol_svc.create_calendar(
            admin_p,
            code=f"CAL_{code}",
            name=f"Cal {code}",
            timezone_name="UTC",
            working_hours=full_week,
            is_continuous_24x7=False,
        )
        pol = await pol_svc.create_policy(
            admin_p,
            code=code,
            name=f"Policy {code}",
            calendar_id=cal.id,
            continuous_clock=False,
            timers_seconds={
                "FIRST_RESPONSE": first_response_sec,
                "RESOLUTION": resolution_sec,
                "CUSTOMER_UPDATE": customer_update_sec,
                "PARTNER_ACK": partner_ack_sec,
            },
            pause_rules={"pause_on_waiting_customer": pause_waiting_customer, "pause_on_waiting_partner": False},
        )
        return await pol_svc.publish_policy(admin_p, pol.id, expected_row_version=pol.row_version)

    return asyncio.run(_go())


def test_m02_expired_lease_fencing_and_concurrent_duplicate_ingestion(tmp_path: Path) -> None:
    db_path = str(tmp_path / "p2c_lease_wal.db")
    clock = _MutableClock(datetime(2026, 12, 16, 10, 0, 0, tzinfo=timezone.utc))

    t_repo_a = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p2c_a = SQLitePhase2CRepository(t_repo_a)
    ingest_a = EventIngestionService(p2c_a, clock=clock)

    t_repo_b = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p2c_b = SQLitePhase2CRepository(t_repo_b)

    svc_p = _sys_principal("svc-conc")

    async def run() -> None:
        # 1. Concurrent duplicate ingestion from independent connections -> 1 INGESTED, 4 DUPLICATE
        ingest_b = EventIngestionService(p2c_b, clock=clock)
        coros = [
            (ingest_a if i % 2 == 0 else ingest_b).ingest_event(
                svc_p,
                source="INCIDENT_SYNC",
                source_event_id="ev-conc-100",
                event_type="PROACTIVE_DISPATCH_FAILED",
                entity_type="ORDER",
                entity_id="ord-conc-100",
                payload={"customer_id": "cust-conc", "auto_create": False},
            )
            for i in range(5)
        ]
        results = await asyncio.gather(*coros)
        outcomes = [o for _, o in results]
        assert outcomes.count("INGESTED") == 1
        assert outcomes.count("DUPLICATE") == 4

        # 2. M02: Worker A claims with lease_ttl=60s (token=1), stalls until lease expires
        claimed_a = await p2c_a.claim_due_jobs(
            worker_id="worker-A",
            now_utc="2026-12-16T10:00:00Z",
            lease_ttl_seconds=60,
        )
        assert len(claimed_a) == 1
        job_a = claimed_a[0]
        assert job_a.fencing_token == 1
        assert job_a.lease_owner == "worker-A"

        # Worker B wakes at 10:02:00Z (after lease expiry 10:01:00Z) and reclaims with fencing_token=2
        claimed_b = await p2c_b.claim_due_jobs(
            worker_id="worker-B",
            now_utc="2026-12-16T10:02:00Z",
            lease_ttl_seconds=60,
        )
        assert len(claimed_b) == 1
        job_b = claimed_b[0]
        assert job_b.id == job_a.id
        assert job_b.fencing_token == 2
        assert job_b.lease_owner == "worker-B"

        # Stale Worker A wakes up and tries to complete or fail using stale token=1 -> REJECTED!
        stale_rejected_complete = False
        try:
            await p2c_a.complete_leased_job(
                job_a.id, fencing_token=1, now_utc="2026-12-16T10:02:05Z"
            )
        except ConcurrencyConflictError:
            stale_rejected_complete = True
        assert stale_rejected_complete

        stale_rejected_fail = False
        try:
            await p2c_a.fail_or_dead_letter_job(
                job_a.id,
                fencing_token=1,
                now_utc="2026-12-16T10:02:06Z",
                next_run_at="2026-12-16T10:03:00Z",
                failure_code="StaleFail",
                sanitized_error="stale fail attempt",
            )
        except ConcurrencyConflictError:
            stale_rejected_fail = True
        assert stale_rejected_fail

        # Active Worker B completes cleanly with fencing_token=2
        done_b = await p2c_b.complete_leased_job(
            job_b.id, fencing_token=2, now_utc="2026-12-16T10:02:10Z"
        )
        assert done_b.state == JobState.COMPLETED
        assert done_b.fencing_token == 2

    asyncio.run(run())


def test_stale_out_of_order_dedupe_recurrence_mass_incident_and_dnr_partner_guards(tmp_path: Path) -> None:
    db_path = str(tmp_path / "p2c_automation_safety.db")
    clock = _MutableClock(datetime(2026, 12, 16, 11, 0, 0, tzinfo=timezone.utc))

    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-dnr", EntityType.SHIPMENT, "ship-dnr-99")
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-dnr", policy_version_id="pv-dnr-1", version=1, rules={"reopen_allowed": True}, category_id="cat_dnr_non_receipt"
    )

    ingest = EventIngestionService(p2c_repo, clock=clock)
    worker = AutomationAndRecoveryWorker(
        p2c_repo, t_repo, phase1b_repo=p1b_repo, clock=clock
    )
    svc_p = _sys_principal("svc-auto")
    care_p = _admin(SupportRole.CUSTOMER_CARE, "care-1")
    t_svc = TicketService(t_repo, ident, pol_prov)

    async def run() -> None:
        # 1. Stale & conflicting version events (AUT-02)
        e_v5, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ord-v5",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="ord-stale-1",
            source_version=5,
            source_occurred_at="2026-12-16T11:00:00Z",
            payload={"status": "PROCESSING"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        assert (await ingest.get_event(svc_p, e_v5.id)).state == EventInboxState.PROCESSED

        e_v4, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ord-v4",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="ord-stale-1",
            source_version=4,
            source_occurred_at="2026-12-16T10:55:00Z",
            payload={"status": "CREATED"},
        )
        e_v5_conflict, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ord-v5-alt",
            event_type="ORDER_SNAPSHOT",
            entity_type="ORDER",
            entity_id="ord-stale-1",
            source_version=5,
            source_occurred_at="2026-12-16T11:00:00Z",
            payload={"status": "CANCELLED"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        assert (await ingest.get_event(svc_p, e_v4.id)).state == EventInboxState.STALE
        assert (await ingest.get_event(svc_p, e_v5_conflict.id)).state == EventInboxState.STALE

        # 2. Proactive business-issue deduplication -> recurrence after close -> safety non-suppression
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="pro-dly-1",
            event_type="PROACTIVE_DELIVERY_DELAYED",
            entity_type="SHIPMENT",
            entity_id="ship-dedupe-1",
            payload={"customer_id": "cust-d1", "trigger_code": "PROACTIVE_DELIVERY_DELAYED"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="pro-dly-2",
            event_type="PROACTIVE_DELIVERY_DELAYED",
            entity_type="SHIPMENT",
            entity_id="ship-dedupe-1",
            payload={"customer_id": "cust-d1", "trigger_code": "PROACTIVE_DELIVERY_DELAYED"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        tickets_d1 = await t_repo.list_customer_tickets("cust-d1")
        assert len(tickets_d1) == 1
        msgs = await t_repo.list_messages(tickets_d1[0].id)
        assert len(msgs) == 1

        # Close ticket -> new failure recurs -> NEW ticket + RECURRENCE relationship
        t_cur = tickets_d1[0]
        t_cur = await t_svc.transition_ticket(care_p, t_cur.id, TicketStatus.ASSIGNED, expected_row_version=t_cur.row_version)
        t_cur = await t_svc.transition_ticket(care_p, t_cur.id, TicketStatus.IN_PROGRESS, expected_row_version=t_cur.row_version)
        t_cur = await t_svc.transition_ticket(care_p, t_cur.id, TicketStatus.RESOLVED, expected_row_version=t_cur.row_version)
        await t_svc.transition_ticket(care_p, t_cur.id, TicketStatus.CLOSED, expected_row_version=t_cur.row_version)

        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="pro-dly-3-recur",
            event_type="PROACTIVE_DELIVERY_DELAYED",
            entity_type="SHIPMENT",
            entity_id="ship-dedupe-1",
            payload={"customer_id": "cust-d1", "trigger_code": "PROACTIVE_DELIVERY_DELAYED"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        tickets_d1_after = await t_repo.list_customer_tickets("cust-d1")
        assert len(tickets_d1_after) == 2
        new_t = [t for t in tickets_d1_after if t.id != t_cur.id][0]
        rels = await p1b_repo.list_relationships(new_t.id)
        assert any(
            r.relation_type == RelationshipType.RECURRENCE and r.related_ticket_id == t_cur.id
            for r in rels
        )

        # Safety exception (INT-04): distinct recall events for same customer & product NEVER merge!
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="saf-rec-1",
            event_type="PROACTIVE_PARTNER_RECALL",
            entity_type="ORDER",
            entity_id="ord-saf-1",
            payload={"customer_id": "cust-saf", "trigger_code": "PROACTIVE_PARTNER_RECALL"},
        )
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="saf-rec-2",
            event_type="PROACTIVE_PARTNER_RECALL",
            entity_type="ORDER",
            entity_id="ord-saf-1",
            payload={"customer_id": "cust-saf", "trigger_code": "PROACTIVE_PARTNER_RECALL"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        saf_tickets = await t_repo.list_customer_tickets("cust-saf")
        assert len(saf_tickets) == 2
        assert all(t.priority == Priority.P0 for t in saf_tickets)

        # 3. Mass-incident correlation without cross-customer leak
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="inc-custA",
            event_type="PROACTIVE_DISPATCH_FAILED",
            entity_type="ORDER",
            entity_id="ord-inc-A",
            payload={"customer_id": "cust-A", "incident_id": "inc-mass-99"},
        )
        await ingest.ingest_event(
            svc_p,
            source="INCIDENT_SYNC",
            source_event_id="inc-custB",
            event_type="PROACTIVE_DISPATCH_FAILED",
            entity_type="ORDER",
            entity_id="ord-inc-B",
            payload={"customer_id": "cust-B", "incident_id": "inc-mass-99"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        ta = await t_repo.list_customer_tickets("cust-A")
        tb = await t_repo.list_customer_tickets("cust-B")
        assert len(ta) == 1 and len(tb) == 1
        assert any(l.entity_type == EntityType.INTEGRATION_INCIDENT and l.entity_id == "inc-mass-99" for l in ta[0].entity_links)
        assert any(l.entity_type == EntityType.INTEGRATION_INCIDENT and l.entity_id == "inc-mass-99" for l in tb[0].entity_links)
        try:
            await t_svc.get_customer_ticket(_cust("cust-A"), tb[0].id, expected_session_epoch="ep-1")
            assert False, "Expected cross-customer rejection"
        except Exception:
            pass

        # 4. STA-03 Guard: SHIPMENT_DELIVERED never auto-closes DNR dispute
        dnr_t, _ = await t_svc.create_ticket(
            _cust("cust-dnr"),
            TicketCreateRequest(
                customer_id="cust-dnr",
                category_id="cat_dnr_non_receipt",
                domain_category=DomainCategory.DELIVERY,
                subject="Delivered not received order",
                description="Marked delivered but not received",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.HIGH,
                idempotency_key="dnr-1",
                entity_links=(TicketEntityLink(entity_type=EntityType.SHIPMENT, entity_id="ship-dnr-99"),),
            ),
        )
        dnr_t = await t_svc.transition_ticket(care_p, dnr_t.id, TicketStatus.ASSIGNED, expected_row_version=dnr_t.row_version)
        dnr_t = await t_svc.transition_ticket(care_p, dnr_t.id, TicketStatus.IN_PROGRESS, expected_row_version=dnr_t.row_version)
        await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ev-dnr-deliv",
            event_type="SHIPMENT_DELIVERED",
            entity_type="SHIPMENT",
            entity_id="ship-dnr-99",
            payload={"customer_id": "cust-dnr", "delivery_status": "DELIVERED"},
        )
        await worker.run_once(svc_p, include_sla_recovery=False)
        dnr_after = await t_repo.get_ticket(dnr_t.id)
        assert dnr_after is not None and dnr_after.status == TicketStatus.IN_PROGRESS
        dnr_msgs = await t_repo.list_messages(dnr_t.id)
        assert any("DNR dispute remains open" in m.body for m in dnr_msgs)

    asyncio.run(run())


def test_mandatory_durable_sla_lifecycle_recovery_all_9_mutations(tmp_path: Path) -> None:
    """Verify automatic crash recovery for all 9 lifecycle mutations preserving anchors, policy, and generation."""
    db_path = str(tmp_path / "p2c_sla_recovery.db")
    clock = _MutableClock(datetime(2026, 12, 16, 1, 0, 0, tzinfo=timezone.utc))

    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    super_p = _admin(SupportRole.SUPER_ADMIN, "sup-1")
    care_p = _admin(SupportRole.CUSTOMER_CARE, "care-1")
    partner1_p = SupportPrincipal(
        actor_id="part-agent-1",
        actor_type=PrincipalType.PARTNER,
        role=SupportRole.PARTNER_AGENT,
        partner_ids=frozenset({"partner-1"}),
    )

    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    real_sla = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    faulty_sla = _FaultySlaEngineProxy(real_sla)

    # Seed original policy in the past (01:00Z), strictly earlier than runtime ticket timestamps
    pol_orig = _seed_calendar_and_policy(
        pol_svc, super_p, code="STD_RECOVERY", first_response_sec=600, resolution_sec=3600, customer_update_sec=1800, partner_ack_sec=900
    )

    identity = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    identity.register_entity("cust-rec", EntityType.ORDER, "ord-1")
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-ticket-1", policy_version_id="pv-t-1", version=1, rules={"reopen_allowed": True}, category_id="cat_ord"
    )
    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partner_reg.register_partner("partner-1", name="Partner One", connection_id="c1", provider="shopify")
    partner_reg.register_partner("partner-2", name="Partner Two", connection_id="c2", provider="shopify")
    partner_reg.register_order_attribution("ord-1", "partner-1", connection_id="c1", provider="shopify")
    partner_reg.register_order_attribution("ord-2", "partner-2", connection_id="c2", provider="shopify")

    p_svc = PartnerSupportService(t_repo, p1b_repo, partner_registry=partner_reg, sla_engine=faulty_sla)
    t_svc = TicketService(
        t_repo, identity, pol_prov, partner_case_service=p_svc, sla_engine=faulty_sla
    )
    worker = AutomationAndRecoveryWorker(
        p2c_repo,
        t_repo,
        sla_engine=real_sla,
        phase1b_repo=p1b_repo,
        clock=clock,
    )

    async def run() -> None:
        # --- 1. Ticket creation partial SLA failure -> recover original timestamp & policy even after new policy published ---
        faulty_sla.arm_fail("partial_first_only", 1)
        try:
            await t_svc.create_ticket(
                _cust("cust-rec"),
                TicketCreateRequest(
                    customer_id="cust-rec",
                    category_id="cat_ord",
                    domain_category=DomainCategory.COMMERCE,
                    subject="Recovery test order",
                    description="Testing crash after ticket commit",
                    source_channel=SourceChannel.FLUTTER_APP,
                    priority=Priority.P2,
                    severity=Severity.MEDIUM,
                    idempotency_key="rec-t1",
                    entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-1"),),
                ),
            )
            assert False, "Expected injected SLA init crash"
        except RuntimeError:
            pass

        tickets = await t_repo.list_customer_tickets("cust-rec")
        assert len(tickets) == 1
        t1 = tickets[0]
        t1_created_dt = parse_utc(t1.created_at)
        assert len(await p2b_repo.list_sla_instances_for_ticket(t1.id)) == 1  # only FIRST_RESPONSE survived

        # Advance worker clock +2h after ticket.created_at and publish a newer, stricter policy -> recovery must pin T0 policy & anchor!
        clock.now = t1_created_dt + timedelta(hours=2)
        cal2 = await pol_svc.create_calendar(
            super_p, code="CAL_NEW", name="New Cal", timezone_name="UTC", working_hours={}, is_continuous_24x7=True
        )
        p_new = await pol_svc.create_policy(
            super_p,
            code="STD_RECOVERY",
            name="Stricter Later Policy",
            calendar_id=cal2.id,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 120, "RESOLUTION": 7200, "CUSTOMER_UPDATE": 300, "PARTNER_ACK": 300},
        )
        await pol_svc.publish_policy(super_p, p_new.id, expected_row_version=p_new.row_version)

        clock.now = t1_created_dt + timedelta(hours=4)
        rec1 = await worker.reconcile_sla_lifecycle_recovery()
        assert rec1["repaired_count"] >= 1
        insts = await p2b_repo.list_sla_instances_for_ticket(t1.id)
        master_g1 = [i for i in insts if i.partner_case_id is None and i.generation == 1]
        assert {i.timer_type for i in master_g1} == {SlaTimerType.FIRST_RESPONSE, SlaTimerType.RESOLUTION}
        res_g1 = [i for i in master_g1 if i.timer_type == SlaTimerType.RESOLUTION][0]
        assert res_g1.started_at == t1.created_at
        assert parse_utc(res_g1.deadline_at) == t1_created_dt + timedelta(seconds=3600)
        assert res_g1.policy_id == pol_orig.id

        # --- 2. Partner case creation SLA crash -> recovered preserving case.created_at ---
        faulty_sla.arm_fail("start_partner_case_sla", 1)
        try:
            await p_svc.create_partner_case(
                care_p,
                ticket_id=t1.id,
                partner_id="partner-1",
                scope_key="ORD-1-P1",
                issue_category_id="cat_ord",
                order_id="ord-1",
            )
            assert False
        except RuntimeError:
            pass
        cases = await p1b_repo.list_partner_cases_for_ticket(t1.id)
        assert len(cases) == 1
        pc1 = cases[0]
        pc2 = await p_svc.create_partner_case(
            care_p,
            ticket_id=t1.id,
            partner_id="partner-2",
            scope_key="ORD-1-P2",
            issue_category_id="cat_ord",
            order_id="ord-2",
            is_blocking=False,
        )
        await worker.reconcile_sla_lifecycle_recovery()
        pc1_slas = await p2b_repo.list_sla_instances_for_ticket(t1.id, partner_case_id=pc1.id)
        assert len(pc1_slas) == 1 and pc1_slas[0].timer_type == SlaTimerType.PARTNER_ACK
        assert pc1_slas[0].started_at == pc1.created_at

        # --- 3. Status transitions (NEW -> ASSIGNED -> IN_PROGRESS -> WAITING_CUSTOMER) crash + 4. Customer reply crash ---
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.ASSIGNED, expected_row_version=t1.row_version)
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.IN_PROGRESS, expected_row_version=t1.row_version)
        await worker.reconcile_sla_lifecycle_recovery()

        faulty_sla.arm_fail("on_ticket_transition", 1)
        try:
            t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.WAITING_CUSTOMER, expected_row_version=t1.row_version)
        except RuntimeError:
            t1 = await t_repo.get_ticket(t1.id) or t1
        await worker.reconcile_sla_lifecycle_recovery()
        paused_res = [i for i in await p2b_repo.list_sla_instances_for_ticket(t1.id) if i.timer_type == SlaTimerType.RESOLUTION][0]
        assert paused_res.state == SlaState.PAUSED

        # Customer reply crashes SLA hook -> recovery resumes PAUSED timers
        faulty_sla.arm_fail("on_public_message", 1)
        try:
            await t_svc.post_message(
                _cust("cust-rec"),
                t1.id,
                "Here is the requested invoice",
                visibility=MessageVisibility.CUSTOMER_PUBLIC,
            )
        except RuntimeError:
            pass
        await worker.reconcile_sla_lifecycle_recovery()
        resumed_res = [i for i in await p2b_repo.list_sla_instances_for_ticket(t1.id) if i.timer_type == SlaTimerType.RESOLUTION][0]
        assert resumed_res.paused_at is None

        # --- 5. Public agent reply crash -> completes FIRST_RESPONSE + idempotently resets CUSTOMER_UPDATE once ---
        t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.IN_PROGRESS, expected_row_version=t1.row_version)
        faulty_sla.arm_fail("on_public_message", 1)
        try:
            await t_svc.post_message(
                care_p,
                t1.id,
                "Thanks, checking with partner now.",
                visibility=MessageVisibility.CUSTOMER_PUBLIC,
            )
        except RuntimeError:
            pass
        await worker.reconcile_sla_lifecycle_recovery()
        await worker.reconcile_sla_lifecycle_recovery()  # duplicate recovery sweep must be idempotent!
        after_reply = await p2b_repo.list_sla_instances_for_ticket(t1.id)
        fr = [i for i in after_reply if i.timer_type == SlaTimerType.FIRST_RESPONSE and i.generation == 1][0]
        cu = [i for i in after_reply if i.timer_type == SlaTimerType.CUSTOMER_UPDATE and i.generation == 1][0]
        assert fr.state == SlaState.COMPLETED
        assert cu.cycle_count == 2  # reset exactly once!

        # --- 6. Partner ACK crash & 7. Partner RESOLUTION crash (does not affect pc2 or master!) ---
        faulty_sla.arm_fail("on_partner_case_acknowledged", 1)
        try:
            pc1 = await p_svc.transition_case(
                partner1_p, "partner-1", pc1.id, to_status=PartnerCaseStatus.ACKNOWLEDGED, expected_row_version=pc1.row_version
            )
        except RuntimeError:
            pc1 = await p1b_repo.get_partner_case(pc1.id) or pc1
        await worker.reconcile_sla_lifecycle_recovery()
        pc1_ack = await p2b_repo.list_sla_instances_for_ticket(t1.id, partner_case_id=pc1.id)
        assert pc1_ack[0].state == SlaState.COMPLETED
        pc2_slas = await p2b_repo.list_sla_instances_for_ticket(t1.id, partner_case_id=pc2.id)
        assert pc2_slas[0].state == SlaState.RUNNING  # pc2 untouched!

        # Partner shared message + Partner resolution crash
        faulty_sla.arm_fail("on_public_message", 1)
        try:
            await t_svc.post_message(
                partner1_p,
                t1.id,
                "Partner confirming shipment investigation",
                visibility=MessageVisibility.PARTNER_SHARED,
                partner_case=to_partner_case_contract(pc1),
            )
        except RuntimeError:
            pass

        faulty_sla.arm_fail("on_partner_case_resolved", 1)
        try:
            pc1 = await p_svc.transition_case(
                care_p, "partner-1", pc1.id, to_status=PartnerCaseStatus.RESOLVED, expected_row_version=pc1.row_version
            )
        except RuntimeError:
            pc1 = await p1b_repo.get_partner_case(pc1.id) or pc1
        await worker.reconcile_sla_lifecycle_recovery()
        pc2_slas_after = await p2b_repo.list_sla_instances_for_ticket(t1.id, partner_case_id=pc2.id)
        assert pc2_slas_after[0].state == SlaState.RUNNING

        # --- 8. Ticket Resolution crash -> recovers completion ---
        faulty_sla.arm_fail("on_ticket_transition", 1)
        try:
            t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.RESOLVED, expected_row_version=t1.row_version)
        except RuntimeError:
            t1 = await t_repo.get_ticket(t1.id) or t1
        await worker.reconcile_sla_lifecycle_recovery()
        g1_after_res = [i for i in await p2b_repo.list_sla_instances_for_ticket(t1.id) if i.partner_case_id is None and i.generation == 1]
        assert all(i.state == SlaState.COMPLETED for i in g1_after_res)

        # --- 9. Ticket Reopen crash -> starts generation=2 anchored to exact reopen timestamp using original pinned policy ---
        faulty_sla.arm_fail("on_ticket_transition", 1)
        try:
            t1 = await t_svc.transition_ticket(care_p, t1.id, TicketStatus.IN_PROGRESS, expected_row_version=t1.row_version)
        except RuntimeError:
            t1 = await t_repo.get_ticket(t1.id) or t1
        history = await t_repo.list_status_history(t1.id)
        reopen_ts = [h.occurred_at for h in history if h.from_status == TicketStatus.RESOLVED and h.to_status == TicketStatus.IN_PROGRESS][-1]

        clock.now = t1_created_dt + timedelta(hours=5)
        await worker.reconcile_sla_lifecycle_recovery()
        await worker.reconcile_sla_lifecycle_recovery()  # repeated run must NOT spawn generation 3!
        all_master = [i for i in await p2b_repo.list_sla_instances_for_ticket(t1.id) if i.partner_case_id is None]
        assert max(i.generation for i in all_master) == 2
        g2 = [i for i in all_master if i.generation == 2]
        assert {i.timer_type for i in g2} == {SlaTimerType.FIRST_RESPONSE, SlaTimerType.RESOLUTION, SlaTimerType.CUSTOMER_UPDATE}
        assert all(
            abs((parse_utc(i.started_at) - parse_utc(reopen_ts)).total_seconds()) < 1.0
            for i in g2
        )
        assert all(parse_utc(i.started_at) < clock.now - timedelta(hours=4) for i in g2)
        assert all(i.policy_id == pol_orig.id for i in g2)

    asyncio.run(run())


def test_group9_group10_http_endpoints_and_production_test_adapter_guard(tmp_path: Path, monkeypatch: Any) -> None:
    db_path = str(tmp_path / "p2c_http.db")
    clock = _MutableClock(datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc))
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    t_svc = TicketService(
        t_repo,
        InMemoryReferenceIdentityProvider(allow_test_reference=True),
        InMemoryReferencePolicyProvider(allow_test_reference=True),
        sla_engine=sla_eng,
    )
    ingest = EventIngestionService(p2c_repo, clock=clock)
    rules = AutomationRuleService(p2c_repo, clock=clock)
    worker = AutomationAndRecoveryWorker(
        p2c_repo, t_repo, sla_engine=sla_eng, phase1b_repo=p1b_repo, clock=clock
    )

    tech_p = _admin(SupportRole.TECHNICAL_ADMIN, "tech-http")
    svc_p = _sys_principal("svc-http")
    current_p: Dict[str, Any] = {"p": svc_p}

    router = create_support_router(
        t_svc,
        principal_dependency=lambda: current_p["p"],
        sla_policy_service=pol_svc,
        sla_engine=sla_eng,
        event_ingestion_service=ingest,
        automation_rule_service=rules,
        automation_worker=worker,
    )
    app = FastAPI()
    app.include_router(router)
    client = TestClient(app)

    # Ingest event via HTTP
    resp = client.post(
        "/api/v1/support/internal/events/ingest",
        json={
            "source": "PAYMENTS",
            "source_event_id": "http-pay-fail-1",
            "event_type": "REFUND_FAILED",
            "entity_type": "PAYMENT",
            "entity_id": "pay-http-1",
            "payload": {"customer_id": "cust-http-1"},
        },
    )
    assert resp.status_code == 200
    ev_id = resp.json()["id"]

    # Create + Publish Automation Rule via HTTP
    current_p["p"] = tech_p
    r_create = client.post(
        "/api/v1/support/admin/automation/rules",
        json={
            "code": "HTTP_REFUND_NOTE",
            "name": "HTTP rule note",
            "event_type": "REFUND_FAILED",
            "conditions": {"field": "entity_type", "op": "EQ", "value": "PAYMENT"},
            "actions": [{"type": "ADD_SYSTEM_MESSAGE", "body": "Refund escalation noted"}],
        },
    )
    assert r_create.status_code == 201
    rid = r_create.json()["id"]
    assert client.post(f"/api/v1/support/admin/automation/rules/{rid}/publish", json={}).status_code == 200
    assert len(client.get("/api/v1/support/admin/automation/rules").json()) == 1

    # Trigger worker + inspect event + inspect runs + reconciliation sweep
    w_resp = client.post("/api/v1/support/internal/workers/run-once", json={"worker_id": "http-w"})
    assert w_resp.status_code == 200
    assert w_resp.json()["processed_events"] == 1
    assert w_resp.json()["rules_executed"] == 1
    assert client.get(f"/api/v1/support/internal/events/{ev_id}").json()["state"] == "PROCESSED"
    assert len(client.get("/api/v1/support/admin/automation/runs").json()) >= 1
    rec_resp = client.post("/api/v1/support/internal/reconciliation/trigger", json={"limit": 50})
    assert rec_resp.status_code == 200
    assert rec_resp.json()["financial_action_reconciliation"] == "DEFERRED_TO_PHASE_3A"

    # Production router rejects SQLitePhase2CRepository (is_test_only=True)
    monkeypatch.setenv("HT_ENV", "production")
    blocked = False
    try:
        create_production_support_router(
            t_svc,
            principal_dependency=lambda: current_p["p"],
            sla_policy_service=pol_svc,
            sla_engine=sla_eng,
            event_ingestion_service=ingest,
            automation_rule_service=rules,
            automation_worker=worker,
        )
    except ReferenceAdapterMisuseError:
        blocked = True
    assert blocked


def test_worker_retry_backoff_dlq_exhaustion_and_crash_after_sla_commit(tmp_path: Path) -> None:
    """Verify full backoff->DLQ loop on run_once and idempotent SLA state when crash occurs AFTER SLA commit."""
    db_path = str(tmp_path / "p2c_dlq_and_crash.db")
    clock = _MutableClock(datetime(2026, 12, 16, 2, 0, 0, tzinfo=timezone.utc))
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    pol_svc = SlaPolicyService(p2b_repo, phase1b_repo=p1b_repo, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b_repo, pol_svc, t_repo, phase1b_repo=p1b_repo, clock=clock)
    super_p = _admin(SupportRole.SUPER_ADMIN, "sup-crash")
    _seed_calendar_and_policy(
        pol_svc, super_p, code="CRASH_POL", first_response_sec=600, resolution_sec=3600
    )

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-cr", policy_version_id="pv-cr-1", version=1, rules={"reopen_allowed": True}, category_id="cat_cr"
    )
    t_svc = TicketService(t_repo, ident, pol_prov, sla_engine=sla_eng)

    class _CrashAfterSlaCommitRepo:
        """Simulates worker crash right after SLA updates commit, before outbox consumer ack."""

        def __init__(self, inner: SQLitePhase2CRepository) -> None:
            self.inner = inner
            self.crash_mark_published = True

        def __getattr__(self, name: str) -> Any:
            return getattr(self.inner, name)

        async def list_due_outbox_for_consumer(self, consumer_name: str, **kwargs: Any) -> Any:
            return await self.inner.list_due_outbox_for_consumer(consumer_name, **kwargs)

        async def mark_outbox_consumer_processed(
            self, outbox_id: str, *, consumer_name: str, processed_at: str
        ) -> None:
            if self.crash_mark_published:
                self.crash_mark_published = False
                raise RuntimeError("Worker crashed right after SLA commit before outbox consumer ack")
            await self.inner.mark_outbox_consumer_processed(
                outbox_id, consumer_name=consumer_name, processed_at=processed_at
            )

    svc_p = _sys_principal("svc-crash")
    crash_repo: Any = _CrashAfterSlaCommitRepo(p2c_repo)
    worker_crash = AutomationAndRecoveryWorker(
        crash_repo, t_repo, sla_engine=sla_eng, phase1b_repo=p1b_repo, clock=clock, base_backoff_seconds=10
    )
    worker_clean = AutomationAndRecoveryWorker(
        p2c_repo, t_repo, sla_engine=sla_eng, phase1b_repo=p1b_repo, clock=clock, base_backoff_seconds=10
    )

    async def run() -> None:
        # 1. Crash after synchronous SLA commit -> outbox unpublished -> next crash fails after SLA check -> restart completes idempotently
        clock.now = datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc)
        t1, _ = await t_svc.create_ticket(
            _cust("cust-crash"),
            TicketCreateRequest(
                customer_id="cust-crash",
                category_id="cat_cr",
                domain_category=DomainCategory.GENERAL,
                subject="Crash after commit test",
                description="General orderless support",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.LOW,
                idempotency_key="cr-1",
            ),
        )
        r1 = await worker_crash.reconcile_sla_lifecycle_recovery()
        assert r1["failed_count"] == 1
        assert r1["published_count"] == 0

        # DEF-2C-03: Failed consumer row backs off (+10s) so unrelated events are not starved; advance clock to retry
        clock.now = datetime(2026, 12, 16, 12, 0, 15, tzinfo=timezone.utc)
        r2 = await worker_clean.reconcile_sla_lifecycle_recovery()
        assert r2["failed_count"] == 0
        assert r2["published_count"] >= 1
        assert len(await p2b_repo.list_sla_instances_for_ticket(t1.id)) == 2  # still exactly 2 timers

        # 2. Retry exhaustion with exponential backoff -> DLQ after max_attempts
        clock.now = datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc)
        from customer_support.domain.phase2c_models import SupportJob
        bad_job = SupportJob(
            id="job_exhaust_1",
            kind="UNSUPPORTED_KIND_FOR_TEST",
            dedupe_key="EXHAUST:1",
            state=JobState.PENDING,
            run_at="2026-12-16T12:00:00Z",
            payload={"correlation_id": "corr-ex-1"},
            attempts=0,
            max_attempts=3,
            created_at="2026-12-16T12:00:00Z",
            updated_at="2026-12-16T12:00:00Z",
        )
        await p2c_repo.enqueue_job(bad_job)

        # Attempt 1 -> fails & schedules backoff +10s
        res1 = await worker_clean.run_once(svc_p, include_sla_recovery=False)
        assert res1["retried_jobs"] == 1 and res1["dead_lettered_jobs"] == 0
        # Before +10s -> not yet due
        clock.now = datetime(2026, 12, 16, 12, 0, 5, tzinfo=timezone.utc)
        assert (await worker_clean.run_once(svc_p, include_sla_recovery=False))["claimed_jobs"] == 0
        # At +10s -> Attempt 2 fails & schedules backoff +20s
        clock.now = datetime(2026, 12, 16, 12, 0, 10, tzinfo=timezone.utc)
        res2 = await worker_clean.run_once(svc_p, include_sla_recovery=False)
        assert res2["retried_jobs"] == 1
        # At +30s -> Attempt 3 hits max_attempts=3 -> moves to DEAD_LETTER
        clock.now = datetime(2026, 12, 16, 12, 0, 35, tzinfo=timezone.utc)
        res3 = await worker_clean.run_once(svc_p, include_sla_recovery=False)
        assert res3["dead_lettered_jobs"] == 1
        dlqs = await p2c_repo.list_dead_letter_jobs()
        assert any(d.original_dedupe_key == "EXHAUST:1" for d in dlqs)

    asyncio.run(run())
