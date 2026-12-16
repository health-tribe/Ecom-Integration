"""Phase 1C Universal Commerce Engine — Product Master tests (healthtribe_test)."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import unittest
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from main import app
from migrations.runners import apply_commerce_phase1c_coin_type_migration, apply_commerce_phase1c_migration
from repositories.profiles import _get_connection


class CommercePhase1CTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_commerce_phase1c_migration.migrate()
        apply_commerce_phase1c_coin_type_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_products: list[str] = []
        self.created_categories: list[str] = []
        self.created_brands: list[str] = []
        self.created_attributes: list[str] = []
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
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
                if self.created_brands:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'BRAND' AND entity_id = ANY(%s::uuid[])",
                        (self.created_brands,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_brands WHERE id = ANY(%s::uuid[])",
                        (self.created_brands,),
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
        email = f"p1c-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                    (uid, email, "Phase 1C User"),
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
        self.assertEqual(anon.get("/api/admin/commerce/products").status_code, 401)
        self.assertEqual(
            anon.post("/api/admin/commerce/products", json={"category_id": str(uuid.uuid4()), "name": "X"}).status_code,
            401,
        )

        non_admin = self._as_user(self.regular_user_id)
        self.assertEqual(non_admin.get("/api/admin/commerce/products").status_code, 403)
        self.assertEqual(
            non_admin.post("/api/admin/commerce/products", json={"category_id": str(uuid.uuid4()), "name": "X"}).status_code,
            403,
        )

    def test_02_product_crud_attribute_validation_lifecycle_and_in_use_guards(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        # Setup category hierarchy + attributes + brand
        origin = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"origin_{sfx}", "label": "Origin", "data_type": "TEXT"},
        ).json()
        self.created_attributes.append(origin["id"])
        flavor = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"flavor_{sfx}", "label": "Flavor", "data_type": "ENUM", "options_json": ["Choco", "Vanilla"]},
        ).json()
        self.created_attributes.append(flavor["id"])

        parent = client.post("/api/admin/commerce/categories", json={"name": f"Supps {sfx}"}).json()
        self.created_categories.append(parent["id"])
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{parent['id']}/attributes",
                json={
                    "expected_version": 1,
                    "attributes": [
                        {"attribute_id": origin["id"], "is_required": True},
                        {"attribute_id": flavor["id"], "is_required": True, "is_variant_axis": True},
                    ],
                },
            ).status_code,
            200,
        )
        cat = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": parent["id"], "name": f"Whey {sfx}"},
        ).json()
        self.created_categories.append(cat["id"])

        brand = client.post("/api/admin/commerce/brands", json={"name": f"HT Brand {sfx}"}).json()
        self.created_brands.append(brand["id"])

        # Missing required inherited attribute -> 422
        r_missing = client.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "brand_id": brand["id"], "name": f"Gold Whey {sfx}", "attributes_json": {}},
        )
        self.assertEqual(r_missing.status_code, 422)

        # Variant-axis attribute supplied on product master -> 422
        r_var_axis = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "name": f"Gold Whey {sfx}",
                "attributes_json": {f"origin_{sfx}": "India", f"flavor_{sfx}": "Choco"},
            },
        )
        self.assertEqual(r_var_axis.status_code, 422)

        # Valid create (DRAFT)
        r_prod = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "brand_id": brand["id"],
                "name": f"Gold Whey {sfx}",
                "subtitle": "24g protein per scoop",
                "product_type": "PHYSICAL",
                "attributes_json": {f"origin_{sfx}": "India"},
                "tax_rate_bps": 1800,
                "hsn_sac_code": "21069099",
                "is_coin_redeemable": True,
                "max_coin_discount_bps": 1000,
            },
        )
        self.assertEqual(r_prod.status_code, 201, r_prod.text)
        prod = r_prod.json()
        self.created_products.append(prod["id"])
        self.assertEqual(prod["status"], "DRAFT")
        self.assertEqual(prod["version"], 1)

        # Duplicate slug -> 409
        r_dup = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "name": f"Gold Whey {sfx}",
                "attributes_json": {f"origin_{sfx}": "India"},
            },
        )
        self.assertEqual(r_dup.status_code, 409)
        self.assertEqual(r_dup.json()["error"]["code"], "COMMERCE_DUPLICATE_PRODUCT")

        # Cannot soft-delete in-use category or brand (409)
        self.assertEqual(
            client.delete(f"/api/admin/commerce/categories/{cat['id']}?expected_version=1").status_code,
            409,
        )
        self.assertEqual(
            client.delete(f"/api/admin/commerce/brands/{brand['id']}?expected_version=1").status_code,
            409,
        )

        # Search + filter + pagination
        r_list = client.get(
            f"/api/admin/commerce/products?q=Gold+Whey+{sfx}&category_id={cat['id']}&brand_id={brand['id']}&status=DRAFT&limit=10&offset=0"
        )
        self.assertEqual(r_list.status_code, 200)
        self.assertEqual(r_list.json()["total"], 1)

        # Lifecycle: DRAFT -> ACTIVE -> INACTIVE -> ARCHIVED -> Soft Delete
        r_act = client.patch(
            f"/api/admin/commerce/products/{prod['id']}/status",
            json={"expected_version": 1, "status": "ACTIVE"},
        )
        self.assertEqual(r_act.status_code, 200)
        self.assertEqual(r_act.json()["status"], "ACTIVE")

        r_inact = client.patch(
            f"/api/admin/commerce/products/{prod['id']}/status",
            json={"expected_version": 2, "status": "INACTIVE"},
        )
        self.assertEqual(r_inact.status_code, 200)
        self.assertEqual(r_inact.json()["status"], "INACTIVE")

        r_del = client.delete(f"/api/admin/commerce/products/{prod['id']}?expected_version=3")
        self.assertEqual(r_del.status_code, 200)
        self.assertEqual(r_del.json()["status"], "ARCHIVED")
        self.assertIsNotNone(r_del.json()["deleted_at"])

        # Slug reusable after soft delete
        r_recreate = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "name": f"Gold Whey {sfx}",
                "attributes_json": {f"origin_{sfx}": "India"},
            },
        )
        self.assertEqual(r_recreate.status_code, 201)
        self.created_products.append(r_recreate.json()["id"])

        # Audit log verified
        audit = client.get(f"/api/admin/commerce/audit?entity_type=PRODUCT&entity_id={prod['id']}")
        self.assertEqual(audit.status_code, 200)
        self.assertEqual(
            [a["action"] for a in audit.json()["items"]],
            ["SOFT_DELETE", "STATUS_CHANGE", "STATUS_CHANGE", "CREATE"],
        )

    def test_03_product_concurrency_and_inactive_category_guard(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        cat = client.post("/api/admin/commerce/categories", json={"name": f"ConCat {sfx}"}).json()
        self.created_categories.append(cat["id"])
        prod = client.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "name": f"ConProd {sfx}"},
        ).json()
        self.created_products.append(prod["id"])

        # Deactivate category -> cannot activate product in inactive category (422)
        self.assertEqual(
            client.patch(f"/api/admin/commerce/categories/{cat['id']}/deactivate", json={"expected_version": 1}).status_code,
            200,
        )
        self.assertEqual(
            client.patch(f"/api/admin/commerce/products/{prod['id']}/status", json={"expected_version": 1, "status": "ACTIVE"}).status_code,
            422,
        )

        # Concurrent updates with expected_version=1: 1 wins (200), 1 loses (409)
        def _patch(title: str) -> int:
            return self._as_user(self.admin_id).patch(
                f"/api/admin/commerce/products/{prod['id']}",
                json={"expected_version": 1, "name": title},
            ).status_code

        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = sorted(pool.map(_patch, [f"ConProd A {sfx}", f"ConProd B {sfx}"]))
        self.assertEqual(statuses, [200, 409])

    def test_04_allowed_coin_type_config_validation_and_audit(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        cat = client.post("/api/admin/commerce/categories", json={"name": f"CoinCat {sfx}"}).json()
        self.created_categories.append(cat["id"])

        # Default BOTH when omitted, plus GOLD and SILVER explicit creations
        p_def = client.post("/api/admin/commerce/products", json={"category_id": cat["id"], "name": f"Def {sfx}"})
        self.assertEqual(p_def.status_code, 201, p_def.text)
        self.created_products.append(p_def.json()["id"])
        self.assertEqual(p_def.json()["allowed_coin_type"], "BOTH")

        p_gold = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "name": f"GoldOnly {sfx}",
                "is_coin_redeemable": True,
                "allowed_coin_type": "GOLD",
                "max_coin_discount_bps": 1500,
            },
        )
        self.assertEqual(p_gold.status_code, 201, p_gold.text)
        gold_id = p_gold.json()["id"]
        self.created_products.append(gold_id)
        self.assertEqual(p_gold.json()["allowed_coin_type"], "GOLD")
        self.assertEqual(p_gold.json()["max_coin_discount_bps"], 1500)

        p_silver = client.post(
            "/api/admin/commerce/products",
            json={
                "category_id": cat["id"],
                "name": f"SilverOnly {sfx}",
                "is_coin_redeemable": False,
                "allowed_coin_type": "SILVER",
                "max_coin_discount_bps": 2500,
            },
        )
        self.assertEqual(p_silver.status_code, 201, p_silver.text)
        self.created_products.append(p_silver.json()["id"])
        self.assertEqual(p_silver.json()["allowed_coin_type"], "SILVER")
        self.assertFalse(p_silver.json()["is_coin_redeemable"])
        self.assertEqual(p_silver.json()["max_coin_discount_bps"], 2500)

        # GET and List with allowed_coin_type filter
        g = client.get(f"/api/admin/commerce/products/{gold_id}")
        self.assertEqual(g.status_code, 200)
        self.assertEqual(g.json()["allowed_coin_type"], "GOLD")
        lst = client.get("/api/admin/commerce/products", params={"category_id": cat["id"], "allowed_coin_type": "GOLD"})
        self.assertEqual(lst.status_code, 200)
        self.assertEqual([item["id"] for item in lst.json()["items"]], [gold_id])

        # Invalid & null rejections on POST and PATCH
        self.assertEqual(
            client.post(
                "/api/admin/commerce/products",
                json={"category_id": cat["id"], "name": f"Bad {sfx}", "allowed_coin_type": "BRONZE"},
            ).status_code,
            422,
        )
        self.assertEqual(
            client.post(
                "/api/admin/commerce/products",
                json={"category_id": cat["id"], "name": f"NullPost {sfx}", "allowed_coin_type": None},
            ).status_code,
            422,
        )
        self.assertEqual(
            client.patch(
                f"/api/admin/commerce/products/{gold_id}",
                json={"expected_version": 1, "allowed_coin_type": "platinum"},
            ).status_code,
            422,
        )
        self.assertEqual(
            client.patch(
                f"/api/admin/commerce/products/{gold_id}",
                json={"expected_version": 1, "allowed_coin_type": None},
            ).status_code,
            422,
        )

        # Disable redemption while retaining allowed_coin_type and max_coin_discount_bps
        u1 = client.patch(
            f"/api/admin/commerce/products/{gold_id}",
            json={"expected_version": 1, "is_coin_redeemable": False},
        )
        self.assertEqual(u1.status_code, 200, u1.text)
        self.assertFalse(u1.json()["is_coin_redeemable"])
        self.assertEqual(u1.json()["allowed_coin_type"], "GOLD")
        self.assertEqual(u1.json()["max_coin_discount_bps"], 1500)

        # Dynamic coin type update + version conflict protection
        self.assertEqual(
            client.patch(
                f"/api/admin/commerce/products/{gold_id}",
                json={"expected_version": 1, "allowed_coin_type": "BOTH"},
            ).status_code,
            409,
        )
        u2 = client.patch(
            f"/api/admin/commerce/products/{gold_id}",
            json={"expected_version": 2, "allowed_coin_type": "SILVER"},
        )
        self.assertEqual(u2.status_code, 200, u2.text)
        self.assertEqual(u2.json()["allowed_coin_type"], "SILVER")
        self.assertEqual(u2.json()["max_coin_discount_bps"], 1500)

        # Audit log records old_values -> new_values for allowed_coin_type
        aud = client.get("/api/admin/commerce/audit", params={"entity_type": "PRODUCT", "entity_id": gold_id})
        self.assertEqual(aud.status_code, 200)
        latest = aud.json()["items"][0]
        self.assertEqual(latest["old_values"]["allowed_coin_type"], "GOLD")
        self.assertEqual(latest["new_values"]["allowed_coin_type"], "SILVER")
