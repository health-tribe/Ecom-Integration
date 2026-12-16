import os
import unittest
import uuid
from concurrent.futures import ThreadPoolExecutor

import psycopg2
from fastapi.testclient import TestClient

from auth_deps import get_current_user
from main import app
from repositories.profiles import _get_connection


def _db_conn():
    return psycopg2.connect(os.environ["DATABASE_URL"])


def _cleanup_test_data(user_ids: list[str] | None = None):
    conn = _db_conn()
    try:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM commerce_seller_listings WHERE seller_id IN (SELECT id FROM commerce_sellers WHERE seller_code LIKE 'p1f-%')")
            cur.execute("DELETE FROM commerce_sellers WHERE seller_code LIKE 'p1f-%'")
            cur.execute("DELETE FROM commerce_skus WHERE sku_code LIKE 'P1F-%'")
            cur.execute("DELETE FROM commerce_products WHERE slug LIKE 'p1f-%'")
            cur.execute("DELETE FROM commerce_category_attributes WHERE category_id IN (SELECT id FROM commerce_categories WHERE slug LIKE 'p1f-%')")
            cur.execute("DELETE FROM commerce_attribute_definitions WHERE code LIKE 'p1f_%'")
            cur.execute("DELETE FROM commerce_categories WHERE slug LIKE 'p1f-%'")
            cur.execute("DELETE FROM commerce_brands WHERE slug LIKE 'p1f-%'")
            if user_ids:
                cur.execute("DELETE FROM commerce_catalog_audit_log WHERE actor_user_id = ANY(%s::uuid[])", (user_ids,))
                cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (user_ids, user_ids))
                cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (user_ids,))
                cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (user_ids,))
        conn.commit()
    finally:
        conn.close()


