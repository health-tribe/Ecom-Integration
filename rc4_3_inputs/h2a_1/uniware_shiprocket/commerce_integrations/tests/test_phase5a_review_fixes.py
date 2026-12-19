import tempfile
import unittest
from dataclasses import replace
from datetime import datetime, timezone
from pathlib import Path

import httpx
from fastapi import FastAPI
from fastapi.testclient import TestClient

from commerce_integrations.document_loader import DocumentLoadError, PrivateDocumentLoader
from commerce_integrations.reconciliation import (
    OrderLifecycleStatus,
    PackageFulfilmentStatus,
    aggregate_suborder_status,
    reconcile_inventory_observation,
    reconcile_shiprocket_tracking,
    summarize_suborder_packages,
)
from commerce_integrations.reference_store import LocalReconciliationStore, PersistentShipmentRepository
from commerce_integrations.routing import (
    CartLineRequest,
    CheckoutAllocationError,
    CommercialPolicy,
    Connection,
    PartnerWarehousePolicy,
    ProductCommercialOverride,
    Route,
    WarehouseRouteConfig,
    allocate_multi_brand_cart,
    snapshot_commercial_policy,
)
from commerce_integrations.shipping_webhook import create_tracking_router
from commerce_integrations.shiprocket import (
    Address,
    ForwardOrder,
    Line,
    Parcel,
    Scope,
    ScopeDenied,
    ShiprocketClient,
)
from commerce_integrations.fulfilment import ShipmentPlan

import sys
_HERE = Path(__file__).resolve()
_shopify = next(
    (p / sub for p in _HERE.parents for sub in ("shopify", "reference_checkout/shopify") if (p / sub / "connector").is_dir()),
    _HERE.parents[2] / "shopify",
)
sys.path.insert(0, str(_shopify))
from connector.operations import OperationLedger


