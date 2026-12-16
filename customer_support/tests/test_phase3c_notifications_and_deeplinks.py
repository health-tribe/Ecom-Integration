"""Phase 3C tests: Notification Templates, Independent Outbox Consumer, Retries/DLQ & Deep Links (Python 3.9)."""
import asyncio
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, Optional

from fastapi import FastAPI, Header
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.automation.ingestion import EventIngestionService
from customer_support.domain.automation.rules import AutomationRuleService
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    EventSource,
    MessageVisibility,
    NotificationChannel,
    NotificationDeliveryState,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, TicketCreateRequest
from customer_support.domain.notifications.service import (
    NotificationDispatcher,
    NotificationTemplateService,
    seed_reference_templates_for_tests,
)
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import FailClosedNotificationDeliveryProvider
from customer_support.integrations.notification_adapters import InMemoryNotificationDeliveryProvider
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _actor(role: SupportRole, aid: str, *pids: str) -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype = PrincipalType.CUSTOMER
        ep: Optional[str] = "ep-1"
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype = PrincipalType.PARTNER
        ep = None
    elif role == SupportRole.INTERNAL_SERVICE:
        atype = PrincipalType.INTERNAL_SERVICE
        ep = None
    else:
        atype = PrincipalType.ADMIN
        ep = None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=ep,
    )


def _setup(tmp_path: Path, name: str = "phase3c.db") -> Dict[str, Any]:
    db_path = str(tmp_path / name)
    clock = _Clock(datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc))
    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p3c = SQLitePhase3CRepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-3c",
        policy_version_id="pv-3c-1",
        version=1,
        rules={"reopen_allowed": True},
        category_id="cat_3c",
    )
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)
    provider = InMemoryNotificationDeliveryProvider(allow_test_reference=True)
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    dispatcher = NotificationDispatcher(
        p3c, core, provider, base_backoff_seconds=10, max_attempts=3, clock=clock
    )
    t_svc = TicketService(core, ident, pol_prov, sla_engine=sla_eng)
    asyncio.run(seed_reference_templates_for_tests(p3c))
    return {
        "clock": clock,
        "core": core,
        "p1b": p1b,
        "p2b": p2b,
        "p2c": p2c,
        "p3c": p3c,
        "provider": provider,
        "tpl_svc": tpl_svc,
        "dispatcher": dispatcher,
        "t_svc": t_svc,
        "sla_pol": sla_pol,
        "sla_eng": sla_eng,
    }


def _mk_client(env: Dict[str, Any], principals: Dict[str, SupportPrincipal], worker: Any = None) -> TestClient:
    async def dep(authorization: Optional[str] = Header(default=None)) -> SupportPrincipal:
        if not authorization or authorization not in principals:
            from fastapi import HTTPException
            raise HTTPException(status_code=401, detail="Unauthorized")
        return principals[authorization]

    app = FastAPI()
    app.include_router(
        create_support_router(
            env["t_svc"],
            principal_dependency=dep,
            sla_policy_service=env["sla_pol"],
            sla_engine=env["sla_eng"],
            automation_worker=worker or AutomationAndRecoveryWorker(env["p2c"], env["core"], sla_engine=env["sla_eng"], clock=env["clock"]),
            notification_template_service=env["tpl_svc"],
            notification_dispatcher=env["dispatcher"],
        )
    )
    return TestClient(app)