class TestCommercePhase1FSellersListings(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        _cleanup_test_data()

    def _create_user(self, *, is_admin: bool) -> str:
        uid = str(uuid.uuid4())
        email = f"p1f-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)", (uid, email, "Phase 1F User"))
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
                cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, %s)", (uid, "admin" if is_admin else "user"))
        finally:
            conn.close()
        self.created_users.append(uid)
        return uid

    def setUp(self):
        self.created_users: list[str] = []
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)
        app.dependency_overrides.clear()
        app.dependency_overrides[get_current_user] = lambda: self.admin_id
        self.client = TestClient(app)

    def tearDown(self):
        app.dependency_overrides.clear()
        _cleanup_test_data(self.created_users)

    def _create_catalog_chain(self, suffix: str = "a"):
        cat_parent = self.client.post(
            "/api/admin/commerce/categories",
            json={"name": f"P1F Root {suffix}", "slug": f"p1f-root-{suffix}"},
        )
        self.assertEqual(cat_parent.status_code, 201, cat_parent.text)
        parent_data = cat_parent.json()

        cat_child = self.client.post(
            "/api/admin/commerce/categories",
            json={"name": f"P1F Child {suffix}", "slug": f"p1f-child-{suffix}", "parent_id": parent_data["id"]},
        )
        self.assertEqual(cat_child.status_code, 201, cat_child.text)
        child_data = cat_child.json()

        brand = self.client.post(
            "/api/admin/commerce/brands",
            json={"name": f"P1F Brand {suffix}", "slug": f"p1f-brand-{suffix}"},
        )
        self.assertEqual(brand.status_code, 201, brand.text)
        brand_data = brand.json()

        prod = self.client.post(
            "/api/admin/commerce/products",
            json={
                "name": f"P1F Product {suffix}",
                "slug": f"p1f-prod-{suffix}",
                "category_id": child_data["id"],
                "brand_id": brand_data["id"],
                "product_type": "PHYSICAL",
                "status": "ACTIVE",
            },
        )
        self.assertEqual(prod.status_code, 201, prod.text)
        prod_data = prod.json()

        sku = self.client.post(
            f"/api/admin/commerce/products/{prod_data['id']}/skus",
            json={
                "sku_code": f"P1F-SKU-{suffix.upper()}",
                "status": "ACTIVE",
                "is_default": True,
            },
        )
        self.assertEqual(sku.status_code, 201, sku.text)
        return {
            "parent_cat": parent_data,
            "child_cat": child_data,
            "brand": brand_data,
            "product": prod_data,
            "sku": sku.json(),
        }

    def test_rbac_enforcement(self):
        app.dependency_overrides.clear()
        unauth = TestClient(app)
        self.assertEqual(unauth.get("/api/admin/commerce/sellers").status_code, 401)
        self.assertEqual(unauth.get("/api/admin/commerce/listings").status_code, 401)

        app.dependency_overrides[get_current_user] = lambda: self.regular_user_id
        self.assertEqual(unauth.post("/api/admin/commerce/sellers", json={"seller_code": "p1f-x", "display_name": "X"}).status_code, 403)
        self.assertEqual(unauth.get("/api/admin/commerce/listings").status_code, 403)

    def test_seller_crud_duplicates_and_delete_guard(self):
        s1 = self.client.post(
            "/api/admin/commerce/sellers",
            json={
                "seller_code": "p1f-ht-1p",
                "display_name": "Health Tribe Direct",
                "seller_type": "FIRST_PARTY",
                "default_inventory_authority": "LOCAL",
                "default_fulfilment_mode": "HEALTH_TRIBE",
            },
        )
        self.assertEqual(s1.status_code, 201, s1.text)
        s1_data = s1.json()
        self.assertEqual(s1_data["seller_type"], "FIRST_PARTY")
        self.assertEqual(s1_data["version"], 1)

        s2 = self.client.post(
            "/api/admin/commerce/sellers",
            json={
                "seller_code": "p1f-partner-3p",
                "display_name": "Partner Pharma",
                "seller_type": "THIRD_PARTY",
                "default_inventory_authority": "EXTERNAL_ERP",
                "default_fulfilment_mode": "PARTNER",
            },
        )
        self.assertEqual(s2.status_code, 201, s2.text)

        # Duplicate seller_code
        dup = self.client.post(
            "/api/admin/commerce/sellers",
            json={"seller_code": "p1f-ht-1p", "display_name": "Dup"},
        )
        self.assertEqual(dup.status_code, 409)
        self.assertEqual(dup.json()["error"]["code"], "COMMERCE_DUPLICATE_SELLER")

        # Update + optimistic lock conflict
        upd = self.client.patch(
            f"/api/admin/commerce/sellers/{s1_data['id']}",
            json={"expected_version": 1, "display_name": "Health Tribe Updated"},
        )
        self.assertEqual(upd.status_code, 200, upd.text)
        self.assertEqual(upd.json()["version"], 2)

        stale = self.client.patch(
            f"/api/admin/commerce/sellers/{s1_data['id']}",
            json={"expected_version": 1, "display_name": "Stale"},
        )
        self.assertEqual(stale.status_code, 409)
        self.assertEqual(stale.json()["error"]["code"], "COMMERCE_VERSION_CONFLICT")

        # List & filter
        listed = self.client.get("/api/admin/commerce/sellers", params={"seller_type": "THIRD_PARTY", "q": "Partner"})
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(len(listed.json()["items"]), 1)

        # Create listing -> blocks both seller delete and SKU delete
        chain = self._create_catalog_chain("del")
        lst = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s1_data["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 50000,
                "selling_price_paise": 45000,
                "listing_status": "DRAFT",
            },
        )
        self.assertEqual(lst.status_code, 201, lst.text)
        lst_data = lst.json()
        # Inherited seller defaults when omitted
        self.assertEqual(lst_data["inventory_authority"], "LOCAL")
        self.assertEqual(lst_data["fulfilment_mode"], "HEALTH_TRIBE")

        del_seller = self.client.delete(
            f"/api/admin/commerce/sellers/{s1_data['id']}",
            params={"expected_version": 2},
        )
        self.assertEqual(del_seller.status_code, 409)
        self.assertEqual(del_seller.json()["error"]["code"], "COMMERCE_SELLER_IN_USE")

        del_sku = self.client.delete(
            f"/api/admin/commerce/skus/{chain['sku']['id']}",
            params={"expected_version": chain["sku"]["version"]},
        )
        self.assertEqual(del_sku.status_code, 409)
        self.assertEqual(del_sku.json()["error"]["code"], "COMMERCE_SKU_IN_USE")

        # Delete listing, then delete seller succeeds
        del_lst = self.client.delete(
            f"/api/admin/commerce/listings/{lst_data['id']}",
            params={"expected_version": lst_data["version"]},
        )
        self.assertEqual(del_lst.status_code, 200, del_lst.text)

        del_seller_ok = self.client.delete(
            f"/api/admin/commerce/sellers/{s1_data['id']}",
            params={"expected_version": 2},
        )
        self.assertEqual(del_seller_ok.status_code, 200, del_seller_ok.text)

    def test_multi_seller_pricing_and_publishability_guards(self):
        chain = self._create_catalog_chain("pub")
        s1 = self.client.post(
            "/api/admin/commerce/sellers",
            json={"seller_code": "p1f-s1", "display_name": "Seller One", "seller_type": "FIRST_PARTY"},
        ).json()
        s2 = self.client.post(
            "/api/admin/commerce/sellers",
            json={
                "seller_code": "p1f-s2",
                "display_name": "Seller Two",
                "seller_type": "THIRD_PARTY",
                "default_inventory_authority": "HYBRID",
                "default_fulfilment_mode": "PARTNER",
            },
        ).json()

        # Price validation: selling > mrp -> 422
        bad_price = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s1["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 10000,
                "selling_price_paise": 12000,
            },
        )
        self.assertEqual(bad_price.status_code, 422)

        # Zero price cannot be ACTIVE
        zero_active = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s1["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 10000,
                "selling_price_paise": 0,
                "listing_status": "ACTIVE",
            },
        )
        self.assertEqual(zero_active.status_code, 422)

        # Create valid ACTIVE listing for s1 and DRAFT for s2
        l1 = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s1["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 29900,
                "selling_price_paise": 24900,
                "is_coin_redeemable": True,
                "max_coin_redemption_silver": 50,
                "is_default_offer": True,
                "listing_status": "ACTIVE",
            },
        )
        self.assertEqual(l1.status_code, 201, l1.text)

        l2 = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s2["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 29900,
                "selling_price_paise": 26900,
                "inventory_authority": "EXTERNAL_ERP",
                "fulfilment_mode": "PARTNER",
                "listing_status": "DRAFT",
            },
        )
        self.assertEqual(l2.status_code, 201, l2.text)
        l2_data = l2.json()

        # Duplicate (seller_id, sku_id) -> 409
        dup_l = self.client.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": s1["id"],
                "sku_id": chain["sku"]["id"],
                "mrp_paise": 29900,
                "selling_price_paise": 25900,
            },
        )
        self.assertEqual(dup_l.status_code, 409)
        self.assertEqual(dup_l.json()["error"]["code"], "COMMERCE_DUPLICATE_LISTING")

        # Update price conflict across partial update: selling > existing mrp -> 422
        bad_upd = self.client.patch(
            f"/api/admin/commerce/listings/{l2_data['id']}",
            json={"expected_version": 1, "selling_price_paise": 35000},
        )
        self.assertEqual(bad_upd.status_code, 422)

        # Suspend s2 -> cannot activate l2
        susp = self.client.patch(
            f"/api/admin/commerce/sellers/{s2['id']}/status",
            json={"expected_version": s2["version"], "status": "SUSPENDED"},
        )
        self.assertEqual(susp.status_code, 200)
        act_blocked = self.client.patch(
            f"/api/admin/commerce/listings/{l2_data['id']}/status",
            json={"expected_version": l2_data["version"], "listing_status": "ACTIVE"},
        )
        self.assertEqual(act_blocked.status_code, 422)

        # Reactivate s2, deactivate ancestor category -> still blocked
        self.client.patch(
            f"/api/admin/commerce/sellers/{s2['id']}/status",
            json={"expected_version": susp.json()["version"], "status": "ACTIVE"},
        )
        cat_off = self.client.patch(
            f"/api/admin/commerce/categories/{chain['parent_cat']['id']}/deactivate",
            json={"expected_version": chain["parent_cat"]["version"]},
        )
        self.assertEqual(cat_off.status_code, 200)
        act_cat_blocked = self.client.patch(
            f"/api/admin/commerce/listings/{l2_data['id']}/status",
            json={"expected_version": l2_data["version"], "listing_status": "ACTIVE"},
        )
        self.assertEqual(act_cat_blocked.status_code, 422)

        # Reactivate ancestor category -> activation succeeds
        self.client.patch(
            f"/api/admin/commerce/categories/{chain['parent_cat']['id']}/activate",
            json={"expected_version": cat_off.json()["version"]},
        )
        act_ok = self.client.patch(
            f"/api/admin/commerce/listings/{l2_data['id']}/status",
            json={"expected_version": l2_data["version"], "listing_status": "ACTIVE"},
        )
        self.assertEqual(act_ok.status_code, 200, act_ok.text)
        self.assertEqual(act_ok.json()["listing_status"], "ACTIVE")

        # Audit logs recorded for SELLER and LISTING
        aud_seller = self.client.get("/api/admin/commerce/audit", params={"entity_type": "SELLER"})
        self.assertEqual(aud_seller.status_code, 200)
        self.assertGreaterEqual(len(aud_seller.json()["items"]), 2)

        aud_listing = self.client.get("/api/admin/commerce/audit", params={"entity_type": "LISTING"})
        self.assertEqual(aud_listing.status_code, 200)
        self.assertGreaterEqual(len(aud_listing.json()["items"]), 2)

    def test_concurrent_default_offer_updates(self):
        chain = self._create_catalog_chain("conc")
        listings = []
        for idx in range(3):
            s = self.client.post(
                "/api/admin/commerce/sellers",
                json={"seller_code": f"p1f-c-{idx}", "display_name": f"Conc Seller {idx}"},
            ).json()
            lst = self.client.post(
                "/api/admin/commerce/listings",
                json={
                    "seller_id": s["id"],
                    "sku_id": chain["sku"]["id"],
                    "mrp_paise": 10000,
                    "selling_price_paise": 9000 + idx * 100,
                    "is_default_offer": (idx == 0),
                    "listing_status": "ACTIVE",
                },
            ).json()
            listings.append(lst)

        def _set_default(lst_row):
            local_client = TestClient(app)
            return local_client.patch(
                f"/api/admin/commerce/listings/{lst_row['id']}",
                json={"expected_version": lst_row["version"], "is_default_offer": True},
            )

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(_set_default, listings[1:]))

        self.assertEqual([r.status_code for r in results], [200, 200])
        listed = self.client.get("/api/admin/commerce/listings", params={"sku_id": chain["sku"]["id"]})
        self.assertEqual(listed.status_code, 200)
        defaults = [row for row in listed.json()["items"] if row["is_default_offer"]]
        self.assertEqual(len(defaults), 1)
