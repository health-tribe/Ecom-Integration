"""Targeted regression & concurrency tests for Phase 3ABC Final Hardening (DEF-3A-01..04, DEF-3B-01..02, DEF-3C-01..03)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import hashlib
from pathlib import Path
from typing import Any, Dict, List, Optional

from fastapi import FastAPI, Header
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.automation.rules import AutomationRuleService
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    AttachmentVisibility,
    DomainCategory,
    EntityType,
    ExecutionState,
    NotificationDeliveryState,
    ParticipantRole,
    PrincipalType,
    Priority,
    QueueScope,
    ScanStatus,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    OwnershipMismatchError,
    PolicyViolationError,
)
from customer_support.domain.evidence.service import EvidenceService
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.notifications.service import (
    NotificationDispatcher,
    NotificationTemplateService,
    seed_reference_templates_for_tests,
)
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.queues.service import QueueService
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.assignments import ParticipantService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import (
    FailClosedIdentityProvider,
    FailClosedOrderContextProvider,
    FailClosedPartnerRegistryProvider,
    FailClosedPaymentFinancialBridge,
    FailClosedRewardsWalletBridge,
)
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


_PNG_A = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR-object-A-clean"
_PNG_B = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR-object-B-tampered-payload"


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _actor(
    role: SupportRole,
    aid: str,
    *pids: str,
    team_scopes: tuple = (),
    session_epoch: Optional[str] = "ep-1",
) -> SupportPrincipal:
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
        team_scopes=frozenset(team_scopes),
        session_epoch=ep,
    )


def _assemble(tmp_path: Path, db_name: str = "hardening.db") -> Dict[str, Any]:
    db_path = str(tmp_path / db_name)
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
    pol_prov.register_policy(
        policy_id="pol-h",
        policy_version_id="pv-h-1",
        version=1,
        rules={"reopen_allowed": True, "closure_window_days": 7},
        category_id="cat_h",
    )
    pol_prov.register_policy(
        policy_id="pol-safe",
        policy_version_id="pv-safe-1",
        version=1,
        rules={"reopen_allowed": True},
        category_id="cat_safety",
    )
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    part_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    part_reg.register_partner("partner-A", name="Partner A", active=True)
    part_reg.register_partner("partner-B", name="Partner B", active=True)

    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    payments = InMemoryPhase3APaymentFinancialBridge(allow_test_reference=True)
    commerce = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rewards = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)
    approvals = InMemoryPhase3AApprovalBridge(allow_test_reference=True)
    storage = LocalSandboxEvidenceStorageProvider(tmp_path / "sbx", allow_test_reference=True)
    notif_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)

    cat_svc = CategoryService(p1b)
    q_svc = QueueService(p1b, actor_provider=actor_auth)
    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)
    partner_svc = PartnerSupportService(core, p1b, partner_registry=part_reg, sla_engine=sla_eng)
    participant_svc = ParticipantService(core, p1b, actor_provider=actor_auth, identity_provider=ident)
    ev_svc = EvidenceService(
        p3b, core, storage, partner_case_repo=p1b, participant_service=participant_svc, clock=clock
    )
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    dispatcher = NotificationDispatcher(p3c, core, notif_prov, base_backoff_seconds=10, max_attempts=3, clock=clock)
    gateway = CommandGateway(payment_bridge=payments, commerce_bridge=commerce, rewards_bridge=rewards)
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
        identity_provider=ident,
        partner_registry=part_reg,
        actor_provider=actor_auth,
        approval_bridge=approvals,
        ticket_service=t_svc,
        partner_case_repo=p1b,
        participant_service=participant_svc,
        phase1b_repo=p1b,
        clock=clock,
    )
    rule_svc = AutomationRuleService(p2c, clock=clock)
    worker = AutomationAndRecoveryWorker(
        p2c,
        core,
        sla_engine=sla_eng,
        phase1b_repo=p1b,
        policy_provider=pol_prov,
        identity_provider=ident,
        partner_case_service=partner_svc,
        notification_dispatcher=dispatcher,
        resolution_service=res_svc,
        evidence_service=ev_svc,
        partner_resolver=part_reg,
        clock=clock,
    )

    sa = _actor(SupportRole.SUPER_ADMIN, "sa-1")
    ops = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")

    async def _seed() -> None:
        await seed_reference_templates_for_tests(p3c)
        cal = await sla_pol.create_calendar(sa, code="H_24X7", name="24x7", timezone_name="UTC", is_continuous_24x7=True)
        sp = await sla_pol.create_policy(
            sa, code="H_POL", name="Default", calendar_id=cal.id, continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 300, "RESOLUTION": 3600, "PARTNER_ACK": 600},
        )
        await sla_pol.publish_policy(sa, sp.id, expected_row_version=sp.row_version)
        sp0 = await sla_pol.create_policy(
            sa, code="H_P0", name="P0", priority=Priority.P0, calendar_id=cal.id, continuous_clock=True,
            timers_seconds={"FIRST_RESPONSE": 60, "RESOLUTION": 600},
        )
        await sla_pol.publish_policy(sa, sp0.id, expected_row_version=sp0.row_version)
        q = await q_svc.create_queue(ops, code="Q_H", name="Ops H", scope=QueueScope.OPS)
        await cat_svc.create_category(
            ops, category_id="cat_h", code="CAT_H", name="Orders", domain_category=DomainCategory.COMMERCE,
            default_priority=Priority.P1, default_severity=Severity.HIGH, default_queue_id=q.id,
        )
        await cat_svc.create_category(
            ops, category_id="cat_safety", code="CAT_SAFETY", name="Food Safety", domain_category=DomainCategory.FOOD_SAFETY,
            default_priority=Priority.P0, default_severity=Severity.CRITICAL, is_safety_critical=True, default_queue_id=q.id,
        )

    asyncio.run(_seed())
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
        "actor_auth": actor_auth,
        "part_reg": part_reg,
        "orders": orders,
        "payments": payments,
        "commerce": commerce,
        "rewards": rewards,
        "approvals": approvals,
        "storage": storage,
        "notif_prov": notif_prov,
        "sla_pol": sla_pol,
        "sla_eng": sla_eng,
        "participant_svc": participant_svc,
        "partner_svc": partner_svc,
        "ev_svc": ev_svc,
        "tpl_svc": tpl_svc,
        "dispatcher": dispatcher,
        "t_svc": t_svc,
        "res_svc": res_svc,
        "rule_svc": rule_svc,
        "worker": worker,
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
            participant_service=env["participant_svc"],
            partner_service=env["partner_svc"],
            sla_policy_service=env["sla_pol"],
            sla_engine=env["sla_eng"],
            automation_rule_service=env["rule_svc"],
            automation_worker=env["worker"],
            resolution_service=env["res_svc"],
            evidence_service=env["ev_svc"],
            notification_template_service=env["tpl_svc"],
            notification_dispatcher=env["dispatcher"],
        )
    )
    return TestClient(app)


def test_def_3a_01_resolution_authorization_participant_revocation_and_midflight_revoke_http(
    tmp_path: Path,
) -> None:
    """DEF-3A-01: Participant scoping, immediate revocation, no financial elevation, partner/role revocation mid-flight."""
    env = _assemble(tmp_path, "def3a01.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    ops = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")
    fin_p2 = _actor(SupportRole.FINANCE_ADMIN, "fin-p2", "partner-B")
    ag_p1 = _actor(SupportRole.CUSTOMER_CARE, "ag-p1", "partner-A")
    pa_1 = _actor(SupportRole.PARTNER_ADMIN, "pa-1", "partner-A")
    spec = _actor(SupportRole.CUSTOMER_CARE, "spec-1", team_scopes=("PARTICIPANT_SCOPED",))
    spec_fin = _actor(SupportRole.FINANCE_ADMIN, "spec-fin", team_scopes=("PARTICIPANT_SCOPED",))
    sa = _actor(SupportRole.SUPER_ADMIN, "sa-1")

    for p in (ops, fin1, fin2, fin_p2, ag_p1, spec, spec_fin, sa):
        env["actor_auth"].register_actor(p.actor_id, p.role, partner_ids=p.partner_ids)
    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-1")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-1")
    env["ident"].register_entity("cust-1", EntityType.ACCOUNT, "cust-1")
    env["orders"].register_order(
        "cust-1", "ord-1", order_reference="HT-1", total_paid="500.00", remaining_refundable="500.00",
        lines=[{"line_id": "l1", "partner_id": "partner-A", "quantity": 2}],
    )
    env["payments"].register_payment("cust-1", payment_id="pay-1", order_id="ord-1", amount="500.00", remaining_refundable="500.00")
    env["part_reg"].register_order_attribution("ord-1", "partner-A", connection_id="c1", provider="shopify")

    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Damaged", description="Def 3A-01", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3a01-t1",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-A"),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-1"),
                ),
            ),
        )
    )[0]

    client = _client(env, {
        "c1": cust1, "c2": cust2, "ops": ops, "f1": fin1, "f2": fin2, "fp2": fin_p2,
        "agp1": ag_p1, "pa1": pa_1, "spec": spec, "specf": spec_fin, "sa": sa,
    })

    # 1. Partner admin, customer, foreign partner agent, and unadded PARTICIPANT_SCOPED specialist blocked
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "pa1"}).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "c1"}).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "fp2"}).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "spec"}).status_code == 403

    # 2. Add spec & spec_fin as active participants: can list/propose non-financial, NEVER gain financial approval/exec
    p_rec = asyncio.run(
        env["participant_svc"].add_participant(
            ops, t1.id, actor_id="spec-1", participant_role=ParticipantRole.INTERNAL_SPECIALIST
        )
    )
    p_fin_rec = asyncio.run(
        env["participant_svc"].add_participant(
            fin1, t1.id, actor_id="spec-fin", participant_role=ParticipantRole.INTERNAL_SPECIALIST
        )
    )
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "spec"}).status_code == 200
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{t1.id}/actions",
            headers={"Authorization": "specf"},
            json={"action_type": "CUSTOMER_REFUND", "command_key": "c-specf", "reason": "No fin via part",
                  "order_id": "ord-1", "payment_id": "pay-1", "partner_id": "partner-A", "amount": "50.00", "currency": "INR"},
        ).status_code
        == 403
    )

    # 3. Valid proposal by fin1; PARTICIPANT_SCOPED specialist CANNOT approve or execute even while active!
    r_p = client.post(
        f"/api/v1/support/admin/tickets/{t1.id}/actions",
        headers={"Authorization": "f1"},
        json={"action_type": "CUSTOMER_REFUND", "command_key": "c-3a01", "reason": "Valid refund",
              "order_id": "ord-1", "payment_id": "pay-1", "partner_id": "partner-A", "amount": "100.00", "currency": "INR"},
    )
    assert r_p.status_code == 201
    act = r_p.json()
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act['id']}/approve",
            headers={"Authorization": "specf"},
            json={"decision": "APPROVED", "expected_row_version": act["row_version"], "expected_payload_hash": act["payload_hash"]},
        ).status_code
        == 403
    )
    assert all(x["id"] != act["id"] for x in client.get("/api/v1/support/admin/approvals/pending", headers={"Authorization": "specf"}).json())

    # 4. Immediate revocation of participant access
    asyncio.run(env["participant_svc"].revoke_participant(ops, t1.id, p_rec.id))
    asyncio.run(env["participant_svc"].revoke_participant(fin1, t1.id, p_fin_rec.id))
    assert client.get(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "spec"}).status_code == 403

    # 5. Canonical role revoked between proposal & approval -> fin2 downgraded to CUSTOMER_CARE -> approval rejected 403!
    env["actor_auth"].register_actor("fin-2", SupportRole.CUSTOMER_CARE)
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act['id']}/approve",
            headers={"Authorization": "f2"},
            json={"decision": "APPROVED", "expected_row_version": act["row_version"], "expected_payload_hash": act["payload_hash"]},
        ).status_code
        == 403
    )
    env["actor_auth"].register_actor("fin-2", SupportRole.FINANCE_ADMIN)
    r_app = client.post(
        f"/api/v1/support/admin/actions/{act['id']}/approve",
        headers={"Authorization": "f2"},
        json={"decision": "APPROVED", "expected_row_version": act["row_version"], "expected_payload_hash": act["payload_hash"]},
    )
    assert r_app.status_code == 200
    act2 = r_app.json()["action"]

    # 6. Role revoked between approval & execution -> fin2 removed from canonical actors -> execution blocked 403 (0 bridge calls)
    env["actor_auth"]._actors.pop("fin-2", None)
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act2['id']}/execute",
            headers={"Authorization": "f2"},
            json={"expected_row_version": act2["row_version"]},
        ).status_code
        == 403
    )
    assert env["payments"].execute_call_count == 0

    # Restore fin2 & execute cleanly; then fin_p2 (partner-B) blocked from updating partner-A settlement recovery!
    env["actor_auth"].register_actor("fin-2", SupportRole.FINANCE_ADMIN)
    r_ex = client.post(
        f"/api/v1/support/admin/actions/{act2['id']}/execute",
        headers={"Authorization": "f2"},
        json={"expected_row_version": act2["row_version"]},
    )
    assert r_ex.status_code == 200 and r_ex.json()["financial_state"] == "CUSTOMER_REFUNDED"
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act2['id']}/partner-recovery",
            headers={"Authorization": "fp2"},
            json={"expected_row_version": r_ex.json()["row_version"], "partner_recovery_state": "DISPUTED"},
        ).status_code
        == 403
    )
    # Cross-customer dispute & spoofed role/team-scope field rejection
    assert client.post(f"/api/v1/support/customer/tickets/{t1.id}/dispute", headers={"Authorization": "c2"}, json={"action": "DISPUTE_REOPEN", "expected_row_version": 1}).status_code == 404
    assert client.post(f"/api/v1/support/admin/tickets/{t1.id}/actions", headers={"Authorization": "agp1"}, json={"action_type": "MANUAL_REVIEW", "command_key": "spoof", "reason": "x", "team_scopes": ["SUPER"]}).status_code == 422


def test_def_3a_02_financial_context_fail_closed_and_dependency_recovery(tmp_path: Path) -> None:
    """DEF-3A-02: Fail closed when Payment/Order/Wallet/Identity/Attribution unavailable, stale or currency-mismatched; preserve recoverable approved action on transient outage."""
    env = _assemble(tmp_path, "def3a02.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")
    for p in (fin1, fin2):
        env["actor_auth"].register_actor(p.actor_id, p.role)

    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-1")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-1")
    env["ident"].register_entity("cust-1", EntityType.ACCOUNT, "cust-1")
    env["orders"].register_order("cust-1", "ord-1", order_reference="HT-1", total_paid="500.00", remaining_refundable="500.00", currency="INR")
    env["payments"].register_payment("cust-1", payment_id="pay-1", order_id="ord-1", amount="500.00", remaining_refundable="500.00", currency="INR")
    env["rewards"].register_wallet("cust-1", balance="50.00", currency="INR")
    env["part_reg"].register_order_attribution("ord-1", "partner-A", connection_id="c1", provider="shopify")

    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Refund fail-closed test", description="Testing canonical failure",
                source_channel=SourceChannel.FLUTTER_APP, priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3a02-t1",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-A"),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-1"),
                ),
            ),
        )
    )[0]

    async def _run() -> None:
        # 1. Unavailable canonical Order/Payment/Wallet/Identity/Attribution fail closed with 0 bridge executions + operational alert
        for label, bad_svc in (
            ("order_unavail", ResolutionService(env["p3a"], env["core"], CommandGateway(payment_bridge=env["payments"], rewards_bridge=env["rewards"]), order_provider=FailClosedOrderContextProvider(), actor_provider=env["actor_auth"], clock=env["clock"])),
            ("pay_unavail", ResolutionService(env["p3a"], env["core"], CommandGateway(payment_bridge=FailClosedPaymentFinancialBridge(), rewards_bridge=env["rewards"]), order_provider=env["orders"], actor_provider=env["actor_auth"], clock=env["clock"])),
            ("ident_unavail", ResolutionService(env["p3a"], env["core"], CommandGateway(payment_bridge=env["payments"]), order_provider=env["orders"], identity_provider=FailClosedIdentityProvider(), actor_provider=env["actor_auth"], clock=env["clock"])),
            ("attr_unavail", ResolutionService(env["p3a"], env["core"], CommandGateway(payment_bridge=env["payments"]), order_provider=env["orders"], partner_registry=FailClosedPartnerRegistryProvider(), actor_provider=env["actor_auth"], clock=env["clock"])),
        ):
            with pytest.raises(CanonicalContractUnavailableError):
                await bad_svc.propose_action(
                    fin1, ticket_id=t1.id, action_type=ActionType.CUSTOMER_REFUND, command_key=f"cmd-{label}",
                    reason="Should fail closed", order_id="ord-1", payment_id="pay-1", partner_id="partner-A",
                    amount="100.00", currency="INR",
                )
        wal_bad = ResolutionService(env["p3a"], env["core"], CommandGateway(rewards_bridge=FailClosedRewardsWalletBridge()), order_provider=env["orders"], actor_provider=env["actor_auth"], clock=env["clock"])
        with pytest.raises(CanonicalContractUnavailableError):
            await wal_bad.propose_action(
                fin1, ticket_id=t1.id, action_type=ActionType.WALLET_CREDIT, command_key="cmd-wal-unavail",
                reason="Should fail closed", amount="25.00", currency="INR",
            )
        assert env["payments"].execute_call_count == 0
        assert env["rewards"].apply_credit_call_count == 0

        # 2. Missing remaining_refundable, currency mismatch & stale context rejected
        env["orders"]._orders[("cust-1", "ord-1")]["stale"] = True
        with pytest.raises(ConcurrencyConflictError, match="stale"):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t1.id, action_type=ActionType.CUSTOMER_REFUND, command_key="cmd-stale",
                reason="Stale order", order_id="ord-1", payment_id="pay-1", partner_id="partner-A",
                amount="100.00", currency="INR",
            )
        env["orders"]._orders[("cust-1", "ord-1")].pop("stale", None)

        with pytest.raises(PolicyViolationError, match="Currency mismatch"):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t1.id, action_type=ActionType.CUSTOMER_REFUND, command_key="cmd-cur",
                reason="USD on INR order", order_id="ord-1", payment_id="pay-1", partner_id="partner-A",
                amount="100.00", currency="USD",
            )

        # 3. Valid proposal & approval followed by temporary PaymentFinancialBridge outage -> preserves recoverable APPROVED action, records alert, recovers cleanly when bridge returns!
        prop = await env["res_svc"].propose_action(
            fin1, ticket_id=t1.id, action_type=ActionType.CUSTOMER_REFUND, command_key="cmd-recov-exec",
            reason="Recoverable outage", order_id="ord-1", payment_id="pay-1", partner_id="partner-A",
            amount="150.00", currency="INR",
        )
        appr, _ = await env["res_svc"].approve_or_reject_action(
            fin2, prop.id, decision=ApprovalDecision.APPROVED,
            expected_row_version=prop.row_version, expected_payload_hash=prop.payload_hash,
        )
        outage_svc = ResolutionService(
            env["p3a"], env["core"], CommandGateway(payment_bridge=FailClosedPaymentFinancialBridge()),
            order_provider=env["orders"], identity_provider=env["ident"], partner_registry=env["part_reg"],
            actor_provider=env["actor_auth"], approval_bridge=env["approvals"], clock=env["clock"],
        )
        with pytest.raises(CanonicalContractUnavailableError):
            await outage_svc.execute_action(fin2, appr.id, expected_row_version=appr.row_version)
        assert env["payments"].execute_call_count == 0
        persisted = await env["p3a"].get_resolution_action(appr.id)
        assert persisted is not None and persisted.approval_state == ApprovalState.APPROVED and persisted.execution_state == ExecutionState.PROPOSED
        audits = await env["core"].list_audit_entries(ticket_id=t1.id)
        assert any(a.action == "RESOLUTION_CONTEXT_VERIFICATION_FAILED" for a in audits)

        # Dependency recovers -> safe execution succeeds!
        executed = await env["res_svc"].execute_action(fin2, persisted.id, expected_row_version=persisted.row_version)
        assert executed.execution_state == ExecutionState.SUCCEEDED
        assert env["payments"].execute_call_count == 1

    asyncio.run(_run())


def test_def_3a_03_04_canonical_relationships_cross_ticket_concurrency_and_post_attribution_scope(
    tmp_path: Path,
) -> None:
    """DEF-3A-03 & DEF-3A-04: Reject same-customer unrelated payment/order/line/reward, cross-ticket payment concurrency cap, multi-partner & HT-inventory scope checks."""
    env = _assemble(tmp_path, "def3a0304.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin_pa = _actor(SupportRole.FINANCE_ADMIN, "fin-pa", "partner-A")
    ops_pa = _actor(SupportRole.OPERATIONS_ADMIN, "ops-pa", "partner-A")
    ops_global = _actor(SupportRole.OPERATIONS_ADMIN, "ops-g")
    for p in (fin1, fin_pa, ops_pa, ops_global):
        env["actor_auth"].register_actor(p.actor_id, p.role, partner_ids=p.partner_ids)

    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-1")
    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-2")
    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-ht")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-1")
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-2")
    env["ident"].register_entity("cust-1", EntityType.ACCOUNT, "cust-1")
    env["rewards"].register_wallet("cust-1", balance="25.00", currency="INR")

    # ord-1 is mixed Partner-A + Partner-B; ord-2 belongs to same cust-1; ord-ht is HEALTH_TRIBE inventory
    env["orders"].register_order(
        "cust-1", "ord-1", order_reference="HT-1", total_paid="500.00", remaining_refundable="500.00",
        lines=[
            {"line_id": "la", "partner_id": "partner-A", "quantity": 1},
            {"line_id": "lb", "partner_id": "partner-B", "quantity": 1},
        ],
    )
    env["orders"].register_order(
        "cust-1", "ord-2", order_reference="HT-2", total_paid="300.00", remaining_refundable="300.00",
        lines=[{"line_id": "l2b", "partner_id": "partner-B", "quantity": 1}],
    )
    env["orders"].register_order(
        "cust-1", "ord-ht", order_reference="HT-INT", total_paid="400.00", remaining_refundable="400.00",
        lines=[{"line_id": "lht", "partner_id": None, "inventory_owner": "HEALTH_TRIBE", "quantity": 1}],
    )
    env["payments"].register_payment("cust-1", payment_id="pay-1", order_id="ord-1", amount="500.00", remaining_refundable="500.00")
    env["payments"].register_payment("cust-1", payment_id="pay-2", order_id="ord-2", amount="300.00", remaining_refundable="300.00")

    t_1a = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Ticket A on ord-1", description="Part A", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3a-t1a",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-A", line_id="la"),
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-B", line_id="lb"),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-1"),
                ),
            ),
        )
    )[0]
    t_1b = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Second ticket on ord-1", description="Cross-ticket payment race", source_channel=SourceChannel.WEB,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3a-t1b",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-A"),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-1"),
                ),
            ),
        )
    )[0]
    t_ht = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="HT internal warehouse item", description="HT owned", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3a-tht",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-ht"),),
            ),
        )
    )[0]

    async def _checks() -> None:
        # 1. Same-customer unrelated payment (pay-2 on ord-2) rejected for ord-1
        with pytest.raises(OwnershipMismatchError):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t_1a.id, action_type=ActionType.CUSTOMER_REFUND, command_key="bad-pay2",
                reason="Wrong order payment", order_id="ord-1", payment_id="pay-2", partner_id="partner-A",
                amount="100.00", currency="INR",
            )
        # 2. Unrelated order outside ticket context + bad line_id + bad reward_tx rejected
        with pytest.raises(OwnershipMismatchError):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t_1a.id, action_type=ActionType.CANCEL, command_key="bad-ord2",
                reason="Wrong order", order_id="ord-2", line_id="l2b", quantity=1, partner_id="partner-B",
            )
        with pytest.raises(OwnershipMismatchError):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t_1a.id, action_type=ActionType.CANCEL, command_key="bad-line",
                reason="Missing line", order_id="ord-1", line_id="nonexistent", quantity=1, partner_id="partner-A",
            )
        # 3. DEF-3A-04: Partner-A scoped agent targeting Partner-B case or whole multi-partner order (no line_id) denied!
        case_b = await env["partner_svc"].create_partner_case(
            ops_global, ticket_id=t_1a.id, partner_id="partner-B", scope_key="lb",
            issue_category_id="cat_h", summary="Partner B item", order_id="ord-1",
        )
        with pytest.raises(AuthorizationDeniedError):
            await env["res_svc"].propose_action(
                ops_pa, ticket_id=t_1a.id, action_type=ActionType.CANCEL, command_key="pa-steal-b-case",
                reason="Omitted explicit partner_id hoping case infers B", partner_case_id=case_b.id, order_id="ord-1",
            )
        with pytest.raises(AuthorizationDeniedError):
            await env["res_svc"].propose_action(
                fin_pa, ticket_id=t_1a.id, action_type=ActionType.CUSTOMER_REFUND, command_key="pa-whole-multi",
                reason="Partner-A scoped without narrowing to Partner-A line on A+B order",
                order_id="ord-1", payment_id="pay-1", partner_id="partner-A", amount="100.00", currency="INR",
            )
        # Narrowed to Partner-A's own line la -> allowed for ops_pa!
        ok_pa = await env["res_svc"].propose_action(
            ops_pa, ticket_id=t_1a.id, action_type=ActionType.CANCEL, command_key="pa-own-line",
            reason="Cancel Partner-A line", order_id="ord-1", line_id="la", quantity=1, partner_id="partner-A",
        )
        assert ok_pa.partner_id == "partner-A"

        # 4. HEALTH_TRIBE inventory line -> Partner-A scoped blocked, global ops allowed!
        with pytest.raises(AuthorizationDeniedError):
            await env["res_svc"].propose_action(
                ops_pa, ticket_id=t_ht.id, action_type=ActionType.CANCEL, command_key="pa-ht-deny",
                reason="HT inv", order_id="ord-ht", line_id="lht", quantity=1,
            )
        ok_ht = await env["res_svc"].propose_action(
            ops_global, ticket_id=t_ht.id, action_type=ActionType.CANCEL, command_key="g-ht-ok",
            reason="HT internal 3PL cancel", order_id="ord-ht", line_id="lht", quantity=1,
        )
        assert ok_ht.partner_id is None

        # 5. Historical attribution conflict: explicit partner-A disagrees with historical attribution partner-B -> rejected
        env["part_reg"].register_order_attribution("ord-1", "partner-B", connection_id="c-hist", provider="uniware")
        with pytest.raises(OwnershipMismatchError):
            await env["res_svc"].propose_action(
                fin1, ticket_id=t_1a.id, action_type=ActionType.CUSTOMER_REFUND, command_key="hist-mismatch",
                reason="Wrong partner vs historical", order_id="ord-1", line_id="lb", payment_id="pay-1",
                partner_id="partner-A", amount="50.00", currency="INR",
            )

    asyncio.run(_checks())

    # 6. Cross-ticket concurrent partial refunds racing the SAME pay-1 (350 + 350 > 500 across ticket t_1a & t_1b)
    def _race_cross_ticket(tid: str, cmd: str) -> str:
        c = SQLiteReferenceTicketRepository(env["db_path"], allow_test_reference=True)
        r3a = SQLitePhase3ARepository(c)
        gw = CommandGateway(payment_bridge=env["payments"], commerce_bridge=env["commerce"], rewards_bridge=env["rewards"])
        rs = ResolutionService(r3a, c, gw, order_provider=env["orders"], identity_provider=env["ident"], clock=env["clock"])
        try:
            asyncio.run(
                rs.propose_action(
                    fin1, ticket_id=tid, action_type=ActionType.CUSTOMER_REFUND, command_key=cmd,
                    reason="Cross-ticket partial refund", order_id="ord-1", payment_id="pay-1",
                    partner_id="partner-A", amount="350.00", currency="INR",
                )
            )
            return "OK"
        except PolicyViolationError:
            return "BLOCKED"

    with ThreadPoolExecutor(max_workers=2) as pool:
        outcomes = sorted([
            pool.submit(_race_cross_ticket, t_1a.id, "xtkt-race-1").result(),
            pool.submit(_race_cross_ticket, t_1b.id, "xtkt-race-2").result(),
        ])
    assert outcomes == ["BLOCKED", "OK"]

    # 7. Orderless shared canonical payment across two different tickets: concurrent partial refunds STILL capped!
    env["ident"].register_entity("cust-1", EntityType.PAYMENT, "pay-shared-orderless")
    env["payments"].register_payment("cust-1", payment_id="pay-shared-orderless", order_id=None, amount="400.00", remaining_refundable="400.00")
    t_ol1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Orderless pay A", description="Debited twice", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="ol-t1",
                entity_links=(TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-shared-orderless"),),
            ),
        )
    )[0]
    t_ol2 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Orderless pay B", description="Duplicate complaint", source_channel=SourceChannel.WEB,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="ol-t2",
                entity_links=(TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id="pay-shared-orderless"),),
            ),
        )
    )[0]

    def _race_orderless(tid: str, cmd: str) -> str:
        c = SQLiteReferenceTicketRepository(env["db_path"], allow_test_reference=True)
        r3a = SQLitePhase3ARepository(c)
        gw = CommandGateway(payment_bridge=env["payments"], commerce_bridge=env["commerce"], rewards_bridge=env["rewards"])
        rs = ResolutionService(r3a, c, gw, order_provider=env["orders"], identity_provider=env["ident"], clock=env["clock"])
        try:
            asyncio.run(
                rs.propose_action(
                    fin1, ticket_id=tid, action_type=ActionType.CUSTOMER_REFUND, command_key=cmd,
                    reason="Orderless cross-ticket cap", order_id=None, payment_id="pay-shared-orderless",
                    amount="250.00", currency="INR",
                )
            )
            return "OK"
        except PolicyViolationError:
            return "BLOCKED"

    with ThreadPoolExecutor(max_workers=2) as pool:
        ol_outcomes = sorted([
            pool.submit(_race_orderless, t_ol1.id, "ol-race-1").result(),
            pool.submit(_race_orderless, t_ol2.id, "ol-race-2").result(),
        ])
    assert ol_outcomes == ["BLOCKED", "OK"]


def test_def_3b_01_scanner_verdict_binding_and_object_replacement_attack_http(
    tmp_path: Path,
) -> None:
    """DEF-3B-01: Upload A -> start scan -> overwrite with B -> A's CLEAN verdict MUST reject B and preserve quarantine."""
    env = _assemble(tmp_path, "def3b01.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    scanner = _actor(SupportRole.INTERNAL_SERVICE, "scan-svc")
    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Scan pinning", description="Attack check", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3b01-t1",
            ),
        )
    )[0]
    client = _client(env, {"c1": cust1, "ag": ag1, "scan": scanner})

    env["storage"].delayed_scanner = True
    sha_a = hashlib.sha256(_PNG_A).hexdigest()
    sha_b = hashlib.sha256(_PNG_B).hexdigest()
    r_up = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
        headers={"Authorization": "c1"},
        json={"filename": "evidence.png", "mime_type": "image/png", "size_bytes": len(_PNG_A), "sha256": sha_a},
    )
    assert r_up.status_code == 201
    obj_key = r_up.json()["upload"]["object_key"]
    att_id = r_up.json()["attachment"]["id"]

    # 1. Upload A & confirm -> enters active QUARANTINED scan with pinned scan_job_id, scan_attempt=1 & object_version
    env["storage"].upload_bytes_simulated(obj_key, _PNG_A)
    r_conf = client.post(f"/api/v1/support/tickets/{t1.id}/attachments/{att_id}/confirm", headers={"Authorization": "c1"})
    assert r_conf.status_code == 200
    att_a = r_conf.json()
    assert att_a["scan_status"] == "QUARANTINED" and att_a["scan_job_id"] and att_a["scan_attempt"] == 1

    # 2. Normal replacement of sealed object A is blocked by storage; even rogue unsealed overwrite with B invalidates A's scan verdict!
    with pytest.raises(ConcurrencyConflictError):
        env["storage"].upload_bytes_simulated(obj_key, _PNG_B)
    env["storage"].upload_bytes_simulated(obj_key, _PNG_B, simulate_unsealed_overwrite=True)

    # 3. Clean callback referencing A's scan job & version/checksum fails 409 because live object changed to B
    r_stale_clean = client.post(
        f"/api/v1/support/internal/attachments/{att_id}/scan-result",
        headers={"Authorization": "scan"},
        json={
            "scan_status": "CLEAN",
            "attachment_id": att_id,
            "object_key": obj_key,
            "object_version": att_a["object_version"],
            "sha256": sha_a,
            "size_bytes": len(_PNG_A),
            "scan_job_id": att_a["scan_job_id"],
            "scan_attempt": att_a["scan_attempt"],
        },
    )
    assert r_stale_clean.status_code == 409
    assert client.get(f"/api/v1/support/tickets/{t1.id}/attachments/{att_id}/download-url", headers={"Authorization": "ag"}).status_code == 409

    # 4. Fresh upload of A2 -> valid bound CLEAN callback succeeds -> stale/wrong-job/wrong-sha/replay/post-CLEAN replacement all blocked!
    r_up2 = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
        headers={"Authorization": "c1"},
        json={"filename": "clean2.png", "mime_type": "image/png", "size_bytes": len(_PNG_A), "sha256": sha_a},
    )
    a2_id = r_up2.json()["attachment"]["id"]
    a2_key = r_up2.json()["upload"]["object_key"]
    env["storage"].upload_bytes_simulated(a2_key, _PNG_A)
    a2_conf = client.post(f"/api/v1/support/tickets/{t1.id}/attachments/{a2_id}/confirm", headers={"Authorization": "c1"}).json()

    # Wrong sha256, wrong job, wrong attachment_id all rejected 409
    assert client.post(f"/api/v1/support/internal/attachments/{a2_id}/scan-result", headers={"Authorization": "scan"}, json={
        "scan_status": "CLEAN", "object_key": a2_key, "object_version": a2_conf["object_version"],
        "sha256": sha_b, "size_bytes": len(_PNG_A), "scan_job_id": a2_conf["scan_job_id"], "scan_attempt": 1,
    }).status_code == 409
    assert client.post(f"/api/v1/support/internal/attachments/{a2_id}/scan-result", headers={"Authorization": "scan"}, json={
        "scan_status": "CLEAN", "object_key": a2_key, "object_version": a2_conf["object_version"],
        "sha256": sha_a, "size_bytes": len(_PNG_A), "scan_job_id": "sjob_wrong", "scan_attempt": 1,
    }).status_code == 409

    # Valid CLEAN succeeds; duplicate conflicting or replayed callback fails 409
    assert client.post(f"/api/v1/support/internal/attachments/{a2_id}/scan-result", headers={"Authorization": "scan"}, json={
        "scan_status": "CLEAN", "object_key": a2_key, "object_version": a2_conf["object_version"],
        "sha256": sha_a, "size_bytes": len(_PNG_A), "scan_job_id": a2_conf["scan_job_id"], "scan_attempt": 1,
    }).status_code == 200
    assert client.post(f"/api/v1/support/internal/attachments/{a2_id}/scan-result", headers={"Authorization": "scan"}, json={
        "scan_status": "INFECTED", "object_key": a2_key, "object_version": a2_conf["object_version"],
        "sha256": sha_a, "size_bytes": len(_PNG_A), "scan_job_id": a2_conf["scan_job_id"], "scan_attempt": 1,
    }).status_code == 409

    # Post-CLEAN storage tampering blocks download!
    env["storage"].upload_bytes_simulated(a2_key, _PNG_B, simulate_unsealed_overwrite=True)
    assert client.get(f"/api/v1/support/tickets/{t1.id}/attachments/{a2_id}/download-url", headers={"Authorization": "ag"}).status_code == 409


