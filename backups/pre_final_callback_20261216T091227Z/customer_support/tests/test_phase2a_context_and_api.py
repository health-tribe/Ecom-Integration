"""Phase 2A ContextResolver, Ownership, Security & FastAPI Integration Tests (Python 3.9)."""
from fastapi import FastAPI, Header
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router, deny_access
from customer_support.domain.categories.service import (
    CategoryService,
    seed_reference_categories_for_tests,
)
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    ParticipantRole,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.queues.service import QueueService
from customer_support.domain.routing.service import RoutingEngine
from customer_support.domain.tickets.assignments import (
    AssignmentService,
    ParticipantService,
    RelationshipService,
)
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceDeviceContextBridge,
    InMemoryReferenceDiagnosticsContextBridge,
    InMemoryReferenceFulfilmentResolver,
    InMemoryReferenceHistoricalRoutingBridge,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePaymentFinancialBridge,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
    InMemoryReferenceShipmentTrackingBridge,
)
from customer_support.middleware.context_resolver import ContextResolver
from customer_support.middleware.partner_resolver import PartnerResolver
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _build_phase2a_test_app(tmp_path, *, wire_shipments=True, wire_orders=True):
    db_path = str(tmp_path / "phase2a.sqlite3")
    t_repo = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b_repo = SQLitePhase1BRepository(t_repo)

    identity = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    policy_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    incident_br = InMemoryReferenceIncidentBridge(allow_test_reference=True)
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True) if wire_orders else None
    fulfilment = InMemoryReferenceFulfilmentResolver(allow_test_reference=True)
    hist_routing = InMemoryReferenceHistoricalRoutingBridge(allow_test_reference=True)
    shipments = InMemoryReferenceShipmentTrackingBridge(allow_test_reference=True) if wire_shipments else None
    payments = InMemoryReferencePaymentFinancialBridge(allow_test_reference=True)
    rewards = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    diagnostics = InMemoryReferenceDiagnosticsContextBridge(allow_test_reference=True)
    devices = InMemoryReferenceDeviceContextBridge(allow_test_reference=True)

    for cat_code in ("PAYMENT_FAILURE", "DIAGNOSTIC_BOOKING", "FOOD_SAFETY_ALERT"):
        policy_prov.register_policy(
            policy_id="pol-1",
            policy_version_id="pv-1",
            version=1,
            rules={},
            category_id=cat_code,
        )
    partner_reg.register_partner("partner-1", name="Partner One", connection_id="conn-1")
    partner_reg.register_partner("partner-2", name="Partner Two", connection_id="conn-2")

    # Seed entities for cust-1 and cust-2
    identity.register_entity("cust-1", EntityType.ORDER, "ord-1")
    identity.register_entity("cust-2", EntityType.ORDER, "ord-foreign")
    identity.register_entity("cust-1", EntityType.PAYMENT, "pay-1")
    identity.register_entity("cust-1", EntityType.REWARD_TX, "rtx-1")
    identity.register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-1")
    identity.register_entity("cust-1", EntityType.DEVICE, "dev-1")

    if orders is not None:
        orders.register_order(
            "cust-1",
            "ord-1",
            order_reference="HT-ORD-1",
            lines=[
                {"line_id": "l1", "partner_id": "partner-1", "sku_id": "sku-1"},
                {"line_id": "l2", "partner_id": "partner-2", "sku_id": "sku-2"},
            ],
        )
    fulfilment.register_units(
        "ord-1",
        [
            {"partner_id": "partner-1", "partner_order_id": "ord-1", "line_ids": ("l1",), "connection_id": "conn-1", "provider": "SHOPIFY"},
            {"partner_id": "partner-2", "partner_order_id": "ord-1", "line_ids": ("l2",), "connection_id": "conn-2", "provider": "SHOPIFY"},
        ],
    )
    hist_routing.register_route("partner-1", "ord-1", connection_id="conn-1", store_id="st-1")
    hist_routing.register_route("partner-2", "ord-1", connection_id="conn-2", store_id="st-2")
    if shipments is not None:
        shipments.register_shipments(
            "partner-1", "ord-1", [{"shipment_id": "sh-1", "partner_id": "partner-1", "status": "IN_TRANSIT", "awb": "AWB1"}]
        )
        shipments.register_shipments(
            "partner-2", "ord-1", [{"shipment_id": "sh-2", "partner_id": "partner-2", "status": "DELIVERED", "awb": "AWB2"}]
        )
    payments.register_payment("cust-1", payment_id="pay-1", order_id=None, status="CAPTURED", amount="599.00", remaining_refundable="599.00")
    rewards.register_wallet("cust-1", balance="120.00")
    rewards.register_reward_tx("cust-1", "rtx-1", status="PENDING", amount="50.00")
    diagnostics.register_booking(
        "cust-1",
        "diag-1",
        status="REPORT_READY",
        partner_id="partner-1",
        clinical_summary="CONFIDENTIAL_HB_A1C_7_2",
    )
    devices.register_device("cust-1", "dev-1", partner_id="partner-1")
    incident_br.register_incident("partner-1", "inc-p1", incident_type="SHIPMENT_UPDATE_FAILED")
    incident_br.register_recovery("partner-1", "op-p1", status="UNCERTAIN")
    incident_br.register_correlated_transactions(
        "partner-1", "corr-trace-1", [{"transaction_id": "tx-1", "http_status": 502}]
    )

    cat_svc = CategoryService(p1b_repo)
    q_svc = QueueService(p1b_repo, actor_provider=actor_auth)
    routing_eng = RoutingEngine(p1b_repo, queue_service=q_svc)
    assign_svc = AssignmentService(t_repo, p1b_repo, actor_provider=actor_auth)
    rel_svc = RelationshipService(t_repo, p1b_repo, incident_bridge=incident_br)
    part_svc = ParticipantService(
        t_repo, p1b_repo, actor_provider=actor_auth, identity_provider=identity
    )
    partner_res = PartnerResolver(
        fulfilment_resolver=fulfilment,
        historical_routing=hist_routing,
        partner_registry=partner_reg,
    )
    ctx_resolver = ContextResolver(
        ticket_repo=t_repo,
        phase1b_repo=p1b_repo,
        category_service=cat_svc,
        identity_provider=identity,
        order_provider=orders,
        partner_resolver=partner_res,
        shipment_bridge=shipments,
        payment_bridge=payments,
        rewards_bridge=rewards,
        diagnostics_bridge=diagnostics,
        device_bridge=devices,
        incident_bridge=incident_br,
    )
    t_svc = TicketService(
        t_repo,
        identity_provider=identity,
        policy_provider=policy_prov,
        category_service=cat_svc,
        participant_service=part_svc,
    )

    principals = {
        "cust-1": SupportPrincipal(
            actor_id="cust-1",
            actor_type=PrincipalType.CUSTOMER,
            role=SupportRole.CUSTOMER,
            session_epoch="se-1",
        ),
        "care-1": SupportPrincipal(
            actor_id="care-1",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.CUSTOMER_CARE,
            session_epoch="se-a",
        ),
        "tech-1": SupportPrincipal(
            actor_id="tech-1",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.TECHNICAL_ADMIN,
            session_epoch="se-t",
        ),
        "comp-1": SupportPrincipal(
            actor_id="comp-1",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.COMPLIANCE_OFFICER,
            session_epoch="se-c",
        ),
        "ops-p1": SupportPrincipal(
            actor_id="ops-p1",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.OPERATIONS_ADMIN,
            partner_ids=frozenset({"partner-1"}),
            session_epoch="se-p1",
        ),
        "spec-global": SupportPrincipal(
            actor_id="spec-global",
            actor_type=PrincipalType.ADMIN,
            role=SupportRole.OPERATIONS_ADMIN,
            team_scopes=frozenset({"PARTICIPANT_SCOPED"}),
            session_epoch="se-sg",
        ),
    }
    actor_auth.register_actor("spec-global", SupportRole.OPERATIONS_ADMIN)

    async def auth_dep(x_test_actor: str = Header(...)) -> SupportPrincipal:
        if x_test_actor not in principals:
            return await deny_access()
        return principals[x_test_actor]

    app = FastAPI()
    app.include_router(
        create_support_router(
            t_svc,
            principal_dependency=auth_dep,
            category_service=cat_svc,
            queue_service=q_svc,
            routing_engine=routing_eng,
            assignment_service=assign_svc,
            relationship_service=rel_svc,
            participant_service=part_svc,
            context_resolver=ctx_resolver,
        )
    )
    return TestClient(app), cat_svc, t_repo, principals, policy_prov


