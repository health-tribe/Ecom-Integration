"""Phase 2C Tests: Trusted Event Ingestion, Idempotency/Conflict, Rule Governance, Simulation, Kill Switch & DLQ."""
import asyncio
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, FrozenSet, Optional, Tuple

from fastapi import FastAPI
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.automation import (
    AutomationAndRecoveryWorker,
    AutomationRuleService,
    EventIngestionService,
)
from customer_support.domain.automation.worker import sanitize_dlq_error
from customer_support.domain.enums import (
    AutomationRuleStatus,
    AutomationRunState,
    EventInboxState,
    JobState,
    PrincipalType,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    IdempotencyConflictError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.sla.calendar import parse_utc
from customer_support.domain.phase2c_models import SupportJob
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _service_principal(
    actor_id: str = "svc-ecom", partner_ids: FrozenSet[str] = frozenset()
) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.INTERNAL_SERVICE,
        role=SupportRole.INTERNAL_SERVICE,
        partner_ids=partner_ids,
    )


def _admin_principal(
    role: SupportRole, actor_id: str = "adm-1", partner_ids: FrozenSet[str] = frozenset()
) -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=actor_id,
        actor_type=PrincipalType.ADMIN,
        role=role,
        partner_ids=partner_ids,
    )


def _build_stack(tmp_path: Path, now_dt: datetime) -> Tuple[Any, ...]:
    db_path = str(tmp_path / "p2c_ingest.db")
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)
    p2b_repo = SQLitePhase2BRepository(t_repo)
    p2c_repo = SQLitePhase2CRepository(t_repo)

    def clock() -> datetime:
        return now_dt

    ingest = EventIngestionService(p2c_repo, clock=clock)
    rules = AutomationRuleService(p2c_repo, clock=clock)
    worker = AutomationAndRecoveryWorker(
        p2c_repo,
        t_repo,
        phase1b_repo=p1b_repo,
        clock=clock,
        base_backoff_seconds=5,
    )
    t_svc = TicketService(
        t_repo,
        InMemoryReferenceIdentityProvider(allow_test_reference=True),
        InMemoryReferencePolicyProvider(allow_test_reference=True),
    )
    return t_repo, p1b_repo, p2b_repo, p2c_repo, ingest, rules, worker, t_svc