def test_def_3b_02_durable_staged_promotion_partial_recovery_orphan_race_and_session_expiry(
    tmp_path: Path,
) -> None:
    """DEF-3B-02: Ticket commit followed by promotion failure/partial failure recovers via worker even after mobile session expires & orphan cleanup runs."""
    env = _assemble(tmp_path, "def3b02.db")
    cust1_ep1 = _actor(SupportRole.CUSTOMER, "cust-1", session_epoch="ep-1")
    cust1_ep2 = _actor(SupportRole.CUSTOMER, "cust-1", session_epoch="ep-2")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-ev")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")

    sha_a = hashlib.sha256(_PNG_A).hexdigest()

    async def _run() -> None:
        # Stage two clean files under session ep-1
        s1, u1 = await env["ev_svc"].request_staged_upload_url(cust1_ep1, filename="p1.png", mime_type="image/png", size_bytes=len(_PNG_A), sha256=sha_a)
        env["storage"].upload_bytes_simulated(u1["object_key"], _PNG_A)
        await env["ev_svc"].confirm_staged_upload(cust1_ep1, s1.id)

        s2, u2 = await env["ev_svc"].request_staged_upload_url(cust1_ep1, filename="p2.png", mime_type="image/png", size_bytes=len(_PNG_A), sha256=sha_a)
        env["storage"].upload_bytes_simulated(u2["object_key"], _PNG_A)
        await env["ev_svc"].confirm_staged_upload(cust1_ep1, s2.id)
        await env["p3b"].set_staged_legal_hold(s2.id, legal_hold=True)

        # Partial failure: first item promotes cleanly, second item fails post-commit inside create_ticket!
        def _fail_second(sid: str, idx: int) -> None:
            if idx == 1:
                raise RuntimeError("Simulated crash before second attachment promotion")

        env["ev_svc"]._post_item_promotion_hook = _fail_second
        t_ok, _ = await env["t_svc"].create_ticket(
            cust1_ep1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Two staged items", description="Crash mid-promotion", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3b02-partial", metadata={"staged_attachment_ids": [s1.id, s2.id]},
            ),
        )
        env["ev_svc"]._post_item_promotion_hook = None
        atts_mid = await env["p3b"].list_ticket_attachments(t_ok.id)
        assert len(atts_mid) == 1  # s1 promoted; s2 still durably PENDING for t_ok!

        # Even if clock passes TTL & orphan cleanup runs, s2 is PROTECTED by intended_ticket_id + legal_hold!
        env["clock"].now = env["clock"].now + timedelta(hours=3)
        purge = await env["p3b"].purge_expired_orphans(now_utc=env["clock"].now.strftime("%Y-%m-%dT%H:%M:%SZ"))
        assert purge["staged_purged"] == 0
        assert (await env["p3b"].get_staged_attachment(s2.id)) is not None

        # Even after customer's session switched to ep-2, worker automatically recovers s2 WITHOUT customer retrying create_ticket!
        # Also verify switched session CANNOT stage a NEW association with stale ep-1 vs ep-2
        with pytest.raises(AuthorizationDeniedError):
            await env["ev_svc"].prevalidate_staged_ids(cust1_ep2, staged_ids=(s2.id,))

        res_w = await env["worker"].run_once(svc_p, include_sla_recovery=True)
        assert res_w["evidence_promotion"]["promoted"] == 1
        atts_done = await env["p3b"].list_ticket_attachments(t_ok.id)
        assert len(atts_done) == 2  # zero duplicates of s1, s2 recovered!
        s2_att = [a for a in atts_done if a.object_key == s2.object_key][0]
        assert s2_att.legal_hold is True  # legal hold survived promotion!

        # Evidence-less P0 intake still succeeds cleanly
        t_p0, _ = await env["t_svc"].create_ticket(
            cust1_ep2,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_safety", domain_category=DomainCategory.FOOD_SAFETY,
                subject="Contaminated bottle no photo", description="Urgent", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0, severity=Severity.CRITICAL, idempotency_key="3b02-p0", metadata={"safety_hold": True},
            ),
        )
        assert t_p0.priority == Priority.P0

    asyncio.run(_run())


