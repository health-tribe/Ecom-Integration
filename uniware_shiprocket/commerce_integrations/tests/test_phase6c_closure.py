"""Phase 6C Red-to-Green regression tests for RV-27, RV-28, RV-29, and RV-30."""
import asyncio
import json
import re
import sys
import tempfile
import unittest
from datetime import date
from pathlib import Path

import httpcore
import httpx

from commerce_integrations import document_loader
from commerce_integrations.document_loader import (
    DocumentLoadError,
    PrivateDocumentLoader,
    resolve_and_pin_document_origin,
)
from commerce_integrations.fulfilment import FulfilmentCoordinator, ShipmentPlan
from commerce_integrations.internal_inventory import InternalInventoryStore, InventoryError
from commerce_integrations.reference_store import LocalReconciliationStore, PersistentShipmentRepository
from commerce_integrations.shiprocket import (
    Address,
    ForwardOrder,
    Line,
    Parcel,
    ReconciliationRequired,
    Scope,
    ScopeDenied,
    ShiprocketClient,
    ShiprocketError,
)
from commerce_integrations.tests.test_phase6b_document_loader import (
    FakeAsyncNetworkBackend,
    FakeAsyncNetworkStream,
    _http_pdf_chunks,
    _public_dns,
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


class QA27PickupAndNdrIsolationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ledger = OperationLedger(Path(self.tmp.name) / "ledger.db")
        self.scope = Scope("P1", "CENTRAL_ACC", "WH1", "PKG1", "P1-MUM", "400001", 1)
        self.handler = None
        self.client = ShiprocketClient(
            "CENTRAL_ACC",
            lambda: ("api@example.invalid", "pw"),
            self.ledger,
            lambda s, a, p: s.partner_id == "P1" and (a != "NDR_ITEM" or (p.get("awb") == "AWB-P1" and p.get("channel_order_id") == s.source_id)),
            allow_mutations=True,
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

    async def test_rv27_pickup_locations_rejects_unexpected_envelopes_invalid_pins_and_sanitizes(self):
        # 1. Unexpected response envelopes must fail closed (never return raw payload)
        for bad_payload in (
            {"data": [{"pickup_location": "FOREIGN"}]},
            {"unexpected": [{"pickup_location": "FOREIGN"}]},
            {"data": {"shipping_address": {"pickup_location": "FOREIGN"}}},
        ):
            self.handler = lambda _req, body=bad_payload: httpx.Response(200, json=body)
            with self.assertRaises(ShiprocketError):
                await self.client.get_pickup_locations(self.scope)

        # 2. Malformed row / invalid ID fails closed
        self.handler = lambda _req: httpx.Response(200, json={"data": {"shipping_address": ["bad-row"]}})
        with self.assertRaises(ShiprocketError):
            await self.client.get_pickup_locations(self.scope)

        # 3. Matching name with missing/blank/invalid PIN is rejected; foreign warehouse excluded;
        # extra metadata & sibling fields sanitized cleanly
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "company_secret": "DO_NOT_LEAK",
                "data": {
                    "extra_accounts": ["BRAND_P2"],
                    "shipping_address": [
                        {"pickup_location": "P1-MUM", "pin_code": "", "address": "Blank pin"},
                        {"pickup_location": "P1-MUM", "pin_code": None, "address": "None pin"},
                        {"pickup_location": "P1-MUM", "pin_code": "000001", "address": "Invalid pin"},
                        {"pickup_location": "P1-MUM", "pin_code": "560001", "address": "Wrong city pin"},
                        {"pickup_location": "P2-BLR", "pin_code": "400001", "address": "Wrong location name"},
                        {
                            "id": 77,
                            "pickup_location": "P1-MUM",
                            "pin_code": "400001",
                            "city": "Mumbai",
                            "state": "Maharashtra",
                            "country": "India",
                            "address": "Unit 4, Andheri",
                            "status": 1,
                            "email": "secret-owner@example.invalid",
                            "phone": "9999999999",
                            "bank_account": "SECRET_ACCT",
                        },
                    ],
                },
            },
        )
        res = await self.client.get_pickup_locations(self.scope)
        self.assertNotIn("company_secret", res)
        self.assertNotIn("extra_accounts", res["data"])
        rows = res["data"]["shipping_address"]
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["pickup_location"], "P1-MUM")
        self.assertEqual(rows[0]["pin_code"], "400001")
        self.assertNotIn("email", rows[0])
        self.assertNotIn("phone", rows[0])
        self.assertNotIn("bank_account", rows[0])

    async def test_rv27_ndr_all_rejects_unexpected_envelopes_malformed_ids_duplicates_and_sanitizes(self):
        # 1. Unexpected NDR envelope (data is dict/string/None instead of list) fails closed
        for bad_payload in (
            {"data": {"items": [{"awb": "FOREIGN-AWB"}]}},
            {"data": "unexpected"},
            {"status": "ok"},
        ):
            self.handler = lambda _req, body=bad_payload: httpx.Response(200, json=body)
            with self.assertRaises(ShiprocketError):
                await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})

        # 2. Malformed allowed_awbs rejected upfront
        with self.assertRaises(ValueError):
            await self.client.ndr_all(self.scope, allowed_awbs={"../evil"})

        # 3. Malformed / missing AWB in row fails closed
        self.handler = lambda _req: httpx.Response(200, json={"data": [{"awb": "../bad", "channel_order_id": self.scope.source_id}]})
        with self.assertRaises(ShiprocketError):
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})

        # 4. Duplicate AWB in page fails closed
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "data": [
                    {"awb": "AWB-P1", "channel_order_id": self.scope.source_id},
                    {"awb": "AWB-P1", "channel_order_id": self.scope.source_id},
                ]
            },
        )
        with self.assertRaises(ShiprocketError):
            await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})

        # 5. Foreign AWB excluded, authorized AWB included with PII/extra metadata stripped
        self.handler = lambda _req: httpx.Response(
            200,
            json={
                "account_meta": "SECRET",
                "data": [
                    {"awb": "AWB-P2", "channel_order_id": "other-order", "customer_phone": "9000000002"},
                    {
                        "awb": "AWB-P1",
                        "channel_order_id": self.scope.source_id,
                        "shipment_id": 201,
                        "ndr_status": "ACTION_REQUIRED",
                        "attempts": 1,
                        "customer_email": "customer@example.invalid",
                        "customer_phone": "9000000000",
                        "secret_notes": "PHI_NEVER_EXPOSE",
                    },
                ],
            },
        )
        out = await self.client.ndr_all(self.scope, allowed_awbs={"AWB-P1"})
        self.assertNotIn("account_meta", out)
        self.assertEqual(len(out["data"]), 1)
        row = out["data"][0]
        self.assertEqual(row["awb"], "AWB-P1")
        self.assertEqual(row["channel_order_id"], self.scope.source_id)
        self.assertNotIn("customer_email", row)
        self.assertNotIn("customer_phone", row)
        self.assertNotIn("secret_notes", row)


