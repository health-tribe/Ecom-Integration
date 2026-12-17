"""Individual Acceptance Tests for Final Admin Extensions (Dashboard Intelligence, Buckets, Multi-Filters, Bulk Ops, 15 Reports & Downloads)."""
import asyncio
import csv
import io
import json
from pathlib import Path
import sqlite3
import zipfile

from fastapi.testclient import TestClient
import pytest

from customer_support.domain.enums import DomainCategory, EntityType, Priority
from customer_support.domain.errors import CanonicalContractUnavailableError
from customer_support.integrations.canonical_adapters import CanonicalCatalogAttributionAdapter
from customer_support.integrations.contracts import FailClosedCatalogAttributionProvider
from qa_tools.local_support_ref_server import build_local_reference_app


def _setup_admin_ext_app(tmp_path: Path):
    db_path = tmp_path / "admin_ext.db"
    sbx_dir = tmp_path / "sbx"
    app = build_local_reference_app(db_path, sbx_dir, port=8795)
    client = TestClient(app)

    ops = {"Authorization": "Bearer ops-token-1"}
    sup = {"Authorization": "Bearer sup-token-1"}
    fin = {"Authorization": "Bearer fin-token-1"}
    comp = {"Authorization": "Bearer comp-token-1"}
    tech = {"Authorization": "Bearer tech-token-1"}
    care = {"Authorization": "Bearer care-token-1"}
    super_h = {"Authorization": "Bearer super-token-1"}
    part1 = {"Authorization": "Bearer partner-token-1"}
    cust1 = {"Authorization": "Bearer cust-token-1"}
    cust2 = {"Authorization": "Bearer cust-token-2"}

    cats = {
        c["code"]: c["id"]
        for c in client.get("/api/v1/support/admin/categories", headers=ops).json()
    }
    return {
        "app": app,
        "client": client,
        "db_path": db_path,
        "cats": cats,
        "ops": ops,
        "sup": sup,
        "fin": fin,
        "comp": comp,
        "tech": tech,
        "care": care,
        "super": super_h,
        "part1": part1,
        "cust1": cust1,
        "cust2": cust2,
    }


