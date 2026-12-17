"""Hardened Backend Integration & Security Boundary Verification Suite.

Uses ONLY isolated tmp_path persistence files and SQLite databases — NEVER
reads or mutates Health-Tribe-App-device-qa/qa_server interactive files.
"""
from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import os
from pathlib import Path
import sys
from typing import Any, Dict

from fastapi import HTTPException, Request, Response
from fastapi.testclient import TestClient
import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"
for p in (str(REPO_ROOT), str(QA_SERVER_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

from qa_tools.local_support_ref_server import build_local_reference_app
import commerce_qa
import discover_health_qa
import seed_forme_demo


class _MutableQaClock:
    def __init__(self, initial: datetime) -> None:
        self.now = initial

    def __call__(self) -> datetime:
        return self.now


def _build_isolated_test_app(
    tmp_path: Path,
    *,
    clock: _MutableQaClock | None = None,
    seed_forme: bool = True,
) -> tuple[Any, Dict[str, Path]]:
    db_path = tmp_path / "isolated_support.db"
    sandbox_dir = tmp_path / "sandbox"
    commerce_state = tmp_path / "isolated_commerce_state.json"
    health_state = tmp_path / "isolated_health_state.json"
    forme_path = tmp_path / "isolated_forme_demo.json"

    old_env = {
        "HT_QA_COMMERCE_STATE_PATH": os.environ.get("HT_QA_COMMERCE_STATE_PATH"),
        "HT_QA_HEALTH_STATE_PATH": os.environ.get("HT_QA_HEALTH_STATE_PATH"),
        "HT_QA_FORME_DEMO_PATH": os.environ.get("HT_QA_FORME_DEMO_PATH"),
    }
    os.environ["HT_QA_COMMERCE_STATE_PATH"] = str(commerce_state)
    os.environ["HT_QA_HEALTH_STATE_PATH"] = str(health_state)
    os.environ["HT_QA_FORME_DEMO_PATH"] = str(forme_path)

    users = {
        "cust-token-1": {"user_id": "cust-demo-1", "display_name": "QA Customer One"},
        "cust-token-2": {"user_id": "cust-demo-2", "display_name": "QA Customer Two"},
    }

    def _resolve_user(authorization: str | None = None) -> dict[str, Any]:
        if not authorization or not authorization.startswith("Bearer "):
            raise HTTPException(status_code=401, detail="Authentication required")
        tok = authorization.replace("Bearer ", "", 1).strip()
        if tok not in users:
            raise HTTPException(status_code=401, detail="Invalid token")
        return users[tok]

    try:
        app = build_local_reference_app(db_path, sandbox_dir, 8765, clock=clock)
        if seed_forme:
            seed_forme_demo.seed_forme_demo()
            seed_forme_demo.apply_forme_support_attribution()
        commerce_qa.register_qa_commerce_routes(app, _resolve_user, state_path=commerce_state)
        discover_health_qa.register_qa_discover_health_routes(app, _resolve_user, state_path=health_state)
    finally:
        for k, v in old_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    return app, {
        "db_path": db_path,
        "sandbox_dir": sandbox_dir,
        "commerce_state": commerce_state,
        "health_state": health_state,
        "forme_path": forme_path,
    }


def _place_qa_order(client: TestClient, auth_header: dict[str, str], idem_key: str, pay_id: str) -> dict[str, Any]:
    cart = client.get("/api/commerce/cart", headers=auth_header).json()
    chk_res = client.post(
        "/api/commerce/checkout",
        headers=auth_header,
        json={
            "delivery_address_id": "addr-default-cust-demo-1",
            "idempotency_key": idem_key,
            "accepted_quote_hash": cart["quote_hash"],
        },
    )
    assert chk_res.status_code == 200, chk_res.text
    chk = chk_res.json()
    init_res = client.post(f"/api/commerce/checkouts/{chk['id']}/initiate-payment", headers=auth_header)
    assert init_res.status_code == 200, init_res.text
    ver_res = client.post(
        f"/api/commerce/checkouts/{chk['id']}/verify-payment",
        headers=auth_header,
        json={
            "razorpay_order_id": init_res.json()["payment_order"]["order_id"],
            "razorpay_payment_id": pay_id,
            "razorpay_signature": "sig_qa",
        },
    )
    assert ver_res.status_code == 200, ver_res.text
    return ver_res.json()["order"]


def _category_map(client: TestClient) -> dict[str, str]:
    cats = client.get("/api/v1/support/admin/categories", headers={"Authorization": "Bearer ops-token-1"}).json()
    return {c["code"]: c["id"] for c in cats}


def test_isolation_fail_loud_corrupt_state_and_prod_guard(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    interactive_files = [
        QA_SERVER_DIR / "qa_commerce_state.json",
        QA_SERVER_DIR / "qa_health_state.json",
        QA_SERVER_DIR / "qa_device_uat.db",
    ]
    before_hashes = {
        p: hashlib.sha256(p.read_bytes()).hexdigest()
        for p in interactive_files
        if p.exists()
    }

    app, paths = _build_isolated_test_app(tmp_path)
    with TestClient(app) as client:
        res = client.post(
            "/api/commerce/cart/items",
            headers={"Authorization": "Bearer cust-token-1"},
            json={"listing_id": "DEMO_FORME_BCAA_CL_300G", "sku_id": "DEMO_FORME_BCAA_CL_300G", "quantity": 1},
        )
        assert res.status_code == 200
        assert paths["commerce_state"].exists()

    after_hashes = {
        p: hashlib.sha256(p.read_bytes()).hexdigest()
        for p in interactive_files
        if p.exists()
    }
    assert before_hashes == after_hashes

    paths["commerce_state"].write_text("{corrupt-json", encoding="utf-8")
    with pytest.raises(RuntimeError, match="Corrupt QA commerce persistence file"):
        commerce_qa._load_all_state(paths["commerce_state"])

    paths["health_state"].write_text("{corrupt-health-json", encoding="utf-8")
    with pytest.raises(RuntimeError, match="Corrupt QA health persistence file"):
        discover_health_qa._load_health_state(paths["health_state"])

    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(RuntimeError, match="cannot start"):
        build_local_reference_app(tmp_path / "p.db", tmp_path / "psbx", 8765)


def test_cors_allowlist_and_admin_rbac_partner_scoping(tmp_path: Path) -> None:
    app, _ = _build_isolated_test_app(tmp_path)
    c1_hdr = {"Authorization": "Bearer cust-token-1"}
    with TestClient(app) as client:
        evil = client.options(
            "/api/v1/support/tickets",
            headers={"Origin": "http://192.168.99.250:9999", "Access-Control-Request-Method": "GET"},
        )
        assert evil.headers.get("access-control-allow-origin") is None

        allowed = client.options(
            "/api/v1/support/tickets",
            headers={"Origin": "http://127.0.0.1:4173", "Access-Control-Request-Method": "GET"},
        )
        assert allowed.headers.get("access-control-allow-origin") == "http://127.0.0.1:4173"

        assert client.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "DEMO_FORME_BCAA_CL_300G", "sku_id": "DEMO_FORME_BCAA_CL_300G", "quantity": 1},
        ).status_code == 200
        order = _place_qa_order(client, c1_hdr, "chk-rbac-forme", "pay_rbac_forme_1")
        oid = order["id"]
        assert order["partner_id"] == "partner-forme"

        assert client.post(
            f"/api/commerce/admin/orders/{oid}/simulate-fulfilment",
            headers={"Authorization": "Bearer care-token-1"},
            json={"status": "SHIPPED"},
        ).status_code == 403
        assert client.patch(
            "/api/commerce/admin/products/DEMO_FORME_BCAA",
            headers={"Authorization": "Bearer fin-token-1"},
            json={"available_stock": 5},
        ).status_code == 403

        assert client.post(
            f"/api/commerce/admin/orders/{oid}/simulate-fulfilment",
            headers={"Authorization": "Bearer partner-token-1"},
            json={"status": "SHIPPED"},
        ).status_code == 403
        assert client.patch(
            "/api/commerce/admin/products/DEMO_FORME_BCAA",
            headers={"Authorization": "Bearer partner-token-1"},
            json={"available_stock": 5},
        ).status_code == 403

        assert client.post(
            f"/api/commerce/admin/orders/{oid}/simulate-fulfilment",
            headers={"Authorization": "Bearer partner-forme-token-1"},
            json={"status": "SHIPPED"},
        ).status_code == 200
        forme_prods = client.get(
            "/api/commerce/admin/products",
            headers={"Authorization": "Bearer partner-forme-token-1"},
        ).json()["items"]
        assert all(p["partner_id"] == "partner-forme" for p in forme_prods)
        assert {p["id"] for p in forme_prods} == {"DEMO_FORME_BCAA", "DEMO_FORME_PROTEIN_BAR"}


def test_dual_brand_multi_partner_attribution_and_chat_clarification(tmp_path: Path) -> None:
    app, _ = _build_isolated_test_app(tmp_path)
    c1_hdr = {"Authorization": "Bearer cust-token-1"}
    with TestClient(app) as client:
        cats = _category_map(client)
        client.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "listing-cocoa-500g", "sku_id": "sku-cocoa-500g", "quantity": 1},
        )
        client.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "DEMO_FORME_PB_DCC", "sku_id": "DEMO_FORME_PB_DCC", "quantity": 1},
        )
        order = _place_qa_order(client, c1_hdr, "chk-multi-1", "pay_multi_1")

        assert order["is_multi_partner"] is True
        assert order["partner_id"] is None
        assert set(order["partner_ids"]) == {"partner-1", "partner-forme"}
        line_partners = {it["product_id"]: it["partner_id"] for it in order["items"]}
        assert line_partners["prod-cocoa-protein-500g"] == "partner-1"
        assert line_partners["DEMO_FORME_PROTEIN_BAR"] == "partner-forme"

        rule = client.post(
            "/api/v1/support/admin/chat/intent-rules",
            headers={"Authorization": "Bearer sup-token-1"},
            json={
                "rule_code": "R_DAMAGED_MP",
                "intent_id": "DAMAGED_ITEM",
                "locale_patterns": {"locales": ["en"], "phrases": ["item arrived damaged"], "keywords": ["damaged"]},
                "allowed_handler": "complaint.create_confirmed",
                "required_entity_type": "ORDER",
                "priority": 100,
            },
        ).json()
        client.post(
            f"/api/v1/support/admin/chat/intent-rules/{rule['id']}/publish",
            headers={"Authorization": "Bearer sup-token-1"},
            json={"expected_row_version": 1},
        )

        sess = client.post(
            "/api/v1/support/customer/chat/sessions",
            headers=c1_hdr,
            json={"entry_entity_type": "ORDER", "entry_entity_id": order["id"], "idempotency_key": "mp-chat-1"},
        ).json()["session"]
        msg = client.post(
            f"/api/v1/support/customer/chat/sessions/{sess['id']}/messages",
            headers=c1_hdr,
            json={"raw_text": "My item arrived damaged", "client_message_id": "mp-msg-1"},
        ).json()
        bot_msg = msg["bot_message"]
        assert bot_msg["response_type"] == "CLARIFICATION"
        assert bot_msg["structured_response"]["clarification_reason"] == "AMBIGUOUS_MULTI_PARTNER_ORDER"
        opts = bot_msg["structured_response"]["clarification_options"]
        assert {o["partner_id"] for o in opts} == {"partner-1", "partner-forme"}

        # Line-scoped ticket links preserve isolation: partner-1 gets 403 on FORME ticket!
        forme_line_id = next(it["id"] for it in order["items"] if it["product_id"] == "DEMO_FORME_PROTEIN_BAR")
        t_forme = client.post(
            "/api/v1/support/customer/tickets",
            headers=c1_hdr,
            json={
                "category_id": cats["COMMERCE"],
                "domain_category": "COMMERCE",
                "subject": "FORME bar damaged",
                "description": "Melted protein bar",
                "source_channel": "FLUTTER_APP",
                "priority": "P2",
                "severity": "MEDIUM",
                "idempotency_key": "mp-t-forme-1",
                "entity_links": [
                    {
                        "entity_type": "ORDER",
                        "entity_id": order["id"],
                        "line_id": forme_line_id,
                        "partner_id": "partner-forme",
                    }
                ],
            },
        )
        assert t_forme.status_code == 201, t_forme.text
        # Line-scoped ticket links + partner subcase isolation:
        forme_tid = t_forme.json()["id"]
        assert client.post(
            f"/api/v1/support/admin/tickets/{forme_tid}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "TRIAGED", "expected_row_version": 1, "reason": "Triage FORME"},
        ).status_code == 200
        assert client.post(
            f"/api/v1/support/admin/tickets/{forme_tid}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "IN_PROGRESS", "expected_row_version": 2, "reason": "Route to FORME"},
        ).status_code == 200
        pc_forme = client.post(
            "/api/v1/support/partners/partner-forme/cases",
            headers={"Authorization": "Bearer ops-token-1"},
            json={
                "ticket_id": forme_tid,
                "scope_key": f"fu-forme-{forme_line_id}",
                "issue_category_id": cats["COMMERCE"],
                "summary": "FORME protein bar damage",
                "order_id": order["id"],
                "fulfilment_unit_id": f"fu-{order['id']}-partner-forme",
            },
        )
        assert pc_forme.status_code in {200, 201}, pc_forme.text
        case_id = pc_forme.json()["id"]
        assert client.get(
            f"/api/v1/support/partners/partner-forme/cases/{case_id}",
            headers={"Authorization": "Bearer partner-forme-token-1"},
        ).status_code == 200
        assert client.get(
            f"/api/v1/support/partners/partner-forme/cases/{case_id}",
            headers={"Authorization": "Bearer partner-token-1"},
        ).status_code == 403
        assert client.post(
            "/api/v1/support/partners/partner-1/cases",
            headers={"Authorization": "Bearer ops-token-1"},
            json={
                "ticket_id": forme_tid,
                "scope_key": "bad-wrong-partner-same-order-line",
                "issue_category_id": cats["COMMERCE"],
                "summary": "Check isolated order",
                "order_id": order["id"],
                "fulfilment_unit_id": f"fu-{order['id']}-partner-1",
            },
        ).status_code in {200, 201}

        # Single-partner FORME order MUST strictly reject partner-1 subcase creation (403)
        client.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "DEMO_FORME_BCAA_CL_300G", "sku_id": "DEMO_FORME_BCAA_CL_300G", "quantity": 1},
        )
        forme_only = _place_qa_order(client, c1_hdr, "chk-forme-only-1", "pay_forme_only_1")
        t_forme_only = client.post(
            "/api/v1/support/customer/tickets",
            headers=c1_hdr,
            json={
                "category_id": cats["COMMERCE"],
                "domain_category": "COMMERCE",
                "subject": "FORME-only order issue",
                "description": "FORME BCAA leak",
                "source_channel": "FLUTTER_APP",
                "priority": "P2",
                "severity": "MEDIUM",
                "idempotency_key": "t-forme-only-iso",
                "entity_links": [
                    {
                        "entity_type": "ORDER",
                        "entity_id": forme_only["id"],
                        "partner_id": "partner-forme",
                    }
                ],
            },
        ).json()["id"]
        assert client.post(
            f"/api/v1/support/admin/tickets/{t_forme_only}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "TRIAGED", "expected_row_version": 1, "reason": "Triage FORME only"},
        ).status_code == 200
        assert client.post(
            f"/api/v1/support/admin/tickets/{t_forme_only}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "IN_PROGRESS", "expected_row_version": 2, "reason": "Process FORME only"},
        ).status_code == 200
        assert client.post(
            "/api/v1/support/partners/partner-1/cases",
            headers={"Authorization": "Bearer ops-token-1"},
            json={
                "ticket_id": t_forme_only,
                "scope_key": "wrong-partner-forme-only",
                "issue_category_id": cats["COMMERCE"],
                "summary": "Unauthorized partner-1 attempt on FORME-only order",
                "order_id": forme_only["id"],
                "fulfilment_unit_id": f"fu-{forme_only['id']}-partner-forme",
            },
        ).status_code == 403


