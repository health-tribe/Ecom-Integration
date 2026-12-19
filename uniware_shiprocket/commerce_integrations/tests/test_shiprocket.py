import json
import sys
import tempfile
import unittest
from dataclasses import replace
from datetime import date
from pathlib import Path

import httpx
# Use the actual existing Shopify ledger, not a substitute test ledger.
_HERE = Path(__file__).resolve()
_PKG_ROOT = _HERE.parents[2]
if str(_PKG_ROOT) not in sys.path:
    sys.path.insert(0, str(_PKG_ROOT))
shopify = next(
    (p / sub for p in _HERE.parents for sub in ("shopify", "reference_checkout/shopify") if (p / sub / "connector").is_dir()),
    _PKG_ROOT / "shopify",
)
sys.path.insert(0, str(shopify))
from connector.operations import OperationLedger, OperationConflict
from connector.api_trail import LocalTrail

from commerce_integrations.shiprocket import (Address,Parcel,Line,ForwardOrder,ReverseOrder,
    Scope,ShiprocketClient,ShiprocketError,MutationDisabled,ReconciliationRequired,ScopeDenied)

class ShiprocketTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.ledger=OperationLedger(Path(self.tmp.name)/"ledger.db")
        self.trail=LocalTrail(Path(self.tmp.name)/"trail.db")
        self.scope=Scope("P1","ACC","WH1","PKG1","Mapped Warehouse","400001",1)
        self.addr=Address("Fixture","Fixture Road","Mumbai","Maharashtra","400001","9000000000","fixture@example.invalid")
        self.order=ForwardOrder(date(2026,12,18),self.addr,self.addr,(Line("SKU1","Fixture product",2,12345,"2106"),),
                                Parcel(100,100,50,500),345,5000,"Prepaid",True,42)
        self.requests=[]
        self.forced=None
        self.allowed=True
        self.client=ShiprocketClient("ACC",lambda:("fixture@example.invalid","secret-fixture"),self.ledger,
            lambda s,a,p:self.allowed and s.partner_id=="P1" and s.facility_id=="WH1",
            allow_mutations=True,transport=httpx.MockTransport(self.handle),trail=self.trail)
    async def asyncTearDown(self):
        await self.client.close()
        self.tmp.cleanup()
    def handle(self,req):
        assert req.url.host=="apiv2.shiprocket.in"
        self.requests.append((req.method,req.url.path,req.content,dict(req.headers)))
        path=req.url.path
        if path.endswith("/auth/login"):
            return httpx.Response(200,json={"token":"secret-token-fixture"})
        assert req.headers.get("Authorization")=="Bearer secret-token-fixture"
        if self.forced:
            return self.forced(req)
        if path.endswith("/orders/create/adhoc") or path.endswith("/orders/create/return"):
            return httpx.Response(200,json={"order_id":101,"shipment_id":201})
        if path.endswith("/courier/assign/awb"):
            return httpx.Response(200,json={"awb_assign_status":1,"response":{"data":{"shipment_id":201,"awb_code":"TESTAWB"}}})
        if path.endswith("/courier/generate/pickup"):
            return httpx.Response(200,json={"pickup_status":1})
        if path.endswith("/courier/generate/label"):
            return httpx.Response(200,json={"label_created":1,"label_url":"https://example.invalid/label.pdf"})
        if path.endswith("/manifests/generate"):
            return httpx.Response(200,json={"status":1,"manifest_url":"https://example.invalid/manifest.pdf"})
        if path.endswith("/courier/serviceability/"):
            assert req.url.params["pickup_postcode"]=="400001"
            assert req.url.params["weight"]=="0.5"
            return httpx.Response(200,json={"status":200,"data":{"available_courier_companies":[]}})
        if path.endswith("/orders/cancel"):
            return httpx.Response(200,json={"status_code":200})
        if path.endswith("/orders/cancel/shipment/awbs"):
            return httpx.Response(200,json={"success":True})
        if path.endswith("/orders"):
            return httpx.Response(200,json={"data":[{"id":101,"channel_id":42,"channel_order_id":self.scope.source_id},
                                                   {"id":999,"channel_id":42,"channel_order_id":"other-order"}]})
        if path.endswith("/ndr/TESTAWB"):
            return httpx.Response(200,json={"data":[]})
        if path.endswith("/orders/show/101"):
            self.assertFalse(req.url.query)
            return httpx.Response(200,json={"data":{"id":101,"channel_order_id":self.scope.source_id}})
        if path.endswith("/shipments/201"):
            return httpx.Response(200,json={"data":{"id":201,"order_id":101}})
        if path.endswith("/courier/track/awb/TESTAWB"):
            return httpx.Response(200,json={"tracking_data":{"shipment_status":7}})
        raise AssertionError(path)
    def calls(self,path):
        return [r for r in self.requests if r[1].endswith(path)]
    async def test_forward_contract_and_replay(self):
        first=await self.client.create_forward(self.scope,self.order)
        second=await self.client.create_forward(self.scope,self.order)
        self.assertEqual(first.external_id,"101:201")
        self.assertTrue(second.replayed)
        self.assertEqual(len(self.calls("/orders/create/adhoc")),1)
        p=json.loads(self.calls("/orders/create/adhoc")[0][2])
        self.assertEqual(p["order_id"],self.scope.source_id)
        self.assertEqual(p["sub_total"],246.9)
        self.assertEqual(p["total_discount"],3.45)
        self.assertEqual(p["weight"],.5)
        self.assertEqual(p["height"],5)
        self.assertEqual(p["pickup_location"],"Mapped Warehouse")
    async def test_concurrent_duplicate(self):
        import asyncio
        results=await asyncio.gather(*(self.client.create_forward(self.scope,self.order) for _ in range(8)))
        self.assertEqual(len(self.calls("/orders/create/adhoc")),1)
        self.assertEqual(sum(not r.replayed for r in results),1)
    async def test_changed_payload_conflicts(self):
        await self.client.create_forward(self.scope,self.order)
        with self.assertRaises(OperationConflict):
            await self.client.create_forward(self.scope,replace(self.order,discount_paise=500))
    async def test_generation_switch_not_duplicate(self):
        await self.client.create_forward(self.scope,self.order)
        with self.assertRaises(OperationConflict):
            await self.client.create_forward(replace(self.scope,generation=2),self.order)
    async def test_timeout_blocks_replay(self):
        def timeout(req):
            raise httpx.ReadTimeout("mock")
        self.forced=timeout
        with self.assertRaises(ShiprocketError):
            await self.client.create_forward(self.scope,self.order)
        self.forced=None
        replay=await self.client.create_forward(self.scope,self.order)
        self.assertEqual(replay.status,"UNCERTAIN")
        self.assertEqual(len(self.calls("/orders/create/adhoc")),1)
    async def test_business_failure_2xx_uncertain(self):
        self.forced=lambda _:httpx.Response(200,json={"success":False})
        with self.assertRaises(ShiprocketError):
            await self.client.create_forward(self.scope,self.order)
        self.assertEqual((await self.client.create_forward(self.scope,self.order)).status,"UNCERTAIN")
    async def test_incomplete_success_uncertain(self):
        self.forced=lambda _:httpx.Response(200,json={"order_id":101})
        with self.assertRaises(ReconciliationRequired):
            await self.client.create_forward(self.scope,self.order)
    async def test_disabled_writes(self):
        self.client.allow_mutations=False
        with self.assertRaises(MutationDisabled):
            await self.client.create_forward(self.scope,self.order)
        self.assertEqual(self.requests,[])
    async def test_denied_scope(self):
        with self.assertRaises(ScopeDenied):
            await self.client.create_forward(replace(self.scope,partner_id="P2"),self.order)
        self.assertEqual(self.requests,[])
    async def test_cod_and_payment(self):
        with self.assertRaises(MutationDisabled):
            await self.client.create_forward(self.scope,replace(self.order,payment_method="COD"))
        with self.assertRaises(ValueError):
            await self.client.create_forward(self.scope,replace(self.order,payment_verified=False))
        self.assertEqual(self.requests,[])
    async def test_awb_pickup_label_manifest(self):
        self.assertEqual((await self.client.assign_awb(self.scope,201,10)).external_id,"TESTAWB")
        self.assertEqual((await self.client.pickup(self.scope,201)).external_id,"201")
        self.assertEqual((await self.client.generate_label(self.scope,201)).status,"SUCCEEDED")
        self.assertEqual((await self.client.generate_manifest(self.scope,201)).status,"SUCCEEDED")
        self.assertEqual(json.loads(self.calls("/courier/generate/pickup")[0][2]),{"shipment_id":[201]})
    async def test_reverse_requires_approval(self):
        r=ReverseOrder(date(2026,12,18),self.addr,self.addr,self.order.lines,self.order.parcel,False,42)
        with self.assertRaises(ValueError):
            await self.client.create_reverse(replace(self.scope,package_id="R1",direction="REVERSE"),r)
        done=await self.client.create_reverse(replace(self.scope,package_id="R1",direction="REVERSE"),replace(r,approved_return=True))
        self.assertEqual(done.external_id,"101:201")
        self.assertEqual(json.loads(self.calls("/orders/create/return")[0][2])["pickup_pincode"],"400001")
    async def test_read_serviceability_and_tracking(self):
        await self.client.serviceability(self.scope,"400002",self.order.parcel)
        await self.client.get_order(self.scope,101)
        await self.client.get_shipment(self.scope,201)
        await self.client.track(self.scope,"TESTAWB")
        self.assertEqual(len(self.calls("/auth/login")),1)
    async def test_order_read_ownership_mismatch(self):
        self.forced=lambda _:httpx.Response(200,json={"data":{"id":101,"channel_order_id":"other"}})
        with self.assertRaises(ScopeDenied):
            await self.client.get_order(self.scope,101)
    async def test_safe_read_401_refresh(self):
        n=[0]
        def responder(req):
            n[0]+=1
            return httpx.Response(401 if n[0]==1 else 200,json={})
        self.forced=responder
        await self.client.serviceability(self.scope,"400002",self.order.parcel)
        self.assertEqual(len(self.calls("/auth/login")),2)
    async def test_write_401_no_retry(self):
        self.forced=lambda _:httpx.Response(401,json={})
        with self.assertRaises(ShiprocketError):
            await self.client.create_forward(self.scope,self.order)
        self.assertEqual(len(self.calls("/orders/create/adhoc")),1)
        self.assertEqual(len(self.calls("/auth/login")),1)
    async def test_cancellation_is_submission(self):
        self.assertEqual((await self.client.cancel_order(self.scope,101)).status,"SUCCEEDED")
        self.assertEqual((await self.client.cancel_shipment(self.scope,"TESTAWB")).status,"SUCCEEDED")
    async def test_metadata_trail_no_secrets(self):
        await self.client.create_forward(self.scope,self.order)
        with self.trail.connect() as c:
            ids=[r[0] for r in c.execute("SELECT id FROM api_transaction_trail")]
        data=json.dumps([self.trail.get(i) for i in ids])
        self.assertNotIn("secret-token",data)
        self.assertNotIn("Fixture Road",data)
        self.assertNotIn("fixture@example.invalid",data)
        self.assertEqual(len(ids),2)

    async def test_exact_reconciliation_evidence(self):
        evidence=await self.client.find_order_evidence(self.scope,42)
        self.assertEqual(evidence["status"],"MATCH_FOUND")
        self.assertEqual(evidence["matches"][0]["order_id"],101)
        self.assertFalse(evidence["retry_authorized"])

    async def test_no_match_not_replay_permission(self):
        self.forced=lambda _:httpx.Response(200,json={"data":[]})
        evidence=await self.client.find_order_evidence(self.scope,42)
        self.assertEqual(evidence["status"],"NO_MATCH_OBSERVED")
        self.assertFalse(evidence["retry_authorized"])

    async def test_ndr_scope(self):
        await self.client.ndr_details(self.scope,"TESTAWB")
        self.assertEqual(len(self.calls("/ndr/TESTAWB")),1)

    async def test_account_switch_key_stable(self):
        other=replace(self.scope,account_id="OTHER")
        self.assertEqual(self.scope.key("CREATE_FORWARD"),other.key("CREATE_FORWARD"))
        self.assertEqual(self.scope.source_id,other.source_id)
