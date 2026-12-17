"""Tests for Centralized Callback Operations Queue, Dashboard, Attempt Outcomes, Linking, RBAC & Reports (Python 3.9)."""
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.admin_ops.service import AdminOpsService
from customer_support.domain.enums import (
    CallbackAttemptOutcome,
    CallbackStatus,
    EntityType,
    PrincipalType,
    Priority,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.tickets.assignments import AssignmentService
from customer_support.domain.phase4a.service import KnowledgeBaseService
from customer_support.domain.phase4c.callback_service import HumanSupportService
from customer_support.domain.phase4c.service import ChatService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.persistence.sqlite_admin_ops import SQLiteAdminOpsRepository
from customer_support.persistence.sqlite_callbacks import SQLiteCallbackRepository
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _OpsClock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 9, 0, 0, tzinfo=timezone.utc)  # Wed 14:30 IST

    def __call__(self) -> datetime:
        return self.now

    def iso(self) -> str:
        return self.now.isoformat()


def _actor(role: SupportRole, aid: str, *pids: str, epoch: str = "ep-1") -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype, ep = PrincipalType.CUSTOMER, epoch
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype, ep = PrincipalType.PARTNER, None
    else:
        atype, ep = PrincipalType.ADMIN, None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=ep,
        verified_channels=frozenset({"APP", "PHONE"}),
    )


def _setup_central_cb_ops(tmp_path: Path) -> Dict[str, Any]:
    db_file = str(tmp_path / "cb_ops.db")
    clock = _OpsClock()

    core = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p4a = SQLitePhase4ARepository(core)
    p4c = SQLitePhase4CRepository(core)
    cb_repo = SQLiteCallbackRepository(core)
    admin_repo = SQLiteAdminOpsRepository(core)

    import asyncio

    from customer_support.domain.enums import DomainCategory, Priority, QueueScope, Severity
    from customer_support.domain.phase1b_models import SupportQueue, TicketCategory
    from customer_support.middleware.audit import build_audit_entry

    sup_boot = _actor(SupportRole.SUPER_ADMIN, "boot-admin")
    asyncio.run(
        p1b.create_queue(
            SupportQueue(
                id="q-safety",
                code="FOOD_SAFETY",
                name="Food Safety & Compliance",
                scope=QueueScope.PLATFORM,
                default_priority=Priority.P0,
            ),
            audit_entry=build_audit_entry(
                principal=sup_boot,
                action="QUEUE_CREATED",
                entity_type="QUEUE",
                entity_id="q-safety",
                correlation_id="boot-q-safety",
            ),
        )
    )
    asyncio.run(
        p1b.create_category(
            TicketCategory(
                id="cat-safety",
                code="FOOD_SAFETY_ALERT",
                name="Food Safety Alert",
                domain_category=DomainCategory.FOOD_SAFETY,
                default_priority=Priority.P0,
                default_severity=Severity.CRITICAL,
                is_safety_critical=True,
                active=True,
            ),
            audit_entry=build_audit_entry(
                principal=sup_boot,
                action="CAT_CREATED",
                entity_type="CATEGORY",
                entity_id="cat-safety",
                correlation_id="boot-cat-safety",
            ),
        )
    )
    asyncio.run(
        p1b.create_category(
            TicketCategory(
                id="cat-general",
                code="GENERAL_ENQUIRY",
                name="General Enquiry",
                domain_category=DomainCategory.GENERAL,
                default_priority=Priority.P3,
                default_severity=Severity.LOW,
                active=True,
            ),
            audit_entry=build_audit_entry(
                principal=sup_boot,
                action="CAT_CREATED",
                entity_type="CATEGORY",
                entity_id="cat-general",
                correlation_id="boot-cat-gen",
            ),
        )
    )

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-1")
    ident.register_contact("cust-1", "cref_c1", "+919876500111")
    ident.register_entity("cust-2", EntityType.ORDER, "ord-2")
    ident.register_contact("cust-2", "cref_c2", "+919876500222")

    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    orders.register_order("cust-1", "ord-1", order_reference="#HT-CBOPS-1", total_paid="599.00", remaining_refundable="599.00")

    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(policy_id="pol-cb", policy_version_id="pol-cb-v1", version=1, rules={"auto": True}, category_id="cat-general")
    policies.register_policy(policy_id="pol-saf", policy_version_id="pol-saf-v1", version=1, rules={"auto": True}, category_id="cat-safety")

    actors_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actors_prov.register_actor("ag-1", SupportRole.CUSTOMER_CARE)
    actors_prov.register_actor("ag-2", SupportRole.CUSTOMER_CARE)
    actors_prov.register_assignee("ag-1", "default", None)
    actors_prov.register_assignee("ag-1", "q-care", None)
    actors_prov.register_assignee("ag-2", "default", None)
    actors_prov.register_assignee("ag-2", "q-care", None)

    cat_svc = CategoryService(p1b)
    asgn_svc = AssignmentService(core, p1b, actor_provider=actors_prov)
    t_svc = TicketService(
        core,
        identity_provider=ident,
        policy_provider=policies,
        category_service=cat_svc,
    )
    kb_svc = KnowledgeBaseService(p4a, clock=clock)
    chat_svc = ChatService(
        repo=p4c,
        ticket_service=t_svc,
        knowledge_service=kb_svc,
        identity_provider=ident,
        order_provider=orders,
        rewards_bridge=InMemoryReferenceRewardsWalletBridge(allow_test_reference=True),
        clock_fn=clock.iso,
    )
    hs_svc = HumanSupportService(
        repo=cb_repo,
        ticket_service=t_svc,
        chat_service=chat_svc,
        assignment_service=asgn_svc,
        identity_provider=ident,
        actor_provider=actors_prov,
        clock=clock,
    )
    admin_ops_svc = AdminOpsService(
        admin_repo,
        assignment_service=asgn_svc,
        ticket_repo=core,
        clock=clock,
    )

    actors_map: Dict[str, SupportPrincipal] = {
        "cust-1": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-1"),
        "cust-2": _actor(SupportRole.CUSTOMER, "cust-2", epoch="ep-2"),
        "ag-1": _actor(SupportRole.CUSTOMER_CARE, "ag-1"),
        "ag-2": _actor(SupportRole.CUSTOMER_CARE, "ag-2"),
        "sup-1": _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1"),
        "ops-1": _actor(SupportRole.OPERATIONS_ADMIN, "ops-1"),
        "aud-1": _actor(SupportRole.COMPLIANCE_OFFICER, "aud-1"),
        "partner-1": _actor(SupportRole.PARTNER_AGENT, "p1-ag", "partner-1"),
    }

    async def resolve_principal(x_actor_id: str = Header(default="")) -> SupportPrincipal:
        if x_actor_id not in actors_map:
            raise HTTPException(status_code=401, detail="Authentication required")
        return actors_map[x_actor_id]

    router = create_support_router(
        t_svc,
        principal_dependency=resolve_principal,
        assignment_service=asgn_svc,
        knowledge_service=kb_svc,
        chat_service=chat_svc,
        human_support_service=hs_svc,
        admin_ops_service=admin_ops_svc,
    )
    app = FastAPI()
    app.include_router(router)
    return {"client": TestClient(app), "clock": clock, "core": core, "cb_repo": cb_repo}


