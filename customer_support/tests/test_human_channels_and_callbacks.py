"""Tests for Human Support Channels (CALLBACK_REQUEST / LIVE_AGENT_CHAT) and Callback Requests (Python 3.9)."""
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    CallbackAttemptOutcome,
    CallbackStatus,
    EntityType,
    HumanChannelType,
    PrincipalType,
    Priority,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.notifications.service import NotificationDispatcher, NotificationTemplateService
from customer_support.domain.phase4a.service import KnowledgeBaseService
from customer_support.domain.phase4c.callback_service import HumanSupportService
from customer_support.domain.phase4c.service import ChatService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.notification_adapters import InMemoryNotificationDeliveryProvider
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.persistence.sqlite_callbacks import SQLiteCallbackRepository
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _CallbackClock:
    def __init__(self) -> None:
        # Wednesday 14:30 IST (09:00 UTC) inside default Mon-Sat 09:00-20:00 IST hours
        self.now = datetime(2026, 12, 16, 9, 0, 0, tzinfo=timezone.utc)

    def __call__(self) -> datetime:
        return self.now

    def iso(self) -> str:
        return self.now.isoformat()


def _actor(role: SupportRole, aid: str, *pids: str, epoch: str = "ep-1") -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype, ep = PrincipalType.CUSTOMER, epoch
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
        verified_channels=frozenset({"APP", "PHONE"}),
    )


def _setup_callback_app(tmp_path: Path) -> Dict[str, Any]:
    db_file = str(tmp_path / "callbacks.db")
    clock = _CallbackClock()

    core = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p3c = SQLitePhase3CRepository(core)
    p4a = SQLitePhase4ARepository(core)
    p4c = SQLitePhase4CRepository(core)
    cb_repo = SQLiteCallbackRepository(core)

    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    ident.register_entity("cust-1", EntityType.ORDER, "ord-1")
    ident.register_contact("cust-1", "cref_cust1_primary", "+919876543210")
    ident.register_contact("cust-2", "cref_cust2_primary", "+919111122223")

    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    orders.register_order("cust-1", "ord-1", order_reference="#HT-CB-1", total_paid="499.00", remaining_refundable="499.00")
    orders._orders[("cust-1", "ord-1")]["status"] = "PAID"

    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(policy_id="pol-cb", policy_version_id="pol-cb-v1", version=1, rules={"auto": True}, category_id="cat-general")

    actors_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actors_prov.register_actor("ag-1", SupportRole.CUSTOMER_CARE)
    actors_prov.register_assignee("ag-1", "default", None)

    assert p1b is not None
    t_svc = TicketService(
        core,
        identity_provider=ident,
        policy_provider=policies,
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
        identity_provider=ident,
        actor_provider=actors_prov,
        clock=clock,
    )
    tpl_svc = NotificationTemplateService(p3c, clock=clock)
    notif_prov = InMemoryNotificationDeliveryProvider(allow_test_reference=True)
    notif_disp = NotificationDispatcher(p3c, core, notif_prov, clock=clock)

    actors_map: Dict[str, SupportPrincipal] = {
        "cust-1": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-1"),
        "cust-1-switched": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-2"),
        "cust-2": _actor(SupportRole.CUSTOMER, "cust-2", epoch="ep-9"),
        "ag-1": _actor(SupportRole.CUSTOMER_CARE, "ag-1"),
        "sup-1": _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1"),
        "ops-1": _actor(SupportRole.OPERATIONS_ADMIN, "ops-1"),
        "partner-1": _actor(SupportRole.PARTNER_AGENT, "p1-ag", "partner-1"),
        "svc-1": _actor(SupportRole.INTERNAL_SERVICE, "svc-events"),
    }

    async def resolve_principal(x_actor_id: str = Header(default="")) -> SupportPrincipal:
        if x_actor_id not in actors_map:
            raise HTTPException(status_code=401, detail="Authentication required")
        return actors_map[x_actor_id]

    router = create_support_router(
        t_svc,
        principal_dependency=resolve_principal,
        knowledge_service=kb_svc,
        chat_service=chat_svc,
        human_support_service=hs_svc,
        notification_template_service=tpl_svc,
        notification_dispatcher=notif_disp,
    )
    app = FastAPI()
    app.include_router(router)
    assert InMemoryReferencePartnerProvider is not None
    return {
        "client": TestClient(app),
        "clock": clock,
        "core": core,
        "cb_repo": cb_repo,
        "p3c": p3c,
        "t_svc": t_svc,
    }