class QA28PdfUrlParserAndRedactionTests(unittest.IsolatedAsyncioTestCase):
    async def test_rv28_malformed_urls_zero_port_and_bad_authorities_raise_sanitized_error(self):
        bad_urls = (
            "https://cdn.example.invalid:badport/label.pdf?X-Amz-Signature=SECRET_TOKEN_1",
            "https://cdn.example.invalid:99999/label.pdf?token=SECRET_TOKEN_2",
            "https://cdn.example.invalid:0/label.pdf?token=SECRET_TOKEN_3",
            "https://cdn.example.invalid:/label.pdf?token=SECRET_TOKEN_4",
            "https://cdn.example.invalid:444/label.pdf?token=SECRET_TOKEN_5",
            "https://[invalid-host/label.pdf?token=SECRET_TOKEN_6",
            "https://cdn.example.invalid]/label.pdf?token=SECRET_TOKEN_7",
            "https://@cdn.example.invalid/label.pdf?token=SECRET_TOKEN_8",
            "https://user:SECRET_PASS@cdn.example.invalid/label.pdf?token=SECRET_TOKEN_9",
            "https://cdn.example.invalid\\evil/label.pdf?token=SECRET_TOKEN_10",
            "https://cdn.example.invalid/label.pdf?t=SECRET_TOKEN_11\n",
        )
        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
        )
        for bad_url in bad_urls:
            with self.assertRaises(DocumentLoadError) as ctx:
                await loader.fetch_pdf(bad_url)
            msg = str(ctx.exception)
            self.assertNotIn("SECRET_TOKEN", msg)
            self.assertNotIn("SECRET_PASS", msg)
            self.assertNotIn("badport", msg)
            self.assertNotIn("99999", msg)
            self.assertNotIn("cdn.example.invalid/label.pdf", msg)
            self.assertIsNone(ctx.exception.__cause__, f"Chained __cause__ leaked on {bad_url!r}")

            with self.assertRaises(DocumentLoadError) as sync_ctx:
                resolve_and_pin_document_origin(bad_url, frozenset({"cdn.example.invalid"}), resolver=_public_dns)
            self.assertIsNone(sync_ctx.exception.__cause__)

        # Valid implicit and explicit port 443 continue to pass cleanly via pinned transport
        pdf_bytes = b"%PDF-1.4\n%%EOF\n"
        for good_url in (
            "https://cdn.example.invalid/label.pdf",
            "https://cdn.example.invalid:443/label.pdf",
        ):
            backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes)))
            ok_loader = PrivateDocumentLoader(
                frozenset({"cdn.example.invalid"}),
                resolver=_public_dns,
                network_backend=backend,
            )
            doc = await ok_loader.fetch_pdf(good_url)
            self.assertEqual(doc.content, pdf_bytes)

    async def test_rv28_failed_malformed_url_blocks_label_readiness(self):
        def handle_sr(req: httpx.Request) -> httpx.Response:
            p = req.url.path
            if p.endswith("/auth/login"):
                return httpx.Response(200, json={"token": "t"})
            if p.endswith("/courier/serviceability/"):
                return httpx.Response(200, json={"data": {"available_courier_companies": [{"courier_company_id": 10}]}})
            if p.endswith("/orders/create/adhoc"):
                return httpx.Response(200, json={"order_id": 3001, "shipment_id": 4001})
            if p.endswith("/courier/assign/awb"):
                return httpx.Response(200, json={"awb_assign_status": 1, "response": {"data": {"shipment_id": 4001, "awb_code": "AWB-6C-1"}}})
            if p.endswith("/shipments/4001"):
                return httpx.Response(
                    200,
                    json={"data": {"id": 4001, "order_id": 3001, "awb": "AWB-6C-1", "sr_courier_id": 10, "label_url": "https://cdn.example.invalid:0/bad.pdf?sig=SECRET"}},
                )
            if p.endswith("/courier/generate/label"):
                return httpx.Response(200, json={"label_created": 1, "label_url": "https://cdn.example.invalid:0/bad.pdf?sig=SECRET"})
            raise AssertionError(p)

        addr = Address("Buyer", "Road 1", "Mumbai", "Maharashtra", "400001", "9000000000", "buyer@example.invalid")
        order = ForwardOrder(
            date.fromisoformat("2026-12-19"), addr, addr, (Line("SKU1", "Item", 1, 10000),),
            Parcel(100, 100, 50, 500), 0, 0, "Prepaid", True, 1,
        )
        scope = Scope("P1", "ACC", "WH1", "PKG-6C-URL", "WH1-MUM", "400001", 1)
        plan = ShipmentPlan(scope, order, ("I1",), 10, True, "CODE", "Courier")
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = PersistentShipmentRepository(tmp_path / "ship.db")
            client = ShiprocketClient(
                "ACC", lambda: ("u@example.invalid", "p"), OperationLedger(tmp_path / "ops.db"),
                lambda s, a, p: s.partner_id == "P1", allow_mutations=True,
                transport=httpx.MockTransport(handle_sr),
            )
            loader = PrivateDocumentLoader(frozenset({"cdn.example.invalid"}), resolver=_public_dns)

            async def _load(_s, url):
                return (await loader.fetch_pdf(url)).content

            coord = FulfilmentCoordinator(client, repo, _load)
            try:
                with self.assertRaises(DocumentLoadError) as ctx:
                    await coord.prepare_label(plan)
                self.assertNotIn("SECRET", str(ctx.exception))
                pkg = await repo.confirmed_package(scope)
                self.assertIsNotNone(pkg)
                self.assertFalse(pkg["label_ready"])
                with repo._db() as c:
                    c.execute("UPDATE package_plans SET pickup_approved=1 WHERE package_id='PKG-6C-URL'")
                with self.assertRaises(ReconciliationRequired):
                    await coord.schedule_pickup(plan)
            finally:
                await client.close()


