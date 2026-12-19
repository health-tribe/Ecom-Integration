"""H1 / Residual QA27-B & QA27-C Red-to-Green tests (contradictory NDR owner & ambiguous pickup IDs)."""
import sys
import tempfile
import unittest
from pathlib import Path

import httpx

from commerce_integrations.shiprocket import (
    ReconciliationRequired,
    Scope,
    ScopeDenied,
    ShiprocketClient,
    ShiprocketError,
)

_HERE = Path(__file__).resolve()
_PKG_ROOT = _HERE.parents[2]
_SHOPIFY_ROOT = next(
    (p / sub for p in _HERE.parents for sub in ("shopify", "reference_checkout/shopify") if (p / sub / "connector").is_dir()),
    _PKG_ROOT / "shopify",
)
if str(_SHOPIFY_ROOT) not in sys.path:
    sys.path.insert(0, str(_SHOPIFY_ROOT))
from connector.operations import OperationLedger  # noqa: E402


class ResidualQA27BCClosureTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ledger = OperationLedger(Path(self.tmp.name) / "ledger.db")
        self.scope = Scope("P1", "CENTRAL_ACC", "WH1", "PKG1", "P1-MUM", "400001", 1)
        self.handler = None
        self.client = ShiprocketClient(
            "CENTRAL_ACC",
            lambda: ("api@example.invalid", "pw"),
            self.ledger,
            lambda s, a, p: s.partner_id == "P1" and (a != "NDR_ITEM" or p.get("awb") == "AWB-P1"),
            allow_mutations=False,
            transport=httpx.MockTransport(self._dispatch),
        )

    async def asyncTearDown(self):
        await self.client.close()
        self.tmp.cleanup()

    def _dispatch(self, req: httpx.Request) -> httpx.Response:
        if req.url.path.endswith("/auth/login"):
            return httpx.Response(200, json={"token": "tok"})
        if self.handler is not None:
            return self.handler(req)
        raise AssertionError(req.url.path)

    async def test_qa27b_rejects_contradictory_owner_facility_or_shipment_in_ndr(self):
        # Matching AWB + channel_order_id MUST fail closed when explicit owner/facility/shipment metadata conflicts
        contradictory_rows = [
            {"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "partner_id": "P2"},
            {"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "account_id": "OTHER_ACC"},
            {"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "facility_id": "WH2"},
            {"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "warehouse_id": "WH2"},
            {"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "pickup_location": "P2-BLR"},
        ]
        for row in contradictory_rows:
            self.handler = lambda _req, r=row: httpx.Response(200, json={"data": [r]})
            with self.assertRaises(ScopeDenied) as ctx:
                await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
            self.assertNotIn("P2", str(ctx.exception))
            self.assertNotIn("OTHER_ACC", str(ctx.exception))
            self.assertNotIn("WH2", str(ctx.exception))

        # Contradictory shipment_id against expected canonical binding
        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": [{"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "shipment_id": 9999}]},
        )
        with self.assertRaises(ScopeDenied) as ctx2:
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"}, expected_shipment_ids={"AWB-P1": 201})
        self.assertNotIn("9999", str(ctx2.exception))

        # Matching canonical binding + metadata succeeds cleanly
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": [
                    {
                        "awb": "AWB-P1",
                        "channel_order_id": self.scope.source_id,
                        "partner_id": "P1",
                        "account_id": "CENTRAL_ACC",
                        "facility_id": "WH1",
                        "shipment_id": 201,
                    }
                ]
            },
        )
        out = await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"}, expected_shipment_ids={"AWB-P1": 201})
        self.assertEqual(len(out["data"]), 1)
        self.assertEqual(out["data"][0]["shipment_id"], 201)

    async def test_qa27c_rejects_ambiguous_pickup_locations_sharing_name_and_pin(self):
        # Two rows sharing identical scoped name & PIN with different pickup IDs must fail closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": {
                    "shipping_address": [
                        {"id": 101, "pickup_location": "P1-MUM", "pin_code": "400001", "city": "Mumbai"},
                        {"id": 202, "pickup_location": "P1-MUM", "pin_code": "400001", "city": "Mumbai"},
                    ]
                }
            },
        )
        with self.assertRaises(ShiprocketError) as ctx:
            await self.client.get_pickup_locations(self.scope)
        self.assertNotIn("101", str(ctx.exception))
        self.assertNotIn("202", str(ctx.exception))

        # Single pickup with mismatched expected_pickup_id also rejected
        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": {"shipping_address": [{"id": 202, "pickup_location": "P1-MUM", "pin_code": "400001"}]}},
        )
        with self.assertRaises(ScopeDenied):
            await self.client.get_pickup_locations(self.scope, expected_pickup_id=101)

        # Single exact unique pickup matching ID passes cleanly
        ok = await self.client.get_pickup_locations(self.scope, expected_pickup_id=202)
        self.assertEqual(len(ok["data"]["shipping_address"]), 1)
        self.assertEqual(ok["data"]["shipping_address"][0]["id"], 202)


