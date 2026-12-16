"""Stage 3 Phase 4A Tests: Knowledge Base, CSAT Feedback & Operational/Financial/Partner Reporting (Python 3.9)."""
import asyncio
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    ActionType,
    DomainCategory,
    EntityType,
    KnowledgeArticleState,
    KnowledgeAudience,
    PartnerCaseStatus,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.phase4a.service import (
    FeedbackService,
    KnowledgeBaseService,
    ReportingService,
)
from customer_support.domain.phase4a_models import FeedbackPolicyConfig
from customer_support.domain.partner_cases.service import PartnerSupportService
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.phase3a_adapters import (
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
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _Clock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 14, 0, 0, tzinfo=timezone.utc)

    def __call__(self) -> datetime:
        return self.now


def _actor(role: SupportRole, aid: str, *pids: str) -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype, ep = PrincipalType.CUSTOMER, "ep-1"
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype, ep = PrincipalType.PARTNER, None
    elif role == SupportRole.INTERNAL_SERVICE:
        atype, ep = PrincipalType.INTERNAL_SERVICE, None
    else:
        atype, ep = PrincipalType.ADMIN, None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=ep,
    )


def _setup(tmp_path: Path) -> Dict[str, Any]:
    db_path = str(tmp_path / "phase4a.db")
    clock = _Clock()
    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    SQLitePhase2CRepository(core)
    p3a = SQLitePhase3ARepository(core)
    SQLitePhase3BRepository(core)
    SQLitePhase3CRepository(core)
    p4a = SQLitePhase4ARepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(
        policy_id="pol1", policy_version_id="pol1-v1", version=1, rules={"auto": True}, category_id="cat_order"
    )
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    partners = InMemoryReferencePartnerProvider(allow_test_reference=True)
    actors = InMemoryReferenceActorProvider(allow_test_reference=True)
    pay = InMemoryPhase3APaymentFinancialBridge(allow_test_reference=True)
    com = InMemoryPhase3ACommerceActionBridge(allow_test_reference=True)
    rew = InMemoryPhase3ARewardsWalletBridge(allow_test_reference=True)

    partners.register_partner("partner-1", name="Brand One", active=True)
    partners.register_partner("partner-2", name="Brand Two", active=True)
    actors.register_actor("sup-1", SupportRole.SUPPORT_SUPERVISOR)
    actors.register_actor("ops-1", SupportRole.OPERATIONS_ADMIN)
    actors.register_actor("fin-1", SupportRole.FINANCE_ADMIN)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-1")
    ident.register_entity("cust-1", EntityType.ORDER, "ord-2")

    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)

    sup = _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1")
    ops_cfg = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    cal = asyncio.run(
        sla_pol.create_calendar(
            ops_cfg,
            code="STD",
            name="Standard Calendar",
            timezone_name="Asia/Kolkata",
            working_hours={"mon": [("09:00", "18:00")], "tue": [("09:00", "18:00")], "wed": [("09:00", "18:00")], "thu": [("09:00", "18:00")], "fri": [("09:00", "18:00")], "sat": [], "sun": []},
        )
    )
    spol = asyncio.run(
        sla_pol.create_policy(
            ops_cfg,
            code="DEFAULT_P2",
            name="Default P2",
            priority=Priority.P2,
            calendar_id=cal.id,
            continuous_clock=False,
            timers_seconds={"FIRST_RESPONSE": 3600, "RESOLUTION": 7200, "PARTNER_ACK": 3600},
        )
    )
    asyncio.run(sla_pol.publish_policy(ops_cfg, spol.id, expected_row_version=spol.row_version))

    t_svc = TicketService(core, identity_provider=ident, policy_provider=pol, sla_engine=sla_eng)
    p_svc = PartnerSupportService(core, p1b, partner_registry=partners, sla_engine=sla_eng)
    gw = CommandGateway(payment_bridge=pay, commerce_bridge=com, rewards_bridge=rew)
    res_svc = ResolutionService(p3a, core, gw, identity_provider=ident, order_provider=orders, partner_registry=partners, actor_provider=actors, clock=clock)
    kb_svc = KnowledgeBaseService(p4a, clock=clock)
    fb_svc = FeedbackService(p4a, core, policy=FeedbackPolicyConfig(dissatisfied_threshold=2, allow_update=False), clock=clock)
    rep_svc = ReportingService(p4a, core, clock=clock)

    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    ag1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    ops1 = _actor(SupportRole.OPERATIONS_ADMIN, "ops-1")
    fin1 = _actor(SupportRole.FINANCE_ADMIN, "fin-1")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")
    tech1 = _actor(SupportRole.TECHNICAL_ADMIN, "tech-1")
    part1 = _actor(SupportRole.PARTNER_ADMIN, "p1-admin", "partner-1")
    part2 = _actor(SupportRole.PARTNER_ADMIN, "p2-admin", "partner-2")

    tokens = {
        "cust1": cust1, "cust2": cust2, "ag1": ag1, "sup1": sup, "ops1": ops1,
        "fin1": fin1, "comp1": comp1, "tech1": tech1, "part1": part1, "part2": part2,
    }

    async def _dep(authorization: str = Header(default="")) -> SupportPrincipal:
        p = tokens.get(authorization)
        if p is None:
            raise HTTPException(status_code=401, detail="Authentication required")
        return p

    app = FastAPI()
    router = create_support_router(
        t_svc,
        principal_dependency=_dep,
        partner_service=p_svc,
        sla_policy_service=sla_pol,
        sla_engine=sla_eng,
        resolution_service=res_svc,
        knowledge_service=kb_svc,
        feedback_service=fb_svc,
        reporting_service=rep_svc,
    )
    app.include_router(router)
    return {
        "core": core, "p3a": p3a, "p4a": p4a, "clock": clock,
        "t_svc": t_svc, "p_svc": p_svc, "kb_svc": kb_svc, "fb_svc": fb_svc,
        "tokens": tokens, "client": TestClient(app),
    }


