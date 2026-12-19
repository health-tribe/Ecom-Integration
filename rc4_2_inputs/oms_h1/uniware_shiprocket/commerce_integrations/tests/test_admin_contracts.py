import unittest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from commerce_integrations.admin_contracts import AdminPrincipal, create_commerce_admin_router


class _DummyAdminBackend:
    def list_connections(self, partner_id):
        return [{"partner_id": partner_id, "provider": "UNIWARE", "status": "ACTIVE"}]
    def verify_connection_readonly(self, partner_id, connection_id, actor_id):
        return {"partner_id": partner_id, "connection_id": connection_id, "verified": True}
    def update_capabilities(self, partner_id, connection_id, payload, actor_id):
        return {"partner_id": partner_id, "connection_id": connection_id, "capabilities": payload}
    def upsert_warehouse_mapping(self, partner_id, payload, actor_id):
        return {"partner_id": partner_id, "warehouse": payload}
    def list_suborders(self, partner_id, status):
        return []
    def approve_pickup(self, partner_id, package_id, remarks, actor_id):
        return {"partner_id": partner_id, "package_id": package_id, "pickup_approved": True}
    def list_exceptions(self, partner_id, status):
        return []
    def resolve_exception(self, partner_id, exception_id, payload, actor_id):
        return {"partner_id": partner_id, "exception_id": exception_id, "resolved": True}
    def monitoring_summary(self, partner_id):
        return {"partner_id": partner_id, "uncertain_operations": 0}
    def update_shipping_policy(self, partner_id, payload, actor_id):
        return {"partner_id": partner_id, "policy": payload}


class AdminContractTests(unittest.TestCase):
    def setUp(self):
        self.principal = AdminPrincipal("actor-1", "CUSTOMER_CARE", frozenset({"P1"}), "SELLER")
        self.backend = _DummyAdminBackend()

        def dep():
            return self.principal

        app_ro = FastAPI()
        app_ro.include_router(create_commerce_admin_router(self.backend, dep, allow_mutations=False))
        self.ro_client = TestClient(app_ro)

        app_rw = FastAPI()
        app_rw.include_router(create_commerce_admin_router(self.backend, dep, allow_mutations=True))
        self.rw_client = TestClient(app_rw)

    def tearDown(self):
        self.ro_client.close()
        self.rw_client.close()

    def test_unauthenticated_denied(self):
        app = FastAPI()
        app.include_router(create_commerce_admin_router(self.backend))
        with TestClient(app) as c:
            self.assertEqual(c.get("/api/v1/commerce-ops/partners/P1/connections").status_code, 401)

    def test_cross_partner_seller_scope_denied(self):
        self.assertEqual(self.ro_client.get("/api/v1/commerce-ops/partners/P2/connections").status_code, 403)
        self.assertEqual(self.ro_client.get("/api/v1/commerce-ops/partners/P1/connections").status_code, 200)

    def test_customer_care_cannot_mutate_even_when_enabled(self):
        r = self.rw_client.post(
            "/api/v1/commerce-ops/partners/P1/pickup-approvals",
            json={"package_id": "PKG1", "remarks": "approved"},
        )
        self.assertEqual(r.status_code, 403)

    def test_mutations_disabled_by_default(self):
        self.principal = AdminPrincipal("ops-1", "OPERATIONS_ADMIN", frozenset({"P1"}), "SELLER")
        r = self.ro_client.post(
            "/api/v1/commerce-ops/partners/P1/pickup-approvals",
            json={"package_id": "PKG1", "remarks": "approved"},
        )
        self.assertEqual(r.status_code, 403)
        r2 = self.rw_client.post(
            "/api/v1/commerce-ops/partners/P1/pickup-approvals",
            json={"package_id": "PKG1", "remarks": "approved"},
        )
        self.assertEqual(r2.status_code, 200)

    def test_finance_role_shipping_policy_only(self):
        self.principal = AdminPrincipal("fin-1", "FINANCE_ADMIN", frozenset(), "GLOBAL")
        r = self.rw_client.put(
            "/api/v1/commerce-ops/partners/P99/commercial-shipping-policy",
            json={"shipping_payer": "BRAND", "rto_charge_payer": "BRAND", "remarks": "Brand pays"},
        )
        self.assertEqual(r.status_code, 200)