def test_event_ingestion_auth_dedupe_conflict_and_refund_fallback(tmp_path: Path) -> None:
    now_dt = datetime(2026, 12, 16, 8, 0, 0, tzinfo=timezone.utc)
    _, _, _, p2c_repo, ingest, _, _, _ = _build_stack(tmp_path, now_dt)

    svc_p = _service_principal()
    care_p = _admin_principal(SupportRole.CUSTOMER_CARE, "care-1")
    tech_p = _admin_principal(SupportRole.TECHNICAL_ADMIN, "tech-1")
    cust_p = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )
    partner_svc = _service_principal("svc-p1", partner_ids=frozenset({"partner-1"}))

    async def run() -> None:
        # Unauthenticated & human actors cannot ingest internal events
        for bad in (None, care_p, tech_p, cust_p):
            raised = False
            try:
                await ingest.ingest_event(
                    bad,
                    source="PAYMENTS",
                    source_event_id="ev-unauth",
                    event_type="REFUND_FAILED",
                    entity_type="PAYMENT",
                    entity_id="pay-1",
                )
            except Exception:
                raised = True
            assert raised

        # Partner-scoped producer cannot emit cross-partner event
        cross_denied = False
        try:
            await ingest.ingest_event(
                partner_svc,
                source="SHOPIFY_PROJECTION",
                source_event_id="ev-cross-partner",
                event_type="ORDER_CREATION_FAILED",
                entity_type="ORDER",
                entity_id="ord-x",
                partner_id="partner-2",
            )
        except AuthorizationDeniedError:
            cross_denied = True
        assert cross_denied

        # Valid ingest with REFUND_SNAPSHOT missing source_occurred_at -> falls back to payload.created_at (AUT-02)
        entry, outcome = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ref-ev-100",
            event_type="REFUND_SNAPSHOT",
            entity_type="REFUND",
            entity_id="ref-100",
            correlation_id="corr-ref-100",
            payload={"created_at": "2026-12-16T07:45:00Z", "amount": "499.00"},
        )
        assert outcome == "INGESTED"
        assert entry.state == EventInboxState.PENDING
        assert entry.source_occurred_at is not None
        assert parse_utc(entry.source_occurred_at) == parse_utc("2026-12-16T07:45:00Z")

        # Exact duplicate delivery -> DUPLICATE, same inbox row, zero duplicate job
        dup_entry, dup_outcome = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="ref-ev-100",
            event_type="REFUND_SNAPSHOT",
            entity_type="REFUND",
            entity_id="ref-100",
            correlation_id="corr-ref-100",
            payload={"created_at": "2026-12-16T07:45:00Z", "amount": "499.00"},
        )
        assert dup_outcome == "DUPLICATE"
        assert dup_entry.id == entry.id
        counts = await p2c_repo.get_health_counts()
        assert counts["inbox_pending"] == 1
        assert counts["jobs_pending"] == 1

        # Same source_event_id with modified payload -> 409 IDEMPOTENCY_CONFLICT
        conflict_raised = False
        try:
            await ingest.ingest_event(
                svc_p,
                source="SHOPIFY_PROJECTION",
                source_event_id="ref-ev-100",
                event_type="REFUND_SNAPSHOT",
                entity_type="REFUND",
                entity_id="ref-100",
                correlation_id="corr-ref-100",
                payload={"created_at": "2026-12-16T07:45:00Z", "amount": "999.00"},
            )
        except IdempotencyConflictError:
            conflict_raised = True
        assert conflict_raised

    asyncio.run(run())


