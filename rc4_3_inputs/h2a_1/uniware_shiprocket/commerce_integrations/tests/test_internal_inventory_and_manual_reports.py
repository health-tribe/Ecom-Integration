import tempfile
import unittest
from datetime import date
from pathlib import Path

from commerce_integrations.internal_inventory import (
    AuthorityConflictError,
    InsufficientStockError,
    InternalInventoryStore,
)
from commerce_integrations.manual_reports import ManualReportFramework, ReportFrameworkError


class InternalInventoryTests(unittest.TestCase):
    def test_authority_prevents_double_counting_and_supports_reservations(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = InternalInventoryStore(Path(tmp) / "inv.db")
            snap = store.configure_pool("P1", "WH1", "SKU1", "INTERNAL", on_hand_qty=20, safety_stock_qty=2)
            self.assertEqual(snap.available_to_promise, 18)

            # External observation cannot double-count or overwrite INTERNAL authority
            outcome = store.apply_external_observation("P1", "WH1", "SKU1", "UNIWARE", 99, 100.0)
            self.assertEqual(outcome, "ADVISORY_ONLY_INTERNAL_AUTHORITATIVE")
            snap2 = store.get_snapshot("P1", "WH1", "SKU1")
            self.assertEqual(snap2.on_hand_qty, 20)
            self.assertEqual(snap2.external_observed_qty, 99)

            # Reserve 5 -> ATP 13, replay idempotent, expire on TTL
            res1 = store.reserve("P1", "WH1", "SKU1", "CHK-1", 5, ttl_seconds=60, now=1000.0)
            self.assertFalse(res1["replayed"])
            res1_dup = store.reserve("P1", "WH1", "SKU1", "CHK-1", 5, ttl_seconds=60, now=1005.0)
            self.assertTrue(res1_dup["replayed"])
            self.assertEqual(store.get_snapshot("P1", "WH1", "SKU1").available_to_promise, 13)

            # Switching authority while reserved must fail
            with self.assertRaises(AuthorityConflictError):
                store.configure_pool("P1", "WH1", "SKU1", "UNIWARE")

            # Expire reservation at t=1061 -> ATP back to 18
            self.assertEqual(store.expire_reservations(now=1061.0), 1)
            self.assertEqual(store.get_snapshot("P1", "WH1", "SKU1").available_to_promise, 18)

            # Reserve & commit -> on_hand drops cleanly
            res2 = store.reserve("P1", "WH1", "SKU1", "CHK-2", 4, ttl_seconds=60, now=1100.0)
            store.commit_reservation(res2["reservation_id"], now=1110.0)
            snap3 = store.get_snapshot("P1", "WH1", "SKU1")
            self.assertEqual(snap3.on_hand_qty, 16)
            self.assertEqual(snap3.reserved_qty, 0)

            # Quarantine batch -> reduces ATP; suspend -> ATP=0
            snap4 = store.register_batch_and_quarantine(
                "P1", "WH1", "SKU1", "BATCH-A", 6, expiry_date=date(2027, 1, 1), recall=True
            )
            self.assertEqual(snap4.available_to_promise, 8)  # 16 - 2 safety - 6 quarantined
            snap5 = store.register_batch_and_quarantine("P1", "WH1", "SKU1", "BATCH-A", 6, recall=True, suspend_sku=True)
            self.assertEqual(snap5.available_to_promise, 0)

    def test_warehouse_transfer_and_external_pool_watermark(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = InternalInventoryStore(Path(tmp) / "inv2.db")
            store.configure_pool("P1", "WH1", "SKU1", "INTERNAL", on_hand_qty=10)
            store.configure_pool("P1", "WH2", "SKU1", "INTERNAL", on_hand_qty=2)
            store.transfer_stock("P1", "WH1", "WH2", "SKU1", 4, actor_id="ops-1")
            self.assertEqual(store.get_snapshot("P1", "WH1", "SKU1").on_hand_qty, 6)
            self.assertEqual(store.get_snapshot("P1", "WH2", "SKU1").on_hand_qty, 6)

            with self.assertRaises(InsufficientStockError):
                store.transfer_stock("P1", "WH1", "WH2", "SKU1", 100, actor_id="ops-1")

            # External UNIWARE pool respects RV-01 watermark
            store.configure_pool("P2", "WH1", "SKU2", "UNIWARE")
            self.assertEqual(store.apply_external_observation("P2", "WH1", "SKU2", "UNIWARE", 5, 10.0), "APPLIED")
            self.assertEqual(store.apply_external_observation("P2", "WH1", "SKU2", "UNIWARE", 5, 30.0), "UNCHANGED")
            self.assertEqual(store.apply_external_observation("P2", "WH1", "SKU2", "UNIWARE", 1, 20.0), "STALE_IGNORED")
            self.assertEqual(store.get_snapshot("P2", "WH1", "SKU2").on_hand_qty, 5)


class ManualReportFrameworkTests(unittest.TestCase):
    def test_export_ack_preview_maker_checker_and_stale_guards(self):
        with tempfile.TemporaryDirectory() as tmp:
            fw = ManualReportFramework(Path(tmp) / "manual.db")
            batch_id, csv_out = fw.export_orders_csv(
                "P1",
                "WH1",
                [{"sub_order_id": "SO-1", "sku_id": "SKU1", "quantity": 2, "city": "Mumbai", "state": "MH", "pincode": "400001", "payment_type": "PREPAID", "health_assessment": "SECRET_PHI"}],
                actor_id="ops-1",
            )
            self.assertNotIn("SECRET_PHI", csv_out)
            with fw._db() as c:
                self.assertEqual(
                    c.execute("SELECT state FROM partner_suborder_acks WHERE sub_order_id='SO-1'").fetchone()[0],
                    "EXPORTED_AWAITING_ACK",
                )

            # Acknowledgement import promotes SO-1 to ACCEPTED
            ack_csv = "sub_order_id,partner_order_ref,accepted,source_timestamp\nSO-1,PARTNER-REF-1,true,2026-12-18T10:00:00Z\n"
            prev = fw.preview_import("P1", "WH1", "ORDER_ACK_IMPORT", "1.0", ack_csv, actor_id="ops-1")
            self.assertEqual(prev.valid_rows, 1)
            self.assertEqual(prev.failed_rows, 0)
            res = fw.commit_import(prev.batch_id, actor_id="ops-1")
            self.assertEqual(res["status"], "APPLIED")

            # Duplicate checksum rejected
            with self.assertRaises(ReportFrameworkError):
                fw.preview_import("P1", "WH1", "ORDER_ACK_IMPORT", "1.0", ack_csv, actor_id="ops-1")

            # Maker/checker enforced on inventory snapshot + partial stale rejection
            inv_csv1 = "sku_id,quantity,source_timestamp\nSKU1,12,2026-12-18T12:00:00Z\n"
            p1 = fw.preview_import("P1", "WH1", "INVENTORY_SNAPSHOT_IMPORT", "1.0", inv_csv1, actor_id="maker-1")
            with self.assertRaises(ReportFrameworkError):
                fw.commit_import(p1.batch_id, actor_id="maker-1")
            fw.commit_import(p1.batch_id, actor_id="checker-1")

            inv_csv2 = "sku_id,quantity,source_timestamp\nSKU1,3,2026-12-18T09:00:00Z\nSKU2,8,2026-12-18T13:00:00Z\n"
            p2 = fw.preview_import("P1", "WH1", "INVENTORY_SNAPSHOT_IMPORT", "1.0", inv_csv2, actor_id="maker-1")
            self.assertEqual(p2.stale_rows, 1)
            self.assertEqual(p2.valid_rows, 1)
            c2 = fw.commit_import(p2.batch_id, actor_id="checker-1")
            self.assertEqual(c2["status"], "PARTIAL_APPLIED")

            # Manual shipping status cannot regress RTO_IN_TRANSIT -> IN_TRANSIT
            fw.seed_package("P1", "PKG-RTO", status="RTO_IN_TRANSIT", awb="AWB9")
            bad_ship = "package_id,awb,normalized_status,source_timestamp\nPKG-RTO,AWB9,IN_TRANSIT,2026-12-18T15:00:00Z\n"
            p3 = fw.preview_import("P1", "WH1", "SHIPPING_DELIVERY_STATUS_IMPORT", "1.0", bad_ship, actor_id="maker-1")
            self.assertEqual(p3.failed_rows, 1)
            self.assertEqual(p3.row_errors[0]["code"], "STALE_DATA")