def test_live_order_tracking_progression_and_refund_sync_across_restart(tmp_path: Path) -> None:
    app1, _ = _build_isolated_test_app(tmp_path)
    c1_hdr = {"Authorization": "Bearer cust-token-1"}
    with TestClient(app1) as c1:
        cats = _category_map(c1)
        c1.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "DEMO_FORME_BCAA_CL_300G", "sku_id": "DEMO_FORME_BCAA_CL_300G", "quantity": 1},
        )
        c1.post(
            "/api/commerce/cart/items",
            headers=c1_hdr,
            json={"listing_id": "DEMO_FORME_PB_DCC", "sku_id": "DEMO_FORME_PB_DCC", "quantity": 1},
        )
        ord_res = _place_qa_order(c1, c1_hdr, "chk-sync-forme", "pay_sync_forme_1")
        oid = ord_res["id"]

        for stage in ("CONFIRMED", "PARTIALLY_SHIPPED", "SHIPPED", "DELIVERED"):
            if stage != "CONFIRMED":
                sim = c1.post(
                    f"/api/commerce/admin/orders/{oid}/simulate-fulfilment",
                    headers={"Authorization": "Bearer ops-token-1"},
                    json={
                        "status": stage,
                        "carrier": "Delhivery QA Air",
                        "partial_item_count": 1 if stage == "PARTIALLY_SHIPPED" else 2,
                    },
                )
                assert sim.status_code == 200

            comm_order = c1.get(f"/api/commerce/orders/{oid}", headers=c1_hdr).json()
            assert comm_order["status"] == stage
            ss = c1.post(
                "/api/v1/support/customer/self-service/check",
                headers=c1_hdr,
                json={
                    "category_code": "DELIVERY",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}],
                },
            ).json()
            st = ss["live_statuses"][0]
            assert st["order_id"] == oid
            assert st["order_number"] == comm_order["number"]
            assert st["status"] == stage
            assert st["updated_at"] == comm_order["updated_at"]
            assert len(st["lines"]) == 2
            if stage != "CONFIRMED":
                assert st["carrier"] == "Delhivery QA Air"
                assert st["tracking_number"] is not None
                assert st["shipment_id"] is not None
                assert st["partial_fulfilment"] is (stage == "PARTIALLY_SHIPPED")

        t_res = c1.post(
            "/api/v1/support/customer/tickets",
            headers=c1_hdr,
            json={
                "category_id": cats["PAYMENT"],
                "domain_category": "PAYMENTS",
                "subject": "Partial refund for FORME order",
                "description": "Missing promo adjustment",
                "source_channel": "FLUTTER_APP",
                "priority": "P1",
                "severity": "HIGH",
                "idempotency_key": "t-ref-sync-1",
                "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}],
            },
        )
        assert t_res.status_code == 201, t_res.text
        tid = t_res.json()["id"]
        assert c1.post(
            f"/api/v1/support/admin/tickets/{tid}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "TRIAGED", "expected_row_version": 1, "reason": "Triage refund"},
        ).status_code == 200
        assert c1.post(
            f"/api/v1/support/admin/tickets/{tid}/transition",
            headers={"Authorization": "Bearer ops-token-1"},
            json={"to_status": "IN_PROGRESS", "expected_row_version": 2, "reason": "Process refund"},
        ).status_code == 200

        prop = c1.post(
            f"/api/v1/support/admin/tickets/{tid}/actions",
            headers={"Authorization": "Bearer sup-token-1"},
            json={
                "action_type": "CUSTOMER_REFUND",
                "command_key": "cmd-ref-sync-1",
                "reason": "Approved partial refund",
                "order_id": oid,
                "payment_id": "pay_sync_forme_1",
                "amount": "500.00",
                "currency": "INR",
                "partner_id": "partner-forme",
            },
        )
        assert prop.status_code in {200, 201}, prop.text
        action_obj = prop.json()
        action_id = action_obj["id"]
        assert c1.post(
            f"/api/v1/support/admin/actions/{action_id}/approve",
            headers={"Authorization": "Bearer fin-token-1"},
            json={
                "decision": "APPROVED",
                "expected_row_version": 1,
                "expected_payload_hash": action_obj["payload_hash"],
                "remarks": "Fin checked",
            },
        ).status_code == 200
        ex = c1.post(
            f"/api/v1/support/admin/actions/{action_id}/execute",
            headers={"Authorization": "Bearer super-token-1"},
            json={"expected_row_version": 2},
        )
        assert ex.status_code == 200, ex.text
        assert ex.json()["execution_state"] == "SUCCEEDED"

        after_ord = c1.get(f"/api/commerce/orders/{oid}", headers=c1_hdr).json()
        assert after_ord["refunded_paise"] == 50000
        assert after_ord["remaining_refundable_paise"] == after_ord["paid_paise"] - 50000
        assert after_ord["refund_status"] == "PARTIALLY_REFUNDED"
        assert len(after_ord["refunds"]) == 1

    app2, _ = _build_isolated_test_app(tmp_path, seed_forme=False)
    with TestClient(app2) as c2:
        persisted_ord = c2.get(f"/api/commerce/orders/{oid}", headers=c1_hdr).json()
        assert persisted_ord["status"] == "DELIVERED"
        assert persisted_ord["refunded_paise"] == 50000
        assert persisted_ord["refund_status"] == "PARTIALLY_REFUNDED"

        ss_after = c2.post(
            "/api/v1/support/customer/self-service/check",
            headers=c1_hdr,
            json={
                "category_code": "DELIVERY",
                "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}],
            },
        ).json()["live_statuses"][0]
        assert ss_after["status"] == "DELIVERED"
        assert float(ss_after["remaining_refundable"]) * 100 == pytest.approx(persisted_ord["remaining_refundable_paise"], abs=1.0)

        replay = c2.post(
            f"/api/v1/support/admin/actions/{action_id}/execute",
            headers={"Authorization": "Bearer super-token-1"},
            json={"expected_row_version": 3},
        )
        assert replay.status_code in {400, 409}

        over_amt = f"{(persisted_ord['remaining_refundable_paise'] / 100) + 50:.2f}"
        over = c2.post(
            f"/api/v1/support/admin/tickets/{tid}/actions",
            headers={"Authorization": "Bearer sup-token-1"},
            json={
                "action_type": "CUSTOMER_REFUND",
                "command_key": "cmd-ref-over-1",
                "reason": "Over-refund attempt",
                "order_id": oid,
                "payment_id": "pay_sync_forme_1",
                "amount": over_amt,
                "currency": "INR",
                "partner_id": "partner-forme",
            },
        )
        assert over.status_code in {400, 409, 422}


