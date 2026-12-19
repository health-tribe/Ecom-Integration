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

    async def test_qa27_dual_ownership_alias_contradictions_and_edge_cases(self):
        # 1. NDR row: authorized partner_id with contradictory seller_id MUST fail closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": [
                    {
                        "awb": "AWB-P1",
                        "channel_order_id": self.scope.source_id,
                        "partner_id": "P1",
                        "seller_id": "SECRET-SELLER-P2",
                    }
                ]
            },
        )
        with self.assertRaises(ScopeDenied) as ctx1:
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertNotIn("SECRET-SELLER-P2", str(ctx1.exception))

        # 2. NDR row: authorized facility_id with contradictory warehouse_id MUST fail closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": [
                    {
                        "awb": "AWB-P1",
                        "channel_order_id": self.scope.source_id,
                        "facility_id": "WH1",
                        "warehouse_id": "FOREIGN-WH-9",
                    }
                ]
            },
        )
        with self.assertRaises(ScopeDenied) as ctx2:
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertNotIn("FOREIGN-WH-9", str(ctx2.exception))

        # 3. Pickup location: authorized partner_id with contradictory seller_id MUST fail closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": {
                    "shipping_address": [
                        {
                            "id": 202,
                            "pickup_location": "P1-MUM",
                            "pin_code": "400001",
                            "partner_id": "P1",
                            "seller_id": "SECRET-SELLER-P2",
                        }
                    ]
                }
            },
        )
        with self.assertRaises(ScopeDenied) as ctx3:
            await self.client.get_pickup_locations(self.scope, expected_pickup_id=202)
        self.assertNotIn("SECRET-SELLER-P2", str(ctx3.exception))

        # 4. Pickup location: authorized facility_id with contradictory warehouse_id MUST fail closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": {
                    "shipping_address": [
                        {
                            "id": 202,
                            "pickup_location": "P1-MUM",
                            "pin_code": "400001",
                            "facility_id": "WH1",
                            "warehouse_id": "FOREIGN-WH-9",
                        }
                    ]
                }
            },
        )
        with self.assertRaises(ScopeDenied) as ctx4:
            await self.client.get_pickup_locations(self.scope, expected_pickup_id=202)
        self.assertNotIn("FOREIGN-WH-9", str(ctx4.exception))

        # 5. Matching dual aliases succeed cleanly in both get_pickup_locations and ndr_all
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": {
                    "shipping_address": [
                        {
                            "id": 202,
                            "pickup_location": "P1-MUM",
                            "pin_code": "400001",
                            "partner_id": "P1",
                            "seller_id": "P1",
                            "account_id": "CENTRAL_ACC",
                            "facility_id": "WH1",
                            "warehouse_id": "WH1",
                        }
                    ]
                }
            },
        )
        p_ok = await self.client.get_pickup_locations(self.scope, expected_pickup_id=202)
        self.assertEqual(p_ok["data"]["shipping_address"][0]["id"], 202)

        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": [
                    {"awb": "AWB-FOREIGN", "channel_order_id": "ORD-OTHER", "partner_id": "P9"},
                    {
                        "awb": "AWB-P1",
                        "channel_order_id": self.scope.source_id,
                        "partner_id": "P1",
                        "seller_id": "P1",
                        "account_id": "CENTRAL_ACC",
                        "facility_id": "WH1",
                        "warehouse_id": "WH1",
                        "pickup_location": "P1-MUM",
                        "shipment_id": 201,
                    },
                ]
            },
        )
        n_ok = await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"}, expected_shipment_ids={"AWB-P1": 201})
        self.assertEqual([r["awb"] for r in n_ok["data"]], ["AWB-P1"])

        # 6. Missing optional fields allowed when unambiguous, but missing pickup id rejected against expected_pickup_id
        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": {"shipping_address": [{"pickup_location": "P1-MUM", "pin_code": "400001"}]}},
        )
        self.assertEqual(len((await self.client.get_pickup_locations(self.scope))["data"]["shipping_address"]), 1)
        with self.assertRaises(ScopeDenied):
            await self.client.get_pickup_locations(self.scope, expected_pickup_id=202)

        self.handler = lambda _req: httpx.Response(200, json={"data": [{"awb": "AWB-P1"}]})
        n_min = await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertEqual(n_min["data"], [{"awb": "AWB-P1"}])

        # 7. Malformed identifiers & raw-identifier leak protection
        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": {"shipping_address": [{"id": 202, "pickup_location": "P1-MUM", "pin_code": "400001", "seller_id": {"leak": "TOK-99"}}]}},
        )
        with self.assertRaises((ScopeDenied, ReconciliationRequired)) as ctx_bad_p:
            await self.client.get_pickup_locations(self.scope)
        self.assertNotIn("TOK-99", str(ctx_bad_p.exception))

        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": [{"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "warehouse_id": True}]},
        )
        with self.assertRaises((ScopeDenied, ReconciliationRequired)) as ctx_bad_n:
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertNotIn("True", str(ctx_bad_n.exception))

        # 8. Unauthorized AWB excluded silently + zero raw provider identifiers leaked in trail logs
        class _RecordingTrail:
            def __init__(self):
                self.records = []

            def record(self, rec):
                self.records.append(rec)

        rec_trail = _RecordingTrail()
        self.client.trail = rec_trail
        self.handler = lambda _req: httpx.Response(
            200,
            json={"data": [{"awb": "AWB-UNAUTH-SECRET", "channel_order_id": "ORD-UNAUTH", "partner_id": "SECRET-P9"}]},
        )
        unauth_out = await self.client.ndr_all(self.scope, allowed_awbs=None)
        self.assertEqual(unauth_out["data"], [])
        self.assertTrue(rec_trail.records)
        trail_blob = str(rec_trail.records)
        for sensitive in ("SECRET-SELLER-P2", "FOREIGN-WH-9", "TOK-99", "AWB-UNAUTH-SECRET", "SECRET-P9", "ORD-UNAUTH"):
            self.assertNotIn(sensitive, trail_blob)

        with self.assertRaises(ValueError):
            await self.client.get_pickup_locations(self.scope, expected_pickup_id=True)
        with self.assertRaises(ScopeDenied) as ctx_acc:
            self.handler = lambda _req: httpx.Response(
                200,
                json={"data": [{"awb": "AWB-P1", "channel_order_id": self.scope.source_id, "account_id": "FOREIGN-ACC"}]},
            )
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertNotIn("FOREIGN-ACC", str(ctx_acc.exception))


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

    def test_task2_cas_generation_and_version_conflict_enforcement(self):
        from fastapi import FastAPI, HTTPException
        from fastapi.testclient import TestClient

        from commerce_integrations.admin_contracts import AdminPrincipal, create_commerce_admin_router

        class _CasBackend:
            def __init__(self):
                self.cap_gen = 1
                self.wh_gen = 1
                self.ex_ver = 1

            def list_connections(self, partner_id):
                return []

            def update_capabilities(self, partner_id, connection_id, payload, actor_id):
                if payload.get("expected_generation") != self.cap_gen:
                    raise HTTPException(status_code=409, detail="Stale capability generation")
                self.cap_gen += 1
                return {"generation": self.cap_gen}

            def verify_connection_readonly(self, partner_id, connection_id, actor_id):
                return {"ok": True}

            def upsert_warehouse_mapping(self, partner_id, payload, actor_id):
                if payload.get("expected_generation") != self.wh_gen:
                    raise HTTPException(status_code=409, detail="Stale warehouse generation")
                self.wh_gen += 1
                return {"generation": self.wh_gen}

            def list_suborders(self, partner_id, status):
                return []

            def approve_pickup(self, partner_id, package_id, remarks, actor_id):
                return {"ok": True}

            def list_exceptions(self, partner_id, status):
                return []

            def resolve_exception(self, partner_id, exception_id, payload, actor_id):
                if payload.get("expected_version") != self.ex_ver:
                    raise HTTPException(status_code=409, detail="Stale exception version")
                self.ex_ver += 1
                return {"version": self.ex_ver}

            def monitoring_summary(self, partner_id):
                return {"ok": True}

            def update_shipping_policy(self, partner_id, payload, actor_id):
                return {"ok": True}

        app = FastAPI()
        principal = AdminPrincipal("su-1", "SUPER_ADMIN", frozenset({"P1"}))
        app.include_router(create_commerce_admin_router(_CasBackend(), lambda: principal, allow_mutations=True))
        client = TestClient(app)

        # Capabilities CAS: first succeeds (gen 1->2), second with stale expected_generation=1 returns 409
        self.assertEqual(client.put("/api/v1/commerce-ops/partners/P1/connections/C1/capabilities", json={"provider": "UNIWARE", "cod_enabled": True, "expected_generation": 1}).status_code, 200)
        self.assertEqual(client.put("/api/v1/commerce-ops/partners/P1/connections/C1/capabilities", json={"provider": "UNIWARE", "cod_enabled": False, "expected_generation": 1}).status_code, 409)

        # Warehouse CAS: first succeeds (gen 1->2), stale expected_generation=1 returns 409
        wh_payload = {"facility_id": "WH1", "external_warehouse_code": "UC-1", "pickup_location": "P1-MUM", "pickup_pincode": "400001", "expected_generation": 1}
        self.assertEqual(client.put("/api/v1/commerce-ops/partners/P1/warehouses", json=wh_payload).status_code, 200)
        self.assertEqual(client.put("/api/v1/commerce-ops/partners/P1/warehouses", json=wh_payload).status_code, 409)

        # Reconciliation CAS: first succeeds (ver 1->2), stale expected_version=1 returns 409
        ex_payload = {"resolution": "BIND_EXISTING", "external_order_id": "EXT-1", "expected_version": 1, "remarks": "bind"}
        self.assertEqual(client.post("/api/v1/commerce-ops/partners/P1/exceptions/EX-1/resolve", json=ex_payload).status_code, 200)
        self.assertEqual(client.post("/api/v1/commerce-ops/partners/P1/exceptions/EX-1/resolve", json=ex_payload).status_code, 409)

    def test_task3_ix_binding_register_and_http_method_accuracy(self):
        import json

        reg = json.loads((_PKG_ROOT / "docs/H2_IX_BINDING_REGISTER.json").read_text(encoding="utf-8"))
        spec = json.loads((_PKG_ROOT / "docs/FIGJAM_REVIEW_SPEC_20261219.json").read_text(encoding="utf-8"))
        cov = reg["coverage"]
        self.assertEqual(cov["screen_workflow_groups"], 36)
        self.assertEqual(cov["total_ix_records"], 177)
        self.assertEqual(cov["contract_families_preserved"], 29)
        self.assertEqual(cov["acceptance_test_specs_preserved"], 172)

        by_id = {r["ix_id"]: r for r in reg["interactions"]}
        spec_ix = {a["id"] for s in spec["screens"] for a in s["actions"]}
        self.assertEqual(set(by_id.keys()), spec_ix)

        # Navigation-only CTAs must NEVER carry a mutation route or HTTP verb
        nav_rows = [r for r in reg["interactions"] if r["interaction_classification"] == "navigation_only"]
        self.assertEqual(len(nav_rows), 67)
        for nr in nav_rows:
            self.assertEqual(nr["http_method"], "NONE", nr["ix_id"])
            self.assertTrue(nr["api_route"].startswith("NONE"), nr["ix_id"])

        # Spot-check Shiprocket NDR read/action & Uniware label GET/POST & dispatch HTTP methods
        self.assertEqual(by_id["IX-CI12-03"]["http_method"], "GET+POST")
        self.assertIn("GET /ndr/all", by_id["IX-CI12-03"]["api_route"])
        self.assertIn("POST /ndr/{awb}/action", by_id["IX-CI12-03"]["api_route"])
        self.assertEqual(by_id["IX-CI09-04"]["http_method"], "GET")
        self.assertIn("/orders/labels", by_id["IX-CI09-04"]["api_route"])
        self.assertEqual(by_id["IX-CI08-06"]["http_method"], "POST")
        self.assertIn("/orders/labels", by_id["IX-CI08-06"]["api_route"])
        self.assertEqual(by_id["IX-CI11-06"]["http_method"], "GET")
        self.assertEqual(by_id["IX-CI11-06"]["interaction_classification"], "read")
        self.assertIn("/partners/{partner_id}/monitoring", by_id["IX-CI11-06"]["api_route"])


if __name__ == "__main__":
    unittest.main()
