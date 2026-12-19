import base64
import tempfile
import unittest
from datetime import datetime,timezone,timedelta
from pathlib import Path

from fastapi import FastAPI
from fastapi.testclient import TestClient

from commerce_integrations.local_reference import LocalReferenceStore
from commerce_integrations.uniware import create_uniware_router

def product(pid,vid,sku):
    return {"id":pid,"parentTitle":"Fixture product","brand":"Fixture brand","internal_secret":"NOT_FOR_PROVIDER","variants":[
        {"variantId":vid,"sku":sku,"title":"Test variant","size":"100X100X50","live":True,
         "itemPrice":{"currency":"INR","listingPrice":100,"mrp":100}}]}

def order(order_id,iid,pid,vid,sku,third=False,facility="WH1"):
    now=datetime.now(timezone.utc)
    addr={"addressLine1":"Fixture address only","city":"Mumbai","state":"Maharashtra","country":"India",
          "name":"Fixture Person","phone":"9000000000","pincode":"400001","email":"fixture@example.invalid","health_context":"NOT_FOR_PROVIDER"}
    return {"id":order_id,"code":order_id,"orderDate":now.isoformat(),"sla":(now+timedelta(days=2)).isoformat(),
            "orderStatus":"CREATED","paymentType":"PREPAID","orderPrice":{"currency":"INR"},
            "thirdPartyShipping":third,"shippingAddress":addr,"billingAddress":addr,
            "orderItems":[{"orderItemId":iid,"status":"CREATED","productId":pid,"variantId":vid,"sku":sku,
                           "quantity":2,"facilityCode":facility,"orderItemPrice":{"currency":"INR","sellingPrice":100,
                           "shippingCharges":0,"discount":0,"cashOnDeliveryCharges":0,"totalPrice":100}}]}

class UniwareTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp=tempfile.TemporaryDirectory()
        cls.store=LocalReferenceStore(Path(cls.tmp.name)/"uc.db")
        cls.store.seed_seller("P1","C1","seller1","fixture-password1",False)
        cls.store.seed_seller("P2","C2","seller2","fixture-password2",True)
        cls.store.seed_product("C1",product("prod1","var1","sku1"),["WH1"])
        cls.store.seed_product("C2",product("prod2","var2","sku2"),["WH2"])
        cls.store.seed_order("C1",order("O1","I1","prod1","var1","sku1"),released=True)
        cls.store.seed_order("C1",order("O-unreleased","I-unreleased","prod1","var1","sku1"),released=False)
        cls.store.seed_order("C2",order("O2","I2","prod2","var2","sku2",True,"WH2"),released=True)
        app=FastAPI()
        app.include_router(create_uniware_router(cls.store),prefix="/uniware")
        cls.client=TestClient(app)
        cls.h1=cls.login("seller1","fixture-password1")
        cls.h2=cls.login("seller2","fixture-password2")
    @classmethod
    def tearDownClass(cls):
        cls.client.close()
        cls.tmp.cleanup()
    @classmethod
    def login(cls,u,p):
        res=cls.client.post("/uniware/authToken",json={"username":u,"password":p})
        assert res.status_code==200,res.text
        return {"apiKey":res.json()["accessToken"]}
    def get(self,path,headers=None,**params):
        return self.client.get("/uniware"+path,params=params,headers=headers or self.h1)
    def post(self,path,payload,headers=None):
        return self.client.post("/uniware"+path,json=payload,headers=headers or self.h1)
    def count_events(self,kind):
        with self.store.db() as c:
            return c.execute("SELECT count(*) FROM inbox WHERE kind=?",(kind,)).fetchone()[0]
    def test_auth_invalid(self):
        r=self.client.post("/uniware/authToken",json={"username":"seller1","password":"wrong"})
        self.assertEqual(r.status_code,401)
        self.assertNotIn("accessToken",r.json())
    def test_missing_token(self):
        self.assertEqual(self.client.get("/uniware/productsCount",params={"publishedStatus":"PUBLISHED"}).status_code,401)
    def test_catalogue_isolation(self):
        r=self.get("/products",pageNumber=1,pageSize=50,publishedStatus="PUBLISHED")
        self.assertEqual([p["id"] for p in r.json()["products"]],["prod1"])
        self.assertNotIn("NOT_FOR_PROVIDER",r.text)
        self.assertEqual(self.get("/productsCount",publishedStatus="PUBLISHED").json(),{"count":1})
        self.assertEqual(self.get("/products",self.h2,pageNumber=1,pageSize=50,publishedStatus="PUBLISHED",skus="sku1").json(),{"products":[]})
    def test_fixed_page_sizes(self):
        self.assertEqual(self.get("/products",pageNumber=1,pageSize=1,publishedStatus="PUBLISHED").status_code,400)
        self.assertEqual(self.get("/orders",pageNumber=1,pageSize=50,orderIds="O1").status_code,400)
    def test_order_pull_released_only(self):
        n=datetime.now(timezone.utc)
        r=self.get("/orders",pageNumber=1,pageSize=50,orderStatus="CREATED",orderDateFrom=(n-timedelta(days=1)).isoformat(),orderDateTo=n.isoformat())
        self.assertEqual([x["id"] for x in r.json()["orders"]],["O1"])
        self.assertNotIn("NOT_FOR_PROVIDER",r.text)
    def test_order_status_cross_tenant(self):
        self.assertEqual(self.get("/orders",pageNumber=1,pageSize=5,orderIds="O2").json(),{"orders":[]})
        self.assertEqual(self.get("/orders",self.h2,pageNumber=1,pageSize=5,orderIds="O2").json()["orders"][0]["id"],"O2")
    def test_window_and_date_validation(self):
        r=self.get("/orders",pageNumber=1,pageSize=50,orderStatus="CREATED",orderDateFrom="2026-01-01T00:00:00",orderDateTo="2026-01-02")
        self.assertEqual(r.status_code,400)
    def test_inventory_absolute_and_mapping(self):
        before=self.count_events("INVENTORY_ABSOLUTE_OBSERVATION")
        body={"inventoryList":[{"productId":"prod1","variantId":"var1","facilityCode":"WH1","inventory":"7"},
                              {"productId":"prod2","variantId":"var2","facilityCode":"WH2","inventory":"100"}]}
        result=self.post("/updateInventory",body)
        self.assertEqual(result.json()["status"],"PARTIAL_SUCCESS")
        self.assertEqual(self.count_events("INVENTORY_ABSOLUTE_OBSERVATION"),before+1)
        self.assertEqual(result.json()["failedProductList"][0]["productId"],"prod2")
    def test_inventory_malformed(self):
        r=self.post("/updateInventory",{"inventoryList":[{"productId":"prod1","variantId":"var1","inventory":"-2"}]})
        self.assertEqual(r.status_code,400)
    def test_no_ambiguous_inventory(self):
        row={"productId":"prod1","variantId":"var1","facilityCode":"WH1","inventory":"5"}
        r=self.post("/updateInventory",{"inventoryList":[row,row]})
        self.assertEqual(r.json()["status"],"FAILED")
    def test_callback_not_financial_mutation(self):
        b=self.count_events("CANCEL")
        data={"orderId":"O1","orderItems":[{"orderItemId":"I1","productId":"prod1","variantId":"var1","quantity":1}]}
        self.assertEqual(self.post("/orders/cancel",data).json()["status"],"SUCCESS")
        self.assertEqual(self.count_events("CANCEL"),b+1)
        r=self.get("/orders",pageNumber=1,pageSize=5,orderIds="O1")
        self.assertEqual(r.json()["orders"][0]["orderItems"][0]["status"],"CREATED")
    def test_cross_partner_callback(self):
        data={"orderId":"O2","orderItems":[{"orderItemId":"I2","productId":"prod2","variantId":"var2","quantity":1}]}
        self.assertEqual(self.post("/orders/cancel",data).json()["status"],"FAILED")
    def test_overquantity_and_duplicate(self):
        row={"orderItemId":"I1","productId":"prod1","variantId":"var1","quantity":2}
        self.assertEqual(self.post("/orders/cancel",{"orderId":"O1","orderItems":[row,row]}).json()["status"],"FAILED")
    def test_dispatch_shipping_role(self):
        r=self.post("/orders/dispatch",{"orderItems":[{"orderItemId":"I1","quantity":1}]})
        self.assertEqual(r.status_code,409)
        r=self.post("/orders/dispatch",{"orderItems":[{"orderItemId":"I2","quantity":1}]},self.h2)
        self.assertEqual(r.json()["status"],"SUCCESS")
    def test_pack_metadata_and_label(self):
        payload={"boxHeight":50,"boxLength":100,"boxWidth":100,"weight":500,
                 "orderItems":[{"orderItemId":"I2","invoiceNumber":"INV1","invoiceDate":"2026-12-18"}]}
        self.assertEqual(self.post("/orders/labels",payload).status_code,409)
        self.assertEqual(self.post("/orders/labels",payload,self.h2).json()["status"],"SUCCESS")
        self.assertEqual(self.get("/courierDetails",orderItemIds="I1").json()["status"],"SELLER_SHIPPING")
        self.assertEqual(self.get("/courierDetails",self.h2,orderItemIds="I2").json()["status"],"COURIER_NOT_ASSIGNED")
        seller=self.store.resolve_token(self.h2["apiKey"])
        pdf=b"%PDF-1.4\nfixture label"
        self.store.seed_artifact(seller,["I2"],{"awbNo":"AWB2","courierCode":"C2","courierName":"Fixture courier"},pdf)
        self.assertEqual(self.get("/courierDetails",self.h2,orderItemIds="I2").json()["status"],"AVAILABLE")
        self.assertEqual(base64.b64decode(self.get("/orders/labels",self.h2,orderItemIds="I2").json()),pdf)
        self.assertEqual(self.get("/orders/labels",self.h2,orderItemIds="I1").status_code,409)
    def test_callback_validation_hides_payload(self):
        r=self.post("/orders/cancel",{"orderId":"PRIVATE-FIXTURE","orderItems":[]})
        self.assertEqual(r.status_code,400)
        self.assertNotIn("PRIVATE-FIXTURE",r.text)
    def test_token_revocation(self):
        self.store.seed_seller("P3","C3","seller3","fixture-password3")
        token=self.login("seller3","fixture-password3")
        self.store.disable("C3")
        self.assertEqual(self.get("/productsCount",token,publishedStatus="PUBLISHED").status_code,401)
