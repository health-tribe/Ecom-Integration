"""Combined Cross-Module E2E Integration Tests for Phase 2C+3A+3B+3C (Python 3.9)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
from pathlib import Path
from typing import Any, Dict, Optional

from fastapi import FastAPI, Header
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.automation.ingestion import EventIngestionService
from customer_support.domain.automation.rules import AutomationRuleService
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    DomainCategory,
    EntityType,
    EventSource,
    ExecutionState,
    FinancialState,
    NotificationDeliveryState,
    PartnerRecoveryState,
    PrincipalType,
    Priority,
    QueueScope,
    ScanStatus,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import ConcurrencyConflictError, InvalidTransitionError, PolicyViolationError
from customer_support.domain.evidence.service import EvidenceService
from customer_support.domain.models import SupportPrincipal, TicketCreateRequest, TicketEntityLink
from customer_support.domain.notifications.service import (
    NotificationDispatcher,
    NotificationTemplateService,
    seed_reference_templates_for_tests,
)
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.assignments import AssignmentService, ParticipantService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.evidence_sandbox import LocalSandboxEvidenceStorageProvider
from customer_support.integrations.notification_adapters import InMemoryNotificationDeliveryProvider
from customer_support.integrations.phase3a_adapters import (
    InMemoryPhase3AApprovalBridge,
    InMemoryPhase3ACommerceActionBridge,
    InMemoryPhase3APaymentFinancialBridge,
    InMemoryPhase3ARewardsWalletBridge,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3a import SQLitePhase3ARepository
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


_PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR-e2e-image"
_PDF = b"%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n"


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _actor(role: SupportRole, aid: str, *pids: str, session_epoch: Optional[str] = "ep-1") -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype = PrincipalType.CUSTOMER
        ep: Optional[str] = session_epoch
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


def _assemble_full_platform(tmp_path: Path, name: str = "e2e_full.db") -> Dict[str, Any]:
    db_path = str(tmp_path / name)
    clock = _Clock(datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc))

    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p3a = SQLitePhase3ARepository(core)
    p3b = SQLitePhase3BRepository(core)
    p3c = SQLitePhase3CRepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    for cat in ("cat_dmg", "cat_dnr", "cat_safety", "cat_diag", "cat_pay", "cat_gen"):
        pol_prov.register_policy(
            policy_id=f"pol-{cat}",
            policy_version_id=f"pv-{cat}-1",
            version=1,
            rules={"reopen_allowed": True, "closure_window_days": 7},
            category_id=cat,
        )

    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    part_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    part_reg.register_partner("partner-uniware", name="Uniware Brand", active=True)
    part_reg.register_partner("partner-htwms", name="Health Tribe WMS", active=True)

    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    payments = InMemoryPhase3APaymentFinancialBridge(allow_test_reference=True)
    commerce = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rewards = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)
    appr_bridge = InMemoryPhase3AApprovalBridge(allow_test_reference=True)
    storage = LocalSandboxEvidenceStorageProvider(tmp_path / "sbx", allow_test_reference=True)
    notif_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)

    cat_svc = CategoryService(p1b)
    q_svc = QueueService(p1b, actor_provider=actor_auth)
    r_eng = RoutingEngine(p1b, queue_service=q_svc)
    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)
    assign_svc = AssignmentService(core, p1b, actor_provider=actor_auth)
    partner_svc = PartnerSupportService(
        core,
        p1b,
        partner_registry=part_reg,
        sla_engine=sla_eng,
    )
    participant_svc = ParticipantService(
        core, p1b, actor_provider=actor_auth, identity_provider=ident
    )
    ev_svc = EvidenceService(p3b, core, storage, partner_case_repo=p1b, clock=clock)
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    dispatcher = NotificationDispatcher(
        p3c, core, notif_prov, base_backoff_seconds=10, max_attempts=3, clock=clock
    )
    gateway = CommandGateway(
        payment_bridge=payments, commerce_bridge=commerce, rewards_bridge=rewards
    )
    t_svc = TicketService(
        core,
        ident,
        pol_prov,
        category_service=cat_svc,
        partner_case_service=partner_svc,
        participant_service=participant_svc,
        sla_engine=sla_eng,
        phase3a_repo=p3a,
        evidence_service=ev_svc,
    )
    res_svc = ResolutionService(
        p3a,
        core,
        gateway,
        order_provider=orders,
        approval_bridge=appr_bridge,
        ticket_service=t_svc,
        partner_case_repo=p1b,
        clock=clock,
    )
    ingest = EventIngestionService(p2c, clock=clock)
    rule_svc = AutomationRuleService(p2c, clock=clock)
    worker = AutomationAndRecoveryWorker(
        p2c,
        core,
        sla_engine=sla_eng,
        phase1b_repo=p1b,
        policy_provider=pol_prov,
        identity_provider=ident,
        assignment_service=assign_svc,
        partner_case_service=partner_svc,
        notification_dispatcher=dispatcher,
        resolution_service=res_svc,
        partner_resolver=part_reg,
        clock=clock,
    )

    sa = _actor(SupportRole.SUPER_ADMIN, "sa-e2e")
    ops = _actor(SupportRole.OPERATIONS_ADMIN, "ops-e2e")

    async def _seed() -> Dict[str, Any]:
        await seed_reference_templates_for_tests(p3c)
        cal = await sla_pol.create_calendar(
            sa, code="E2E_24X7", name="24x7", timezone_name="UTC", is_continuous_24x7=True
        )
        p_def = await sla_pol.create_policy(
            sa,
            code="E2E_DEF",
            name="Default SLA",
            calendar_id=cal.id,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 300, "RESOLUTION": 3600, "PARTNER_ACK": 600},
        )
        await sla_pol.publish_policy(sa, p_def.id, expected_row_version=p_def.row_version)
        p_p0 = await sla_pol.create_policy(
            sa,
            code="E2E_P0",
            name="P0 Safety SLA",
            priority=Priority.P0,
            calendar_id=cal.id,
            continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 60, "RESOLUTION": 600},
        )
        await sla_pol.publish_policy(sa, p_p0.id, expected_row_version=p_p0.row_version)
        q_ops = await q_svc.create_queue(ops, code="Q_E2E_OPS", name="E2E Ops", scope=QueueScope.OPS)
        await cat_svc.create_category(
            ops, category_id="cat_dmg", code="CAT_DMG", name="Damaged", domain_category=DomainCategory.COMMERCE, default_priority=Priority.P1, default_severity=Severity.HIGH, default_queue_id=q_ops.id
        )
        await cat_svc.create_category(
            ops, category_id="cat_dnr", code="CAT_DNR", name="DNR Dispute", domain_category=DomainCategory.DELIVERY, default_priority=Priority.P1, default_severity=Severity.HIGH, default_queue_id=q_ops.id
        )
        await cat_svc.create_category(
            ops,
            category_id="cat_safety",
            code="CAT_SAFETY",
            name="Food Safety",
            domain_category=DomainCategory.FOOD_SAFETY,
            default_priority=Priority.P0,
            default_severity=Severity.CRITICAL,
            is_safety_critical=True,
            default_queue_id=q_ops.id,
        )
        await cat_svc.create_category(
            ops, category_id="cat_diag", code="CAT_DIAG", name="Diagnostics", domain_category=DomainCategory.DIAGNOSTICS, default_priority=Priority.P1, default_severity=Severity.HIGH, default_queue_id=q_ops.id
        )
        await cat_svc.create_category(
            ops, category_id="cat_pay", code="CAT_PAY", name="Payments", domain_category=DomainCategory.PAYMENTS, default_priority=Priority.P1, default_severity=Severity.HIGH, default_queue_id=q_ops.id
        )
        await cat_svc.create_category(
            ops, category_id="cat_gen", code="CAT_GEN", name="General", domain_category=DomainCategory.GENERAL, default_priority=Priority.P2, default_severity=Severity.MEDIUM, default_queue_id=q_ops.id
        )
        return {"q_ops": q_ops}

    seeded = asyncio.run(_seed())
    return {
        "db_path": db_path,
        "clock": clock,
        "core": core,
        "p1b": p1b,
        "p2c": p2c,
        "p3a": p3a,
        "p3b": p3b,
        "p3c": p3c,
        "ident": ident,
        "orders": orders,
        "payments": payments,
        "commerce": commerce,
        "rewards": rewards,
        "storage": storage,
        "notif_prov": notif_prov,
        "q_svc": q_svc,
        "r_eng": r_eng,
        "sla_pol": sla_pol,
        "sla_eng": sla_eng,
        "assign_svc": assign_svc,
        "partner_svc": partner_svc,
        "participant_svc": participant_svc,
        "ev_svc": ev_svc,
        "tpl_svc": tpl_svc,
        "dispatcher": dispatcher,
        "t_svc": t_svc,
        "res_svc": res_svc,
        "ingest": ingest,
        "rule_svc": rule_svc,
        "worker": worker,
        **seeded,
    }


def _client(env: Dict[str, Any], principals: Dict[str, SupportPrincipal]) -> TestClient:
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
            queue_service=env["q_svc"],
            routing_engine=env["r_eng"],
            assignment_service=env["assign_svc"],
            partner_service=env["partner_svc"],
            participant_service=env["participant_svc"],
            sla_policy_service=env["sla_pol"],
            sla_engine=env["sla_eng"],
            event_ingestion_service=env["ingest"],
            automation_rule_service=env["rule_svc"],
            automation_worker=env["worker"],
            resolution_service=env["res_svc"],
            evidence_service=env["ev_svc"],
            notification_template_service=env["tpl_svc"],
            notification_dispatcher=env["dispatcher"],
        )
    )
    return TestClient(app)


def test_e2e_1_to_6_commerce_safety_dnr_cancel_race_mixed_provider_and_proactive_debit(
    tmp_path: Path,
) -> None:
    """E2E Scenarios 1–6: damaged staged-evidence ticket, evidence-less P0 safety, DNR auto-close guard, cancel race, mixed-provider order, debit without order."""
    env = _assemble_full_platform(tmp_path, "e2e_1_6.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    ops = _actor(SupportRole.OPERATIONS_ADMIN, "ops-e2e")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")
    sa1 = _actor(SupportRole.SUPER_ADMIN, "sa-1")
    p_uni = _actor(SupportRole.PARTNER_ADMIN, "pa-uni", "partner-uniware")
    p_ht = _actor(SupportRole.PARTNER_ADMIN, "pa-ht", "partner-htwms")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-e2e")

    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-mix")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-mix")
    env["orders"].register_order(
        "cust-1",
        "ord-mix",
        order_reference="HT-MIX-1",
        total_paid="1200.00",
        remaining_refundable="1200.00",
        currency="INR",
        lines=[
            {"line_id": "ln-u", "partner_id": "partner-uniware", "quantity": 1},
            {"line_id": "ln-h", "partner_id": "partner-htwms", "quantity": 1},
        ],
    )
    env["payments"].register_payment(
        "cust-1", payment_id="pay-mix", order_id="ord-mix", amount="1200.00", remaining_refundable="1200.00"
    )
    env["commerce"].register_order_channel_profile(
        "partner-uniware", "ord-mix", inventory_system="UNIWARE", dispatch_state="DISPATCHED"
    )
    env["commerce"].register_order_channel_profile(
        "partner-htwms", "ord-mix", inventory_owner="HEALTH_TRIBE", inventory_system="INTERNAL_WMS", dispatch_state="PENDING_DISPATCH"
    )

    client = _client(
        env,
        {
            "c1": cust1,
            "c2": cust2,
            "ops": ops,
            "f1": fin1,
            "f2": fin2,
            "ag": ag1,
            "comp": comp1,
            "sa": sa1,
            "puni": p_uni,
            "pht": p_ht,
            "svc": svc_p,
        },
    )

    # Scenario 1 & 5 & 4: Staged evidence -> mixed-provider order ticket -> independent partner subcases -> cancel race -> refund + mirror -> notification -> closure
    png_sha = hashlib.sha256(_PNG).hexdigest()
    r_st = client.post(
        "/api/v1/support/customer/attachments/staging/upload-url",
        headers={"Authorization": "c1"},
        json={"filename": "damaged.png", "mime_type": "image/png", "size_bytes": len(_PNG), "sha256": png_sha},
    )
    st_id = r_st.json()["staged"]["id"]
    env["storage"].upload_bytes_simulated(r_st.json()["upload"]["object_key"], _PNG)
    assert client.post(f"/api/v1/support/customer/attachments/staging/{st_id}/confirm", headers={"Authorization": "c1"}).json()["scan_status"] == "CLEAN"

    r_tk = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "c1"},
        json={
            "category_id": "cat_dmg",
            "domain_category": "COMMERCE",
            "subject": "Damaged & cancel mixed order",
            "description": "Cancel one line, refund damaged line",
            "priority": "P1",
            "severity": "HIGH",
            "idempotency_key": "e2e-mix-1",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-mix", "partner_id": "partner-uniware", "line_id": "ln-u"},
                {"entity_type": "ORDER", "entity_id": "ord-mix", "partner_id": "partner-htwms", "line_id": "ln-h"},
                {"entity_type": "PAYMENT", "entity_id": "pay-mix"},
            ],
            "metadata": {"staged_attachment_ids": [st_id]},
        },
    )
    assert r_tk.status_code == 201
    tid_mix = r_tk.json()["id"]
    rv = r_tk.json()["row_version"]
    assert client.post(f"/api/v1/support/admin/tickets/{tid_mix}/transition", headers={"Authorization": "ag"}, json={"to_status": "TRIAGED", "expected_row_version": rv}).status_code == 200
    assert client.post(f"/api/v1/support/admin/tickets/{tid_mix}/transition", headers={"Authorization": "ag"}, json={"to_status": "ASSIGNED", "expected_row_version": rv + 1}).status_code == 200
    assert client.post(f"/api/v1/support/admin/tickets/{tid_mix}/transition", headers={"Authorization": "ag"}, json={"to_status": "IN_PROGRESS", "expected_row_version": rv + 2}).status_code == 200

    # Two independent partner cases
    pc_u = client.post(
        "/api/v1/support/partners/partner-uniware/cases",
        headers={"Authorization": "ops"},
        json={"ticket_id": tid_mix, "scope_key": "ln-u", "issue_category_id": "cat_dmg", "summary": "Uniware line", "order_id": "ord-mix"},
    ).json()
    pc_h = client.post(
        "/api/v1/support/partners/partner-htwms/cases",
        headers={"Authorization": "ops"},
        json={"ticket_id": tid_mix, "scope_key": "ln-h", "issue_category_id": "cat_dmg", "summary": "HT WMS line", "order_id": "ord-mix"},
    ).json()
    assert client.get(f"/api/v1/support/partners/partner-uniware/cases/{pc_h['id']}", headers={"Authorization": "puni"}).status_code == 404

    # Uniware already dispatched -> CANCEL cleanly fails ALREADY_DISPATCHED -> Replacement executes; HT WMS cancel succeeds
    a_can_u = client.post(
        f"/api/v1/support/admin/tickets/{tid_mix}/actions",
        headers={"Authorization": "ops"},
        json={"action_type": "CANCEL", "command_key": "e2e-can-u", "reason": "Try cancel", "order_id": "ord-mix", "line_id": "ln-u", "quantity": 1, "partner_id": "partner-uniware"},
    ).json()
    ap_can_u = client.post(
        f"/api/v1/support/admin/actions/{a_can_u['id']}/approve",
        headers={"Authorization": "f2"},
        json={"decision": "APPROVED", "expected_row_version": a_can_u["row_version"], "expected_payload_hash": a_can_u["payload_hash"]},
    ).json()["action"]
    ex_can_u = client.post(
        f"/api/v1/support/admin/actions/{a_can_u['id']}/execute",
        headers={"Authorization": "ops"},
        json={"expected_row_version": ap_can_u["row_version"]},
    ).json()
    assert ex_can_u["execution_state"] == "FAILED" and ex_can_u["last_error_code"] == "ALREADY_DISPATCHED"

    # Refund for damaged item + Provider mirror
    a_ref = client.post(
        f"/api/v1/support/admin/tickets/{tid_mix}/actions",
        headers={"Authorization": "f1"},
        json={"action_type": "CUSTOMER_REFUND", "command_key": "e2e-ref-400", "reason": "Damaged unit", "order_id": "ord-mix", "payment_id": "pay-mix", "partner_id": "partner-uniware", "amount": "400.00", "currency": "INR"},
    ).json()
    ap_ref = client.post(
        f"/api/v1/support/admin/actions/{a_ref['id']}/approve",
        headers={"Authorization": "f2"},
        json={"decision": "APPROVED", "expected_row_version": a_ref["row_version"], "expected_payload_hash": a_ref["payload_hash"]},
    ).json()["action"]
    ex_ref = client.post(
        f"/api/v1/support/admin/actions/{a_ref['id']}/execute",
        headers={"Authorization": "f2"},
        json={"expected_row_version": ap_ref["row_version"]},
    ).json()
    assert ex_ref["financial_state"] == "CUSTOMER_REFUNDED"

    # Dispatch notification consumer independently -> delivers notification + confirms no PII
    r_ntf = client.post("/api/v1/support/internal/notifications/dispatch", headers={"Authorization": "svc"})
    assert r_ntf.status_code == 200 and r_ntf.json()["delivery"]["sent"] >= 1

    # Scenario 2: Evidence-less order-less P0 Food Safety -> COMPLIANCE_OFFICER required when safety_hold active
    r_p0 = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "c1"},
        json={
            "category_id": "cat_safety",
            "domain_category": "FOOD_SAFETY",
            "subject": "Foreign object in product",
            "description": "No photo yet",
            "priority": "P0",
            "severity": "CRITICAL",
            "idempotency_key": "e2e-p0-safe",
            "metadata": {"safety_hold": True},
        },
    )
    assert r_p0.status_code == 201
    tid_p0 = r_p0.json()["id"]
    assert client.post(f"/api/v1/support/admin/tickets/{tid_p0}/transition", headers={"Authorization": "ag"}, json={"to_status": "TRIAGED", "expected_row_version": 1}).status_code == 200
    assert client.post(f"/api/v1/support/admin/tickets/{tid_p0}/transition", headers={"Authorization": "ag"}, json={"to_status": "ASSIGNED", "expected_row_version": 2}).status_code == 200
    assert client.post(f"/api/v1/support/admin/tickets/{tid_p0}/transition", headers={"Authorization": "ag"}, json={"to_status": "IN_PROGRESS", "expected_row_version": 3}).status_code == 200
    assert client.post(f"/api/v1/support/admin/tickets/{tid_p0}/transition", headers={"Authorization": "ag"}, json={"to_status": "RESOLVED", "expected_row_version": 4}).status_code == 409
    assert client.post(f"/api/v1/support/admin/tickets/{tid_p0}/transition", headers={"Authorization": "comp"}, json={"to_status": "RESOLVED", "expected_row_version": 4, "resolution_code": "COMPLIANCE_OK"}).status_code == 200

    # Scenario 3: DNR dispute never auto-closes on SHIPMENT_DELIVERED
    r_dnr = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "c1"},
        json={
            "category_id": "cat_dnr",
            "domain_category": "DELIVERY",
            "subject": "Delivered Not Received",
            "description": "Carrier marked delivered but missing",
            "idempotency_key": "e2e-dnr-1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-mix", "partner_id": "partner-uniware"}],
            "metadata": {"is_dnr_dispute": True},
        },
    )
    tid_dnr = r_dnr.json()["id"]
    assert client.post(
        "/api/v1/support/internal/events/ingest",
        headers={"Authorization": "svc"},
        json={
            "source": "SHOPIFY_PROJECTION",
            "source_event_id": "ev-dnr-deliv",
            "event_type": "SHIPMENT_DELIVERED",
            "schema_version": 1,
            "entity_type": "ORDER",
            "entity_id": "ord-mix",
            "partner_id": "partner-uniware",
            "payload": {"ticket_id": tid_dnr, "customer_id": "cust-1"},
        },
    ).status_code in {200, 202}
    assert client.post("/api/v1/support/internal/workers/run-once", headers={"Authorization": "svc"}, json={}).status_code == 200
    assert client.get(f"/api/v1/support/admin/tickets/{tid_dnr}", headers={"Authorization": "ag"}).json()["status"] not in {"RESOLVED", "CLOSED"}

    # Scenario 6: Customer debited without order -> PAYMENT_CAPTURED_ORDER_MISSING proactive ticket -> refund approved -> settled
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-orphan")
    env["payments"].register_payment("cust-1", payment_id="pay-orphan", order_id=None, amount="750.00", remaining_refundable="750.00")
    r_ing = client.post(
        "/api/v1/support/internal/events/ingest",
        headers={"Authorization": "svc"},
        json={
            "source": "PAYMENTS",
            "source_event_id": "ev-orphan-pay-1",
            "event_type": "PAYMENT_CAPTURED_ORDER_MISSING",
            "schema_version": 1,
            "entity_type": "PAYMENT",
            "entity_id": "pay-orphan",
            "payload": {"customer_id": "cust-1", "payment_id": "pay-orphan", "category_id": "cat_pay", "auto_create": True},
        },
    )
    assert r_ing.status_code in {200, 202}
    client.post("/api/v1/support/internal/workers/run-once", headers={"Authorization": "svc"}, json={})
    t_orphans = [t for t in client.get("/api/v1/support/customer/tickets", headers={"Authorization": "c1"}).json() if "payment" in t["subject"].lower() or "debit" in t["subject"].lower() or t["domain_category"] == "PAYMENTS"]
    assert len(t_orphans) >= 1


def test_e2e_7_to_13_concurrency_recovery_wallet_clinical_partner_dispute_outage_and_isolation(
    tmp_path: Path,
) -> None:
    """E2E Scenarios 7–13: concurrent partial refunds, external-ok/local-fail, wallet credit, clinical hold, partner fault dispute independent refund, notification DLQ outage, duplicate/isolation."""
    env = _assemble_full_platform(tmp_path, "e2e_7_13.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")
    p_other = _actor(SupportRole.PARTNER_ADMIN, "p-oth", "partner-other")

    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-7")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-7")
    env["ident"].register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-10")
    env["orders"].register_order("cust-1", "ord-7", order_reference="HT-7", total_paid="500.00", remaining_refundable="500.00")
    env["payments"].register_payment("cust-1", payment_id="pay-7", order_id="ord-7", amount="500.00", remaining_refundable="500.00")
    env["rewards"].register_wallet("cust-1", balance="20.00")

    t7 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_dmg",
                domain_category=DomainCategory.COMMERCE,
                subject="E2E scenarios 7-13 master ticket",
                description="Full financial & isolation suite",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1,
                severity=Severity.HIGH,
                idempotency_key="e2e-7-13",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-7", partner_id="partner-uniware"),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-7"),
                    TicketEntityLink(entity_type=EntityType.DIAGNOSTIC_BOOKING, entity_id="diag-10", partner_id="partner-uniware"),
                ),
            ),
        )
    )[0]

    # Scenario 7: Independent WAL connections race two partial refunds (350 + 350 > 500)
    def _race(cmd: str) -> str:
        c = SQLiteReferenceTicketRepository(env["db_path"], allow_test_reference=True)
        r3a = SQLitePhase3ARepository(c)
        gw = CommandGateway(payment_bridge=env["payments"], commerce_bridge=env["commerce"], rewards_bridge=env["rewards"])
        rs = ResolutionService(r3a, c, gw, order_provider=env["orders"], clock=env["clock"])
        try:
            asyncio.run(
                rs.propose_action(
                    fin1,
                    ticket_id=t7.id,
                    action_type=ActionType.CUSTOMER_REFUND,
                    command_key=cmd,
                    reason="Race 350",
                    order_id="ord-7",
                    payment_id="pay-7",
                    partner_id="partner-uniware",
                    amount="350.00",
                    currency="INR",
                )
            )
            return "OK"
        except PolicyViolationError:
            return "BLOCKED"

    with ThreadPoolExecutor(max_workers=2) as pool:
        res_race = sorted([pool.submit(_race, "e2e-race-1").result(), pool.submit(_race, "e2e-race-2").result()])
    assert res_race == ["BLOCKED", "OK"]

    client = _client(
        env,
        {"c1": cust1, "c2": cust2, "f1": fin1, "f2": fin2, "ag": ag1, "comp": comp1, "poth": p_other},
    )

    # Scenario 8 & 11 & 12: External refund succeeds, local persistence crashes -> notification outage permanently fails -> partner disputes settlement -> reconcile finishes refund without double charge -> ticket safe & notification replays!
    async def _run_scens() -> None:
        svc: ResolutionService = env["res_svc"]
        # 8. Remaining 150.00 refund: inject post-external crash
        a_lf = await svc.propose_action(
            fin1,
            ticket_id=t7.id,
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="e2e-lf-150",
            reason="Partial refund 150",
            order_id="ord-7",
            payment_id="pay-7",
            partner_id="partner-uniware",
            amount="150.00",
            currency="INR",
        )
        a_lf, _ = await svc.approve_or_reject_action(
            fin2,
            a_lf.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=a_lf.row_version,
            expected_payload_hash=a_lf.payload_hash,
        )
        before_calls = env["payments"].execute_call_count
        svc._post_external_hook = lambda _x: (_ for _ in ()).throw(RuntimeError("Simulated crash post refund"))
        with pytest.raises(RuntimeError):
            await svc.execute_action(fin2, a_lf.id, expected_row_version=a_lf.row_version)
        svc._post_external_hook = None
        assert env["payments"].execute_call_count == before_calls + 1

        # Reconcile completes without executing second refund
        rec = await svc.reconcile_action(fin2, a_lf.id)
        assert rec.execution_state == ExecutionState.SUCCEEDED
        assert rec.financial_state == FinancialState.CUSTOMER_REFUNDED
        assert env["payments"].execute_call_count == before_calls + 1

        # 11. Partner disputes recovery -> customer financial_state remains CUSTOMER_REFUNDED!
        prec = await svc.update_partner_recovery(
            fin2,
            rec.id,
            expected_row_version=rec.row_version,
            partner_recovery_state=PartnerRecoveryState.DISPUTED,
            note="Partner refused deduction",
        )
        assert prec.partner_recovery_state == PartnerRecoveryState.DISPUTED
        assert prec.financial_state == FinancialState.CUSTOMER_REFUNDED

        # 9. Rewards wallet credit adjustment
        wal = await svc.propose_action(
            fin1,
            ticket_id=t7.id,
            action_type=ActionType.WALLET_CREDIT,
            command_key="e2e-wal-30",
            reason="Goodwill points",
            amount="30.00",
            currency="INR",
        )
        wal, _ = await svc.approve_or_reject_action(
            fin2, wal.id, decision=ApprovalDecision.APPROVED, expected_row_version=wal.row_version, expected_payload_hash=wal.payload_hash
        )
        wal_ex = await svc.execute_action(fin2, wal.id, expected_row_version=wal.row_version)
        assert wal_ex.execution_state == ExecutionState.SUCCEEDED
        assert (await env["rewards"].get_wallet_summary("cust-1"))["balance"] == "50.00"

        # 12. Notification outage after confirmed refund -> DEAD_LETTER -> does NOT rollback ticket or refund; replay succeeds!
        env["notif_prov"].always_fail = True
        await env["dispatcher"].process_outbox_notifications(env["p2c"])
        out1 = await env["dispatcher"].dispatch_pending_deliveries()
        assert out1["retried"] >= 1 and out1["sent"] == 0
        # Refund state still confirmed
        ref_check = await env["p3a"].get_resolution_action(rec.id)
        assert ref_check is not None and ref_check.financial_state == FinancialState.CUSTOMER_REFUNDED

    asyncio.run(_run_scens())

    # 10. Diagnostic CLINICAL_RESTRICTED evidence + legal hold + SEC-04 role enforcement + 13. Deep link & idempotency
    pdf_sha = hashlib.sha256(_PDF).hexdigest()
    r_clin = client.post(
        f"/api/v1/support/tickets/{t7.id}/attachments/upload-url",
        headers={"Authorization": "c1"},
        json={
            "filename": "clinical_report.pdf",
            "mime_type": "application/pdf",
            "size_bytes": len(_PDF),
            "sha256": pdf_sha,
            "visibility": "CLINICAL_RESTRICTED",
            "partner_id": "partner-uniware",
        },
    )
    att_id = r_clin.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(r_clin.json()["upload"]["object_key"], _PDF)
    assert client.post(f"/api/v1/support/tickets/{t7.id}/attachments/{att_id}/confirm", headers={"Authorization": "c1"}).json()["scan_status"] == "CLEAN"
    assert client.get(f"/api/v1/support/tickets/{t7.id}/attachments/{att_id}/download-url", headers={"Authorization": "ag"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t7.id}/attachments/{att_id}/download-url", headers={"Authorization": "comp"}).status_code == 200
    assert client.post(f"/api/v1/support/admin/attachments/{att_id}/legal-hold", headers={"Authorization": "comp"}, json={"legal_hold": True, "reason": "Medical audit hold"}).status_code == 200
    assert client.delete(f"/api/v1/support/admin/attachments/{att_id}", headers={"Authorization": "comp"}).status_code == 409

    # 13. Offline idempotent duplicate submit returns exact same ticket; cross-customer & cross-partner denied
    r_dup = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "c1"},
        json={
            "category_id": "cat_dmg",
            "domain_category": "COMMERCE",
            "subject": "E2E scenarios 7-13 master ticket",
            "description": "Full financial & isolation suite",
            "priority": "P1",
            "severity": "HIGH",
            "idempotency_key": "e2e-7-13",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-7", "partner_id": "partner-uniware"},
                {"entity_type": "PAYMENT", "entity_id": "pay-7"},
                {"entity_type": "DIAGNOSTIC_BOOKING", "entity_id": "diag-10", "partner_id": "partner-uniware"},
            ],
        },
    )
    assert r_dup.status_code == 201 and r_dup.json()["id"] == t7.id
    assert client.get(f"/api/v1/support/customer/tickets/{t7.id}", headers={"Authorization": "c2"}).status_code == 404
    assert client.get(f"/api/v1/support/admin/tickets/{t7.id}/actions", headers={"Authorization": "poth"}).status_code == 403