def test_independent_outbox_fanout_zero_pii_templates_and_internal_note_suppression(
    tmp_path: Path,
) -> None:
    """Verify DEF-2C-02 dual-consumer fan-out (SLA_RECOVERY + NOTIFICATION_DISPATCHER), zero-PII & internal note suppression."""
    env = _setup(tmp_path, "p3c_fanout.db")
    sup = _actor(SupportRole.SUPER_ADMIN, "sa-1")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    ops1 = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")

    async def _run() -> None:
        # Unsafe script template rejected
        with pytest.raises(ValidationError):
            await env["tpl_svc"].upsert_template(
                ops1,
                code="BAD_TPL",
                channel=NotificationChannel.EMAIL,
                subject_template="Hi",
                body_template="<script>alert(1)</script>",
            )

        cal = await env["sla_pol"].create_calendar(
            sup, code="UTC_ALL", name="UTC 24x7", timezone_name="UTC", is_continuous_24x7=True
        )
        spol = await env["sla_pol"].create_policy(
            sup,
            code="POL_3C",
            name="Standard",
            calendar_id=cal.id,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 300, "RESOLUTION": 3600},
        )
        await env["sla_pol"].publish_policy(sup, spol.id, expected_row_version=spol.row_version)

        t1, _ = await env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_3c",
                domain_category=DomainCategory.GENERAL,
                subject="Need invoice copy",
                description="Private diagnostic notes should stay hidden",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.LOW,
                idempotency_key="ntf-t1",
                metadata={"diagnosis": "SENSITIVE_DIAGNOSIS_DO_NOT_LEAK", "customer_email": "alice@example.com"},
            ),
        )
        # Agent posts INTERNAL_ONLY note + CUSTOMER_PUBLIC reply
        await env["t_svc"].post_message(
            ag1,
            t1.id,
            visibility=MessageVisibility.INTERNAL_ONLY,
            body="CONFIDENTIAL_INTERNAL_NOTE patient lab risk",
            client_message_id="m-int-1",
        )
        await env["t_svc"].post_message(
            ag1,
            t1.id,
            visibility=MessageVisibility.CUSTOMER_PUBLIC,
            body="Your invoice is ready",
            client_message_id="m-pub-1",
        )

        worker = AutomationAndRecoveryWorker(
            env["p2c"], env["core"], sla_engine=env["sla_eng"], clock=env["clock"]
        )
        # 1. NOTIFICATION_DISPATCHER runs FIRST — must NOT block SLA_RECOVERY!
        out_res = await env["dispatcher"].process_outbox_notifications(env["p2c"])
        assert out_res["enqueued"] == 2  # TICKET_CREATED + CUSTOMER_PUBLIC reply (INTERNAL_ONLY suppressed!)
        deliv_res = await env["dispatcher"].dispatch_pending_deliveries()
        assert deliv_res["sent"] == 2

        # 2. SLA_RECOVERY runs SECOND on the exact same TICKET_CREATED / MESSAGE_POSTED outbox events!
        sla_rec = await worker.reconcile_sla_lifecycle_recovery()
        assert sla_rec["published_count"] >= 2

        # 3. Verify zero PII / zero internal notes / zero emails leaked into delivered notification payloads
        assert len(env["provider"].sent_messages) == 2
        for msg in env["provider"].sent_messages:
            serialized = repr(msg)
            assert "CONFIDENTIAL_INTERNAL_NOTE" not in serialized
            assert "SENSITIVE_DIAGNOSIS_DO_NOT_LEAK" not in serialized
            assert "alice@example.com" not in serialized
            assert msg["recipient_ref"] == "usr:cust-1"

    asyncio.run(_run())


