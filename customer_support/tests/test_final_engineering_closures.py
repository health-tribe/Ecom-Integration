"""Final Engineering Closures Tests: Suppression Summary, Contact Refs, Erasure Hold & Config Contracts (Python 3.9)."""
import asyncio
import hashlib
from pathlib import Path
import uuid

from fastapi.testclient import TestClient
import pytest

from customer_support.domain.errors import CanonicalContractUnavailableError
from customer_support.integrations.canonical_adapters import (
    CanonicalCustomerIdentityAdapter,
    CanonicalDeviceContextAdapter,
    CanonicalDiagnosticsContextAdapter,
    CanonicalPaymentFinancialAdapter,
    CanonicalShipmentTrackingAdapter,
)
from customer_support.integrations.contracts import (
    DeepLinkSigningConfig,
    FailClosedIdentityProvider,
    NotificationDeliveryConfig,
    S3EvidenceStorageConfig,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceDeviceContextBridge,
    InMemoryReferenceDiagnosticsContextBridge,
    InMemoryReferenceShipmentTrackingBridge,
)
from customer_support.tests.test_human_channels_and_callbacks import _setup_callback_app
from customer_support.tests.test_stage5_end_to_end_matrix import _assemble_full_standalone_stack
from customer_support.tests.test_stage5_individual_scenarios import _create_order_ticket, _seed_cat


