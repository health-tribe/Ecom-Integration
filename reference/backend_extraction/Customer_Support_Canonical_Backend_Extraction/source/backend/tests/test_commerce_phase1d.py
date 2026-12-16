"""Phase 1D Universal Commerce Engine — SKU & Variant Management tests (healthtribe_test)."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import unittest
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from main import app
from migrations.runners import apply_commerce_phase1d_migration
from repositories.profiles import _get_connection


class CommercePhase1DTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_commerce_phase1d_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_skus: list[str] = []
        self.created_products: list[str] = []
        self.created_categories: list[str] = []
        self.created_attributes: list[str] = []
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_skus:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'SKU' AND entity_id = ANY(%s::uuid[])",
                        (self.created_skus,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_skus WHERE id = ANY(%s::uuid[])",
                        (self.created_skus,),
                    )
                if self.created_products:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'PRODUCT' AND entity_id = ANY(%s::uuid[])",
                        (self.created_products,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_products WHERE id = ANY(%s::uuid[])",
                        (self.created_products,),
                    )
                if self.created_categories:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type IN ('CATEGORY', 'CATEGORY_ATTRIBUTE') AND entity_id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_category_attributes WHERE category_id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    cur.execute(
                        "UPDATE public.commerce_categories SET parent_id = NULL WHERE id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_categories WHERE id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                if self.created_attributes:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'ATTRIBUTE' AND entity_id = ANY(%s::uuid[])",
                        (self.created_attributes,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_attribute_definitions WHERE id = ANY(%s::uuid[])",
                        (self.created_attributes,),
                    )
                if self.created_users:
                    cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute(
                        "DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])",
                        (self.created_users, self.created_users),
                    )
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()

    def _create_user(self, *, is_admin: bool) -> str:
        uid = str(uuid.uuid4())
        email = f"p1d-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                    (uid, email, "Phase 1D User"),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')",
                    (uid,),
                )
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
                cur.execute(
                    "INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, %s)",
                    (uid, "admin" if is_admin else "user"),
                )
        finally:
            conn.close()
        self.created_users.append(uid)
        return uid

    def _as_user(self, user_id: str) -> TestClient:
        app.dependency_overrides[get_current_user] = lambda: user_id
        return TestClient(app)

    def test_01_auth_and_rbac_enforced(self) -> None:
        anon = TestClient(app)
        pid = str(uuid.uuid4())
        self.assertEqual(anon.get(f"/api/admin/commerce/products/{pid}/skus").status_code, 401)
        self.assertEqual(
            anon.post(f"/api/admin/commerce/products/{pid}/skus", json={"sku_code": "SKU-1"}).status_code,
            401,
        )

        non_admin = self._as_user(self.regular_user_id)
        self.assertEqual(non_admin.get(f"/api/admin/commerce/products/{pid}/skus").status_code, 403)
        self.assertEqual(
            non_admin.post(f"/api/admin/commerce/products/{pid}/skus", json={"sku_code": "SKU-1"}).status_code,
            403,
        )

    def test_02_variant_skus_uniqueness_default_switch_and_guards(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        flavor = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"flv_{sfx}", "label": "Flavor", "data_type": "ENUM", "options_json": ["Choco", "Vanilla"]},
        ).json()
        self.created_attributes.append(flavor["id"])
        pack = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"pack_{sfx}", "label": "Pack", "data_type": "TEXT"},
        ).json()
        self.created_attributes.append(pack["id"])

        cat = client.post("/api/admin/commerce/categories", json={"name": f"Protein1D {sfx}"}).json()
        self.created_categories.append(cat["id"])
        other_cat = client.post("/api/admin/commerce/categories", json={"name": f"Other1D {sfx}"}).json()
        self.created_categories.append(other_cat["id"])

        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{cat['id']}/attributes",
                json={
                    "expected_version": 1,
                    "attributes": [
                        {"attribute_id": flavor["id"], "is_required": True, "is_variant_axis": True},
                        {"attribute_id": pack["id"], "is_required": False, "is_variant_axis": False},
                    ],
                },
            ).status_code,
            200,
        )

        prod = client.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "name": f"Whey1D {sfx}", "status": "ACTIVE"},
        ).json()
        self.created_products.append(prod["id"])

        # Missing required variant attribute -> 422
        self.assertEqual(
            client.post(
                f"/api/admin/commerce/products/{prod['id']}/skus",
                json={"sku_code": f"HT-BAD-{sfx}", "variant_attributes_json": {}},
            ).status_code,
            422,
        )
        # Non-variant-axis attribute supplied in variant_attributes_json -> 422
        self.assertEqual(
            client.post(
                f"/api/admin/commerce/products/{prod['id']}/skus",
                json={
                    "sku_code": f"HT-BAD2-{sfx}",
                    "variant_attributes_json": {f"flv_{sfx}": "Choco", f"pack_{sfx}": "Jar"},
                },
            ).status_code,
            422,
        )

        # Create default SKU 1 (Choco)
        r1 = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={
                "sku_code": f"HT-CHOCO-{sfx}",
                "barcode": f"89012345{sfx}",
                "variant_name": "Chocolate 1kg",
                "variant_attributes_json": {f"flv_{sfx}": "Choco"},
                "weight_grams": 1000,
                "dimensions_json": {"length_mm": 150, "width_mm": 150, "height_mm": 250},
                "is_default": True,
                "status": "ACTIVE",
            },
        )
        self.assertEqual(r1.status_code, 201, r1.text)
        sku1 = r1.json()
        self.created_skus.append(sku1["id"])
        self.assertTrue(sku1["is_default"])

        # Duplicate sku_code -> 409 COMMERCE_DUPLICATE_SKU
        r_dup_code = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"ht-choco-{sfx}", "variant_attributes_json": {f"flv_{sfx}": "Vanilla"}},
        )
        self.assertEqual(r_dup_code.status_code, 409)
        self.assertEqual(r_dup_code.json()["error"]["code"], "COMMERCE_DUPLICATE_SKU")

        # Duplicate barcode -> 409 COMMERCE_DUPLICATE_BARCODE
        r_dup_bar = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"HT-VAN-{sfx}", "barcode": f"89012345{sfx}", "variant_attributes_json": {f"flv_{sfx}": "Vanilla"}},
        )
        self.assertEqual(r_dup_bar.status_code, 409)
        self.assertEqual(r_dup_bar.json()["error"]["code"], "COMMERCE_DUPLICATE_BARCODE")

        # Duplicate variant combination -> 409 COMMERCE_DUPLICATE_SKU_VARIANT
        r_dup_var = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"HT-CHOCO2-{sfx}", "variant_attributes_json": {f"flv_{sfx}": "Choco"}},
        )
        self.assertEqual(r_dup_var.status_code, 409)
        self.assertEqual(r_dup_var.json()["error"]["code"], "COMMERCE_DUPLICATE_SKU_VARIANT")

        # Create SKU 2 (Vanilla) with is_default=True -> clears SKU 1 default atomically
        r2 = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={
                "sku_code": f"HT-VAN-{sfx}",
                "variant_name": "Vanilla 1kg",
                "variant_attributes_json": {f"flv_{sfx}": "Vanilla"},
                "is_default": True,
                "status": "ACTIVE",
            },
        )
        self.assertEqual(r2.status_code, 201, r2.text)
        sku2 = r2.json()
        self.created_skus.append(sku2["id"])
        self.assertFalse(client.get(f"/api/admin/commerce/skus/{sku1['id']}").json()["is_default"])
        self.assertTrue(client.get(f"/api/admin/commerce/skus/{sku2['id']}").json()["is_default"])

        # Unsafe category attribute removal/change invalidating SKUs -> 409 COMMERCE_ATTRIBUTE_IN_USE
        r_cat_unsafe = client.put(
            f"/api/admin/commerce/categories/{cat['id']}/attributes",
            json={"expected_version": 2, "attributes": []},
        )
        self.assertEqual(r_cat_unsafe.status_code, 409)
        self.assertEqual(r_cat_unsafe.json()["error"]["code"], "COMMERCE_ATTRIBUTE_IN_USE")

        # Unsafe product reparenting to category without flavor axis -> 409 COMMERCE_ATTRIBUTE_IN_USE
        r_prod_reparent = client.patch(
            f"/api/admin/commerce/products/{prod['id']}",
            json={"expected_version": 1, "category_id": other_cat["id"]},
        )
        self.assertEqual(r_prod_reparent.status_code, 409)
        self.assertEqual(r_prod_reparent.json()["error"]["code"], "COMMERCE_ATTRIBUTE_IN_USE")

        # Product soft-delete blocked while SKUs exist -> 409 COMMERCE_PRODUCT_HAS_SKUS
        r_del_prod = client.delete(f"/api/admin/commerce/products/{prod['id']}?expected_version=1")
        self.assertEqual(r_del_prod.status_code, 409)
        self.assertEqual(r_del_prod.json()["error"]["code"], "COMMERCE_PRODUCT_HAS_SKUS")

    def test_03_non_variant_sku_lifecycle_concurrency_and_audit(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        cat = client.post("/api/admin/commerce/categories", json={"name": f"SingleCat {sfx}"}).json()
        self.created_categories.append(cat["id"])
        prod = client.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "name": f"SingleProd {sfx}", "status": "ACTIVE"},
        ).json()
        self.created_products.append(prod["id"])

        # Product without variants: single SKU with empty variant_attributes_json={}
        r_sku = client.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"HT-SINGLE-{sfx}", "is_default": True},
        )
        self.assertEqual(r_sku.status_code, 201, r_sku.text)
        sku = r_sku.json()
        self.created_skus.append(sku["id"])
        self.assertEqual(sku["status"], "DRAFT")

        # Lifecycle: DRAFT -> ACTIVE -> INACTIVE
        self.assertEqual(
            client.patch(f"/api/admin/commerce/skus/{sku['id']}/status", json={"expected_version": 1, "status": "ACTIVE"}).json()["status"],
            "ACTIVE",
        )
        self.assertEqual(
            client.patch(f"/api/admin/commerce/skus/{sku['id']}/status", json={"expected_version": 2, "status": "INACTIVE"}).json()["status"],
            "INACTIVE",
        )

        # Concurrent updates with expected_version=3: 1 wins (200), 1 loses (409)
        def _patch(w: int) -> int:
            return self._as_user(self.admin_id).patch(
                f"/api/admin/commerce/skus/{sku['id']}",
                json={"expected_version": 3, "weight_grams": w},
            ).status_code

        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = sorted(pool.map(_patch, [500, 750]))
        self.assertEqual(statuses, [200, 409])

        # Soft delete with version=4
        r_del = client.delete(f"/api/admin/commerce/skus/{sku['id']}?expected_version=4")
        self.assertEqual(r_del.status_code, 200)
        self.assertEqual(r_del.json()["status"], "ARCHIVED")
        self.assertFalse(r_del.json()["is_default"])

        # Audit log verified
        audit = client.get(f"/api/admin/commerce/audit?entity_type=SKU&entity_id={sku['id']}")
        self.assertEqual(audit.status_code, 200)
        self.assertEqual(
            [a["action"] for a in audit.json()["items"]],
            ["SOFT_DELETE", "UPDATE", "STATUS_CHANGE", "STATUS_CHANGE", "CREATE"],
        )