class Phase5AReviewFixTests(unittest.TestCase):
    def test_rv01_inventory_watermark_preserved_when_qty_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = LocalReconciliationStore(Path(tmp) / "rv01.db")
            self.assertEqual(store.apply_inventory_observation("P1", "WH1", "SKU1", 5, 10.0), "APPLIED")
            self.assertEqual(store.apply_inventory_observation("P1", "WH1", "SKU1", 5, 30.0), "UNCHANGED")
            self.assertEqual(store.apply_inventory_observation("P1", "WH1", "SKU1", 1, 20.0), "STALE_IGNORED")
            with store._db() as c:
                row = c.execute("SELECT quantity, observed_at FROM inventory_snapshots").fetchone()
            self.assertEqual(row["quantity"], 5)
            self.assertEqual(row["observed_at"], 30.0)

            # Versionless receipt-time-only cannot overwrite authoritative snapshot
            res = reconcile_inventory_observation(
                current_quantity=5, last_observed_at=30.0, observed_quantity=2, observed_at=40.0, used_receipt_time_only=True
            )
            self.assertEqual(res.outcome, "CONFLICT_REVIEW")

    def test_rv02_rto_in_transit_cannot_regress_to_in_transit_without_timestamp(self):
        dec = reconcile_shiprocket_tracking(
            current_status=PackageFulfilmentStatus.RTO_IN_TRANSIT,
            last_source_ts=datetime(2026, 12, 18, 12, 0, tzinfo=timezone.utc),
            normalized_status="IN_TRANSIT",
            source_timestamp_raw=None,
        )
        self.assertEqual(dec.outcome, "STALE_IGNORED")
        self.assertEqual(dec.new_status, PackageFulfilmentStatus.RTO_IN_TRANSIT)

    def test_rv07_multi_package_loss_damage_rto_and_direction_isolation(self):
        self.assertEqual(
            aggregate_suborder_status([PackageFulfilmentStatus.LOST, PackageFulfilmentStatus.LOST]),
            OrderLifecycleStatus.LOST_OR_DAMAGED,
        )
        self.assertEqual(
            aggregate_suborder_status([PackageFulfilmentStatus.DELIVERED, PackageFulfilmentStatus.DAMAGED]),
            OrderLifecycleStatus.LOST_OR_DAMAGED,
        )
        self.assertEqual(
            aggregate_suborder_status([PackageFulfilmentStatus.DELIVERED, PackageFulfilmentStatus.RTO_DELIVERED]),
            OrderLifecycleStatus.DELIVERY_FAILED_OR_RTO,
        )
        agg = summarize_suborder_packages(
            [
                ("FORWARD", PackageFulfilmentStatus.DELIVERED),
                ("REVERSE", PackageFulfilmentStatus.IN_TRANSIT),
            ]
        )
        self.assertEqual(agg.status, OrderLifecycleStatus.DELIVERED)
        self.assertEqual(agg.total_forward_packages, 1)

    def test_rv08_warehouse_split_policy_and_stock_validation(self):
        oms = Connection("B1", "U1", "UNIWARE", 1)
        sr = Connection("B1", "S1", "SHIPROCKET", 1)
        routes = [
            Route("B1", "WH_WEST", "SKU1", oms, oms, oms, sr),
            Route("B1", "WH_NORTH", "SKU2", oms, oms, oms, sr),
        ]
        warehouses = [
            WarehouseRouteConfig("B1", "WH_WEST", "W1", "400001", priority=1),
            WarehouseRouteConfig("B1", "WH_NORTH", "N1", "110001", priority=2),
        ]
        stock = {("B1", "WH_WEST", "SKU1"): 5, ("B1", "WH_NORTH", "SKU2"): 3}

        with self.assertRaises(CheckoutAllocationError) as ctx:
            allocate_multi_brand_cart(
                [CartLineRequest("B1", "SKU1", 1), CartLineRequest("B1", "SKU2", 1)],
                routes,
                warehouses,
                partner_policies={"B1": PartnerWarehousePolicy("B1", split_across_warehouses=False)},
                available_stock=stock,
            )
        self.assertEqual(ctx.exception.code, "SINGLE_WAREHOUSE_SPLIT_NOT_ALLOWED")

        split = allocate_multi_brand_cart(
            [CartLineRequest("B1", "SKU1", 1), CartLineRequest("B1", "SKU2", 1)],
            routes,
            warehouses,
            partner_policies={"B1": PartnerWarehousePolicy("B1", split_across_warehouses=True)},
            available_stock=stock,
        )
        self.assertEqual([a.facility_id for a in split], ["WH_NORTH", "WH_WEST"])

    def test_rv09_commercial_policy_snapshot(self):
        policy = CommercialPolicy(
            partner_id="B1",
            policy_version=3,
            commission_basis="ACTIVE_SELLING_PRICE_AFTER_DISCOUNT",
            commission_bps=1500,
            tax_allocation="GST_INCLUSIVE_SELLER",
            discount_allocation="BRAND_FUNDED",
            shipping_payer="CUSTOMER",
            reverse_shipping_payer="BRAND",
            rto_charge_payer="BRAND",
            return_eligible=True,
            return_window_days=7,
            free_shipping_threshold_paise=99900,
            settlement_cycle_days=7,
        )
        ov = ProductCommercialOverride("B1", "SKU1", override_version=2, commission_bps=1250, return_window_days=14)
        snap = snapshot_commercial_policy(
            order_id="ORD-1",
            sku_id="SKU1",
            policy=policy,
            overrides=[ov],
            mrp_paise=100000,
            base_price_paise=90000,
            active_selling_price_paise=80000,
        )
        self.assertEqual(snap.commission_bps, 1250)
        self.assertEqual(snap.commission_base_paise, 80000)
        self.assertEqual(snap.commission_amount_paise, 10000)
        self.assertEqual(snap.return_window_days, 14)
        self.assertEqual(len(snap.snapshot_hash), 64)

    def test_rv10_unmapped_awb_quarantine_and_same_timestamp_conflict(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = LocalReconciliationStore(Path(tmp) / "rv10.db")
            store.seed_webhook_credential("opaque-endpoint-1", "ACC1", "secret-1")
            app = FastAPI()
            app.include_router(create_tracking_router(store))
            with TestClient(app) as client:
                r = client.post(
                    "/logistics/events/opaque-endpoint-1",
                    headers={"x-api-key": "secret-1"},
                    json={"awb": "DELAYED-AWB", "shipment_status_id": 18, "current_timestamp": "2026-12-18T10:00:00Z"},
                )
                self.assertEqual(r.status_code, 200)
            # Not bound to any package yet
            self.assertIsNone(store.lookup_awb("ACC1", "DELAYED-AWB"))

            # Authoritatively bind later -> quarantined event promotes and applies
            store.seed_package("P1", "SUB1", "PKG1", "ACC1", None)
            promoted = store.bind_package_awb("P1", "PKG1", "ACC1", "DELAYED-AWB")
            self.assertEqual(promoted, 1)
            res = store.process_pending_tracking()
            self.assertEqual(res[0]["package_status"], "IN_TRANSIT")

            # Same-timestamp conflicting status -> CONFLICT_REVIEW
            b = store.lookup_awb("ACC1", "DELAYED-AWB")
            store.enqueue_tracking(
                b,
                {"shipment_status_id": 17, "status": "OUT_FOR_DELIVERY", "source_timestamp": "2026-12-18T10:00:00Z"},
            )
            res2 = store.process_pending_tracking()
            self.assertEqual(res2[0]["outcome"], "CONFLICT_REVIEW")


class Phase5AAsyncReviewFixTests(unittest.IsolatedAsyncioTestCase):
    async def test_rv05_shared_logistics_account_isolation(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = OperationLedger(Path(tmp) / "ops.db")
            scope = Scope("P1", "CENTRAL_ACC", "WH1", "PKG1", "P1-MUM", "400001", 1)

            def handle(req):
                if req.url.path.endswith("/auth/login"):
                    return httpx.Response(200, json={"token": "tok"})
                if req.url.path.endswith("/settings/company/pickup"):
                    return httpx.Response(
                        200,
                        json={
                            "data": {
                                "shipping_address": [
                                    {"pickup_location": "P1-MUM", "pin_code": "400001", "address": "P1 WH"},
                                    {"pickup_location": "P2-BLR", "pin_code": "560001", "address": "P2 SECRET WH"},
                                ]
                            }
                        },
                    )
                if req.url.path.endswith("/ndr/all"):
                    return httpx.Response(
                        200,
                        json={
                            "data": [
                                {"awb": "AWB-P1", "channel_order_id": scope.source_id},
                                {"awb": "AWB-P2", "channel_order_id": "other-brand-order"},
                            ]
                        },
                    )
                if req.url.path.endswith("/shipments/201"):
                    return httpx.Response(200, json={"data": {"id": 201, "channel_order_id": "other-brand-order"}})
                raise AssertionError(req.url.path)

            client = ShiprocketClient(
                "CENTRAL_ACC",
                lambda: ("api@example.invalid", "pw"),
                ledger,
                lambda s, a, p: s.partner_id == "P1" and (a != "NDR_ITEM" or p.get("awb") == "AWB-P1"),
                transport=httpx.MockTransport(handle),
            )
            try:
                pickups = await client.get_pickup_locations(scope)
                self.assertEqual([w["pickup_location"] for w in pickups["data"]["shipping_address"]], ["P1-MUM"])
                ndrs = await client.ndr_all(scope)
                self.assertEqual([r["awb"] for r in ndrs["data"]], ["AWB-P1"])
                with self.assertRaises(ScopeDenied):
                    await client.get_shipment(scope, 201)
            finally:
                await client.close()

    async def test_rv06_awb_not_equal_label_ready(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = PersistentShipmentRepository(Path(tmp) / "ship.db")
            scope = Scope("P1", "ACC", "WH1", "PKG1", "WH1-MUM", "400001", 1)
            addr = Address("A", "Road", "Mumbai", "Maharashtra", "400001", "9000000000", "a@example.invalid")
            order = ForwardOrder(datetime(2026, 12, 18).date(), addr, addr, (Line("SKU1", "Item", 1, 10000),), Parcel(100, 100, 50, 500), 0, 0, "Prepaid", True, 1)
            plan = ShipmentPlan(scope, order, ("I1",), 10, True, "CODE", "Courier")
            await repo.assert_plan(plan)
            await repo.bind_order(scope, 101, 201)
            await repo.bind_awb(scope, 201, "AWB-1")
            pkg = await repo.confirmed_package(scope)
            self.assertTrue(pkg["awb_assigned"])
            self.assertFalse(pkg["label_ready"])
            await repo.publish_label(plan, 201, "AWB-1", b"%PDF-1.4\nvalid")
            pkg2 = await repo.confirmed_package(scope)
            self.assertTrue(pkg2["label_ready"])

    async def test_rv11_private_document_loader_ssrf_and_pdf_guards(self):
        def public_dns(h, p):
            return [(2, 1, 6, "", ("93.184.216.34", 443))]

        def private_dns(h, p):
            return [(2, 1, 6, "", ("127.0.0.1", 443))]

        loader_ok = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            transport=httpx.MockTransport(lambda req: httpx.Response(200, content=b"%PDF-1.4\nok", headers={"content-type": "application/pdf"})),
            resolver=public_dns,
        )
        doc = await loader_ok.fetch_pdf("https://cdn.example.invalid/label.pdf")
        self.assertEqual(doc.size_bytes, 11)

        with self.assertRaises(DocumentLoadError):
            await loader_ok.fetch_pdf("http://cdn.example.invalid/label.pdf")
        with self.assertRaises(DocumentLoadError):
            await loader_ok.fetch_pdf("https://evil.invalid/label.pdf")

        loader_ssrf = PrivateDocumentLoader(frozenset({"cdn.example.invalid"}), resolver=private_dns)
        with self.assertRaises(DocumentLoadError):
            await loader_ssrf.fetch_pdf("https://cdn.example.invalid/label.pdf")

        loader_redir = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            transport=httpx.MockTransport(lambda req: httpx.Response(302, headers={"Location": "https://other.invalid"})),
            resolver=public_dns,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_redir.fetch_pdf("https://cdn.example.invalid/label.pdf")

        loader_bad_pdf = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            transport=httpx.MockTransport(lambda req: httpx.Response(200, content=b"<html>not pdf</html>")),
            resolver=public_dns,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_bad_pdf.fetch_pdf("https://cdn.example.invalid/label.pdf")