def test_rule_governance_anti_loop_financial_block_simulation_and_kill_switch(tmp_path: Path) -> None:
    now_dt = datetime(2026, 12, 16, 9, 0, 0, tzinfo=timezone.utc)
    t_repo, _, _, _, ingest, rules, worker, _ = _build_stack(tmp_path, now_dt)

    tech_p = _admin_principal(SupportRole.TECHNICAL_ADMIN, "tech-1")
    ops_p = _admin_principal(SupportRole.OPERATIONS_ADMIN, "ops-1")
    care_p = _admin_principal(SupportRole.CUSTOMER_CARE, "care-1")
    svc_p = _service_principal()

    async def run() -> None:
        # 1. Customer care rejected from creating rules
        try:
            await rules.create_rule_draft(
                care_p,
                code="AUTO_BAD",
                name="Blocked",
                event_type="DELIVERY_MILESTONE",
                conditions={"field": "delivery_status", "op": "EQ", "value": "DELAYED"},
                actions=({"type": "ADD_SYSTEM_MESSAGE", "body": "x"},),
            )
            assert False, "Expected AuthorizationDeniedError"
        except AuthorizationDeniedError:
            pass

        # 2. Financial/cancellation/auto-close actions & loops rejected at rule validation time
        for bad_action in (
            {"type": "EXECUTE_REFUND", "amount": "100"},
            {"type": "WALLET_CREDIT_AUTO", "amount": "50"},
            {"type": "TRANSITION_STATUS", "to_status": "CLOSED"},
            {"type": "ADD_SYSTEM_MESSAGE", "emit_event_type": "DELIVERY_MILESTONE"},
        ):
            rejected = False
            try:
                await rules.create_rule_draft(
                    tech_p,
                    code="AUTO_FIN_BLOCK",
                    name="Financial blocked",
                    event_type="DELIVERY_MILESTONE",
                    conditions={"field": "delivery_status", "op": "EQ", "value": "DELAYED"},
                    actions=(bad_action,),
                )
            except (PolicyViolationError, ValidationError):
                rejected = True
            assert rejected, f"Expected action rejection for {bad_action}"

        # 3. Create DRAFT rule, simulate side-effect-free, then publish
        draft = await rules.create_rule_draft(
            ops_p,
            code="AUTO_DELIVERY_NOTE",
            name="Add internal alert on delayed delivery",
            event_type="DELIVERY_MILESTONE",
            conditions={"field": "delivery_status", "op": "EQ", "value": "DELAYED"},
            actions=(
                {
                    "type": "CREATE_PROACTIVE_TICKET",
                    "trigger_code": "PROACTIVE_DELIVERY_DELAYED",
                    "domain_category": "DELIVERY",
                    "priority": "P2",
                    "severity": "MEDIUM",
                },
            ),
            cooldown_seconds=300,
        )
        assert draft.status == AutomationRuleStatus.DRAFT
        assert draft.version == 1

        # OPS cannot publish (requires TECH / SUPER)
        try:
            await rules.publish_rule(ops_p, draft.id)
            assert False, "Expected AuthorizationDeniedError"
        except AuthorizationDeniedError:
            pass

        # Ingest sample event for simulation BEFORE rule publication
        ev_delayed, _ = await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="dlv-sim-1",
            event_type="DELIVERY_MILESTONE",
            entity_type="SHIPMENT",
            entity_id="ship-sim-1",
            payload={"delivery_status": "DELAYED", "customer_id": "cust-sim-1", "auto_create": False},
        )
        sim = await rules.simulate_rule(tech_p, draft.id)
        assert sim["side_effects"] is False
        assert sim["matched_count"] == 1
        assert await t_repo.list_customer_tickets("cust-sim-1") == []
        sim_runs = await rules.list_runs(tech_p, rule_id=draft.id, state=AutomationRunState.SIMULATED)
        assert len(sim_runs) == 1

        # Publish rule -> immutable (re-publishing fails)
        pub = await rules.publish_rule(tech_p, draft.id, expected_row_version=draft.row_version)
        assert pub.status == AutomationRuleStatus.PUBLISHED
        assert pub.active is True

        try:
            await rules.publish_rule(tech_p, pub.id, expected_row_version=pub.row_version)
            assert False, "Expected PolicyViolationError for immutable published rule"
        except PolicyViolationError:
            pass

        # Global kill switch halts event rule processing cleanly
        await rules.set_global_kill_switch(ops_p, enabled=True, reason="Emergency stop")
        res_killed = await worker.run_once(svc_p, worker_id="w-kill")
        assert res_killed["skipped_events"] == 1
        assert await t_repo.list_customer_tickets("cust-sim-1") == []
        assert (await ingest.get_event(tech_p, ev_delayed.id)).state == EventInboxState.SKIPPED

        # Turn off global kill switch, enable per-rule kill switch -> rule does not run
        await rules.set_global_kill_switch(ops_p, enabled=False, reason="Resume")
        await rules.toggle_rule_kill_switch(ops_p, pub.id, enabled=True, reason="Rule paused")
        await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="dlv-rule-kill-2",
            event_type="DELIVERY_MILESTONE",
            entity_type="SHIPMENT",
            entity_id="ship-sim-2",
            payload={"delivery_status": "DELAYED", "customer_id": "cust-sim-1", "auto_create": False},
        )
        res_rule_paused = await worker.run_once(svc_p, worker_id="w-kill-2")
        assert res_rule_paused["rules_executed"] == 0
        assert await t_repo.list_customer_tickets("cust-sim-1") == []

        # Enable rule -> executes & creates ticket
        await rules.toggle_rule_kill_switch(tech_p, pub.id, enabled=False, reason="Re-enable")
        await ingest.ingest_event(
            svc_p,
            source="SHOPIFY_PROJECTION",
            source_event_id="dlv-active-3",
            event_type="DELIVERY_MILESTONE",
            entity_type="SHIPMENT",
            entity_id="ship-sim-3",
            payload={"delivery_status": "DELAYED", "customer_id": "cust-sim-1", "auto_create": False},
        )
        res_ok = await worker.run_once(svc_p, worker_id="w-ok")
        assert res_ok["rules_executed"] == 1
        cust_tickets = await t_repo.list_customer_tickets("cust-sim-1")
        assert len(cust_tickets) == 1

    asyncio.run(run())


