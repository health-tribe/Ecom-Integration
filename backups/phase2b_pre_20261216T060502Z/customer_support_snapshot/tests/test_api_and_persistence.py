"""Phase 1A FastAPI router, payload privilege escalation prevention, and SQLite audit tests."""
import sqlite3
import pytest
from fastapi import FastAPI, Header
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    PrincipalType,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _build_test_app(tmp_path):
    db_file = tmp_path / "support_test.sqlite3"
    repo = SQLiteReferenceTicketRepository(str(db_file), allow_test_reference=True)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    actors = InMemoryReferenceActorProvider(allow_test_reference=True)
    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-1",
        policy_version_id="pv-1",
        version=1,
        rules={"requires_approval": True, "reopen_allowed": True},
        category_id="cat-gen",
    )

    c1 = SupportPrincipal(
        actor_id="cust-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )
    c2 = SupportPrincipal(
        actor_id="cust-2",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-2",
    )
    agent = SupportPrincipal(
        actor_id="agent-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.CUSTOMER_CARE,
    )
    sup = SupportPrincipal(
        actor_id="sup-1",
        actor_type=PrincipalType.ADMIN,
        role=SupportRole.SUPPORT_SUPERVISOR,
    )
    actors.register_principal("tok-c1", c1)
    actors.register_principal("tok-c2", c2)
    actors.register_principal("tok-agent", agent)
    actors.register_principal("tok-sup", sup)
    ident.register_entity("cust-1", EntityType.REWARD_TX, "rew-1")

    async def auth_dep(x_test_token: str = Header(default="")):
        return await actors.resolve_principal(x_test_token)

    svc = TicketService(repo, identity_provider=ident, policy_provider=policies)
    app = FastAPI()
    app.include_router(create_support_router(svc, principal_dependency=auth_dep))
    return TestClient(app), db_file


def test_default_router_denies_unauthenticated(tmp_path):
    repo = SQLiteReferenceTicketRepository(str(tmp_path / "default.sqlite3"), allow_test_reference=True)
    svc = TicketService(repo)
    app = FastAPI()
    app.include_router(create_support_router(svc))
    client = TestClient(app)
    resp = client.get("/api/v1/support/customer/tickets")
    assert resp.status_code == 401


def test_api_flow_isolation_and_privilege_escalation_blocked(tmp_path):
    client, db_file = _build_test_app(tmp_path)

    # Attempt privilege escalation / customer_id spoofing in request payload
    spoof = client.post(
        "/api/v1/support/customer/tickets",
        headers={"x-test-token": "tok-c1"},
        json={
            "customer_id": "cust-2",
            "role": "SUPER_ADMIN",
            "category_id": "cat-gen",
            "domain_category": DomainCategory.GENERAL.value,
            "subject": "Spoof attempt",
            "description": "Should fail",
            "idempotency_key": "idem-spoof",
        },
    )
    assert spoof.status_code == 422

    # Valid customer orderless/reward ticket
    create = client.post(
        "/api/v1/support/customer/tickets",
        headers={"x-test-token": "tok-c1"},
        json={
            "category_id": "cat-gen",
            "domain_category": DomainCategory.REWARDS.value,
            "subject": "Coins missing",
            "description": "Completed challenge but coins missing",
            "idempotency_key": "idem-api-1",
            "entity_links": [{"entity_type": "REWARD_TX", "entity_id": "rew-1"}],
        },
    )
    assert create.status_code == 201
    assert create.headers.get("cache-control") == "no-store"
    tid = create.json()["id"]

    # Foreign customer gets 404
    assert (
        client.get(
            f"/api/v1/support/customer/tickets/{tid}",
            headers={"x-test-token": "tok-c2"},
        ).status_code
        == 404
    )

    # Customer cannot transition via admin route or access audit
    assert (
        client.post(
            f"/api/v1/support/admin/tickets/{tid}/transition",
            headers={"x-test-token": "tok-c1"},
            json={"to_status": TicketStatus.TRIAGED.value, "expected_row_version": 1},
        ).status_code
        == 403
    )
    assert (
        client.get(
            "/api/v1/support/admin/audit",
            headers={"x-test-token": "tok-agent"},
        ).status_code
        == 403
    )

    # Agent transitions NEW -> TRIAGED; stale row_version rejected with 409
    tr = client.post(
        f"/api/v1/support/admin/tickets/{tid}/transition",
        headers={"x-test-token": "tok-agent"},
        json={"to_status": TicketStatus.TRIAGED.value, "expected_row_version": 1},
    )
    assert tr.status_code == 200
    assert tr.json()["row_version"] == 2

    stale = client.post(
        f"/api/v1/support/admin/tickets/{tid}/transition",
        headers={"x-test-token": "tok-agent"},
        json={"to_status": TicketStatus.ASSIGNED.value, "expected_row_version": 1},
    )
    assert stale.status_code == 409

    # Supervisor can read audit log
    audit = client.get(
        f"/api/v1/support/admin/audit?ticket_id={tid}",
        headers={"x-test-token": "tok-sup"},
    )
    assert audit.status_code == 200
    assert len(audit.json()) == 2

    # Append-only SQLite trigger prevents tampering with audit_log
    conn = sqlite3.connect(str(db_file))
    with pytest.raises(sqlite3.DatabaseError):
        conn.execute("UPDATE audit_log SET action = 'TAMPERED'")
    with pytest.raises(sqlite3.DatabaseError):
        conn.execute("DELETE FROM ticket_status_history")
    conn.close()

    # Customer list and status history routes
    clist = client.get("/api/v1/support/customer/tickets", headers={"x-test-token": "tok-c1"})
    assert clist.status_code == 200
    assert len(clist.json()) == 1

    # Admin list and audit PII redaction check
    alist = client.get("/api/v1/support/admin/tickets", headers={"x-test-token": "tok-agent"})
    assert alist.status_code == 200
    assert len(alist.json()) == 1


def test_audit_pii_redaction():
    from customer_support.middleware.audit import redact_diff

    cleaned = redact_diff({
        "email": "user@example.com",
        "phone": "9999999999",
        "nested": {"otp": "1234", "access_token": "shpat_secret"},
        "safe_field": "P2",
    })
    assert cleaned["email"] == "[REDACTED]"
    assert cleaned["phone"] == "[REDACTED]"
    assert cleaned["nested"]["otp"] == "[REDACTED]"
    assert cleaned["nested"]["access_token"] == "[REDACTED]"
    assert cleaned["safe_field"] == "P2"
