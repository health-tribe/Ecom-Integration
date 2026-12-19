"""Cross-provider flow, from Uniware order pull to confirmed Shiprocket label."""
import tempfile
import unittest
import sys
from contextlib import asynccontextmanager
from datetime import date
from pathlib import Path

from fastapi import FastAPI
from fastapi.testclient import TestClient
import base64
import httpx

from commerce_integrations.local_reference import LocalReferenceStore
from commerce_integrations.uniware import create_uniware_router
from commerce_integrations.shiprocket import Scope,Address,Line,Parcel,ForwardOrder,ShiprocketClient,ReconciliationRequired
from commerce_integrations.fulfilment import ShipmentPlan,FulfilmentCoordinator
from commerce_integrations.tests.test_uniware import product, order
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

class Store:
    """Fixture canonical package repository (not production)."""
    def __init__(self,store,seller):
        self.store=store
        self.seller=seller
        self.mapping={}
        self.pickup=False
        self.manifest=False
    @asynccontextmanager
    async def package_lease(self,scope):
        yield
    async def assert_plan(self,plan):
        assert plan.scope.partner_id==self.seller.partner_id and plan.scope.package_id=="PKG"
    async def bind_order(self,s,order_id,shipment_id):
        self.mapping.update(order_id=order_id,shipment_id=shipment_id)
    async def bind_awb(self,s,shipment_id,awb):
        assert self.mapping["shipment_id"]==shipment_id
        self.mapping["awb"]=awb
    async def publish_label(self,plan,shipment_id,awb,pdf):
        self.store.seed_artifact(self.seller,list(plan.order_item_ids),
                                {"awbNo":awb,"courierCode":plan.channel_courier_code,
                                 "courierName":plan.channel_courier_name},pdf)
        self.mapping["label_ready"]=True
    async def confirmed_package(self,s):
        return dict(self.mapping)
    async def record_pickup(self,s,shipment_id):
        self.pickup=True
    async def record_manifest(self,s,shipment_id):
        self.manifest=True

class BridgeTest(unittest.IsolatedAsyncioTestCase):
    async def test_e2e(self):
        with tempfile.TemporaryDirectory() as tmp:
            store=LocalReferenceStore(Path(tmp)/"uniware.db")
            store.seed_seller("P","UC","fixture","fixture-password",True)
            store.seed_product("UC",product("P1","V1","SKU1"),["WH"])
            store.seed_order("UC",order("O1","I1","P1","V1","SKU1",True,"WH"),released=True)
            app=FastAPI()
            app.include_router(create_uniware_router(store))
            with TestClient(app) as inbound:
                key=inbound.post("/authToken",json={"username":"fixture","password":"fixture-password"}).json()["accessToken"]
                headers={"apiKey":key}
                self.assertEqual(inbound.get("/orders",params={"pageNumber":1,"pageSize":5,"orderIds":"O1"},headers=headers).json()["orders"][0]["id"],"O1")
                pack={"boxHeight":50,"boxLength":100,"boxWidth":100,"weight":500,
                      "orderItems":[{"orderItemId":"I1","invoiceNumber":"TESTINV","invoiceDate":"2026-12-18"}]}
                self.assertEqual(inbound.post("/orders/labels",json=pack,headers=headers).json()["status"],"SUCCESS")
                seller=store.resolve_token(key)
                local=Store(store,seller)
                s=Scope("P","A","WH","PKG","Warehouse","400001",1)
                addr=Address("Fixture","Fixture Road","Mumbai","Maharashtra","400001","9000000000","fixture@example.invalid")
                f=ForwardOrder(date(2026,12,18),addr,addr,(Line("SKU1","Product",2,10000),),
                               Parcel(100,100,50,500),0,0,"Prepaid",True,42)
                plan=ShipmentPlan(s,f,("I1",),10,True,"UC-COURIER","Fixture courier")
                paths=[]
                def handle(req):
                    path=req.url.path
                    paths.append(path)
                    if path.endswith("/auth/login"): data={"token":"test-token"}
                    elif path.endswith("/courier/serviceability/"): data={"data":{"available_courier_companies":[{"courier_company_id":10}]}}
                    elif path.endswith("/orders/create/adhoc"): data={"order_id":101,"shipment_id":201}
                    elif path.endswith("/courier/assign/awb"): data={"awb_assign_status":1,"response":{"data":{"awb_code":"AWB1","shipment_id":201}}}
                    elif path.endswith("/shipments/201"): data={"data":{"id":201,"order_id":101,"awb":"AWB1","sr_courier_id":10,"label_url":"https://example.invalid/fixture"}}
                    elif path.endswith("/courier/generate/label"): data={"label_created":1,"label_url":"https://example.invalid/fixture"}
                    elif path.endswith("/courier/generate/pickup"): data={"pickup_status":1}
                    elif path.endswith("/manifests/generate"): data={"status":1,"manifest_url":"https://example.invalid/manifest"}
                    else: raise AssertionError(path)
                    return httpx.Response(200,json=data)
                async def load_pdf(scope,url):
                    assert url=="https://example.invalid/fixture"
                    return b"%PDF-1.4\nTEST ONLY"
                sr=ShiprocketClient("A",lambda:("api@example.invalid","fixture"),OperationLedger(Path(tmp)/"ops.db"),
                                    lambda scope,a,p:scope==s,allow_mutations=True,transport=httpx.MockTransport(handle))
                try:
                    coord=FulfilmentCoordinator(sr,local,load_pdf)
                    result=await coord.prepare_label(plan)
                    self.assertEqual(result["status"],"LABEL_READY")
                    await coord.prepare_label(plan)
                    self.assertEqual(sum(p.endswith("/orders/create/adhoc") for p in paths),1)
                    self.assertEqual(sum(p.endswith("/courier/assign/awb") for p in paths),1)
                    self.assertFalse(any(p.endswith("/courier/generate/pickup") for p in paths))
                    courier=inbound.get("/courierDetails",params={"orderItemIds":"I1"},headers=headers).json()
                    self.assertEqual(courier["awbNo"],"AWB1")
                    label=inbound.get("/orders/labels",params={"orderItemIds":"I1"},headers=headers)
                    self.assertEqual(base64.b64decode(label.json()),b"%PDF-1.4\nTEST ONLY")
                    with self.assertRaises(ValueError):
                        await coord.schedule_pickup(plan)
                    local.mapping["pickup_approved"]=True
                    self.assertEqual((await coord.schedule_pickup(plan))["status"],"PICKUP_REQUESTED_MANIFEST_READY")
                    self.assertTrue(local.pickup and local.manifest)
                finally:
                    await sr.close()
