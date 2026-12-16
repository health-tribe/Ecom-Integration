"""Phase 1G Universal Commerce Engine — Final Catalog Hardening tests (healthtribe_test)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
import integrations.storage as storage
from main import app
from migrations.runners import (
    apply_commerce_phase1a_migration,
    apply_commerce_phase1b_migration,
    apply_commerce_phase1c_migration,
    apply_commerce_phase1d_migration,
    apply_commerce_phase1e_migration,
    apply_commerce_phase1f_migration,
)
from repositories import commerce_catalog as repo
from repositories.profiles import _get_connection

JPEG_BYTES = b"\xff\xd8\xff\xe0" + (b"\x00" * 32)


class CommercePhase1GTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        # Verify all 6 migrations run idempotently on healthtribe_test
        for runner in (
            apply_commerce_phase1a_migration,
            apply_commerce_phase1b_migration,
            apply_commerce_phase1c_migration,
            apply_commerce_phase1d_migration,
            apply_commerce_phase1e_migration,
            apply_commerce_phase1f_migration,
        ):
            runner.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_listings: list[str] = []
        self.created_sellers: list[str] = []
        self.created_skus: list[str] = []
        self.created_products: list[str] = []
        self.created_brands: list[str] = []
        self.created_categories: list[str] = []
        self.tmp_dir = Path(tempfile.mkdtemp(prefix="ht_commerce_1g_"))
        self.orig_storage_root = storage.LOCAL_STORAGE_ROOT
        storage.LOCAL_STORAGE_ROOT = self.tmp_dir
        self._env_patch = patch.dict(
            os.environ,
            {"APP_ENV": "local", "LOCAL_STORAGE_ENABLED": "true"},
        )
        self._env_patch.start()
        self.admin_id = self._create_admin()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self._env_patch.stop()
        storage.LOCAL_STORAGE_ROOT = self.orig_storage_root
        shutil.rmtree(self.tmp_dir, ignore_errors=True)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_listings:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'LISTING' AND entity_id = ANY(%s::uuid[])",
                        (self.created_listings,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_seller_listings WHERE id = ANY(%s::uuid[])",
                        (self.created_listings,),
                    )
                if self.created_sellers:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'SELLER' AND entity_id = ANY(%s::uuid[])",
                        (self.created_sellers,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_sellers WHERE id = ANY(%s::uuid[])",
                        (self.created_sellers,),
                    )
                if self.created_products:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type IN ('PRODUCT', 'PRODUCT_MEDIA') AND entity_id = ANY(%s::uuid[])",
                        (self.created_products,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_product_media WHERE product_id = ANY(%s::uuid[])",
                        (self.created_products,),
                    )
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
                        "DELETE FROM public.commerce_products WHERE id = ANY(%s::uuid[])",
                        (self.created_products,),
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
                if self.created_categories:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'CATEGORY' AND entity_id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    for cid in reversed(self.created_categories):
                        cur.execute("DELETE FROM public.commerce_categories WHERE id = %s::uuid", (cid,))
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

    def _create_admin(self) -> str:
        uid = str(uuid.uuid4())
        email = f"p1g-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)", (uid, email, "Phase 1G Admin"))
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
                cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin')", (uid,))
        finally:
            conn.close()
        self.created_users.append(uid)
        return uid

    def _admin_client(self) -> TestClient:
        app.dependency_overrides[get_current_user] = lambda: self.admin_id
        return TestClient(app)

    def test_01_effective_listing_eligibility_and_media_gating_preserve_status(self) -> None:
        admin = self._admin_client()
        anon = TestClient(app)
        sfx = uuid.uuid4().hex[:6]

        root_cat = admin.post("/api/admin/commerce/categories", json={"name": f"1G Root {sfx}"}).json()
        self.created_categories.append(root_cat["id"])
        child_cat = admin.post(
            "/api/admin/commerce/categories",
            json={"name": f"1G Child {sfx}", "parent_id": root_cat["id"]},
        ).json()
        self.created_categories.append(child_cat["id"])
        brand = admin.post("/api/admin/commerce/brands", json={"name": f"1G Brand {sfx}"}).json()
        self.created_brands.append(brand["id"])

        prod = admin.post(
            "/api/admin/commerce/products",
            json={
                "category_id": child_cat["id"],
                "brand_id": brand["id"],
                "name": f"1G Prod {sfx}",
                "status": "ACTIVE",
            },
        ).json()
        self.created_products.append(prod["id"])

        sku = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"1G-SKU-{sfx}", "status": "ACTIVE", "is_default": True},
        ).json()
        self.created_skus.append(sku["id"])

        m_prod = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"is_primary": "true"},
            files={"file": ("prod.jpg", JPEG_BYTES, "image/jpeg")},
        ).json()
        m_sku = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"sku_id": sku["id"], "is_primary": "true"},
            files={"file": ("sku.jpg", JPEG_BYTES, "image/jpeg")},
        ).json()

        # Before any seller/listing exists -> media blocked (404)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_prod['storage_key']}").status_code, 404)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 404)

        seller = admin.post(
            "/api/admin/commerce/sellers",
            json={"seller_code": f"1g-sel-{sfx}", "display_name": f"1G Seller {sfx}"},
        ).json()
        self.created_sellers.append(seller["id"])

        listing = admin.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": seller["id"],
                "sku_id": sku["id"],
                "mrp_paise": 25000,
                "selling_price_paise": 19900,
                "listing_status": "ACTIVE",
                "is_default_offer": True,
            },
        ).json()
        self.created_listings.append(listing["id"])

        # All dependencies active -> eligible and media accessible (200)
        self.assertTrue(repo.is_listing_effectively_eligible(listing["id"]))
        self.assertEqual(len(repo.list_eligible_listings(sku_id=sku["id"])), 1)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_prod['storage_key']}").status_code, 200)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 200)

        def _assert_blocked_and_restored(deactivate_fn, reactivate_fn):
            deactivate_fn()
            self.assertFalse(repo.is_listing_effectively_eligible(listing["id"]))
            self.assertEqual(repo.list_eligible_listings(product_id=prod["id"]), [])
            self.assertEqual(anon.get(f"/api/commerce/media/file/{m_prod['storage_key']}").status_code, 404)
            self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 404)
            # Configured listing_status must remain preserved as ACTIVE
            stored = admin.get(f"/api/admin/commerce/listings/{listing['id']}").json()
            self.assertEqual(stored["listing_status"], "ACTIVE")

            reactivate_fn()
            self.assertTrue(repo.is_listing_effectively_eligible(listing["id"]))
            self.assertEqual(anon.get(f"/api/commerce/media/file/{m_prod['storage_key']}").status_code, 200)
            self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 200)

        # 1. Ancestor category deactivated
        _assert_blocked_and_restored(
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/categories/{root_cat['id']}/deactivate", json={"expected_version": 1}).status_code, 200),
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/categories/{root_cat['id']}/activate", json={"expected_version": 2}).status_code, 200),
        )
        # 2. Brand deactivated
        _assert_blocked_and_restored(
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/brands/{brand['id']}/deactivate", json={"expected_version": 1}).status_code, 200),
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/brands/{brand['id']}/activate", json={"expected_version": 2}).status_code, 200),
        )
        # 3. Product deactivated
        _assert_blocked_and_restored(
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/products/{prod['id']}/status", json={"expected_version": 1, "status": "INACTIVE"}).status_code, 200),
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/products/{prod['id']}/status", json={"expected_version": 2, "status": "ACTIVE"}).status_code, 200),
        )
        # 4. SKU deactivated
        _assert_blocked_and_restored(
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/skus/{sku['id']}/status", json={"expected_version": 1, "status": "INACTIVE"}).status_code, 200),
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/skus/{sku['id']}/status", json={"expected_version": 2, "status": "ACTIVE"}).status_code, 200),
        )
        # 5. Seller suspended
        _assert_blocked_and_restored(
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/sellers/{seller['id']}/status", json={"expected_version": 1, "status": "SUSPENDED"}).status_code, 200),
            lambda: self.assertEqual(admin.patch(f"/api/admin/commerce/sellers/{seller['id']}/status", json={"expected_version": 2, "status": "ACTIVE"}).status_code, 200),
        )

        # 6. Listing paused -> ineligible & 404; reactivated -> eligible & 200
        self.assertEqual(
            admin.patch(
                f"/api/admin/commerce/listings/{listing['id']}/status",
                json={"expected_version": 1, "listing_status": "PAUSED"},
            ).status_code,
            200,
        )
        self.assertFalse(repo.is_listing_effectively_eligible(listing["id"]))
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_prod['storage_key']}").status_code, 404)
        self.assertEqual(
            admin.patch(
                f"/api/admin/commerce/listings/{listing['id']}/status",
                json={"expected_version": 2, "listing_status": "ACTIVE"},
            ).status_code,
            200,
        )
        self.assertTrue(repo.is_listing_effectively_eligible(listing["id"]))
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 200)

    def test_02_failed_upload_storage_recovery(self) -> None:
        admin = self._admin_client()
        sfx = uuid.uuid4().hex[:6]

        cat = admin.post("/api/admin/commerce/categories", json={"name": f"1G RecCat {sfx}"}).json()
        self.created_categories.append(cat["id"])
        prod = admin.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "name": f"1G RecProd {sfx}", "status": "DRAFT"},
        ).json()
        self.created_products.append(prod["id"])

        with patch.object(repo, "create_product_media", side_effect=RuntimeError("simulated db failure")):
            with self.assertRaises(RuntimeError):
                admin.post(
                    f"/api/admin/commerce/products/{prod['id']}/media/upload",
                    files={"file": ("fail.jpg", JPEG_BYTES, "image/jpeg")},
                )

        # Ensure no orphan file was left behind in commerce-media storage
        product_media_dir = self.tmp_dir / "commerce-media" / "products" / prod["id"]
        leftover = list(product_media_dir.glob("*")) if product_media_dir.exists() else []
        self.assertEqual(leftover, [])
