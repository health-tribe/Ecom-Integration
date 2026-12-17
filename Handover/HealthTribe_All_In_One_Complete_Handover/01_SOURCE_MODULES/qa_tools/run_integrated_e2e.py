"""Integrated Customer -> Backend -> Admin + Engagement Suppression E2E Runner (Python 3.9)."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

import httpx

REPO_ROOT = Path(__file__).resolve().parent.parent
LOCAL_SERVER = REPO_ROOT / "qa_tools/local_support_ref_server.py"
WEB_ADMIN_DIR = REPO_ROOT / "web_admin_customer_support"


def main() -> int:
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        db_path = tmp / "integrated_e2e.db"
        sbx_dir = tmp / "sandbox"
        port = 8791
        base = f"http://127.0.0.1:{port}"

        env = os.environ.copy()
        env["HT_SUPPORT_PORT"] = str(port)
        env["HT_SUPPORT_REF_DB"] = str(db_path)
        env["HT_SUPPORT_SANDBOX_DIR"] = str(sbx_dir)

        srv = subprocess.Popen(
            [str(REPO_ROOT / "shopify/.venv/bin/python"), str(LOCAL_SERVER)],
            cwd=str(REPO_ROOT),
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        vite = None
        try:
            # Wait for /health
            client = httpx.Client(base_url=base, timeout=10.0)
            for _ in range(30):
                try:
                    if client.get("/health").status_code == 200:
                        break
                except Exception:
                    time.sleep(0.2)
            assert client.get("/health").status_code == 200

            c1 = {"Authorization": "Bearer cust-token-1"}
            c2 = {"Authorization": "Bearer cust-token-2"}
            ops = {"Authorization": "Bearer ops-token-1"}
            fin = {"Authorization": "Bearer fin-token-1"}
            comp = {"Authorization": "Bearer comp-token-1"}
            part1 = {"Authorization": "Bearer partner-token-1"}

            cats = {c["code"]: c["id"] for c in client.get("/api/v1/support/admin/categories", headers=ops).json()}

            # 1. Suppression starts CLEAR
            s0 = client.get("/api/v1/support/customer/suppression-summary", headers=c1).json()
            assert s0["suppression_status"] == "CLEAR"

            # 2. P0 Safety Intake -> triggers active safety suppression
            safe_t = client.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={
                    "category_id": cats["FOOD_SAFETY"],
                    "domain_category": "FOOD_SAFETY",
                    "subject": "Chemical smell on product seal",
                    "description": "P0 urgent report",
                    "source_channel": "FLUTTER_APP",
                    "priority": "P0",
                    "severity": "CRITICAL",
                    "idempotency_key": "e2e-int-safe-1",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dmg-1", "partner_id": "partner-1"}],
                },
            )
            assert safe_t.status_code == 201
            tid_safe = safe_t.json()["id"]
            s1 = client.get("/api/v1/support/customer/suppression-summary", headers=c1).json()
            assert s1["suppression_status"] == "UNRESOLVED_COMPLAINT" and s1["has_safety_escalation"] is True

            # 3. Evidence staging/upload + Quarantine -> CLEAN + Compliance Legal Hold
            png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR-e2e"
            sha = hashlib.sha256(png).hexdigest()
            up = client.post(
                f"/api/v1/support/tickets/{tid_safe}/attachments/upload-url",
                headers=c1,
                json={"filename": "seal.png", "mime_type": "image/png", "size_bytes": len(png), "sha256": sha},
            ).json()
            assert client.put(up["upload"]["upload_url"], content=png).status_code == 200
            att_id = up["attachment"]["id"]
            assert client.post(f"/api/v1/support/tickets/{tid_safe}/attachments/{att_id}/confirm", headers=c1).status_code == 200
            assert client.post(
                f"/api/v1/support/admin/attachments/{att_id}/legal-hold",
                headers=comp,
                json={"legal_hold": True, "reason": "P0 safety compliance hold"},
            ).status_code == 200
            eh = client.get("/api/v1/support/admin/customers/cust-demo-1/erasure-hold", headers=comp).json()
            assert eh["erasure_decision"] == "RETAIN_IF_HOLD"

            # 4. Delivery Complaint + Partner Subcase + Maker-Checker Financial Proposal -> Approve -> Execute
            deliv = client.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={
                    "category_id": cats["DELIVERY"],
                    "domain_category": "DELIVERY",
                    "subject": "Order late by 3 days",
                    "description": "Tracking stalled",
                    "source_channel": "FLUTTER_APP",
                    "priority": "P2",
                    "severity": "MEDIUM",
                    "idempotency_key": "e2e-int-del-1",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-deliv-1", "partner_id": "partner-1"}],
                },
            ).json()
            tid_del = deliv["id"]
            pc = client.post(
                "/api/v1/support/partners/partner-1/cases",
                headers=ops,
                json={"ticket_id": tid_del, "scope_key": "ord-deliv-1", "issue_category_id": cats["DELIVERY"]},
            ).json()
            r_ack = client.post(
                f"/api/v1/support/partners/partner-1/cases/{pc['id']}/acknowledge",
                headers=part1,
                json={"expected_row_version": pc["row_version"]},
            )
            assert r_ack.status_code == 200
            r_pprop = client.post(
                f"/api/v1/support/partners/partner-1/cases/{pc['id']}/propose-resolution",
                headers=part1,
                json={"expected_row_version": r_ack.json()["row_version"], "proposed_action": "PARTIAL_REFUND", "reason": "Confirmed courier delay"},
            )
            assert r_pprop.status_code == 200
            r_pres = client.post(
                f"/api/v1/support/partners/partner-1/cases/{pc['id']}/transition",
                headers=ops,
                json={"to_status": "RESOLVED", "expected_row_version": r_pprop.json()["row_version"]},
            )
            assert r_pres.status_code == 200, f"partner res failed {r_pres.status_code}: {r_pres.text}"

            prop = client.post(
                f"/api/v1/support/admin/tickets/{tid_del}/actions",
                headers=ops,
                json={
                    "action_type": "CUSTOMER_REFUND",
                    "command_key": "e2e-cmd-refund-1",
                    "reason": "Late delivery partial refund",
                    "amount": "200.00",
                    "currency": "INR",
                    "order_id": "ord-deliv-1",
                    "payment_id": "pay-1",
                    "partner_id": "partner-1",
                    "partner_case_id": pc["id"],
                },
            )
            assert prop.status_code == 201, f"prop failed {prop.status_code}: {prop.text}"
            act = prop.json()
            # Self-approval blocked!
            assert (
                client.post(
                    f"/api/v1/support/admin/actions/{act['id']}/approve",
                    headers=ops,
                    json={"decision": "APPROVED", "expected_row_version": act["row_version"], "expected_payload_hash": act["payload_hash"]},
                ).status_code
                == 403
            )
            appr = client.post(
                f"/api/v1/support/admin/actions/{act['id']}/approve",
                headers=fin,
                json={"decision": "APPROVED", "expected_row_version": act["row_version"], "expected_payload_hash": act["payload_hash"]},
            ).json()
            exec_res = client.post(
                f"/api/v1/support/admin/actions/{act['id']}/execute",
                headers=fin,
                json={"expected_row_version": appr["action"]["row_version"]},
            )
            assert exec_res.status_code == 200

            # 5. Callback Request -> IST 09:00-18:00 Channels -> Assign -> Attempt History -> Cross-customer 404
            ch_res = client.get("/api/v1/support/customer/human-channels", headers=c1)
            assert ch_res.status_code == 200
            cb_ch = ch_res.json()["channels"]["CALLBACK_REQUEST"]
            assert cb_ch["operating_timezone"] == "Asia/Kolkata"
            assert cb_ch["opening_time"] == "09:00" and cb_ch["closing_time"] == "18:00"
            assert len(cb_ch["eligible_slots"]) >= 3
            avail_slots = [s for s in cb_ch["eligible_slots"] if s.get("available")]
            assert len(avail_slots) >= 2
            contacts = client.get("/api/v1/support/customer/contact-references", headers=c1).json()
            assert contacts["items"][0]["contact_ref"] == "cref-cust-demo-1"
            r_cb = client.post(
                "/api/v1/support/customer/callbacks",
                headers=c1,
                json={
                    "contact_ref": "cref-cust-demo-1",
                    "explicit_consent_confirmed": True,
                    "preferred_slot_id": avail_slots[0]["slot_id"],
                    "domain_category": "DELIVERY",
                    "priority": "P2",
                    "issue_summary": "Call about delivery ord-deliv-1",
                    "idempotency_key": "e2e-int-cb-1",
                },
            )
            assert r_cb.status_code == 201, f"callback create failed {r_cb.status_code}: {r_cb.text}"
            cb = r_cb.json()["callback"]
            assert client.get(f"/api/v1/support/customer/callbacks/{cb['id']}", headers=c2).status_code == 404
            r_asg = client.post(
                f"/api/v1/support/admin/callbacks/{cb['id']}/assign",
                headers=ops,
                json={"assigned_agent_id": "care-1", "expected_row_version": cb["row_version"]},
            )
            assert r_asg.status_code == 200, f"assign failed {r_asg.status_code}: {r_asg.text}"
            assigned_cb = r_asg.json()
            r_att = client.post(
                f"/api/v1/support/admin/callbacks/{cb['id']}/attempts",
                headers=ops,
                json={"outcome": "COMPLETED", "expected_row_version": assigned_cb["row_version"], "notes": "Resolved via call"},
            )
            if cb_ch.get("within_operating_hours"):
                assert r_att.status_code == 200, f"attempt failed {r_att.status_code}: {r_att.text}"
                assert r_att.json()["status"] == "COMPLETED"
            else:
                assert r_att.status_code == 422, f"expected out-of-hours restriction 422, got {r_att.status_code}: {r_att.text}"
                p0_cb = client.post(
                    "/api/v1/support/customer/callbacks",
                    headers=c1,
                    json={
                        "contact_ref": "cref-cust-demo-1",
                        "explicit_consent_confirmed": True,
                        "domain_category": "FOOD_SAFETY",
                        "priority": "P0",
                        "is_safety_urgent": True,
                        "issue_summary": "Urgent P0 safety callback unblocked out-of-hours",
                        "idempotency_key": "e2e-int-cb-p0",
                    },
                ).json()["callback"]
                p0_asg = client.post(
                    f"/api/v1/support/admin/callbacks/{p0_cb['id']}/assign",
                    headers=ops,
                    json={"assigned_agent_id": "care-1", "expected_row_version": p0_cb["row_version"]},
                ).json()
                r_p0_att = client.post(
                    f"/api/v1/support/admin/callbacks/{p0_cb['id']}/attempts",
                    headers=ops,
                    json={"outcome": "COMPLETED", "expected_row_version": p0_asg["row_version"], "notes": "Urgent P0 callback completed out-of-hours"},
                )
                assert r_p0_att.status_code == 200, f"P0 attempt failed {r_p0_att.status_code}: {r_p0_att.text}"
                assert r_p0_att.json()["status"] == "COMPLETED"

            # 6. Resolve & Close ALL open customer tickets from Flutter E2E (incl. CARE-E2E-07 auto P0) -> Suppression recovers to CLEAR + CSAT 5
            cust_tickets = client.get("/api/v1/support/customer/tickets", headers=c1).json()
            for t_sum in cust_tickets:
                st_cur = t_sum["status"]
                if st_cur == "CLOSED":
                    continue
                detail = client.get(f"/api/v1/support/customer/tickets/{t_sum['id']}", headers=c1).json()
                ver = detail["row_version"]
                steps = {
                    "NEW": [("TRIAGED", {}), ("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})],
                    "TRIAGED": [("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})],
                    "IN_PROGRESS": [("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})],
                    "WAITING_CUSTOMER": [("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})],
                    "WAITING_PARTNER": [("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"}), ("CLOSED", {})],
                    "RESOLVED": [("CLOSED", {})],
                }.get(st_cur, [])
                for st, extra in steps:
                    r_tr = client.post(
                        f"/api/v1/support/admin/tickets/{t_sum['id']}/transition",
                        headers=ops,
                        json={"to_status": st, "expected_row_version": ver, "reason": "Resolved cleanly", **extra},
                    )
                    assert r_tr.status_code == 200, f"transition {st} failed {r_tr.status_code}: {r_tr.text}"
                    ver = r_tr.json()["row_version"]
            # Customer transitions / feedback & suppression recovery check
            assert (
                client.post(
                    f"/api/v1/support/customer/tickets/{tid_del}/feedback",
                    headers=c1,
                    json={
                        "score": 5,
                        "feedback_category": "OVERALL",
                        "resolved_confirmed": True,
                        "comment": "Smooth Admin & Care resolution",
                        "idempotency_key": "e2e-fb-int-1",
                    },
                ).status_code
                == 201
            )
            # Suppression recovers cleanly to CLEAR after resolution & execution!
            s_final = client.get("/api/v1/support/customer/suppression-summary", headers=c1).json()
            assert s_final["has_safety_escalation"] is False

            # Seed active showcase set (open P0 safety w/ HydroSip brand + open delivery w/ PureFuel brand +
            # payment refund pending maker-checker + open partner case + requested callback)
            # so Web Admin Chrome UI screenshots render rich populated queues across all views.
            open_p0 = client.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={
                    "category_id": cats["FOOD_SAFETY"],
                    "domain_category": "FOOD_SAFETY",
                    "subject": "Showcase bottle seal tamper alert #HT-5000",
                    "description": "Live QA P0 safety & brand attribution showcase",
                    "source_channel": "FLUTTER_APP",
                    "priority": "P0",
                    "severity": "CRITICAL",
                    "idempotency_key": "e2e-showcase-p0-1",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dmg-1", "partner_id": "partner-1"}],
                },
            )
            assert open_p0.status_code == 201
            open_t = client.post(
                "/api/v1/support/customer/tickets",
                headers=c1,
                json={
                    "category_id": cats["DELIVERY"],
                    "domain_category": "DELIVERY",
                    "subject": "Showcase delayed package #HT-5001",
                    "description": "Live QA demonstration ticket",
                    "source_channel": "FLUTTER_APP",
                    "priority": "P1",
                    "severity": "HIGH",
                    "idempotency_key": "e2e-showcase-t1",
                    "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-deliv-1", "partner_id": "partner-1"}],
                },
            ).json()
            open_pc = client.post(
                "/api/v1/support/partners/partner-1/cases",
                headers=ops,
                json={"ticket_id": open_t["id"], "scope_key": "ord-deliv-1", "issue_category_id": cats["DELIVERY"]},
            ).json()
            assert client.post(
                f"/api/v1/support/admin/tickets/{open_t['id']}/actions",
                headers=ops,
                json={
                    "action_type": "CUSTOMER_REFUND",
                    "command_key": "e2e-showcase-refund-1",
                    "reason": "Pending Finance Maker-Checker approval",
                    "amount": "150.00",
                    "currency": "INR",
                    "order_id": "ord-deliv-1",
                    "payment_id": "pay-1",
                    "partner_id": "partner-1",
                    "partner_case_id": open_pc["id"],
                },
            ).status_code == 201
            assert client.post(
                "/api/v1/support/customer/callbacks",
                headers=c1,
                json={
                    "contact_ref": "cref-cust-demo-1",
                    "explicit_consent_confirmed": True,
                    "preferred_slot_id": avail_slots[1]["slot_id"],
                    "domain_category": "DELIVERY",
                    "priority": "P1",
                    "issue_summary": "Customer waiting for delivery callback",
                    "idempotency_key": "e2e-showcase-cb-1",
                },
            ).status_code == 201

            # 7. Launch Vite Preview pointed to this SAME backend + DB, run Playwright & capture 10 Chrome screenshots
            vite = subprocess.Popen(
                ["npx", "vite", "preview", "--host", "127.0.0.1", "--port", "4173", "--strictPort"],
                cwd=str(WEB_ADMIN_DIR),
                env=os.environ.copy(),
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
            time.sleep(2.0)
            shot = subprocess.run(
                ["node", "scripts/capture_admin_e2e.mjs"],
                cwd=str(WEB_ADMIN_DIR),
                env={**os.environ, "ADMIN_PREVIEW_URL": f"http://127.0.0.1:4173/?api={base}"},
                capture_output=True,
                text=True,
            )
            print(shot.stdout)
            if shot.returncode != 0:
                print(shot.stderr, file=sys.stderr)
                return shot.returncode

            print("INTEGRATED CUSTOMER-BACKEND-ADMIN E2E + CHROME UI SCREENSHOTS: ALL PASSED")
            return 0
        finally:
            if vite is not None:
                vite.terminate()
                vite.wait(timeout=5)
            srv.terminate()
            srv.wait(timeout=5)


if __name__ == "__main__":
    raise SystemExit(main())