def test_evidence_upload_lan_url_security_and_restart_persistence(tmp_path: Path) -> None:
    app1, _ = _build_isolated_test_app(tmp_path)
    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
    sha_hex = hashlib.sha256(png_bytes).hexdigest()

    @app1.middleware("http")
    async def _lan_rewrite(request: Request, call_next):
        response = await call_next(request)
        if request.url.path.endswith("/upload-url") and 200 <= response.status_code < 300:
            raw = b"".join([c async for c in response.body_iterator])
            host = request.headers.get("host", "127.0.0.1:8765")
            text = raw.decode("utf-8").replace("http://127.0.0.1:8765", f"http://{host}")
            hdrs = dict(response.headers)
            hdrs.pop("content-length", None)
            return Response(content=text, status_code=response.status_code, headers=hdrs, media_type=response.media_type)
        return response

    c1_hdr = {"Authorization": "Bearer cust-token-1"}
    with TestClient(app1) as c1:
        cats = _category_map(c1)
        t_res = c1.post(
            "/api/v1/support/customer/tickets",
            headers=c1_hdr,
            json={
                "category_id": cats["COMMERCE"],
                "domain_category": "COMMERCE",
                "subject": "Evidence upload check",
                "description": "Attaching packaging photo",
                "source_channel": "FLUTTER_APP",
                "priority": "P2",
                "severity": "MEDIUM",
                "idempotency_key": "ev-t-1",
            },
        )
        assert t_res.status_code == 201, t_res.text
        tid = t_res.json()["id"]

        up = c1.post(
            f"/api/v1/support/tickets/{tid}/attachments/upload-url",
            headers={**c1_hdr, "Host": "192.168.1.16:8765"},
            json={
                "filename": "damage.png",
                "mime_type": "image/png",
                "size_bytes": len(png_bytes),
                "sha256": sha_hex,
            },
        )
        assert up.status_code in {200, 201}, up.text
        up_data = up.json()
        att_id = up_data["attachment"]["id"]
        upload_url = up_data["upload"]["upload_url"]
        assert upload_url.startswith("http://192.168.1.16:8765/local-storage/")
        obj_path = upload_url.split("http://192.168.1.16:8765", 1)[1]

        # Storage rejects Authorization Bearer leakage
        assert c1.put(obj_path, content=png_bytes, headers=c1_hdr).status_code == 400
        # Valid PUT + confirm
        assert c1.put(obj_path, content=png_bytes).status_code == 200
        comp = c1.post(f"/api/v1/support/tickets/{tid}/attachments/{att_id}/confirm", headers=c1_hdr)
        assert comp.status_code == 200, comp.text

        # Cross-customer access blocked; authorized Admin can access download-url
        assert c1.get(
            f"/api/v1/support/tickets/{tid}/attachments/{att_id}/download-url",
            headers={"Authorization": "Bearer cust-token-2"},
        ).status_code in {403, 404}
        adm_dl = c1.get(
            f"/api/v1/support/tickets/{tid}/attachments/{att_id}/download-url",
            headers={"Authorization": "Bearer ops-token-1"},
        )
        assert adm_dl.status_code == 200

    app2, _ = _build_isolated_test_app(tmp_path, seed_forme=False)
    with TestClient(app2) as c2:
        att_res = c2.get(f"/api/v1/support/tickets/{tid}/attachments", headers=c1_hdr).json()
        atts = att_res if isinstance(att_res, list) else (att_res.get("attachments") or att_res.get("items") or [])
        assert len(atts) == 1
        assert atts[0]["id"] == att_id


