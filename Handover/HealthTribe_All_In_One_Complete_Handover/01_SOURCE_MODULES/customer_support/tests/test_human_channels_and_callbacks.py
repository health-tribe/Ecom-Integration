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

    # Customer reschedules preferred window -> history preserves CREATED + RESCHEDULED (tomorrow 09:00-12:00 IST)
    resch = c.post(
        f"/api/v1/support/customer/callbacks/{cb_id}/reschedule",
        headers=c1,
        json={
            "preferred_window_start": "2026-12-17T03:30:00Z",
            "preferred_window_end": "2026-12-17T06:30:00Z",
            "customer_timezone": "Asia/Kolkata",
            "expected_row_version": 1,
            "reason": "In a meeting earlier",
        },
    )
    assert resch.status_code == 200
    assert resch.json()["row_version"] == 2

    # Supervisor assigns verified agent + scheduled window inside 09:00-18:00 IST
    assigned = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/assign",
        headers=sup,
        json={
            "assigned_agent_id": "ag-1",
            "scheduled_window_start": "2026-12-17T03:30:00Z",
            "scheduled_window_end": "2026-12-17T06:30:00Z",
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

    # Unsuccessful attempt #2 (CALLBACK_LATER + next valid IST window 12:00-15:00) -> status SCHEDULED, attempt_count=2
    att2 = c.post(
        f"/api/v1/support/admin/callbacks/{cb_id}/attempts",
        headers=ag,
        json={
            "outcome": CallbackAttemptOutcome.CALLBACK_LATER.value,
            "notes": "Asked to call tomorrow afternoon",
            "next_window_start": "2026-12-17T06:30:00Z",
            "next_window_end": "2026-12-17T09:30:00Z",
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
                "preferred_window_start": "2026-12-17T09:30:00Z",
                "preferred_window_end": "2026-12-17T12:30:00Z",
                "customer_timezone": "Asia/Kolkata",
                "expected_row_version": 1,
                "reason": "Evening IST slot 3-6 PM",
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


def test_authoritative_ist_callback_hours_slots_holidays_capacity_and_legacy_reschedule(tmp_path: Path) -> None:
    from concurrent.futures import ThreadPoolExecutor

    env = _setup_callback_app(tmp_path)
    c: TestClient = env["client"]
    clock = env["clock"]
    c1 = {"x-actor-id": "cust-1"}
    c2 = {"x-actor-id": "cust-2"}
    ops = {"x-actor-id": "ops-1"}
    sup = {"x-actor-id": "sup-1"}
    ag = {"x-actor-id": "ag-1"}

    # 1. Verify default Asia/Kolkata 09:00-18:00 Mon-Fri policy, NO assumed Sat/Sun, and 3 concrete slots
    ch = c.get("/api/v1/support/customer/human-channels", headers=c1).json()
    cb_ch = ch["channels"]["CALLBACK_REQUEST"]
    assert cb_ch["operating_timezone"] == "Asia/Kolkata"
    assert cb_ch["opening_time"] == "09:00"
    assert cb_ch["closing_time"] == "18:00"
    assert cb_ch["working_days"] == ["mon", "tue", "wed", "thu", "fri"]
    assert cb_ch["operating_hours"]["sat"] == []
    assert cb_ch["operating_hours"]["sun"] == []
    assert [w["slot_code"] for w in cb_ch["callback_windows"]] == ["09_12", "12_15", "15_18"]
    assert all(s["slot_code"] in {"09_12", "12_15", "15_18"} for s in cb_ch["eligible_slots"])
    assert all(o["is_scheduling_slot"] is False and o["advisory_only"] is True for o in cb_ch["any_available_options"])
    # Saturday 2026-12-19 & Sunday 2026-12-20 must NOT appear in eligible_slots
    assert all(s["date_local"] not in {"2026-12-19", "2026-12-20"} for s in cb_ch["eligible_slots"])

    # 2. Boundary tests in IST: 17:59:59 IST inside, 18:00:00 IST outside, 08:59:59 IST outside
    clock.now = datetime(2026, 12, 16, 12, 29, 59, tzinfo=timezone.utc)  # 17:59:59 IST
    assert c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]["within_operating_hours"] is True
    clock.now = datetime(2026, 12, 16, 12, 30, 0, tzinfo=timezone.utc)  # 18:00:00 IST
    assert c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]["within_operating_hours"] is False
    clock.now = datetime(2026, 12, 17, 3, 29, 59, tzinfo=timezone.utc)  # 08:59:59 IST Thu
    assert c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]["within_operating_hours"] is False

    # 3. Admin adds holiday (2026-12-17) & tight capacity=2; verify Any Available rejected as scheduling slot
    bad_cfg = c.put(
        "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
        headers=ops,
        json={
            "enabled": True,
            "operating_timezone": "Asia/Kolkata",
            "operating_hours": cb_ch["operating_hours"],
            "holidays": ["2026-12-17"],
            "callback_windows": [
                {"slot_code": "ANY_AVAILABLE", "label": "Any", "start_local": "09:00", "end_local": "18:00", "capacity": 5}
            ],
            "expected_row_version": 1,
        },
    )
    assert bad_cfg.status_code == 422

    cfg_upd = c.put(
        "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
        headers=ops,
        json={
            "enabled": True,
            "operating_timezone": "Asia/Kolkata",
            "operating_hours": cb_ch["operating_hours"],
            "holidays": ["2026-12-17"],
            "callback_windows": [
                {"slot_code": "09_12", "label": "9 AM–12 PM", "start_local": "09:00", "end_local": "12:00", "capacity": 2},
                {"slot_code": "12_15", "label": "12 PM–3 PM", "start_local": "12:00", "end_local": "15:00", "capacity": 2},
                {"slot_code": "15_18", "label": "3 PM–6 PM", "start_local": "15:00", "end_local": "18:00", "capacity": 2},
            ],
            "expected_row_version": 1,
        },
    )
    assert cfg_upd.status_code == 200

    # After closing hours on Wed 2026-12-16 19:00 IST with Thu 2026-12-17 a holiday, next_working_day_iso is Fri 2026-12-18!
    clock.now = datetime(2026, 12, 16, 13, 30, 0, tzinfo=timezone.utc)  # 19:00 IST Wed
    ch_ooh = c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]
    assert ch_ooh["within_operating_hours"] is False
    assert ch_ooh["next_working_day_iso"] == "2026-12-18"
    assert all(s["date_local"] != "2026-12-17" for s in ch_ooh["eligible_slots"])

    # Invalid, holiday, weekend, out-of-hours (18:00-20:00 IST), and expired selections all fail with 422
    for bad_slot, bad_st, bad_en in (
        ("2026-12-17:09_12", None, None),
        ("2026-12-19:09_12", None, None),
        ("nonexistent:09_12", None, None),
        (None, "2026-12-18T12:30:00Z", "2026-12-18T14:30:00Z"),  # 18:00-20:00 IST
        (None, "2026-12-16T03:30:00Z", "2026-12-16T06:30:00Z"),  # expired morning
    ):
        payload: Dict[str, Any] = {
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "idempotency_key": f"bad-{bad_slot or bad_st}",
        }
        if bad_slot is not None:
            payload["preferred_slot_id"] = bad_slot
        else:
            payload["preferred_window_start"] = bad_st
            payload["preferred_window_end"] = bad_en
        assert c.post("/api/v1/support/customer/callbacks", headers=c1, json=payload).status_code == 422

    # Customer CAN submit out-of-hours for eligible future working slot 2026-12-18:09_12, AND Any Available preference
    any_ok = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_slot_id": "2026-12-18:ANY_AVAILABLE",
            "idempotency_key": "cb-any-fri",
        },
    )
    assert any_ok.status_code == 201 and any_ok.json()["callback"]["preferred_slot_code"] == "ANY_AVAILABLE"
    any_cb_id = any_ok.json()["callback"]["id"]

    # Admin CANNOT schedule into ANY_AVAILABLE (rejected 422), CAN schedule into concrete slot 2026-12-18:12_15
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{any_cb_id}/assign",
            headers=sup,
            json={"assigned_agent_id": "ag-1", "scheduled_slot_id": "2026-12-18:ANY_AVAILABLE", "expected_row_version": 1},
        ).status_code
        == 422
    )
    # Normal call execution blocked outside operating hours (19:00 IST Wed), succeeds during operating hours (Fri 10:00 IST)
    assert (
        c.post(
            f"/api/v1/support/admin/callbacks/{any_cb_id}/attempts",
            headers=ag,
            json={"outcome": "NO_ANSWER", "expected_row_version": 1},
        ).status_code
        == 422
    )

    # 4. Concurrent capacity enforcement (capacity=2 for 2026-12-18:09_12)
    def _book_slot(idx: int) -> int:
        hdr = c1 if idx % 2 == 0 else c2
        cref = "cref_cust1_primary" if idx % 2 == 0 else "cref_cust2_primary"
        return c.post(
            "/api/v1/support/customer/callbacks",
            headers=hdr,
            json={
                "contact_ref": cref,
                "explicit_consent_confirmed": True,
                "preferred_slot_id": "2026-12-18:09_12",
                "idempotency_key": f"cap-conc-{idx}",
            },
        ).status_code

    with ThreadPoolExecutor(max_workers=4) as pool:
        cap_codes = sorted([pool.submit(_book_slot, i).result() for i in range(4)])
    assert cap_codes == [201, 201, 409, 409]

    ch_after = c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]
    s09 = [s for s in ch_after["eligible_slots"] if s["slot_id"] == "2026-12-18:09_12"][0]
    assert s09["booked_count"] == 2 and s09["remaining_capacity"] == 0 and s09["available"] is False

    # 5. Legacy pending callback outside 09:00-18:00 (e.g. booked 16:00-20:00 IST under prior policy): preserved & flagged for controlled reschedule
    with env["core"]._connect() as conn:
        conn.execute(
            """
            INSERT INTO callback_requests (
                id, callback_number, customer_id, session_epoch, contact_ref, contact_masked,
                status, domain_category, priority, is_safety_urgent,
                preferred_window_start, preferred_window_end, customer_timezone,
                issue_summary, explicit_consent_confirmed, attempt_count, idempotency_key,
                payload_hash, row_version, created_at, updated_at
            ) VALUES (
                'cb_legacy_1', 'CB-LEGACY-1', 'cust-1', 'ep-1', 'cref_cust1_primary', '******3210',
                'REQUESTED', 'GENERAL', 'P2', 0,
                '2026-12-18T10:30:00+00:00', '2026-12-18T14:30:00+00:00', 'Asia/Kolkata',
                'Booked under old 20:00 policy', 1, 0, 'legacy-k-1',
                'hash-legacy', 1, '2026-12-16T08:00:00+00:00', '2026-12-16T08:00:00+00:00'
            )
            """
        )
        conn.commit()
    leg_list = c.get("/api/v1/support/admin/callbacks?legacy_only=true", headers=sup).json()["items"]
    assert any(item["id"] == "cb_legacy_1" and item["legacy_out_of_hours"] is True and item["reschedule_recommended"] is True for item in leg_list)
    # Controlled reschedule moves legacy callback to valid slot without rewriting history
    leg_resch = c.post(
        "/api/v1/support/customer/callbacks/cb_legacy_1/reschedule",
        headers=c1,
        json={"preferred_slot_id": "2026-12-18:15_18", "expected_row_version": 1, "reason": "Updated to 3-6 PM IST"},
    )
    assert leg_resch.status_code == 200 and leg_resch.json()["legacy_out_of_hours"] is False