def _seed_diverse_tickets(env) -> dict:
    c: TestClient = env["client"]
    cats = env["cats"]
    cust1 = env["cust1"]
    cust2 = env["cust2"]
    ops = env["ops"]

    # 1. Brand A (PureFuel) delivery ticket with breached SLA
    t_pf_1 = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust1,
        json={
            "category_id": cats["DELIVERY"],
            "domain_category": "DELIVERY",
            "subject": "Late whey delivery package",
            "description": "Waiting on PureFuel whey parcel",
            "source_channel": "FLUTTER_APP",
            "priority": "P1",
            "severity": "HIGH",
            "idempotency_key": "adm-t-pf1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-deliv-1", "partner_id": "partner-1"}],
        },
    ).json()

    # 2. Brand B (HydroSip) damaged product ticket (formula injection subject tested too!)
    r_hs = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust1,
        json={
            "category_id": cats["COMMERCE"],
            "domain_category": "COMMERCE",
            "subject": "=CMD|' /C calc'!A0 Damaged HydroSip lid",
            "description": "Leak near seal",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "adm-t-hs1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dmg-1", "partner_id": "partner-1"}],
        },
    )
    assert r_hs.status_code == 201, r_hs.text
    t_hs_1 = r_hs.json()

    # 3. Multi-brand ticket spanning PureFuel + HydroSip
    t_multi = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust1,
        json={
            "category_id": cats["COMMERCE"],
            "domain_category": "COMMERCE",
            "subject": "Combo order missing item",
            "description": "Both items delayed together",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "adm-t-multi",
            "entity_links": [
                {"entity_type": "ORDER", "entity_id": "ord-deliv-1", "line_id": "ln-d1", "partner_id": "partner-1"},
                {"entity_type": "ORDER", "entity_id": "ord-dmg-1", "line_id": "ln-d2", "partner_id": "partner-1"},
            ],
        },
    ).json()

    # 4. P0 Food Safety ticket
    t_p0 = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust1,
        json={
            "category_id": cats["FOOD_SAFETY"],
            "domain_category": "FOOD_SAFETY",
            "subject": "Safety seal broken and odd odour",
            "description": "Urgent P0 food safety complaint",
            "source_channel": "FLUTTER_APP",
            "priority": "P0",
            "severity": "CRITICAL",
            "idempotency_key": "adm-t-p0",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dmg-1", "partner_id": "partner-1"}],
        },
    ).json()

    # 5. Unattributed commerce issue (cust2 ord-cust2-1 has no catalog brand record, even if text mentions PureFuel!)
    t_unattrib = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust2,
        json={
            "category_id": cats["COMMERCE"],
            "domain_category": "COMMERCE",
            "subject": "PureFuel mentioned in text only without attribution",
            "description": "Order issue with no catalog attribution",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "adm-t-unattr",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-cust2-1"}],
        },
    ).json()

    # 6. Non-brand orderless payment ticket with proposed refund action
    t_pay = c.post(
        "/api/v1/support/customer/tickets",
        headers=cust1,
        json={
            "category_id": cats["PAYMENT"],
            "domain_category": "PAYMENTS",
            "subject": "PureFuel UPI debit missing",
            "description": "Orderless payment complaint",
            "source_channel": "FLUTTER_APP",
            "priority": "P1",
            "severity": "HIGH",
            "idempotency_key": "adm-t-pay",
            "entity_links": [{"entity_type": "PAYMENT", "entity_id": "pay-1"}],
        },
    ).json()
    act_r = c.post(
        f"/api/v1/support/admin/tickets/{t_pay['id']}/actions",
        headers=ops,
        json={
            "action_type": "CUSTOMER_REFUND",
            "command_key": "adm-cmd-refund-1",
            "reason": "Propose refund for failed order",
            "amount": "250.00",
            "currency": "INR",
            "order_id": "ord-deliv-1",
            "payment_id": "pay-1",
        },
    )
    assert act_r.status_code in (200, 201), act_r.text

    # Mark FIRST_RESPONSE SLA on t_pf_1 as BREACHED and t_hs_1 as AT_RISK directly in ref DB for drill-down tests
    conn = sqlite3.connect(str(env["db_path"]))
    conn.execute(
        "UPDATE sla_instances SET state = 'BREACHED', breached_at = '2026-12-16T01:00:00Z' WHERE ticket_id = ? AND timer_type = 'FIRST_RESPONSE'",
        (t_pf_1["id"],),
    )
    conn.execute(
        "UPDATE sla_instances SET state = 'AT_RISK' WHERE ticket_id = ? AND timer_type = 'FIRST_RESPONSE'",
        (t_hs_1["id"],),
    )
    conn.commit()
    conn.close()

    return {
        "pf1": t_pf_1,
        "hs1": t_hs_1,
        "multi": t_multi,
        "p0": t_p0,
        "unattrib": t_unattrib,
        "pay": t_pay,
    }


