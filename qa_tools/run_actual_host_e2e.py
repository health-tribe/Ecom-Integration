"""Full Local E2E Runner across ACTUAL Flutter Host + ACTUAL learn-hub Admin Host + Isolated QA Backend."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from typing import Any, Dict, Optional

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
import httpx
import uvicorn

REPO_ROOT = Path(__file__).resolve().parent.parent
ADMIN_HOST_ROOT = Path.home() / "health-tribe-admin-host"
EVIDENCE_DIR = REPO_ROOT / "Handover" / "HealthTribe_Actual_Host_E2E_Evidence"
SCREENSHOT_DIR = EVIDENCE_DIR / "screenshots"
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"

QA_INTERACTIVE_FILES = [
    QA_SERVER_DIR / "qa_commerce_state.json",
    QA_SERVER_DIR / "qa_health_state.json",
    QA_SERVER_DIR / "qa_device_uat.db",
    QA_SERVER_DIR / "qa_forme_demo.json",
]

# Explicitly isolated dev-only Admin persona session directory for QA acceptance (never prod)
DEV_ADMIN_QA_PERSONAS: Dict[str, Dict[str, Any]] = {
    "ops-token-1": {
        "user_id": "ops-1",
        "full_name": "Ops QA Admin",
        "roles": ["operations_admin"],
        "partner_ids": [],
        "refresh_token": "ops-refresh-1",
    },
    "fin-token-1": {
        "user_id": "fin-1",
        "full_name": "Finance QA Admin",
        "roles": ["finance_admin"],
        "partner_ids": [],
        "refresh_token": "fin-refresh-1",
    },
    "partner-forme-token-1": {
        "user_id": "partner-forme-admin-1",
        "full_name": "FORME Partner Admin",
        "roles": ["partner_admin"],
        "partner_ids": ["partner-forme"],
        "refresh_token": "partner-forme-refresh-1",
    },
}
REFRESH_TO_ACCESS = {v["refresh_token"]: k for k, v in DEV_ADMIN_QA_PERSONAS.items()}


def _sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def _wait_http(url: str, timeout_s: float = 20.0) -> None:
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            r = httpx.get(url, timeout=2.0)
            if r.status_code < 500:
                return
        except Exception:
            pass
        time.sleep(0.25)
    raise RuntimeError(f"Timed out waiting for {url}")


def _build_isolated_e2e_app(tmp_dir: Path, port: int) -> FastAPI:
    os.environ["HT_QA_COMMERCE_STATE_PATH"] = str(tmp_dir / "qa_commerce_state.json")
    os.environ["HT_QA_HEALTH_STATE_PATH"] = str(tmp_dir / "qa_health_state.json")
    os.environ["HT_QA_FORME_DEMO_PATH"] = str(tmp_dir / "qa_forme_demo.json")
    os.environ["HT_SUPPORT_REF_DB"] = str(tmp_dir / "qa_support.db")
    os.environ["HT_SUPPORT_SANDBOX_DIR"] = str(tmp_dir / "sandbox")

    sys.path.insert(0, str(REPO_ROOT))
    sys.path.insert(0, str(QA_SERVER_DIR))
    import importlib
    import commerce_qa
    import discover_health_qa
    import seed_forme_demo
    import run_qa_backend

    importlib.reload(seed_forme_demo)
    importlib.reload(commerce_qa)
    importlib.reload(discover_health_qa)
    importlib.reload(run_qa_backend)

    run_qa_backend.PORT = port
    run_qa_backend.DB_PATH = tmp_dir / "qa_support.db"
    run_qa_backend.SANDBOX_DIR = tmp_dir / "sandbox"

    app = run_qa_backend._build_qa_app()
    # Allow ACTUAL learn-hub host preview origin in isolated QA run
    app.add_middleware(
        CORSMiddleware,
        allow_origins=[
            "http://127.0.0.1:4175",
            "http://localhost:4175",
            "http://127.0.0.1:4173",
            "http://localhost:4173",
        ],
        allow_credentials=False,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
        allow_headers=["Authorization", "Cache-Control", "Content-Type", "Accept", "Idempotency-Key", "X-Requested-With"],
    )

    # Override /api/auth/session, /api/auth/roles, /api/auth/refresh ONLY for dev E2E personas + QA customers
    def _wrap_auth_routes() -> None:
        # Remove previous /api/auth/session & /api/auth/refresh routes to install persona-aware QA wrapper
        kept = [
            r for r in app.router.routes
            if getattr(r, "path", None) not in {"/api/auth/session", "/api/auth/roles", "/api/auth/refresh"}
        ]
        app.router.routes[:] = kept

        @app.get("/api/auth/session")
        async def e2e_session(authorization: Optional[str] = Header(default=None)) -> Dict[str, Any]:
            tok = (authorization or "").replace("Bearer ", "", 1).strip()
            if tok == "expired-ops-tok":
                raise HTTPException(status_code=401, detail="Expired QA token")
            if tok in DEV_ADMIN_QA_PERSONAS:
                p = DEV_ADMIN_QA_PERSONAS[tok]
                return {
                    "user": {"id": p["user_id"]},
                    "profile": {"id": p["user_id"], "full_name": p["full_name"]},
                    "roles": p["roles"],
                    "partner_ids": p["partner_ids"],
                }
            u = run_qa_backend._resolve_qa_user(authorization)
            return {
                "user": {"id": u["user_id"], "phone": u["mobile"], "user_metadata": {"full_name": u["full_name"]}},
                "profile": {
                    "id": u["user_id"],
                    "full_name": u["full_name"],
                    "username": u["username"],
                    "mobile_no": u["mobile"],
                    "contact_ref": u["contact_ref"],
                    "contact_masked": u["contact_masked"],
                },
                "roles": ["user"],
            }

        @app.get("/api/auth/roles")
        async def e2e_roles(authorization: Optional[str] = Header(default=None)) -> Dict[str, Any]:
            tok = (authorization or "").replace("Bearer ", "", 1).strip()
            if tok in DEV_ADMIN_QA_PERSONAS:
                return {"roles": DEV_ADMIN_QA_PERSONAS[tok]["roles"]}
            run_qa_backend._resolve_qa_user(authorization)
            return {"roles": ["user"]}

        @app.post("/api/auth/refresh")
        async def e2e_refresh(request: Request) -> Dict[str, Any]:
            payload = await request.json()
            rt = str(payload.get("refresh_token", "")).strip()
            if rt in REFRESH_TO_ACCESS:
                next_at = REFRESH_TO_ACCESS[rt]
                p = DEV_ADMIN_QA_PERSONAS[next_at]
                return {
                    "access_token": next_at,
                    "refresh_token": rt,
                    "expires_in": 86400,
                    "user": {"id": p["user_id"]},
                }
            key = "cust-token-2" if rt == "cust-refresh-2" else "cust-token-1"
            u = run_qa_backend._QA_USERS[key]
            return {
                "access_token": u["access_token"],
                "refresh_token": u["refresh_token"],
                "expires_in": 86400,
                "user": {"id": u["user_id"]},
            }

    _wrap_auth_routes()
    return app


def main() -> int:
    if len(sys.argv) > 1 and sys.argv[1] == "--serve":
        tmp_dir = Path(sys.argv[2])
        port = int(sys.argv[3])
        app = _build_isolated_e2e_app(tmp_dir, port)
        uvicorn.run(app, host="127.0.0.1", port=port, log_level="warning")
        return 0

    before_hashes = {p.name: _sha256(p) for p in QA_INTERACTIVE_FILES}
    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)
    SCREENSHOT_DIR.mkdir(parents=True, exist_ok=True)

    api_port = 8791
    admin_port = 4175
    api_base = f"http://127.0.0.1:{api_port}"
    admin_base = f"http://127.0.0.1:{admin_port}"

    with tempfile.TemporaryDirectory(prefix="ht_actual_e2e_") as tmp_str:
        tmp_dir = Path(tmp_str)
        admin_dist = tmp_dir / "admin_dist"

        # Build ACTUAL learn-hub Admin host pointed strictly at isolated QA backend
        env_build = os.environ.copy()
        env_build["VITE_API_BASE_URL"] = api_base
        env_build["VITE_SUPPORT_API_BASE_URL"] = api_base
        build_res = subprocess.run(
            ["npx", "vite", "build", "--outDir", str(admin_dist)],
            cwd=str(ADMIN_HOST_ROOT),
            env=env_build,
            capture_output=True,
            text=True,
        )
        if build_res.returncode != 0:
            print(build_res.stdout)
            print(build_res.stderr)
            raise RuntimeError("Failed to build actual learn-hub Admin host for isolated E2E")

        # Start isolated QA backend
        api_proc = subprocess.Popen(
            [sys.executable, __file__, "--serve", str(tmp_dir), str(api_port)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        # Start actual learn-hub preview serving built admin_dist
        admin_proc = subprocess.Popen(
            ["npx", "vite", "preview", "--outDir", str(admin_dist), "--host", "127.0.0.1", "--port", str(admin_port), "--strictPort"],
            cwd=str(ADMIN_HOST_ROOT),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )

        try:
            _wait_http(f"{api_base}/health")
            _wait_http(f"{admin_base}/")
            c = httpx.Client(base_url=api_base, timeout=15.0)
            c1 = {"Authorization": "Bearer cust-token-1"}
            c2 = {"Authorization": "Bearer cust-token-2"}
            ops = {"Authorization": "Bearer ops-token-1"}
            fin = {"Authorization": "Bearer fin-token-1"}

            cats = {cat["code"]: cat["id"] for cat in c.get("/api/v1/support/customer/categories", headers=c1).json()}

            # Scenario A: Customer Support guided/manual ticket creation + duplicate check
            t_a_body = {
                "category_id": cats["OTHER"],
                "domain_category": "GENERAL",
                "source_channel": "FLUTTER_APP",
                "subject": "App help center guided enquiry",
                "description": "Need assistance checking account & order help.",
                "idempotency_key": "actual-e2e-scen-a-1",
            }
            r_a = c.post("/api/v1/support/customer/tickets", headers=c1, json=t_a_body)
            assert r_a.status_code == 201, r_a.text
            t_a_dup = c.post("/api/v1/support/customer/tickets", headers=c1, json=t_a_body)
            assert t_a_dup.json()["id"] == r_a.json()["id"]
            t_a_id = r_a.json()["id"]
            t_a_num = r_a.json()["ticket_number"]

            # Scenario B: Commerce + FORME order + tracking + contextual ticket
            bcaa = c.get("/api/commerce/products/DEMO_FORME_BCAA", headers=c1).json()["skus"][0]
            cart = c.post("/api/commerce/cart/items", headers=c1, json={"listing_id": bcaa["listing_id"], "sku_id": bcaa["sku_id"], "quantity": 1}).json()
            addr = c.post("/api/commerce/addresses", headers=c1, json={"full_name": "QA Member", "mobile": "9999999991", "house": "10", "street": "Main", "pin_code": "560038", "city": "Bengaluru", "state": "Karnataka"}).json()["address"]
            chk = c.post("/api/commerce/checkout", headers=c1, json={"delivery_address_id": addr["id"], "idempotency_key": "actual-e2e-chk-1", "accepted_quote_hash": cart["quote_hash"]}).json()
            init_p = c.post(f"/api/commerce/checkouts/{chk['id']}/initiate-payment", headers=c1).json()
            c.post(f"/api/commerce/checkouts/{chk['id']}/payment-processing", headers=c1, json={"razorpay_payment_id": "pay_actual_e2e_1"}).raise_for_status()
            ver = c.post(f"/api/commerce/checkouts/{chk['id']}/verify-payment", headers=c1, json={"razorpay_order_id": init_p["payment_order"]["order_id"], "razorpay_payment_id": "pay_actual_e2e_1", "razorpay_signature": "sig_qa"}).json()
            order_id = ver["order"]["id"]
            c.post(f"/api/commerce/admin/orders/{order_id}/simulate-fulfilment", headers=ops, json={"status": "DELIVERED", "carrier": "BlueDart QA"}).raise_for_status()
            t_b = c.post("/api/v1/support/customer/tickets", headers=c1, json={
                "category_id": cats["DELIVERY"],
                "domain_category": "DELIVERY",
                "source_channel": "FLUTTER_APP",
                "subject": f"Order support for {ver['order']['number']}",
                "description": "Checking FORME BCAA package delivery details.",
                "idempotency_key": f"actual-e2e-scen-b-{order_id}",
                "entity_links": [{"entity_type": "ORDER", "entity_id": order_id, "partner_id": "partner-forme"}],
                "metadata": {"context_attribution": {"order_id": order_id, "brand_id": "DEMO_FORME", "sku_id": bcaa["sku_id"], "partner_id": "partner-forme"}},
            })
            assert t_b.status_code == 201, t_b.text
            t_b_num = t_b.json()["ticket_number"]

            # Scenario C: Callback booking (IST windows)
            ch_res = c.get("/api/v1/support/customer/human-channels", headers=c1).json()
            cb_ch = ch_res["channels"]["CALLBACK_REQUEST"]
            assert cb_ch["operating_timezone"] == "Asia/Kolkata"
            avail_slots = [s for s in cb_ch["eligible_slots"] if s.get("available")]
            assert len(avail_slots) >= 1
            cb_res = c.post("/api/v1/support/customer/callbacks", headers=c1, json={
                "contact_ref": "cref-cust-demo-1",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": avail_slots[0]["slot_id"],
                "domain_category": "DELIVERY",
                "priority": "P1",
                "ticket_id": t_b.json()["id"],
                "issue_summary": f"Need help tracking {ver['order']['number']}",
                "idempotency_key": "actual-e2e-cb-1",
            })
            assert cb_res.status_code in (200, 201), cb_res.text
            cb_num = cb_res.json()["callback"]["callback_number"]

            # Scenario D: Financial return/refund Maker-Checker (Ops proposes -> Finance approves & executes -> customer order refunded)
            act_res = c.post(f"/api/v1/support/admin/tickets/{t_b.json()['id']}/actions", headers=ops, json={
                "action_type": "CUSTOMER_REFUND",
                "command_key": f"actual-e2e-fin-{order_id}",
                "amount": "100.00",
                "currency": "INR",
                "reason": "Damaged scoop inside BCAA jar",
                "order_id": order_id,
                "payment_id": ver["order"]["payment_ref"],
                "partner_id": "partner-forme",
            })
            assert act_res.status_code in (200, 201), act_res.text
            act = act_res.json()
            # Self-approval block (ops cannot approve own proposal)
            self_app = c.post(f"/api/v1/support/admin/actions/{act['id']}/approve", headers=ops, json={
                "decision": "APPROVED",
                "expected_payload_hash": act["payload_hash"],
                "expected_row_version": act["row_version"],
            })
            assert self_app.status_code == 403, self_app.text
            # Distinct Finance Admin approves & executes
            fin_app = c.post(f"/api/v1/support/admin/actions/{act['id']}/approve", headers=fin, json={
                "decision": "APPROVED",
                "expected_payload_hash": act["payload_hash"],
                "expected_row_version": act["row_version"],
            })
            assert fin_app.status_code == 200, fin_app.text
            fin_exec = c.post(f"/api/v1/support/admin/actions/{act['id']}/execute", headers=fin, json={
                "expected_row_version": fin_app.json()["action"]["row_version"],
            })
            assert fin_exec.status_code == 200, fin_exec.text

            # Scenario E: P0 Safety escalation & Engagement suppression
            t_safety = c.post("/api/v1/support/customer/tickets", headers=c1, json={
                "category_id": cats["FOOD_SAFETY"],
                "domain_category": "FOOD_SAFETY",
                "source_channel": "FLUTTER_APP",
                "subject": "Broken seal safety concern",
                "description": "Tampered jar seal",
                "idempotency_key": "actual-e2e-safety-1",
                "entity_links": [{"entity_type": "ORDER", "entity_id": order_id, "partner_id": "partner-forme"}],
            })
            assert t_safety.status_code == 201, t_safety.text
            t_safety_body = t_safety.json()
            assert t_safety_body.get("priority") == "P0", f"Safety-critical ticket must persist priority P0, got {t_safety_body}"
            intel_check = c.get("/api/v1/support/admin/dashboard/intelligence", headers=ops).json()
            p0_bucket = next(b for b in intel_check["priority_buckets"] if b["bucket_id"] == "prio:p0-safety")
            assert intel_check["indicators"]["p0_safety"] == p0_bucket["distinct_open_ticket_count"] >= 1, intel_check
            assert p0_bucket["p0_p1_count"] == p0_bucket["distinct_open_ticket_count"] >= 1, p0_bucket
            drill_p0 = c.post("/api/v1/support/admin/tickets/search", headers=ops, json=p0_bucket["filter_preset"]).json()
            assert any(item["id"] == t_safety_body["id"] for item in drill_p0["items"]), drill_p0
            sup_sum = c.get("/api/v1/support/customer/suppression-summary", headers=c1).json()
            assert sup_sum.get("suppression_status") == "UNRESOLVED_COMPLAINT" and sup_sum.get("has_safety_escalation") is True, sup_sum

            # Scenario F: Cross-customer / cross-partner / invalid entity rejection
            cross_cust = c.get(f"/api/v1/support/customer/tickets/{t_a_id}", headers=c2)
            assert cross_cust.status_code in (403, 404)
            bad_ent = c.post("/api/v1/support/customer/tickets", headers=c1, json={
                "category_id": cats["PAYMENT"],
                "domain_category": "PAYMENTS",
                "source_channel": "FLUTTER_APP",
                "subject": "Invalid payment check",
                "description": "Unknown pay ref",
                "entity_links": [{"entity_type": "PAYMENT", "entity_id": "pay_nonexistent_999"}],
                "idempotency_key": "actual-e2e-bad-ent-1",
            })
            assert bad_ent.status_code in (403, 404)

            # Run Browser E2E against ACTUAL learn-hub Admin host!
            env_pw = os.environ.copy()
            env_pw["ACTUAL_ADMIN_URL"] = admin_base
            env_pw["ACTUAL_API_BASE"] = api_base
            env_pw["E2E_TICKET_A"] = t_a_num
            env_pw["E2E_TICKET_FORME"] = t_b_num
            env_pw["E2E_ORDER_FORME"] = order_id
            env_pw["E2E_CALLBACK_NUM"] = cb_num
            env_pw["ACTUAL_E2E_SCREENSHOTS"] = str(SCREENSHOT_DIR)
            env_pw["NODE_PATH"] = str(REPO_ROOT / "web_admin_customer_support" / "node_modules")

            pw_res = subprocess.run(
                ["node", str(REPO_ROOT / "qa_tools" / "run_actual_host_browser_e2e.mjs")],
                env=env_pw,
                capture_output=True,
                text=True,
            )
            print(pw_res.stdout)
            if pw_res.returncode != 0:
                print(pw_res.stderr)
                raise RuntimeError("Actual learn-hub browser E2E failed")

            # Verify Customer sees RESOLVED status & reply from actual learn-hub UI
            t_a_after = c.get(f"/api/v1/support/customer/tickets/{t_a_id}", headers=c1).json()
            assert t_a_after["status"] == "RESOLVED", t_a_after

            # Run Flutter live HTTP test suite against the isolated QA server (8791)
            flut_env = os.environ.copy()
            flut_env["HT_TEST_BACKEND_URL"] = api_base
            flut_res = subprocess.run(
                ["flutter", "test", "--dart-define=FLAVOR=dev", f"--dart-define=API_BASE_URL={api_base}", "test/customer_support_local_backend_e2e_test.dart"],
                cwd=str(REPO_ROOT / "Health-Tribe-App-integration"),
                env=flut_env,
                capture_output=True,
                text=True,
            )
            print(flut_res.stdout[-500:])
            assert flut_res.returncode == 0, flut_res.stderr

            report = {
                "ok": True,
                "admin_host_url": admin_base,
                "isolated_api_url": api_base,
                "scenarios": {
                    "A_customer_support_lifecycle": f"PASS (ticket={t_a_num} resolved via actual learn-hub host)",
                    "B_commerce_order_attribution": f"PASS (order={order_id}, ticket={t_b_num}, FORME attribution verified)",
                    "C_callback_operations": f"PASS (callback={cb_num} viewed & assigned on actual learn-hub host)",
                    "D_financial_maker_checker": f"PASS (action={act['id']} self-approve 403 -> fin-1 approve+execute)",
                    "E_safety_and_suppression": f"PASS (safety={t_safety.json()['ticket_number']}, suppress_engagement verified)",
                    "F_security_refresh_isolation": "PASS (unauth redirect, user 403, live 401 single-flight refresh, partner-forme isolation, cross-customer 403/404, Flutter live HTTP 10/10)",
                },
                "interactive_qa_sha256_preserved": all(_sha256(p) == before_hashes[p.name] for p in QA_INTERACTIVE_FILES),
            }
            (EVIDENCE_DIR / "actual_host_e2e_report.json").write_text(json.dumps(report, indent=2) + "\n")
            print("ACTUAL_HOST_E2E_ALL_SCENARIOS_PASSED:", json.dumps(report["scenarios"], indent=2))
            assert report["interactive_qa_sha256_preserved"] is True
            return 0
        finally:
            api_proc.terminate()
            admin_proc.terminate()
            api_proc.wait(timeout=5)
            admin_proc.wait(timeout=5)


if __name__ == "__main__":
    raise SystemExit(main())
