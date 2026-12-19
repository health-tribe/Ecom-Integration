import sys
import tempfile
import unittest
from datetime import date, datetime, timezone
from pathlib import Path

import httpx

_HERE = Path(__file__).resolve()
_PKG_ROOT = _HERE.parents[2]
if str(_PKG_ROOT) not in sys.path:
    sys.path.insert(0, str(_PKG_ROOT))
_shopify = next(
    (p / sub for p in _HERE.parents for sub in ("shopify", "reference_checkout/shopify") if (p / sub / "connector").is_dir()),
    _PKG_ROOT / "shopify",
)
sys.path.insert(0, str(_shopify))
from connector.operations import OperationLedger

from commerce_integrations.fulfilment import FulfilmentCoordinator, ReversePlan, ShipmentPlan
from commerce_integrations.reconciliation import (
    OrderLifecycleStatus,
    PackageFulfilmentStatus,
    aggregate_suborder_status,
    evaluate_uncertain_write,
    reconcile_inventory_observation,
    reconcile_shiprocket_tracking,
)
from commerce_integrations.reference_store import LocalReconciliationStore, PersistentShipmentRepository
from commerce_integrations.routing import (
    CartLineRequest,
    Connection,
    Route,
    RoutingError,
    WarehouseRouteConfig,
    allocate_multi_brand_cart,
)
from commerce_integrations.shipping_webhook import TrackingBinding
from commerce_integrations.shiprocket import (
    Address,
    ForwardOrder,
    Line,
    Parcel,
    ReconciliationRequired,
    ReverseOrder,
    Scope,
    ShiprocketClient,
)


