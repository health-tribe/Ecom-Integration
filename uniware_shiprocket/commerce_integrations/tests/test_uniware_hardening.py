import tempfile
import unittest
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from fastapi import FastAPI
from fastapi.testclient import TestClient

from commerce_integrations.local_reference import LocalReferenceStore
from commerce_integrations.tests.test_uniware import order, product
from commerce_integrations.uniware import create_uniware_router


class UniwareHardeningTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.store = LocalReferenceStore(Path(self.tmp.name) / "uc_harden.db")
        self.store.seed_seller("P1", "C1", "seller1", "fixture-password1", False)
        self.store.seed_product("C1", product("prod1", "var1", "sku1"), ["WH1"])
        self.store.seed_order("C1", order("O1", "I1", "prod1", "var1", "sku1", False, "WH1"), released=True)
        app = FastAPI()
        app.include_router(create_uniware_router(self.store), prefix="/uniware")
        self.client = TestClient(app)
        res = self.client.post("/uniware/authToken", json={"username": "seller1", "password": "fixture-password1"})
        self.headers = {"apiKey": res.json()["accessToken"]}

    def tearDown(self):
        self.client.close()
        self.tmp.cleanup()

    def test_self_shipping_rejects_bad_dates_and_tracking_url(self):
        bad_url_payload = {
            "orderItems": [{"orderItemId": "I1", "quantity": 1}],
            "selfShipping": {
                "deliveryPartner": "SELF",
                "deliveryCourier": "Local Courier",
                "dispatchDate": "2026-12-18",
                "invoiceDate": "2026-12-18",
                "invoiceNumber": "INV-1",
                "trackingId": "TRK-1",
                "trackingURL": "javascript:alert(1)",
            },
        }
        self.assertEqual(self.client.post("/uniware/orders/dispatch", json=bad_url_payload, headers=self.headers).status_code, 400)

        bad_date_payload = {
            "orderItems": [{"orderItemId": "I1", "quantity": 1}],
            "selfShipping": {
                "deliveryPartner": "SELF",
                "deliveryCourier": "Local Courier",
                "dispatchDate": "not-a-date-string",
                "invoiceDate": "2026-12-18",
                "invoiceNumber": "INV-1",
                "trackingId": "TRK-1",
                "trackingURL": "https://track.example.invalid/TRK-1",
            },
        }
        self.assertEqual(self.client.post("/uniware/orders/dispatch", json=bad_date_payload, headers=self.headers).status_code, 400)

    def test_self_shipping_valid_https_and_dates(self):
        ok_payload = {
            "orderItems": [{"orderItemId": "I1", "quantity": 1}],
            "selfShipping": {
                "deliveryPartner": "SELF",
                "deliveryCourier": "Local Courier",
                "dispatchDate": "2026-12-18T10:30:00+05:30",
                "invoiceDate": "2026-12-18",
                "invoiceNumber": "INV-1",
                "trackingId": "TRK-1",
                "tentativeDeliveryDate": "2026-12-20",
                "trackingURL": "https://track.example.invalid/TRK-1",
            },
        }
        r = self.client.post("/uniware/orders/dispatch", json=ok_payload, headers=self.headers)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["status"], "SUCCESS")

    def test_pack_item_rejects_invalid_invoice_date(self):
        self.store.seed_seller("P2", "C2", "seller2", "fixture-password2", True)
        self.store.seed_product("C2", product("prod2", "var2", "sku2"), ["WH2"])
        self.store.seed_order("C2", order("O2", "I2", "prod2", "var2", "sku2", True, "WH2"), released=True)
        h2 = {"apiKey": self.client.post("/uniware/authToken", json={"username": "seller2", "password": "fixture-password2"}).json()["accessToken"]}
        bad = {
            "boxHeight": 50, "boxLength": 100, "boxWidth": 100, "weight": 500,
            "orderItems": [{"orderItemId": "I2", "invoiceNumber": "INV1", "invoiceDate": "9999-99-99"}],
        }
        self.assertEqual(self.client.post("/uniware/orders/labels", json=bad, headers=h2).status_code, 400)

    def test_concurrent_disable_returns_401_not_500(self):
        class FlakyBackend:
            def resolve_token(self, token):
                from commerce_integrations.uniware import Seller
                return Seller("P1", "C1", False, 1)
            def products_count(self, seller):
                raise PermissionError("Connection no longer active")
            def products(self, seller, page, skus):
                raise PermissionError("Connection no longer active")
            def orders(self, seller, page, size, start, end, order_id):
                raise PermissionError("Connection no longer active")
            def inventory(self, seller, rows):
                raise PermissionError("Connection no longer active")
            def order_event(self, seller, kind, payload):
                raise PermissionError("Connection no longer active")
            def courier(self, seller, item_ids):
                raise PermissionError("Connection no longer active")
            def label(self, seller, item_ids):
                raise PermissionError("Connection no longer active")
            def authenticate(self, u, p):
                return None

        app = FastAPI()
        app.include_router(create_uniware_router(FlakyBackend()), prefix="/uniware")
        with TestClient(app) as c:
            r = c.get("/uniware/productsCount", params={"publishedStatus": "PUBLISHED"}, headers={"apiKey": "tok"})
            self.assertEqual(r.status_code, 401)
            r2 = c.get("/uniware/products", params={"pageNumber": 1, "pageSize": 50, "publishedStatus": "PUBLISHED"}, headers={"apiKey": "tok"})
            self.assertEqual(r2.status_code, 401)

    def test_page_number_upper_bound(self):
        r = self.client.get(
            "/uniware/products",
            params={"pageNumber": 10001, "pageSize": 50, "publishedStatus": "PUBLISHED"},
            headers=self.headers,
        )
        self.assertEqual(r.status_code, 422)