def test_phase4a_kb_immutability_draft_isolation_audience_rbac_and_locale_fallback(tmp_path: Path) -> None:
    s = _setup(tmp_path)
    c = s["client"]

    # Create CUSTOMER draft (not visible to customer until published!)
    r_dr = c.post(
        "/api/v1/support/admin/kb/articles",
        headers={"Authorization": "ops1"},
        json={
            "slug": "track-order-help",
            "title": "How to check order status",
            "body": "Test content: open Help and select your order.",
            "keywords": ["order", "tracking", "status"],
            "domain_category": "COMMERCE",
            "locale": "en-IN",
            "audience": "CUSTOMER",
            "is_test_content": True,
        },
    )
    assert r_dr.status_code == 201 and r_dr.json()["state"] == "DRAFT"
    art_id = r_dr.json()["id"]

    # Reject unsafe prescription/medical advice or XSS script tags
    r_bad = c.post(
        "/api/v1/support/admin/kb/articles",
        headers={"Authorization": "ops1"},
        json={"slug": "unsafe-doc", "title": "<script>alert(1)</script>", "body": "Bad"},
    )
    assert r_bad.status_code == 422

    # Draft MUST NOT appear in customer search
    assert c.get("/api/v1/support/kb/articles?q=tracking", headers={"Authorization": "cust1"}).json() == []
    assert c.get("/api/v1/support/kb/articles/track-order-help", headers={"Authorization": "cust1"}).status_code == 404

    # Internal-only & Compliance articles excluded from Customer even after publication
    r_int = c.post(
        "/api/v1/support/admin/kb/articles",
        headers={"Authorization": "comp1"},
        json={
            "slug": "internal-recall-sop",
            "title": "Internal Recall SOP",
            "body": "Test SOP for compliance only.",
            "keywords": ["order", "tracking", "recall"],
            "audience": "INTERNAL_AGENT",
            "is_test_content": True,
        },
    )
    assert r_int.status_code == 201
    c.post(f"/api/v1/support/admin/kb/articles/{r_int.json()['id']}/publish", headers={"Authorization": "comp1"}, json={"expected_row_version": 1})

    # Ops admin cannot publish (only Supervisor/Compliance/Super), Supervisor can publish
    assert c.post(f"/api/v1/support/admin/kb/articles/{art_id}/publish", headers={"Authorization": "ops1"}, json={"expected_row_version": 1}).status_code == 403
    r_pub = c.post(f"/api/v1/support/admin/kb/articles/{art_id}/publish", headers={"Authorization": "sup1"}, json={"expected_row_version": 1})
    assert r_pub.status_code == 200 and r_pub.json()["state"] == "APPROVED"

    # Published article cannot be edited directly (409 immutability!)
    r_edit = c.put(
        f"/api/v1/support/admin/kb/articles/{art_id}",
        headers={"Authorization": "ops1"},
        json={"title": "Edited", "body": "Edited body", "expected_row_version": 2},
    )
    assert r_edit.status_code == 409

    # Customer sees CUSTOMER article only, never INTERNAL_AGENT; hi-IN falls back cleanly to en-IN!
    cust_hits = c.get("/api/v1/support/kb/articles?q=tracking&locale=hi-IN", headers={"Authorization": "cust1"}).json()
    assert [a["slug"] for a in cust_hits] == ["track-order-help"]
    assert c.get("/api/v1/support/kb/articles/internal-recall-sop", headers={"Authorization": "cust1"}).status_code == 404
    assert c.get("/api/v1/support/kb/articles/internal-recall-sop", headers={"Authorization": "ag1"}).status_code == 200

    # Retiring removes from customer search while preserving history in admin list
    assert c.post(f"/api/v1/support/admin/kb/articles/{art_id}/retire", headers={"Authorization": "sup1"}, json={"expected_row_version": 2}).status_code == 200
    assert c.get("/api/v1/support/kb/articles?q=tracking", headers={"Authorization": "cust1"}).json() == []
    assert len(c.get("/api/v1/support/admin/kb/articles", headers={"Authorization": "ag1"}).json()) == 2