class QA29ReleaseArtifactIntegrityTests(unittest.TestCase):
    def test_rv29_additive_patch_and_contract_counts_are_current(self):
        patch_path = _PKG_ROOT / "HealthTribe_Uniware_Shiprocket_Additive.patch"
        if patch_path.exists():
            patch_text = patch_path.read_text(encoding="utf-8")
            diff_paths = re.findall(r"^diff --git a/(.+?) b/(.+?)$", patch_text, flags=re.MULTILINE)
            self.assertGreaterEqual(len(diff_paths), 60, "Patch is stale or incomplete")
            target_files = {b for _, b in diff_paths}
            for req in (
                "uniware_shiprocket/commerce_integrations/document_loader.py",
                "uniware_shiprocket/commerce_integrations/reference_store.py",
                "uniware_shiprocket/commerce_integrations/internal_inventory.py",
                "uniware_shiprocket/commerce_integrations/manual_reports.py",
                "uniware_shiprocket/commerce_integrations/provider_contracts.py",
                "uniware_shiprocket/migrations/20261219_02_unified_oms_logistics.sql",
                "uniware_shiprocket/commerce_integrations/tests/test_phase6b_document_loader.py",
                "uniware_shiprocket/commerce_integrations/tests/test_phase6c_closure.py",
                "uniware_shiprocket/docs/CANONICAL_HOST_IMPLEMENTATION_PLAN.md",
            ):
                self.assertIn(req, target_files, f"Missing from additive patch: {req}")
            for _, b in diff_paths:
                self.assertTrue(b.startswith("uniware_shiprocket/"), f"Non-additive path in patch: {b}")
        else:
            for rel in (
                "commerce_integrations/document_loader.py",
                "commerce_integrations/reference_store.py",
                "commerce_integrations/internal_inventory.py",
                "commerce_integrations/manual_reports.py",
                "commerce_integrations/provider_contracts.py",
                "migrations/20261219_02_unified_oms_logistics.sql",
            ):
                self.assertTrue((_PKG_ROOT / rel).is_file(), f"Missing applied release file: {rel}")

        contract = json.loads((_PKG_ROOT / "commerce_integrations/api_contract.json").read_text(encoding="utf-8"))
        self.assertEqual(len(contract["uniware"]["routes"]), 10)
        self.assertEqual(len({r["path"] for r in contract["uniware"]["routes"]}), 9)
        self.assertEqual(len(contract["shiprocket"]["outbound"]), 20)
        self.assertEqual(len(contract["shiprocket_outbound_operations"]), 20)
        self.assertEqual(len(contract["shiprocket"]["inbound"]), 1)
        self.assertEqual(len(contract["admin_ops_routes"]), 10)
        self.assertEqual(contract["openapi_paths_count"], 20)
        self.assertEqual(
            contract["endpoint_count_summary"]["fastapi_unique_paths"],
            20,
        )
        self.assertEqual(
            contract["endpoint_count_summary"]["fastapi_method_path_operations"],
            21,
        )
        self.assertEqual(
            contract["endpoint_count_summary"]["shiprocket_outbound_operations"],
            20,
        )