def _seed_cats(cat_svc, ops_principal, policy_prov):
    import asyncio

    seeded = {}
    for item in seed_reference_categories_for_tests(cat_svc):
        created = asyncio.run(cat_svc.create_category(ops_principal, **item))
        policy_prov.register_policy(
            policy_id="pol-1",
            policy_version_id="pv-1",
            version=1,
            rules={},
            category_id=created.id,
        )
        seeded[created.code] = created
    return seeded


def test_phase2a_customer_bootstrap_contexts_and_self_service_api(tmp_path):
    client, cat_svc, _t_repo, principals, policy_prov = _build_phase2a_test_app(tmp_path)
    _seed_cats(cat_svc, principals["ops-p1"], policy_prov)

    # Bootstrap works cleanly + sets Cache-Control: no-store
    r_boot = client.get("/api/v1/support/customer/bootstrap", headers={"x-test-actor": "cust-1"})
    assert r_boot.status_code == 200
    assert r_boot.headers["cache-control"] == "no-store"
    assert len(r_boot.json()["recent_orders"]) == 1
    assert any(c["code"] == "FOOD_SAFETY_ALERT" for c in r_boot.json()["categories"])

    # F02 Contexts: orderless supported, foreign entity returns generic 404 (INT-01)
    r_ctx = client.get(
        "/api/v1/support/customer/contexts",
        params={"domain": DomainCategory.REWARDS.value},
        headers={"x-test-actor": "cust-1"},
    )
    assert r_ctx.status_code == 200
    assert r_ctx.json()["orderless_allowed"] is True

    r_foreign = client.get(
        "/api/v1/support/customer/contexts",
        params={"entity_type": EntityType.ORDER.value, "entity_id": "ord-foreign"},
        headers={"x-test-actor": "cust-1"},
    )
    assert r_foreign.status_code == 404

    # F22 Safety category bypasses self-service
    r_safety = client.post(
        "/api/v1/support/customer/self-service/check",
        json={"category_code": "FOOD_SAFETY_ALERT", "entity_links": []},
        headers={"x-test-actor": "cust-1"},
    )
    assert r_safety.status_code == 200
    assert r_safety.json()["safety_bypassed"] is True
    assert r_safety.json()["self_service_eligible"] is False

    # F04 Live self-service payment check + F09 active ticket match after ticket create
    r_ss1 = client.post(
        "/api/v1/support/customer/self-service/check",
        json={
            "category_code": "PAYMENT_FAILURE",
            "entity_links": [{"entity_type": "PAYMENT", "entity_id": "pay-1"}],
        },
        headers={"x-test-actor": "cust-1"},
    )
    assert r_ss1.status_code == 200
    assert r_ss1.json()["live_statuses"][0]["payment"]["status"] == "CAPTURED"
    assert r_ss1.json()["active_matching_tickets"] == []

    # Create active ticket linked to pay-1 -> subsequent self-service check detects active case
    pay_cat = next(c for c in r_boot.json()["categories"] if c["code"] == "PAYMENT_FAILURE")
    r_create = client.post(
        "/api/v1/support/customer/tickets",
        json={
            "category_id": pay_cat["id"],
            "domain_category": "PAYMENTS",
            "subject": "Debited without order",
            "description": "Money deducted",
            "source_channel": SourceChannel.FLUTTER_APP.value,
            "priority": Priority.P1.value,
            "severity": Severity.HIGH.value,
            "idempotency_key": "idem-p2a-1",
            "entity_links": [{"entity_type": "PAYMENT", "entity_id": "pay-1"}],
        },
        headers={"x-test-actor": "cust-1"},
    )
    assert r_create.status_code == 201

    r_ss2 = client.post(
        "/api/v1/support/customer/self-service/check",
        json={
            "category_code": "PAYMENT_FAILURE",
            "entity_links": [{"entity_type": "PAYMENT", "entity_id": "pay-1"}],
        },
        headers={"x-test-actor": "cust-1"},
    )
    assert r_ss2.status_code == 200
    assert len(r_ss2.json()["active_matching_tickets"]) == 1

    # Unwired bridge returns 503 on strict live checks rather than hallucinating
    import os

    os.makedirs(tmp_path / "noship", exist_ok=True)
    client_no_ship, cat_svc2, _t2, pr2, pol2 = _build_phase2a_test_app(
        tmp_path / "noship", wire_shipments=False, wire_orders=False
    )
    _seed_cats(cat_svc2, pr2["ops-p1"], pol2)
    # Bootstrap still succeeds gracefully with order_context_available=False (F01), strict=true gives 503
    r_b_deg = client_no_ship.get("/api/v1/support/customer/bootstrap", headers={"x-test-actor": "cust-1"})
    assert r_b_deg.status_code == 200
    assert r_b_deg.json()["order_context_available"] is False
    r_b_strict = client_no_ship.get(
        "/api/v1/support/customer/bootstrap",
        params={"require_live_orders": True},
        headers={"x-test-actor": "cust-1"},
    )
    assert r_b_strict.status_code == 503


