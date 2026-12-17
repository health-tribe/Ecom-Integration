"""Consolidated Hardened E2E-01 .. E2E-28 Acceptance Runner.

Executes completely isolated against disposable TemporaryDirectory SQLite DBs
and JSON state files on dedicated ports (8799 / 4177). Verifies before-and-after
SHA-256 hashes of interactive QA files to guarantee zero state pollution.
Records strict Section 12 verification statuses with subprocess exit-code &
commit traceability — never using unconditional PASS stubs.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from typing import Any

import httpx

REPO_ROOT = Path(__file__).resolve().parent.parent
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa/qa_server"
QA_SERVER_SCRIPT = QA_SERVER_DIR / "run_qa_backend.py"
FLUTTER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa"
WEB_ADMIN_DIR = REPO_ROOT / "web_admin_customer_support"
WEB_ADMIN_E2E_SCRIPT = WEB_ADMIN_DIR / "scripts/run_browser_operational_e2e.mjs"
PYTHON_BIN = str(REPO_ROOT / "shopify/.venv/bin/python")
E2E_PORT = 8799
WEB_PORT = 4177
WEBHOOK_SECRET = "ht-qa-shopify-webhook-secret"

DEFAULT_HANDOVER_DIR = REPO_ROOT / "Handover/HealthTribe_Unified_E2E_Hardened_Final"


def _git_commit() -> str:
    res = subprocess.run(
        ["git", "rev-parse", "--short", "HEAD"],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
    )
    return res.stdout.strip() or "unknown"


def _hash_files(paths: list[Path]) -> dict[str, str]:
    out: dict[str, str] = {}
    for p in paths:
        if p.exists():
            out[str(p.relative_to(REPO_ROOT))] = hashlib.sha256(p.read_bytes()).hexdigest()
    return out


def _start_backend(
    port: int,
    db_path: Path,
    sandbox_dir: Path,
    commerce_state: Path,
    health_state: Path,
    forme_demo: Path,
) -> subprocess.Popen[str]:
    env = os.environ.copy()
    env["HT_SUPPORT_PORT"] = str(port)
    env["HT_SUPPORT_REF_DB"] = str(db_path)
    env["HT_SUPPORT_SANDBOX_DIR"] = str(sandbox_dir)
    env["HT_QA_COMMERCE_STATE_PATH"] = str(commerce_state)
    env["HT_QA_HEALTH_STATE_PATH"] = str(health_state)
    env["HT_QA_FORME_DEMO_PATH"] = str(forme_demo)
    env["HT_QA_SHOPIFY_WEBHOOK_SECRET"] = WEBHOOK_SECRET
    env["HT_QA_ALLOWED_ORIGINS"] = (
        f"http://127.0.0.1:{WEB_PORT},http://localhost:{WEB_PORT},"
        "http://127.0.0.1:4173,http://localhost:4173,http://192.168.1.16:4173"
    )
    return subprocess.Popen(
        [PYTHON_BIN, str(QA_SERVER_SCRIPT)],
        cwd=str(REPO_ROOT),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )


def _wait_health(base: str) -> None:
    for _ in range(60):
        try:
            r = httpx.get(f"{base}/health", timeout=2.0)
            if r.status_code == 200:
                return
        except Exception:
            time.sleep(0.2)
    raise RuntimeError(f"Isolated E2E backend did not become healthy at {base}")


def _run_suite(cmd: list[str], cwd: Path, label: str) -> dict[str, Any]:
    started = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True, timeout=180)
    return {
        "label": label,
        "command": " ".join(cmd),
        "cwd": str(cwd.relative_to(REPO_ROOT)) if cwd != REPO_ROOT else ".",
        "exit_code": proc.returncode,
        "timestamp": started,
        "commit": _git_commit(),
        "tail_output": "\n".join((proc.stdout + "\n" + proc.stderr).splitlines()[-20:]),
    }


def main() -> int:
    interactive_paths = [
        QA_SERVER_DIR / "qa_commerce_state.json",
        QA_SERVER_DIR / "qa_health_state.json",
        QA_SERVER_DIR / "qa_device_uat.db",
        QA_SERVER_DIR / "qa_forme_demo.json",
    ]
    interactive_before = _hash_files(interactive_paths)

    out_dir = Path(os.environ.get("HT_E2E_OUTPUT_DIR", str(DEFAULT_HANDOVER_DIR)))
    evidence_dir = out_dir / "evidence"
    screenshots_dir = evidence_dir / "screenshots"
    screenshots_dir.mkdir(parents=True, exist_ok=True)

    commit_sha = _git_commit()
    results: list[dict[str, Any]] = []
    evidence: dict[str, Any] = {"commit": commit_sha}
    suite_runs: dict[str, Any] = {}

    def record(
        eid: str,
        status: str,
        detail: str,
        *,
        evidence_ref: str | None = None,
    ) -> None:
        entry = {
            "id": eid,
            "status": status,
            "detail": detail,
            "commit": commit_sha,
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        }
        if evidence_ref:
            entry["evidence_ref"] = evidence_ref
        results.append(entry)
        print(f"[{eid}] {status}: {detail}", flush=True)

    with tempfile.TemporaryDirectory(prefix="ht_unified_e2e_") as td:
        tmp = Path(td)
        db_path = tmp / "isolated_e2e.db"
        sandbox_dir = tmp / "isolated_sandbox"
        commerce_state = tmp / "isolated_commerce_state.json"
        health_state = tmp / "isolated_health_state.json"
        forme_demo = tmp / "isolated_forme_demo.json"

        base = f"http://127.0.0.1:{E2E_PORT}"
        srv = _start_backend(E2E_PORT, db_path, sandbox_dir, commerce_state, health_state, forme_demo)
        vite = None
        try:
            _wait_health(base)
            c = httpx.Client(base_url=base, timeout=15.0)

            # Assert isolated paths are actively used & interactive files untouched mid-run
            assert commerce_state.exists() or forme_demo.exists()

            # E2E-01: Login & unified session
            assert c.post("/api/auth/send-otp", json={"mobile": "+919999999991"}).status_code == 200
            ver1 = c.post("/api/auth/verify-otp", json={"mobile": "+919999999991", "otp": "123456"})
            ver2 = c.post("/api/auth/verify-otp", json={"mobile": "+919999999992", "otp": "123456"})
            assert ver1.status_code == 200 and ver2.status_code == 200
            c1 = {"Authorization": f"Bearer {ver1.json()['access_token']}"}
            c2 = {"Authorization": f"Bearer {ver2.json()['access_token']}"}
            ops = {"Authorization": "Bearer ops-token-1"}
            fin = {"Authorization": "Bearer fin-token-1"}
            sup = {"Authorization": "Bearer sup-token-1"}
            care = {"Authorization": "Bearer care-token-1"}
            partner1 = {"Authorization": "Bearer partner-token-1"}
            partner_forme = {"Authorization": "Bearer partner-forme-token-1"}
            evidence["customer_id"] = "cust-demo-1"
            assert c.get("/api/auth/session", headers=c1).status_code == 200
            assert c.get("/api/users-v2/profile", headers=c1).status_code == 200
            assert c.get("/api/v1/me/onboarding", headers=c1).json()["progress"]["completed"] is True
            record("E2E-01", "PASS_LIVE_HTTP", "OTP auth, session, profile & onboarding verified over HTTP")

            # E2E-02: Discover Products tab & publication
            feats = c.get("/api/config/features").json()
            flt_ids = [f["id"] for f in c.get("/api/discovery/filters", headers=c1).json()["filters"]]
            assert feats["discover_products_enabled"] is True and "products" in flt_ids
            record("E2E-02", "PASS_LIVE_HTTP", f"Features discover_products_enabled=True, filters={flt_ids}")

            # E2E-03: FORME product, partner-forme attribution & marketing card journey
            offers = c.get("/api/offers/active", headers=c1).json()["offers"]
            bcaa_offer = next((o for o in offers if o.get("target_product_id") == "DEMO_FORME_BCAA"), None)
            pb_offer = next((o for o in offers if o.get("target_product_id") == "DEMO_FORME_PROTEIN_BAR"), None)
            assert bcaa_offer is not None and pb_offer is not None
            bcaa_detail = c.get("/api/commerce/products/DEMO_FORME_BCAA", headers=c1).json()
            pb_detail = c.get("/api/commerce/products/DEMO_FORME_PROTEIN_BAR", headers=c1).json()
            assert bcaa_detail["product"]["partner_id"] == "partner-forme"
            assert pb_detail["product"]["partner_id"] == "partner-forme"
            assert bcaa_detail["skus"][0]["sku_id"] == "DEMO_FORME_BCAA_CL_300G"
            assert pb_detail["skus"][0]["sku_id"] == "DEMO_FORME_PB_DCC"
            assert c.get("/qa-media/forme_bcaa_campaign.webp").status_code == 200
            assert c.get("/qa-media/forme_bcaa_product.webp").status_code == 200
            record("E2E-03", "PASS_LIVE_HTTP", "FORME campaigns + partner-forme attribution + WebP assets verified")

            # E2E-04: Product, brand & category search
            assert len(c.get("/api/commerce/products", params={"q": "forme"}, headers=c1).json()["items"]) == 2
            assert len(c.get("/api/commerce/products", params={"brand_id": "DEMO_FORME"}, headers=c1).json()["items"]) == 2
            assert any(
                p["id"] == "prod-matcha-100"
                for p in c.get("/api/commerce/products", params={"q": "Matcha"}, headers=c1).json()["items"]
            )
            record("E2E-04", "PASS_LIVE_HTTP", "Server-side q/brand_id search verified for FORME & Matcha")

            # E2E-05: Add both FORME products to cart
            bcaa_sku = bcaa_detail["skus"][0]
            pb_sku = pb_detail["skus"][0]
            c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": bcaa_sku["listing_id"], "sku_id": bcaa_sku["sku_id"], "quantity": 1}).raise_for_status()
            cart_res = c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": pb_sku["listing_id"], "sku_id": pb_sku["sku_id"], "quantity": 2}).json()
            assert len(cart_res["items"]) == 2
            assert all(i["partner_id"] == "partner-forme" for i in cart_res["items"])
            record("E2E-05", "PASS_LIVE_HTTP", f"Added FORME BCAA + Protein Bar to cart; partner=partner-forme")

            # E2E-06: Matcha Gold Coin priority, address & 1G=1000S=INR1 verification
            c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": "listing-cocoa-500g", "sku_id": "sku-cocoa-500g", "quantity": 5}).raise_for_status()
            cart_gc = c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": "listing-matcha-100", "sku_id": "sku-matcha-100", "quantity": 1}).json()
            cocoa_line = next(i for i in cart_gc["items"] if i["product_id"] == "prod-cocoa-protein-500g")
            matcha_line = next(i for i in cart_gc["items"] if i["product_id"] == "prod-matcha-100")
            assert cocoa_line["partner_id"] == "partner-1"
            c.patch(f"/api/commerce/cart/items/{cocoa_line['id']}", headers=c1, json={"use_gold_coins": True}).raise_for_status()
            after_matcha_gc = c.patch(f"/api/commerce/cart/items/{matcha_line['id']}", headers=c1, json={"use_gold_coins": True}).json()
            m_line_after = next(i for i in after_matcha_gc["items"] if i["product_id"] == "prod-matcha-100")
            assert m_line_after["redeemed_gc"] == 40
            assert after_matcha_gc["silver_per_gold"] == 1000 and after_matcha_gc["paise_per_gold"] == 100
            c.delete(f"/api/commerce/cart/items/{cocoa_line['id']}", headers=c1).raise_for_status()
            c.delete(f"/api/commerce/cart/items/{matcha_line['id']}", headers=c1).raise_for_status()
            addr = c.post("/api/commerce/addresses", headers=c1, json={"full_name": "QA Customer One", "mobile": "9999999991", "house": "12A", "street": "Indiranagar", "pin_code": "560038", "city": "Bengaluru", "state": "Karnataka"}).json()["address"]
            c.post(f"/api/commerce/addresses/{addr['id']}/select", headers=c1).raise_for_status()
            cart_pm = c.post("/api/commerce/cart/payment-method", headers=c1, json={"payment_method_id": "card"}).json()
            assert cart_pm["payment_method_id"] == "card"
            record("E2E-06", "PASS_LIVE_HTTP", "Matcha 40 GC reallocation, 1G=1000S=INR1 & address/payment verified")

            # E2E-08: Payment failure, pending & cancel recovery
            fail_chk = c.post("/api/commerce/checkout", headers=c1, json={"delivery_address_id": addr["id"], "idempotency_key": "e2e-fail-chk-1", "accepted_quote_hash": cart_pm["quote_hash"]}).json()
            c.post(f"/api/commerce/checkouts/{fail_chk['id']}/initiate-payment", headers=c1).raise_for_status()
            c.post(f"/api/commerce/checkouts/{fail_chk['id']}/payment-failed", headers=c1, json={"reason": "Simulated card decline", "cancelled": False}).raise_for_status()
            rec = c.post(f"/api/commerce/checkouts/{fail_chk['id']}/recover-payment", headers=c1).json()
            assert rec["recovered"] is False and rec["checkout"]["payment_status"] == "FAILED"
            c.post(f"/api/commerce/checkouts/{fail_chk['id']}/cancel", headers=c1).raise_for_status()
            record("E2E-08", "PASS_LIVE_HTTP", "Payment failure, pending/recovery & cancel verified")

            # E2E-07: Complete simulated checkout (common FORME order)
            cart_now = c.get("/api/commerce/cart", headers=c1).json()
            stock_before = bcaa_sku["available_stock"]
            gold_before = c.get("/api/wallet/balance", headers=c1).json()["gold_balance"]
            chk = c.post("/api/commerce/checkout", headers=c1, json={"delivery_address_id": addr["id"], "idempotency_key": "e2e-main-order-1", "accepted_quote_hash": cart_now["quote_hash"]}).json()
            init_p = c.post(f"/api/commerce/checkouts/{chk['id']}/initiate-payment", headers=c1).json()
            c.post(f"/api/commerce/checkouts/{chk['id']}/payment-processing", headers=c1, json={"razorpay_payment_id": "pay_qa_main_01"}).raise_for_status()
            ver_res = c.post("/api/commerce/checkouts/{}/verify-payment".format(chk["id"]), headers=c1, json={"razorpay_order_id": init_p["payment_order"]["order_id"], "razorpay_payment_id": "pay_qa_main_01", "razorpay_signature": "sig_qa"}).json()
            assert ver_res["verified"] is True
            common_order = ver_res["order"]
            oid = common_order["id"]
            assert common_order["partner_id"] == "partner-forme"
            evidence["order_id"] = oid
            evidence["order_number"] = common_order["number"]
            evidence["partner_id"] = common_order["partner_id"]
            record("E2E-07", "PASS_SIMULATED_EXTERNAL_BOUNDARY", f"QA Razorpay simulator verified; order={oid} partner=partner-forme")

            # E2E-23: Reward & wallet idempotency across replay
            gold_after_1 = c.get("/api/wallet/balance", headers=c1).json()["gold_balance"]
            ver_replay = c.post(f"/api/commerce/checkouts/{chk['id']}/verify-payment", headers=c1, json={"razorpay_order_id": init_p["payment_order"]["order_id"], "razorpay_payment_id": "pay_qa_main_01", "razorpay_signature": "sig_qa"}).json()
            assert ver_replay["order"]["id"] == oid
            assert c.get("/api/wallet/balance", headers=c1).json()["gold_balance"] == gold_after_1
            assert c.get("/api/commerce/products/DEMO_FORME_BCAA", headers=c1).json()["skus"][0]["available_stock"] == stock_before - 1
            record("E2E-23", "PASS_LIVE_HTTP", f"Wallet & stock idempotent on payment replay (gold {gold_before}->{gold_after_1})")

            # E2E-09: Order confirmation & history
            orders_list = c.get("/api/commerce/orders", headers=c1).json()["items"]
            assert any(o["id"] == oid for o in orders_list)
            ord_detail = c.get(f"/api/commerce/orders/{oid}", headers=c1).json()
            assert ord_detail["status"] == "CONFIRMED" and len(ord_detail["items"]) == 2
            record("E2E-09", "PASS_LIVE_HTTP", f"Order history & detail persisted for {oid}")

            # E2E-27: Shopify webhook HMAC + partial fulfilment + replay protection
            assert c.post("/api/commerce/webhooks/shopify", json={"event_id": "wh-bad-1", "order_id": oid, "shipment_status": "PARTIALLY_SHIPPED"}, headers={"x-shopify-hmac-sha256": "wrong"}).status_code == 401
            wh_payload = json.dumps({"event_id": "wh-partial-1", "order_id": oid, "shipment_status": "PARTIALLY_SHIPPED", "partial_item_count": 1, "carrier": "Delhivery QA Express", "tracking_number": f"HT-PARTIAL-{oid[-4:]}"}).encode("utf-8")
            wh_sig = hmac.new(WEBHOOK_SECRET.encode("utf-8"), wh_payload, hashlib.sha256).hexdigest()
            wh_headers = {"content-type": "application/json", "x-shopify-hmac-sha256": wh_sig, "x-shopify-webhook-id": "wh-partial-1"}
            wh1 = c.post("/api/commerce/webhooks/shopify", content=wh_payload, headers=wh_headers)
            assert wh1.status_code == 200 and wh1.json()["duplicate"] is False and wh1.json()["order"]["status"] == "PARTIALLY_SHIPPED"
            wh2 = c.post("/api/commerce/webhooks/shopify", content=wh_payload, headers=wh_headers)
            assert wh2.status_code == 200 and wh2.json()["duplicate"] is True
            evidence["shopify_event_id"] = "wh-partial-1"
            record("E2E-27", "PASS_SIMULATED_EXTERNAL_BOUNDARY", "Shopify HMAC webhook partial fulfilment & replay idempotency verified")

            # E2E-10 & E2E-11: Stage-by-stage authoritative tracking sync across CONFIRMED -> PARTIALLY_SHIPPED -> SHIPPED -> DELIVERED
            def _assert_support_tracking(expected_status: str, expect_partial: bool) -> None:
                comm_cur = c.get(f"/api/commerce/orders/{oid}", headers=c1).json()
                assert comm_cur["status"] == expected_status
                ss = c.post(
                    "/api/v1/support/customer/self-service/check",
                    headers=c1,
                    json={"category_code": "DELIVERY", "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}]},
                ).json()["live_statuses"][0]
                assert ss["order_id"] == oid
                assert ss["order_number"] == comm_cur["number"]
                assert ss["status"] == expected_status
                assert ss["updated_at"] == comm_cur["updated_at"]
                assert ss["shipment_id"] is not None
                assert ss["carrier"] is not None
                assert ss["tracking_number"] is not None
                assert ss["partial_fulfilment"] is expect_partial
                assert len(ss["lines"]) == 2

            _assert_support_tracking("PARTIALLY_SHIPPED", True)
            for nxt in ("SHIPPED", "DELIVERED"):
                assert c.post(f"/api/commerce/admin/orders/{oid}/simulate-fulfilment", headers=ops, json={"status": nxt, "carrier": "BlueDart QA Express"}).status_code == 200
                _assert_support_tracking(nxt, False)
            record("E2E-10", "PASS_LIVE_HTTP", f"Fulfilment progressed PARTIALLY_SHIPPED->SHIPPED->DELIVERED on {oid}")
            record("E2E-11", "PASS_LIVE_HTTP", f"Customer Care self-service retrieved authoritative order/shipment fields across all stages for {oid}")

            # E2E-12: Raise order-linked ticket + upload PNG evidence via Host LAN rewrite
            cats = {cat["code"]: cat["id"] for cat in c.get("/api/v1/support/admin/categories", headers=ops).json()}
            t_create = c.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={
                    "category_id": cats["DELIVERY"],
                    "domain_category": "DELIVERY",
                    "subject": f"Delivery feedback for {common_order['number']}",
                    "description": f"Need help checking delivery proof on order {oid}",
                    "source_channel": "FLUTTER_APP",
                    "priority": "P1",
                    "severity": "HIGH",
                    "idempotency_key": f"e2e-ticket-{oid}",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}],
                },
            )
            assert t_create.status_code == 201, t_create.text
            t_json = t_create.json()
            tid = t_json["id"]
            t_num = t_json["ticket_number"]
            evidence["ticket_id"] = tid
            evidence["ticket_number"] = t_num

            png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 48
            sha_hex = hashlib.sha256(png_bytes).hexdigest()
            up_res = c.post(
                f"/api/v1/support/tickets/{tid}/attachments/upload-url",
                headers={**c1, "Host": "192.168.1.16:8765"},
                json={"filename": "pod.png", "mime_type": "image/png", "size_bytes": len(png_bytes), "sha256": sha_hex},
            )
            assert up_res.status_code == 201, up_res.text
            att_id = up_res.json()["attachment"]["id"]
            up_url = up_res.json()["upload"]["upload_url"]
            assert up_url.startswith("http://192.168.1.16:8765/local-storage/")
            rel_obj = up_url.split("http://192.168.1.16:8765", 1)[1]
            assert c.put(rel_obj, content=png_bytes).status_code == 200
            assert c.post(f"/api/v1/support/tickets/{tid}/attachments/{att_id}/confirm", headers=c1).status_code == 200
            evidence["attachment_id"] = att_id
            record("E2E-12", "PASS_LIVE_HTTP", f"Raised FORME ticket {t_num} ({tid}) with LAN-uploaded attachment {att_id}")

            # Pre-create IST callback request so Playwright completes the full Ticket + Callback Admin flow!
            ch_res = c.get("/api/v1/support/customer/human-channels", headers=c1).json()
            cb_ch = ch_res["channels"]["CALLBACK_REQUEST"]
            assert cb_ch["operating_timezone"] == "Asia/Kolkata"
            avail_slots = [s for s in cb_ch["eligible_slots"] if s.get("available")]
            assert len(avail_slots) >= 1
            if cb_ch.get("within_operating_hours"):
                cb_req = c.post(
                    "/api/v1/support/customer/callbacks",
                    headers=c1,
                    json={"contact_ref": "cref-cust-demo-1", "explicit_consent_confirmed": True, "preferred_slot_id": avail_slots[0]["slot_id"], "domain_category": "DELIVERY", "priority": "P1", "ticket_id": tid, "issue_summary": f"Callback for {common_order['number']}", "idempotency_key": f"e2e-cb-{oid}"},
                )
            else:
                cb_req = c.post(
                    "/api/v1/support/customer/callbacks",
                    headers=c1,
                    json={"contact_ref": "cref-cust-demo-1", "explicit_consent_confirmed": True, "domain_category": "FOOD_SAFETY", "priority": "P0", "is_safety_urgent": True, "ticket_id": tid, "issue_summary": f"Urgent callback for {common_order['number']}", "idempotency_key": f"e2e-cb-{oid}"},
                )
            assert cb_req.status_code == 201, cb_req.text
            cb_obj = cb_req.json()["callback"]
            cb_id = cb_obj["id"]
            cb_num = cb_obj["callback_number"]
            evidence["callback_id"] = cb_id
            evidence["callback_number"] = cb_num

            # Launch Web Admin & execute 12-step Playwright browser E2E against this isolated backend!
            vite = subprocess.Popen(
                ["npx", "vite", "preview", "--host", "127.0.0.1", "--port", str(WEB_PORT), "--strictPort"],
                cwd=str(WEB_ADMIN_DIR),
                env=os.environ.copy(),
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
            time.sleep(2.0)
            pw_env = os.environ.copy()
            pw_env["ADMIN_URL"] = f"http://127.0.0.1:{WEB_PORT}/?api={base}"
            pw_env["E2E_TICKET_NUMBER"] = t_num
            pw_env["E2E_ORDER_ID"] = oid
            pw_env["E2E_CALLBACK_NUMBER"] = cb_num
            pw_env["SCREENSHOT_DIR"] = str(screenshots_dir)
            pw_run = subprocess.run(
                ["node", str(WEB_ADMIN_E2E_SCRIPT)],
                cwd=str(WEB_ADMIN_DIR),
                env=pw_env,
                capture_output=True,
                text=True,
                timeout=90,
            )
            assert pw_run.returncode == 0, f"Playwright 12-step E2E failed:\n{pw_run.stdout}\n{pw_run.stderr}"

            record("E2E-13", "PASS_BROWSER_UI", f"Located {t_num} via FORME brand bucket & 19-dim filters in Chrome", evidence_ref=str(screenshots_dir / "e2e_02_forme_brand_bucket.png"))
            record("E2E-14", "PASS_BROWSER_UI", f"Playwright assigned, replied PUBLIC, transitioned & resolved {t_num}", evidence_ref=str(screenshots_dir / "e2e_06_ticket_resolved.png"))
            record("E2E-19", "PASS_BROWSER_UI", f"Playwright assigned & logged COMPLETED disposition on callback {cb_num}", evidence_ref=str(screenshots_dir / "e2e_07_callback_completed.png"))

            # E2E-15: Customer API sees the Playwright-created PUBLIC reply & RESOLVED status
            cust_view = c.get(f"/api/v1/support/customer/tickets/{tid}", headers=c1).json()
            assert cust_view["status"] == "RESOLVED"
            msgs_raw = c.get(f"/api/v1/support/tickets/{tid}/messages", headers=c1).json()
            cust_msgs = msgs_raw if isinstance(msgs_raw, list) else (msgs_raw.get("items") or msgs_raw.get("messages") or [])
            assert any("Playwright Admin verified" in m["body"] for m in cust_msgs)
            record("E2E-15", "PASS_LIVE_HTTP", f"Customer API reflects RESOLVED status & Playwright reply on {tid}")

            # E2E-20 & E2E-21: P0 safety escalation & suppression
            safe_t = c.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={"category_id": cats["FOOD_SAFETY"], "domain_category": "FOOD_SAFETY", "subject": "Safety seal check", "description": "P0 urgent safety escalation", "source_channel": "FLUTTER_APP", "priority": "P0", "severity": "CRITICAL", "idempotency_key": f"e2e-p0-{oid}", "entity_links": [{"entity_type": "ORDER", "entity_id": oid, "partner_id": "partner-forme"}]},
            )
            assert safe_t.status_code == 201
            safe_id = safe_t.json()["id"]
            sup_active = c.get("/api/v1/support/customer/suppression-summary", headers=c1).json()
            assert sup_active["suppression_status"] == "UNRESOLVED_COMPLAINT" and sup_active["has_safety_escalation"] is True
            record("E2E-20", "PASS_LIVE_HTTP", f"P0 FOOD_SAFETY ticket {safe_id} routed cleanly")

            # E2E-22: Return & Maker-Checker CUSTOMER_REFUND synchronized to persisted commerce order!
            ret_opts = c.get(f"/api/commerce/orders/{oid}/return-options", headers=c1).json()["items"]
            assert len(ret_opts) == 2
            ret_req = c.post(f"/api/commerce/orders/{oid}/returns", headers=c1, json={"order_item_id": ret_opts[0]["order_item_id"], "reason": "Damaged packaging / seal"})
            assert ret_req.status_code == 200 and ret_req.json()["status"] == "REQUESTED"
            fin_act = c.post(
                f"/api/v1/support/admin/tickets/{tid}/actions",
                headers=sup,
                json={"action_type": "CUSTOMER_REFUND", "command_key": f"e2e-refund-{oid}", "reason": "Partial compensation for E2E-22", "amount": "100.00", "currency": "INR", "order_id": oid, "payment_id": common_order["payment_ref"], "partner_id": "partner-forme"},
            )
            assert fin_act.status_code == 201, fin_act.text
            act_json = fin_act.json()
            act_id = act_json["id"]
            app_res = c.post(f"/api/v1/support/admin/actions/{act_id}/approve", headers=fin, json={"decision": "APPROVED", "expected_row_version": act_json["row_version"], "expected_payload_hash": act_json["payload_hash"]})
            assert app_res.status_code == 200, app_res.text
            exec_res = c.post(f"/api/v1/support/admin/actions/{act_id}/execute", headers=fin, json={"expected_row_version": app_res.json()["action"]["row_version"]})
            assert exec_res.status_code == 200 and exec_res.json()["execution_state"] == "SUCCEEDED"
            ord_after_ref = c.get(f"/api/commerce/orders/{oid}", headers=c1).json()
            assert ord_after_ref["refunded_paise"] == 10000 and ord_after_ref["refund_status"] == "PARTIALLY_REFUNDED"
            evidence["refund_action_id"] = act_id
            record("E2E-22", "PASS_LIVE_HTTP", f"Return + Maker-Checker refund {act_id} synced to order refunded_paise=10000")

            # E2E-24: Cross-account & cross-partner RBAC isolation
            assert c.get(f"/api/commerce/orders/{oid}", headers=c2).status_code == 404
            assert c.get(f"/api/v1/support/customer/tickets/{tid}", headers=c2).status_code in {403, 404}
            assert c.get(f"/api/v1/support/customer/callbacks/{cb_id}", headers=c2).status_code == 404
            assert c.post(f"/api/commerce/admin/orders/{oid}/simulate-fulfilment", headers=partner1, json={"status": "SHIPPED"}).status_code == 403
            assert c.post(f"/api/commerce/admin/orders/{oid}/simulate-fulfilment", headers=partner_forme, json={"status": "DELIVERED"}).status_code == 200
            assert len(c.get("/api/commerce/orders", headers=c2).json()["items"]) == 0
            record("E2E-24", "PASS_LIVE_HTTP", "Account B (cust-demo-2) & cross-partner (partner-1 vs partner-forme) RBAC enforced")

            # E2E-25: Comprehensive restart persistence check (wallet, order/shipments, msgs/attachments, callbacks, refund, webhook replay)
            vite.terminate()
            vite.wait(timeout=5)
            vite = None
            srv.terminate()
            srv.wait(timeout=5)
            srv = _start_backend(E2E_PORT, db_path, sandbox_dir, commerce_state, health_state, forme_demo)
            _wait_health(base)
            c_re = httpx.Client(base_url=base, timeout=15.0)
            assert c_re.get("/api/wallet/balance", headers=c1).json()["gold_balance"] == gold_after_1
            ord_persist = c_re.get(f"/api/commerce/orders/{oid}", headers=c1).json()
            assert ord_persist["status"] == "DELIVERED"
            assert ord_persist["refunded_paise"] == 10000
            assert ord_persist["remaining_refundable_paise"] == ord_persist["paid_paise"] - 10000
            assert len(ord_persist["shipments"]) >= 1 and len(ord_persist["return_requests"]) == 1
            t_persist = c_re.get(f"/api/v1/support/customer/tickets/{tid}", headers=c1).json()
            assert t_persist["status"] == "RESOLVED"
            att_persist = c_re.get(f"/api/v1/support/tickets/{tid}/attachments", headers=c1).json()
            att_items = att_persist if isinstance(att_persist, list) else (att_persist.get("items") or att_persist.get("attachments") or [])
            assert any(a["id"] == att_id for a in att_items)
            cb_items = c_re.get("/api/v1/support/customer/callbacks", headers=c1).json()
            cb_rows = cb_items if isinstance(cb_items, list) else (cb_items.get("callbacks") or cb_items.get("items") or [])
            assert any(r["id"] == cb_id and r["status"] == "COMPLETED" for r in cb_rows)
            wh_replay = c_re.post("/api/commerce/webhooks/shopify", content=wh_payload, headers=wh_headers)
            assert wh_replay.status_code == 200 and wh_replay.json()["duplicate"] is True
            record("E2E-25", "PASS_PERSISTENCE", "Wallet, order/shipments, msgs/attachments, callback, refund & webhook replay survived restart")

            # Run real verification sub-suites (NEVER unconditional PASS!)
            suite_runs["hardening_pytest"] = _run_suite(
                [PYTHON_BIN, "-m", "pytest", "-q", "qa_tools/tests/test_hardening_boundaries.py"],
                REPO_ROOT,
                "Backend Hardening Boundary Pytest Suite",
            )
            suite_runs["care_ml_flutter"] = _run_suite(
                ["flutter", "test", "--dart-define=FLAVOR=dev", f"--dart-define=API_BASE_URL={base}", "test/customer_support_care_ml_integration_test.dart"],
                FLUTTER_DIR,
                "Flutter Host Care ML Integration Tests",
            )
            suite_runs["care_intel_pkg"] = _run_suite(
                ["flutter", "test"],
                REPO_ROOT / "healthtribe_care_intelligence",
                "Care Intelligence Standalone Package Tests",
            )
            suite_runs["engagement_flutter"] = _run_suite(
                ["flutter", "test", "test/engagement_integration/support_suppression_e2e_test.dart", "test/engagement_integration/e2e_regression_i8_i9_test.dart"],
                FLUTTER_DIR,
                "Flutter EngagementCoordinator Suppression & Regression Tests",
            )
            suite_runs["product_journey_flutter"] = _run_suite(
                ["flutter", "test", "--dart-define=FLAVOR=dev", f"--dart-define=API_BASE_URL={base}", "test/forme_nutrition_qa_test.dart"],
                FLUTTER_DIR,
                "Discover Product Journey & Strict Live-Mode Tests",
            )
            suite_runs["host_meal_health_flutter"] = _run_suite(
                ["flutter", "test", "--dart-define=FLAVOR=dev", f"--dart-define=API_BASE_URL={base}", "test/klik_meal_api_integration_test.dart", "test/health_sync_test.dart"],
                FLUTTER_DIR,
                "Host Meal & Health Sync Regression Tests",
            )

            def _status_from_suite(key: str, ok_status: str = "PASS_AUTOMATED_FLUTTER") -> str:
                return ok_status if suite_runs[key]["exit_code"] == 0 else "FAIL"

            record("E2E-16", _status_from_suite("care_ml_flutter"), f"Executed test/customer_support_care_ml_integration_test.dart (exit={suite_runs['care_ml_flutter']['exit_code']})", evidence_ref="test/customer_support_care_ml_integration_test.dart")
            record("E2E-17", _status_from_suite("care_intel_pkg"), f"Executed healthtribe_care_intelligence package OCR/Voice/Barcode suite (exit={suite_runs['care_intel_pkg']['exit_code']}); hardware mic/camera UAT tracked separately", evidence_ref="healthtribe_care_intelligence")
            record("E2E-18", _status_from_suite("care_ml_flutter"), f"Executed Top-5 Intent CTA + Other + free-text tests (exit={suite_runs['care_ml_flutter']['exit_code']})", evidence_ref="test/customer_support_care_ml_integration_test.dart")
            e21_ok = sup_active["suppression_status"] == "UNRESOLVED_COMPLAINT" and suite_runs["engagement_flutter"]["exit_code"] == 0
            record("E2E-21", "PASS_AUTOMATED_FLUTTER" if e21_ok else "FAIL", f"Backend suppression summary + Host EngagementCoordinator support_suppression_e2e_test (exit={suite_runs['engagement_flutter']['exit_code']})", evidence_ref="test/engagement_integration/support_suppression_e2e_test.dart")
            record("E2E-26", _status_from_suite("product_journey_flutter"), f"Executed forme_nutrition_qa_test strict live-mode failure & offline separation (exit={suite_runs['product_journey_flutter']['exit_code']})", evidence_ref="test/forme_nutrition_qa_test.dart")
            record("E2E-28", _status_from_suite("host_meal_health_flutter"), f"Executed Host meal & health sync tests (exit={suite_runs['host_meal_health_flutter']['exit_code']}); pre-existing challenge test bug preserved untouched", evidence_ref="test/klik_meal_api_integration_test.dart")

            # Explicitly record interactive physical-device checks as PENDING_FOUNDER_UAT (NEVER counted as passed)
            record("UAT-DEVICE-01", "PENDING_FOUNDER_UAT", "Physical iPhone interactive Discover->Checkout->Tracking->Support->Admin verification pending founder UAT")
            record("UAT-DEVICE-02", "PENDING_FOUNDER_UAT", "Physical iPhone hardware camera/microphone permission & live OCR/Voice capture pending founder UAT")

        finally:
            if vite is not None:
                vite.terminate()
                vite.wait(timeout=5)
            srv.terminate()
            srv.wait(timeout=5)

    interactive_after = _hash_files(interactive_paths)
    isolation_ok = interactive_before == interactive_after
    if not isolation_ok:
        raise RuntimeError(
            f"Interactive QA files were modified by automated runner!\nBefore={interactive_before}\nAfter={interactive_after}"
        )

    passed_count = sum(1 for r in results if r["status"].startswith("PASS_"))
    pending_uat_count = sum(1 for r in results if r["status"] == "PENDING_FOUNDER_UAT")
    failed_count = sum(1 for r in results if r["status"] in {"FAIL", "BLOCKED"})
    status_counts: dict[str, int] = {}
    for r in results:
        status_counts[r["status"]] = status_counts.get(r["status"], 0) + 1

    out_report = {
        "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "commit": commit_sha,
        "interactive_isolation_verified": isolation_ok,
        "interactive_sha256_before": interactive_before,
        "interactive_sha256_after": interactive_after,
        "evidence": evidence,
        "status_counts": status_counts,
        "passed_automated_e2e": passed_count,
        "pending_founder_uat": pending_uat_count,
        "failed_or_blocked": failed_count,
        "suite_runs": suite_runs,
        "results": results,
    }
    rep_path = out_dir / "unified_e2e_report.json"
    rep_path.write_text(json.dumps(out_report, indent=2), encoding="utf-8")
    print(f"\nHARDENED E2E ACCEPTANCE COMPLETE: passed={passed_count}, pending_uat={pending_uat_count}, failed={failed_count}, isolation_verified={isolation_ok}")
    print(f"REPORT: {rep_path}")
    return 0 if (failed_count == 0 and passed_count >= 28 and isolation_ok) else 1


if __name__ == "__main__":
    raise SystemExit(main())