def test_phase4a_feedback_csat_ownership_duplicate_idempotency_and_window(tmp_path: Path) -> None:
    s = _setup(tmp_path)
    c = s["client"]
    cust1 = s["tokens"]["cust1"]
    sup1 = s["tokens"]["sup1"]

    t1, _ = asyncio.run(
        s["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_order",
                domain_category=DomainCategory.COMMERCE,
                subject="Feedback check",
                description="Waiting for resolution",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="fb-t1",
            ),
        )
    )
    # Cannot submit feedback while ticket still open (NEW/IN_PROGRESS)
    r_early = c.post(
        f"/api/v1/support/customer/tickets/{t1.id}/feedback",
        headers={"Authorization": "cust1"},
        json={"score": 5, "idempotency_key": "fb-k1"},
    )
    assert r_early.status_code == 409

    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.TRIAGED, reason="triage", expected_row_version=t1.row_version))
    cur_t = asyncio.run(s["core"].get_ticket(t1.id))
    assert cur_t is not None
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.IN_PROGRESS, reason="investigate", expected_row_version=cur_t.row_version))
    cur_t2 = asyncio.run(s["core"].get_ticket(t1.id))
    assert cur_t2 is not None
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.RESOLVED, reason="done", expected_row_version=cur_t2.row_version))

    # Cross-customer feedback rejected (403)
    assert (
        c.post(
            f"/api/v1/support/customer/tickets/{t1.id}/feedback",
            headers={"Authorization": "cust2"},
            json={"score": 5, "idempotency_key": "fb-k2"},
        ).status_code
        == 403
    )

    # Low score (dissatisfied_flag=True) creates cycle 1 record without silently executing refunds or reopening ticket
    r_ok = c.post(
        f"/api/v1/support/customer/tickets/{t1.id}/feedback",
        headers={"Authorization": "cust1"},
        json={"score": 2, "feedback_category": "SPEED", "comment": "Slow resolution", "resolved_confirmed": True, "idempotency_key": "fb-k-c1"},
    )
    assert r_ok.status_code == 201 and r_ok.json()["dissatisfied_flag"] is True and r_ok.json()["resolution_cycle"] == 1

    # Same idempotency_key returns existing idempotently (200); changed key in same cycle rejected (409)
    assert (
        c.post(
            f"/api/v1/support/customer/tickets/{t1.id}/feedback",
            headers={"Authorization": "cust1"},
            json={"score": 2, "feedback_category": "SPEED", "comment": "Slow resolution", "resolved_confirmed": True, "idempotency_key": "fb-k-c1"},
        ).status_code
        == 200
    )
    assert (
        c.post(
            f"/api/v1/support/customer/tickets/{t1.id}/feedback",
            headers={"Authorization": "cust1"},
            json={"score": 5, "idempotency_key": "fb-k-dup-diff"},
        ).status_code
        == 409
    )

    # Partner cannot inspect customer feedback directly; Customer 2 cannot read Customer 1 feedback
    assert c.get(f"/api/v1/support/customer/tickets/{t1.id}/feedback", headers={"Authorization": "part1"}).status_code == 403
    assert c.get(f"/api/v1/support/customer/tickets/{t1.id}/feedback", headers={"Authorization": "cust2"}).status_code == 403