def test_human_channels_launch_defaults_live_chat_disabled_and_config(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    ops = {"x-actor-id": "ops-1"}
    partner = {"x-actor-id": "partner-1"}

    # Unauthenticated rejected fail-closed
    assert c.get("/api/v1/support/customer/human-channels").status_code == 401

    # Launch config: CALLBACK_REQUEST enabled & within hours, LIVE_AGENT_CHAT disabled (not advertised)
    ch = c.get("/api/v1/support/customer/human-channels", headers=c1)
    assert ch.status_code == 200
    data = ch.json()
    cb_info = data["channels"][HumanChannelType.CALLBACK_REQUEST.value]
    live_info = data["channels"][HumanChannelType.LIVE_AGENT_CHAT.value]
    assert cb_info["enabled"] is True
    assert cb_info["advertised"] is True
    assert cb_info["within_operating_hours"] is True
    assert cb_info["preferred_window_is_advisory"] is True
    assert cb_info["confirmed_appointment_guaranteed"] is False
    assert live_info["enabled"] is False
    assert live_info["advertised"] is False
    assert live_info["immediate_connection_available"] is False

    # Disabled live agent chat request preserves chat context and offers callback fallback
    s_chat = c.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-1", "idempotency_key": "cb-chat-pre"},
    ).json()["session"]
    live_req = c.post(
        "/api/v1/support/customer/live-agent-chat/sessions",
        headers=c1,
        json={"chat_session_id": s_chat["id"], "reason": "Want to speak live", "is_safety_urgent": False},
    )
    assert live_req.status_code == 200
    assert live_req.json()["status"] == "DISABLED"
    assert live_req.json()["context_preserved"] is True
    assert live_req.json()["recommended_channel"] == HumanChannelType.CALLBACK_REQUEST.value

    # Partner cannot view or edit global human channels; Ops Admin updates operating hours & SLA policy
    assert c.get("/api/v1/support/admin/human-channels", headers=partner).status_code == 403
    upd = c.put(
        "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
        headers=ops,
        json={
            "enabled": True,
            "operating_timezone": "Asia/Kolkata",
            "operating_hours": {"mon": [["10:00", "18:00"]], "tue": [["10:00", "18:00"]], "wed": [["10:00", "18:00"]], "thu": [], "fri": [], "sat": [], "sun": []},
            "holidays": ["2026-12-16"],
            "sla_target_seconds": 900,
            "max_attempts": 4,
            "expected_row_version": 1,
        },
    )
    assert upd.status_code == 200
    assert upd.json()["sla_target_seconds"] == 900

    # Today (2026-12-16) is holiday -> within_operating_hours False, yet P0 safety intake still unblocked!
    ch_hol = c.get("/api/v1/support/customer/human-channels?is_safety_urgent=true", headers=c1).json()
    assert ch_hol["channels"]["CALLBACK_REQUEST"]["within_operating_hours"] is False
    assert ch_hol["safety_intake_unblocked"] is True