def test_notification_failure_isolation_retries_dlq_replay_and_automation_wiring_http(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Verify retries, permanent DLQ, ticket isolation on gateway outage, HTTP replay & worker ENQUEUE_NOTIFICATION."""
    env = _setup(tmp_path, "p3c_retry.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    tech1 = _actor(SupportRole.TECHNICAL_ADMIN, "tech-1")
    ops1 = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    sa1 = _actor(SupportRole.SUPER_ADMIN, "sa-1")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-ntf")

    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_3c",
                domain_category=DomainCategory.GENERAL,
                subject="Notification resilience test",
                description="Orderless test",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.LOW,
                idempotency_key="ntf-fail-1",
            ),
        )
    )[0]

    async def _run_dlq() -> Any:
        # Enqueue one delivery and exhaust max_attempts=3 -> moves to DEAD_LETTER without breaking ticket
        d = await env["dispatcher"].enqueue_for_ticket(
            svc_p,
            ticket_id=t1.id,
            template_code="TKT_CREATED",
            channel="IN_APP_PUSH",
            dedupe_key="dlq-test-1",
            context={"ticket_id": t1.id},
        )
        env["provider"].fail_transient_count["dlq-test-1"] = 5
        for step_sec in (0, 15, 45):
            env["clock"].now = datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc) + timedelta(seconds=step_sec)
            await env["dispatcher"].dispatch_pending_deliveries()

        cur_d = await env["p3c"].get_delivery(d.id)
        assert cur_d is not None and cur_d.state == NotificationDeliveryState.DEAD_LETTER
        assert cur_d.attempts == 3
        # Ticket remains completely unaffected & readable!
        tk = await env["core"].get_ticket(t1.id)
        assert tk is not None and tk.id == t1.id
        return cur_d

    dlq_item = asyncio.run(_run_dlq())

    # Admin inspects Group 13 /admin/notifications/deliveries, replays via HTTP -> SENT cleanly
    client = _mk_client(env, {"tok-tech": tech1, "tok-cust": cust1})
    assert client.get("/api/v1/support/admin/notifications/deliveries", headers={"Authorization": "tok-cust"}).status_code == 403

    r_list = client.get("/api/v1/support/admin/notifications/deliveries?state=DEAD_LETTER", headers={"Authorization": "tok-tech"})
    assert r_list.status_code == 200
    assert r_list.headers.get("cache-control") == "no-store"
    assert any(x["id"] == dlq_item.id for x in r_list.json())

    r_rep = client.post(
        f"/api/v1/support/admin/notifications/deliveries/{dlq_item.id}/replay",
        headers={"Authorization": "tok-tech"},
    )
    assert r_rep.status_code == 200 and r_rep.json()["state"] == "PENDING"
    env["provider"].fail_transient_count.clear()
    env["clock"].now = env["clock"].now + timedelta(seconds=120)
    r_disp = client.post("/api/v1/support/internal/notifications/dispatch", headers={"Authorization": "tok-tech"})
    assert r_disp.status_code == 200 and r_disp.json()["delivery"]["sent"] >= 1
    after_d = asyncio.run(env["p3c"].get_delivery(dlq_item.id))
    assert after_d is not None and after_d.state == NotificationDeliveryState.SENT

    # Automation ENQUEUE_NOTIFICATION action wired through NotificationDispatcher!
    async def _run_auto() -> None:
        rule_svc = AutomationRuleService(env["p2c"], clock=env["clock"])
        ingest = EventIngestionService(env["p2c"], clock=env["clock"])
        worker = AutomationAndRecoveryWorker(
            env["p2c"],
            env["core"],
            sla_engine=env["sla_eng"],
            notification_dispatcher=env["dispatcher"],
            clock=env["clock"],
        )
        r = await rule_svc.create_rule_draft(
            ops1,
            code="AUTO_NTF_DISP",
            name="Notify on refund completed",
            event_type="REFUND_COMPLETED",
            conditions={"field": "event_type", "op": "EQ", "value": "REFUND_COMPLETED"},
            actions=(
                {"type": "ENQUEUE_NOTIFICATION", "template_code": "TKT_CREATED", "channel": "IN_APP_PUSH"},
            ),
        )
        await rule_svc.publish_rule(sa1, r.id, expected_row_version=r.row_version)
        await ingest.ingest_event(
            svc_p,
            source=EventSource.PAYMENTS.value,
            source_event_id="ev-auto-ntf-1",
            event_type="REFUND_COMPLETED",
            schema_version=1,
            entity_type=EntityType.PAYMENT.value,
            entity_id="pay-auto-1",
            correlation_id="corr-ntf",
            payload={"ticket_id": t1.id, "customer_id": "cust-1"},
        )
        res = await worker.run_once(svc_p, include_sla_recovery=False)
        assert res["completed_jobs"] >= 1
        delivs = await env["p3c"].list_deliveries(ticket_id=t1.id)
        assert any(x.dedupe_key.startswith("NOTIF_AUTO:") for x in delivs)

    asyncio.run(_run_auto())

    # Fail-closed provider & HT_ENV=production guards
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedNotificationDeliveryProvider().send("k", "EMAIL", "u:1", None, "hi", {}))

    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        NotificationDispatcher(env["p3c"], env["core"], env["provider"], deep_link_secret=b"0123456789abcdef")


def test_deep_link_ownership_expiry_tamper_protection_and_partner_isolation_http(
    tmp_path: Path,
) -> None:
    """Verify M06 deep-link ownership, tampering, expiry & partner delivery isolation."""
    env = _setup(tmp_path, "p3c_dl.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    part1 = _actor(SupportRole.PARTNER_ADMIN, "p1-adm", "partner-1")
    part2 = _actor(SupportRole.PARTNER_ADMIN, "p2-adm", "partner-other")
    ag_p2 = _actor(SupportRole.CUSTOMER_CARE, "ag-p2", "partner-other")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-dl")

    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_3c",
                domain_category=DomainCategory.COMMERCE,
                subject="Delivery check",
                description="Order check",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.LOW,
                idempotency_key="dl-t1",
            ),
        )
    )[0]

    dl_cust = asyncio.run(
        env["dispatcher"].enqueue_for_ticket(
            svc_p,
            ticket_id=t1.id,
            template_code="TKT_CREATED",
            channel="IN_APP_PUSH",
            dedupe_key="dl-c1",
            partner_id="partner-1",
            recipient_type="CUSTOMER",
        )
    )
    dl_part = asyncio.run(
        env["dispatcher"].enqueue_for_ticket(
            svc_p,
            ticket_id=t1.id,
            template_code="PARTNER_CASE_ALERT",
            channel="PARTNER_EMAIL_LINK",
            dedupe_key="dl-p1",
            partner_id="partner-1",
            recipient_type="PARTNER",
            target_screen="PARTNER_CASE_DETAIL",
        )
    )
    assert dl_cust.deep_link_token is not None
    assert dl_part.deep_link_token is not None

    client = _mk_client(
        env,
        {"tok-c1": cust1, "tok-c2": cust2, "tok-p1": part1, "tok-p2": part2, "tok-ag-p2": ag_p2},
    )
    # 1. Unauthenticated / foreign customer / tampered / partner opening customer link rejected!
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}").status_code == 401
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}", headers={"Authorization": "tok-c2"}).status_code == 403
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}", headers={"Authorization": "tok-p1"}).status_code == 403
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}tamper", headers={"Authorization": "tok-c1"}).status_code == 403

    # Owning customer resolves cleanly
    r_ok = client.get(
        f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}",
        headers={"Authorization": "tok-c1"},
    )
    assert r_ok.status_code == 200 and r_ok.json()["ticket_id"] == t1.id

    # Partner deep link: partner-1 ok; partner-other & cust-1 denied
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_part.deep_link_token}", headers={"Authorization": "tok-p1"}).status_code == 200
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_part.deep_link_token}", headers={"Authorization": "tok-p2"}).status_code == 403
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_part.deep_link_token}", headers={"Authorization": "tok-c1"}).status_code == 403

    # Scoped agent for partner-other cannot list partner-1 deliveries
    assert client.get("/api/v1/support/admin/notifications/deliveries", headers={"Authorization": "tok-ag-p2"}).json() == []

    # Expired token rejected
    env["clock"].now = env["clock"].now + timedelta(hours=26)
    assert client.get(f"/api/v1/support/notifications/deep-link/{dl_cust.deep_link_token}", headers={"Authorization": "tok-c1"}).status_code == 403