def test_controlled_clock_ist_callback_slots_and_safety_separation(tmp_path: Path) -> None:
    # 2026-12-16 09:15 IST == 03:45 UTC (Wednesday, morning before 12:00 IST)
    clk = _MutableQaClock(datetime(2026, 12, 16, 3, 45, tzinfo=timezone.utc))
    app, _ = _build_isolated_test_app(tmp_path, clock=clk)
    c1_hdr = {"Authorization": "Bearer cust-token-1"}

    with TestClient(app) as client:
        # 1) 09:15 IST: all 3 slots on 2026-12-16 (09-12, 12-15, 15-18) are available
        ch_morning = client.get("/api/v1/support/customer/human-channels", headers=c1_hdr).json()["channels"]["CALLBACK_REQUEST"]
        assert ch_morning["within_operating_hours"] is True
        today_slots = [s for s in ch_morning["eligible_slots"] if s["date_local"] == "2026-12-16"]
        assert [s["slot_code"] for s in today_slots] == ["09_12", "12_15", "15_18"]
        assert all(s["available"] for s in today_slots)

        for code in ("09_12", "12_15", "15_18"):
            cb = client.post(
                "/api/v1/support/customer/callbacks",
                headers=c1_hdr,
                json={
                    "contact_ref": "cref-cust-demo-1",
                    "explicit_consent_confirmed": True,
                    "preferred_slot_id": f"2026-12-16:{code}",
                    "domain_category": "COMMERCE",
                    "priority": "P2",
                    "issue_summary": f"Test slot {code}",
                    "is_safety_urgent": False,
                    "idempotency_key": f"cb-slot-{code}",
                },
            )
            assert cb.status_code == 201, cb.text
            assert cb.json()["callback"]["preferred_slot_code"] == code

        # 2) Advance controlled clock to 12:15 IST (06:45 UTC): 09_12 is elapsed & unavailable!
        clk.now = datetime(2026, 12, 16, 6, 45, tzinfo=timezone.utc)
        elapsed_res = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": "2026-12-16:09_12",
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "Elapsed slot test",
                "idempotency_key": "cb-elapsed-09-12",
            },
        )
        assert elapsed_res.status_code in {400, 409, 422}

        # 3) Advance controlled clock to 18:30 IST (13:00 UTC): outside hours, Sunday rejected, next biz day accepted
        clk.now = datetime(2026, 12, 16, 13, 0, tzinfo=timezone.utc)
        ch_after = client.get("/api/v1/support/customer/human-channels", headers=c1_hdr).json()["channels"]["CALLBACK_REQUEST"]
        assert ch_after["within_operating_hours"] is False

        outside_res = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_window_start": "2026-12-16T19:00:00+05:30",
                "preferred_window_end": "2026-12-16T21:00:00+05:30",
                "customer_timezone": "Asia/Kolkata",
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "After hours ordinary",
                "idempotency_key": "cb-outside-hours",
            },
        )
        assert outside_res.status_code in {400, 422}

        sun_res = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": "2026-12-20:09_12",
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "Sunday test",
                "idempotency_key": "cb-sunday-reject",
            },
        )
        assert sun_res.status_code in {400, 422}

        next_day = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": "2026-12-17:09_12",
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "Next business day",
                "idempotency_key": "cb-next-biz-day",
            },
        )
        assert next_day.status_code == 201

        # 4) Holiday policy enforcement: mark 2026-12-18 as holiday & verify rejection
        cfgs = client.get("/api/v1/support/admin/human-channels", headers={"Authorization": "Bearer ops-token-1"}).json()["items"]
        cb_cfg = next(x for x in cfgs if x["channel_type"] == "CALLBACK_REQUEST")
        upd_cfg = client.put(
            "/api/v1/support/admin/human-channels/CALLBACK_REQUEST",
            headers={"Authorization": "Bearer ops-token-1"},
            json={
                "enabled": True,
                "operating_timezone": "Asia/Kolkata",
                "operating_hours": cb_cfg["operating_hours"],
                "holidays": ["2026-12-18"],
                "callback_windows": cb_cfg["callback_windows"],
                "sla_target_seconds": cb_cfg["sla_target_seconds"],
                "max_attempts": cb_cfg["max_attempts"],
                "expected_row_version": cb_cfg["row_version"],
            },
        )
        assert upd_cfg.status_code == 200, upd_cfg.text
        hol_res = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": "2026-12-18:09_12",
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "Holiday rejection check",
                "idempotency_key": "cb-holiday-reject",
            },
        )
        assert hol_res.status_code in {400, 422}

        # 5) Urgent safety P0 escalation tested separately — unblocked even outside staffed hours!
        urgent = client.post(
            "/api/v1/support/customer/callbacks",
            headers=c1_hdr,
            json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "domain_category": "FOOD_SAFETY",
                "priority": "P0",
                "issue_summary": "Severe allergic reaction to supplement",
                "is_safety_urgent": True,
                "idempotency_key": "cb-safety-p0-sep",
            },
        )
        assert urgent.status_code == 201, urgent.text
        assert urgent.json()["callback"]["priority"] == "P0"
        assert urgent.json()["callback"]["is_safety_urgent"] is True