def test_dlq_redaction_rbac_and_replay_via_http(tmp_path: Path) -> None:
    now_dt = datetime(2026, 12, 16, 10, 0, 0, tzinfo=timezone.utc)
    _, _, _, p2c_repo, ingest, rules, worker, t_svc = _build_stack(tmp_path, now_dt)

    tech_p = _admin_principal(SupportRole.TECHNICAL_ADMIN, "tech-dlq")
    ops_p = _admin_principal(SupportRole.OPERATIONS_ADMIN, "ops-dlq")
    svc_p = _service_principal("svc-dlq")

    current_principal: Any = {"p": tech_p}

    def dep() -> Optional[SupportPrincipal]:
        return current_principal["p"]

    router = create_support_router(
        t_svc,
        principal_dependency=dep,
        event_ingestion_service=ingest,
        automation_rule_service=rules,
        automation_worker=worker,
    )
    app = FastAPI()
    app.include_router(router)
    client = TestClient(app)

    async def seed_dlq() -> str:
        job = SupportJob(
            id="job_dlq_seed_1",
            kind="PROCESS_INBOX_EVENT",
            dedupe_key="INBOX:PAYMENTS:ev-dlq-1",
            state=JobState.PENDING,
            run_at="2026-12-16T10:00:00Z",
            payload={"event_id": "ev_missing_1", "token": "secret_val"},
            attempts=0,
            max_attempts=1,
            created_at="2026-12-16T10:00:00Z",
            updated_at="2026-12-16T10:00:00Z",
        )
        await p2c_repo.enqueue_job(job)
        claimed = await p2c_repo.claim_due_jobs(worker_id="w1", now_utc="2026-12-16T10:00:00Z")
        assert len(claimed) == 1
        sanitized = sanitize_dlq_error(
            RuntimeError("Failed calling gateway Bearer abcSecretToken123 for user@example.com")
        )
        _, dlq = await p2c_repo.fail_or_dead_letter_job(
            claimed[0].id,
            fencing_token=claimed[0].fencing_token,
            now_utc="2026-12-16T10:00:01Z",
            next_run_at="2026-12-16T10:00:10Z",
            failure_code="RuntimeError",
            sanitized_error=sanitized,
        )
        assert dlq is not None
        return dlq.id

    dlq_id = asyncio.run(seed_dlq())

    # OPS cannot inspect or replay DLQ (TECH / SUPER only)
    current_principal["p"] = ops_p
    assert client.get("/api/v1/support/admin/automation/dlq").status_code == 403
    assert client.post(f"/api/v1/support/admin/automation/dlq/{dlq_id}/replay").status_code == 403

    # TECH lists sanitized DLQ (no secret bearer or customer email leaked)
    current_principal["p"] = tech_p
    dlq_resp = client.get("/api/v1/support/admin/automation/dlq")
    assert dlq_resp.status_code == 200
    assert dlq_resp.headers.get("cache-control") == "no-store"
    rows = dlq_resp.json()
    assert len(rows) == 1
    assert "abcSecretToken123" not in rows[0]["sanitized_error"]
    assert "user@example.com" not in rows[0]["sanitized_error"]
    assert rows[0]["original_dedupe_key"] == "INBOX:PAYMENTS:ev-dlq-1"

    # Replay preserves original_dedupe_key and prevents double replay (409 PolicyViolationError)
    rep = client.post(f"/api/v1/support/admin/automation/dlq/{dlq_id}/replay")
    assert rep.status_code == 200
    assert rep.json()["dedupe_key"] == "INBOX:PAYMENTS:ev-dlq-1"
    assert client.post(f"/api/v1/support/admin/automation/dlq/{dlq_id}/replay").status_code == 409

    # Internal health reports counts accurately
    current_principal["p"] = svc_p
    h = client.get("/api/v1/support/internal/health")
    assert h.status_code == 200
    assert h.json()["status"] == "READY"
    assert h.json()["counts"]["jobs_pending"] == 1