class RoutingAndReconciliationTests(unittest.TestCase):
    def test_six_brand_provider_combinations_and_multi_brand_cart(self):
        # Brand A: Shopify + Brand-managed
        a_oms = Connection("BRAND_A", "CONN_A_SHOP", "SHOPIFY", 1)
        # Brand B: Uniware + Shared Shiprocket
        b_oms = Connection("BRAND_B", "CONN_B_UNI", "UNIWARE", 1)
        b_ship = Connection("BRAND_B", "CONN_B_SR", "SHIPROCKET", 1, account_id="HT_SR_CENTRAL", shared_account=True)
        # Brand C: Shopify + Shared Shiprocket
        c_oms = Connection("BRAND_C", "CONN_C_SHOP", "SHOPIFY", 1)
        c_ship = Connection("BRAND_C", "CONN_C_SR", "SHIPROCKET", 1, account_id="HT_SR_CENTRAL", shared_account=True)
        # Brand D: Uniware + Brand-managed
        d_oms = Connection("BRAND_D", "CONN_D_UNI", "UNIWARE", 1)
        # Brand E: Health Tribe manual + Shiprocket
        e_oms = Connection("BRAND_E", "CONN_E_HT", "HEALTH_TRIBE", 1)
        e_ship = Connection("BRAND_E", "CONN_E_SR", "SHIPROCKET", 1, account_id="HT_SR_CENTRAL", shared_account=True)

        routes = [
            Route("BRAND_A", "WH_A", "SKU_A", a_oms, a_oms, a_oms, None, fulfilment_model="BRAND_MANAGED_LOGISTICS"),
            Route("BRAND_B", "WH_B", "SKU_B", b_oms, b_oms, b_oms, b_ship, fulfilment_model="HEALTH_TRIBE_LOGISTICS"),
            Route("BRAND_C", "WH_C", "SKU_C", c_oms, c_oms, c_oms, c_ship, fulfilment_model="HEALTH_TRIBE_LOGISTICS"),
            Route("BRAND_D", "WH_D", "SKU_D", d_oms, d_oms, d_oms, None, fulfilment_model="BRAND_MANAGED_LOGISTICS"),
            Route("BRAND_E", "WH_E", "SKU_E", e_oms, e_oms, e_oms, e_ship, fulfilment_model="HEALTH_TRIBE_LOGISTICS"),
        ]
        warehouses = [
            WarehouseRouteConfig("BRAND_A", "WH_A", "A-MUM", "400001"),
            WarehouseRouteConfig("BRAND_B", "WH_B", "B-BLR", "560001", logistics_account_id="HT_SR_CENTRAL"),
            WarehouseRouteConfig("BRAND_C", "WH_C", "C-DEL", "110001", logistics_account_id="HT_SR_CENTRAL"),
            WarehouseRouteConfig("BRAND_D", "WH_D", "D-HYD", "500001"),
            WarehouseRouteConfig("BRAND_E", "WH_E", "E-PNQ", "411001", logistics_account_id="HT_SR_CENTRAL"),
        ]
        allocations = allocate_multi_brand_cart(
            [
                CartLineRequest("BRAND_A", "SKU_A", 1),
                CartLineRequest("BRAND_B", "SKU_B", 2),
                CartLineRequest("BRAND_C", "SKU_C", 1),
            ],
            routes,
            warehouses,
        )
        self.assertEqual([a.partner_id for a in allocations], ["BRAND_A", "BRAND_B", "BRAND_C"])
        self.assertIsNone(allocations[0].shipping_connection)
        self.assertEqual(allocations[1].shipping_connection.effective_account_id, "HT_SR_CENTRAL")
        self.assertEqual(allocations[2].oms_connection.provider, "SHOPIFY")

    def test_multi_warehouse_priority_and_serviceability(self):
        oms = Connection("B1", "U1", "UNIWARE", 1)
        sr = Connection("B1", "S1", "SHIPROCKET", 1)
        routes = [
            Route("B1", "WH_WEST", "SKU1", oms, oms, oms, sr),
            Route("B1", "WH_NORTH", "SKU1", oms, oms, oms, sr),
        ]
        warehouses = [
            WarehouseRouteConfig("B1", "WH_WEST", "W1", "400001", priority=1, serviceable_pincodes=("400002",)),
            WarehouseRouteConfig("B1", "WH_NORTH", "N1", "110001", priority=2, serviceable_pincodes=("110002",)),
        ]
        allocs = allocate_multi_brand_cart([CartLineRequest("B1", "SKU1", 1)], routes, warehouses, destination_pincode="110002")
        self.assertEqual(allocs[0].facility_id, "WH_NORTH")

        with self.assertRaises(RoutingError):
            allocate_multi_brand_cart([CartLineRequest("B1", "SKU1", 1)], routes, warehouses, destination_pincode="999999")

    def test_multi_package_aggregation_never_prematurely_delivers(self):
        agg = aggregate_suborder_status(
            [PackageFulfilmentStatus.DELIVERED, PackageFulfilmentStatus.IN_TRANSIT]
        )
        self.assertEqual(agg, OrderLifecycleStatus.PARTIALLY_FULFILLED)
        agg2 = aggregate_suborder_status(
            [PackageFulfilmentStatus.DELIVERED, PackageFulfilmentStatus.CANCELLED]
        )
        self.assertEqual(agg2, OrderLifecycleStatus.PARTIALLY_FULFILLED)

    def test_inventory_reconciliation_rejects_stale_and_flags_conflict(self):
        stale = reconcile_inventory_observation(
            current_quantity=10, last_observed_at=200.0, observed_quantity=5, observed_at=150.0
        )
        self.assertEqual(stale.outcome, "STALE_IGNORED")
        self.assertEqual(stale.quantity, 10)

        conflict = reconcile_inventory_observation(
            current_quantity=10, last_observed_at=200.0, observed_quantity=8, observed_at=200.0
        )
        self.assertEqual(conflict.outcome, "CONFLICT_REVIEW")

    def test_tracking_reconciliation_never_triggers_refund_and_blocks_out_of_order(self):
        t2 = datetime(2026, 12, 18, 12, 0, tzinfo=timezone.utc)
        out_of_order = reconcile_shiprocket_tracking(
            current_status=PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            last_source_ts=t2,
            normalized_status="IN_TRANSIT",
            source_timestamp_raw="2026-12-18T10:00:00Z",
        )
        self.assertEqual(out_of_order.outcome, "STALE_IGNORED")
        self.assertEqual(out_of_order.new_status, PackageFulfilmentStatus.OUT_FOR_DELIVERY)
        self.assertFalse(out_of_order.refund_triggered)

        rto = reconcile_shiprocket_tracking(
            current_status=PackageFulfilmentStatus.OUT_FOR_DELIVERY,
            last_source_ts=t2,
            normalized_status="RTO_DELIVERED",
            source_timestamp_raw="2026-12-18T14:00:00Z",
        )
        self.assertEqual(rto.outcome, "APPLIED")
        self.assertTrue(rto.requires_support_review)
        self.assertTrue(rto.requires_finance_review)
        self.assertFalse(rto.refund_triggered)

        unknown = reconcile_shiprocket_tracking(
            current_status=PackageFulfilmentStatus.IN_TRANSIT,
            last_source_ts=t2,
            normalized_status="UNKNOWN",
            source_timestamp_raw="2026-12-18T15:00:00Z",
        )
        self.assertEqual(unknown.outcome, "MANUAL_REVIEW")
        self.assertFalse(unknown.refund_triggered)

    def test_uncertain_evidence_never_authorizes_retry(self):
        self.assertEqual(evaluate_uncertain_write({"status": "MATCH_FOUND", "matches": [{"order_id": 1}]}), ("BIND_EXISTING_EXTERNAL_ORDER", False))
        self.assertEqual(evaluate_uncertain_write({"status": "NO_MATCH_OBSERVED", "matches": []}), ("MANUAL_REVIEW_REQUIRED_NO_AUTO_RETRY", False))