def test_phase2a_admin_connector_context_link_entity_reclassify_and_security(tmp_path, monkeypatch):
    client, cat_svc, t_repo, principals, policy_prov = _build_phase2a_test_app(tmp_path)
    import asyncio

    seeded = _seed_cats(cat_svc, principals["ops-p1"], policy_prov)
    cat_diag = seeded["DIAGNOSTIC_BOOKING"]
    cat_safety = seeded["FOOD_SAFETY_ALERT"]

    # Create multi-entity diagnostic + multi-partner ticket
    r_create = client.post(
        "/api/v1/support/admin/tickets",
        json={
            "customer_id": "cust-1",
            "category_id": cat_diag.id,
            "domain_category": "DIAGNOSTICS",
            "subject": "Report and multi-partner order",
            "description": "Booking + order issue",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "idem-admin-p2a",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-1", "partner_id": "partner-1", "line_id": "l1"},
                {"entity_type": "ORDER", "entity_id": "ord-1", "partner_id": "partner-2", "line_id": "l2"},
                {"entity_type": "DIAGNOSTIC_BOOKING", "entity_id": "diag-1", "partner_id": "partner-1"},
            ],
        },
        headers={"x-test-actor": "comp-1"},
    )
    assert r_create.status_code == 201
    tid = r_create.json()["id"]

    # Link connector incident & operation recovery via Phase 2A verified link-entity endpoint (row_version 1 -> 2 -> 3)
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/link-entity",
            json={"entity_type": "INTEGRATION_INCIDENT", "entity_id": "inc-p1", "partner_id": "partner-1", "expected_row_version": 1},
            headers={"x-test-actor": "comp-1"},
        ).status_code
        == 200
    )
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/link-entity",
            json={"entity_type": "OPERATION_RECOVERY", "entity_id": "op-p1", "partner_id": "partner-1", "expected_row_version": 2},
            headers={"x-test-actor": "comp-1"},
        ).status_code
        == 200
    )

    # SEC-04: CUSTOMER_CARE gets redacted clinical summary; COMPLIANCE_OFFICER sees clinical + audit written
    r_care = client.get(
        f"/api/v1/support/admin/tickets/{tid}/connector-context",
        headers={"x-test-actor": "care-1"},
    )
    assert r_care.status_code == 200
    diag_data = next(d for d in r_care.json()["domain_contexts"] if d["entity_type"] == "DIAGNOSTIC_BOOKING")
    assert diag_data["clinical_redacted"] is True
    assert "clinical_summary" not in diag_data["data"]

    # ADM-09: CUSTOMER_CARE blocked from correlation_id trail lookup (403); TECHNICAL_ADMIN allowed (200)
    r_care_corr = client.get(
        f"/api/v1/support/admin/tickets/{tid}/connector-context",
        params={"correlation_id": "corr-trace-1"},
        headers={"x-test-actor": "care-1"},
    )
    assert r_care_corr.status_code == 403

    r_tech_corr = client.get(
        f"/api/v1/support/admin/tickets/{tid}/connector-context",
        params={"correlation_id": "corr-trace-1"},
        headers={"x-test-actor": "tech-1"},
    )
    assert r_tech_corr.status_code == 200
    assert len(r_tech_corr.json()["correlated_transactions"]) == 1

    r_comp = client.get(
        f"/api/v1/support/admin/tickets/{tid}/connector-context",
        headers={"x-test-actor": "comp-1"},
    )
    assert r_comp.status_code == 200
    comp_diag = next(d for d in r_comp.json()["domain_contexts"] if d["entity_type"] == "DIAGNOSTIC_BOOKING")
    assert comp_diag["data"]["clinical_summary"] == "CONFIDENTIAL_HB_A1C_7_2"
    audits = asyncio.run(t_repo.list_audit_entries(ticket_id=tid))
    assert any(a.action == "READ_CLINICAL_CONTEXT" for a in audits)

    # Partner isolation: partner-1 scoped admin only sees partner-1 routes & shipments, never partner-2
    r_p1 = client.get(
        f"/api/v1/support/admin/tickets/{tid}/connector-context",
        headers={"x-test-actor": "ops-p1"},
    )
    assert r_p1.status_code == 200
    assert [s["partner_id"] for s in r_p1.json()["shipments"]] == ["partner-1"]
    assert len(r_p1.json()["incidents"]) == 1
    assert len(r_p1.json()["recoveries"]) == 1

    # PARTICIPANT_SCOPED read + immediate revocation + mutation guard
    assert (
        client.get(
            f"/api/v1/support/admin/tickets/{tid}/connector-context",
            headers={"x-test-actor": "spec-global"},
        ).status_code
        == 403
    )
    r_add_part = client.post(
        f"/api/v1/support/admin/tickets/{tid}/participants",
        json={"actor_id": "spec-global", "participant_role": ParticipantRole.INTERNAL_SPECIALIST.value, "can_reply": False},
        headers={"x-test-actor": "comp-1"},
    )
    assert r_add_part.status_code == 201
    part_id = r_add_part.json()["id"]
    assert (
        client.get(
            f"/api/v1/support/admin/tickets/{tid}/connector-context",
            headers={"x-test-actor": "spec-global"},
        ).status_code
        == 200
    )
    # Read-only participant cannot link entities (403)
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/link-entity",
            json={"entity_type": "PAYMENT", "entity_id": "pay-1", "expected_row_version": 3},
            headers={"x-test-actor": "spec-global"},
        ).status_code
        == 403
    )
    assert (
        client.delete(
            f"/api/v1/support/admin/tickets/{tid}/participants/{part_id}",
            headers={"x-test-actor": "comp-1"},
        ).status_code
        == 200
    )
    assert (
        client.get(
            f"/api/v1/support/admin/tickets/{tid}/connector-context",
            headers={"x-test-actor": "spec-global"},
        ).status_code
        == 403
    )

    # Link entity extra="forbid", ownership check, OCC + atomic outbox & audit
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/link-entity",
            json={
                "entity_type": "PAYMENT",
                "entity_id": "pay-1",
                "expected_row_version": 3,
                "partner_ids": ["partner-2"],
            },
            headers={"x-test-actor": "care-1"},
        ).status_code
        == 422
    )
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/link-entity",
            json={"entity_type": "ORDER", "entity_id": "ord-foreign", "expected_row_version": 3},
            headers={"x-test-actor": "care-1"},
        ).status_code
        == 403
    )
    outbox_before = t_repo.count_outbox_events(tid)
    r_link = client.post(
        f"/api/v1/support/admin/tickets/{tid}/link-entity",
        json={"entity_type": "PAYMENT", "entity_id": "pay-1", "expected_row_version": 3},
        headers={"x-test-actor": "care-1"},
    )
    assert r_link.status_code == 200
    assert r_link.json()["row_version"] == 4
    assert t_repo.count_outbox_events(tid) == outbox_before + 1

    # Stale row_version -> 409 with zero outbox/row side effects
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/reclassify",
            json={"category_code": cat_safety.code, "priority": "P0", "reason": "Safety escalation", "expected_row_version": 3},
            headers={"x-test-actor": "care-1"},
        ).status_code
        == 409
    )
    assert t_repo.count_outbox_events(tid) == outbox_before + 1

    # Valid reclassify to FOOD_SAFETY P0 -> then non-compliance blocked from downgrading
    r_rec = client.post(
        f"/api/v1/support/admin/tickets/{tid}/reclassify",
        json={"category_code": cat_safety.code, "priority": "P0", "reason": "Allergy reported", "expected_row_version": 4},
        headers={"x-test-actor": "care-1"},
    )
    assert r_rec.status_code == 200
    assert r_rec.json()["priority"] == "P0"
    assert r_rec.json()["row_version"] == 5

    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/reclassify",
            json={"category_code": "DIAGNOSTIC_BOOKING", "priority": "P2", "reason": "Try downgrade", "expected_row_version": 5},
            headers={"x-test-actor": "care-1"},
        ).status_code
        == 403
    )
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/reclassify",
            json={"category_code": "DIAGNOSTIC_BOOKING", "priority": "P2", "reason": "Compliance cleared", "expected_row_version": 5},
            headers={"x-test-actor": "comp-1"},
        ).status_code
        == 200
    )

    # Persistence failure rollback guarantee: injecting an outbox failure rolls back ticket & links atomically
    outbox_before_fail = t_repo.count_outbox_events(tid)

    def _boom(*args, **kwargs):
        raise RuntimeError("Simulated disk/outbox write failure")

    with monkeypatch.context() as mp:
        mp.setattr(t_repo, "_insert_audit_and_outbox", _boom)
        import pytest as _pytest

        with _pytest.raises(RuntimeError):
            asyncio.run(
                t_svc_reclassify_rollback_check(
                    t_repo=t_repo,
                    tid=tid,
                    cat_id=cat_safety.id,
                )
            )
    loaded_after = asyncio.run(t_repo.get_ticket(tid))
    assert loaded_after is not None and loaded_after.row_version == 6
    assert loaded_after.category_id == cat_diag.id
    assert t_repo.count_outbox_events(tid) == outbox_before_fail

    # Independent-connection temp-SQLite concurrency test for reclassify_ticket OCC
    from concurrent.futures import ThreadPoolExecutor
    import threading
    from customer_support.domain.errors import ConcurrencyConflictError
    from customer_support.domain.models import AuditLogEntry

    db_file = str(tmp_path / "phase2a.sqlite3")
    barrier = threading.Barrier(2)

    def _race_reclassify(idx: int) -> str:
        conn_repo = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
        barrier.wait(timeout=5)
        try:
            asyncio.run(
                conn_repo.reclassify_ticket(
                    tid,
                    category_id=cat_safety.id if idx == 0 else cat_diag.id,
                    subcategory_id=None,
                    domain_category=DomainCategory.FOOD_SAFETY.value if idx == 0 else DomainCategory.DIAGNOSTICS.value,
                    priority=Priority.P0 if idx == 0 else Priority.P2,
                    expected_row_version=6,
                    correlation_id=f"corr-race-{idx}",
                    audit_entry=AuditLogEntry(
                        id=f"aud-race-{idx}",
                        actor_id="comp-1",
                        actor_type="ADMIN",
                        actor_role="COMPLIANCE_OFFICER",
                        action="RECLASSIFY_TICKET",
                        entity_type="TICKET",
                        entity_id=tid,
                        correlation_id=f"corr-race-{idx}",
                        diff={"reason": f"Race {idx}"},
                        occurred_at="2026-12-16T06:01:00Z",
                        ticket_id=tid,
                        partner_id=None,
                    ),
                    outbox_payload={},
                )
            )
            return "WINNER"
        except ConcurrencyConflictError:
            return "CONFLICT"

    with ThreadPoolExecutor(max_workers=2) as pool:
        outcomes = list(pool.map(_race_reclassify, (0, 1)))
    assert sorted(outcomes) == ["CONFLICT", "WINNER"]


async def t_svc_reclassify_rollback_check(*, t_repo, tid: str, cat_id: str) -> None:
    from customer_support.domain.models import AuditLogEntry

    await t_repo.reclassify_ticket(
        tid,
        category_id=cat_id,
        subcategory_id=None,
        domain_category=DomainCategory.FOOD_SAFETY.value,
        priority=Priority.P0,
        expected_row_version=6,
        correlation_id="corr-rollback",
        audit_entry=AuditLogEntry(
            id="aud-fail",
            actor_id="comp-1",
            actor_type="ADMIN",
            actor_role="COMPLIANCE_OFFICER",
            action="RECLASSIFY_TICKET",
            entity_type="TICKET",
            entity_id=tid,
            correlation_id="corr-rollback",
            diff={},
            occurred_at="2026-12-16T06:00:00Z",
            ticket_id=tid,
            partner_id=None,
        ),
        outbox_payload={},
    )
