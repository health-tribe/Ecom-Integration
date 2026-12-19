import unittest
from dataclasses import replace
from fastapi import FastAPI
from fastapi.testclient import TestClient
from commerce_integrations.routing import Connection,Route,select_route,RoutingError
from commerce_integrations.shipping_webhook import TrackingBinding,create_tracking_router

class RoutingTests(unittest.TestCase):
    def setUp(self):
        self.shop=Connection("P1","S","SHOPIFY",1)
        self.uni=Connection("P1","U","UNIWARE",1)
        self.sr=Connection("P1","L","SHIPROCKET",1)
        self.route=Route("P1","WH","SKU",self.shop,self.uni,self.uni,self.sr)
    def test_independent_authorities(self):
        self.assertEqual(self.route.inventory.provider,"UNIWARE")
        self.assertTrue(self.route.third_party_shipping)
    def test_cross_partner_denied(self):
        with self.assertRaises(RoutingError):
            replace(self.route,shipping=replace(self.sr,partner_id="P2"))
    def test_duplicate_routes_denied(self):
        with self.assertRaises(RoutingError):
            select_route([self.route,self.route],"P1","WH","SKU")
    def test_stale_route_denied(self):
        with self.assertRaises(RoutingError):
            self.route.assert_current(replace(self.route,orders=replace(self.uni,generation=2)))
    def test_brand_fulfilment(self):
        route=replace(self.route,shipping=None)
        self.assertFalse(route.third_party_shipping)
        self.assertEqual(select_route([route],"P1","WH","SKU"),route)

class Inbox:
    def __init__(self):
        self.receipts=[]
        self.fail=False
    def credential(self,endpoint):
        return ("A1","fixture-webhook-key") if endpoint=="opaqueendpoint1" else None
    def lookup_awb(self,account,awb):
        return TrackingBinding("A1","P1","PKG1","AWB1") if awb=="AWB1" else None
    def enqueue_tracking(self,binding,obs):
        if self.fail:
            raise OSError()
        self.receipts.append((binding,obs))
class WebhookTests(unittest.TestCase):
    def setUp(self):
        self.inbox=Inbox()
        app=FastAPI()
        app.include_router(create_tracking_router(self.inbox))
        self.client=TestClient(app)
        self.path="/logistics/events/opaqueendpoint1"
        self.headers={"x-api-key":"fixture-webhook-key"}
    def tearDown(self):
        self.client.close()
    def test_auth_required(self):
        self.assertEqual(self.client.post(self.path,json={"awb":"AWB1","shipment_status_id":7}).status_code,401)
    def test_known_delivery_queued_not_applied(self):
        r=self.client.post(self.path,headers=self.headers,json={"awb":"AWB1","shipment_status_id":7,
                           "current_status_id":999,"customer_phone":"PRIVATE"})
        self.assertEqual(r.status_code,200)
        self.assertEqual(self.inbox.receipts[0][1],{"status":"DELIVERED","shipment_status_id":7,"requires_reconciliation":True})
    def test_unknown_awb_no_attachment(self):
        self.assertEqual(self.client.post(self.path,headers=self.headers,json={"awb":"OTHER","shipment_status_id":7}).status_code,200)
        self.assertEqual(self.inbox.receipts,[])
    def test_unknown_status_preserved(self):
        self.client.post(self.path,headers=self.headers,json={"awb":"AWB1","shipment_status_id":999})
        self.assertEqual(self.inbox.receipts[0][1]["status"],"UNKNOWN")
    def test_durable_ack_failure(self):
        self.inbox.fail=True
        self.assertEqual(self.client.post(self.path,headers=self.headers,json={"awb":"AWB1","shipment_status_id":7}).status_code,503)
    def test_bad_payload(self):
        self.assertEqual(self.client.post(self.path,headers=self.headers,json={"awb":"AWB1","shipment_status_id":True}).status_code,400)
