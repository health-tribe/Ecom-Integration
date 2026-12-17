"""Stage 4 Phase 4C Tests: Context-First Deterministic Conversational Support (Python 3.9)."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict

from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    ChatMessageResponseType,
    EntityType,
    KnowledgeAudience,
    PrincipalType,
    Priority,
    Severity,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4a.service import KnowledgeBaseService
from customer_support.domain.phase4c.service import ChatService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class _ChatClock:
    def __init__(self) -> None:
        self.now = datetime(2026, 12, 16, 15, 0, 0, tzinfo=timezone.utc)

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
    )


def _setup_phase4c_app(tmp_path: Path):
    db_file = str(tmp_path / "phase4c_chat.db")
    clock = _ChatClock()

    core = SQLiteReferenceTicketRepository(db_file, allow_test_reference=True)
    phase1b_repo = SQLitePhase1BRepository(core)
    phase4a_repo = SQLitePhase4ARepository(core)
    phase4c_repo = SQLitePhase4CRepository(core)

    identity = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    identity.register_entity("cust-1", EntityType.ORDER, "ord-paid")
    identity.register_entity("cust-1", EntityType.ORDER, "ord-shipped")
    identity.register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-1")
    identity.register_entity("cust-1", EntityType.WALLET, "wallet-cust-1")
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

    orders.register_order(
        "cust-1",
        "ord-shipped",
        order_reference="#HT-SHIP",
        total_paid="499.00",
        remaining_refundable="499.00",
        lines=[{"line_id": "ln-2", "sku": "SKU-2", "qty": 1, "partner_id": "partner-1"}],
    )
    orders._orders[("cust-1", "ord-shipped")]["status"] = "SHIPPED"
    orders._orders[("cust-1", "ord-shipped")]["partner_id"] = "partner-1"

    orders.register_order(
        "cust-2",
        "ord-other",
        order_reference="#HT-OTHER",
        total_paid="250.00",
        remaining_refundable="250.00",
    )
    orders._orders[("cust-2", "ord-other")]["status"] = "PAID"
    orders._orders[("cust-2", "ord-other")]["partner_id"] = "partner-1"

    rewards = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    rewards.register_wallet("cust-1", balance="1200.00", currency="COINS")

    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-gen",
        policy_version_id="pol-gen-v1",
        version=1,
        rules={"auto": True},
        category_id="cat-general",
    )

    ticket_svc = TicketService(
        core,
        identity_provider=identity,
        policy_provider=policies,
    )
    kb_svc = KnowledgeBaseService(repo=phase4a_repo, clock=clock)
    chat_svc = ChatService(
        repo=phase4c_repo,
        ticket_service=ticket_svc,
        knowledge_service=kb_svc,
        identity_provider=identity,
        order_provider=orders,
        rewards_bridge=rewards,
        clock_fn=clock.iso,
    )

    actors: Dict[str, SupportPrincipal] = {
        "cust-1": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-1"),
        "cust-1-newepoch": _actor(SupportRole.CUSTOMER, "cust-1", epoch="ep-2"),
        "cust-2": _actor(SupportRole.CUSTOMER, "cust-2", epoch="ep-9"),
        "sup-1": _actor(SupportRole.SUPPORT_SUPERVISOR, "sup-1"),
        "tech-1": _actor(SupportRole.TECHNICAL_ADMIN, "tech-1"),
        "partner-1": _actor(SupportRole.PARTNER_AGENT, "partner-1-agent", "partner-1"),
    }

    async def resolve_principal(x_actor_id: str = Header(default="")) -> SupportPrincipal:
        if x_actor_id not in actors:
            raise HTTPException(status_code=401, detail="Authentication required")
        return actors[x_actor_id]

    router = create_support_router(
        ticket_svc,
        principal_dependency=resolve_principal,
        knowledge_service=kb_svc,
        chat_service=chat_svc,
    )
    app = FastAPI()
    app.include_router(router)
    assert phase1b_repo is not None
    return TestClient(app), clock, phase4c_repo


def _seed_admin_rules_and_kb(client: TestClient) -> Dict[str, Any]:
    sup = {"x-actor-id": "sup-1"}
    r_status = client.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers=sup,
        json={
            "rule_code": "R_ORDER_STATUS",
            "intent_id": "ORDER_STATUS",
            "locale_patterns": {
                "locales": ["en", "hi", "hinglish"],
                "phrases": ["where is my order", "mera order kahan hai", "mera order kahan aayega"],
                "keywords": ["order", "status", "kahan", "kab", "aayega"],
            },
            "allowed_handler": "order.status",
            "required_entity_type": "ORDER",
            "priority": 10,
        },
    )
    assert r_status.status_code == 200
    assert (
        client.post(
            f"/api/v1/support/admin/chat/intent-rules/{r_status.json()['id']}/publish",
            headers=sup,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    r_cancel = client.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers=sup,
        json={
            "rule_code": "R_ORDER_CANCEL",
            "intent_id": "ORDER_CANCEL",
            "locale_patterns": {
                "locales": ["en", "hi", "hinglish"],
                "phrases": ["cancel my order", "mera order cancel karna hai"],
                "keywords": ["cancel", "order", "karna"],
            },
            "allowed_handler": "order.cancel_request",
            "required_entity_type": "ORDER",
            "priority": 20,
        },
    )
    assert r_cancel.status_code == 200
    assert (
        client.post(
            f"/api/v1/support/admin/chat/intent-rules/{r_cancel.json()['id']}/publish",
            headers=sup,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    r_draft = client.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers=sup,
        json={
            "rule_code": "R_DRAFT_WALLET",
            "intent_id": "WALLET_DRAFT_ONLY",
            "locale_patterns": {"phrases": ["secret draft keyword"], "keywords": ["secret", "draft"]},
            "allowed_handler": "wallet.status",
            "priority": 1,
        },
    )
    assert r_draft.status_code == 200

    kb_pub = client.post(
        "/api/v1/support/admin/kb/articles",
        headers=sup,
        json={
            "slug": "wallet-coin-expiry",
            "title": "How Health Tribe wallet coins work",
            "body": "Coins expire after 90 days unless redeemed on eligible wellness orders.",
            "summary": "Wallet coins remain valid for 90 days.",
            "keywords": ["coins", "expire", "validity", "wallet"],
            "domain_category": "REWARDS",
            "audience": KnowledgeAudience.CUSTOMER.value,
        },
    )
    assert kb_pub.status_code == 201
    assert (
        client.post(
            f"/api/v1/support/admin/kb/articles/{kb_pub.json()['id']}/publish",
            headers=sup,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    kb_internal = client.post(
        "/api/v1/support/admin/kb/articles",
        headers=sup,
        json={
            "slug": "internal-fraud-coins-sop",
            "title": "Internal coin fraud playbook",
            "body": "Internal SOP for agent eyes only regarding coin expiry overrides.",
            "keywords": ["coins", "expire"],
            "audience": KnowledgeAudience.INTERNAL_AGENT.value,
        },
    )
    assert kb_internal.status_code == 201
    assert (
        client.post(
            f"/api/v1/support/admin/kb/articles/{kb_internal.json()['id']}/publish",
            headers=sup,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    flow_resp = client.post(
        "/api/v1/support/admin/chat/flows",
        headers=sup,
        json={
            "flow_code": "FLOW_DELIVERY_GUIDED",
            "name": "Guided Delivery Flow",
            "domain_category": "COMMERCE",
            "draft_graph": {
                "start_node": "ask_reason",
                "nodes": {
                    "ask_reason": {"type": "QUESTION", "required_fields": ["issue_reason"], "next": "done_step"},
                    "done_step": {"type": "HANDOFF"},
                },
            },
        },
    )
    assert flow_resp.status_code == 200
    flow_id = flow_resp.json()["id"]
    pub_flow = client.post(
        f"/api/v1/support/admin/chat/flows/{flow_id}/publish",
        headers=sup,
        json={"expected_row_version": 1},
    )
    assert pub_flow.status_code == 200
    return {"flow_id": flow_id, "draft_rule_id": r_draft.json()["id"]}


def test_phase4c_context_first_quick_actions_foreign_rejection_and_capabilities(tmp_path: Path) -> None:
    client, _clock, _repo = _setup_phase4c_app(tmp_path)
    _seed_admin_rules_and_kb(client)
    c1 = {"x-actor-id": "cust-1"}
    c2 = {"x-actor-id": "cust-2"}

    assert (
        client.post(
            "/api/v1/support/customer/chat/sessions",
            json={"idempotency_key": "unauth-1"},
        ).status_code
        == 401
    )

    foreign = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-other", "idempotency_key": "for-1"},
    )
    assert foreign.status_code == 404

    s_paid = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "paid-1"},
    )
    assert s_paid.status_code == 200
    paid_handlers = {qa["handler_id"]: qa for qa in s_paid.json()["session"]["quick_actions"]}
    assert "order.cancel_request" in paid_handlers
    assert paid_handlers["order.cancel_request"]["availability"] == "AVAILABLE"
    assert paid_handlers["order.partial_cancel_review"]["availability"] == "MANUAL_REVIEW_ONLY"

    s_ship = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-shipped", "idempotency_key": "ship-1"},
    )
    assert s_ship.status_code == 200
    ship_handlers = {qa["handler_id"] for qa in s_ship.json()["session"]["quick_actions"]}
    assert "order.cancel_request" not in ship_handlers
    assert "shipment.status" in ship_handlers

    s_diag = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "DIAGNOSTIC_BOOKING", "entry_entity_id": "diag-1", "idempotency_key": "diag-1"},
    )
    assert s_diag.status_code == 200
    assert s_diag.json()["session"]["validated_context"]["capability_state"] == "MANUAL_REVIEW_ONLY"

    s_home = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"idempotency_key": "home-1"},
    )
    assert s_home.status_code == 200
    assert s_home.json()["session"]["recent_suggestions"][0]["suggestion_only"] is True

    sid = s_paid.json()["session"]["id"]
    assert client.get(f"/api/v1/support/customer/chat/sessions/{sid}", headers=c2).status_code == 403


def test_phase4c_intents_negation_ambiguity_conflict_confirm_replay_and_safety(tmp_path: Path) -> None:
    client, clock, _repo = _setup_phase4c_app(tmp_path)
    seeded = _seed_admin_rules_and_kb(client)
    c1 = {"x-actor-id": "cust-1"}
    c1_new = {"x-actor-id": "cust-1-newepoch"}

    sess = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "s-intent-1"},
    ).json()["session"]
    sid = sess["id"]

    hi_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={
            "raw_text": "मेरा ऑर्डर कहाँ है?",
            "client_message_id": "cm-1",
            "locale": "hi",
            "ml_kit_candidates": {"detected_language": "hi", "candidate_tokens": ["order", "status"]},
        },
    )
    assert hi_msg.status_code == 200
    assert hi_msg.json()["bot_message"]["response_type"] == ChatMessageResponseType.SELF_SERVICE_STATUS.value
    assert hi_msg.json()["bot_message"]["structured_response"]["data"]["status"] == "PAID"

    hi_replay = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "मेरा ऑर्डर कहाँ है?", "client_message_id": "cm-1"},
    )
    assert hi_replay.status_code == 200
    assert hi_replay.json()["idempotent_replay"] is True

    conflict_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "Check ord-shipped instead", "client_message_id": "cm-2"},
    )
    assert conflict_msg.status_code == 200
    assert conflict_msg.json()["bot_message"]["structured_response"]["conflict_detected"] is True
    assert conflict_msg.json()["session"]["validated_context"]["entity_id"] == "ord-paid"

    neg_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "Mera order cancel mat karo", "client_message_id": "cm-3"},
    )
    assert neg_msg.status_code == 200
    assert neg_msg.json()["bot_message"]["response_type"] == ChatMessageResponseType.CLARIFICATION.value
    assert neg_msg.json()["session"]["pending_action"] is None

    ambig_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "Can I cancel the other order?", "client_message_id": "cm-4"},
    )
    assert ambig_msg.status_code == 200
    assert ambig_msg.json()["bot_message"]["response_type"] == ChatMessageResponseType.CLARIFICATION.value

    kb_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "When do coins expire?", "client_message_id": "cm-5"},
    )
    assert kb_msg.status_code == 200
    assert kb_msg.json()["bot_message"]["response_type"] == ChatMessageResponseType.KNOWLEDGE_HELP.value
    slugs = [a["slug"] for a in kb_msg.json()["bot_message"]["structured_response"]["kb_articles"]]
    assert "wallet-coin-expiry" in slugs
    assert "internal-fraud-coins-sop" not in slugs

    draft_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "secret draft keyword", "client_message_id": "cm-6"},
    )
    assert draft_msg.status_code == 200
    assert draft_msg.json()["bot_message"]["structured_response"]["intent"]["matched"] is False

    cancel_stage = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/messages",
        headers=c1,
        json={"raw_text": "Please cancel my order now", "client_message_id": "cm-7"},
    )
    assert cancel_stage.status_code == 200
    assert cancel_stage.json()["bot_message"]["response_type"] == ChatMessageResponseType.CONFIRMATION_REQUEST.value
    nonce = cancel_stage.json()["session"]["confirmation_state"]["confirmation_nonce"]

    assert (
        client.post(
            f"/api/v1/support/customer/chat/sessions/{sid}/confirm",
            headers=c1_new,
            json={"confirmation_nonce": nonce, "confirmed": True},
        ).status_code
        == 401
    )

    conf_ok = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid}/confirm",
        headers=c1,
        json={"confirmation_nonce": nonce, "confirmed": True},
    )
    assert conf_ok.status_code == 200
    assert conf_ok.json()["status"] == "CONFIRMED"
    assert conf_ok.json()["ticket_id"]

    assert (
        client.post(
            f"/api/v1/support/customer/chat/sessions/{sid}/confirm",
            headers=c1,
            json={"confirmation_nonce": nonce, "confirmed": True},
        ).status_code
        == 409
    )

    sess_exp = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "s-exp-1"},
    ).json()["session"]
    stage2 = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess_exp['id']}/messages",
        headers=c1,
        json={"raw_text": "Cancel my order", "client_message_id": "cm-exp"},
    ).json()
    nonce2 = stage2["session"]["confirmation_state"]["confirmation_nonce"]
    clock.now = clock.now + timedelta(minutes=15)
    assert (
        client.post(
            f"/api/v1/support/customer/chat/sessions/{sess_exp['id']}/confirm",
            headers=c1,
            json={"confirmation_nonce": nonce2, "confirmed": True},
        ).status_code
        == 422
    )

    sess_safe = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"idempotency_key": "s-safe-1"},
    ).json()["session"]
    safe_msg = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess_safe['id']}/messages",
        headers=c1,
        json={"raw_text": "I have food poisoning after eating this", "client_message_id": "cm-safe", "ml_kit_candidates": None},
    )
    assert safe_msg.status_code == 200
    assert safe_msg.json()["bot_message"]["response_type"] == ChatMessageResponseType.SAFETY_ESCALATION.value
    esc = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess_safe['id']}/escalate",
        headers=c1,
        json={"reason": "Food poisoning urgent help"},
    )
    assert esc.status_code == 200
    assert esc.json()["ticket"]["priority"] == Priority.P0.value
    assert esc.json()["ticket"]["severity"] == Severity.CRITICAL.value
    assert seeded is not None


def test_phase4c_flow_version_immutability_simulation_and_handoff_rbac(tmp_path: Path) -> None:
    client, _clock, repo = _setup_phase4c_app(tmp_path)
    seeded = _seed_admin_rules_and_kb(client)
    flow_id = seeded["flow_id"]
    c1 = {"x-actor-id": "cust-1"}
    sup = {"x-actor-id": "sup-1"}
    partner = {"x-actor-id": "partner-1"}

    s_flow = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"flow_id": flow_id, "idempotency_key": "flow-s-1"},
    )
    assert s_flow.status_code == 200
    sess = s_flow.json()["session"]
    assert sess["flow_version"] == 1
    assert sess["current_node_key"] == "ask_reason"

    upd_draft = client.patch(
        f"/api/v1/support/admin/chat/flows/{flow_id}/draft",
        headers=sup,
        json={
            "expected_row_version": 2,
            "draft_graph": {
                "start_node": "different_v2_start",
                "nodes": {"different_v2_start": {"type": "END"}},
            },
        },
    )
    assert upd_draft.status_code == 200
    pub2 = client.post(
        f"/api/v1/support/admin/chat/flows/{flow_id}/publish",
        headers=sup,
        json={"expected_row_version": 3},
    )
    assert pub2.status_code == 200
    assert pub2.json()["published_version"]["version"] == 2

    adv = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess['id']}/context",
        headers=c1,
        json={"collected_fields": {"issue_reason": "Damaged outer box"}},
    )
    assert adv.status_code == 200
    assert adv.json()["flow_version"] == 1
    assert adv.json()["current_node_key"] == "done_step"

    import asyncio
    before_handoffs = len(asyncio.run(repo.list_sessions_for_handoff()))
    sim = client.post(
        "/api/v1/support/admin/chat/simulate",
        headers=sup,
        json={"utterance": "secret draft keyword", "include_drafts": True, "flow_id": flow_id},
    )
    assert sim.status_code == 200
    assert sim.json()["side_effects_executed"] is False
    assert sim.json()["intent_match"]["intent_id"] == "WALLET_DRAFT_ONLY"
    after_handoffs = len(asyncio.run(repo.list_sessions_for_handoff()))
    assert before_handoffs == after_handoffs

    client.post(
        f"/api/v1/support/customer/chat/sessions/{sess['id']}/escalate",
        headers=c1,
        json={"reason": "Need agent assistance"},
    )
    assert client.get("/api/v1/support/admin/chat/handoffs", headers=sup).status_code == 200
    assert client.get("/api/v1/support/admin/chat/handoffs", headers=partner).status_code == 403


def test_product_discovery_read_only_no_ticket_and_p0_safety_precedence(tmp_path: Path) -> None:
    import asyncio

    client, _clock, repo = _setup_phase4c_app(tmp_path)
    sup = {"x-actor-id": "sup-1"}
    c1 = {"x-actor-id": "cust-1"}

    r_disc = client.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers=sup,
        json={
            "rule_code": "R_PRODUCT_DISCOVERY",
            "intent_id": "PRODUCT_DISCOVERY",
            "locale_patterns": {
                "locales": ["en", "hi", "hinglish"],
                "phrases": [
                    "looking for",
                    "show products",
                    "protein bar",
                    "available hai kya",
                    "product dikhao",
                ],
                "keywords": ["protein", "magnesium", "available", "price", "catalog", "shop"],
            },
            "allowed_handler": "marketplace.search",
            "required_entity_type": None,
            "priority": 15,
        },
    )
    assert r_disc.status_code == 200
    assert (
        client.post(
            f"/api/v1/support/admin/chat/intent-rules/{r_disc.json()['id']}/publish",
            headers=sup,
            json={"expected_row_version": 1},
        ).status_code
        == 200
    )

    sess = client.post(
        "/api/v1/support/customer/chat/sessions",
        headers=c1,
        json={"idempotency_key": "disc-s-1", "locale": "en"},
    ).json()["session"]

    m1 = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages",
        headers=c1,
        json={
            "raw_text": "Show me protein bar options",
            "client_message_id": "disc-m-1",
            "expected_row_version": sess["row_version"],
        },
    )
    assert m1.status_code == 200
    body1 = m1.json()
    assert body1["session"]["linked_ticket_id"] is None
    assert body1["session"]["status"] == "ACTIVE"
    sr1 = body1["bot_message"]["structured_response"]
    assert sr1["intent"]["intent_id"] == "PRODUCT_DISCOVERY"
    assert sr1["intent"]["allowed_handler"] == "marketplace.search"
    assert sr1["marketplace_search"]["route"] == "/api/commerce/products"
    assert sr1["marketplace_search"]["read_only"] is True
    assert sr1["marketplace_search"]["creates_ticket"] is False
    assert "protein" in sr1["marketplace_search"]["query"]

    # Medical query must NEVER return marketplace.search
    m_med = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages",
        headers=c1,
        json={
            "raw_text": "Which supplement available for diabetes cure?",
            "client_message_id": "disc-m-2",
            "expected_row_version": body1["session"]["row_version"],
        },
    )
    assert m_med.status_code == 200
    assert m_med.json()["bot_message"]["structured_response"].get("marketplace_search") is None

    # P0 safety complaint mentioning a product ALWAYS precedes discovery and creates durable P0 ticket
    m_safe = client.post(
        f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages",
        headers=c1,
        json={
            "raw_text": "Food poisoning after eating protein bar",
            "client_message_id": "disc-m-3",
            "expected_row_version": m_med.json()["session"]["row_version"],
        },
    )
    assert m_safe.status_code == 200
    sr_safe = m_safe.json()["bot_message"]["structured_response"]
    assert sr_safe["intent"]["safety_triggered"] is True
    assert sr_safe.get("marketplace_search") is None
    assert m_safe.json()["session"]["linked_ticket_id"] is not None
    assert asyncio.run(repo.list_pending_p0_escalations()) == []

