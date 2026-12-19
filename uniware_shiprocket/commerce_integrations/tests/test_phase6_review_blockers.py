"""Negative acceptance tests for Phase 5 handover.
Run from the extracted Phase 5 uniware_shiprocket directory:
PYTHONPATH=. python -m unittest discover -s /path/to/phase6_review_delivery -p 'test_phase6_review_blockers.py' -v
Only disposable SQLite and an in-process IP check. These are expected to fail against Phase 5.
"""
import tempfile
import unittest
from datetime import date
from pathlib import Path

from commerce_integrations.document_loader import _is_public_ip
from commerce_integrations.internal_inventory import AuthorityConflictError, InternalInventoryStore, InventoryError
from commerce_integrations.manual_reports import ManualReportFramework, ReportFrameworkError


class Phase6ReviewBlockers(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.reports = ManualReportFramework(Path(self.tmp.name) / "reports.db")
        self.inventory = InternalInventoryStore(Path(self.tmp.name) / "inventory.db")

    def submit(self, workflow, csv, checker="checker"):
        preview = self.reports.preview_import("P", "WH", workflow, "1.0", csv, actor_id="maker")
        try:
            result = self.reports.commit_import(preview.batch_id, actor_id=checker)
        except ReportFrameworkError:
            result = {"status": "REJECTED"}
        return preview, result

    def package(self, package_id):
        with self.reports._db() as c:
            return dict(c.execute("SELECT * FROM manual_package_states WHERE partner_id='P' AND package_id=?", (package_id,)).fetchone())

    def tracking(self, pkg, awb, status, ts):
        return self.submit("SHIPPING_DELIVERY_STATUS_IMPORT", f"package_id,awb,normalized_status,source_timestamp\n{pkg},{awb},{status},{ts}\n")

    def test_tst_p6_01_delivered_awb_immutable_and_not_label_ready(self):
        self.reports.seed_package("P", "PK", status="DELIVERED", awb="ORIGINAL")
        preview, _ = self.submit("AWB_SHIPMENT_IMPORT", "package_id,courier_name,awb,source_timestamp\nPK,Courier,NEW,not-a-date\n")
        self.assertEqual(preview.valid_rows, 0)
        self.assertEqual(self.package("PK")["status"], "DELIVERED")
        self.assertEqual(self.package("PK")["awb"], "ORIGINAL")

    def test_tst_p6_02_wrong_awb_must_not_advance_package(self):
        self.reports.seed_package("P", "PK", status="IN_TRANSIT", awb="MATCH")
        preview, _ = self.tracking("PK", "WRONG", "DELIVERED", "2026-12-19T00:00:00Z")
        self.assertEqual(preview.valid_rows, 0)
        self.assertEqual(self.package("PK")["status"], "IN_TRANSIT")

    def test_tst_p6_03_same_status_advanced_watermark_blocks_old_delivery(self):
        self.reports.seed_package("P", "PK", status="PICKED_UP", awb="AWB")
        self.tracking("PK", "AWB", "IN_TRANSIT", "2026-12-18T10:00:00Z")
        self.tracking("PK", "AWB", "IN_TRANSIT", "2026-12-18T12:00:00Z")
        self.tracking("PK", "AWB", "DELIVERED", "2026-12-18T11:00:00Z")
        self.assertEqual(self.package("PK")["status"], "IN_TRANSIT")
        self.assertEqual(self.package("PK")["last_source_ts"], "2026-12-18T12:00:00+00:00")

    def test_tst_p6_04_stale_ack_must_not_replace_accepted_order(self):
        self.reports.seed_suborder("P", "ORDER")
        cols = "sub_order_id,partner_order_ref,accepted,source_timestamp\n"
        self.submit("ORDER_ACK_IMPORT", cols + "ORDER,REF1,true,2026-12-19T00:00:00Z\n")
        p, _ = self.submit("ORDER_ACK_IMPORT", cols + "ORDER,REF2,false,2026-12-18T00:00:00Z\n")
        self.assertEqual(p.valid_rows, 0)
        with self.reports._db() as c:
            ack = c.execute("SELECT state,partner_order_ref FROM partner_suborder_acks WHERE partner_id='P' AND sub_order_id='ORDER'").fetchone()
            self.assertEqual(tuple(ack), ("ACCEPTED", "REF1"))

    def test_tst_p6_05_unknown_cancel_event_rejected(self):
        preview, result = self.submit("CANCEL_NDR_RTO_RETURN_IMPORT", "package_id,event_type,reason,source_timestamp\nNOT-EXIST,BOGUS,arbitrary,invalid\n")
        self.assertEqual(preview.valid_rows, 0)
        self.assertNotEqual(result["status"], "APPLIED")

    def test_tst_p6_06_unknown_inconsistent_settlement_rejected(self):
        preview, result = self.submit("BILLING_SETTLEMENT_IMPORT", "sub_order_id,gross_paise,shipping_charge_paise,commission_paise,net_payable_paise\nNOT-EXIST,10000,1000,2000,9999\n")
        self.assertEqual(preview.valid_rows, 0)
        self.assertNotEqual(result["status"], "APPLIED")

    def test_tst_p6_07_expired_reservation_cannot_commit(self):
        self.inventory.configure_pool("P", "WH", "SKU", "INTERNAL", on_hand_qty=5)
        r = self.inventory.reserve("P", "WH", "SKU", "CK", 2, ttl_seconds=10, now=100)
        try:
            self.inventory.commit_reservation(r["reservation_id"], now=999)
        except InventoryError:
            pass
        self.assertEqual(self.inventory.get_snapshot("P", "WH", "SKU").on_hand_qty, 5)

    def test_tst_p6_08_expired_batch_excluded_from_atp(self):
        self.inventory.configure_pool("P", "WH", "SKU", "INTERNAL", on_hand_qty=5)
        s = self.inventory.register_batch_and_quarantine("P", "WH", "SKU", "OLD", 5, expiry_date=date(2025, 1, 1))
        self.assertEqual(s.available_to_promise, 0)

    def test_tst_p6_09_recall_must_suspend_even_with_reservation(self):
        self.inventory.configure_pool("P", "WH", "SKU", "INTERNAL", on_hand_qty=5)
        self.inventory.reserve("P", "WH", "SKU", "CK", 3, now=100)
        try:
            self.inventory.register_batch_and_quarantine("P", "WH", "SKU", "RECALL", 5, recall=True, suspend_sku=True)
        except InventoryError:
            pass
        s = self.inventory.get_snapshot("P", "WH", "SKU")
        self.assertTrue(s.suspended)
        self.assertEqual(s.available_to_promise, 0)

    def test_tst_p6_10_authority_switch_freezes_until_fresh_snapshot(self):
        self.inventory.configure_pool("P", "WH", "SKU", "SHOPIFY", on_hand_qty=10)
        self.inventory.apply_external_observation("P", "WH", "SKU", "SHOPIFY", 10, 100)
        try:
            s = self.inventory.configure_pool("P", "WH", "SKU", "UNIWARE")
        except AuthorityConflictError:
            # A deliberate staged switch that requires fresh authoritative evidence is safe.
            return
        self.assertEqual(s.available_to_promise, 0)
        # The old provider's clock must not reject the newly authorized source.
        self.assertIn(self.inventory.apply_external_observation("P", "WH", "SKU", "UNIWARE", 1, 50), {"APPLIED", "UNCHANGED"})
        self.assertEqual(self.inventory.get_snapshot("P", "WH", "SKU").available_to_promise, 1)

    def test_tst_p6_11_non_global_ip_must_be_rejected(self):
        self.assertFalse(_is_public_ip("100.64.0.1"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
