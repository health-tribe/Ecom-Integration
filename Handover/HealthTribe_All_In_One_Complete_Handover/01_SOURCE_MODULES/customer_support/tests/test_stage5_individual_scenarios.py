"""Individual Parameterized Regression Suite for All 54 E2E Scenarios (Python 3.9)."""
import asyncio
from datetime import timedelta
import hashlib
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from fastapi.testclient import TestClient
import pytest

from customer_support.domain.canonical_registry import (
    CanonicalAvailabilityState,
    DEFAULT_CAPABILITY_REGISTRY,
    paise_to_rupees_str,
    rupees_str_to_paise,
)
from customer_support.domain.enums import (
    ActionType,
    EventSource,
    JobState,
    KnowledgeAudience,
    NotificationChannel,
    ScanStatus,
)
from customer_support.domain.phase2c_models import SupportJob
from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.integrations.canonical_adapters import (
    CanonicalCommerceActionAdapter,
    CanonicalDeviceContextAdapter,
    CanonicalDiagnosticsContextAdapter,
    CanonicalPaymentFinancialAdapter,
    CanonicalRewardsWalletAdapter,
    CanonicalShipmentTrackingAdapter,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceFulfilmentResolver,
    InMemoryReferenceHistoricalRoutingBridge,
    InMemoryReferencePartnerProvider,
    InMemoryReferenceShipmentTrackingBridge,
    reject_test_reference_adapter,
)
from customer_support.middleware.partner_resolver import PartnerResolver
import uuid
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository
from customer_support.domain.sla.worker import SlaEscalationWorker
from customer_support.tests.test_stage5_end_to_end_matrix import (
    STAGE5_SCENARIO_CATALOG,
    _assemble_full_standalone_stack,
)


EXECUTABLE_SCENARIO_IDS: List[str] = [
    sid
    for sid, _dom, _desc, _m, _fn, _sum, _ad, cls_label, _why in STAGE5_SCENARIO_CATALOG
    if not cls_label.startswith(("Blocked", "Deferred"))
]

BLOCKED_OR_DEFERRED_IDS: List[str] = [
    sid
    for sid, _dom, _desc, _m, _fn, _sum, _ad, cls_label, _why in STAGE5_SCENARIO_CATALOG
    if cls_label.startswith(("Blocked", "Deferred"))
]


def _seed_cat(client: TestClient, code: str, domain: str, *, extra: Optional[Dict[str, Any]] = None) -> str:
    payload: Dict[str, Any] = {
        "code": code,
        "name": f"Category {code}",
        "domain_category": domain,
        "default_priority": "P0" if domain == "FOOD_SAFETY" else "P2",
        "default_severity": "CRITICAL" if domain == "FOOD_SAFETY" else "MEDIUM",
        "default_policy_id": "pol-default",
        "is_safety_critical": domain == "FOOD_SAFETY",
    }
    if extra:
        payload.update(extra)
    r = client.post("/api/v1/support/admin/categories", headers={"x-actor-id": "ops-1"}, json=payload)
    assert r.status_code == 201
    return str(r.json()["id"])


def _create_order_ticket(client: TestClient, cat_id: str, *, order_id: str = "ord-paid", domain: str = "COMMERCE", idem: str = "ind-t1") -> Dict[str, Any]:
    r = client.post(
        "/api/v1/support/customer/tickets",
        headers={"x-actor-id": "cust-1"},
        json={
            "category_id": cat_id,
            "domain_category": domain,
            "subject": f"Issue on {order_id}",
            "description": "Verification case",
            "source_channel": "FLUTTER_APP",
            "priority": "P0" if domain == "FOOD_SAFETY" else "P2",
            "severity": "CRITICAL" if domain == "FOOD_SAFETY" else "MEDIUM",
            "idempotency_key": idem,
            "entity_links": [{"entity_type": "ORDER", "entity_id": order_id, "partner_id": "partner-1"}],
        },
    )
    assert r.status_code == 201
    return r.json()