def test_brand_and_category_filter_no_text_inference(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # OR within brands (brand-purefuel OR brand-hydrosip), AND with domain DELIVERY -> matches only pf1
    res = c.post(
        "/api/v1/support/admin/tickets/search",
        headers=env["ops"],
        json={"brands": ["brand-purefuel", "brand-hydrosip"], "domains": ["DELIVERY"]},
    )
    assert res.status_code == 200
    ids = {item["id"] for item in res.json()["items"]}
    assert ids == {t["pf1"]["id"]}

    # Text mentioning "PureFuel" on unattributed/payment tickets must NEVER match brand-purefuel filter
    res_b = c.post(
        "/api/v1/support/admin/tickets/search",
        headers=env["ops"],
        json={"brands": ["brand-purefuel"]},
    )
    b_ids = {item["id"] for item in res_b.json()["items"]}
    assert t["unattrib"]["id"] not in b_ids
    assert t["pay"]["id"] not in b_ids
    assert {t["pf1"]["id"], t["multi"]["id"]} == b_ids


def test_combined_brand_payment_and_sla_filters(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # Combined brand + breached SLA
    r1 = c.post(
        "/api/v1/support/admin/tickets/search",
        headers=env["ops"],
        json={"brands": ["brand-purefuel"], "sla_states": ["BREACHED"]},
    )
    assert r1.status_code == 200
    assert [x["id"] for x in r1.json()["items"]] == [t["pf1"]["id"]]

    # Payment PROPOSED state
    r2 = c.post(
        "/api/v1/support/admin/tickets/search",
        headers=env["ops"],
        json={"payment_states": ["PROPOSED"], "domains": ["PAYMENTS"]},
    )
    assert r2.status_code == 200
    assert [x["id"] for x in r2.json()["items"]] == [t["pay"]["id"]]


def test_multi_brand_ticket_deduplication_and_clock_separation(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    b = c.get("/api/v1/support/admin/buckets", headers=env["ops"], params={"dimension": "BRAND"})
    assert b.status_code == 200
    body = b.json()
    # Multi-brand ticket appears in both Brand A & Brand B, so sum of memberships > unique tickets!
    by_key = {row["bucket_key"]: row for row in body["buckets"]}
    assert t["multi"]["id"] in by_key["brand-purefuel"]["ticket_ids"]
    assert t["multi"]["id"] in by_key["brand-hydrosip"]["ticket_ids"]
    assert body["sum_bucket_memberships"] > body["total_distinct_tickets"]
    assert body["total_distinct_tickets"] == 6
    assert body["total_sla_clocks"] >= 12


def test_unattributed_and_non_brand_separation(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    b = c.get("/api/v1/support/admin/buckets", headers=env["ops"], params={"dimension": "BRAND"}).json()
    by_key = {row["bucket_key"]: row for row in b["buckets"]}
    assert "UNATTRIBUTED" in by_key and t["unattrib"]["id"] in by_key["UNATTRIBUTED"]["ticket_ids"]
    assert "BRAND_NOT_APPLICABLE" in by_key and t["pay"]["id"] in by_key["BRAND_NOT_APPLICABLE"]["ticket_ids"]


def test_bucket_membership_updates_after_ticket_transition(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    tid = t["unattrib"]["id"]
    ver = t["unattrib"]["row_version"]
    for st, extra in [("TRIAGED", {}), ("IN_PROGRESS", {}), ("RESOLVED", {"resolution_code": "EXPLAINED"})]:
        r = c.post(
            f"/api/v1/support/admin/tickets/{tid}/transition",
            headers=env["ops"],
            json={"to_status": st, "expected_row_version": ver, "reason": "Resolved cleanly", **extra},
        )
        assert r.status_code == 200, r.text
        ver = r.json()["row_version"]

    b = c.get("/api/v1/support/admin/buckets", headers=env["ops"], params={"dimension": "BRAND"}).json()
    by_key = {row["bucket_key"]: row for row in b["buckets"]}
    assert "UNATTRIBUTED" not in by_key


def test_p0_safety_prioritization_and_sla_breach_drill_down(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    intel = c.get("/api/v1/support/admin/dashboard/intelligence", headers=env["ops"])
    assert intel.status_code == 200
    body = intel.json()
    buckets = body["priority_buckets"]
    assert len(buckets) >= 3
    # P0 safety must rank first deterministically
    assert buckets[0]["bucket_id"] == "prio:p0-safety"
    assert buckets[0]["p0_p1_count"] >= 1
    assert body["indicators"]["sla_breached"] == 1
    assert body["indicators"]["sla_approaching_breach"] == 1
    assert body["indicators"]["financial_approvals_and_uncertain"] == 1

    # Reconcile dashboard/summary pending_approvals == intelligence indicator
    summary = c.get("/api/v1/support/admin/dashboard/summary", headers=env["ops"]).json()
    assert summary["pending_approvals"] == body["indicators"]["financial_approvals_and_uncertain"] == 1

    # Drill-down SLA breached preset returns pf1 cleanly
    breach_bucket = next(x for x in buckets if x["bucket_id"] == "sla:breached")
    drill = c.post("/api/v1/support/admin/tickets/search", headers=env["ops"], json=breach_bucket["filter_preset"]).json()
    assert [x["id"] for x in drill["items"]] == [t["pf1"]["id"]]


def test_bulk_assignment_escalation_stale_conflict_and_financial_block(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    t = _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # Bulk financial/resolution operations strictly prohibited
    for forbidden in ("REFUND", "APPROVE", "AUTO_RESOLVE"):
        r_forbid = c.post(
            "/api/v1/support/admin/tickets/bulk-operations",
            headers=env["super"],
            json={
                "operation": forbidden,
                "items": [{"ticket_id": t["pf1"]["id"], "expected_row_version": t["pf1"]["row_version"]}],
                "reason": "Should be forbidden",
            },
        )
        assert r_forbid.status_code in (403, 409, 422)

    # Bulk assign with one valid row_version and one stale row_version
    res = c.post(
        "/api/v1/support/admin/tickets/bulk-operations",
        headers=env["ops"],
        json={
            "operation": "ASSIGN",
            "queue_id": "default",
            "agent_id": "care-1",
            "items": [
                {"ticket_id": t["pf1"]["id"], "expected_row_version": t["pf1"]["row_version"]},
                {"ticket_id": t["hs1"]["id"], "expected_row_version": 999},
            ],
            "reason": "Assign batch to general queue",
        },
    )
    assert res.status_code == 200, res.text
    out = res.json()
    assert out["succeeded"] == 1 and out["conflicts"] == 1
    by_tid = {o["ticket_id"]: o for o in out["outcomes"]}
    assert by_tid[t["pf1"]["id"]]["status"] == "SUCCESS"
    assert by_tid[t["hs1"]["id"]]["status"] == "CONFLICT"

    # Bulk escalate pf1 at updated row_version
    new_ver = by_tid[t["pf1"]["id"]]["new_row_version"]
    esc = c.post(
        "/api/v1/support/admin/tickets/bulk-operations",
        headers=env["sup"],
        json={
            "operation": "ESCALATE",
            "target_level": 2,
            "items": [{"ticket_id": t["pf1"]["id"], "expected_row_version": new_ver}],
            "reason": "SLA breach escalation",
        },
    )
    assert esc.status_code == 200 and esc.json()["succeeded"] == 1

    # Audit log preserved for escalated ticket
    aud = c.get(f"/api/v1/support/admin/tickets/{t['pf1']['id']}/audit", headers=env["ops"]).json()
    actions = {a["action"] for a in aud}
    assert "BULK_TICKET_ESCALATED" in actions


def test_unauthorized_bucket_and_export_access_isolation(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # Customers denied buckets, intelligence, search, views, exports
    assert c.get("/api/v1/support/admin/buckets", headers=env["cust1"]).status_code == 403
    assert c.post("/api/v1/support/admin/tickets/search", headers=env["cust1"], json={}).status_code == 403
    assert c.post(
        "/api/v1/support/admin/exports",
        headers=env["cust1"],
        json={"dataset": "TICKETS", "export_format": "CSV"},
    ).status_code == 403

    # Care agent denied FINANCIAL_RESOLUTIONS & AUDIT_HISTORY exports
    assert c.post(
        "/api/v1/support/admin/exports",
        headers=env["care"],
        json={"dataset": "FINANCIAL_RESOLUTIONS", "export_format": "CSV"},
    ).status_code == 403
    assert c.post(
        "/api/v1/support/admin/exports",
        headers=env["care"],
        json={"dataset": "AUDIT_HISTORY", "export_format": "CSV"},
    ).status_code == 403

    # Partner-1 bucket excludes cust2 unattributed orderless foreign tickets
    pb = c.get("/api/v1/support/admin/buckets", headers=env["part1"], params={"dimension": "BRAND"}).json()
    assert pb["total_distinct_tickets"] == 4


def test_all_15_default_reports_date_ranges_and_grouping(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    _seed_diverse_tickets(env)
    c: TestClient = env["client"]
    q = "from_utc=2026-11-01T00:00:00Z&to_utc=2027-01-01T00:00:00Z"

    for slug in (
        "daily-operations",
        "volume",
        "ageing",
        "resolution-performance",
        "sla-compliance",
        "agents-queues",
        "brands",
        "partners",
        "skus",
        "product-safety",
        "payment-refunds",
        "financial-exposure",
        "callbacks",
        "csat",
        "automation",
        "notifications",
    ):
        r = c.get(f"/api/v1/support/admin/reports/{slug}?{q}&group_by=priority", headers=env["super"])
        assert r.status_code == 200, f"{slug} failed: {r.text}"
        assert isinstance(r.json(), dict)

    # Verify ageing & brands contents specifically (resolving prior 404/JSON issues)
    ag = c.get(f"/api/v1/support/admin/reports/ageing?{q}&group_by=priority", headers=env["ops"]).json()
    assert ag["open_tickets"] == 6
    assert any(g["group"] == "P0" for g in ag["by_group"])

    br = c.get(f"/api/v1/support/admin/reports/brands?{q}", headers=env["ops"]).json()
    assert br["distinct_tickets"] == 6
    assert any(i["brand_id"] == "brand-purefuel" for i in br["items"])

    # Invalid inverted range rejected 422
    assert c.get(
        "/api/v1/support/admin/reports/ageing?from_utc=2027-01-01T00:00:00Z&to_utc=2026-01-01T00:00:00Z",
        headers=env["ops"],
    ).status_code == 422


def test_saved_views_personal_default_and_isolation(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    c: TestClient = env["client"]

    v1 = c.post(
        "/api/v1/support/admin/views",
        headers=env["ops"],
        json={
            "scope_type": "TICKET_QUEUE",
            "name": "PureFuel Breaches",
            "is_personal_default": True,
            "filters": {"brands": ["brand-purefuel"], "sla_states": ["BREACHED"]},
        },
    )
    assert v1.status_code == 201
    vid = v1.json()["id"]

    # Ops sees saved view; Sup does not see ops personal view or delete it
    assert len(c.get("/api/v1/support/admin/views", headers=env["ops"]).json()) == 1
    assert len(c.get("/api/v1/support/admin/views", headers=env["sup"]).json()) == 0
    assert c.delete(f"/api/v1/support/admin/views/{vid}", headers=env["sup"]).status_code == 404
    assert c.delete(f"/api/v1/support/admin/views/{vid}", headers=env["ops"]).status_code == 200


def test_download_file_validity_formula_protection_and_redaction(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # 1. CSV validity & formula injection protection
    ex_csv = c.post(
        "/api/v1/support/admin/exports",
        headers=env["ops"],
        json={"dataset": "TICKETS", "export_format": "CSV"},
    ).json()
    dl_csv = c.get(f"/api/v1/support/admin/exports/{ex_csv['id']}/download", headers=env["ops"])
    assert dl_csv.status_code == 200
    assert dl_csv.headers["content-disposition"].startswith("attachment;")
    parsed = list(csv.reader(io.StringIO(dl_csv.text)))
    assert len(parsed) == 7  # header + 6 tickets

    # Explicit formula cell check using exporters module directly too
    from customer_support.domain.admin_ops.exporters import render_csv_bytes, render_xlsx_bytes
    csv_bytes = render_csv_bytes(["subject", "notes"], [{"subject": "=CMD|'x'!A0", "notes": "+SUM(1,2)"}]).decode("utf-8")
    assert "'=CMD|'x'!A0" in csv_bytes and "'+SUM(1,2)" in csv_bytes

    # 2. XLSX valid OOXML ZIP check
    ex_xlsx = c.post(
        "/api/v1/support/admin/exports",
        headers=env["ops"],
        json={"dataset": "BRAND_PRODUCT_SKU", "export_format": "XLSX"},
    ).json()
    dl_xlsx = c.get(f"/api/v1/support/admin/exports/{ex_xlsx['id']}/download", headers=env["ops"])
    assert dl_xlsx.status_code == 200
    with zipfile.ZipFile(io.BytesIO(dl_xlsx.content), "r") as zf:
        assert "xl/worksheets/sheet1.xml" in zf.namelist()

    # 3. PDF valid header & EOF check
    ex_pdf = c.post(
        "/api/v1/support/admin/exports",
        headers=env["ops"],
        json={"dataset": "SAFETY_INCIDENTS", "export_format": "PDF"},
    ).json()
    dl_pdf = c.get(f"/api/v1/support/admin/exports/{ex_pdf['id']}/download", headers=env["ops"])
    assert dl_pdf.status_code == 200
    assert dl_pdf.content.startswith(b"%PDF-1.4") and b"%%EOF" in dl_pdf.content

    # 4. Callback JSON export redacts raw phone numbers
    c.post(
        "/api/v1/support/customer/callbacks",
        headers=env["cust1"],
        json={"contact_ref": "cref-cust-demo-1", "explicit_consent_confirmed": True, "customer_timezone": "Asia/Kolkata", "idempotency_key": "exp-cb-1"},
    )
    ex_json = c.post(
        "/api/v1/support/admin/exports",
        headers=env["ops"],
        json={"dataset": "CALLBACKS", "export_format": "JSON"},
    ).json()
    dl_json = c.get(f"/api/v1/support/admin/exports/{ex_json['id']}/download", headers=env["ops"]).json()
    assert all("98765" not in str(r) for r in dl_json["rows"])


def test_export_expiry_cancel_and_revoked_permission_on_download(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    _seed_diverse_tickets(env)
    c: TestClient = env["client"]

    # Finance admin creates FINANCIAL_RESOLUTIONS export
    ex_fin = c.post(
        "/api/v1/support/admin/exports",
        headers=env["fin"],
        json={"dataset": "FINANCIAL_RESOLUTIONS", "export_format": "CSV"},
    ).json()
    assert ex_fin["status"] == "READY"

    # Cross-actor (care agent) denied download
    assert c.get(f"/api/v1/support/admin/exports/{ex_fin['id']}/download", headers=env["care"]).status_code == 403

    # Cancel prevents download
    c.post(f"/api/v1/support/admin/exports/{ex_fin['id']}/cancel", headers=env["fin"])
    assert c.get(f"/api/v1/support/admin/exports/{ex_fin['id']}/download", headers=env["fin"]).status_code == 409

    # Role revocation between export creation and download fails closed (AuthorizationDeniedError)
    ex_fin2 = c.post(
        "/api/v1/support/admin/exports",
        headers=env["fin"],
        json={"dataset": "FINANCIAL_RESOLUTIONS", "export_format": "CSV"},
    ).json()
    from customer_support.domain.models import SupportPrincipal
    from customer_support.domain.enums import PrincipalType, SupportRole
    from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository
    from customer_support.persistence.sqlite_admin_ops import SQLiteAdminOpsRepository
    from customer_support.domain.admin_ops.service import AdminOpsService
    from customer_support.domain.errors import AuthorizationDeniedError
    downgraded = SupportPrincipal(actor_id="fin-1", actor_type=PrincipalType.ADMIN, role=SupportRole.CUSTOMER_CARE)
    adm_svc = AdminOpsService(SQLiteAdminOpsRepository(SQLiteReferenceTicketRepository(str(env["db_path"]), allow_test_reference=True)))
    with pytest.raises(AuthorizationDeniedError):
        asyncio.run(adm_svc.download_export(downgraded, ex_fin2["id"]))

    # Expired export rejected on download
    ex_exp = c.post(
        "/api/v1/support/admin/exports",
        headers=env["ops"],
        json={"dataset": "TICKETS", "export_format": "CSV"},
    ).json()
    conn = sqlite3.connect(str(env["db_path"]))
    conn.execute("UPDATE admin_export_jobs SET expires_at = '2020-01-01T00:00:00Z' WHERE id = ?", (ex_exp["id"],))
    conn.commit()
    conn.close()
    assert c.get(f"/api/v1/support/admin/exports/{ex_exp['id']}/download", headers=env["ops"]).status_code == 409


def test_catalog_attribution_fail_closed_in_production() -> None:
    fc = FailClosedCatalogAttributionProvider()
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(fc.get_entity_attribution(EntityType.ORDER, "ord-1"))

    ca = CanonicalCatalogAttributionAdapter()
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(ca.get_entity_attribution(EntityType.ORDER, "ord-1"))


def test_safety_priority_consistency_and_non_urgent_separation(tmp_path: Path) -> None:
    env = _setup_admin_ext_app(tmp_path)
    c: TestClient = env["client"]
    cats = env["cats"]

    # Seed an explicit non-safety-critical FOOD_SAFETY subcategory/category (e.g., general allergen info query)
    non_urgent_cat = c.post(
        "/api/v1/support/admin/categories",
        headers=env["ops"],
        json={
            "code": "FOOD_SAFETY_INFO",
            "name": "Ingredient & Allergen Enquiry",
            "domain_category": "FOOD_SAFETY",
            "default_priority": "P2",
            "default_severity": "MEDIUM",
            "default_policy_id": "pol-default",
            "is_safety_critical": False,
        },
    ).json()["id"]
    env["app"].state.qa_support_refs["pol"].register_policy(
        policy_id="pol-default",
        policy_version_id="pol-default-v1",
        version=1,
        rules={"auto": True},
        category_id=non_urgent_cat,
    )

    # 1. Non-urgent FOOD_SAFETY ticket stays P2 and MUST NOT inflate P0 Safety Escalations
    t_info_resp = c.post(
        "/api/v1/support/customer/tickets",
        headers=env["cust1"],
        json={
            "category_id": non_urgent_cat,
            "domain_category": "FOOD_SAFETY",
            "subject": "Allergen label question",
            "description": "Does this batch use soy lecithin?",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "safe-nonurgent-1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-deliv-1", "partner_id": "partner-1"}],
        },
    )
    assert t_info_resp.status_code == 201, t_info_resp.text
    t_info = t_info_resp.json()
    assert t_info["priority"] == "P2"

    intel_mid = c.get("/api/v1/support/admin/dashboard/intelligence", headers=env["ops"]).json()
    assert intel_mid["indicators"]["p0_safety"] == 0
    assert not any(b["bucket_id"] == "prio:p0-safety" for b in intel_mid["priority_buckets"])

    cat_buckets = c.get("/api/v1/support/admin/buckets?dimension=ISSUE_CATEGORY", headers=env["ops"]).json()["buckets"]
    fs_cat_bucket = next(b for b in cat_buckets if b["bucket_key"] == "FOOD_SAFETY")
    assert fs_cat_bucket["distinct_ticket_count"] == 1
    assert fs_cat_bucket["p0_p1_count"] == 0

    # 2. Urgent safety-critical category (FOOD_SAFETY is_safety_critical=True) promotes even when caller omits priority (default P3)
    t_urgent_resp = c.post(
        "/api/v1/support/customer/tickets",
        headers=env["cust1"],
        json={
            "category_id": cats["FOOD_SAFETY"],
            "domain_category": "FOOD_SAFETY",
            "subject": "Contaminated seal hazard",
            "description": "Foreign particle observed on broken seal",
            "source_channel": "FLUTTER_APP",
            "idempotency_key": "safe-urgent-1",
            "entity_links": [{"entity_type": "ORDER", "entity_id": "ord-dmg-1", "partner_id": "partner-1"}],
        },
    )
    assert t_urgent_resp.status_code == 201, t_urgent_resp.text
    t_urgent = t_urgent_resp.json()
    assert t_urgent["priority"] == "P0"

    intel_after = c.get("/api/v1/support/admin/dashboard/intelligence", headers=env["ops"]).json()
    assert intel_after["indicators"]["p0_safety"] == 1
    p0_bucket = next(b for b in intel_after["priority_buckets"] if b["bucket_id"] == "prio:p0-safety")
    assert p0_bucket["distinct_open_ticket_count"] == 1
    assert p0_bucket["p0_p1_count"] == 1

    # Filtered queue drill-down matches dashboard & bucket count 1:1
    drill = c.post("/api/v1/support/admin/tickets/search", headers=env["ops"], json=p0_bucket["filter_preset"]).json()
    assert [x["id"] for x in drill["items"]] == [t_urgent["id"]]
    assert drill["items"][0]["priority"] == "P0"

    # Engagement suppression reflects safety escalation
    sup = c.get("/api/v1/support/customer/suppression-summary", headers=env["cust1"]).json()
    assert sup["suppression_status"] == "UNRESOLVED_COMPLAINT" and sup["has_safety_escalation"] is True
