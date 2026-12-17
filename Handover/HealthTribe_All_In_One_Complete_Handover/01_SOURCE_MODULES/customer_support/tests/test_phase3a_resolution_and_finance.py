"""Phase 3A tests: Resolution Policies, Maker-Checker, CommandGateway & Financial Recovery (Python 3.9)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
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
    ActionType,
    ApprovalDecision,
    ApprovalState,
    DomainCategory,
    EntityType,
    EventSource,
    ExecutionState,
    FinancialAuthority,
    FinancialState,
    PartnerRecoveryState,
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
    ConcurrencyConflictError,
    InvalidTransitionError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import FailClosedSupportApprovalBridge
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
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3a import SQLitePhase3ARepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _actor(role: SupportRole, aid: str, *pids: str) -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype = PrincipalType.CUSTOMER
        epoch: Optional[str] = "ep-1"
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype = PrincipalType.PARTNER
        epoch = None
    elif role == SupportRole.INTERNAL_SERVICE:
        atype = PrincipalType.INTERNAL_SERVICE
        epoch = None
    else:
        atype = PrincipalType.ADMIN
        epoch = None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=epoch,
    )


def _setup_env(tmp_path: Path, db_name: str = "phase3a.db") -> Dict[str, Any]:
    db_path = str(tmp_path / db_name)
    clock = _Clock(datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc))
    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p3a = SQLitePhase3ARepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-3a",
        policy_version_id="pv-3a-1",
        version=1,
        rules={"reopen_allowed": True, "closure_window_days": 7},
        category_id="cat_refund",
    )
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    payments = InMemoryPhase3APaymentFinancialBridge(allow_test_reference=True)
    commerce = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rewards = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)
    approvals = InMemoryPhase3AApprovalBridge(allow_test_reference=True)
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)

    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)

    gateway = CommandGateway(
        payment_bridge=payments,
        commerce_bridge=commerce,
        rewards_bridge=rewards,
    )
    t_svc = TicketService(
        core,
        ident,
        pol_prov,
        sla_engine=sla_eng,
        phase3a_repo=p3a,
    )
    res_svc = ResolutionService(
        p3a,
        core,
        gateway,
        order_provider=orders,
        approval_bridge=approvals,
        ticket_service=t_svc,
        partner_case_repo=p1b,
        clock=clock,
    )
    return {
        "db_path": db_path,
        "clock": clock,
        "core": core,
        "p1b": p1b,
        "p2b": p2b,
        "p2c": p2c,
        "p3a": p3a,
        "ident": ident,
        "pol_prov": pol_prov,
        "orders": orders,
        "payments": payments,
        "commerce": commerce,
        "rewards": rewards,
        "approvals": approvals,
        "t_svc": t_svc,
        "res_svc": res_svc,
        "sla_pol": sla_pol,
        "sla_eng": sla_eng,
    }


def _create_order_ticket(
    env: Dict[str, Any],
    *,
    cust_id: str = "cust-1",
    order_id: str = "ord-1",
    partner_id: str = "partner-1",
    payment_id: str = "pay-1",
    amount: str = "500.00",
    safety_hold: bool = False,
) -> Any:
    env["ident"].register_entity(cust_id, EntityType.ORDER, order_id)
    env["ident"].register_entity(cust_id, EntityType.PAYMENT, payment_id)
    env["orders"].register_order(
        cust_id,
        order_id,
        order_reference="HT-500",
        total_paid=amount,
        remaining_refundable=amount,
        currency="INR",
        lines=[{"line_id": "line-1", "partner_id": partner_id, "quantity": 2, "sku": "SKU-1"}],
    )
    env["payments"].register_payment(
        cust_id,
        payment_id=payment_id,
        order_id=order_id,
        amount=amount,
        remaining_refundable=amount,
        currency="INR",
    )
    cust_p = _actor(SupportRole.CUSTOMER, cust_id)
    meta = {"safety_hold": True} if safety_hold else {}

    async def _mk() -> Any:
        t, _ = await env["t_svc"].create_ticket(
            cust_p,
            TicketCreateRequest(
                customer_id=cust_id,
                category_id="cat_refund",
                domain_category=DomainCategory.COMMERCE,
                subject="Damaged item refund request",
                description="Jar broken in transit",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P0 if safety_hold else Priority.P1,
                severity=Severity.CRITICAL if safety_hold else Severity.HIGH,
                idempotency_key=f"idk-{order_id}-{cust_id}",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.ORDER, entity_id=order_id, partner_id=partner_id),
                    TicketEntityLink(entity_type=EntityType.PAYMENT, entity_id=payment_id, partner_id=None),
                ),
                metadata=meta,
            ),
        )
        return t

    return asyncio.run(_mk())


def test_policy_versioning_maker_checker_hash_binding_and_context_drift_http(tmp_path: Path) -> None:
    """Verify ACT-01..04 + Group 8 HTTP RBAC, immutable policy versions, hash binding & context drift."""
    env = _setup_env(tmp_path, "p3a_http.db")
    t1 = _create_order_ticket(env, cust_id="cust-1", order_id="ord-1", amount="500.00")

    principals: Dict[str, SupportPrincipal] = {
        "tok-fin1": _actor(SupportRole.FINANCE_ADMIN, "fin-1"),
        "tok-fin2": _actor(SupportRole.FINANCE_ADMIN, "fin-2"),
        "tok-agent": _actor(SupportRole.CUSTOMER_CARE, "agent-1"),
        "tok-sup": _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1"),
        "tok-cust": _actor(SupportRole.CUSTOMER, "cust-1"),
        "tok-part-other": _actor(SupportRole.PARTNER_ADMIN, "pa-other", "partner-other"),
    }

    async def dep(authorization: Optional[str] = Header(default=None)) -> SupportPrincipal:
        if not authorization or authorization not in principals:
            from fastapi import HTTPException
            raise HTTPException(status_code=401, detail="Unauthorized")
        return principals[authorization]

    app = FastAPI()
    router = create_support_router(
        env["t_svc"],
        principal_dependency=dep,
        sla_policy_service=env["sla_pol"],
        sla_engine=env["sla_eng"],
        resolution_service=env["res_svc"],
    )
    app.include_router(router)
    client = TestClient(app)

    # 1. Create & publish immutable resolution policy v1 -> v2 (FINANCE_ADMIN)
    r_pol = client.post(
        "/api/v1/support/admin/resolution-policies",
        headers={"Authorization": "tok-fin1"},
        json={
            "code": "REFUND_STD",
            "name": "Standard Refund Policy",
            "domain_category": "COMMERCE",
            "initial_config": {
                "max_refund_amount": "400.00",
                "auto_approve_max_amount": "50.00",
                "maker_checker_required": True,
                "closure_window_days": 7,
            },
        },
    )
    assert r_pol.status_code == 201
    pol_id = r_pol.json()["policy"]["id"]

    # Exceeding policy cap (450 > 400) must fail
    r_cap = client.post(
        f"/api/v1/support/admin/tickets/{t1.id}/actions",
        headers={"Authorization": "tok-agent"},
        json={
            "action_type": "CUSTOMER_REFUND",
            "command_key": "cmd-over-cap",
            "reason": "Too high",
            "order_id": "ord-1",
            "payment_id": "pay-1",
            "partner_id": "partner-1",
            "amount": "450.00",
            "currency": "INR",
        },
    )
    assert r_cap.status_code == 409

    # Customer cannot propose admin financial action (403); agent can propose 200.00 INR
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{t1.id}/actions",
            headers={"Authorization": "tok-cust"},
            json={
                "action_type": "CUSTOMER_REFUND",
                "command_key": "cmd-cust-block",
                "reason": "Self refund attempt",
                "order_id": "ord-1",
                "payment_id": "pay-1",
                "amount": "100.00",
                "currency": "INR",
            },
        ).status_code
        == 403
    )

    r_prop = client.post(
        f"/api/v1/support/admin/tickets/{t1.id}/actions",
        headers={"Authorization": "tok-fin1"},
        json={
            "action_type": "CUSTOMER_REFUND",
            "command_key": "cmd-ref-200",
            "reason": "Broken jar refund",
            "order_id": "ord-1",
            "payment_id": "pay-1",
            "partner_id": "partner-1",
            "amount": "200.00",
            "currency": "INR",
        },
    )
    assert r_prop.status_code == 201
    act = r_prop.json()
    assert act["approval_state"] == "PENDING"
    assert act["financial_authority"] == "HT_PAYMENTS"

    # Pending queue hides proposer's own action from fin-1, exposes it to fin-2
    assert all(a["id"] != act["id"] for a in client.get("/api/v1/support/admin/approvals/pending", headers={"Authorization": "tok-fin1"}).json())
    assert any(a["id"] == act["id"] for a in client.get("/api/v1/support/admin/approvals/pending", headers={"Authorization": "tok-fin2"}).json())

    # Maker-checker blocks self-approval (409) & non-finance SUPERVISOR approval (403)
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act['id']}/approve",
            headers={"Authorization": "tok-fin1"},
            json={
                "decision": "APPROVED",
                "expected_row_version": act["row_version"],
                "expected_payload_hash": act["payload_hash"],
            },
        ).status_code
        == 409
    )
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act['id']}/approve",
            headers={"Authorization": "tok-sup"},
            json={
                "decision": "APPROVED",
                "expected_row_version": act["row_version"],
                "expected_payload_hash": act["payload_hash"],
            },
        ).status_code
        == 403
    )
    # Cross-partner actor blocked
    assert (
        client.get(
            f"/api/v1/support/admin/tickets/{t1.id}/actions",
            headers={"Authorization": "tok-part-other"},
        ).status_code
        == 403
    )
    # Wrong payload_hash binding blocked (409)
    assert (
        client.post(
            f"/api/v1/support/admin/actions/{act['id']}/approve",
            headers={"Authorization": "tok-fin2"},
            json={
                "decision": "APPROVED",
                "expected_row_version": act["row_version"],
                "expected_payload_hash": "0" * 64,
            },
        ).status_code
        == 409
    )

    # fin-2 approves -> executes via PaymentFinancialBridge (Cache-Control: no-store checked)
    r_app = client.post(
        f"/api/v1/support/admin/actions/{act['id']}/approve",
        headers={"Authorization": "tok-fin2"},
        json={
            "decision": "APPROVED",
            "expected_row_version": act["row_version"],
            "expected_payload_hash": act["payload_hash"],
            "remarks": "Verified invoice & evidence",
        },
    )
    assert r_app.status_code == 200
    assert r_app.headers.get("cache-control") == "no-store"
    act_ap = r_app.json()["action"]
    assert act_ap["approval_state"] == "APPROVED"

    r_exec = client.post(
        f"/api/v1/support/admin/actions/{act['id']}/execute",
        headers={"Authorization": "tok-fin2"},
        json={"expected_row_version": act_ap["row_version"]},
    )
    assert r_exec.status_code == 200
    exec_body = r_exec.json()
    assert exec_body["execution_state"] == "SUCCEEDED"
    assert exec_body["financial_state"] == "CUSTOMER_REFUNDED"
    assert env["payments"].execute_call_count == 1

    # Context drift invalidates stale pending proposal when order remaining_refundable changed
    r_prop2 = client.post(
        f"/api/v1/support/admin/tickets/{t1.id}/actions",
        headers={"Authorization": "tok-fin1"},
        json={
            "action_type": "CUSTOMER_REFUND",
            "command_key": "cmd-drift-check",
            "reason": "Second line refund",
            "order_id": "ord-1",
            "payment_id": "pay-1",
            "partner_id": "partner-1",
            "amount": "100.00",
            "currency": "INR",
        },
    )
    assert r_prop2.status_code == 201
    act2 = r_prop2.json()
    # Mutate live order context externally so remaining balance changed
    env["orders"].register_order(
        "cust-1",
        "ord-1",
        order_reference="HT-500",
        total_paid="500.00",
        remaining_refundable="300.00",
        currency="INR",
    )
    r_drift = client.post(
        f"/api/v1/support/admin/actions/{act2['id']}/approve",
        headers={"Authorization": "tok-fin2"},
        json={
            "decision": "APPROVED",
            "expected_row_version": act2["row_version"],
            "expected_payload_hash": act2["payload_hash"],
        },
    )
    assert r_drift.status_code == 409
    all_acts = client.get(
        f"/api/v1/support/admin/tickets/{t1.id}/actions",
        headers={"Authorization": "tok-fin1"},
    ).json()
    drift_act = [x for x in all_acts if x["id"] == act2["id"]][0]
    assert drift_act["approval_state"] == "INVALIDATED"
    assert drift_act["execution_state"] == "CANCELLED"

    # Publish v2 of policy (does NOT rewrite historical pinned policy_version_id on act)
    cur_pol = client.get("/api/v1/support/admin/resolution-policies", headers={"Authorization": "tok-fin1"}).json()[0]
    assert (
        client.post(
            f"/api/v1/support/admin/resolution-policies/{pol_id}/versions",
            headers={"Authorization": "tok-fin1"},
            json={"expected_row_version": cur_pol["row_version"], "config": {"max_refund_amount": "100.00"}},
        ).status_code
        == 201
    )
    assert drift_act["policy_version_id"] == act["policy_version_id"]


def test_financial_concurrency_partial_refunds_uncertain_recovery_and_external_success_local_failure(
    tmp_path: Path,
) -> None:
    """Verify concurrent partial refund caps across independent WAL connections, UNCERTAIN & local-fail recovery."""
    env = _setup_env(tmp_path, "p3a_conc.db")
    t1 = _create_order_ticket(env, cust_id="cust-c", order_id="ord-c", payment_id="pay-c", amount="500.00")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")

    # 1. Concurrent partial refunds across TWO independent SQLite connections racing for 300.00 + 300.00 on 500.00 order!
    def _propose_in_thread(cmd: str) -> str:
        core_t = SQLiteReferenceTicketRepository(env["db_path"], allow_test_reference=True)
        p3a_t = SQLitePhase3ARepository(core_t)
        p1b_t = SQLitePhase1BRepository(core_t)
        gw_t = CommandGateway(
            payment_bridge=env["payments"],
            commerce_bridge=env["commerce"],
            rewards_bridge=env["rewards"],
        )
        svc_t = ResolutionService(
            p3a_t, core_t, gw_t, order_provider=env["orders"], partner_case_repo=p1b_t, clock=env["clock"]
        )
        try:
            asyncio.run(
                svc_t.propose_action(
                    fin1,
                    ticket_id=t1.id,
                    action_type=ActionType.CUSTOMER_REFUND,
                    command_key=cmd,
                    reason="Concurrent partial refund",
                    order_id="ord-c",
                    payment_id="pay-c",
                    partner_id="partner-1",
                    amount="300.00",
                    currency="INR",
                )
            )
            return "OK"
        except PolicyViolationError:
            return "CAP_BLOCKED"

    with ThreadPoolExecutor(max_workers=2) as pool:
        f1 = pool.submit(_propose_in_thread, "cmd-conc-1")
        f2 = pool.submit(_propose_in_thread, "cmd-conc-2")
        outcomes = sorted([f1.result(), f2.result()])
    assert outcomes == ["CAP_BLOCKED", "OK"]

    # 2. Remaining 200.00 fits; test UNCERTAIN -> blind retry blocked -> reconcile recovers without double execution
    env["payments"].configure_command_outcome("cmd-unc-200", uncertain_with_final_state="SUCCEEDED")
    t2 = _create_order_ticket(env, cust_id="cust-lf", order_id="ord-lf", payment_id="pay-lf", amount="400.00")

    async def _run_recovery_scenarios() -> None:
        svc: ResolutionService = env["res_svc"]
        a_unc = await svc.propose_action(
            fin1,
            ticket_id=t1.id,
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-unc-200",
            reason="Partial refund 200",
            order_id="ord-c",
            payment_id="pay-c",
            partner_id="partner-1",
            amount="200.00",
            currency="INR",
        )
        a_unc, _ = await svc.approve_or_reject_action(
            fin2,
            a_unc.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=a_unc.row_version,
            expected_payload_hash=a_unc.payload_hash,
        )
        res_unc = await svc.execute_action(fin2, a_unc.id, expected_row_version=a_unc.row_version)
        assert res_unc.execution_state == ExecutionState.UNCERTAIN
        assert res_unc.financial_state == FinancialState.RECONCILE_REQUIRED
        assert env["payments"].execute_call_count == 1

        # Blind re-execute MUST be rejected!
        with pytest.raises(ConcurrencyConflictError):
            await svc.execute_action(fin2, res_unc.id, expected_row_version=res_unc.row_version)
        assert env["payments"].execute_call_count == 1

        # Reconcile queries read-only bridge -> SUCCEEDED without calling execute_customer_refund again
        reconciled = await svc.reconcile_action(fin2, res_unc.id)
        assert reconciled.execution_state == ExecutionState.SUCCEEDED
        assert reconciled.financial_state == FinancialState.CUSTOMER_REFUNDED
        assert reconciled.external_ref is not None
        assert env["payments"].execute_call_count == 1

        # 3. External financial execution SUCCEEDS, followed immediately by local DB persistence failure!
        a_lf = await svc.propose_action(
            fin1,
            ticket_id=t2.id,
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-local-fail",
            reason="Test external OK -> DB crash",
            order_id="ord-lf",
            payment_id="pay-lf",
            partner_id="partner-1",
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
        svc._post_external_hook = lambda _act: (_ for _ in ()).throw(RuntimeError("Simulated DB failure after refund"))
        with pytest.raises(RuntimeError, match="Simulated DB failure"):
            await svc.execute_action(fin2, a_lf.id, expected_row_version=a_lf.row_version)
        svc._post_external_hook = None
        assert env["payments"].execute_call_count == before_calls + 1

        stuck = await env["p3a"].get_resolution_action(a_lf.id)
        assert stuck is not None
        assert stuck.execution_state == ExecutionState.DISPATCHING
        assert stuck.financial_state == FinancialState.PENDING

        # Re-execute blocked; reconcile completes cleanly with zero second refund execution!
        with pytest.raises(ConcurrencyConflictError):
            await svc.execute_action(fin2, stuck.id, expected_row_version=stuck.row_version)
        recovered = await svc.reconcile_action(fin2, stuck.id)
        assert recovered.execution_state == ExecutionState.SUCCEEDED
        assert recovered.financial_state == FinancialState.CUSTOMER_REFUNDED
        assert env["payments"].execute_call_count == before_calls + 1

    asyncio.run(_run_recovery_scenarios())


def test_channel_agnostic_mixed_providers_dispatch_race_partner_recovery_and_closure_guards(
    tmp_path: Path,
) -> None:
    """Verify M03/M07/M10: mixed Shopify+Uniware+HT inventory, dispatch cancel race, mirror safety, closure guards & automation PROPOSE_ACTION."""
    env = _setup_env(tmp_path, "p3a_mixed.db")
    t_mix = _create_order_ticket(env, cust_id="cust-m", order_id="ord-mix", payment_id="pay-mix", amount="900.00")
    env["orders"].register_order(
        "cust-m",
        "ord-mix",
        order_reference="HT-MIX-500",
        total_paid="900.00",
        remaining_refundable="900.00",
        currency="INR",
        lines=[
            {"line_id": "line-1", "partner_id": "partner-1", "quantity": 2, "sku": "SKU-1"},
            {"line_id": "line-2", "partner_id": "partner-2", "quantity": 1, "sku": "SKU-2", "inventory_owner": "HEALTH_TRIBE"},
        ],
    )
    t_safe = _create_order_ticket(
        env, cust_id="cust-s", order_id="ord-safe", payment_id="pay-safe", amount="300.00", safety_hold=True
    )

    # Mixed channel registrations: Partner-1 on UNIWARE, Partner-2 on HT Internal WMS
    env["commerce"].register_order_channel_profile(
        "partner-1",
        "ord-mix",
        inventory_owner="BRAND_PARTNER",
        inventory_system="UNIWARE",
        fulfilment_responsibility="PARTNER_DIRECT",
        integration_mode="UNIWARE",
        dispatch_state="DISPATCHED",
    )
    env["commerce"].register_order_channel_profile(
        "partner-2",
        "ord-mix",
        inventory_owner="HEALTH_TRIBE",
        inventory_system="INTERNAL_WMS",
        fulfilment_responsibility="HEALTH_TRIBE_3PL",
        integration_mode="INTERNAL_LEDGER",
        dispatch_state="PENDING_DISPATCH",
    )
    env["rewards"].register_wallet("cust-m", balance="10.00")

    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    fin2 = _actor(SupportRole.FINANCE_ADMIN, "fin-2")
    ops1 = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")
    agent1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    svc_p = _actor(SupportRole.INTERNAL_SERVICE, "svc-auto")

    async def _run() -> None:
        svc: ResolutionService = env["res_svc"]

        # 1. Partner-1 line ALREADY DISPATCHED -> CANCEL cleanly fails ALREADY_DISPATCHED; Replacement succeeds
        c_act = await svc.propose_action(
            ops1,
            ticket_id=t_mix.id,
            action_type=ActionType.CANCEL,
            command_key="cmd-mix-cancel-p1",
            reason="Cancel partner-1 line",
            order_id="ord-mix",
            line_id="line-1",
            quantity=1,
            partner_id="partner-1",
        )
        c_act, _ = await svc.approve_or_reject_action(
            fin2,
            c_act.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=c_act.row_version,
            expected_payload_hash=c_act.payload_hash,
        )
        c_exec = await svc.execute_action(ops1, c_act.id, expected_row_version=c_act.row_version)
        assert c_exec.execution_state == ExecutionState.FAILED
        assert c_exec.last_error_code == "ALREADY_DISPATCHED"

        # 2. Partner-2 (INTERNAL_WMS) supports immediate cancel
        c2_act = await svc.propose_action(
            ops1,
            ticket_id=t_mix.id,
            action_type=ActionType.CANCEL,
            command_key="cmd-mix-cancel-p2",
            reason="Cancel partner-2 internal line",
            order_id="ord-mix",
            line_id="line-2",
            quantity=1,
            partner_id="partner-2",
        )
        c2_act, _ = await svc.approve_or_reject_action(
            fin2,
            c2_act.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=c2_act.row_version,
            expected_payload_hash=c2_act.payload_hash,
        )
        c2_exec = await svc.execute_action(ops1, c2_act.id, expected_row_version=c2_act.row_version)
        assert c2_exec.execution_state == ExecutionState.SUCCEEDED

        # 3. PROVIDER_REFUND_MIRROR never runs second customer monetary refund
        m_act = await svc.propose_action(
            ops1,
            ticket_id=t_mix.id,
            action_type=ActionType.PROVIDER_REFUND_MIRROR,
            command_key="cmd-mirror-1",
            reason="Mirror credit note to Uniware",
            order_id="ord-mix",
            partner_id="partner-1",
            amount="100.00",
            currency="INR",
        )
        m_act, _ = await svc.approve_or_reject_action(
            fin2,
            m_act.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=m_act.row_version,
            expected_payload_hash=m_act.payload_hash,
        )
        before_pay_calls = env["payments"].execute_call_count
        m_exec = await svc.execute_action(ops1, m_act.id, expected_row_version=m_act.row_version)
        assert m_exec.execution_state == ExecutionState.SUCCEEDED
        assert m_exec.financial_authority == FinancialAuthority.PROVIDER_MIRROR
        assert env["payments"].execute_call_count == before_pay_calls  # zero extra payment refunds!

        # 4. Rewards wallet credit adjustment (non-order-refund adjustment)
        w_act = await svc.propose_action(
            fin1,
            ticket_id=t_mix.id,
            action_type=ActionType.WALLET_CREDIT,
            command_key="cmd-wal-50",
            reason="Goodwill credit",
            amount="50.00",
            currency="INR",
        )
        w_act, _ = await svc.approve_or_reject_action(
            fin2,
            w_act.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=w_act.row_version,
            expected_payload_hash=w_act.payload_hash,
        )
        w_exec = await svc.execute_action(fin2, w_act.id, expected_row_version=w_act.row_version)
        assert w_exec.execution_state == ExecutionState.SUCCEEDED
        assert (await env["rewards"].get_wallet_summary("cust-m"))["balance"] == "60.00"

        # 5. Customer refund + disputed partner recovery: customer stays refunded independently!
        r_act = await svc.propose_action(
            fin1,
            ticket_id=t_mix.id,
            action_type=ActionType.CUSTOMER_REFUND,
            command_key="cmd-mix-ref",
            reason="Broken item refund",
            order_id="ord-mix",
            payment_id="pay-mix",
            partner_id="partner-1",
            amount="200.00",
            currency="INR",
        )
        # While r_act is PENDING, TicketService CANNOT resolve ticket!
        t_cur = await env["t_svc"].transition_ticket(
            agent1, t_mix.id, TicketStatus.TRIAGED, expected_row_version=t_mix.row_version
        )
        t_cur = await env["t_svc"].transition_ticket(
            agent1, t_cur.id, TicketStatus.ASSIGNED, expected_row_version=t_cur.row_version
        )
        t_cur = await env["t_svc"].transition_ticket(
            agent1, t_cur.id, TicketStatus.IN_PROGRESS, expected_row_version=t_cur.row_version
        )
        with pytest.raises(InvalidTransitionError, match="unconfirmed financial"):
            await env["t_svc"].transition_ticket(
                agent1, t_cur.id, TicketStatus.RESOLVED, expected_row_version=t_cur.row_version
            )

        r_act, _ = await svc.approve_or_reject_action(
            fin2,
            r_act.id,
            decision=ApprovalDecision.APPROVED,
            expected_row_version=r_act.row_version,
            expected_payload_hash=r_act.payload_hash,
        )
        r_exec = await svc.execute_action(fin2, r_act.id, expected_row_version=r_act.row_version)
        assert r_exec.financial_state == FinancialState.CUSTOMER_REFUNDED
        assert r_exec.partner_recovery_state == PartnerRecoveryState.PENDING_SETTLEMENT

        # Partner disputes settlement recovery -> customer financial_state remains CUSTOMER_REFUNDED!
        r_disp = await svc.update_partner_recovery(
            fin2,
            r_exec.id,
            expected_row_version=r_exec.row_version,
            partner_recovery_state=PartnerRecoveryState.DISPUTED,
            note="Partner contests fault",
        )
        assert r_disp.partner_recovery_state == PartnerRecoveryState.DISPUTED
        assert r_disp.financial_state == FinancialState.CUSTOMER_REFUNDED

        # Now ticket can be resolved!
        t_res = await env["t_svc"].transition_ticket(
            agent1, t_cur.id, TicketStatus.RESOLVED, expected_row_version=t_cur.row_version
        )
        assert t_res.status == TicketStatus.RESOLVED

        # 6. P0 Safety Hold blocks regular agent from resolving; COMPLIANCE_OFFICER can resolve
        ts = await env["t_svc"].transition_ticket(
            agent1, t_safe.id, TicketStatus.TRIAGED, expected_row_version=t_safe.row_version
        )
        ts = await env["t_svc"].transition_ticket(
            agent1, ts.id, TicketStatus.ASSIGNED, expected_row_version=ts.row_version
        )
        ts = await env["t_svc"].transition_ticket(
            agent1, ts.id, TicketStatus.IN_PROGRESS, expected_row_version=ts.row_version
        )
        with pytest.raises(InvalidTransitionError, match="safety hold"):
            await env["t_svc"].transition_ticket(
                agent1, ts.id, TicketStatus.RESOLVED, expected_row_version=ts.row_version
            )
        ts_ok = await env["t_svc"].transition_ticket(
            comp1, ts.id, TicketStatus.RESOLVED, expected_row_version=ts.row_version, resolution_code="COMPLIANCE_CLEARED"
        )
        assert ts_ok.status == TicketStatus.RESOLVED

        # 7. Automation PROPOSE_ACTION wires cleanly to ResolutionService without financial execution
        rule_svc = AutomationRuleService(env["p2c"], clock=env["clock"])
        ingest = EventIngestionService(env["p2c"], clock=env["clock"])
        worker = AutomationAndRecoveryWorker(
            env["p2c"],
            env["core"],
            sla_engine=env["sla_eng"],
            resolution_service=svc,
            clock=env["clock"],
        )
        sa1 = _actor(SupportRole.SUPER_ADMIN, "sa-1")
        draft_rule = await rule_svc.create_rule_draft(
            ops1,
            code="AUTO_PROP_CRED",
            name="Propose credit on refund event",
            event_type="REFUND_COMPLETED",
            conditions={"field": "event_type", "op": "EQ", "value": "REFUND_COMPLETED"},
            actions=(
                {
                    "type": "PROPOSE_ACTION",
                    "proposal_action_type": "WALLET_CREDIT",
                    "amount": "25.00",
                    "currency": "INR",
                    "reason": "Delayed refund apology credit",
                },
            ),
        )
        await rule_svc.publish_rule(sa1, draft_rule.id, expected_row_version=draft_rule.row_version)
        await ingest.ingest_event(
            svc_p,
            source=EventSource.PAYMENTS.value,
            source_event_id="ev-prop-1",
            event_type="REFUND_COMPLETED",
            schema_version=1,
            entity_type=EntityType.ORDER.value,
            entity_id="ord-mix",
            partner_id="partner-1",
            correlation_id="corr-auto-p",
            payload={"ticket_id": t_res.id, "customer_id": "cust-m", "order_id": "ord-mix"},
        )
        w_out = await worker.run_once(svc_p, include_sla_recovery=False)
        assert w_out["completed_jobs"] >= 1
        t_acts = await svc.list_ticket_actions(fin1, t_res.id)
        auto_props = [a for a, _ in t_acts if a.command_key.startswith("AUTOPROP:")]
        assert len(auto_props) == 1
        assert auto_props[0].approval_state == ApprovalState.PENDING
        assert auto_props[0].execution_state == ExecutionState.PROPOSED

    asyncio.run(_run())


def test_customer_dispute_confirm_closure_and_cancel_request_with_production_adapter_guards(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Verify F15/F16/F25 customer dispute/closure/cancel HTTP APIs & fail-closed prod guards."""
    env = _setup_env(tmp_path, "p3a_cust.db")
    t1 = _create_order_ticket(env, cust_id="cust-1", order_id="ord-1", amount="500.00")
    t2 = _create_order_ticket(env, cust_id="cust-2", order_id="ord-2", amount="300.00")

    agent1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")

    async def _prep() -> Any:
        tc = await env["t_svc"].transition_ticket(agent1, t1.id, TicketStatus.TRIAGED, expected_row_version=t1.row_version)
        tc = await env["t_svc"].transition_ticket(agent1, tc.id, TicketStatus.ASSIGNED, expected_row_version=tc.row_version)
        tc = await env["t_svc"].transition_ticket(agent1, tc.id, TicketStatus.IN_PROGRESS, expected_row_version=tc.row_version)
        return await env["t_svc"].transition_ticket(agent1, tc.id, TicketStatus.RESOLVED, expected_row_version=tc.row_version)

    t_res = asyncio.run(_prep())

    principals: Dict[str, SupportPrincipal] = {"tok-1": cust1, "tok-2": cust2}

    async def dep(authorization: Optional[str] = Header(default=None)) -> SupportPrincipal:
        return principals[authorization or "tok-1"]

    app = FastAPI()
    app.include_router(
        create_support_router(
            env["t_svc"],
            principal_dependency=dep,
            sla_policy_service=env["sla_pol"],
            sla_engine=env["sla_eng"],
            resolution_service=env["res_svc"],
        )
    )
    client = TestClient(app)

    # Foreign customer cannot dispute or cancel-request on another account's ticket
    assert (
        client.post(
            f"/api/v1/support/customer/tickets/{t_res.id}/dispute",
            headers={"Authorization": "tok-2"},
            json={"action": "DISPUTE_REOPEN", "expected_row_version": t_res.row_version},
        ).status_code
        == 404
    )
    assert (
        client.post(
            f"/api/v1/support/customer/tickets/{t2.id}/cancel-request",
            headers={"Authorization": "tok-2"},
            json={"order_id": "ord-1", "reason": "Try other order", "command_key": "cust-steal"},
        ).status_code
        == 403
    )

    # Owner submits valid cancel-request -> creates PENDING CANCEL proposal (never executes financial mutation)
    r_cr = client.post(
        f"/api/v1/support/customer/tickets/{t1.id}/cancel-request",
        headers={"Authorization": "tok-1"},
        json={"order_id": "ord-1", "line_id": "line-1", "quantity": 1, "reason": "Changed mind", "command_key": "cust-can-1"},
    )
    assert r_cr.status_code == 201
    assert r_cr.json()["approval_state"] == "PENDING"
    assert r_cr.json()["execution_state"] == "PROPOSED"

    fin_rej = _actor(SupportRole.FINANCE_ADMIN, "fin-rej")
    asyncio.run(
        env["res_svc"].approve_or_reject_action(
            fin_rej,
            r_cr.json()["id"],
            decision=ApprovalDecision.REJECTED,
            expected_row_version=r_cr.json()["row_version"],
            expected_payload_hash=r_cr.json()["payload_hash"],
            remarks="Cleared for closure verification",
        )
    )

    # Owner disputes resolved ticket -> IN_PROGRESS -> resolved -> confirm closure -> CLOSED
    r_disp = client.post(
        f"/api/v1/support/customer/tickets/{t_res.id}/dispute",
        headers={"Authorization": "tok-1"},
        json={"action": "DISPUTE_REOPEN", "expected_row_version": t_res.row_version, "reason": "Issue persists"},
    )
    assert r_disp.status_code == 200
    assert r_disp.json()["status"] == "IN_PROGRESS"

    async def _re_resolve() -> Any:
        cur = await env["core"].get_ticket(t_res.id)
        assert cur is not None
        return await env["t_svc"].transition_ticket(agent1, cur.id, TicketStatus.RESOLVED, expected_row_version=cur.row_version)

    t_res2 = asyncio.run(_re_resolve())
    r_cls = client.post(
        f"/api/v1/support/customer/tickets/{t_res2.id}/dispute",
        headers={"Authorization": "tok-1"},
        json={"action": "CONFIRM_CLOSURE", "expected_row_version": t_res2.row_version},
    )
    assert r_cls.status_code == 200
    assert r_cls.json()["status"] == "CLOSED"

    # FailClosedSupportApprovalBridge + HT_ENV=production rejection of test bridges
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedSupportApprovalBridge().verify_approval_integrity(command_key="k", payload_hash="h"))

    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        ResolutionService(
            env["p3a"],
            env["core"],
            CommandGateway(payment_bridge=env["payments"]),
        )