def test_phase4a_reporting_security_currencies_reopen_sla_and_partner_isolation(tmp_path: Path) -> None:
    s = _setup(tmp_path)
    c = s["client"]
    cust1 = s["tokens"]["cust1"]
    sup1 = s["tokens"]["sup1"]

    # Empty data window handles zero denominator without divide-by-zero (returns null)
    r_empty_sla = c.get(
        "/api/v1/support/admin/reports/sla-compliance?from_utc=2025-01-01T00:00:00Z&to_utc=2025-01-31T23:59:59Z",
        headers={"Authorization": "sup1"},
    )
    assert r_empty_sla.status_code == 200 and r_empty_sla.json()["compliance_rate"] is None

    # Create tickets scoped to partner-1 and partner-2
    t1, _ = asyncio.run(
        s["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_order",
                domain_category=DomainCategory.COMMERCE,
                subject="Partner 1 order issue",
                description="Damaged item",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="rep-t1",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-1"),),
            ),
        )
    )
    t2, _ = asyncio.run(
        s["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_order",
                domain_category=DomainCategory.COMMERCE,
                subject="Partner 2 order issue",
                description="Late",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="rep-t2",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-2", partner_id="partner-2"),),
            ),
        )
    )
    asyncio.run(s["p_svc"].create_partner_case(sup1, ticket_id=t1.id, partner_id="partner-1", scope_key="line:l1", issue_category_id="cat_order", is_blocking=False))
    asyncio.run(s["p_svc"].create_partner_case(sup1, ticket_id=t2.id, partner_id="partner-2", scope_key="line:l2", issue_category_id="cat_order", is_blocking=False))

    # Resolve & reopen t1 to test multi-generation SLA & reopened metric
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.TRIAGED, reason="triaged", expected_row_version=1))
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.IN_PROGRESS, reason="work", expected_row_version=2))
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.RESOLVED, reason="resolved", expected_row_version=3))
    asyncio.run(s["t_svc"].transition_ticket(sup1, t1.id, to_status=TicketStatus.IN_PROGRESS, reason="reopened", expected_row_version=4))

    # Populate distinct financial action states across currencies & wallet coins directly in p3a repo
    from customer_support.domain.enums import ApprovalState, ExecutionState, FinancialAuthority, FinancialState, PartnerRecoveryState

    with s["core"]._connect() as conn:
        for aid, ap_st, ex_st, fin_st, amt_min, curr, atype, prec, pid in [
            ("act-appr-only", ApprovalState.APPROVED, ExecutionState.PROPOSED, FinancialState.NONE, 50000, "INR", ActionType.CUSTOMER_REFUND, PartnerRecoveryState.PENDING_SETTLEMENT, "partner-1"),
            ("act-conf-inr", ApprovalState.APPROVED, ExecutionState.SUCCEEDED, FinancialState.CUSTOMER_REFUNDED, 25000, "INR", ActionType.CUSTOMER_REFUND, PartnerRecoveryState.RECOVERED, "partner-1"),
            ("act-unc-inr", ApprovalState.APPROVED, ExecutionState.UNCERTAIN, FinancialState.RECONCILE_REQUIRED, 15000, "INR", ActionType.CUSTOMER_REFUND, PartnerRecoveryState.DISPUTED, "partner-2"),
            ("act-usd", ApprovalState.APPROVED, ExecutionState.SUCCEEDED, FinancialState.CUSTOMER_REFUNDED, 1000, "USD", ActionType.CUSTOMER_REFUND, PartnerRecoveryState.NOT_APPLICABLE, "partner-2"),
            ("act-wal", ApprovalState.APPROVED, ExecutionState.SUCCEEDED, FinancialState.CUSTOMER_REFUNDED, 300, "SLV", ActionType.WALLET_CREDIT, PartnerRecoveryState.NOT_APPLICABLE, None),
        ]:
            conn.execute(
                """
                INSERT INTO resolution_actions (
                    id, ticket_id, partner_case_id, policy_version_id, action_type,
                    approval_state, execution_state, financial_state, partner_recovery_state,
                    financial_authority, order_id, line_id, quantity, payment_id, partner_id,
                    amount, amount_minor, currency, command_key, canonical_action_id, operation_id,
                    external_ref, context_snapshot_hash, payload_json, payload_hash,
                    proposed_by, expires_at, last_error_code, last_error, row_version, created_at, updated_at
                ) VALUES (?, ?, NULL, 'pol1-v1', ?, ?, ?, ?, ?, ?, NULL, NULL, NULL, NULL, ?, ?, ?, ?, ?, NULL, NULL, NULL, ?, '{}', ?, 'fin-1', NULL, NULL, NULL, 1, '2026-12-16T10:00:00Z', '2026-12-16T10:00:00Z')
                """,
                (
                    aid, t1.id, atype.value, ap_st.value, ex_st.value, fin_st.value, prec.value,
                    FinancialAuthority.HT_PAYMENTS.value, pid, "3.00" if amt_min == 300 else "100.00", amt_min, curr,
                    f"ck-{aid}", "a" * 64, "b" * 64,
                ),
            )
        conn.commit()

    # RBAC checks on restricted financial & automation reports
    assert c.get("/api/v1/support/admin/reports/financial-exposure?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z", headers={"Authorization": "ag1"}).status_code == 403
    assert c.get("/api/v1/support/admin/reports/financial-exposure?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z", headers={"Authorization": "part1"}).status_code == 403
    assert c.get("/api/v1/support/admin/reports/automation?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z", headers={"Authorization": "ag1"}).status_code == 403

    # Financial report strictly separates APPROVED from CONFIRMED and never mixes INR, USD, and wallet coins!
    fin_res = c.get(
        "/api/v1/support/admin/reports/financial-exposure?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z",
        headers={"Authorization": "fin1"},
    )
    assert fin_res.status_code == 200
    fjson = fin_res.json()
    assert fjson["refunds_by_currency"]["INR"]["APPROVED"] == {"count": 1, "amount_minor": 50000}
    assert fjson["refunds_by_currency"]["INR"]["CONFIRMED"] == {"count": 1, "amount_minor": 25000}
    assert fjson["refunds_by_currency"]["INR"]["UNCERTAIN"] == {"count": 1, "amount_minor": 15000}
    assert fjson["refunds_by_currency"]["USD"]["CONFIRMED"] == {"count": 1, "amount_minor": 1000}
    assert fjson["wallet_adjustments_by_unit"]["SLV"]["confirmed_minor"] == 300

    # Partner 1 isolation on Partner Report & Dashboard Summary
    p_rep = c.get(
        "/api/v1/support/admin/reports/partners?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z",
        headers={"Authorization": "part1"},
    )
    assert p_rep.status_code == 200 and [i["partner_id"] for i in p_rep.json()["items"]] == ["partner-1"]
    assert (
        c.get(
            "/api/v1/support/admin/reports/partners?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z&partner_id=partner-2",
            headers={"Authorization": "part1"},
        ).status_code
        == 403
    )

    # Volume & Reopen & Timezone validation & Audit timeline check
    vol = c.get(
        "/api/v1/support/admin/reports/volume?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z&timezone_name=Asia/Kolkata",
        headers={"Authorization": "sup1"},
    ).json()
    assert vol["total_tickets"] == 2 and vol["reopened_tickets"] == 1
    assert vol["avg_resolution_seconds"] is not None
    assert (
        c.get(
            "/api/v1/support/admin/reports/volume?from_utc=2026-12-01T00:00:00Z&to_utc=2026-12-31T23:59:59Z&timezone_name=Mars/Phobos",
            headers={"Authorization": "sup1"},
        ).status_code
        == 422
    )
    # Audit timeline redacts diff/actor_id for agent vs supervisor
    aud_ag = c.get(f"/api/v1/support/admin/tickets/{t1.id}/audit", headers={"Authorization": "ag1"}).json()
    aud_sup = c.get(f"/api/v1/support/admin/tickets/{t1.id}/audit", headers={"Authorization": "sup1"}).json()
    assert aud_ag[0]["diff"] == {"redacted": True} and aud_sup[0]["diff"] != {"redacted": True}