class QA30ProviderEnumParityMatrixTests(unittest.TestCase):
    def test_rv30_four_provider_enums_match_sql_and_reject_cross_domain(self):
        from commerce_integrations.provider_contracts import (
            API_TRAIL_SOURCES,
            CONNECTION_PROVIDERS,
            INVENTORY_AUTHORITIES,
            OPERATION_PROVIDERS,
            ApiTrailSource,
            ConnectionProvider,
            InventoryAuthority,
            OperationProvider,
            map_trail_source_for_connection,
            validate_api_trail_source,
            validate_connection_provider,
            validate_inventory_authority,
            validate_operation_provider,
        )

        self.assertEqual({e.value for e in ConnectionProvider}, {"SHOPIFY", "UNIWARE", "SHIPROCKET", "HEALTH_TRIBE"})
        self.assertEqual({e.value for e in OperationProvider}, {"SHOPIFY", "UNIWARE", "SHIPROCKET"})
        self.assertEqual({e.value for e in ApiTrailSource}, {"SHOPIFY", "UNIWARE", "SHIPROCKET", "INTERNAL"})
        self.assertEqual({e.value for e in InventoryAuthority}, {"INTERNAL", "SHOPIFY", "UNIWARE"})

        # Positive & negative matrix across all 4 domains
        for val in CONNECTION_PROVIDERS:
            self.assertEqual(validate_connection_provider(val), val)
        for bad in ("INTERNAL", "MANUAL", "UNKNOWN", ""):
            with self.assertRaises(ValueError):
                validate_connection_provider(bad)

        for val in OPERATION_PROVIDERS:
            self.assertEqual(validate_operation_provider(val), val)
        for bad in ("HEALTH_TRIBE", "INTERNAL", "MANUAL", ""):
            with self.assertRaises(ValueError):
                validate_operation_provider(bad)

        for val in API_TRAIL_SOURCES:
            self.assertEqual(validate_api_trail_source(val), val)
        for bad in ("HEALTH_TRIBE", "MANUAL", "UNKNOWN", ""):
            with self.assertRaises(ValueError):
                validate_api_trail_source(bad)

        for val in INVENTORY_AUTHORITIES:
            self.assertEqual(validate_inventory_authority(val), val)
        for bad in ("SHIPROCKET", "HEALTH_TRIBE", "MANUAL", ""):
            with self.assertRaises(ValueError):
                validate_inventory_authority(bad)

        # Deliberate internal mapping never writes HEALTH_TRIBE into trail or operations
        self.assertEqual(map_trail_source_for_connection("HEALTH_TRIBE"), "INTERNAL")
        self.assertEqual(map_trail_source_for_connection("SHOPIFY"), "SHOPIFY")

        # InternalInventoryStore and LocalReconciliationStore enforce InventoryAuthority strictly
        with tempfile.TemporaryDirectory() as tmp:
            inv = InternalInventoryStore(Path(tmp) / "inv.db")
            for good_src in ("INTERNAL", "SHOPIFY", "UNIWARE"):
                snap = inv.configure_pool("P1", f"WH-{good_src}", "SKU1", good_src)
                self.assertEqual(snap.authoritative_source, good_src)
            for bad_src in ("SHIPROCKET", "HEALTH_TRIBE"):
                with self.assertRaises(InventoryError):
                    inv.configure_pool("P1", "WH-BAD", "SKU1", bad_src)

            recon = LocalReconciliationStore(Path(tmp) / "recon.db")
            for bad_src in ("SHIPROCKET", "HEALTH_TRIBE"):
                with self.assertRaises(ValueError):
                    recon.apply_inventory_observation("P1", "WH1", "SKU1", 5, 100.0, authoritative_source=bad_src)

        # SQL CHECK constraints in 20261219_02 and H1 20261219_08 candidate must match the four domains exactly
        for mig_name in ("migrations/20261219_02_unified_oms_logistics.sql", "migrations/20261219_08_unified_oms_logistics.sql"):
            sql_text = (_PKG_ROOT / mig_name).read_text(encoding="utf-8")

            def extract_check(pattern: str) -> set:
                m = re.search(pattern, sql_text, flags=re.DOTALL)
                self.assertIsNotNone(m, f"Missing SQL constraint in {mig_name}: {pattern}")
                return set(re.findall(r"'([A-Z_]+)'", m.group(1)))

            self.assertEqual(extract_check(r"chk_ci_connections_provider\s+CHECK\s*\(provider IN \(([^)]+)\)\)"), CONNECTION_PROVIDERS)
            self.assertEqual(extract_check(r"chk_ci_operations_provider\s+CHECK\s*\(provider IN \(([^)]+)\)\)"), OPERATION_PROVIDERS)
            self.assertEqual(extract_check(r"chk_ci_api_trail_provider\s+CHECK\s*\(provider IN \(([^)]+)\)\)"), API_TRAIL_SOURCES)
            self.assertEqual(extract_check(r"authoritative_source text[\s\S]*?CHECK\s*\(authoritative_source IN \(([^)]+)\)\)"), INVENTORY_AUTHORITIES)

        # api_contract.json exposes matching separate provider_enums
        contract = json.loads((_PKG_ROOT / "commerce_integrations/api_contract.json").read_text(encoding="utf-8"))
        pe = contract["provider_enums"]
        self.assertEqual(set(pe["integration_connection_provider"]), CONNECTION_PROVIDERS)
        self.assertEqual(set(pe["external_operation_provider"]), OPERATION_PROVIDERS)
        self.assertEqual(set(pe["api_trail_source"]), API_TRAIL_SOURCES)
        self.assertEqual(set(pe["inventory_authority"]), INVENTORY_AUTHORITIES)

        # CANONICAL_HOST_IMPLEMENTATION_PLAN.md must NOT lump HEALTH_TRIBE into M2/M4 blindly and must cite free slot 20261219_08
        plan_text = (_PKG_ROOT / "docs/CANONICAL_HOST_IMPLEMENTATION_PLAN.md").read_text(encoding="utf-8")
        self.assertIn("20261219_08_unified_oms_logistics.sql", plan_text)
        self.assertIn("OPERATION_PROVIDERS", plan_text)
        self.assertIn("API_TRAIL_SOURCES", plan_text)


if __name__ == "__main__":
    unittest.main()