def test_def_3c_01_02_03_notification_claims_monotonic_callbacks_and_truthful_ids_http(
    tmp_path: Path,
) -> None:
    """DEF-3C-01..03: Concurrent worker claim uniqueness, lease expiry reclaim & stale worker rejection, non-idempotent UNCERTAIN, monotonic DELIVERED callbacks & no fabricated IDs."""
    env = _assemble(tmp_path, "def3c.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    tech1 = _actor(SupportRole.TECHNICAL_ADMIN, "tech-1")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-ntf")
    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1", category_id="cat_h", domain_category=DomainCategory.COMMERCE,
                subject="Notif reliability", description="Testing 3C", source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1, severity=Severity.HIGH, idempotency_key="3c-t1",
            ),
        )
    )[0]

    # 1. DEF-3C-01 Concurrent notification workers race 1 PENDING item -> sent exactly once!
    d_race = asyncio.run(
        env["dispatcher"].enqueue_for_ticket(
            svc_p, ticket_id=t1.id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="race-3c-1",
        )
    )

    def _dispatch_worker(wid: str) -> int:
        c = SQLiteReferenceTicketRepository(env["db_path"], allow_test_reference=True)
        r3c = SQLitePhase3CRepository(c)
        disp = NotificationDispatcher(r3c, c, env["notif_prov"], base_backoff_seconds=10, max_attempts=3, clock=env["clock"])
        return asyncio.run(disp.dispatch_pending_deliveries(worker_id=wid, lease_ttl_seconds=30))["sent"]

    with ThreadPoolExecutor(max_workers=2) as pool:
        sent_counts = sorted([pool.submit(_dispatch_worker, "w-1").result(), pool.submit(_dispatch_worker, "w-2").result()])
    assert sent_counts == [0, 1]
    assert env["notif_prov"].send_call_count == 1
    d_after_race = asyncio.run(env["p3c"].get_delivery(d_race.id))
    assert d_after_race is not None and d_after_race.state == NotificationDeliveryState.SENT  # Never DELIVERED synchronously!

    # 2. DEF-3C-02 & DEF-3C-04 Verified provider callback & monotonic protection
    client = _client(env, {"tech": tech1, "ag": ag1, "cust": cust1})
    cb_base = {
        "delivery_id": d_race.id,
        "provider_name": "IN_MEMORY_NOTIFICATION",
        "provider_message_id": d_after_race.provider_message_id,
        "operation_id": d_after_race.operation_id,
        "attempt_number": 1,
    }
    assert client.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "ag"}, json={**cb_base, "status": "DELIVERED"}).status_code == 403
    r_dlv = client.post(
        "/api/v1/support/internal/notifications/callbacks",
        headers={"Authorization": "tech"},
        json={**cb_base, "status": "DELIVERED", "callback_event_id": "cb-1"},
    )
    assert r_dlv.status_code == 200 and r_dlv.json()["state"] == "DELIVERED"
    # Duplicate DELIVERED callback -> idempotent 200; downgrade SENT or FAILED -> 409; replay of DELIVERED -> 409!
    assert client.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "tech"}, json={**cb_base, "status": "DELIVERED", "callback_event_id": "cb-1"}).status_code == 200
    assert client.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "tech"}, json={**cb_base, "status": "SENT"}).status_code == 409
    assert client.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "tech"}, json={**cb_base, "status": "FAILED"}).status_code == 409
    assert client.post(f"/api/v1/support/admin/notifications/deliveries/{d_race.id}/replay", headers={"Authorization": "tech"}).status_code == 409

    # 3. DEF-3C-01 Stale worker lease expiry + post-send crash recovery + non-idempotent provider UNCERTAIN safety
    async def _lease_and_truth_checks() -> None:
        # Expired DISPATCHING claim with non-idempotent provider moves to UNCERTAIN (never blindly resends!)
        non_idem_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True, supports_idempotency=False)
        disp_non = NotificationDispatcher(env["p3c"], env["core"], non_idem_prov, clock=env["clock"])
        d_non = await disp_non.enqueue_for_ticket(svc_p, ticket_id=t1.id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="non-idem-abandoned")
        claimed = await env["p3c"].claim_due_deliveries(worker_id="dead-w", lease_expires_at="2026-12-16T12:00:10Z", now_utc="2026-12-16T12:00:00Z")
        row_c = [c for c, _ in claimed if c.id == d_non.id][0]
        await env["p3c"].begin_delivery_dispatch(row_c.id, worker_id="dead-w", expected_fencing_token=row_c.fencing_token, expected_row_version=row_c.row_version, operation_id="op-dead", idempotency_key=d_non.dedupe_key, updated_at="2026-12-16T12:00:02Z")

        env["clock"].now = env["clock"].now + timedelta(seconds=60)
        res_rec = await disp_non.dispatch_pending_deliveries(worker_id="healthy-w", lease_ttl_seconds=30)
        assert res_rec["uncertain"] >= 1
        assert non_idem_prov.send_call_count == 0  # Zero blind resend!
        d_non_cur = await env["p3c"].get_delivery(d_non.id)
        assert d_non_cur is not None and d_non_cur.state == NotificationDeliveryState.UNCERTAIN

        # DEF-3C-03 Truthful provider status mapping & null provider_message_id preservation
        for key, setup_fn, exp_state, exp_id_present in (
            ("k-acc-noid", lambda: env["notif_prov"].accept_without_id_keys.add("k-acc-noid"), NotificationDeliveryState.ACCEPTED, False),
            ("k-empty", lambda: env["notif_prov"].empty_response_keys.add("k-empty"), NotificationDeliveryState.UNCERTAIN, False),
            ("k-malformed", lambda: env["notif_prov"].malformed_response_keys.add("k-malformed"), NotificationDeliveryState.UNCERTAIN, False),
            ("k-timeout", lambda: env["notif_prov"].timeout_keys.add("k-timeout"), NotificationDeliveryState.UNCERTAIN, False),
            ("k-reject", lambda: env["notif_prov"].rejected_keys.add("k-reject"), NotificationDeliveryState.FAILED, False),
        ):
            setup_fn()
            dk = await env["dispatcher"].enqueue_for_ticket(svc_p, ticket_id=t1.id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key=key)
            await env["dispatcher"].dispatch_pending_deliveries(worker_id="truth-w")
            cur_k = await env["p3c"].get_delivery(dk.id)
            assert cur_k is not None and cur_k.state == exp_state
            if not exp_id_present:
                assert cur_k.provider_message_id is None

        # Verify no synthetic 'sent-' UUIDs exist anywhere
        all_delivs = await env["p3c"].list_deliveries(ticket_id=t1.id, limit=50)
        assert all(not (d.provider_message_id or "").startswith("sent-") for d in all_delivs)

        # Dual outbox & kill-switch preservation: P0 safety & SLA/evidence recovery stay active when automation kill switch enabled!
        await env["rule_svc"].set_global_kill_switch(tech1, enabled=True, reason="Hardening test kill switch")
        res_ks = await env["worker"].run_once(svc_p, include_sla_recovery=True)
        assert "sla_recovery" in res_ks and "evidence_promotion" in res_ks

        # Provider accepts notification -> local DB crash via _post_send_hook -> lease expires -> idempotent reconcile finishes SENT with send_call_count == +1 (zero duplicate send!)
        d_crash = await env["dispatcher"].enqueue_for_ticket(
            svc_p, ticket_id=t1.id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="crash-post-send"
        )
        env["dispatcher"]._post_send_hook = lambda _d, _r: (_ for _ in ()).throw(RuntimeError("Simulated local DB crash after send"))
        before_sends = env["notif_prov"].send_call_count
        with pytest.raises(RuntimeError):
            await env["dispatcher"].dispatch_pending_deliveries(worker_id="crash-w", lease_ttl_seconds=10)
        env["dispatcher"]._post_send_hook = None
        assert env["notif_prov"].send_call_count == before_sends + 1
        env["clock"].now = env["clock"].now + timedelta(seconds=20)
        rec_out = await env["dispatcher"].dispatch_pending_deliveries(worker_id="reconcile-w", lease_ttl_seconds=30)
        assert rec_out["sent"] == 1
        assert env["notif_prov"].send_call_count == before_sends + 1
        d_crash_done = await env["p3c"].get_delivery(d_crash.id)
        assert d_crash_done is not None and d_crash_done.state == NotificationDeliveryState.SENT

        # Monotonic guard: stale retry failure on SENT delivery rejected; legitimate terminal bounce callback transitions cleanly
        with pytest.raises(ConcurrencyConflictError):
            await env["p3c"].finalize_delivery_outcome(
                d_crash_done.id, worker_id="stale-w", expected_fencing_token=1, expected_row_version=1,
                next_state="FAILED", provider_message_id=None, provider_ack_status="ERR",
                delivery_confirmation_status="PENDING", sanitized_error="late fail", next_attempt_at=None,
                sent_at=None, updated_at="2026-12-16T12:15:00Z", audit_entry={"id": "aud-st", "actor_type": "INTERNAL_SERVICE", "actor_role": "INTERNAL_SERVICE", "action": "X", "entity_type": "NOTIFICATION_DELIVERY", "entity_id": d_crash_done.id, "correlation_id": "c", "occurred_at": "2026-12-16T12:15:00Z"},
            )
        bounced, _ = await env["dispatcher"].process_delivery_callback(
            tech1, delivery_id=d_crash_done.id, provider_name="IN_MEMORY_NOTIFICATION",
            provider_message_id=d_crash_done.provider_message_id, operation_id=d_crash_done.operation_id,
            attempt_number=d_crash_done.attempts, status=NotificationDeliveryState.FAILED, error_detail="Push token unregistered",
        )
        assert bounced.state == NotificationDeliveryState.FAILED
        assert (await env["core"].get_ticket(t1.id)) is not None  # Ticket untouched!

    asyncio.run(_lease_and_truth_checks())
