"""Isolated Interactive QA Auth (:8765 + learn-hub :4175 CORS), Token Rotation, and Shared End-to-End Journeys."""
from datetime import datetime, timezone
import importlib.util
from pathlib import Path
import sys
from fastapi.testclient import TestClient


class _ControlledIstBusinessClock:
    """Deterministic Wednesday 11:00 IST (05:30 UTC) clock within 09:00-18:00 IST."""

    def __call__(self, *_args, **_kwargs) -> datetime:
        return datetime(2026, 12, 16, 5, 30, 0, tzinfo=timezone.utc)


def _load_isolated_qa_app(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("HT_SUPPORT_REF_DB", str(tmp_path / "qa_ref.db"))
    monkeypatch.setenv("HT_SUPPORT_SANDBOX_DIR", str(tmp_path / "sbx"))
    monkeypatch.setenv("HT_QA_COMMERCE_STATE_PATH", str(tmp_path / "commerce_state.json"))
    monkeypatch.setenv("HT_QA_HEALTH_STATE_PATH", str(tmp_path / "health_state.json"))
    monkeypatch.setenv("HT_QA_FORME_DEMO_PATH", str(tmp_path / "forme_demo.json"))

    qa_server_dir = Path(__file__).resolve().parents[2] / "Health-Tribe-App-device-qa" / "qa_server"
    if str(qa_server_dir) not in sys.path:
        sys.path.insert(0, str(qa_server_dir))

    spec = importlib.util.spec_from_file_location("run_qa_backend_isolated", qa_server_dir / "run_qa_backend.py")
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod._build_qa_app()


def test_interactive_qa_auth_roles_rotation_logout_and_shared_journeys(tmp_path: Path, monkeypatch) -> None:
    app = _load_isolated_qa_app(tmp_path, monkeypatch)
    from customer_support.domain.phase4c.callback_service import HumanSupportService
    monkeypatch.setattr(HumanSupportService, "_now_dt", _ControlledIstBusinessClock())
    c = TestClient(app)

    # 1. Verify learn-hub :4175 CORS preflight
    pre = c.options(
        "/api/auth/login",
        headers={
            "Origin": "http://127.0.0.1:4175",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "Authorization,Content-Type",
        },
    )
    assert pre.status_code in (200, 204)
    assert pre.headers.get("access-control-allow-origin") == "http://127.0.0.1:4175"

    # 2. Verify all synthetic QA logins: Customer OTP, Ops, Care, Finance, Partner
    otp_cust = c.post("/api/auth/verify-otp", json={"mobile": "+919999999991", "otp": "123456"})
    assert otp_cust.status_code == 200
    cust_tok = otp_cust.json()["access_token"]
    c1 = {"Authorization": f"Bearer {cust_tok}"}

    for email, expected_role, expected_partners in (
        ("ops@qa.healthtribe.local", "operations_admin", []),
        ("care@qa.healthtribe.local", "customer_care", []),
        ("finance@qa.healthtribe.local", "finance_admin", []),
        ("partner-forme@qa.healthtribe.local", "partner_admin", ["partner-forme"]),
    ):
        res = c.post("/api/auth/login", json={"email": email, "password": "qa-local-123"})
        assert res.status_code == 200, res.text
        data = res.json()
        assert expected_role in data["roles"]
        assert data["partner_ids"] == expected_partners
        sess = c.get("/api/auth/session", headers={"Authorization": f"Bearer {data['access_token']}"})
        assert sess.status_code == 200
        assert expected_role in sess.json()["roles"]
        assert sess.json()["partner_ids"] == expected_partners

    # Bad password rejected
    assert c.post("/api/auth/login", json={"email": "ops@qa.healthtribe.local", "password": "wrong"}).status_code == 401

    # 3. Verify token rotation on /api/auth/refresh & revocation on /api/auth/logout
    ops_login = c.post("/api/auth/login", json={"email": "ops@qa.healthtribe.local", "password": "qa-local-123"}).json()
    ops_refreshed = c.post("/api/auth/refresh", json={"refresh_token": ops_login["refresh_token"]}).json()
    rotated_tok = ops_refreshed["access_token"]
    assert rotated_tok != ops_login["access_token"]
    ops_h = {"Authorization": f"Bearer {rotated_tok}"}
    assert c.get("/api/v1/support/admin/dashboard/intelligence", headers=ops_h).status_code == 200

    # Logout revokes dynamically minted session token
    assert c.post("/api/auth/logout", headers=ops_h).status_code == 200
    assert c.get("/api/auth/session", headers=ops_h).status_code == 401

    # Re-login clean Ops & Care for shared E2E journeys
    ops_h = {"Authorization": f"Bearer {c.post('/api/auth/login', json={'email': 'ops@qa.healthtribe.local', 'password': 'qa-local-123'}).json()['access_token']}"}
    care_h = {"Authorization": f"Bearer {c.post('/api/auth/login', json={'email': 'care@qa.healthtribe.local', 'password': 'qa-local-123'}).json()['access_token']}"}

    cats = {x["code"]: x["id"] for x in c.get("/api/v1/support/admin/categories", headers=ops_h).json()}

    # 4. Journey A: Customer ticket -> Admin sees -> Care assigns & responds -> Admin resolves -> Customer sees RESOLVED
    t1 = c.post("/api/v1/support/customer/tickets", headers=c1, json={
        "category_id": cats["OTHER"],
        "domain_category": "GENERAL",
        "source_channel": "FLUTTER_APP",
        "subject": "App notification timing",
        "description": "Push arrived twice",
        "idempotency_key": "qa-shared-t1",
        "entity_links": [],
    }).json()
    c.post(f"/api/v1/support/admin/tickets/{t1['id']}/assign", headers=ops_h, json={"agent_id": "care-1", "expected_row_version": t1["row_version"]})
    t1_adm = c.get(f"/api/v1/support/admin/tickets/{t1['id']}", headers=care_h).json()
    tr1 = c.post(f"/api/v1/support/admin/tickets/{t1['id']}/transition", headers=care_h, json={"to_status": "TRIAGED", "expected_row_version": t1_adm["row_version"]})
    assert tr1.status_code == 200, tr1.text
    tr2 = c.post(f"/api/v1/support/admin/tickets/{t1['id']}/transition", headers=care_h, json={"to_status": "IN_PROGRESS", "expected_row_version": tr1.json()["row_version"]})
    assert tr2.status_code == 200, tr2.text
    msg_r = c.post(f"/api/v1/support/tickets/{t1['id']}/messages", headers=care_h, json={"body": "We fixed the duplicate push alert.", "visibility": "CUSTOMER_PUBLIC"})
    assert msg_r.status_code in (200, 201), msg_r.text
    c_msgs = c.get(f"/api/v1/support/tickets/{t1['id']}/messages", headers=c1)
    assert c_msgs.status_code == 200 and any("We fixed the duplicate push alert." in m["body"] for m in c_msgs.json())
    tr3 = c.post(f"/api/v1/support/admin/tickets/{t1['id']}/transition", headers=care_h, json={"to_status": "RESOLVED", "expected_row_version": tr2.json()["row_version"], "resolution_code": "FIXED"})
    assert tr3.status_code == 200, tr3.text
    t1_cust = c.get(f"/api/v1/support/customer/tickets/{t1['id']}", headers=c1).json()
    assert t1_cust["status"] == "RESOLVED"

    # 5. Journey B: Commerce QA Order -> Simulator Payment -> Delivered Tracking -> Order Ticket with Brand/Partner Attribution -> Resolved
    bcaa = c.get("/api/commerce/products/DEMO_FORME_BCAA", headers=c1).json()["skus"][0]
    cart = c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": bcaa["listing_id"], "sku_id": bcaa["sku_id"], "quantity": 1}).json()
    addr = c.post("/api/commerce/addresses", headers=c1, json={"full_name": "QA Member", "mobile": "9999999991", "house": "10", "street": "Main", "pin_code": "560038", "city": "Bengaluru", "state": "Karnataka"}).json()["address"]
    chk = c.post("/api/commerce/checkout", headers=c1, json={"delivery_address_id": addr["id"], "idempotency_key": "qa-shared-chk1", "accepted_quote_hash": cart["quote_hash"]}).json()
    init_p = c.post(f"/api/commerce/checkouts/{chk['id']}/initiate-payment", headers=c1).json()
    c.post(f"/api/commerce/checkouts/{chk['id']}/payment-processing", headers=c1, json={"razorpay_payment_id": "pay_qa_shared_1"}).raise_for_status()
    ver = c.post(f"/api/commerce/checkouts/{chk['id']}/verify-payment", headers=c1, json={"razorpay_order_id": init_p["payment_order"]["order_id"], "razorpay_payment_id": "pay_qa_shared_1", "razorpay_signature": "sig_qa"}).json()
    oid = ver["order"]["id"]
    c.post(f"/api/commerce/admin/orders/{oid}/simulate-fulfilment", headers=ops_h, json={"status": "DELIVERED", "carrier": "BlueDart QA"}).raise_for_status()
    ord_det = c.get(f"/api/commerce/orders/{oid}", headers=c1).json()
    assert (ord_det.get("order") or ord_det).get("status") == "DELIVERED"

    t_ord = c.post("/api/v1/support/customer/tickets", headers=c1, json={
        "category_id": cats["COMMERCE"],
        "domain_category": "COMMERCE",
        "source_channel": "FLUTTER_APP",
        "subject": "Order seal question",
        "description": "FORME package seal inquiry",
        "idempotency_key": "qa-shared-tord1",
        "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}],
        "metadata": {"context_attribution": {"order_id": oid, "brand_id": "DEMO_FORME", "sku_id": bcaa["sku_id"], "partner_id": "partner-forme"}},
    }).json()
    t_ord_adm = c.get(f"/api/v1/support/admin/tickets/{t_ord['id']}", headers=ops_h).json()
    assert any(l.get("partner_id") == "partner-forme" for l in t_ord_adm["entity_links"])

    # 6. Journey C: Callback Request -> Callback Queue -> Assign -> Outcome -> Customer Tracking
    chans = c.get("/api/v1/support/customer/human-channels", headers=c1).json()
    slots = [s for s in chans["channels"]["CALLBACK_REQUEST"].get("eligible_slots", []) if s.get("available")]
    assert len(slots) >= 1
    cb = c.post("/api/v1/support/customer/callbacks", headers=c1, json={
        "contact_ref": "cref-cust-demo-1",
        "contact_masked_hint": "•••• 4821",
        "explicit_consent_confirmed": True,
        "preferred_slot_id": slots[0]["slot_id"],
        "customer_timezone": "Asia/Kolkata",
        "ticket_id": t_ord["id"],
        "domain_category": "COMMERCE",
        "priority": "P2",
        "issue_summary": "Call about order delivery",
        "idempotency_key": "qa-shared-cb1",
    })
    assert cb.status_code in (200, 201), cb.text
    cb_id = cb.json()["callback"]["id"]
    cb_v = cb.json()["callback"]["row_version"]
    q_res = c.get("/api/v1/support/admin/callbacks/queue", headers=ops_h).json()
    assert any(it["id"] == cb_id for it in q_res["items"])
    asg_r = c.post(f"/api/v1/support/admin/callbacks/{cb_id}/assign", headers=ops_h, json={"assigned_agent_id": "care-1", "expected_row_version": cb_v})
    assert asg_r.status_code == 200, asg_r.text
    asg_v = asg_r.json()["row_version"]
    att = c.post(f"/api/v1/support/admin/callbacks/{cb_id}/attempts", headers=care_h, json={
        "outcome": "COMPLETED",
        "notes": "Spoke with customer",
        "expected_row_version": asg_v,
    })
    assert att.status_code == 200, att.text
    cb_cust_r = c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c1)
    assert cb_cust_r.status_code == 200, cb_cust_r.text
    cb_cust = cb_cust_r.json().get("callback") or cb_cust_r.json()
    assert cb_cust["status"] == "COMPLETED"