def test_callback_lifecycle_privacy_idempotency_reschedule_attempts_and_isolation(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    clock = env["clock"]
    c1 = {"x-actor-id": "cust-1"}
    c1_sw = {"x-actor-id": "cust-1-switched"}
    c2 = {"x-actor-id": "cust-2"}
    sup = {"x-actor-id": "sup-1"}
    ag = {"x-actor-id": "ag-1"}
    ops = {"x-actor-id": "ops-1"}
    partner = {"x-actor-id": "partner-1"}

    # Raw phone number rejected cleanly (no raw phone duplication) & missing explicit consent rejected
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={
                "contact_ref": "+919876543210",
                "explicit_consent_confirmed": True,
                "idempotency_key": "raw-bad",
            },
        ).status_code
        == 422
    )
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={
                "contact_ref": "cref_cust1_primary",
                "explicit_consent_confirmed": False,
                "idempotency_key": "no-consent",
            },
        ).status_code
        == 422
    )
    # Foreign verified contact_ref rejected fail-closed (404)
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={
                "contact_ref": "cref_cust2_primary",
                "explicit_consent_confirmed": True,
                "idempotency_key": "foreign-ref",
            },
        ).status_code
        == 404
    )

    # Chat session linked callback submission preserves raw privacy (masked) and links ticket via ChatService
    s_chat = c.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-1", "idempotency_key": "chat-for-cb"},
    ).json()["session"]
    cb_payload = {
        "contact_ref": "cref_cust1_primary",
        "explicit_consent_confirmed": True,
        "chat_session_id": s_chat["id"],
        "preferred_window_start": "2026-12-16T10:00:00Z",
        "preferred_window_end": "2026-12-16T11:00:00Z",
        "customer_timezone": "Asia/Kolkata",
        "issue_summary": "Need call about order delivery",
        "idempotency_key": "cb-create-1",
    }
    cb_resp = c.post("/api/v1/support/customer/callbacks", headers=c1, json=cb_payload)
    assert cb_resp.status_code == 201
    assert cb_resp.json()["created"] is True
    cb = cb_resp.json()["callback"]
    cb_id = cb["id"]
    tid = cb["ticket_id"]
    assert tid is not None
    assert cb["status"] == CallbackStatus.REQUESTED.value
    assert cb["contact_masked"] == "******3210"
    assert "+919876543210" not in cb_resp.text  # Raw phone never leaked!
    assert cb["preferred_window_is_advisory"] is True
    assert cb["assigned_agent_id"] is None  # Never fabricated!

    # Idempotent replay (same key + payload -> created=False), conflict (same key + modified -> 409), & duplicate active per chat blocked (409)
    replay = c.post("/api/v1/support/customer/callbacks", headers=c1, json=cb_payload)
    assert replay.status_code == 201 and replay.json()["created"] is False and replay.json()["callback"]["id"] == cb_id
    assert c.post("/api/v1/support/customer/callbacks", headers=c1, json={**cb_payload, "issue_summary": "Changed"}).status_code == 409
    assert c.post("/api/v1/support/customer/callbacks", headers=c1, json={**cb_payload, "idempotency_key": "cb-dup-chat"}).status_code == 409

    # Cross-customer isolation + account/session_epoch isolation
    assert c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c2).status_code == 404
    assert c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c1_sw).status_code == 401
    assert c.get("/api/v1/support/admin/callbacks", headers=partner).status_code == 403

    # Customer reschedules preferred window -> history preserves CREATED + RESCHEDULED
    resch = c.post(
        f"/api/v1/support/customer/callbacks/{cb_id}/reschedule",
        headers=c1,
        json={
            "preferred_window_start": "2026-12-16T12:00:00Z",
            "preferred_window_end": "2026-12-16T13:00:00Z",
            "customer_timezone": "Asia/Kolkata",
            "expected_row_version": 1,
            "reason": "In a meeting earlier",
        },
    )
    assert resch.status_code == 200
    assert resch.json()["row_version"] == 2

    # Supervisor assigns verified agent + scheduled window
    assigned = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/assign",
        headers=sup,
        json={
            "assigned_agent_id": "ag-1",
            "scheduled_window_start": "2026-12-16T12:15:00Z",
            "scheduled_window_end": "2026-12-16T12:45:00Z",
            "expected_row_version": 2,
        },
    )
    assert assigned.status_code == 200
    assert assigned.json()["status"] == CallbackStatus.SCHEDULED.value
    assert assigned.json()["assigned_agent_id"] == "ag-1"

    # Unsuccessful attempt #1 (NO_ANSWER) -> status ATTEMPTED, attempt_count=1
    att1 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
        headers=ag,
        json={
            "outcome": CallbackAttemptOutcome.NO_ANSWER.value,
            "notes": "Rang 5 times, no pickup",
            "expected_row_version": 3,
        },
    )
    assert att1.status_code == 200
    assert att1.json()["status"] == CallbackStatus.ATTEMPTED.value
    assert att1.json()["attempt_count"] == 1

    # Unsuccessful attempt #2 (CALLBACK_LATER + rescheduled window) -> status SCHEDULED, attempt_count=2
    att2 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
        headers=ag,
        json={
            "outcome": CallbackAttemptOutcome.CALLBACK_LATER.value,
            "notes": "Asked to call after 14:00 UTC",
            "next_window_start": "2026-12-16T14:00:00Z",
            "next_window_end": "2026-12-16T14:30:00Z",
            "expected_row_version": 4,
        },
    )
    assert att2.status_code == 200 and att2.json()["status"] == CallbackStatus.SCHEDULED.value and att2.json()["attempt_count"] == 2

    # Attempt #3 COMPLETED -> status COMPLETED while linked ticket status stays independent!
    att3 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
        headers=ag,
        json={"outcome": CallbackAttemptOutcome.COMPLETED.value, "notes": "Spoke & confirmed", "expected_row_version": 5},
    )
    assert att3.status_code == 200 and att3.json()["status"] == CallbackStatus.COMPLETED.value

    # Verify full lossless history on customer tracking endpoint & DB append-only protection
    detail = c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c1).json()
    assert [h["event_type"] for h in detail["history"]] == [
        "CREATED",
        "RESCHEDULED",
        "SCHEDULED",
        "ATTEMPT_RECORDED",
        "ATTEMPT_RECORDED",
        "ATTEMPT_RECORDED",
    ]
    # Ticket remains open/triaged independently (completing callback did NOT close ticket)
    t_after = c.get(f"/api/v1/support/customer/tickets/{tid}", headers=c1).json()
    assert t_after["status"] not in {"RESOLVED", "CLOSED"}

    # Closed callback operating hours NEVER delay P0 safety intake!
    c.put(
        "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
        headers=ops,
        json={
            "enabled": True,
            "operating_timezone": "Asia/Kolkata",
            "operating_hours": {"mon": [], "tue": [], "wed": [], "thu": [], "fri": [], "sat": [], "sun": []},
            "holidays": [],
            "sla_target_seconds": 1800,
            "max_attempts": 3,
            "expected_row_version": 1,
        },
    )
    p0_cb = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "is_safety_urgent": True,
            "issue_summary": "Spoiled food vomiting urgent callback",
            "idempotency_key": "cb-p0-safe",
        },
    )
    assert p0_cb.status_code == 201
    assert p0_cb.json()["callback"]["priority"] == Priority.P0.value
    # Urgent callback created cleanly and cancellation does not close P0 ticket
    p0_id = p0_cb.json()["callback"]["id"]
    p0_tid = p0_cb.json()["callback"]["ticket_id"]
    can_p0 = c.post(f"/api/v1/support/customer/callbacks/{p0_id}/cancel", headers=c1, json={"expected_row_version": 1, "reason": "Got help"})
    assert can_p0.status_code == 200 and can_p0.json()["status"] == CallbackStatus.CANCELLED.value
    assert c.get(f"/api/v1/support/customer/tickets/{p0_tid}", headers=c1).json()["status"] not in {"RESOLVED", "CLOSED"}

    # DB append-only protection on callback_events + closing ticket never auto-closes active callback
    cb_indep = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "issue_summary": "Independent ticket closure check",
            "idempotency_key": "cb-indep-1",
        },
    ).json()["callback"]
    t_indep_id = cb_indep["ticket_id"]
    t_row = c.get(f"/api/v1/support/customer/tickets/{t_indep_id}", headers=c1).json()
    ag_sup = sup
    tr1 = c.post(f"/api/v1/support/admin/tickets/{t_indep_id}/transition", headers=ag_sup, json={"to_status": "TRIAGED", "expected_row_version": t_row["row_version"], "reason": "Triage"})
    tr2 = c.post(f"/api/v1/support/admin/tickets/{t_indep_id}/transition", headers=ag_sup, json={"to_status": "IN_PROGRESS", "expected_row_version": tr1.json()["row_version"], "reason": "Work"})
    tr3 = c.post(f"/api/v1/support/admin/tickets/{t_indep_id}/transition", headers=ag_sup, json={"to_status": "RESOLVED", "expected_row_version": tr2.json()["row_version"], "reason": "Resolved", "resolution_code": "FIXED"})
    assert tr1.status_code == 200 and tr2.status_code == 200 and tr3.status_code == 200
    assert c.get(f"/api/v1/support/customer/callbacks/{cb_indep['id']}", headers=c1).json()["status"] == CallbackStatus.REQUESTED.value

    import sqlite3
    with env["cb_repo"]._connect() as raw_conn:
        try:
            raw_conn.execute("DELETE FROM callback_events")
            raise AssertionError("Expected append-only trigger to block callback_events delete")
        except sqlite3.DatabaseError:
            pass
    assert clock is not None


