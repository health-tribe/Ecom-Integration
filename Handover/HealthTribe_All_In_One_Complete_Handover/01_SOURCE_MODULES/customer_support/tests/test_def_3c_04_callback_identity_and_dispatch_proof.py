"""Stage 2 DEF-3C-04 Regression Tests: Callback Identity, Dispatch Proof & Attempt Binding (Python 3.9)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.phase3c_router import register_phase3c_routes
from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    DomainCategory,
    NotificationChannel,
    NotificationDeliveryState,
    PrincipalType,
    Priority,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal, TicketCreateRequest
from customer_support.domain.notifications.service import NotificationDispatcher, NotificationTemplateService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.notification_adapters import InMemoryNotificationDeliveryProvider
from customer_support.integrations.reference_adapters import InMemoryReferenceIdentityProvider, InMemoryReferencePolicyProvider
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _Clock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 14, 0, 0, tzinfo=timezone.utc)

    def __call__(self) -> datetime:
        return self.now


def _setup(tmp_path: Path):
    db_path = str(tmp_path / "def3c04.db")
    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    SQLitePhase1BRepository(core)
    p3c = SQLitePhase3CRepository(core)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol.register_policy(
        policy_id="pol1", policy_version_id="pol1-v1", version=1, rules={"auto": True}, category_id="cat1"
    )
    t_svc = TicketService(core, identity_provider=ident, policy_provider=pol, require_sla=False)
    prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)
    clock = _Clock()
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    disp = NotificationDispatcher(p3c, core, prov, base_backoff_seconds=5, max_attempts=3, clock=clock)

    cust = SupportPrincipal(
        actor_id="cust-1", actor_type=PrincipalType.CUSTOMER, role=SupportRole.CUSTOMER, session_epoch="ep-1"
    )
    tech = SupportPrincipal(actor_id="tech-1", actor_type=PrincipalType.ADMIN, role=SupportRole.TECHNICAL_ADMIN)
    svc_p = SupportPrincipal(actor_id="svc-ntf", actor_type=PrincipalType.INTERNAL_SERVICE, role=SupportRole.INTERNAL_SERVICE)
    ag = SupportPrincipal(actor_id="ag-1", actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE)

    t1, _ = asyncio.run(
        t_svc.create_ticket(
            cust,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat1",
                domain_category=DomainCategory.COMMERCE,
                subject="Notification callback check",
                description="Callback security",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="def3c04-t1",
            ),
        )
    )
    asyncio.run(
        tpl_svc.upsert_template(
            tech,
            code="TKT_CREATED",
            channel=NotificationChannel.IN_APP_PUSH,
            subject_template="Ticket {ticket_number}",
            body_template="Created",
        )
    )

    tokens = {"cust": cust, "tech": tech, "svc": svc_p, "ag": ag}

    async def _dep(authorization: str = Header(default="")) -> SupportPrincipal:
        p = tokens.get(authorization)
        if p is None:
            raise HTTPException(status_code=401, detail="Authentication required")
        return p

    app = FastAPI()
    router = create_support_router(t_svc, principal_dependency=_dep, notification_template_service=tpl_svc, notification_dispatcher=disp)
    app.include_router(router)
    return {"db_path": db_path, "p3c": p3c, "prov": prov, "disp": disp, "ticket": t1, "svc": svc_p, "client": TestClient(app)}


def test_def_3c_04_rejects_unverified_future_stale_wrong_provider_and_undispatched_callbacks(
    tmp_path: Path,
) -> None:
    s = _setup(tmp_path)
    c = s["client"]

    # 1. Enqueue never-dispatched notification (PENDING, attempts=0, operation_id=None)
    d_pending = asyncio.run(
        s["disp"].enqueue_for_ticket(
            s["svc"], ticket_id=s["ticket"].id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="pending-only"
        )
    )
    # Callback for NEVER-DISPATCHED notification rejected (409)
    assert (
        c.post(
            "/api/v1/support/internal/notifications/callbacks",
            headers={"Authorization": "svc"},
            json={
                "delivery_id": d_pending.id,
                "provider_name": "IN_MEMORY_NOTIFICATION",
                "operation_id": "op-fake",
                "attempt_number": 1,
                "status": "DELIVERED",
            },
        ).status_code
        == 409
    )

    # 2. Dispatch d_sent normally (attempts=1, operation_id set, provider_message_id set)
    d_sent = asyncio.run(
        s["disp"].enqueue_for_ticket(
            s["svc"], ticket_id=s["ticket"].id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="dispatched-ok"
        )
    )
    # Fail transiently once then succeed -> cur.attempts == 2!
    s["prov"].fail_transient_count["dispatched-ok"] = 1
    asyncio.run(s["disp"].dispatch_pending_deliveries(worker_id="w1"))
    d_retry = asyncio.run(s["p3c"].get_delivery(d_sent.id))
    assert d_retry is not None and d_retry.attempts == 1 and d_retry.state == NotificationDeliveryState.RETRY_PENDING

    # Advance past backoff so attempt 2 succeeds cleanly
    s["disp"].clock = lambda: datetime(2026, 12, 16, 14, 5, 0, tzinfo=timezone.utc)
    asyncio.run(s["disp"].dispatch_pending_deliveries(worker_id="w1"))
    cur = asyncio.run(s["p3c"].get_delivery(d_sent.id))
    assert cur is not None and cur.attempts == 2 and cur.state == NotificationDeliveryState.SENT
    assert cur.provider_message_id and cur.operation_id

    valid_body = {
        "delivery_id": cur.id,
        "provider_name": "IN_MEMORY_NOTIFICATION",
        "provider_message_id": cur.provider_message_id,
        "operation_id": cur.operation_id,
        "attempt_number": 2,
        "status": "DELIVERED",
        "callback_event_id": "cb-ok-1",
    }

    # Negative security/validation/dispatch proof rejections:
    assert c.post("/api/v1/support/internal/notifications/callbacks", json=valid_body).status_code == 401  # Unauthenticated
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "cust"}, json=valid_body).status_code == 403
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "ag"}, json=valid_body).status_code == 403
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "delivery_id": "missing-deliv"}).status_code == 404
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "provider_name": "WRONG_PROVIDER"}).status_code == 409
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "provider_message_id": "msg-forged"}).status_code == 409
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={k: v for k, v in valid_body.items() if k != "provider_message_id"}).status_code == 409
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "operation_id": "ntfop_forged"}).status_code == 409
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "attempt_number": 1}).status_code == 409  # Stale attempt
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "attempt_number": 3}).status_code == 409  # Future attempt!
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={k: v for k, v in valid_body.items() if k != "attempt_number"}).status_code == 422

    # Valid callback succeeds
    ok = c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json=valid_body)
    assert ok.status_code == 200 and ok.json()["state"] == "DELIVERED"

    # Conflicting replay on same callback_event_id rejected (409), identical replay idempotent (200)
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json={**valid_body, "status": "FAILED"}).status_code == 409
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json=valid_body).status_code == 200


def test_def_3c_04_missing_provider_message_id_uses_operation_id_proof_and_concurrent_callbacks(
    tmp_path: Path,
) -> None:
    s = _setup(tmp_path)
    c = s["client"]
    s["prov"].accept_without_id_keys.add("no-msg-id-k")
    d_acc = asyncio.run(
        s["disp"].enqueue_for_ticket(
            s["svc"], ticket_id=s["ticket"].id, template_code="TKT_CREATED", channel="IN_APP_PUSH", dedupe_key="no-msg-id-k"
        )
    )
    asyncio.run(s["disp"].dispatch_pending_deliveries(worker_id="w1"))
    cur = asyncio.run(s["p3c"].get_delivery(d_acc.id))
    assert cur is not None and cur.state == NotificationDeliveryState.ACCEPTED
    assert cur.provider_message_id is None  # Never fabricated!
    assert cur.operation_id is not None

    # When provider_message_id is absent, omitting operation_id fails (409)
    assert (
        c.post(
            "/api/v1/support/internal/notifications/callbacks",
            headers={"Authorization": "svc"},
            json={
                "delivery_id": cur.id,
                "provider_name": "IN_MEMORY_NOTIFICATION",
                "attempt_number": 1,
                "status": "DELIVERED",
                "callback_event_id": "cb-op-missing",
            },
        ).status_code
        == 409
    )

    # Concurrent valid callbacks supplying verified operation_id converge cleanly (both 200)
    body = {
        "delivery_id": cur.id,
        "provider_name": "IN_MEMORY_NOTIFICATION",
        "operation_id": cur.operation_id,
        "attempt_number": 1,
        "status": "DELIVERED",
        "callback_event_id": "cb-conc-1",
    }

    def _hit() -> int:
        return c.post("/api/v1/support/internal/notifications/callbacks", headers={"Authorization": "svc"}, json=body).status_code

    with ThreadPoolExecutor(max_workers=2) as pool:
        codes = [pool.submit(_hit).result(), pool.submit(_hit).result()]
    assert codes == [200, 200]
    done = asyncio.run(s["p3c"].get_delivery(cur.id))
    assert done is not None and done.state == NotificationDeliveryState.DELIVERED
    assert done.provider_message_id is None  # Still preserves None rather than synthesizing an ID!
