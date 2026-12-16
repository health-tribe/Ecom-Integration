"""Phase 1B FastAPI HTTP endpoint, RBAC, Cache-Control, and Persistence Integration tests."""
from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.categories.service import CategoryService
from customer_support.domain.enums import EntityType, PrincipalType, SupportRole
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.partner_cases.service import PartnerSupportService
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
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _build_phase1b_app():
    repo = SQLiteReferenceTicketRepository(":memory:", allow_test_reference=True)
    repo1b = SQLitePhase1BRepository(repo)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-api-1")
    ident.register_entity("cust-1", EntityType.ORDER, "ord-api-2")
    ident.register_entity("cust-1", EntityType.ACCOUNT, "cust-1")
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(policy_id="pol-api", policy_version_id="pv-api-1", version=1, rules={}, category_id="cat_order")

    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actor_prov.register_actor("p1-user", SupportRole.PARTNER_AGENT, partner_ids=frozenset({"partner-1"}))
    actor_prov.register_actor("spec-p1", SupportRole.SUPPORT_SUPERVISOR, partner_ids=frozenset({"partner-1"}))
    actor_prov.register_actor("spec-p2", SupportRole.TECHNICAL_ADMIN, partner_ids=frozenset({"partner-2"}))
    actor_prov.register_actor("spec-global", SupportRole.TECHNICAL_ADMIN)
    partner_reg = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partner_reg.register_partner("partner-1", name="Partner One", provider="shopify", connection_id="conn-1")
    partner_reg.register_partner("partner-2", name="Partner Two", provider="shopify", connection_id="conn-2")
    partner_reg.register_order_attribution("ord-api-1", "partner-1", connection_id="conn-1", provider="shopify")
    partner_reg.register_order_attribution("ord-api-2", "partner-2", connection_id="conn-2", provider="shopify")
    inc_bridge = InMemoryReferenceIncidentBridge(allow_test_reference=True)
    inc_bridge.register_incident("PLATFORM", "inc-api-1", status="OPEN")

    cat_svc = CategoryService(repo1b)
    q_svc = QueueService(repo1b, actor_provider=actor_prov)
    r_eng = RoutingEngine(repo1b, queue_service=q_svc)
    asg_svc = AssignmentService(repo, repo1b, actor_provider=actor_prov)
    p_svc = PartnerSupportService(repo, repo1b, partner_registry=partner_reg)
    rel_svc = RelationshipService(repo, repo1b, incident_bridge=inc_bridge)
    part_svc = ParticipantService(repo, repo1b, actor_provider=actor_prov, identity_provider=ident)

    t_svc = TicketService(
        repo,
        identity_provider=ident,
        policy_provider=pol,
        category_service=cat_svc,
        partner_case_service=p_svc,
        participant_service=part_svc,
    )

    tokens = {
        "tok-cust1": SupportPrincipal(actor_id="cust-1", actor_type=PrincipalType.CUSTOMER, role=SupportRole.CUSTOMER, session_epoch="ep-1"),
        "tok-cust2": SupportPrincipal(actor_id="cust-2", actor_type=PrincipalType.CUSTOMER, role=SupportRole.CUSTOMER, session_epoch="ep-2"),
        "tok-ops": SupportPrincipal(actor_id="ops-1", actor_type=PrincipalType.ADMIN, role=SupportRole.OPERATIONS_ADMIN),
        "tok-agent1": SupportPrincipal(actor_id="agent-1", actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE),
        "tok-scoped-p1": SupportPrincipal(actor_id="spec-p1", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR, partner_ids=frozenset({"partner-1"})),
        "tok-scoped-p2": SupportPrincipal(actor_id="spec-p2", actor_type=PrincipalType.ADMIN, role=SupportRole.SUPPORT_SUPERVISOR, partner_ids=frozenset({"partner-2"})),
        "tok-spec-global": SupportPrincipal(actor_id="spec-global", actor_type=PrincipalType.ADMIN, role=SupportRole.TECHNICAL_ADMIN, team_scopes=frozenset({"PARTICIPANT_SCOPED"})),
        "tok-p1": SupportPrincipal(actor_id="p1-user", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-1"})),
        "tok-p2": SupportPrincipal(actor_id="p2-user", actor_type=PrincipalType.PARTNER, role=SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-2"})),
    }

    async def resolve(authorization: str = Header(default="")) -> SupportPrincipal:
        p = tokens.get(authorization)
        if p is None:
            raise HTTPException(status_code=401, detail="Authentication required")
        return p

    app = FastAPI()
    app.include_router(
        create_support_router(
            t_svc,
            resolve,
            category_service=cat_svc,
            queue_service=q_svc,
            routing_engine=r_eng,
            assignment_service=asg_svc,
            partner_service=p_svc,
            relationship_service=rel_svc,
            participant_service=part_svc,
        )
    )
    return app, actor_prov, pol


def test_phase1b_api_end_to_end_flows_and_rbac():
    app, actor_prov, pol = _build_phase1b_app()
    client = TestClient(app)

    # Unauthenticated fails closed (401)
    assert client.get("/api/v1/support/customer/categories").status_code == 401
    assert client.get("/api/v1/support/admin/queues").status_code == 401

    # Ops creates customer-visible & internal-only categories
    r_cat = client.post(
        "/api/v1/support/admin/categories",
        headers={"authorization": "tok-ops"},
        json={
            "code": "API_ORDER_DMG",
            "name": "API Damaged Order",
            "domain_category": "COMMERCE",
            "default_priority": "P1",
            "default_severity": "HIGH",
        },
    )
    assert r_cat.status_code == 201
    assert r_cat.headers.get("cache-control") == "no-store"
    cat_id = r_cat.json()["id"]

    r_int = client.post(
        "/api/v1/support/admin/categories",
        headers={"authorization": "tok-ops"},
        json={
            "code": "API_INT_ONLY",
            "name": "Internal Only",
            "domain_category": "TECHNICAL",
            "is_customer_visible": False,
            "is_internal_only": True,
        },
    )
    assert r_int.status_code == 201

    # Customer sees only customer-visible active category
    r_cust_cats = client.get("/api/v1/support/customer/categories", headers={"authorization": "tok-cust1"})
    assert r_cust_cats.status_code == 200
    assert [c["code"] for c in r_cust_cats.json()] == ["API_ORDER_DMG"]

    # Ops creates queues & registers agent-1 member + availability
    q1 = client.post(
        "/api/v1/support/admin/queues",
        headers={"authorization": "tok-ops"},
        json={"code": "Q_API_OPS", "name": "Ops Queue", "scope": "OPS", "assignment_strategy": "LEAST_LOADED"},
    ).json()
    q_fb = client.post(
        "/api/v1/support/admin/queues",
        headers={"authorization": "tok-ops"},
        json={"code": "Q_API_FB", "name": "Fallback Queue", "scope": "PLATFORM"},
    ).json()

    actor_prov.register_assignee("agent-1", q1["id"])
    r_mem = client.post(
        f"/api/v1/support/admin/queues/{q1['id']}/members",
        headers={"authorization": "tok-ops"},
        json={"agent_id": "agent-1", "max_concurrent": 5},
    )
    assert r_mem.status_code == 201

    r_avail = client.put(
        "/api/v1/support/admin/agents/me/availability",
        headers={"authorization": "tok-agent1"},
        json={"state": "AVAILABLE", "capacity": 5},
    )
    assert r_avail.status_code == 200

    # Routing rule create + publish + side-effect-free simulation
    rr = client.post(
        "/api/v1/support/admin/routing-rules",
        headers={"authorization": "tok-ops"},
        json={
            "code": "RR_API_COMM",
            "version": 1,
            "name": "Route Commerce",
            "priority": 10,
            "conditions": {"field": "domain_category", "op": "EQ", "value": "COMMERCE"},
            "target_queue_id": q1["id"],
            "publish": False,
        },
    ).json()
    assert client.post(f"/api/v1/support/admin/routing-rules/{rr['id']}/publish", headers={"authorization": "tok-ops"}).status_code == 200
    sim = client.post(
        f"/api/v1/support/admin/routing-rules/{rr['id']}/simulate",
        headers={"authorization": "tok-ops"},
        json={"context": {"domain_category": "COMMERCE"}, "fallback_queue_id": q_fb["id"]},
    )
    assert sim.status_code == 200
    assert sim.json()["matched"] is True
    assert sim.json()["target_queue_id"] == q1["id"]

    # Customer creates ticket & ops auto-routes + claims/assigns
    # Note policy was registered on category_id='cat_order'; register ticket using that or update category
    # Wait: let's test ticket creation against created cat_id via admin category + dynamic policy?
    # Let's check: create a category with custom code failed policy? No, let's test via admin/tickets route
    # Actually let's register category_id='cat_order' OR test 503 fail-closed when policy unregistered, then seed cat_order!
    r_no_pol = client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust1"},
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "No policy yet",
            "description": "Expect 503 fail closed",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-api-1", "partner_id": "partner-1"}],
            "idempotency_key": "ik-api-nopol",
        },
    )
    assert r_no_pol.status_code == 503

    # Register policy for cat_id and execute complete Phase 1B HTTP lifecycle
    pol.register_policy(policy_id="pol-dmg", policy_version_id="pv-dmg-1", version=1, rules={}, category_id=cat_id)

    t_resp = client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust1"},
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "Broken parcel",
            "description": "Damaged in transit",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-api-1", "partner_id": "partner-1"}],
            "idempotency_key": "ik-api-ok-1",
        },
    )
    assert t_resp.status_code == 201
    t_id = t_resp.json()["id"]

    t2_resp = client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust1"},
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "Second ticket",
            "description": "Related ticket",
            "idempotency_key": "ik-api-ok-2",
        },
    )
    assert t2_resp.status_code == 201
    t2_id = t2_resp.json()["id"]

    # Route ticket via API -> auto assigns q1 + agent-1
    r_route = client.post(
        f"/api/v1/support/admin/tickets/{t_id}/route",
        headers={"authorization": "tok-ops"},
        json={"fallback_queue_id": q_fb["id"]},
    )
    assert r_route.status_code == 200
    assert r_route.json()["decision"]["target_queue_id"] == q1["id"]
    assert r_route.json()["assignment"]["agent_id"] == "agent-1"
    ver = r_route.json()["assignment"]["row_version"]

    # Stale row_version claim returns 409
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/claim",
        headers={"authorization": "tok-agent1"},
        json={"expected_row_version": 1, "queue_id": q1["id"]},
    ).status_code == 409

    # Valid supervisor assign + history read
    r_asg = client.post(
        f"/api/v1/support/admin/tickets/{t_id}/assign",
        headers={"authorization": "tok-ops"},
        json={"expected_row_version": ver, "queue_id": q1["id"], "agent_id": "agent-1", "reason": "Confirmed"},
    )
    assert r_asg.status_code == 200
    r_hist = client.get(f"/api/v1/support/admin/tickets/{t_id}/assignments", headers={"authorization": "tok-ops"})
    assert r_hist.status_code == 200
    assert len(r_hist.json()) == 2

    # Partner profile PUT (ops) & GET (partner-1 ok, partner-2 403)
    r_prof = client.put(
        "/api/v1/support/partners/partner-1/profile",
        headers={"authorization": "tok-ops"},
        json={"partner_name": "Partner One", "portal_mode": "PORTAL"},
    )
    assert r_prof.status_code == 200
    assert client.get("/api/v1/support/partners/partner-1/profile", headers={"authorization": "tok-p1"}).status_code == 200
    assert client.get("/api/v1/support/partners/partner-1/profile", headers={"authorization": "tok-p2"}).status_code == 403

    # Partner subcase dispatch + acknowledge + propose-resolution + messages + history + cross-partner 403
    r_pc = client.post(
        "/api/v1/support/partners/partner-1/cases",
        headers={"authorization": "tok-ops"},
        json={
            "ticket_id": t_id,
            "scope_key": "line_1",
            "issue_category_id": cat_id,
            "summary": "Damaged item dispatch",
            "order_id": "ord-api-1",
        },
    )
    assert r_pc.status_code == 201
    pc_id = r_pc.json()["id"]
    assert client.get(f"/api/v1/support/partners/partner-1/cases/{pc_id}", headers={"authorization": "tok-p2"}).status_code == 403

    r_ack = client.post(
        f"/api/v1/support/partners/partner-1/cases/{pc_id}/acknowledge",
        headers={"authorization": "tok-p1"},
        json={"expected_row_version": 1, "note": "Investigating"},
    )
    assert r_ack.status_code == 200
    r_prop = client.post(
        f"/api/v1/support/partners/partner-1/cases/{pc_id}/propose-resolution",
        headers={"authorization": "tok-p1"},
        json={
            "expected_row_version": 2,
            "proposed_action": "REPLACEMENT",
            "reason": "Stock available for reshipment",
        },
    )
    assert r_prop.status_code == 200
    assert r_prop.json()["proposed_resolution"]["advisory_only"] is True

    r_pmsg = client.post(
        f"/api/v1/support/partners/partner-1/cases/{pc_id}/messages",
        headers={"authorization": "tok-p1"},
        json={"body": "Courier photo reviewed", "client_message_id": "pm-1"},
    )
    assert r_pmsg.status_code == 201
    assert r_pmsg.json()["visibility"] == "PARTNER_SHARED"
    assert len(client.get(f"/api/v1/support/partners/partner-1/cases/{pc_id}/history", headers={"authorization": "tok-p1"}).json()) == 3

    # Relationships & participants via API (and customer relationship access rejected 403)
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}/relationships", headers={"authorization": "tok-cust1"}).status_code == 403
    r_rel = client.post(
        f"/api/v1/support/admin/tickets/{t_id}/relationships",
        headers={"authorization": "tok-ops"},
        json={"related_ticket_id": t2_id, "relation_type": "RELATED"},
    )
    assert r_rel.status_code == 201
    rel_id = r_rel.json()["id"]
    assert client.delete(f"/api/v1/support/admin/tickets/{t_id}/relationships/{rel_id}", headers={"authorization": "tok-ops"}).status_code == 200

    r_part = client.post(
        f"/api/v1/support/admin/tickets/{t_id}/participants",
        headers={"authorization": "tok-ops"},
        json={"actor_id": "p1-user", "participant_role": "PARTNER_REPRESENTATIVE", "partner_id": "partner-1"},
    )
    assert r_part.status_code == 201
    part_id = r_part.json()["id"]
    assert client.delete(f"/api/v1/support/admin/tickets/{t_id}/participants/{part_id}", headers={"authorization": "tok-ops"}).status_code == 200

    # Category hard-delete protection (409)
    assert client.delete(f"/api/v1/support/admin/categories/{cat_id}", headers={"authorization": "tok-ops"}).status_code == 409

    # HTTP-level message, relationship, partner, and scoped internal agent isolation
    assert client.get("/api/v1/support/admin/categories", headers={"authorization": "tok-p1"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-cust2"}).status_code == 404
    assert client.post(
        f"/api/v1/support/tickets/{t_id}/messages",
        headers={"authorization": "tok-cust1"},
        json={"body": "Attempt internal", "visibility": "INTERNAL_ONLY"},
    ).status_code == 403
    assert client.post(
        f"/api/v1/support/tickets/{t_id}/messages",
        headers={"authorization": "tok-ops"},
        json={"body": "Ops internal secret note", "visibility": "INTERNAL_ONLY"},
    ).status_code == 201
    cust_msgs = client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-cust1"}).json()
    assert all(m["visibility"] == "CUSTOMER_PUBLIC" for m in cust_msgs)
    # Partner sees partner-shared but NEVER internal notes, and cannot access /admin/tickets/*
    p1_ticket_msgs = client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-p1"}).json()
    assert all(m["visibility"] != "INTERNAL_ONLY" for m in p1_ticket_msgs)
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}/relationships", headers={"authorization": "tok-p1"}).status_code == 403

    # Scoped internal agent (partner-2) denied across partner-1 & platform queues/rules/tickets/participants/relationships
    assert client.get(f"/api/v1/support/admin/queues/{q1['id']}/members", headers={"authorization": "tok-scoped-p2"}).status_code == 403
    assert client.get("/api/v1/support/admin/routing-rules", headers={"authorization": "tok-scoped-p2"}).json() == []
    assert client.post(
        "/api/v1/support/admin/routing-rules/simulate",
        headers={"authorization": "tok-scoped-p2"},
        json={"context": {"domain_category": "COMMERCE", "partner_id": "partner-1"}, "fallback_queue_id": q_fb["id"]},
    ).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}/assignments", headers={"authorization": "tok-scoped-p2"}).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}/relationships", headers={"authorization": "tok-scoped-p2"}).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}/participants", headers={"authorization": "tok-scoped-p2"}).status_code == 403
    assert client.put(
        "/api/v1/support/partners/partner-1/profile",
        headers={"authorization": "tok-scoped-p2"},
        json={"partner_name": "P1 Hijack", "portal_mode": "PORTAL"},
    ).status_code == 403
    # Same scoped supervisor CAN manage partner-2's own profile and PARTNER queue
    assert client.put(
        "/api/v1/support/partners/partner-2/profile",
        headers={"authorization": "tok-scoped-p2"},
        json={"partner_name": "Partner Two", "portal_mode": "PORTAL"},
    ).status_code == 200
    # Cross-partner participant conflict REJECTED (403); partner-other/partner-2 specialist cannot join partner-1 ticket!
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/participants",
        headers={"authorization": "tok-ops"},
        json={"actor_id": "spec-p2", "participant_role": "INTERNAL_SPECIALIST", "can_view_internal_notes": False},
    ).status_code == 403
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}", headers={"authorization": "tok-scoped-p2"}).status_code == 403

    # Genuinely platform-wide ticket-scoped specialist (spec-global): blocked -> granted -> narrowed -> immediately revoked (403)
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}", headers={"authorization": "tok-spec-global"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-spec-global"}).status_code == 403
    r_spec = client.post(
        f"/api/v1/support/admin/tickets/{t_id}/participants",
        headers={"authorization": "tok-ops"},
        json={"actor_id": "spec-global", "participant_role": "INTERNAL_SPECIALIST", "can_view_internal_notes": False, "can_reply": True},
    )
    assert r_spec.status_code == 201
    spec_pid = r_spec.json()["id"]
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}", headers={"authorization": "tok-spec-global"}).status_code == 200
    spec_msgs = client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-spec-global"}).json()
    assert all(m["visibility"] != "INTERNAL_ONLY" for m in spec_msgs)
    assert client.post(
        f"/api/v1/support/tickets/{t_id}/messages",
        headers={"authorization": "tok-spec-global"},
        json={"body": "Blocked internal post", "visibility": "INTERNAL_ONLY"},
    ).status_code == 403
    assert client.post(
        f"/api/v1/support/tickets/{t_id}/messages",
        headers={"authorization": "tok-spec-global"},
        json={"body": "Global specialist public note", "visibility": "CUSTOMER_PUBLIC"},
    ).status_code == 201
    assert client.delete(f"/api/v1/support/admin/tickets/{t_id}/participants/{spec_pid}", headers={"authorization": "tok-ops"}).status_code == 200
    assert client.get(f"/api/v1/support/admin/tickets/{t_id}", headers={"authorization": "tok-spec-global"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_id}/messages", headers={"authorization": "tok-spec-global"}).status_code == 403

    # HTTP cross-customer relationship & canonical incident verification
    t_c2 = client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust2"},
        json={"category_id": cat_id, "domain_category": "COMMERCE", "subject": "C2", "description": "Other customer", "idempotency_key": "ik-api-c2"},
    )
    assert t_c2.status_code == 201
    t_c2_id = t_c2.json()["id"]
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/relationships",
        headers={"authorization": "tok-ops"},
        json={"related_ticket_id": t_c2_id, "relation_type": "PARENT"},
    ).status_code == 403
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/relationships",
        headers={"authorization": "tok-ops"},
        json={"related_ticket_id": t_c2_id, "relation_type": "MASS_INCIDENT_ROOT", "incident_ref": "inc-missing"},
    ).status_code == 404
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/relationships",
        headers={"authorization": "tok-ops"},
        json={"related_ticket_id": t_c2_id, "relation_type": "MASS_INCIDENT_ROOT", "incident_ref": "inc-api-1"},
    ).status_code == 201
    # Attachment endpoints now implemented in Phase 3B; fail closed (503) when EvidenceService is unconfigured
    assert client.get(f"/api/v1/support/tickets/{t_id}/attachments/att-1/download-url", headers={"authorization": "tok-cust1"}).status_code == 503

    # Extra fields rejected (privilege escalation / mass assignment guard & trusted claims only)
    r_extra = client.post(
        "/api/v1/support/admin/queues",
        headers={"authorization": "tok-ops"},
        json={"code": "Q_X", "name": "X", "scope": "OPS", "unexpected_role": "SUPER_ADMIN"},
    )
    assert r_extra.status_code == 422

    # Client cannot inject or strip PARTICIPANT_SCOPED / team_scopes / partner_ids via HTTP body or headers
    assert client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust1", "x-team-scopes": "PARTICIPANT_SCOPED"},
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "Injected claim",
            "description": "Must be rejected",
            "idempotency_key": "ik-inject-1",
            "team_scopes": ["ADMIN"],
        },
    ).status_code == 422
    assert client.post(
        f"/api/v1/support/admin/tickets/{t_id}/participants",
        headers={"authorization": "tok-ops"},
        json={
            "actor_id": "spec-global",
            "participant_role": "INTERNAL_SPECIALIST",
            "team_scopes": [],
        },
    ).status_code == 422
    # Sending fake bypass header on PARTICIPANT_SCOPED specialist still fails closed (403)
    assert client.get(
        f"/api/v1/support/admin/tickets/{t_id}",
        headers={"authorization": "tok-spec-global", "x-team-scopes": ""},
    ).status_code == 403
    assert client.get(
        f"/api/v1/support/admin/tickets/{t_id}/partner-cases",
        headers={"authorization": "tok-spec-global"},
    ).status_code == 403

    # Multi-partner master ticket: partner-1 & partner-1-scoped admin must NEVER receive partner-2 info!
    t_mp_resp = client.post(
        "/api/v1/support/customer/tickets",
        headers={"authorization": "tok-cust1"},
        json={
            "category_id": cat_id,
            "domain_category": "COMMERCE",
            "subject": "Multi-partner API ticket",
            "description": "Two partner items",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-api-1", "partner_id": "partner-1", "line_id": "line-1"},
                {"entity_type": "ORDER", "entity_id": "ord-api-2", "partner_id": "partner-2", "line_id": "line-2"},
            ],
            "idempotency_key": "ik-mp-api-1",
        },
    )
    assert t_mp_resp.status_code == 201
    t_mp_id = t_mp_resp.json()["id"]
    pc_mp_1 = client.post(
        "/api/v1/support/partners/partner-1/cases",
        headers={"authorization": "tok-ops"},
        json={"ticket_id": t_mp_id, "scope_key": "mp_s1", "issue_category_id": cat_id, "order_id": "ord-api-1"},
    ).json()["id"]
    pc_mp_2 = client.post(
        "/api/v1/support/partners/partner-2/cases",
        headers={"authorization": "tok-ops"},
        json={"ticket_id": t_mp_id, "scope_key": "mp_s2", "issue_category_id": cat_id, "order_id": "ord-api-2"},
    ).json()["id"]
    assert client.post(
        f"/api/v1/support/partners/partner-2/cases/{pc_mp_2}/messages",
        headers={"authorization": "tok-p2"},
        json={"body": "Secret Partner 2 subcase msg", "client_message_id": "mp-p2-1"},
    ).status_code == 201
    assert client.post(
        f"/api/v1/support/partners/partner-1/cases/{pc_mp_1}/messages",
        headers={"authorization": "tok-p1"},
        json={"body": "Partner 1 subcase msg", "client_message_id": "mp-p1-1"},
    ).status_code == 201

    p1_ticket_view = client.get(f"/api/v1/support/admin/tickets/{t_mp_id}", headers={"authorization": "tok-scoped-p1"})
    assert p1_ticket_view.status_code == 200
    assert [l["partner_id"] for l in p1_ticket_view.json()["entity_links"]] == ["partner-1"]
    p1_cases = client.get(f"/api/v1/support/admin/tickets/{t_mp_id}/partner-cases", headers={"authorization": "tok-scoped-p1"}).json()
    assert [c["id"] for c in p1_cases] == [pc_mp_1]
    p1_msgs = client.get(f"/api/v1/support/tickets/{t_mp_id}/messages", headers={"authorization": "tok-scoped-p1"}).json()
    assert [m["body"] for m in p1_msgs] == ["Partner 1 subcase msg"]
    assert client.get(f"/api/v1/support/partners/partner-1/cases/{pc_mp_1}", headers={"authorization": "tok-p1"}).json()["order_id"] == "ord-api-1"
    assert client.get(f"/api/v1/support/partners/partner-1/cases/{pc_mp_2}", headers={"authorization": "tok-p1"}).status_code == 404
    assert client.get(f"/api/v1/support/partners/partner-2/cases/{pc_mp_2}", headers={"authorization": "tok-p1"}).status_code == 403