def test_notification_delivery_callbacks_distinct_from_customer_telephone_callbacks(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    svc = {"x-actor-id": "svc-1"}

    # Customer can create telephone callback (/customer/callbacks) but NEVER internal webhook delivery callback (/internal/notifications/callbacks)
    cb = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "issue_summary": "Call regarding shipment",
            "idempotency_key": "cb-sep-1",
        },
    )
    assert cb.status_code == 201
    cb_id = cb.json()["callback"]["id"]

    # Attempting to hit internal notification webhook callback with customer principal fails 403
    assert (
        c.post(
            "/api/v1/support/internal/notifications/callbacks",
            headers=c1,
            json={
                "delivery_id": cb_id,
                "provider_name": "IN_MEMORY_NOTIFICATION",
                "attempt_number": 1,
                "operation_id": "op-1",
                "status": "DELIVERED",
            },
        ).status_code
        == 403
    )
    # Attempting to hit customer telephone callback endpoint with INTERNAL_SERVICE fails 403
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=svc,
            json={
                "contact_ref": "cref_cust1_primary",
                "explicit_consent_confirmed": True,
                "idempotency_key": "cb-svc-bad",
            },
        ).status_code
        == 403
    )
    # Internal notification callback looking up a callback_request ID returns 404 (completely separate tables!)
    assert (
        c.post(
            "/api/v1/support/internal/notifications/callbacks",
            headers=svc,
            json={
                "delivery_id": cb_id,
                "provider_name": "IN_MEMORY_NOTIFICATION",
                "attempt_number": 1,
                "operation_id": "op-1",
                "status": "DELIVERED",
            },
        ).status_code
        == 404
    )