def test_customer_suppression_summary_privacy_rbac_and_lifecycle(tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    c: TestClient = env["client"]

    # Initially CLEAR with freshness window
    r0 = c.get("/api/v1/support/customer/suppression-summary", headers={"x-actor-id": "cust-1"})
    assert r0.status_code == 200
    assert r0.headers.get("cache-control") == "no-store"
    b0 = r0.json()
    assert b0["suppression_status"] == "CLEAR"
    assert b0["has_unresolved_complaint"] is False
    assert b0["freshness_ttl_seconds"] == 900

    # Non-customer actors denied on customer suppression endpoint
    assert c.get("/api/v1/support/customer/suppression-summary", headers={"x-actor-id": "ops-1"}).status_code == 403
    assert c.get("/api/v1/support/customer/suppression-summary").status_code == 401

    # Create P0 food safety complaint + order link
    cid = _seed_cat(c, "SUP_SAFE", "FOOD_SAFETY")
    env["pol"].register_policy(policy_id="pol-ss", policy_version_id="pol-ss-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, order_id="ord-paid", domain="FOOD_SAFETY", idem="ss-t1")

    r1 = c.get("/api/v1/support/customer/suppression-summary", headers={"x-actor-id": "cust-1"})
    assert r1.status_code == 200
    b1 = r1.json()
    assert b1["suppression_status"] == "UNRESOLVED_COMPLAINT"
    assert b1["has_unresolved_complaint"] is True
    assert b1["has_safety_escalation"] is True
    assert len(b1["items"]) == 1
    item = b1["items"][0]
    # Privacy check: never leak subject/description/notes/amounts
    for forbidden in ("subject", "description", "notes", "amount", "amount_paise"):
        assert forbidden not in item
    assert item["entity_ids"] == ["ord-paid"]

    # Entity filter only matches matching order
    r_other_ent = c.get(
        "/api/v1/support/customer/suppression-summary",
        headers={"x-actor-id": "cust-1"},
        params={"entity_id": "ord-unrelated"},
    )
    assert r_other_ent.status_code == 200 and r_other_ent.json()["suppression_status"] == "CLEAR"

    # Cross-customer isolation: cust-2 still CLEAR
    r_c2 = c.get("/api/v1/support/customer/suppression-summary", headers={"x-actor-id": "cust-2"})
    assert r_c2.status_code == 200 and r_c2.json()["suppression_status"] == "CLEAR"

    # Resolve & close ticket -> clears suppression again
    ver = t["row_version"]
    for st, extra in [("TRIAGED", {}), ("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})]:
        tr = c.post(
            f"/api/v1/support/admin/tickets/{t['id']}/transition",
            headers={"x-actor-id": "ops-1"},
            json={"to_status": st, "expected_row_version": ver, "reason": "Resolved", **extra},
        )
        assert tr.status_code == 200
        ver = tr.json()["row_version"]

    r2 = c.get("/api/v1/support/customer/suppression-summary", headers={"x-actor-id": "cust-1"})
    assert r2.status_code == 200 and r2.json()["suppression_status"] == "CLEAR"


def test_verified_contact_references_fail_closed_and_mask_output(tmp_path: Path) -> None:
    cb_env = _setup_callback_app(tmp_path)
    c: TestClient = cb_env["client"]

    r = c.get("/api/v1/support/customer/contact-references", headers={"x-actor-id": "cust-1", "x-role": "CUSTOMER"})
    assert r.status_code == 200
    body = r.json()
    assert body["canonical_verified"] is True
    assert len(body["items"]) == 1
    assert body["items"][0]["contact_ref"] == "cref_cust1_primary"
    assert body["items"][0]["contact_masked"].endswith("3210")
    assert "9876543210" not in body["items"][0]["contact_masked"]

    # Cust-2 cannot see cust-1's contact reference
    r2 = c.get("/api/v1/support/customer/contact-references", headers={"x-actor-id": "cust-2", "x-role": "CUSTOMER"})
    assert r2.status_code == 200
    assert all(item["contact_ref"] != "cref_cust1_primary" for item in r2.json()["items"])

    # FailClosed & Canonical identity adapter without wired contact verifier fail closed
    fc = FailClosedIdentityProvider()
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(fc.verify_contact_ref("cust-1", "cref_verified_1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(fc.list_verified_contacts("cust-1"))

    uid = str(uuid.uuid4())
    ca = CanonicalCustomerIdentityAdapter()
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(ca.verify_contact_ref(uid, "cref_1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(ca.list_verified_contacts(uid))


def test_erasure_hold_separation_and_production_infra_configs(tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    c: TestClient = env["client"]
    cid = _seed_cat(c, "HOLD_CAT", "COMMERCE")
    env["pol"].register_policy(policy_id="pol-eh", policy_version_id="pol-eh-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, order_id="ord-paid", domain="COMMERCE", idem="eh-t1")

    # Care agent (`ag-1`) and customers denied; compliance (`comp-1`) allowed
    assert c.get("/api/v1/support/admin/customers/cust-1/erasure-hold", headers={"x-actor-id": "cust-1"}).status_code == 403
    assert c.get("/api/v1/support/admin/customers/cust-1/erasure-hold", headers={"x-actor-id": "ag-1"}).status_code == 403

    r_hold = c.get("/api/v1/support/admin/customers/cust-1/erasure-hold", headers={"x-actor-id": "comp-1"})
    assert r_hold.status_code == 200
    assert r_hold.json()["erasure_decision"] == "RETAIN_IF_HOLD"
    assert "OPEN_SUPPORT_DISPUTE" in r_hold.json()["hold_reasons"]

    # Production config contracts reject insecure values cleanly without calling AWS
    with pytest.raises(CanonicalContractUnavailableError):
        S3EvidenceStorageConfig(bucket_name="", region="ap-south-1").validate_for_production()
    with pytest.raises(CanonicalContractUnavailableError):
        NotificationDeliveryConfig(provider_name="SNS", endpoint_url="http://insecure.local", webhook_signing_secret_ref="sec").validate_for_production()
    with pytest.raises(CanonicalContractUnavailableError):
        DeepLinkSigningConfig(key_id="", base_url="https://healthtribe.app").validate_for_production()

    S3EvidenceStorageConfig(
        bucket_name="ht-prod-evidence",
        region="ap-south-1",
        kms_key_arn="arn:aws:kms:ap-south-1:123456789012:key/demo",
        scanner_webhook_secret_ref="secrets/support/scanner",
    ).validate_for_production()

    # Blocked canonical domains still fail closed while local reference bridges advance local testing cleanly
    uid = str(uuid.uuid4())
    for coro in [
        CanonicalDiagnosticsContextAdapter().get_booking(uid, "diag-1"),
        CanonicalDeviceContextAdapter().get_device(uid, "dev-1"),
        CanonicalShipmentTrackingAdapter().get_shipments("p-1", "ord-1"),
        CanonicalPaymentFinancialAdapter().execute_customer_refund("cmd-1", "ord-1", "pay-1", "100.00", "INR", hashlib.sha256(b"x").hexdigest()),
    ]:
        with pytest.raises(CanonicalContractUnavailableError):
            asyncio.run(coro)

    diag_ref = InMemoryReferenceDiagnosticsContextBridge(allow_test_reference=True)
    diag_ref.register_booking("cust-1", "diag-1", status="REPORT_READY", clinical_summary="sensitive")
    diag_out = asyncio.run(diag_ref.get_booking("cust-1", "diag-1", include_sensitive=False))
    assert diag_out is not None and diag_out["status"] == "REPORT_READY" and "clinical_summary" not in diag_out

    dev_ref = InMemoryReferenceDeviceContextBridge(allow_test_reference=True)
    dev_ref.register_device("cust-1", "dev-1", pairing_status="PAIRED")
    dev_out = asyncio.run(dev_ref.get_device("cust-1", "dev-1"))
    assert dev_out is not None and dev_out["pairing_status"] == "PAIRED"

    ship_ref = InMemoryReferenceShipmentTrackingBridge(allow_test_reference=True)
    ship_ref.register_shipments("p-1", "ord-1", [{"shipment_id": "s-1", "status": "OUT_FOR_DELIVERY"}])
    assert asyncio.run(ship_ref.get_shipments("p-1", "ord-1"))[0]["status"] == "OUT_FOR_DELIVERY"


def test_list_ticket_attachments_endpoint_isolation(tmp_path: Path) -> None:
    env = _assemble_full_standalone_stack(tmp_path)
    c: TestClient = env["client"]
    cid = _seed_cat(c, "ATT_LIST_CAT", "PRODUCT")
    env["pol"].register_policy(policy_id="pol-al", policy_version_id="pol-al-v1", version=1, rules={"auto": True}, category_id=cid)
    t = _create_order_ticket(c, cid, order_id="ord-paid", domain="PRODUCT", idem="al-t1")

    payload = b"evidence-bytes-001"
    sha = hashlib.sha256(payload).hexdigest()
    up = c.post(
        f"/api/v1/support/tickets/{t['id']}/attachments/upload-url",
        headers={"x-actor-id": "cust-1"},
        json={
            "filename": "photo.jpg",
            "mime_type": "image/jpeg",
            "size_bytes": len(payload),
            "sha256": sha,
        },
    )
    assert up.status_code == 201, up.text
    att_id = up.json()["attachment"]["id"]

    # Owner and authorized support agent can list; unrelated customer cannot
    r_cust = c.get(f"/api/v1/support/tickets/{t['id']}/attachments", headers={"x-actor-id": "cust-1"})
    assert r_cust.status_code == 200
    items = r_cust.json()["items"]
    assert len(items) == 1 and items[0]["id"] == att_id

    r_ag = c.get(f"/api/v1/support/tickets/{t['id']}/attachments", headers={"x-actor-id": "ag-1"})
    assert r_ag.status_code == 200 and len(r_ag.json()["items"]) == 1

    r_other = c.get(f"/api/v1/support/tickets/{t['id']}/attachments", headers={"x-actor-id": "cust-2"})
    assert r_other.status_code in (403, 404)
