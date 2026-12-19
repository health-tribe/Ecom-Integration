"""Comprehensive Phase 6A regression tests for RV-13..RV-23."""
import asyncio
import hashlib
import tempfile
import threading
import time
import unittest
from datetime import date, timedelta
from pathlib import Path

import httpcore
import httpx

from commerce_integrations.document_loader import (
    DocumentLoadError,
    PrivateDocumentLoader,
    _PinnedIPNetworkBackend,
    _is_public_ip,
)
from commerce_integrations.fulfilment import ShipmentPlan
from commerce_integrations.internal_inventory import (
    AuthorityConflictError,
    InsufficientStockError,
    InternalInventoryStore,
    InventoryError,
)
from commerce_integrations.manual_reports import (
    ManualReportFramework,
    ReportActorPrincipal,
    ReportFrameworkError,
)
from commerce_integrations.reference_store import LocalReconciliationStore, PersistentShipmentRepository
from commerce_integrations.routing import (
    CommercialPolicy,
    ProductCommercialOverride,
    RoutingError,
    snapshot_commercial_policy,
)
from commerce_integrations.shiprocket import Address, ForwardOrder, Line, Parcel, Scope


class Phase6AHardeningTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.reports = ManualReportFramework(Path(self.tmp.name) / "reports.db")
        self.inventory = InternalInventoryStore(Path(self.tmp.name) / "inventory.db")

    def test_rv13_awb_facility_duplicate_rebind_and_label_readiness(self):
        self.reports.seed_package("P1", "PK1", status="PACKED", facility_id="WH1")
        self.reports.seed_package("P1", "PK2", status="PACKED", facility_id="WH2")

        # Facility mismatch rejected
        p_wrong_fac = self.reports.preview_import(
            "P1", "WH1", "AWB_SHIPMENT_IMPORT", "1.0",
            "package_id,courier_name,awb,source_timestamp\nPK2,BlueDart,AWB-2,2026-12-19T01:00:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_wrong_fac.row_errors[0]["code"], "FACILITY_SCOPE_MISMATCH")

        # Valid AWB bind keeps status=PACKED and awb_assigned=1, label_ready=0
        p_ok = self.reports.preview_import(
            "P1", "WH1", "AWB_SHIPMENT_IMPORT", "1.0",
            "package_id,courier_name,awb,source_timestamp\nPK1,BlueDart,AWB-1,2026-12-19T01:00:00Z\n",
            actor_id="ops1",
        )
        res = self.reports.commit_import(p_ok.batch_id, actor_id="ops1")
        self.assertEqual(res["status"], "APPLIED")
        with self.reports._db() as c:
            pk1 = dict(c.execute("SELECT * FROM manual_package_states WHERE partner_id='P1' AND package_id='PK1'").fetchone())
        self.assertEqual(pk1["status"], "PACKED")
        self.assertEqual(pk1["awb_assigned"], 1)
        self.assertEqual(pk1["label_ready"], 0)

        # Duplicate AWB across packages rejected
        self.reports.seed_package("P1", "PK3", status="PACKED", facility_id="WH1")
        p_dup = self.reports.preview_import(
            "P1", "WH1", "AWB_SHIPMENT_IMPORT", "1.0",
            "package_id,courier_name,awb,source_timestamp\nPK3,BlueDart,AWB-1,2026-12-19T01:05:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_dup.row_errors[0]["code"], "DUPLICATE_AWB")

        # Unapproved rebind rejected
        p_rebind_fail = self.reports.preview_import(
            "P1", "WH1", "AWB_SHIPMENT_IMPORT", "1.0",
            "package_id,courier_name,awb,source_timestamp\nPK1,Delhivery,AWB-NEW,2026-12-19T01:10:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_rebind_fail.row_errors[0]["code"], "AWB_IMMUTABLE")

        # Explicit label publish requires %PDF- bytes, then approved rebind clears label_ready
        with self.assertRaises(ReportFrameworkError):
            self.reports.publish_package_label("P1", "WH1", "PK1", awb="AWB-1", storage_key="k1", pdf_bytes=b"NOTPDF")
        digest = self.reports.publish_package_label("P1", "WH1", "PK1", awb="AWB-1", storage_key="k1", pdf_bytes=b"%PDF-1.4\nlabel")
        self.assertEqual(len(digest), 64)

        with self.assertRaises(ReportFrameworkError):
            self.reports.approve_awb_rebind("P1", "WH1", "PK1", "AWB-NEW", requested_by="ops1", approved_by="ops1")
        self.reports.approve_awb_rebind("P1", "WH1", "PK1", "AWB-NEW", requested_by="ops1", approved_by="ops2")
        p_rebind_ok = self.reports.preview_import(
            "P1", "WH1", "AWB_SHIPMENT_IMPORT", "1.0",
            "package_id,courier_name,awb,source_timestamp\nPK1,Delhivery,AWB-NEW,2026-12-19T01:15:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_rebind_ok.valid_rows, 1)
        self.reports.commit_import(p_rebind_ok.batch_id, actor_id="ops1")
        with self.reports._db() as c:
            pk1_after = dict(c.execute("SELECT * FROM manual_package_states WHERE partner_id='P1' AND package_id='PK1'").fetchone())
        self.assertEqual(pk1_after["awb"], "AWB-NEW")
        self.assertEqual(pk1_after["label_ready"], 0)

    def test_rv14_tracking_facility_conflict_and_quarantine_audit(self):
        self.reports.seed_package("P1", "PK1", status="IN_TRANSIT", awb="AWB-1", facility_id="WH1", last_source_ts="2026-12-19T02:00:00+00:00")
        # Same-timestamp conflicting state -> CONFLICT_DATA and quarantined in manual_exceptions
        p = self.reports.preview_import(
            "P1", "WH1", "SHIPPING_DELIVERY_STATUS_IMPORT", "1.0",
            "package_id,awb,normalized_status,source_timestamp\nPK1,AWB-1,DELIVERED,2026-12-19T02:00:00Z\n",
            actor_id="maker",
        )
        self.assertEqual(p.failed_rows, 1)
        self.assertEqual(p.row_errors[0]["code"], "CONFLICT_DATA")
        res = self.reports.commit_import(p.batch_id, actor_id="checker")
        self.assertEqual(res["status"], "REJECTED")
        with self.reports._db() as c:
            ex = c.execute("SELECT error_code, phase FROM manual_exceptions WHERE batch_id=?", (p.batch_id,)).fetchall()
        self.assertGreaterEqual(len(ex), 1)

        # LocalReconciliationStore strict account/AWB/package match
        store = LocalReconciliationStore(Path(self.tmp.name) / "recon.db")
        store.seed_package("P1", "SO1", "PK1", "ACC1", "AWB-1")
        b = store.lookup_awb("ACC1", "AWB-1")
        store.enqueue_tracking(b, {"shipment_status_id": 7, "status": "DELIVERED", "source_timestamp": "2026-12-19T03:00:00Z"})
        with store._db() as c:
            c.execute("UPDATE packages SET awb='AWB-OTHER' WHERE package_id='PK1'")
        out = store.process_pending_tracking()
        self.assertEqual(out, [])
        with store._db() as c:
            self.assertEqual(c.execute("SELECT state FROM tracking_inbox").fetchone()[0], "DEAD_LETTER")

    def test_rv15_order_ack_uniqueness_and_conflict_guards(self):
        self.reports.export_orders_csv(
            "P1", "WH1",
            [{"sub_order_id": "SO-1", "sku_id": "SKU1", "quantity": 1, "city": "Mumbai", "state": "MH", "pincode": "400001", "payment_type": "PREPAID"},
             {"sub_order_id": "SO-2", "sku_id": "SKU1", "quantity": 1, "city": "Mumbai", "state": "MH", "pincode": "400001", "payment_type": "PREPAID"}],
            actor_id="ops1",
        )
        p1 = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-1,EXT-1,true,2026-12-19T01:00:00Z\n",
            actor_id="ops1",
        )
        self.reports.commit_import(p1.batch_id, actor_id="ops1")

        # Duplicate partner_order_ref for another sub-order rejected
        p_dup_ref = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-2,EXT-1,true,2026-12-19T02:00:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_dup_ref.row_errors[0]["code"], "DUPLICATE_PARTNER_REF")

        # Flipping ACCEPTED -> REJECTED even with newer timestamp rejected
        p_flip = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-1,EXT-1,false,2026-12-19T05:00:00Z\n",
            actor_id="ops1",
        )
        self.assertEqual(p_flip.row_errors[0]["code"], "CONFLICT_DATA")

    def test_rv16_valid_after_sales_and_settlement_with_policy_snapshot(self):
        self.reports.seed_package("P1", "PK-DLV", status="DELIVERED", awb="AWB-D", facility_id="WH1")
        p_ret = self.reports.preview_import(
            "P1", "WH1", "CANCEL_NDR_RTO_RETURN_IMPORT", "1.0",
            "package_id,event_type,reason,source_timestamp\nPK-DLV,RETURN,Damaged seal,2026-12-19T04:00:00Z\n",
            actor_id="maker",
        )
        self.assertEqual(p_ret.valid_rows, 1)
        r_ret = self.reports.commit_import(p_ret.batch_id, actor_id="checker")
        self.assertEqual(r_ret["status"], "APPLIED")
        with self.reports._db() as c:
            ev = dict(c.execute("SELECT * FROM manual_after_sales_evidence WHERE package_id='PK-DLV'").fetchone())
        self.assertEqual(ev["review_status"], "PENDING_REVIEW")
        self.assertEqual((ev["refund_triggered"], ev["reward_adjusted"], ev["wallet_debited"]), (0, 0, 0))

        # Policy-snapshotted settlement with approved adjustment
        self.reports.seed_suborder("P1", "SO-SET-1", facility_id="WH1")
        self.reports.seed_suborder_commercial_snapshot(
            "P1", "SO-SET-1",
            gross_paise=100000, commission_bps=1500, shipping_charge_paise=5000,
            approved_adjustment_paise=-1000, adjustment_type="WEIGHT_DISCREPANCY",
        )
        # 100000 - 5000 - 15000 + (-1000) = 79000
        p_set = self.reports.preview_import(
            "P1", "WH1", "BILLING_SETTLEMENT_IMPORT", "1.0",
            "sub_order_id,gross_paise,shipping_charge_paise,commission_paise,net_payable_paise\nSO-SET-1,100000,5000,15000,79000\n",
            actor_id="maker",
        )
        self.assertEqual(p_set.valid_rows, 1)
        r_set = self.reports.commit_import(p_set.batch_id, actor_id="checker")
        self.assertEqual(r_set["status"], "APPLIED")
        with self.reports._db() as c:
            rec = dict(c.execute("SELECT * FROM manual_settlement_records WHERE sub_order_id='SO-SET-1'").fetchone())
        self.assertEqual((rec["payout_triggered"], rec["refund_triggered"], rec["wallet_debited"]), (0, 0, 0))

    def test_rv17_reservation_lifecycle_release_replay_ttl_and_concurrency(self):
        self.inventory.configure_pool("P1", "WH1", "SKU1", "INTERNAL", on_hand_qty=5)

        # Bounded positive TTL enforced
        with self.assertRaises(InventoryError):
            self.inventory.reserve("P1", "WH1", "SKU1", "CK-BAD", 1, ttl_seconds=0, now=100)
        with self.assertRaises(InventoryError):
            self.inventory.reserve("P1", "WH1", "SKU1", "CK-BAD2", 1, ttl_seconds=99999, now=100)

        # Release and idempotent duplicate release
        r1 = self.inventory.reserve("P1", "WH1", "SKU1", "CK-REL", 2, ttl_seconds=60, now=100)
        rel1 = self.inventory.release_reservation(r1["reservation_id"], now=110)
        self.assertFalse(rel1["replayed"])
        rel2 = self.inventory.release_reservation(r1["reservation_id"], now=115)
        self.assertTrue(rel2["replayed"])
        self.assertEqual(self.inventory.get_snapshot("P1", "WH1", "SKU1").available_to_promise, 5)

        # Replay of released checkout_id blocked
        with self.assertRaises(AuthorityConflictError):
            self.inventory.reserve("P1", "WH1", "SKU1", "CK-REL", 2, ttl_seconds=60, now=120)

        # Expired commit creates late_payment_exceptions and unverified payment rejected
        r2 = self.inventory.reserve("P1", "WH1", "SKU1", "CK-EXP", 2, ttl_seconds=10, now=200)
        with self.assertRaises(AuthorityConflictError):
            self.inventory.commit_reservation(r2["reservation_id"], now=205, payment_verified=False)
        with self.assertRaises(AuthorityConflictError):
            self.inventory.commit_reservation(r2["reservation_id"], now=250, payment_ref="pay_late_1")
        resolved = self.inventory.resolve_late_payment_exception(r2["reservation_id"], action="APPROVED_REFUND", actor_id="fin1")
        self.assertEqual(resolved["status"], "RESOLVED")

        # Thread race for last 5 units (2 threads requesting 3 each -> exactly 1 succeeds)
        results = []
        errors = []
        barrier = threading.Barrier(2)

        def worker(ck):
            barrier.wait()
            try:
                results.append(self.inventory.reserve("P1", "WH1", "SKU1", ck, 3, ttl_seconds=60, now=300))
            except InsufficientStockError as exc:
                errors.append(str(exc))

        t1 = threading.Thread(target=worker, args=("CK-RACE-1",))
        t2 = threading.Thread(target=worker, args=("CK-RACE-2",))
        t1.start()
        t2.start()
        t1.join()
        t2.join()
        self.assertEqual(len(results), 1)
        self.assertEqual(len(errors), 1)
        self.assertEqual(self.inventory.get_snapshot("P1", "WH1", "SKU1").available_to_promise, 2)

    def test_rv18_shelf_life_recall_release_and_batch_transfer(self):
        self.inventory.configure_pool("P1", "WH1", "SKU1", "INTERNAL", on_hand_qty=10)
        self.inventory.configure_pool("P1", "WH2", "SKU1", "INTERNAL", on_hand_qty=0)
        self.inventory.configure_sku_shelf_life_rule("P1", "SKU1", min_shelf_life_days=30, actor_id="qa1")

        # Batch expiring in 10 days violates 30-day shelf-life rule
        ref_today = date(2026, 12, 19)
        s = self.inventory.register_batch_and_quarantine(
            "P1", "WH1", "SKU1", "B-NEAR", 4, expiry_date=ref_today + timedelta(days=10), as_of_date=ref_today
        )
        self.assertEqual(s.available_to_promise, 6)

        # Transfer of near-expiry batch blocked; valid fresh batch transfer succeeds
        with self.assertRaises(AuthorityConflictError):
            self.inventory.transfer_stock("P1", "WH1", "WH2", "SKU1", 2, actor_id="ops1", batch_code="B-NEAR", as_of_date=ref_today)

        self.inventory.register_batch_and_quarantine(
            "P1", "WH1", "SKU1", "B-FRESH", 6, expiry_date=ref_today + timedelta(days=180), as_of_date=ref_today
        )
        self.inventory.transfer_stock("P1", "WH1", "WH2", "SKU1", 2, actor_id="ops1", batch_code="B-FRESH", as_of_date=ref_today)
        self.assertEqual(self.inventory.get_snapshot("P1", "WH2", "SKU1", as_of_date=ref_today).on_hand_qty, 2)

        # Quarantine release requires independent QA and cannot release recalled batch
        self.inventory.register_batch_and_quarantine(
            "P1", "WH1", "SKU1", "B-FRESH", 4, expiry_date=ref_today + timedelta(days=180), quarantine=True, actor_id="qa1", as_of_date=ref_today
        )
        with self.assertRaises(AuthorityConflictError):
            self.inventory.release_batch_quarantine("P1", "WH1", "SKU1", "B-FRESH", actor_id="qa1", reason="self", as_of_date=ref_today)
        self.inventory.release_batch_quarantine("P1", "WH1", "SKU1", "B-FRESH", actor_id="qa2", reason="COA verified", as_of_date=ref_today)

        self.inventory.register_batch_and_quarantine(
            "P1", "WH1", "SKU1", "B-REC", 2, recall=True, actor_id="qa1", as_of_date=ref_today
        )
        with self.assertRaises(AuthorityConflictError):
            self.inventory.release_batch_quarantine("P1", "WH1", "SKU1", "B-REC", actor_id="qa2", reason="override", as_of_date=ref_today)

    def test_rv19_authority_generation_fencing_and_internal_enablement(self):
        self.inventory.configure_pool("P1", "WH1", "SKU1", "SHOPIFY", on_hand_qty=10)
        self.inventory.apply_external_observation("P1", "WH1", "SKU1", "SHOPIFY", 10, 500.0)
        switched = self.inventory.configure_pool("P1", "WH1", "SKU1", "INTERNAL")
        self.assertEqual(switched.authority_generation, 2)
        self.assertFalse(switched.authority_enabled)
        self.assertEqual(switched.available_to_promise, 0)

        # Stale generation / old provider rejected
        with self.assertRaises(AuthorityConflictError):
            self.inventory.apply_external_observation("P1", "WH1", "SKU1", "SHOPIFY", 8, 600.0, source_generation=1)

        # Complete staged switch to INTERNAL with verified count
        enabled = self.inventory.complete_authority_switch(
            "P1", "WH1", "SKU1", expected_generation=2, actor_id="ops1", internal_on_hand_qty=12
        )
        self.assertTrue(enabled.authority_enabled)
        self.assertEqual(enabled.available_to_promise, 12)
        # External observation stays advisory on INTERNAL pool
        self.assertEqual(
            self.inventory.apply_external_observation("P1", "WH1", "SKU1", "UNIWARE", 99, 700.0),
            "ADVISORY_ONLY_INTERNAL_AUTHORITATIVE",
        )
        self.assertEqual(self.inventory.get_snapshot("P1", "WH1", "SKU1").on_hand_qty, 12)

    def test_rv22_unapproved_commercial_policy_rejected(self):
        draft = CommercialPolicy(
            partner_id="P1", policy_version=1, commission_basis="MRP", commission_bps=1000,
            tax_allocation="GST_INCLUSIVE_SELLER", discount_allocation="BRAND_FUNDED",
            shipping_payer="CUSTOMER", reverse_shipping_payer="BRAND", rto_charge_payer="BRAND",
            return_eligible=True, return_window_days=7, free_shipping_threshold_paise=None,
            settlement_cycle_days=7, approval_status="DRAFT",
        )
        with self.assertRaises(RoutingError):
            snapshot_commercial_policy(
                order_id="ORD1", sku_id="SKU1", policy=draft,
                mrp_paise=1000, base_price_paise=900, active_selling_price_paise=900,
                order_item_id="ITEM1", quantity=1,
            )

    def test_rv23_exports_portal_rbac_formula_retry_and_retention(self):
        ops = ReportActorPrincipal("ops1", "OPERATIONS_ADMIN", frozenset({"P1"}), frozenset({"WH1"}))
        care = ReportActorPrincipal("care1", "CUSTOMER_CARE", frozenset({"P1"}), frozenset({"WH1"}))

        # RBAC blocks CUSTOMER_CARE and cross-partner
        with self.assertRaises(ReportFrameworkError):
            self.reports.export_inventory_csv("P1", "WH1", [{"sku_id": "SKU1", "on_hand": 5, "reserved": 1, "atp": 4}], actor_id="care1", principal=care)
        with self.assertRaises(ReportFrameworkError):
            self.reports.export_inventory_csv("P2", "WH1", [{"sku_id": "SKU1", "on_hand": 5, "reserved": 1, "atp": 4}], actor_id="ops1", principal=ops)

        # EXTERNAL_INVENTORY_EXPORT + formula neutralization + duplicate export replay
        bid, inv_csv = self.reports.export_inventory_csv(
            "P1", "WH1", [{"sku_id": "=CMD|calc", "on_hand": 5, "reserved": 1, "atp": 4}], actor_id="ops1", principal=ops
        )
        self.assertIn("'=CMD|calc", inv_csv)
        with self.assertRaises(ReportFrameworkError):
            self.reports.export_inventory_csv(
                "P1", "WH1", [{"sku_id": "=CMD|calc", "on_hand": 5, "reserved": 1, "atp": 4}], actor_id="ops1", principal=ops, reject_duplicate=True
            )

        # PARTNER_PORTAL_UPLOAD submission evidence
        exp_bid, _ = self.reports.export_orders_csv(
            "P1", "WH1",
            [{"sub_order_id": "SO-P1", "sku_id": "SKU1", "quantity": 1, "city": "Mumbai", "state": "MH", "pincode": "400001", "payment_type": "PREPAID"}],
            actor_id="ops1", principal=ops,
        )
        ev = self.reports.record_portal_submission_evidence(
            "P1", "WH1", exp_bid, portal_submission_ref="PORTAL-99", evidence_sha256="a" * 64, actor_id="ops1", principal=ops
        )
        self.assertFalse(ev["replayed"])
        with self.assertRaises(ReportFrameworkError):
            self.reports.record_portal_submission_evidence(
                "P1", "WH1", exp_bid, portal_submission_ref="PORTAL-OTHER", evidence_sha256="b" * 64, actor_id="ops1", principal=ops
            )

        # CSV formula injection on import blocked
        p_inj = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-P1,=HYPERLINK(),true,2026-12-19T01:00:00Z\n",
            actor_id="ops1", principal=ops,
        )
        self.assertEqual(p_inj.row_errors[0]["code"], "CSV_FORMULA_INJECTION")

        # Commit-time error recording + retry_failed_rows
        self.reports.seed_suborder("P1", "SO-RETRY", facility_id="WH1")
        p_race = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-RETRY,REF-R1,true,2026-12-19T01:00:00Z\n",
            actor_id="ops1", principal=ops,
        )
        # Simulate concurrent ACK landing before commit
        p_other = self.reports.preview_import(
            "P1", "WH1", "ORDER_ACK_IMPORT", "1.0",
            "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-RETRY,REF-R2,true,2026-12-19T02:00:00Z\n",
            actor_id="ops1", principal=ops,
        )
        self.reports.commit_import(p_other.batch_id, actor_id="ops1", principal=ops)
        c_race = self.reports.commit_import(p_race.batch_id, actor_id="ops1", principal=ops)
        self.assertEqual(c_race["status"], "REJECTED")
        self.assertEqual(len(c_race["commit_errors"]), 1)

        retry_preview = self.reports.retry_failed_rows(p_race.batch_id, actor_id="ops1", principal=ops)
        self.assertEqual(retry_preview.failed_rows, 1)

        # Retention purge scrubs raw_csv while keeping file_sha256
        purged = self.reports.purge_expired_raw_csv(as_of=time.time() + 100 * 86400)
        self.assertGreaterEqual(purged, 1)