def test_centralized_callback_queue_views_rbac_attempts_linking_and_reporting(tmp_path: Path) -> None:
    env = _setup_central_cb_ops(tmp_path)
    c: TestClient = env["client"]
    clock: _OpsClock = env["clock"]

    cust1 = {"x-actor-id": "cust-1"}
    cust2 = {"x-actor-id": "cust-2"}
    ag1 = {"x-actor-id": "ag-1"}
    ag2 = {"x-actor-id": "ag-2"}
    sup = {"x-actor-id": "sup-1"}
    aud = {"x-actor-id": "aud-1"}
    partner = {"x-actor-id": "partner-1"}

    # 1. Create enquiry-only callback (NO forced ticket creation) + ticket-linked callback from different surfaces
    r_enq = c.post(
        "/api/v1/support/customer/callbacks",
        headers=cust1,
        json={
            "contact_ref": "cref_c1",
            "explicit_consent_confirmed": True,
            "issue_summary": "General question about shipping times",
            "source_surface": "TALK_TO_HUMAN",
            "enquiry_only": True,
            "create_ticket": False,
            "idempotency_key": "cb-enq-1",
        },
    )
    assert r_enq.status_code == 201
    cb_enq = r_enq.json()["callback"]
    assert cb_enq["ticket_id"] is None
    assert cb_enq["source_surface"] == "TALK_TO_HUMAN"
    assert cb_enq["next_action"] == "DIAL"

    # Second enquiry callback for cust-2 that will be follow-up ticket linked & safety escalated
    r_cb2 = c.post(
        "/api/v1/support/customer/callbacks",
        headers=cust2,
        json={
            "contact_ref": "cref_c2",
            "explicit_consent_confirmed": True,
            "issue_summary": "Need call about odd taste after delivery",
            "source_surface": "ORDER_HELP",
            "enquiry_only": True,
            "create_ticket": False,
            "priority": "P1",
            "idempotency_key": "cb-enq-2",
        },
    )
    assert r_cb2.status_code == 201
    cb2 = r_cb2.json()["callback"]
    assert cb2["ticket_id"] is None and cb2["source_surface"] == "ORDER_HELP"

    # 2. RBAC enforcement across queue, bulk assign, reassignment, contact reveal & partner denial
    assert c.get("/api/v1/support/admin/callbacks/queue", headers=partner).status_code == 403
    assert c.get("/api/v1/support/admin/callbacks/queue", headers=aud).status_code == 200  # Compliance Auditor read-only OK
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{cb_enq['id']}/contact-reveal",
            headers=aud,
            json={"reason": "Trying to inspect PII as auditor"},
        ).status_code
        == 403
    )
    assert (
        c.post(
            "/api/v1/support/admin/callbacks/bulk-assign",
            headers=ag1,
            json={"items": [{"callback_id": cb_enq["id"], "expected_row_version": 1}], "assigned_agent_id": "ag-1", "reason": "Bulk test"},
        ).status_code
        == 403
    )
    # Customer Care CAN self-claim an unassigned callback
    self_claim = c.post(
        f"/api/v1/support/admin/callbacks/{cb_enq['id']}/assign",
        headers=ag1,
        json={"assigned_agent_id": "ag-1", "assigned_queue_id": "q-care", "expected_row_version": 1},
    )
    assert self_claim.status_code == 200
    assert self_claim.json()["assigned_agent_id"] == "ag-1"

    # Customer Care CANNOT reassign away to another agent without supervisor role
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{cb_enq['id']}/assign",
            headers=ag2,
            json={
                "assigned_agent_id": "ag-2",
                "assignment_reason": "Steal ownership",
                "expected_row_version": self_claim.json()["row_version"],
            },
        ).status_code
        == 403
    )

    # Supervisor reassign requires reason & enforces OCC
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{cb_enq['id']}/assign",
            headers=sup,
            json={
                "assigned_agent_id": "ag-2",
                "assigned_team_id": "team-care-north",
                "expected_row_version": self_claim.json()["row_version"],
            },
        ).status_code
        == 422
    )
    # Supervisor bulk-assign works on unassigned cb2 while detecting stale OCC on cb_enq!
    bulk = c.post(
        "/api/v1/support/admin/callbacks/bulk-assign",
        headers=sup,
        json={
            "items": [
                {"callback_id": cb_enq["id"], "expected_row_version": 1},  # stale!
                {"callback_id": cb2["id"], "expected_row_version": 1},
            ],
            "assigned_agent_id": "ag-1",
            "assigned_queue_id": "q-care",
            "assigned_team_id": "team-west",
            "reason": "Shift handoff assignment",
        },
    )
    assert bulk.status_code == 200
    assert bulk.json()["conflicts"] == 1 and bulk.json()["succeeded"] == 1

    # 3. Authorized contact reveal for manual tel: dial records immutable audit trail
    rev = c.post(
        f"/api/v1/support/admin/callbacks/{cb_enq['id']}/contact-reveal",
        headers=ag1,
        json={"reason": "Preparing manual customer callback"},
    )
    assert rev.status_code == 200
    assert rev.json()["phone_e164"] == "+919876500111"
    assert rev.json()["tel_uri"] == "tel:+919876500111"
    assert rev.json()["automated_dialer_enabled"] is False and rev.json()["manual_dial_only"] is True

    # 4. Attempt outcomes: OTHER requires explanation; CUSTOMER_REQUESTED_ANOTHER_TIME schedules;
    #    CONNECTED + close_as_enquiry completes WITHOUT creating a spurious ticket!
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{cb_enq['id']}/attempts",
            headers=ag1,
            json={
                "outcome": CallbackAttemptOutcome.OTHER.value,
                "notes": "no",
                "expected_row_version": self_claim.json()["row_version"],
            },
        ).status_code
        == 422
    )
    a1 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_enq['id']}/attempts",
        headers=ag1,
        json={
            "outcome": CallbackAttemptOutcome.CUSTOMER_REQUESTED_ANOTHER_TIME.value,
            "notes": "Customer in meeting, asked to call at 3-6 PM",
            "duration_seconds": 25,
            "disposition": "RESCHEDULED",
            "call_mode": "MANUAL_TEL",
            "next_slot_id": "2026-12-16:15_18",
            "expected_row_version": self_claim.json()["row_version"],
        },
    )
    assert a1.status_code == 200
    assert a1.json()["status"] == CallbackStatus.SCHEDULED.value
    assert a1.json()["last_duration_seconds"] == 25

    a2 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_enq['id']}/attempts",
        headers=ag1,
        json={
            "outcome": CallbackAttemptOutcome.CONNECTED.value,
            "notes": "Answered shipping timeline question; customer satisfied",
            "duration_seconds": 140,
            "disposition": "GENERAL_ENQUIRY_RESOLVED",
            "close_as_enquiry": True,
            "expected_row_version": a1.json()["row_version"],
        },
    )
    assert a2.status_code == 200
    assert a2.json()["status"] == CallbackStatus.COMPLETED.value
    assert a2.json()["ticket_id"] is None
    assert a2.json()["enquiry_closed_without_ticket"] is True

    # 5. Escalate cb2 to P0 Food Safety ticket during call (creates P0 ticket, routes to FOOD_SAFETY queue, links bi-directionally!)
    a_cb2 = c.post(
        f"/api/v1/support/admin/callbacks/{cb2['id']}/attempts",
        headers=ag1,
        json={
            "outcome": CallbackAttemptOutcome.CONNECTED.value,
            "notes": "Customer reported chemical taste and vomiting after shake",
            "duration_seconds": 195,
            "escalate_to_safety": True,
            "close_as_enquiry": True,
            "expected_row_version": 2,
        },
    )
    assert a_cb2.status_code == 200
    p0_tid = a_cb2.json()["ticket_id"]
    assert p0_tid is not None
    assert a_cb2.json()["is_safety_urgent"] is True
    assert a_cb2.json()["priority"] == Priority.P0.value

    # Multiple sequential callbacks on same ticket (since cb2 is now COMPLETED, cust2 can request a follow-up callback on p0_tid!)
    r_followup = c.post(
        "/api/v1/support/customer/callbacks",
        headers=cust2,
        json={
            "contact_ref": "cref_c2",
            "explicit_consent_confirmed": True,
            "ticket_id": p0_tid,
            "issue_summary": "Need follow-up on batch lab check",
            "source_surface": "TICKET_DETAIL",
            "idempotency_key": "cb-followup-1",
        },
    )
    assert r_followup.status_code == 201
    assert r_followup.json()["callback"]["ticket_id"] == p0_tid

    # Verify BOTH callbacks appear inside Ticket Detail (Admin + Customer), while partner role gets suppressed
    t_admin = c.get(f"/api/v1/support/admin/tickets/{p0_tid}", headers=sup).json()
    assert len(t_admin["related_callbacks"]) == 2
    t_cust = c.get(f"/api/v1/support/customer/tickets/{p0_tid}", headers=cust2).json()
    assert len(t_cust["related_callbacks"]) == 2
    assert all("contact_masked" not in rc for rc in t_cust["related_callbacks"])

    # 6. Centralized Queue Views, Filtering, Dashboard KPIs & Operational Callback Report
    # Advance clock 2 hours so r_followup SLA due_at (30m) is OVERDUE!
    clock.now = datetime(2026, 12, 16, 11, 30, 0, tzinfo=timezone.utc)
    q_overdue = c.get("/api/v1/support/admin/callbacks/queue?view=OVERDUE_BREACHED", headers=sup).json()
    assert q_overdue["total"] == 1
    assert q_overdue["items"][0]["id"] == r_followup.json()["callback"]["id"]
    assert q_overdue["items"][0]["is_overdue"] is True
    assert q_overdue["kpis"]["completed"] == 2
    assert q_overdue["kpis"]["overdue_breached"] == 1

    dash = c.get("/api/v1/support/admin/dashboard/intelligence", headers=sup).json()
    assert dash["indicators"]["pending_callbacks"] == 1
    assert dash["indicators"]["overdue_callbacks"] == 1
    assert dash["callback_operations_summary"]["completed_callbacks"] == 2
    assert len(dash["callback_operations_summary"]["executive_workload"]) >= 1

    rep = c.get("/api/v1/support/admin/reports/callbacks", headers=sup).json()
    assert rep["total_callbacks"] == 3
    assert rep["completed_count"] == 2
    assert rep["enquiry_closed_without_ticket_count"] == 1
    assert rep["safety_escalation_count"] >= 1
    assert rep["ticket_conversion_count"] == 2
    assert "CONNECTED" in rep["by_outcome"]
    assert c.get("/api/v1/support/admin/reports/callbacks", headers=partner).status_code == 403