def test_callback_consent_ownership_and_duplicate_request_controls(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    c2 = {"x-actor-id": "cust-2"}

    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": False, "idempotency_key": "cb-ind-1"},
        ).status_code
        == 422
    )
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={"contact_ref": "cref_cust2_primary", "explicit_consent_confirmed": True, "idempotency_key": "cb-ind-2"},
        ).status_code
        == 404
    )

    body = {
        "contact_ref": "cref_cust1_primary",
        "explicit_consent_confirmed": True,
        "issue_summary": "Order delivery delayed",
        "idempotency_key": "cb-ind-3",
    }
    created = c.post("/api/v1/support/customer/callbacks", headers=c1, json=body)
    assert created.status_code == 201 and created.json()["created"] is True
    cb_id = created.json()["callback"]["id"]
    tid = created.json()["callback"]["ticket_id"]

    # Same key -> idempotent replay; changed payload -> 409; second active callback on same ticket -> 409
    replay = c.post("/api/v1/support/customer/callbacks", headers=c1, json=body)
    assert replay.status_code == 201 and replay.json()["created"] is False
    assert c.post("/api/v1/support/customer/callbacks", headers=c1, json={**body, "issue_summary": "Edited"}).status_code == 409
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": True, "ticket_id": tid, "idempotency_key": "cb-ind-dup"},
        ).status_code
        == 409
    )
    assert c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c2).status_code == 404