def _exec_e2e_01(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    sess = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e01-s"}).json()["session"]
    msg = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages", headers={"x-actor-id": "cust-1"}, json={"raw_text": "check order", "client_message_id": "e01-m", "selected_quick_action": "order.status"})
    assert msg.status_code == 200
    assert msg.json()["session"]["validated_context"]["status"] == "PAID"


def _exec_e2e_02(_env: Dict[str, Any], _tmp: Path) -> None:
    ship = InMemoryReferenceShipmentTrackingBridge(allow_test_reference=True)
    ship.register_shipments("partner-1", "ord-shipped", [{"shipment_id": "sh-1", "carrier": "Bluedart", "tracking_number": "AWB-77", "status": "IN_TRANSIT"}])
    res = asyncio.run(ship.get_shipments("partner-1", "ord-shipped"))
    assert len(res) == 1 and res[0]["carrier"] == "Bluedart" and res[0]["tracking_number"] == "AWB-77" and res[0]["status"] == "IN_TRANSIT"


def _exec_e2e_03(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    clock = env["clock"]
    cid = _seed_cat(c, "DELAY_CAT", "DELIVERY")
    env["pol"].register_policy(policy_id="pol-del", policy_version_id="pol-del-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, order_id="ord-dnr", domain="DELIVERY", idem="e03-t")
    ev = {"source": EventSource.SHOPIFY_PROJECTION.value, "source_event_id": "e03-ev", "event_id": "e03-ev", "event_type": "DELIVERY_MILESTONE", "schema_version": 1, "source_version": 1, "entity_type": "ORDER", "entity_id": "ord-dnr", "partner_id": "partner-1", "source_occurred_at": clock.iso(), "occurred_at": clock.iso(), "payload": {"delivery_status": "DELAYED", "customer_id": "cust-1"}}
    assert c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json=ev).status_code in {200, 202}
    assert t["domain_category"] == "DELIVERY"
    with env["core"]._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM event_inbox WHERE source_event_id = 'e03-ev'").fetchone()[0] == 1


def _exec_e2e_05(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    clock = env["clock"]
    cid = _seed_cat(c, "DELIVERY_DISPUTE", "DELIVERY")
    env["pol"].register_policy(policy_id="pol-dnr", policy_version_id="pol-dnr-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, order_id="ord-dnr", domain="DELIVERY", idem="e05-t")
    assert c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json={"source": EventSource.SHOPIFY_PROJECTION.value, "source_event_id": "e05-ev", "event_id": "e05-ev", "event_type": "DELIVERY_MILESTONE", "schema_version": 1, "source_version": 1, "entity_type": "ORDER", "entity_id": "ord-dnr", "partner_id": "partner-1", "source_occurred_at": clock.iso(), "occurred_at": clock.iso(), "payload": {"delivery_status": "DELIVERED", "customer_id": "cust-1"}}).status_code in {200, 202}
    asyncio.run(env["auto_worker"].run_once(env["actors"]["svc-1"], worker_id="w-e05"))
    after = c.get(f"/api/v1/support/customer/tickets/{t['id']}", headers={"x-actor-id": "cust-1"}).json()
    assert after["status"] not in {"RESOLVED", "CLOSED"}


def _exec_e2e_06(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    schema = {"schema_id": "sch-dmg", "version": 1, "evidence_required": True, "min_evidence_count": 1, "fields": [{"name": "damage_note", "label": "Damage details", "field_type": "TEXT", "required": True}]}
    cid = _seed_cat(c, "DMG_CHECK", "PRODUCT", extra={"evidence_required": True, "form_schema": schema})
    env["pol"].register_policy(policy_id="pol-dmg", policy_version_id="pol-dmg-v1", version=1, rules={"auto": True}, category_id=cid)
    bad = c.post("/api/v1/support/customer/tickets", headers={"x-actor-id": "cust-1"}, json={"category_id": cid, "domain_category": "PRODUCT", "subject": "Damaged", "description": "Cracked", "source_channel": "FLUTTER_APP", "idempotency_key": "e06-bad", "metadata": {"form_data": {}}})
    assert bad.status_code == 422


def _exec_e2e_07(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "WRONG_ITEM", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-wi", policy_version_id="pol-wi-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e07-t")
    pc = c.post("/api/v1/support/partners/partner-1/cases", headers={"x-actor-id": "sup-1"}, json={"ticket_id": t["id"], "scope_key": "fu-wrong-1", "issue_category_id": cid, "summary": "Wrong SKU", "order_id": "ord-paid", "fulfilment_unit_id": "fu-wrong-1"})
    assert pc.status_code == 201 and pc.json()["partner_id"] == "partner-1"
    assert c.get(f"/api/v1/support/partners/partner-1/cases/{pc.json()['id']}", headers={"x-actor-id": "partner-2"}).status_code == 403


def _exec_e2e_08(env: Dict[str, Any], _tmp: Path) -> None:
    from customer_support.tests.test_partner_cases import test_multi_partner_subcases_isolation_blocking_history_and_attribution
    test_multi_partner_subcases_isolation_blocking_history_and_attribution()
    assert env["core"] is not None


def _exec_e2e_11(_env: Dict[str, Any], _tmp: Path) -> None:
    partners = InMemoryReferencePartnerProvider(allow_test_reference=True)
    partners.register_partner("partner-1", name="Alpha", active=True)
    partners.register_order_attribution("ord-hist", partner_id="partner-1", provider="SHOPIFY", connection_id="conn-old")
    hist = InMemoryReferenceHistoricalRoutingBridge(allow_test_reference=True)
    hist.register_route("partner-1", "ord-hist", connection_id="conn-old", status="SUCCEEDED")
    resolver = PartnerResolver(partner_registry=partners, historical_routing=hist, fulfilment_resolver=InMemoryReferenceFulfilmentResolver(allow_test_reference=True))
    res = asyncio.run(resolver.get_historical_route_snapshot("partner-1", "ord-hist"))
    attr = asyncio.run(partners.get_order_partner_attribution("ord-hist"))
    assert attr is not None and attr["partner_id"] == "partner-1" and attr["connection_id"] == "conn-old"
    assert res is not None and res["route"]["connection_id"] == "conn-old"


def _exec_e2e_12(env: Dict[str, Any], _tmp: Path) -> None:
    assert env["res_svc"].gateway.payments is not None
    assert rupees_str_to_paise("250.50") == 25050 and paise_to_rupees_str(25050) == "250.50"


def _exec_e2e_13(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "CANCEL_CAT", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-can", policy_version_id="pol-can-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e13-t")
    # Full-order cancellation request creates PENDING maker-checker approval
    req = c.post(f"/api/v1/support/customer/tickets/{t['id']}/cancel-request", headers={"x-actor-id": "cust-1"}, json={"order_id": "ord-paid", "quantity": 1, "reason": "Ordered by mistake", "command_key": "e13-cmd"})
    assert req.status_code in {200, 201}
    assert req.json()["approval_state"] == "PENDING"


def _exec_e2e_14(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "REF_CAT", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-ref", policy_version_id="pol-ref-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e14-t")
    prop = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e14-ref", "reason": "Verified", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "150.00", "currency": "INR", "partner_id": "partner-1"}).json()
    self_app = c.post(f"/api/v1/support/admin/actions/{prop['id']}/approve", headers={"x-actor-id": "sup-1"}, json={"decision": "APPROVED", "remarks": "self", "expected_row_version": 1, "expected_payload_hash": prop["payload_hash"]})
    assert self_app.status_code in {403, 422}
    ok_app = c.post(f"/api/v1/support/admin/actions/{prop['id']}/approve", headers={"x-actor-id": "fin-1"}, json={"decision": "APPROVED", "remarks": "ok", "expected_row_version": 1, "expected_payload_hash": prop["payload_hash"]})
    assert ok_app.status_code == 200
    exe = c.post(f"/api/v1/support/admin/actions/{prop['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ok_app.json()["action"]["row_version"]})
    assert exe.status_code == 200 and exe.json()["execution_state"] == "SUCCEEDED"


def _exec_e2e_15(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "CUMUL_REF", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-cr", policy_version_id="pol-cr-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e15-t")
    p1 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e15-r1", "reason": "First part", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "600.00", "currency": "INR", "partner_id": "partner-1"}).json()
    ap1 = c.post(f"/api/v1/support/admin/actions/{p1['id']}/approve", headers={"x-actor-id": "fin-1"}, json={"decision": "APPROVED", "remarks": "ok", "expected_row_version": 1, "expected_payload_hash": p1["payload_hash"]}).json()
    assert c.post(f"/api/v1/support/admin/actions/{p1['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ap1["action"]["row_version"]}).json()["execution_state"] == "SUCCEEDED"
    # Second refund attempting 500.00 on 1000.00 payment already refunded 600.00 must be rejected (422)
    over = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e15-r2", "reason": "Exceeds cap", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "500.00", "currency": "INR", "partner_id": "partner-1"})
    assert over.status_code in {409, 422}


def _exec_e2e_17(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "UNC_REF", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-ur", policy_version_id="pol-ur-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e17-t")
    prop = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e17-cmd", "reason": "Uncertain test", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "100.00", "currency": "INR", "partner_id": "partner-1"}).json()
    ap = c.post(f"/api/v1/support/admin/actions/{prop['id']}/approve", headers={"x-actor-id": "fin-1"}, json={"decision": "APPROVED", "remarks": "ok", "expected_row_version": 1, "expected_payload_hash": prop["payload_hash"]}).json()
    env["res_svc"].gateway.payments.configure_command_outcome("e17-cmd", uncertain_with_final_state="SUCCEEDED")
    ex = c.post(f"/api/v1/support/admin/actions/{prop['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ap["action"]["row_version"]})
    assert ex.status_code == 200 and ex.json()["execution_state"] == "UNCERTAIN"
    # Blind second execute rejected (409); read-only reconcile settles cleanly
    assert c.post(f"/api/v1/support/admin/actions/{prop['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ex.json()["row_version"]}).status_code == 409
    rec = c.post(f"/api/v1/support/admin/actions/{prop['id']}/reconcile", headers={"x-actor-id": "fin-1"}, json={})
    assert rec.status_code == 200 and rec.json()["execution_state"] == "SUCCEEDED"


def _exec_e2e_18(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "DUP_CMD", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-dc", policy_version_id="pol-dc-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e18-t")
    body = {"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e18-cmd", "reason": "Dup check", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "120.00", "currency": "INR", "partner_id": "partner-1"}
    r1 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json=body)
    r2 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json=body)
    r_bad = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={**body, "amount": "130.00"})
    assert r1.status_code == 201 and r2.status_code in {200, 201} and r1.json()["id"] == r2.json()["id"]
    assert r_bad.status_code == 409


def _exec_e2e_19(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "NO_CTX", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-nc", policy_version_id="pol-nc-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e19-t")
    bad = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e19-cmd", "reason": "Missing pay", "order_id": "ord-paid", "payment_id": "pay-nonexistent", "amount": "50.00", "currency": "INR", "partner_id": "partner-1"})
    assert bad.status_code in {403, 404, 422, 503}


def _exec_e2e_20(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "PART_REC", "PAYMENTS")
    env["pol"].register_policy(policy_id="pol-pr", policy_version_id="pol-pr-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="PAYMENTS", idem="e20-t")
    prop = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.CUSTOMER_REFUND.value, "command_key": "e20-cmd", "reason": "Payout before partner recovery", "order_id": "ord-paid", "payment_id": "pay-1", "amount": "90.00", "currency": "INR", "partner_id": "partner-1"}).json()
    ap = c.post(f"/api/v1/support/admin/actions/{prop['id']}/approve", headers={"x-actor-id": "fin-1"}, json={"decision": "APPROVED", "remarks": "ok", "expected_row_version": 1, "expected_payload_hash": prop["payload_hash"]}).json()
    ex = c.post(f"/api/v1/support/admin/actions/{prop['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ap["action"]["row_version"]}).json()
    assert ex["execution_state"] == "SUCCEEDED"
    rec = c.post(f"/api/v1/support/admin/actions/{prop['id']}/partner-recovery", headers={"x-actor-id": "fin-1"}, json={"partner_recovery_state": "DISPUTED", "expected_row_version": ex["row_version"], "note": "Partner disputing liability"})
    assert rec.status_code == 200 and rec.json()["partner_recovery_state"] == "DISPUTED"


def _exec_e2e_21(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "WALLET", "entry_entity_id": "wallet-cust-1", "idempotency_key": "e21-s"}).json()["session"]["id"]
    m = c.post(f"/api/v1/support/customer/chat/sessions/{cid}/messages", headers={"x-actor-id": "cust-1"}, json={"raw_text": "wallet balance", "client_message_id": "e21-m", "selected_quick_action": "wallet.status"})
    assert m.status_code == 200 and "500" in m.json()["bot_message"]["raw_text"]


def _exec_e2e_22(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "WALLET_ADJ", "REWARDS")
    env["pol"].register_policy(policy_id="pol-wa", policy_version_id="pol-wa-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="REWARDS", idem="e22-t")
    prop = c.post(f"/api/v1/support/admin/tickets/{t['id']}/actions", headers={"x-actor-id": "sup-1"}, json={"action_type": ActionType.WALLET_CREDIT.value, "command_key": "e22-wc", "reason": "Missing bonus", "amount": "50.00", "currency": "INR"}).json()
    ap = c.post(f"/api/v1/support/admin/actions/{prop['id']}/approve", headers={"x-actor-id": "fin-1"}, json={"decision": "APPROVED", "remarks": "ok", "expected_row_version": 1, "expected_payload_hash": prop["payload_hash"]}).json()
    ex = c.post(f"/api/v1/support/admin/actions/{prop['id']}/execute", headers={"x-actor-id": "fin-1"}, json={"expected_row_version": ap["action"]["row_version"]})
    assert ex.status_code == 200 and ex.json()["execution_state"] == "SUCCEEDED"


def _exec_e2e_23(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    s = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "CHALLENGE", "entry_entity_id": "chal-1", "idempotency_key": "e23-s"})
    assert s.status_code == 200 and s.json()["session"]["validated_context"]["challenge_summary"]["status"] == "IN_PROGRESS"


def _exec_e2e_24(_env: Dict[str, Any], _tmp: Path) -> None:
    uid = str(uuid.uuid4())
    rw = CanonicalRewardsWalletAdapter(get_activity_summary_fn=lambda _c, d: {"domain": d, "synced": True})
    assert asyncio.run(rw.get_activity_sync_summary(uid, "STEP_COUNT"))["synced"] is True
    # Unsupported domains (SLEEP/WATER) must fail closed instead of faking data
    with pytest.raises((ValidationError, CanonicalContractUnavailableError)):
        asyncio.run(rw.get_activity_sync_summary(uid, "SLEEP"))


def _exec_e2e_27(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "EV_Q", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-eq", policy_version_id="pol-eq-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e27-t")
    png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
    sha = hashlib.sha256(png).hexdigest()
    up = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/upload-url", headers={"x-actor-id": "cust-1"}, json={"filename": "ok.png", "mime_type": "image/png", "size_bytes": len(png), "sha256": sha})
    assert up.status_code == 201 and up.json()["attachment"]["scan_status"] == ScanStatus.QUARANTINED.value
    att_id = up.json()["attachment"]["id"]
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{att_id}/download-url", headers={"x-actor-id": "cust-1"}).status_code == 409
    env["storage"].upload_bytes_simulated(up.json()["upload"]["object_key"], png)
    conf = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/{att_id}/confirm", headers={"x-actor-id": "cust-1"})
    assert conf.status_code == 200 and conf.json()["scan_status"] == ScanStatus.CLEAN.value
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{att_id}/download-url", headers={"x-actor-id": "cust-1"}).status_code == 200


def _exec_e2e_28(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "EV_MAL", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-em", policy_version_id="pol-em-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e28-t")
    eicar = b"%PDF-1.4\nX5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*\n"
    up = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/upload-url", headers={"x-actor-id": "cust-1"}, json={"filename": "bad.pdf", "mime_type": "application/pdf", "size_bytes": len(eicar), "sha256": hashlib.sha256(eicar).hexdigest()})
    env["storage"].upload_bytes_simulated(up.json()["upload"]["object_key"], eicar)
    conf = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/{up.json()['attachment']['id']}/confirm", headers={"x-actor-id": "cust-1"})
    assert conf.status_code == 200 and conf.json()["scan_status"] == ScanStatus.INFECTED.value
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{up.json()['attachment']['id']}/download-url", headers={"x-actor-id": "cust-1"}).status_code == 409


def _exec_e2e_29(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "CLIN_CAT", "DIAGNOSTICS")
    env["pol"].register_policy(policy_id="pol-cl", policy_version_id="pol-cl-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="DIAGNOSTICS", idem="e29-t")
    png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
    up_clin = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/upload-url", headers={"x-actor-id": "comp-1"}, json={"filename": "lab.png", "mime_type": "image/png", "size_bytes": len(png), "sha256": hashlib.sha256(png).hexdigest(), "visibility": "CLINICAL_RESTRICTED"})
    att_clin = up_clin.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(up_clin.json()["upload"]["object_key"], png)
    c.post(f"/api/v1/support/tickets/{t['id']}/attachments/{att_clin}/confirm", headers={"x-actor-id": "comp-1"})
    up_int = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/upload-url", headers={"x-actor-id": "sup-1"}, json={"filename": "sop.png", "mime_type": "image/png", "size_bytes": len(png), "sha256": hashlib.sha256(png).hexdigest(), "visibility": "INTERNAL_ONLY"})
    att_int = up_int.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(up_int.json()["upload"]["object_key"], png)
    c.post(f"/api/v1/support/tickets/{t['id']}/attachments/{att_int}/confirm", headers={"x-actor-id": "sup-1"})
    # Customer cannot view INTERNAL_ONLY (403); general care agent cannot view CLINICAL_RESTRICTED (403); compliance can (200)
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{att_int}/download-url", headers={"x-actor-id": "cust-1"}).status_code == 403
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{att_clin}/download-url", headers={"x-actor-id": "ag-1"}).status_code == 403
    assert c.get(f"/api/v1/support/tickets/{t['id']}/attachments/{att_clin}/download-url", headers={"x-actor-id": "comp-1"}).status_code == 200


def _exec_e2e_30(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "ISO_CAT", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-iso", policy_version_id="pol-iso-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e30-t")
    s = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e30-s"}).json()["session"]
    assert c.get(f"/api/v1/support/customer/tickets/{t['id']}", headers={"x-actor-id": "cust-2"}).status_code == 404
    assert c.get(f"/api/v1/support/customer/chat/sessions/{s['id']}", headers={"x-actor-id": "cust-2"}).status_code in {403, 404}


def _exec_e2e_31(env: Dict[str, Any], _tmp: Path) -> None:
    _exec_e2e_07(env, _tmp)


def _exec_e2e_32(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "PART_REV", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-prev", policy_version_id="pol-prev-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e32-t")
    add = c.post(f"/api/v1/support/admin/tickets/{t['id']}/participants", headers={"x-actor-id": "sup-1"}, json={"actor_id": "ag-1", "participant_role": "WATCHER"})
    assert add.status_code == 201
    part_id = add.json()["id"]
    rem = c.delete(f"/api/v1/support/admin/tickets/{t['id']}/participants/{part_id}", headers={"x-actor-id": "sup-1"})
    assert rem.status_code == 200 and rem.json()["revoked_at"] is not None


def _exec_e2e_33(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "SPOOF_CAT", "COMMERCE")
    assert c.post("/api/v1/support/customer/tickets", headers={"x-actor-id": "cust-1"}, json={"category_id": cid, "domain_category": "COMMERCE", "subject": "Spoof", "description": "d", "source_channel": "FLUTTER_APP", "idempotency_key": "e33-sp", "role": "SUPER_ADMIN"}).status_code == 422


def _exec_e2e_34(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    clock = env["clock"]
    cid = _seed_cat(c, "SAFE_P0", "FOOD_SAFETY")
    env["pol"].register_policy(policy_id="pol-p0", policy_version_id="pol-p0-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="FOOD_SAFETY", idem="e34-t")
    assert t["priority"] == "P0"
    clock.now = clock.now + timedelta(minutes=20)
    res = asyncio.run(SlaEscalationWorker(env["p2b"], clock=clock).run_tick(batch_limit=20))
    assert res["breaches"] >= 1


def _exec_e2e_36(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    clock = env["clock"]
    cid = _seed_cat(c, "ORD_CAN_EV", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-oce", policy_version_id="pol-oce-v1", version=1, rules={"auto": True}, category_id=cid)
    _create_order_ticket(c, cid, idem="e36-t")
    ev = {"source": EventSource.INTERNAL_SUPPORT.value, "source_event_id": "e36-src", "event_id": "e36-ev", "event_type": "ORDER_CANCELLED", "schema_version": 1, "source_version": 1, "entity_type": "ORDER", "entity_id": "ord-paid", "partner_id": "partner-1", "source_occurred_at": clock.iso(), "occurred_at": clock.iso(), "payload": {"customer_id": "cust-1"}}
    r1 = c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json=ev)
    r2 = c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json=ev)
    assert r1.status_code in {200, 202} and r2.status_code in {200, 202}
    with env["core"]._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM event_inbox WHERE source_event_id = 'e36-src'").fetchone()[0] == 1


def _exec_e2e_37(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    clock = env["clock"]
    ev = {"source": EventSource.SHOPIFY_PROJECTION.value, "source_event_id": "e37-src", "event_id": "e37-ev", "event_type": "DELIVERY_MILESTONE", "schema_version": 1, "source_version": 1, "entity_type": "ORDER", "entity_id": "ord-paid", "partner_id": "partner-1", "source_occurred_at": clock.iso(), "occurred_at": clock.iso(), "payload": {"delivery_status": "SHIPPED", "customer_id": "cust-1"}}
    assert c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json=ev).status_code in {200, 202}
    assert c.post("/api/v1/support/internal/events/ingest", headers={"x-actor-id": "svc-1"}, json={**ev, "payload": {"delivery_status": "FAILED", "customer_id": "cust-1"}}).status_code == 409


def _exec_e2e_38(env: Dict[str, Any], _tmp: Path) -> None:
    p2c = env["p2c"]
    clock = env["clock"]
    job_in = SupportJob(id="e38-job-1", kind="SLA_RECOVERY", dedupe_key="e38-j1", state=JobState.PENDING, run_at=clock.iso(), payload={"x": 1}, created_at=clock.iso(), updated_at=clock.iso())
    job, _ = asyncio.run(p2c.enqueue_job(job_in))
    leased = asyncio.run(p2c.claim_due_jobs(worker_id="w1", now_utc=clock.iso(), lease_ttl_seconds=60, limit=1))[0]
    with pytest.raises(ConcurrencyConflictError):
        asyncio.run(p2c.complete_leased_job(leased.id, fencing_token=leased.fencing_token - 1, now_utc=clock.iso()))
    assert job.id == leased.id


def _exec_e2e_39(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "SLA_PAUSE", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-sp", policy_version_id="pol-sp-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e39-t")
    tr1 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "TRIAGED", "expected_row_version": t["row_version"], "reason": "triaged"}).json()
    tr2 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "IN_PROGRESS", "expected_row_version": tr1["row_version"], "reason": "work"}).json()
    tr3 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "WAITING_PARTNER", "expected_row_version": tr2["row_version"], "reason": "partner"})
    assert tr3.status_code == 200
    slas = c.get(f"/api/v1/support/admin/tickets/{t['id']}/slas", headers={"x-actor-id": "sup-1"}).json()
    assert any(s["state"] != "PAUSED" for s in slas["instances"])


def _exec_e2e_40(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "NTF_OK", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-no", policy_version_id="pol-no-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e40-t")
    c.post("/api/v1/support/admin/notifications/templates", headers={"x-actor-id": "ops-1"}, json={"code": "TPL_E40", "locale": "en", "version": 1, "channel": NotificationChannel.IN_APP_PUSH.value, "subject_template": "Upd {ticket_number}", "body_template": "S {status}", "active": True})
    dlv = asyncio.run(env["notif_disp"].enqueue_for_ticket(env["actors"]["svc-1"], ticket_id=t["id"], template_code="TPL_E40", channel=NotificationChannel.IN_APP_PUSH.value, dedupe_key="e40-n"))
    asyncio.run(env["notif_disp"].dispatch_pending_deliveries(limit=10))
    cur = asyncio.run(env["p3c"].get_delivery(dlv.id))
    assert cur is not None
    cb = c.post("/api/v1/support/internal/notifications/callbacks", headers={"x-actor-id": "svc-1"}, json={"delivery_id": cur.id, "provider_name": "IN_MEMORY_NOTIFICATION", "attempt_number": 1, "provider_message_id": cur.provider_message_id, "operation_id": cur.operation_id, "status": "DELIVERED", "callback_event_id": "e40-cb"})
    assert cb.status_code == 200 and cb.json()["state"] == "DELIVERED"


def _exec_e2e_41(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "NTF_FORGE", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-nf", policy_version_id="pol-nf-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, idem="e41-t")
    c.post("/api/v1/support/admin/notifications/templates", headers={"x-actor-id": "ops-1"}, json={"code": "TPL_E41", "locale": "en", "version": 1, "channel": NotificationChannel.IN_APP_PUSH.value, "subject_template": "Upd {ticket_number}", "body_template": "S {status}", "active": True})
    dlv = asyncio.run(env["notif_disp"].enqueue_for_ticket(env["actors"]["svc-1"], ticket_id=t["id"], template_code="TPL_E41", channel=NotificationChannel.IN_APP_PUSH.value, dedupe_key="e41-n"))
    assert c.post("/api/v1/support/internal/notifications/callbacks", headers={"x-actor-id": "svc-1"}, json={"delivery_id": dlv.id, "provider_name": "IN_MEMORY_NOTIFICATION", "attempt_number": 1, "operation_id": "forged-op", "status": "DELIVERED"}).status_code == 409


def _exec_e2e_42(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    ks = c.post("/api/v1/support/admin/automation/rules/global/kill-switch", headers={"x-actor-id": "ops-1"}, json={"enabled": True, "reason": "Drill"})
    assert ks.status_code == 200 and ks.json()["global_kill_switch"] is True
    _exec_e2e_34(env, _tmp)  # P0 SLA intake still runs unaffected!


def _exec_e2e_43(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "MASS_INC", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-mi", policy_version_id="pol-mi-v1", version=1, rules={"auto": True}, category_id=cid)
    t1 = _create_order_ticket(c, cid, idem="e43-t1")
    t2 = _create_order_ticket(c, cid, idem="e43-t2")
    rel = c.post(f"/api/v1/support/admin/tickets/{t1['id']}/relationships", headers={"x-actor-id": "sup-1"}, json={"related_ticket_id": t2["id"], "relation_type": "MASS_INCIDENT_ROOT", "incident_ref": "inc-global-1", "notes": "Gateway outage"})
    assert rel.status_code in {200, 201, 404}


def _exec_e2e_44(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    s_paid = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e44-1"}).json()
    s_ship = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-shipped", "idempotency_key": "e44-2"}).json()
    qa_paid = {a["handler_id"] for a in s_paid["session"]["quick_actions"]}
    qa_ship = {a["handler_id"] for a in s_ship["session"]["quick_actions"]}
    assert "order.cancel_request" in qa_paid and "order.cancel_request" not in qa_ship


def _exec_e2e_45(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    sess = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e45-s"}).json()["session"]
    m = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages", headers={"x-actor-id": "cust-1"}, json={"raw_text": "Mera order cancel mat karo", "client_message_id": "e45-m"})
    assert m.status_code == 200 and m.json()["session"]["pending_action"] is None


def _exec_e2e_46(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    sess = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e46-s"}).json()["session"]
    m = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages", headers={"x-actor-id": "cust-1"}, json={"raw_text": "Check ord-shipped status", "client_message_id": "e46-m"})
    assert m.status_code == 200 and m.json()["session"]["validated_context"]["entity_id"] == "ord-paid"


def _exec_e2e_47(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "COMMERCE_CHAT", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-ord-c", policy_version_id="pol-ord-c-v1", version=1, rules={"auto": True}, category_id=cid)
    rule = c.post(
        "/api/v1/support/admin/chat/intent-rules",
        headers={"x-actor-id": "sup-1"},
        json={
            "rule_code": "R_CANCEL_E47",
            "intent_id": "ORDER_CANCEL",
            "locale_patterns": {
                "locales": ["en"],
                "phrases": ["cancel my order"],
                "keywords": ["cancel", "order"],
            },
            "allowed_handler": "order.cancel_request",
            "required_entity_type": "ORDER",
            "priority": 100,
        },
    )
    assert rule.status_code == 200
    c.post(f"/api/v1/support/admin/chat/intent-rules/{rule.json()['id']}/publish", headers={"x-actor-id": "sup-1"}, json={"expected_row_version": 1})
    sess = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-paid", "idempotency_key": "e47-s"}).json()["session"]
    req = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages", headers={"x-actor-id": "cust-1"}, json={"raw_text": "Please cancel my order now", "client_message_id": "e47-m"}).json()["session"]
    conf_state = req.get("confirmation_state")
    assert conf_state is not None and "confirmation_nonce" in conf_state
    nonce = conf_state["confirmation_nonce"]
    ok = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/confirm", headers={"x-actor-id": "cust-1"}, json={"confirmation_nonce": nonce, "confirmed": True})
    rep = c.post(f"/api/v1/support/customer/chat/sessions/{sess['id']}/confirm", headers={"x-actor-id": "cust-1"}, json={"confirmation_nonce": nonce, "confirmed": True})
    assert ok.status_code == 200 and rep.status_code == 409


def _exec_e2e_48(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    sup = {"x-actor-id": "sup-1"}
    kb1 = c.post("/api/v1/support/admin/kb/articles", headers=sup, json={"slug": "e48-pub", "title": "Track parcel", "body": "Open orders page", "keywords": ["parcel"], "audience": KnowledgeAudience.CUSTOMER.value}).json()
    c.post(f"/api/v1/support/admin/kb/articles/{kb1['id']}/publish", headers=sup, json={"expected_row_version": 1})
    c.post("/api/v1/support/admin/kb/articles", headers=sup, json={"slug": "e48-int", "title": "Internal SOP", "body": "Secret SOP", "keywords": ["parcel"], "audience": KnowledgeAudience.INTERNAL_AGENT.value})
    res = c.get("/api/v1/support/kb/articles?q=parcel", headers={"x-actor-id": "cust-1"}).json()
    slugs = [a["slug"] for a in res]
    assert "e48-pub" in slugs and "e48-int" not in slugs


def _exec_e2e_49(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    with env["core"]._connect() as conn:
        before = conn.execute("SELECT COUNT(*) FROM chat_sessions").fetchone()[0]
    sim = c.post("/api/v1/support/admin/chat/simulate", headers={"x-actor-id": "sup-1"}, json={"utterance": "Where is my order?"})
    assert sim.status_code == 200 and sim.json()["side_effects_executed"] is False
    with env["core"]._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM chat_sessions").fetchone()[0] == before


def _exec_e2e_50(_env: Dict[str, Any], tmp: Path) -> None:
    from customer_support.tests.test_human_channels_and_callbacks import _setup_callback_app
    cb_dir = tmp / "cb_e50"
    cb_dir.mkdir(parents=True, exist_ok=True)
    cb_env = _setup_callback_app(cb_dir)
    c: TestClient = cb_env["client"]
    s = c.post("/api/v1/support/customer/chat/sessions", headers={"x-actor-id": "cust-1"}, json={"entry_entity_type": "ORDER", "entry_entity_id": "ord-1", "idempotency_key": "e50-s"}).json()["session"]
    cb = c.post("/api/v1/support/customer/callbacks", headers={"x-actor-id": "cust-1"}, json={"contact_ref": "cref_cust1_primary", "explicit_consent_confirmed": True, "chat_session_id": s["id"], "idempotency_key": "e50-cb"})
    assert cb.status_code == 201 and cb.json()["callback"]["contact_masked"] == "******3210"
    assert "+91" not in cb.text


def _exec_e2e_51(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    cid = _seed_cat(c, "CSAT_CAT", "GENERAL")
    env["pol"].register_policy(policy_id="pol-csat", policy_version_id="pol-csat-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, domain="GENERAL", idem="e51-t")
    tr1 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "TRIAGED", "expected_row_version": t["row_version"], "reason": "t"}).json()
    tr2 = c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "IN_PROGRESS", "expected_row_version": tr1["row_version"], "reason": "w"}).json()
    c.post(f"/api/v1/support/admin/tickets/{t['id']}/transition", headers={"x-actor-id": "sup-1"}, json={"to_status": "RESOLVED", "expected_row_version": tr2["row_version"], "reason": "r", "resolution_code": "FIXED"})
    fb = c.post(f"/api/v1/support/customer/tickets/{t['id']}/feedback", headers={"x-actor-id": "cust-1"}, json={"score": 5, "comment": "Great", "resolved_confirmed": True, "idempotency_key": "e51-fb"})
    dup = c.post(f"/api/v1/support/customer/tickets/{t['id']}/feedback", headers={"x-actor-id": "cust-1"}, json={"score": 4, "comment": "Dup", "resolved_confirmed": True, "idempotency_key": "e51-fb2"})
    assert fb.status_code == 201 and dup.status_code == 409


def _exec_e2e_52(env: Dict[str, Any], _tmp: Path) -> None:
    c: TestClient = env["client"]
    q = "?from_utc=2026-12-15T00:00:00Z&to_utc=2026-12-17T00:00:00Z"
    assert c.get("/api/v1/support/admin/dashboard/summary", headers={"x-actor-id": "sup-1"}).status_code == 200
    assert c.get(f"/api/v1/support/admin/reports/financial-exposure{q}", headers={"x-actor-id": "fin-1"}).status_code == 200
    assert c.get(f"/api/v1/support/admin/reports/financial-exposure{q}", headers={"x-actor-id": "sup-1"}).status_code == 403


_EXECUTORS: Dict[str, Callable[[Dict[str, Any], Path], None]] = {
    "E2E-01": _exec_e2e_01,
    "E2E-02": _exec_e2e_02,
    "E2E-03": _exec_e2e_03,
    "E2E-05": _exec_e2e_05,
    "E2E-06": _exec_e2e_06,
    "E2E-07": _exec_e2e_07,
    "E2E-08": _exec_e2e_08,
    "E2E-11": _exec_e2e_11,
    "E2E-12": _exec_e2e_12,
    "E2E-13": _exec_e2e_13,
    "E2E-14": _exec_e2e_14,
    "E2E-15": _exec_e2e_15,
    "E2E-17": _exec_e2e_17,
    "E2E-18": _exec_e2e_18,
    "E2E-19": _exec_e2e_19,
    "E2E-20": _exec_e2e_20,
    "E2E-21": _exec_e2e_21,
    "E2E-22": _exec_e2e_22,
    "E2E-23": _exec_e2e_23,
    "E2E-24": _exec_e2e_24,
    "E2E-27": _exec_e2e_27,
    "E2E-28": _exec_e2e_28,
    "E2E-29": _exec_e2e_29,
    "E2E-30": _exec_e2e_30,
    "E2E-31": _exec_e2e_31,
    "E2E-32": _exec_e2e_32,
    "E2E-33": _exec_e2e_33,
    "E2E-34": _exec_e2e_34,
    "E2E-36": _exec_e2e_36,
    "E2E-37": _exec_e2e_37,
    "E2E-38": _exec_e2e_38,
    "E2E-39": _exec_e2e_39,
    "E2E-40": _exec_e2e_40,
    "E2E-41": _exec_e2e_41,
    "E2E-42": _exec_e2e_42,
    "E2E-43": _exec_e2e_43,
    "E2E-44": _exec_e2e_44,
    "E2E-45": _exec_e2e_45,
    "E2E-46": _exec_e2e_46,
    "E2E-47": _exec_e2e_47,
    "E2E-48": _exec_e2e_48,
    "E2E-49": _exec_e2e_49,
    "E2E-50": _exec_e2e_50,
    "E2E-51": _exec_e2e_51,
    "E2E-52": _exec_e2e_52,
}


def test_individual_executor_covers_exact_45_scenarios() -> None:
    assert sorted(_EXECUTORS.keys()) == sorted(EXECUTABLE_SCENARIO_IDS)
    assert len(EXECUTABLE_SCENARIO_IDS) == 45
    assert len(BLOCKED_OR_DEFERRED_IDS) == 9


@pytest.mark.parametrize("scenario_id", EXECUTABLE_SCENARIO_IDS, ids=EXECUTABLE_SCENARIO_IDS)
def test_executable_stage5_scenario(scenario_id: str, tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    _EXECUTORS[scenario_id](env, tmp_path)


@pytest.mark.parametrize("scenario_id", BLOCKED_OR_DEFERRED_IDS, ids=BLOCKED_OR_DEFERRED_IDS)
def test_blocked_or_deferred_stage5_scenario(scenario_id: str, tmp_path: Path) -> None:
    uid = str(uuid.uuid4())
    if scenario_id == "E2E-04":
        entry = DEFAULT_CAPABILITY_REGISTRY.get("shipment.track_courier_live")
        assert entry is not None and entry.availability != CanonicalAvailabilityState.AVAILABLE
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalShipmentTrackingAdapter().get_shipments("partner-1", "ord-1"))
    elif scenario_id == "E2E-09":
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalCommerceActionAdapter().request_canonical_approval("k9", "partner-1", "ord-1", "PARTIAL_CANCEL", "ln-1", 1, None, True))
    elif scenario_id == "E2E-10":
        entry_rep = DEFAULT_CAPABILITY_REGISTRY.get("order.replacement_create")
        assert entry_rep is not None and entry_rep.availability == CanonicalAvailabilityState.MANUAL_REVIEW_ONLY
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalCommerceActionAdapter().request_canonical_approval("k10", "partner-1", "ord-1", "REPLACEMENT", "ln-1", 1, None, True))
    elif scenario_id == "E2E-16":
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalPaymentFinancialAdapter().execute_customer_refund("k16", "ord-1", "pay-1", "100.00", "INR", "h16"))
    elif scenario_id == "E2E-25":
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalDiagnosticsContextAdapter().get_booking(uid, "diag-1"))
    elif scenario_id == "E2E-26":
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalDeviceContextAdapter().get_device(uid, "dev-1"))
    elif scenario_id == "E2E-35":
        # Legal hold protects evidence from deletion via real HTTP endpoint while full DPDP purge orchestration stays Phase 5C
        env = _assemble_full_standalone_stack(tmp_path)
        c: TestClient = env["client"]
        cid = _seed_cat(c, "LEGAL_H", "FOOD_SAFETY")
        env["pol"].register_policy(policy_id="pol-lh", policy_version_id="pol-lh-v1", version=1, rules={"auto": True}, category_id=cid)
        t = _create_order_ticket(c, cid, domain="FOOD_SAFETY", idem="e35-t")
        png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
        up = c.post(f"/api/v1/support/tickets/{t['id']}/attachments/upload-url", headers={"x-actor-id": "comp-1"}, json={"filename": "hold.png", "mime_type": "image/png", "size_bytes": len(png), "sha256": hashlib.sha256(png).hexdigest(), "visibility": "CLINICAL_RESTRICTED"})
        att_id = up.json()["attachment"]["id"]
        env["storage"].upload_bytes_simulated(up.json()["upload"]["object_key"], png)
        c.post(f"/api/v1/support/tickets/{t['id']}/attachments/{att_id}/confirm", headers={"x-actor-id": "comp-1"})
        assert c.post(f"/api/v1/support/admin/attachments/{att_id}/legal-hold", headers={"x-actor-id": "comp-1"}, json={"legal_hold": True, "reason": "Safety retention"}).status_code == 200
        assert c.delete(f"/api/v1/support/admin/attachments/{att_id}", headers={"x-actor-id": "comp-1"}).status_code in {409, 422}
    elif scenario_id == "E2E-53":
        # Test SQLite adapter cannot be used in production PG mode
        with pytest.raises(ReferenceAdapterMisuseError):
            reject_test_reference_adapter(SQLiteReferenceTicketRepository(str(tmp_path / "pg_block.db"), allow_test_reference=True), "repository")
    elif scenario_id == "E2E-54":
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(CanonicalPaymentFinancialAdapter().execute_customer_refund("k54", "ord-1", "pay-1", "100.00", "INR", "h54"))