class Phase6AAsyncDocumentLoaderTests(unittest.IsolatedAsyncioTestCase):
    async def test_rv20_non_global_ips_pinned_backend_mime_and_deadline(self):
        for bad_ip in ("100.64.0.1", "192.0.2.1", "198.18.0.1", "2001:db8::1", "::ffff:127.0.0.1", "fe80::1%eth0"):
            self.assertFalse(_is_public_ip(bad_ip), bad_ip)
        self.assertTrue(_is_public_ip("93.184.216.34"))

        # Pinned network backend dials pinned IP directly (no DNS rebinding) and rejects wrong host
        dialed = []

        class MockBackend(httpcore.AsyncNetworkBackend):
            async def connect_tcp(self, host, port, timeout=None, local_address=None, socket_options=None):
                dialed.append((host, port))
                raise OSError("mock stop after verify")

        pinned = _PinnedIPNetworkBackend("cdn.example.invalid", 443, ("93.184.216.34",), inner=MockBackend())
        with self.assertRaises(DocumentLoadError):
            await pinned.connect_tcp("cdn.example.invalid", 443)
        self.assertEqual(dialed, [("93.184.216.34", 443)])

        with self.assertRaises(DocumentLoadError):
            await pinned.connect_tcp("rebound.evil.invalid", 443)

        # Reject non-PDF Content-Type and oversized Content-Length without exposing signed URL token
        def public_dns(h, p):
            return [(2, 1, 6, "", ("93.184.216.34", 443))]

        loader_html = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            transport=httpx.MockTransport(lambda req: httpx.Response(200, content=b"%PDF-1.4\nok", headers={"content-type": "text/html"})),
            resolver=public_dns,
        )
        with self.assertRaises(DocumentLoadError) as ctx:
            await loader_html.fetch_pdf("https://cdn.example.invalid/label.pdf?X-Amz-Signature=SECRET_TOKEN")
        self.assertNotIn("SECRET_TOKEN", str(ctx.exception))

        # Reject slow stream exceeding total_timeout_seconds
        class SlowStream(httpx.AsyncByteStream):
            async def __aiter__(self):
                await asyncio.sleep(0.2)
                yield b"%PDF-1.4\n"

        loader_slow = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            transport=httpx.MockTransport(
                lambda req: httpx.Response(200, stream=SlowStream(), headers={"content-type": "application/pdf"})
            ),
            resolver=public_dns,
            total_timeout_seconds=0.05,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_slow.fetch_pdf("https://cdn.example.invalid/label.pdf")

    async def test_rv13_reference_store_duplicate_awb_and_tampered_blob(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = PersistentShipmentRepository(Path(tmp) / "ship.db")
            addr = Address("A", "Road", "Mumbai", "Maharashtra", "400001", "9000000000", "a@example.invalid")
            order = ForwardOrder(date(2026, 12, 19), addr, addr, (Line("SKU1", "Item", 1, 10000),), Parcel(100, 100, 50, 500), 0, 0, "Prepaid", True, 1)
            s1 = Scope("P1", "ACC", "WH1", "PKG1", "WH1-MUM", "400001", 1)
            s2 = Scope("P1", "ACC", "WH1", "PKG2", "WH1-MUM", "400001", 1)
            p1 = ShipmentPlan(s1, order, ("I1",), 10, True, "CODE", "Courier")
            p2 = ShipmentPlan(s2, order, ("I2",), 10, True, "CODE", "Courier")
            await repo.assert_plan(p1)
            await repo.assert_plan(p2)
            await repo.bind_order(s1, 101, 201)
            await repo.bind_order(s2, 102, 202)
            await repo.bind_awb(s1, 201, "AWB-DUP")
            from commerce_integrations.shiprocket import ReconciliationRequired
            with self.assertRaises(ReconciliationRequired):
                await repo.bind_awb(s2, 202, "AWB-DUP")

            await repo.publish_label(p1, 201, "AWB-DUP", b"%PDF-1.4\nvalid")
            with repo._db() as c:
                c.execute("UPDATE label_blobs SET pdf=? WHERE package_id='PKG1'", (b"%PDF-1.4\ntampered",))
            pkg = await repo.confirmed_package(s1)
            self.assertFalse(pkg["label_ready"])
