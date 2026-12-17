"""Permanent Customer Support Regression Suite: ML Corrections (ML-05..07), P0 Escalation Durability & Candidate Privacy (Python 3.9)."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    ChatMessageResponseType,
    DomainCategory,
    EntityType,
    PrincipalType,
    Priority,
    QueueScope,
    Severity,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4a.service import KnowledgeBaseService
from customer_support.domain.phase4c.service import ChatService, _sanitize_ml_kit_candidates
from customer_support.domain.phase4c_models import (
    has_deterministic_safety_signal,
    match_deterministic_intent,
)
from customer_support.domain.automation.worker import AutomationAndRecoveryWorker
from customer_support.domain.queues.service import QueueService
from customer_support.domain.tickets.assignments import AssignmentService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _FixedClock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 15, 0, 0, tzinfo=timezone.utc)

    def __call__(self) -> datetime:
        return self.now

    def iso(self) -> str:
        return self.now.isoformat()


def _cust(aid: str, epoch: str = "ep-1") -> SupportPrincipal:
    return SupportPrincipal(
        actor_id=aid,
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch=epoch,
    )


def _setup_durable_p0_app(tmp_path: Path, name: str = "p0_dur.db") -> Dict[str, Any]:
    clock = _FixedClock()
    core = SQLiteReferenceTicketRepository(str(tmp_path / name), allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2c = SQLitePhase2CRepository(core)
    p4a = SQLitePhase4ARepository(core)
    p4c = SQLitePhase4CRepository(core)

    identity = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    identity.register_entity("cust-1", EntityType.ORDER, "ord-paid")
    identity.register_entity("cust-2", EntityType.ORDER, "ord-other")

    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    orders.register_order(
        "cust-1",
        "ord-paid",
        order_reference="#HT-PAID",
        total_paid="999.00",
        remaining_refundable="999.00",
        lines=[{"line_id": "ln-1", "sku": "SKU-1", "qty": 1, "partner_id": "partner-1"}],
    )
    orders._orders[("cust-1", "ord-paid")]["status"] = "PAID"
    orders._orders[("cust-1", "ord-paid")]["partner_id"] = "partner-1"

    rewards = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-gen",
        policy_version_id="pol-gen-v1",
        version=1,
        rules={"auto": True},
        category_id="cat-safety",
    )
    policies.register_policy(
        policy_id="pol-gen",
        policy_version_id="pol-gen-v1",
        version=1,
        rules={"auto": True},
        category_id="cat-general",
    )

    actor_prov = InMemoryReferenceActorProvider(allow_test_reference=True)
    actor_prov.register_actor("ops-1", SupportRole.OPERATIONS_ADMIN)
    actor_prov.register_actor("sup-1", SupportRole.SUPPORT_SUPERVISOR)

    q_svc = QueueService(p1b)
    assign_svc = AssignmentService(core, p1b, actor_provider=actor_prov)
    ops1 = SupportPrincipal("ops-1", PrincipalType.ADMIN, SupportRole.OPERATIONS_ADMIN)
    asyncio.run(
        q_svc.create_queue(
            ops1,
            code="SAFETY_COMPLIANCE",
            name="Food Safety & Compliance Queue",
            scope=QueueScope.PLATFORM,
            queue_id="q-safety",
        )
    )

    t_svc = TicketService(core, identity_provider=identity, policy_provider=policies)
    kb_svc = KnowledgeBaseService(repo=p4a, clock=clock)
    chat_svc = ChatService(
        repo=p4c,
        ticket_service=t_svc,
        knowledge_service=kb_svc,
        assignment_service=assign_svc,
        phase1b_repo=p1b,
        identity_provider=identity,
        order_provider=orders,
        rewards_bridge=rewards,
        clock_fn=clock.iso,
    )
    worker = AutomationAndRecoveryWorker(
        p2c,
        core,
        phase1b_repo=p1b,
        identity_provider=identity,
        assignment_service=assign_svc,
        chat_service=chat_svc,
        clock=clock,
    )

    actors: Dict[str, SupportPrincipal] = {
        "cust-1": _cust("cust-1", "ep-1"),
        "cust-2": _cust("cust-2", "ep-9"),
        "ops-1": ops1,
        "sup-1": SupportPrincipal("sup-1", PrincipalType.ADMIN, SupportRole.SUPPORT_SUPERVISOR),
        "svc-1": SupportPrincipal("svc-1", PrincipalType.INTERNAL_SERVICE, SupportRole.INTERNAL_SERVICE),
    }

    async def resolve_principal(x_actor_id: str = Header(default="")) -> SupportPrincipal:
        if x_actor_id not in actors:
            raise HTTPException(status_code=401, detail="Auth required")
        return actors[x_actor_id]

    router = create_support_router(
        t_svc,
        principal_dependency=resolve_principal,
        queue_service=q_svc,
        assignment_service=assign_svc,
        knowledge_service=kb_svc,
        chat_service=chat_svc,
        automation_worker=worker,
    )
    app = FastAPI()
    app.include_router(router)
    return {
        "client": TestClient(app),
        "core": core,
        "p1b": p1b,
        "p2c": p2c,
        "p4c": p4c,
        "t_svc": t_svc,
        "chat_svc": chat_svc,
        "worker": worker,
        "clock": clock,
        "svc_actor": actors["svc-1"],
    }


@pytest.mark.parametrize(
    ("utterance", "expected_safety"),
    [
        ("My baby got rashes and vomiting after drinking this shake", True),
        ("Baby developed hives and rashes after drinking protein shake", True),
        ("Feeling severe dizziness and chest tightness after taking capsules", True),
        ("weird chemical smell aa rahi h aur seal tape cut karke dubara chipkaya lag raha", True),
        ("product is not expired, only the outer box is crushed", False),
        ("product is not expired, but my child has rashes and seal is broken", True),
        ("Earlier I had no allergic reaction, but now my baby got hives and vomiting after drinking this shake", True),
        ("Pehle koi side effect nahi tha, lekin ab pet kharab aur ulti ho rahi hai", True),
        ("I have no allergic reaction and no vomiting, just checking order status", False),
        ("No mold and a chemical smell coming from the scoop", True),
        ("No allergic reaction initially, followed by vomiting after 2 hours", True),
        ("No fungus, seal is intact, but baby has hives and breathing difficulty", True),
        ("Seal sahi hai, lekin kharab smell aur ulti aa rahi hai", True),
        ("Product is not expired and seal not broken, just need invoice PDF", False),
        ("No mold, no foul smell, delivery is 2 days late", False),
    ],
)
def test_ml_safety_clause_aware_matrix_permanent(utterance: str, expected_safety: bool) -> None:
    out = match_deterministic_intent(utterance, [])
    assert bool(out.get("safety_triggered")) is expected_safety
    assert has_deterministic_safety_signal(utterance) is expected_safety
    if expected_safety:
        assert out["intent_id"] == "SAFETY_COMPLIANCE"
        assert out["allowed_handler"] == "safety.immediate_escalate"


def test_section4_backend_ml_candidate_privacy_hardening_http_and_persisted_metadata(
    tmp_path: Path,
) -> None:
    # 1. Unit contract checks: string candidate_tokens rejected, secrets/URIs/OTPs rejected
    assert _sanitize_ml_kit_candidates({"candidate_tokens": "HT-900123", "detected_language": "en"}) == {
        "source": "ON_DEVICE_ML_KIT_UNTRUSTED",
        "detected_language": "en",
        "candidate_tokens": [],
    }
    assert _sanitize_ml_kit_candidates(
        {
            "source": "CLIENT_FORGED_TRUSTED",
            "detected_language": "fr-invalid",
            "candidate_tokens": [
                ["nested"],
                {"a": 1},
                True,
                123456,
                "123456",
                "OTP-4821",
                "PIN-1234",
                "password123",
                "upi://pay?pa=evil@upi&am=500",
                "https://evil.example.com/steal",
                "free text phrase with spaces",
                "raw_user@email.com",
                "VALID-TOK",
                "HT-900123",
            ],
            "barcodes": [{"raw": "upi://pay?pa=evil@upi"}],
            "ocr_summary": {"raw_text": "secret"},
        }
    ) == {
        "source": "ON_DEVICE_ML_KIT_UNTRUSTED",
        "detected_language": None,
        "candidate_tokens": ["VALID-TOK", "HT-900123"],
    }
    assert _sanitize_ml_kit_candidates(None) is None
    assert _sanitize_ml_kit_candidates("bad-root") is None

    # 2. HTTP integration: malformed & sensitive ML payloads never fail valid complaint and never leak into DB metadata
    env = _setup_durable_p0_app(tmp_path, "privacy.db")
    c = env["client"]
    cust1_h = {"X-Actor-Id": "cust-1"}
    s = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "priv-sess", "locale": "en"},
        headers=cust1_h,
    )
    assert s.status_code == 200
    sid = s.json()["session"]["id"]
    rv = s.json()["session"]["row_version"]

    r = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        json={
            "raw_text": "My child got rashes and vomiting from the supplement jar",
            "client_message_id": "cmi-priv-p0",
            "expected_row_version": rv,
            "ml_kit_candidates": {
                "source": "TRUSTED_OVERRIDE",
                "detected_language": "xx-unknown",
                "candidate_tokens": [
                    "upi://pay?pa=bad@upi",
                    "https://phish.example/1",
                    "491234",
                    "OTP-9911",
                    "arbitrary free text",
                    "HT-900123",
                    "ord-other",
                ],
                "raw_qr": "SENSITIVE_QR",
            },
        },
        headers=cust1_h,
    )
    assert r.status_code == 200
    # Verify persisted DB metadata contains ONLY sanitized allowlisted payload, zero raw URIs/OTPs/secrets, and NO foreign ord-other authorization
    with env["core"]._connect() as conn:
        rows = conn.execute(
            "SELECT sender_type, metadata_json FROM chat_messages WHERE chat_session_id = ?", (sid,)
        ).fetchall()
    cust_meta = [json.loads(row["metadata_json"]) for row in rows if row["sender_type"] == "CUSTOMER"][0]
    assert cust_meta == {
        "ml_kit_hints": {
            "source": "ON_DEVICE_ML_KIT_UNTRUSTED",
            "detected_language": None,
            "candidate_tokens": ["HT-900123", "ord-other"],
        }
    }
    raw_dump = json.dumps(cust_meta)
    assert "upi://" not in raw_dump and "phish.example" not in raw_dump and "OTP-9911" not in raw_dump and "491234" not in raw_dump

    # Even top-level non-dict malformed ml_kit_candidates never blocks valid complaint
    s2 = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "priv-sess-2", "locale": "en"},
        headers=cust1_h,
    )
    r2 = c.post(
        f"/api/v1/support/customer/chat/sessions/{s2.json()['session']['id']}/messages",
        json={
            "raw_text": "Where is my order?",
            "client_message_id": "cmi-mal-top",
            "expected_row_version": s2.json()["session"]["row_version"],
            "ml_kit_candidates": ["not-a-dict-string"],
        },
        headers=cust1_h,
    )
    assert r2.status_code == 200


def test_section3_durable_automatic_p0_escalation_routing_and_crash_recovery(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    env = _setup_durable_p0_app(tmp_path, "p0_durable.db")
    c = env["client"]
    cust1_h = {"X-Actor-Id": "cust-1"}
    cust2_h = {"X-Actor-Id": "cust-2"}

    # Publish an order-cancel rule to verify pending consequential action is invalidated on P0 override
    sup_h = {"X-Actor-Id": "sup-1"}
    r_rule = c.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers=sup_h,
        json={
            "rule_code": "R_CANCEL_ORD",
            "intent_id": "ORDER_CANCEL",
            "locale_patterns": {"phrases": ["cancel my order"], "keywords": ["cancel", "order"]},
            "allowed_handler": "order.cancel_request",
            "required_entity_type": "ORDER",
            "priority": 10,
        },
    )
    assert r_rule.status_code == 200
    assert (
        c.post(
            f"/api/v1/support/admin/chat/intent-rules/{r_rule.json()['id']}/publish",
            headers=sup_h,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    # 1. Start session on owned ord-paid, trigger pending confirmation for order.cancel_request
    s = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-flow-1", "locale": "en", "entry_entity_type": "ORDER", "entry_entity_id": "ord-paid"},
        headers=cust1_h,
    )
    assert s.status_code == 200
    sid = s.json()["session"]["id"]
    rv = s.json()["session"]["row_version"]
    r_conf = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        json={"raw_text": "cancel my order", "client_message_id": "cmi-cancel-1", "expected_row_version": rv},
        headers=cust1_h,
    )
    assert r_conf.status_code == 200
    nonce = r_conf.json()["bot_message"]["structured_response"]["confirmation"]["confirmation_nonce"]
    rv = r_conf.json()["session"]["row_version"]

    # 2. Submit P0 safety complaint EVEN WITH unrelated quick action & WITHOUT clicking /escalate or uploading evidence
    r_p0 = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        json={
            "raw_text": "There is fungus and glass piece inside the protein jar",
            "client_message_id": "cmi-p0-direct",
            "selected_quick_action": "order.status",
            "expected_row_version": rv,
        },
        headers=cust1_h,
    )
    assert r_p0.status_code == 200
    body = r_p0.json()
    assert body["session"]["status"] == "ESCALATED"
    assert body["session"]["safety_escalated"] is True
    assert body["bot_message"]["structured_response"]["priority"] == "P0"
    assert body["bot_message"]["structured_response"]["pending_action_suspended"] is True
    assert "24x7" not in body["bot_message"]["raw_text"]  # Do not fabricate 24x7 live human staffing
    t_id = body["session"]["linked_ticket_id"]
    assert t_id is not None

    # Verify actual persisted ticket, priority, safety queue routing & audit events without any extra click
    t_obj = asyncio.run(env["t_svc"].repository.get_ticket(t_id))
    assert t_obj is not None
    assert t_obj.priority == Priority.P0
    assert t_obj.domain_category == DomainCategory.FOOD_SAFETY
    assert t_obj.assigned_queue_id == "q-safety"
    assert "fungus and glass piece" in t_obj.description

    with env["core"]._connect() as conn:
        audits = [
            r["action"]
            for r in conn.execute(
                "SELECT action FROM audit_log WHERE entity_id = ? OR ticket_id = ?", (sid, t_id)
            ).fetchall()
        ]
    assert "CHAT_SAFETY_INTAKE_COMMITTED" in audits
    assert "CHAT_P0_AUTO_ESCALATED" in audits
    assert "TICKET_CREATED" in audits

    # Pending cancel confirmation nonce is invalidated & cannot execute after P0 override
    r_stale_conf = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/confirm",
        json={"confirmation_nonce": nonce, "confirmed": True},
        headers=cust1_h,
    )
    assert r_stale_conf.status_code == 409

    # Duplicate retry & /escalate both converge onto the SAME single P0 ticket
    r_dup = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        json={"raw_text": "There is fungus and glass piece inside the protein jar", "client_message_id": "cmi-p0-direct", "expected_row_version": rv},
        headers=cust1_h,
    )
    assert r_dup.status_code == 200
    assert r_dup.json()["idempotent_replay"] is True
    r_esc = c.post(f"/api/v1/support/customer/chat/sessions/{sid}/escalate", json={"reason": "Safety"}, headers=cust1_h)
    assert r_esc.status_code == 200
    assert r_esc.json()["ticket"]["id"] == t_id
    assert c.post(f"/api/v1/support/customer/chat/sessions/{sid}/escalate", json={"reason": "Probe"}, headers=cust2_h).status_code in {403, 404}

    # 3. Simulate timeout/failure BETWEEN chat commit and ticket creation -> durable outbox recovery via worker
    s2 = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-crash-1", "locale": "en"},
        headers=cust1_h,
    )
    sid2 = s2.json()["session"]["id"]
    rv2 = s2.json()["session"]["row_version"]
    filler = ("Checking my routine nutrition shake subscription schedule and delivery details. " * 60)[:3900]
    long_p0 = f"{filler} Now my child started vomiting and got hives."
    assert 3920 < len(long_p0) <= 4000

    orig_create = env["t_svc"].create_ticket

    async def _fail_once(*args, **kwargs):
        raise RuntimeError("Simulated DB timeout after chat commit")

    monkeypatch.setattr(env["t_svc"], "create_ticket", _fail_once)
    r_crash = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid2}/messages",
        json={"raw_text": long_p0, "client_message_id": "cmi-crash-p0", "expected_row_version": rv2},
        headers=cust1_h,
    )
    assert r_crash.status_code == 200
    assert r_crash.json()["session"]["safety_escalated"] is True
    assert r_crash.json()["session"]["linked_ticket_id"] is None  # Interrupted before ticket commit
    assert r_crash.json()["bot_message"]["structured_response"]["escalation_state"] == "PENDING_DURABLE_RECOVERY"

    # App closes; background worker recovers durable P0 ticket creation & safety queue routing automatically
    monkeypatch.setattr(env["t_svc"], "create_ticket", orig_create)
    w_res = c.post("/api/v1/support/internal/workers/run-once", json={}, headers={"X-Actor-Id": "svc-1"})
    assert w_res.status_code == 200
    assert w_res.json()["p0_chat_escalation"]["escalated"] == 1

    # Verify session now durably linked to exactly one P0 ticket in q-safety
    s2_after = c.get(f"/api/v1/support/customer/chat/sessions/{sid2}", headers=cust1_h)
    assert s2_after.status_code == 200
    t2_id = s2_after.json()["linked_ticket_id"]
    assert t2_id is not None and t2_id != t_id
    t2_obj = asyncio.run(env["t_svc"].repository.get_ticket(t2_id))
    assert t2_obj is not None and t2_obj.priority == Priority.P0 and t2_obj.assigned_queue_id == "q-safety"
    assert "started vomiting" in t2_obj.description

    # 4. Simulate timeout after commit + client retry replay BEFORE worker runs -> heals in one ticket
    s3 = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-retry-heal", "locale": "en"},
        headers=cust1_h,
    )
    sid3 = s3.json()["session"]["id"]
    rv3 = s3.json()["session"]["row_version"]
    monkeypatch.setattr(env["t_svc"], "create_ticket", _fail_once)
    r_fail3 = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid3}/messages",
        json={"raw_text": "Seal is broken and mold inside jar", "client_message_id": "cmi-retry-p0", "expected_row_version": rv3},
        headers=cust1_h,
    )
    assert r_fail3.status_code == 200 and r_fail3.json()["session"]["linked_ticket_id"] is None
    monkeypatch.setattr(env["t_svc"], "create_ticket", orig_create)
    r_heal3 = c.post(
        f"/api/v1/support/customer/chat/sessions/{sid3}/messages",
        json={"raw_text": "Seal is broken and mold inside jar", "client_message_id": "cmi-retry-p0", "expected_row_version": rv3},
        headers=cust1_h,
    )
    assert r_heal3.status_code == 200
    assert r_heal3.json()["idempotent_replay"] is True
    assert r_heal3.json()["session"]["linked_ticket_id"] is not None


def test_p0_escalation_of_linked_non_p0_closed_existing_p0_and_interrupted_routing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    env = _setup_durable_p0_app(tmp_path, "p0_edge_cases.db")
    c: TestClient = env["client"]
    cust1_h = {"X-Actor-Id": "cust-1"}
    sup_h = {"X-Actor-Id": "sup-1"}

    # A. Chat linked to existing open P2 ticket -> subsequent P0 complaint escalates existing ticket & routes to q-safety
    s_p2 = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-link-p2", "locale": "en", "entry_entity_type": "ORDER", "entry_entity_id": "ord-paid"},
        headers=cust1_h,
    ).json()["session"]
    r_esc_p2 = c.post(
        f"/api/v1/support/customer/chat/sessions/{s_p2['id']}/escalate",
        json={"reason": "Late delivery follow-up", "idempotency_key": "esc-p2-1"},
        headers=cust1_h,
    )
    assert r_esc_p2.status_code == 200
    t_p2_id = r_esc_p2.json()["ticket"]["id"]
    t_p2_before = asyncio.run(env["t_svc"].repository.get_ticket(t_p2_id))
    assert t_p2_before is not None and t_p2_before.priority == Priority.P2

    s_p2_cur = c.get(f"/api/v1/support/customer/chat/sessions/{s_p2['id']}", headers=cust1_h).json()
    r_up = c.post(
        f"/api/v1/support/customer/chat/sessions/{s_p2['id']}/messages",
        json={
            "raw_text": "Severe allergic reaction and breathing trouble after scoop",
            "client_message_id": "cmi-escalate-p2",
            "expected_row_version": s_p2_cur["row_version"],
        },
        headers=cust1_h,
    )
    assert r_up.status_code == 200
    assert r_up.json()["session"]["linked_ticket_id"] == t_p2_id
    t_p2_after = asyncio.run(env["t_svc"].repository.get_ticket(t_p2_id))
    assert t_p2_after is not None
    assert t_p2_after.priority == Priority.P0
    assert t_p2_after.domain_category == DomainCategory.FOOD_SAFETY
    assert t_p2_after.assigned_queue_id == "q-safety"
    assert "Late delivery follow-up" in t_p2_after.description

    # B. Closed linked ticket -> creates related P0 ticket instead of mutating closed ticket + links relationship
    for st, extra in [("TRIAGED", {}), ("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "FIXED"}), ("CLOSED", {})]:
        cur = asyncio.run(env["t_svc"].repository.get_ticket(t_p2_id))
        assert cur is not None
        tr = c.post(
            f"/api/v1/support/admin/tickets/{t_p2_id}/transition",
            headers=sup_h,
            json={"to_status": st, "expected_row_version": cur.row_version, "reason": "Close P2 test ticket", **extra},
        )
        assert tr.status_code == 200

    s_closed_turn = c.post(
        f"/api/v1/support/customer/chat/sessions/{s_p2['id']}/messages",
        json={
            "raw_text": "Mold inside sealed container discovered today",
            "client_message_id": "cmi-closed-new-p0",
            "expected_row_version": r_up.json()["session"]["row_version"],
        },
        headers=cust1_h,
    )
    assert s_closed_turn.status_code == 200
    new_p0_id = s_closed_turn.json()["session"]["linked_ticket_id"]
    assert new_p0_id is not None and new_p0_id != t_p2_id
    closed_check = asyncio.run(env["t_svc"].repository.get_ticket(t_p2_id))
    assert closed_check is not None and closed_check.status.value == "CLOSED"
    new_p0_obj = asyncio.run(env["t_svc"].repository.get_ticket(new_p0_id))
    assert new_p0_obj is not None and new_p0_obj.priority == Priority.P0 and new_p0_obj.assigned_queue_id == "q-safety"
    rels = asyncio.run(env["p1b"].list_relationships(new_p0_id))
    assert any(r.related_ticket_id == t_p2_id for r in rels)

    # C. Existing active P0 linked ticket -> appends safety follow-up idempotently onto same P0 ticket
    r_p0_followup = c.post(
        f"/api/v1/support/customer/chat/sessions/{s_p2['id']}/messages",
        json={
            "raw_text": "Also experiencing severe stomach pain and vomiting",
            "client_message_id": "cmi-p0-followup",
            "expected_row_version": s_closed_turn.json()["session"]["row_version"],
        },
        headers=cust1_h,
    )
    assert r_p0_followup.status_code == 200
    assert r_p0_followup.json()["session"]["linked_ticket_id"] == new_p0_id
    msgs_after = asyncio.run(env["core"].list_messages(new_p0_id))
    assert any("stomach pain" in m.body for m in msgs_after)

    # D. Interrupted safety routing -> outbox NOT acked until routing succeeds -> worker heals routing & acks
    s_rt = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-route-int", "locale": "en"},
        headers=cust1_h,
    ).json()["session"]
    orig_route = env["chat_svc"]._route_safety_ticket

    async def _fail_route(*args, **kwargs):
        raise RuntimeError("Simulated safety routing outage")

    monkeypatch.setattr(env["chat_svc"], "_route_safety_ticket", _fail_route)
    r_rt = c.post(
        f"/api/v1/support/customer/chat/sessions/{s_rt['id']}/messages",
        json={
            "raw_text": "Chemical smell and contamination in shake",
            "client_message_id": "cmi-route-fail",
            "expected_row_version": s_rt["row_version"],
        },
        headers=cust1_h,
    )
    assert r_rt.status_code == 200
    assert r_rt.json()["bot_message"]["structured_response"]["escalation_state"] == "PENDING_DURABLE_RECOVERY"
    pending_before = asyncio.run(env["p4c"].list_pending_p0_escalations())
    assert any(p["session_id"] == s_rt["id"] for p in pending_before)

    # Restore routing -> worker finishes routing to q-safety AND acks outbox item
    monkeypatch.setattr(env["chat_svc"], "_route_safety_ticket", orig_route)
    w_heal = c.post("/api/v1/support/internal/workers/run-once", json={}, headers={"X-Actor-Id": "svc-1"})
    assert w_heal.status_code == 200
    assert w_heal.json()["p0_chat_escalation"]["escalated"] >= 1
    pending_after = asyncio.run(env["p4c"].list_pending_p0_escalations())
    assert not any(p["session_id"] == s_rt["id"] for p in pending_after)
    s_rt_after = c.get(f"/api/v1/support/customer/chat/sessions/{s_rt['id']}", headers=cust1_h).json()
    rt_ticket = asyncio.run(env["t_svc"].repository.get_ticket(s_rt_after["linked_ticket_id"]))
    assert rt_ticket is not None and rt_ticket.assigned_queue_id == "q-safety"

    # E. Concurrent identical-message P0 retries yield single P0 ticket & deterministic routing
    s_conc = c.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "p0-conc-start", "locale": "en"},
        headers=cust1_h,
    ).json()["session"]
    with ThreadPoolExecutor(max_workers=2) as pool:
        futs = [
            pool.submit(
                lambda: c.post(
                    f"/api/v1/support/customer/chat/sessions/{s_conc['id']}/messages",
                    json={
                        "raw_text": "Foreign object and glass piece inside powder scoop",
                        "client_message_id": "cmi-conc-p0",
                        "expected_row_version": s_conc["row_version"],
                    },
                    headers=cust1_h,
                )
            )
            for _ in range(2)
        ]
        resps = [f.result() for f in futs]
    assert all(r.status_code == 200 for r in resps)
    t_conc = c.get(f"/api/v1/support/customer/chat/sessions/{s_conc['id']}", headers=cust1_h).json()["linked_ticket_id"]
    assert t_conc is not None
    all_t = asyncio.run(env["t_svc"].repository.list_customer_tickets("cust-1"))
    conc_matches = [t for t in all_t if "Foreign object and glass piece" in t.description]
    assert len(conc_matches) == 1

