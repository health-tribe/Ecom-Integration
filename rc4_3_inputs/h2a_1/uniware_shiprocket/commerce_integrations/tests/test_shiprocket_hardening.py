import sys
import tempfile
import unittest
from datetime import date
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

from commerce_integrations.shiprocket import (
    Address,
    AuthError,
    Line,
    MutationDisabled,
    Parcel,
    RateLimitError,
    Scope,
    ShiprocketClient,
    ShiprocketError,
)


class ShiprocketHardeningTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ledger = OperationLedger(Path(self.tmp.name) / "ledger.db")
        self.scope = Scope("P1", "ACC", "WH1", "PKG1", "Mapped Warehouse", "400001", 1)
        self.forced = None
        self.client = ShiprocketClient(
            "ACC",
            lambda: ("fixture@example.invalid", "secret-fixture"),
            self.ledger,
            lambda s, a, p: s.partner_id == "P1",
            allow_mutations=True,
            transport=httpx.MockTransport(self.handle),
        )

    async def asyncTearDown(self):
        await self.client.close()
        self.tmp.cleanup()

    def handle(self, req):
        path = req.url.path
        if path.endswith("/auth/login"):
            return httpx.Response(200, json={"token": "tok"})
        if self.forced:
            return self.forced(req)
        if path.endswith("/settings/company/pickup"):
            return httpx.Response(200, json={"data": {"shipping_address": [{"pickup_location": "Mapped Warehouse"}]}})
        if path.endswith("/courier/track/shipment/201"):
            return httpx.Response(200, json={"tracking_data": {"shipment_status": 18}})
        if path.endswith("/ndr/all"):
            return httpx.Response(200, json={"data": []})
        if path.endswith("/orders/print/invoice"):
            return httpx.Response(200, json={"is_invoice_created": True, "invoice_url": "https://example.invalid/inv.pdf"})
        if path.endswith("/ndr/AWB1/action"):
            return httpx.Response(200, json={"status": 1})
        raise AssertionError(path)

    async def test_email_validation_rejects_malformed_and_newlines(self):
        with self.assertRaises(ValueError):
            Address("Name", "Road", "Mumbai", "MH", "400001", "9000000000", "invalid@")
        with self.assertRaises(ValueError):
            Address("Name\nInjected", "Road", "Mumbai", "MH", "400001", "9000000000", "a@b.com")

    async def test_rate_limit_429_raises_rate_limit_error(self):
        self.forced = lambda _: httpx.Response(429, headers={"Retry-After": "30"}, json={"message": "Too many"})
        with self.assertRaises(RateLimitError) as ctx:
            await self.client.get_pickup_locations(self.scope)
        self.assertEqual(ctx.exception.retry_after, 30)

    async def test_redirect_302_rejected(self):
        self.forced = lambda _: httpx.Response(302, headers={"Location": "https://evil.invalid"})
        with self.assertRaises(ShiprocketError):
            await self.client.get_pickup_locations(self.scope)

    async def test_401_raises_auth_error_on_write(self):
        self.forced = lambda _: httpx.Response(401, json={})
        with self.assertRaises(AuthError):
            await self.client.print_invoice(self.scope, [101])

    async def test_extended_reads_and_gated_writes(self):
        pickups = await self.client.get_pickup_locations(self.scope)
        self.assertIn("data", pickups)
        tracked = await self.client.track_by_shipment(self.scope, 201)
        self.assertEqual(tracked["tracking_data"]["shipment_status"], 18)
        ndrs = await self.client.ndr_all(self.scope)
        self.assertEqual(ndrs["data"], [])
        inv = await self.client.print_invoice(self.scope, [101])
        self.assertEqual(inv.status, "SUCCEEDED")
        ndr = await self.client.ndr_action(self.scope, "AWB1", "re-attempt", "Call buyer", date(2026, 12, 20))
        self.assertEqual(ndr.external_id, "AWB1:re-attempt")

        with self.assertRaises(ValueError):
            await self.client.ndr_action(self.scope, "AWB1", "refund-now")

        self.client.allow_mutations = False
        with self.assertRaises(MutationDisabled):
            await self.client.ndr_action(self.scope, "AWB1", "return")