class HGClosureAdminContractTests(unittest.TestCase):
    """Regression tests closing HG-02, HG-03, HG-05, HG-06, HG-07 mismatches in admin_contracts."""

    def _build_client(self, principal):
        from fastapi import FastAPI
        from fastapi.testclient import TestClient

        from commerce_integrations.admin_contracts import create_commerce_admin_router

        class _StubBackend:
            def __init__(self):
                self.calls = []

            def list_connections(self, partner_id):
                return []

            def update_capabilities(self, partner_id, connection_id, payload, actor_id):
                self.calls.append(("update_capabilities", payload))
                return {"ok": True, "payload": payload}

            def verify_connection_readonly(self, partner_id, connection_id, actor_id):
                return {"ok": True}

            def upsert_warehouse_mapping(self, partner_id, payload, actor_id):
                self.calls.append(("upsert_warehouse_mapping", payload))
                return {"ok": True, "payload": payload}

            def list_suborders(self, partner_id, status):
                return []

            def approve_pickup(self, partner_id, package_id, remarks, actor_id):
                return {"ok": True}

            def list_exceptions(self, partner_id, status):
                return []

            def resolve_exception(self, partner_id, exception_id, payload, actor_id):
                self.calls.append(("resolve_exception", payload))
                return {"ok": True, "payload": payload}

            def monitoring_summary(self, partner_id):
                return {"ok": True}

            def update_shipping_policy(self, partner_id, payload, actor_id):
                self.calls.append(("update_shipping_policy", payload))
                return {"ok": True, "payload": payload}

        backend = _StubBackend()
        app = FastAPI()
        app.include_router(create_commerce_admin_router(backend, lambda: principal, allow_mutations=True))
        return TestClient(app), backend

    def test_hg02_partial_capabilities_preserve_omitted_and_reject_empty(self):
        from pydantic import ValidationError

        from commerce_integrations.admin_contracts import AdminPrincipal, ConnectionCapabilityBody

        with self.assertRaises(ValidationError):
            ConnectionCapabilityBody(provider="UNIWARE")

        client, backend = self._build_client(AdminPrincipal("tech-1", "TECHNICAL_ADMIN", frozenset({"P1"})))
        resp = client.put(
            "/api/v1/commerce-ops/partners/P1/connections/C1/capabilities",
            json={
                "provider": "UNIWARE",
                "third_party_shipping": True,
                "split_across_warehouses": False,
                "expected_generation": 2,
            },
        )
        self.assertEqual(resp.status_code, 200)
        sent = backend.calls[-1][1]
        self.assertTrue(sent["third_party_shipping"])
        self.assertFalse(sent["split_across_warehouses"])
        self.assertEqual(sent["expected_generation"], 2)
        self.assertNotIn("catalogue_enabled", sent)

    def test_hg03_warehouse_mapping_courier_ids_and_generation(self):
        from pydantic import ValidationError

        from commerce_integrations.admin_contracts import WarehouseMappingBody

        for bad in ([0], [-5], [12, 12]):
            with self.assertRaises(ValidationError):
                WarehouseMappingBody(
                    facility_id="WH1",
                    external_warehouse_code="EXT1",
                    pickup_location="P1-MUM",
                    pickup_pincode="400001",
                    approved_courier_ids=bad,
                )

        body = WarehouseMappingBody(
            facility_id="WH1",
            external_warehouse_code="EXT1",
            pickup_location="P1-MUM",
            pickup_pincode="400001",
            oms_connection_id="CONN-OMS-1",
            logistics_connection_id="CONN-LOG-1",
            expected_pickup_id=202,
            approved_courier_ids=[14, 27],
            expected_generation=3,
        )
        self.assertEqual(body.expected_pickup_id, 202)
        self.assertEqual(body.oms_connection_id, "CONN-OMS-1")

    def test_hg05_bind_existing_requires_external_id_and_ops_role(self):
        from pydantic import ValidationError

        from commerce_integrations.admin_contracts import AdminPrincipal, ReconciliationResolutionBody

        with self.assertRaises(ValidationError):
            ReconciliationResolutionBody(resolution="BIND_EXISTING", remarks="missing ext id")

        fin_client, _ = self._build_client(AdminPrincipal("fin-1", "FINANCE_ADMIN", frozenset({"P1"})))
        resp = fin_client.post(
            "/api/v1/commerce-ops/partners/P1/exceptions/EX-1/resolve",
            json={"resolution": "BIND_EXISTING", "external_order_id": "EXT-1", "expected_version": 1, "remarks": "bind"},
        )
        self.assertEqual(resp.status_code, 403)

        ops_client, backend = self._build_client(AdminPrincipal("ops-1", "OPERATIONS_ADMIN", frozenset({"P1"})))
        resp2 = ops_client.post(
            "/api/v1/commerce-ops/partners/P1/exceptions/EX-1/resolve",
            json={"resolution": "BIND_EXISTING", "external_order_id": "EXT-1", "expected_version": 2, "remarks": "bind"},
        )
        self.assertEqual(resp2.status_code, 200)
        self.assertEqual(backend.calls[-1][1]["expected_version"], 2)

    def test_hg06_sku_override_rejects_base_only_and_preserves_zero(self):
        from pydantic import ValidationError

        from commerce_integrations.admin_contracts import CommercialShippingPolicyBody

        with self.assertRaises(ValidationError):
            CommercialShippingPolicyBody(
                sku_id="SKU-1",
                commission_bps=500,
                settlement_cycle_days=14,
                remarks="invalid base field on override",
            )
        with self.assertRaises(ValidationError):
            CommercialShippingPolicyBody(sku_id="SKU-1", remarks="empty override")

        ok = CommercialShippingPolicyBody(
            sku_id="SKU-1",
            commission_bps=0,
            return_eligible=False,
            return_window_days=0,
            remarks="zero-preserved SKU override",
        )
        self.assertEqual(ok.commission_bps, 0)
        self.assertEqual(ok.return_window_days, 0)

    def test_hg07_status_filters_and_role_mapping(self):
        from commerce_integrations.admin_contracts import AdminPrincipal, map_canonical_role

        self.assertEqual(map_canonical_role("OPS_OPERATOR"), "OPERATIONS_ADMIN")
        self.assertEqual(map_canonical_role("SUPPORT_LEAD"), "CUSTOMER_CARE")
        with self.assertRaises(ValueError):
            map_canonical_role("UNKNOWN_ROLE")

        client, _ = self._build_client(AdminPrincipal("cc-1", "CUSTOMER_CARE", frozenset({"P1"})))
        self.assertEqual(client.get("/api/v1/commerce-ops/partners/P1/suborders?status=INVALID").status_code, 422)
        self.assertEqual(client.get("/api/v1/commerce-ops/partners/P1/suborders?status=IN_TRANSIT").status_code, 200)
        self.assertEqual(client.get("/api/v1/commerce-ops/partners/P1/exceptions?status=BOGUS").status_code, 422)
        self.assertEqual(client.get("/api/v1/commerce-ops/partners/P1/exceptions?status=UNMAPPED_AWB").status_code, 200)


if __name__ == "__main__":
    unittest.main()