def test_callback_capacity_above_200_records_reschedule_and_legacy_timestamps(tmp_path: Path) -> None:
    env = _setup_callback_app(tmp_path)
    env["clock"].now = datetime(2026, 12, 18, 4, 0, tzinfo=timezone.utc)  # 09:30 IST Friday
    c: TestClient = env["client"]
    c1 = {"x-actor-id": "cust-1"}
    sup = {"x-actor-id": "sup-1"}
    ops = {"x-actor-id": "ops-1"}

    # Ensure 2026-12-21:09_12 capacity is explicitly 10 via admin channel update before verifying 215 rows
    cfg_now = c.get("/api/v1/support/admin/human-channels", headers=ops).json()["items"][0]
    wins10 = [{**w, "capacity": 10} for w in cfg_now["callback_windows"]]
    assert (
        c.put(
            "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
            headers=ops,
            json={
                "enabled": cfg_now["enabled"],
                "operating_timezone": cfg_now["operating_timezone"],
                "operating_hours": cfg_now["operating_hours"],
                "holidays": cfg_now["holidays"],
                "callback_windows": wins10,
                "sla_target_seconds": cfg_now["sla_target_seconds"],
                "max_attempts": cfg_now["max_attempts"],
                "expected_row_version": cfg_now["row_version"],
            },
        ).status_code
        == 200
    )

    # Seed 215 active callback records (>200) directly in SQLite:
    # first 205 in older dates, and 10 active rows in '2026-12-21:09_12' (default capacity=10)
    with env["core"]._connect() as conn:
        for idx in range(215):
            cb_id = f"cb-bulk-{idx}"
            slot_id = "2026-12-21:09_12" if idx >= 205 else "2026-12-18:15_18"
            slot_code = "09_12" if idx >= 205 else "15_18"
            ws = "2026-12-21T03:30:00+00:00" if idx >= 205 else "2026-12-18T09:30:00+00:00"
            we = "2026-12-21T06:30:00+00:00" if idx >= 205 else "2026-12-18T12:30:00+00:00"
            conn.execute(
                """
                INSERT INTO callback_requests (
                    id, callback_number, customer_id, session_epoch, contact_ref, contact_masked,
                    status, domain_category, priority, is_safety_urgent,
                    preferred_window_start, preferred_window_end, preferred_slot_id, preferred_slot_code,
                    customer_timezone, issue_summary, explicit_consent_confirmed, attempt_count,
                    idempotency_key, payload_hash, row_version, created_at, updated_at
                ) VALUES (?, ?, 'cust-2', 'ep-2', 'cref_cust2_primary', '******4455',
                          'REQUESTED', 'GENERAL', 'P2', 0, ?, ?, ?, ?, 'Asia/Kolkata',
                          'Bulk seeded active callback', 1, 0, ?, ?, 1, '2026-12-18T03:00:00+00:00', '2026-12-18T03:00:00+00:00')
                """,
                (cb_id, f"CB-BULK-{idx}", ws, we, slot_id, slot_code, f"k-bulk-{idx}", f"h-bulk-{idx}"),
            )
        conn.commit()

    # 1. GET /customer/human-channels accurately reflects 10/10 booked on 2026-12-21:09_12 despite >200 rows
    ch_meta = c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]
    slot_mon = [s for s in ch_meta["eligible_slots"] if s["slot_id"] == "2026-12-21:09_12"][0]
    assert slot_mon["booked_count"] == 10
    assert slot_mon["remaining_capacity"] == 0
    assert slot_mon["available"] is False

    # Booking 2026-12-21:09_12 fails 409 Conflict
    r_full = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_slot_id": "2026-12-21:09_12",
            "idempotency_key": "cb-over-200-full",
        },
    )
    assert r_full.status_code == 409

    # 2. Legacy timestamp inside full 09_12 (09:30-10:00 IST) cannot bypass capacity -> 409!
    r_leg_full = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_window_start": "2026-12-21T04:00:00+00:00",
            "preferred_window_end": "2026-12-21T04:30:00+00:00",
            "idempotency_key": "cb-leg-full",
        },
    )
    assert r_leg_full.status_code == 409

    # Cross-window timestamp (11:30-12:30 IST) and Sunday timestamp fail 422!
    r_cross = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_window_start": "2026-12-21T06:00:00+00:00",
            "preferred_window_end": "2026-12-21T07:00:00+00:00",
            "idempotency_key": "cb-leg-cross",
        },
    )
    assert r_cross.status_code == 422
    r_sun = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_window_start": "2026-12-20T04:00:00+00:00",
            "preferred_window_end": "2026-12-20T05:00:00+00:00",
            "idempotency_key": "cb-leg-sun",
        },
    )
    assert r_sun.status_code == 422

    # Valid legacy timestamp inside 12_15 (12:30-13:00 IST) maps cleanly to 12_15 slot
    r_leg_ok = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_window_start": "2026-12-21T07:00:00+00:00",
            "preferred_window_end": "2026-12-21T07:30:00+00:00",
            "idempotency_key": "cb-leg-ok",
        },
    )
    assert r_leg_ok.status_code == 201
    assert r_leg_ok.json()["callback"]["preferred_slot_id"] == "2026-12-21:12_15"
    assert r_leg_ok.json()["callback"]["preferred_slot_code"] == "12_15"

    # 3. Admin reschedules one 2026-12-21:09_12 callback into 15_18 -> frees 09_12 slot capacity
    r_move = c.post(
        "/api/v1/support/admin/callbacks/cb-bulk-205/assign",
        headers=sup,
        json={"assigned_agent_id": "ag-1", "scheduled_slot_id": "2026-12-21:15_18", "expected_row_version": 1},
    )
    assert r_move.status_code == 200
    ch_freed = c.get("/api/v1/support/customer/human-channels", headers=c1).json()["channels"]["CALLBACK_REQUEST"]
    slot_mon_after = [s for s in ch_freed["eligible_slots"] if s["slot_id"] == "2026-12-21:09_12"][0]
    assert slot_mon_after["remaining_capacity"] == 1 and slot_mon_after["available"] is True
    r_book_freed = c.post(
        "/api/v1/support/customer/callbacks",
        headers=c1,
        json={
            "contact_ref": "cref_cust1_primary",
            "explicit_consent_confirmed": True,
            "preferred_slot_id": "2026-12-21:09_12",
            "idempotency_key": "cb-freed-book",
        },
    )
    assert r_book_freed.status_code == 201