class PersistentReferenceAndReverseTests(unittest.IsolatedAsyncioTestCase):
    async def test_persistent_shipment_repo_reverse_and_cancel(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = PersistentShipmentRepository(tmp_path / "shipments.db")
            recon = LocalReconciliationStore(tmp_path / "recon.db")
            recon.seed_package("P1", "SUB1", "PKG-1", "ACC", "AWB1")
            recon.seed_package("P1", "SUB1", "PKG-2", "ACC", "AWB2")

            # Deliver PKG-1 only -> SUB1 must stay PARTIALLY_FULFILLED
            recon.enqueue_tracking(TrackingBinding("ACC", "P1", "PKG-1", "AWB1"), {"shipment_status_id": 7, "status": "DELIVERED", "requires_reconciliation": True})
            res = recon.process_pending_tracking()
            self.assertEqual(res[0]["package_status"], "DELIVERED")
            with recon._db() as c:
                sub_status = c.execute("SELECT status FROM sub_orders WHERE partner_id='P1' AND sub_order_id='SUB1'").fetchone()[0]
            self.assertEqual(sub_status, "PARTIALLY_FULFILLED")

            # Test reverse pickup + cancellation submission + drift protection
            addr = Address("Buyer", "Road 1", "Mumbai", "Maharashtra", "400001", "9000000000", "buyer@example.invalid")
            rev_scope = Scope("P1", "ACC", "WH1", "PKG-RET-1", "WH1-MUM", "400001", 1, direction="REVERSE")
            rev_order = ReverseOrder(date(2026, 12, 18), addr, addr, (Line("SKU1", "Item", 1, 10000),), Parcel(100, 100, 50, 500), True, 42)
            rev_plan = ReversePlan(rev_scope, rev_order, "RET-1", ("I1",), courier_id=10)

            def handle(req):
                p = req.url.path
                if p.endswith("/auth/login"):
                    return httpx.Response(200, json={"token": "t"})
                if p.endswith("/orders/create/return"):
                    return httpx.Response(200, json={"order_id": 501, "shipment_id": 601})
                if p.endswith("/courier/assign/awb"):
                    return httpx.Response(200, json={"awb_assign_status": 1, "response": {"data": {"shipment_id": 601, "awb_code": "REVAWB1"}}})
                if p.endswith("/orders/cancel/shipment/awbs"):
                    return httpx.Response(200, json={"success": True})
                raise AssertionError(p)

            client = ShiprocketClient(
                "ACC", lambda: ("api@example.invalid", "pw"), OperationLedger(tmp_path / "ops.db"),
                lambda s, a, p: s.partner_id == "P1", allow_mutations=True, transport=httpx.MockTransport(handle)
            )
            try:
                coord = FulfilmentCoordinator(client, repo, lambda s, u: b"%PDF-1.4")
                out = await coord.prepare_reverse(rev_plan)
                self.assertEqual(out["status"], "REVERSE_AWB_ASSIGNED")
                self.assertEqual(out["awb"], "REVAWB1")

                # Generation drift must fail
                with self.assertRaises(ReconciliationRequired):
                    await coord.prepare_reverse(ReversePlan(Scope("P1", "ACC", "WH1", "PKG-RET-1", "WH1-MUM", "400001", 2, direction="REVERSE"), rev_order, "RET-1", ("I1",), courier_id=10))

                cancel_out = await coord.cancel_package_shipment(rev_scope, awb="REVAWB1")
                self.assertEqual(cancel_out["status"], "CANCELLATION_SUBMITTED")
                pkg_state = await repo.confirmed_package(rev_scope)
                self.assertTrue(pkg_state["cancellation_submitted"])
            finally:
                await client.close()
