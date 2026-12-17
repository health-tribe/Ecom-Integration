"""Isolated backend smoke test across all Partner Demo QA journeys."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import sys
import tempfile

from fastapi.testclient import TestClient


def main() -> int:
    qa_server_dir = Path(__file__).resolve().parent
    tmp_dir = Path(tempfile.mkdtemp(prefix="ht_partner_demo_smoke_"))
    try:
        os.environ["HT_QA_COMMERCE_STATE_PATH"] = str(tmp_dir / "commerce.json")
        os.environ["HT_QA_HEALTH_STATE_PATH"] = str(tmp_dir / "health.json")
        forme_copy = tmp_dir / "forme.json"
        shutil.copy2(qa_server_dir / "qa_forme_demo.json", forme_copy)
        os.environ["HT_QA_FORME_DEMO_PATH"] = str(forme_copy)
        os.environ["HT_SUPPORT_REF_DB"] = str(tmp_dir / "support.db")
        os.environ["HT_SUPPORT_SANDBOX_DIR"] = str(tmp_dir / "sandbox")

        if str(qa_server_dir) not in sys.path:
            sys.path.insert(0, str(qa_server_dir))

        from partner_demo_qa import (
            PARTNER_DEMO_MOBILE,
            PARTNER_DEMO_USER_ID,
            register_partner_demo_routes,
            seed_partner_demo_commerce_state,
            seed_partner_demo_support_state,
        )
        import run_qa_backend

        commerce_path = Path(os.environ["HT_QA_COMMERCE_STATE_PATH"])
        seed_partner_demo_commerce_state(commerce_path)
        app = run_qa_backend._build_qa_app()
        seed_partner_demo_support_state(app, commerce_path)
        register_partner_demo_routes(
            app,
            run_qa_backend._resolve_qa_user,
            ext_state_path=tmp_dir / "ext_state.json",
        )

        client = TestClient(app)

        # 1. Health check & OTP Login as synthetic Partner Demo user
        assert client.get("/health").status_code == 200
        otp_send = client.post("/api/auth/send-otp", json={"mobile": PARTNER_DEMO_MOBILE})
        assert otp_send.status_code == 200
        otp_verify = client.post(
            "/api/auth/verify-otp",
            json={"mobile": PARTNER_DEMO_MOBILE, "otp": "123456"},
        )
        assert otp_verify.status_code == 200, otp_verify.text
        auth_data = otp_verify.json()
        assert auth_data["user"]["id"] == PARTNER_DEMO_USER_ID
        headers = {"Authorization": f"Bearer {auth_data['access_token']}"}

        # 2. Discover & Commerce Catalogue (FORME BCAA, Protein Bar, Banners)
        filters = client.get("/api/discovery/filters", headers=headers)
        assert filters.status_code == 200
        cart = client.get("/api/commerce/cart", headers=headers)
        assert cart.status_code == 200
        assert len(cart.json()["items"]) >= 1

        # 3. Checkout + Simulated Razorpay + Multi-stage Order History
        chk = client.post("/api/commerce/checkout", json={}, headers=headers)
        assert chk.status_code == 200, chk.text
        chk_id = chk.json()["id"]
        init_p = client.post(
            f"/api/commerce/checkouts/{chk_id}/initiate-payment",
            json={},
            headers=headers,
        )
        assert init_p.status_code == 200, init_p.text
        client.post(
            f"/api/commerce/checkouts/{chk_id}/payment-processing",
            json={"razorpay_payment_id": "pay_smoke_demo"},
            headers=headers,
        ).raise_for_status()
        ver = client.post(
            f"/api/commerce/checkouts/{chk_id}/verify-payment",
            json={
                "razorpay_order_id": init_p.json()["payment_order"]["order_id"],
                "razorpay_payment_id": "pay_smoke_demo",
                "razorpay_signature": "sig_smoke_demo",
            },
            headers=headers,
        )
        assert ver.status_code == 200, ver.text
        orders = client.get("/api/commerce/orders", headers=headers)
        assert orders.status_code == 200
        assert len(orders.json()["items"]) >= 4

        # 4. Customer Support Tickets & Valid IST Callback Booking
        tickets = client.get("/api/v1/support/customer/tickets", headers=headers)
        assert tickets.status_code == 200, tickets.text
        t_payload = tickets.json()
        t_items = t_payload if isinstance(t_payload, list) else t_payload.get("items", [])
        assert len(t_items) >= 2

        chans = client.get("/api/v1/support/customer/human-channels", headers=headers)
        assert chans.status_code == 200, chans.text
        slots = [
            s
            for s in chans.json()["channels"]["CALLBACK_REQUEST"].get("eligible_slots", [])
            if s.get("available")
        ]
        assert len(slots) >= 1
        cb = client.post(
            "/api/v1/support/customer/callbacks",
            json={
                "contact_ref": "cref-partner-demo-1",
                "contact_masked_hint": "•••• 9998",
                "explicit_consent_confirmed": True,
                "preferred_slot_id": slots[0]["slot_id"],
                "customer_timezone": "Asia/Kolkata",
                "ticket_id": t_items[0]["id"],
                "domain_category": "COMMERCE",
                "priority": "P2",
                "issue_summary": "Demo smoke callback for FORME shipment",
                "idempotency_key": "demo-smoke-cb-1",
            },
            headers=headers,
        )
        assert cb.status_code in (200, 201), cb.text

        # 5. KliK Scan + YAP Voice Parse + YAP Chat + Track Meal + 7-Day Diary/Summary
        scan = client.post("/api/nutrition/scan-food", headers=headers)
        assert scan.status_code == 200
        assert scan.json()["source"] == "qa_local_demo_simulator"

        yap_voice = client.post(
            "/api/nutrition/parse-voice",
            json={"text": "2 boiled eggs and 1 bowl oats"},
            headers=headers,
        )
        assert yap_voice.status_code == 200
        assert len(yap_voice.json()["items"]) >= 2

        yap_chat = client.post(
            "/api/nutrition/chat",
            json={"content": "Make my paneer bowl half portion"},
            headers=headers,
        )
        assert yap_chat.status_code == 200
        assert "conversation_id" in yap_chat.json()

        summary = client.get("/api/nutrition/summary", headers=headers)
        assert summary.status_code == 200
        assert summary.json()["total_calories"] > 0

        # 6. Official Challenges & Rewards (1 Gold = 1,000 Silver = INR 1; Running disabled)
        enr = client.get("/api/challenges-v2/official/enrollments", headers=headers)
        assert enr.status_code == 200
        assert isinstance(enr.json(), list) and len(enr.json()) == 2

        prog = client.get("/api/challenges-v2/official/chg-qa-steps-1/progress", headers=headers)
        assert prog.status_code == 200

        run_rew = client.get("/api/challenges-v2/official/chg-qa-run-disabled/rewards", headers=headers)
        assert run_rew.status_code == 200
        assert run_rew.json()["is_reward_enabled"] is False

        bal = client.get("/api/wallet/balance", headers=headers)
        assert bal.status_code == 200
        assert bal.json()["silver_per_gold"] == 1000

        wtx = client.get("/api/wallet/transactions?denomination=GOLD&flow=IN", headers=headers)
        assert wtx.status_code == 200
        assert wtx.json()["denomination"] == "GOLD"

        sc = client.get("/api/wallet/silver-club/progress", headers=headers)
        assert sc.status_code == 200

        gp = client.get("/api/v1/gamification/summary", headers=headers)
        assert gp.status_code == 200
        assert gp.json()["available_balance"] == 740

        print("PARTNER_DEMO_QA_SMOKE_ALL_PASSED")
        return 0
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