def test_callback_concurrent_reschedule_vs_cancel_occ_and_audit(tmp_path: Path) -> None:
    from concurrent.futures import ThreadPoolExecutor

    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    cb = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": True, "issue_summary": "Concurrency check", "idempotency_key": "cb-conc-race"},
    ).json()["callback"]
    cb_id = cb["id"]

    def _reschedule() -> int:
        return c.post(
            f"/api/v1/support/customer/callbacks/{cb_id}/reschedule",
            headers=c1,
            json={
                "preferred_window_start": "2026-12-16T15:00:00Z",
                "preferred_window_end": "2026-12-16T16:00:00Z",
                "customer_timezone": "Asia/Kolkata",
                "expected_row_version": 1,
                "reason": "Evening slot",
            },
        ).status_code

    def _cancel() -> int:
        return c.post(
            f"/api/v1/support/customer/callbacks/{cb_id}/cancel",
            headers=c1,
            json={"expected_row_version": 1, "reason": "No longer needed"},
        ).status_code

    with ThreadPoolExecutor(max_workers=2) as pool:
        codes = sorted([pool.submit(_reschedule).result(), pool.submit(_cancel).result()])
    assert codes == [200, 409]
    with env["core"]._connect() as conn:
        row = conn.execute("SELECT row_version FROM callback_requests WHERE id = ?", (cb_id,)).fetchone()
        audits = [r["action"] for r in conn.execute("SELECT action FROM audit_log WHERE entity_id = ?", (cb_id,)).fetchall()]
        assert row is not None and int(row["row_version"]) == 2
        assert "CALLBACK_REQUESTED" in audits
        assert any(a in audits for a in ("CALLBACK_RESCHEDULED", "CALLBACK_CANCELLED"))


def test_callback_unsuccessful_attempts_max_limit_and_disabled_channel_safety(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    ag = {"x-actor-id": "ag-1"}
    ops = {"x-actor-id": "ops-1"}

    cb = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": True, "issue_summary": "Max attempts test", "idempotency_key": "cb-max-att"},
    ).json()["callback"]
    cb_id = cb["id"]
    rv = cb["row_version"]
    for idx, outcome in enumerate((CallbackAttemptOutcome.NO_ANSWER, CallbackAttemptOutcome.BUSY, CallbackAttemptOutcome.VOICEMAIL), start=1):
        resp = c.post(
            f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
            headers=ag,
            json={"outcome": outcome.value, "notes": f"Try {idx}", "expected_row_version": rv},
        )
        assert resp.status_code == 200 and resp.json()["attempt_count"] == idx
        rv = resp.json()["row_version"]

    # Default max_attempts=3 exhausted -> 4th attempt rejected cleanly (409)
    over = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
        headers=ag,
        json={"outcome": CallbackAttemptOutcome.NO_ANSWER.value, "notes": "Over limit", "expected_row_version": rv},
    )
    assert over.status_code == 409

    # Disabling CALLBACK_REQUEST blocks ordinary callback creation (409) while P0 safety fallback stays unblocked
    dis = c.put(
        "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
        headers=ops,
        json={
            "enabled": False,
            "operating_timezone": "Asia/Kolkata",
            "operating_hours": {"mon": [], "tue": [], "wed": [], "thu": [], "fri": [], "sat": [], "sun": []},
            "holidays": [],
            "sla_target_seconds": 1800,
            "max_attempts": 3,
            "expected_row_version": 1,
        },
    )
    assert dis.status_code == 200 and dis.json()["enabled"] is False
    assert (
        c.post(
            "/api/v1/support/customer/callbacks",
            headers=c1,
            json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": True, "idempotency_key": "cb-disabled-try"},
        ).status_code
        == 409
    )
    s_chat = c.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-1", "idempotency_key": "cb-dis-chat"},
    ).json()["session"]
    safe = c.post(
        "/api/v1/support/customer/live-agent-chat/sessions",
        headers=c1,
        json={"chat_session_id": s_chat["id"], "reason": "Suspected spoilage", "is_safety_urgent": True},
    )
    assert safe.status_code == 200 and safe.json()["ticket_id"] is not None
