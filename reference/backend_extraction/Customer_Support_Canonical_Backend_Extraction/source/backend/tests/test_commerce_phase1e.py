"""Phase 1E Universal Commerce Engine — Product Media Management tests (healthtribe_test)."""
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
from migrations.runners import apply_commerce_phase1e_migration
from repositories import commerce_catalog as repo
from repositories.profiles import _get_connection

JPEG_BYTES = b"\xff\xd8\xff\xe0" + (b"\x00" * 32)
PNG_BYTES = b"\x89PNG\r\n\x1a\n" + (b"\x00" * 32)
MP4_BYTES = b"\x00\x00\x00\x18ftypmp42" + (b"\x00" * 32)


class CommercePhase1ETests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_commerce_phase1e_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_listings: list[str] = []
        self.created_sellers: list[str] = []
        self.created_skus: list[str] = []
        self.created_products: list[str] = []
        self.created_categories: list[str] = []
        self.tmp_dir = Path(tempfile.mkdtemp(prefix="ht_commerce_media_"))
        self.orig_storage_root = storage.LOCAL_STORAGE_ROOT
        storage.LOCAL_STORAGE_ROOT = self.tmp_dir
        self._env_patch = patch.dict(
            os.environ,
            {"APP_ENV": "local", "LOCAL_STORAGE_ENABLED": "true"},
        )
        self._env_patch.start()
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)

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
                if self.created_categories:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'CATEGORY' AND entity_id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    cur.execute(
                        "DELETE FROM public.commerce_categories WHERE id = ANY(%s::uuid[])",
                        (self.created_categories,),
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
        email = f"p1e-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                    (uid, email, "Phase 1E User"),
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

    def test_01_auth_rbac_and_upload_validation(self) -> None:
        pid = str(uuid.uuid4())
        anon = TestClient(app)
        self.assertEqual(anon.get(f"/api/admin/commerce/products/{pid}/media").status_code, 401)
        self.assertEqual(
            anon.post(
                f"/api/admin/commerce/products/{pid}/media/upload",
                files={"file": ("a.jpg", JPEG_BYTES, "image/jpeg")},
            ).status_code,
            401,
        )

        non_admin = self._as_user(self.regular_user_id)
        self.assertEqual(non_admin.get(f"/api/admin/commerce/products/{pid}/media").status_code, 403)

        admin = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]
        cat = admin.post("/api/admin/commerce/categories", json={"name": f"MedCat {sfx}"}).json()
        self.created_categories.append(cat["id"])
        p1 = admin.post("/api/admin/commerce/products", json={"category_id": cat["id"], "name": f"MedP1 {sfx}"}).json()
        self.created_products.append(p1["id"])
        p2 = admin.post("/api/admin/commerce/products", json={"category_id": cat["id"], "name": f"MedP2 {sfx}"}).json()
        self.created_products.append(p2["id"])
        other_sku = admin.post(f"/api/admin/commerce/products/{p2['id']}/skus", json={"sku_code": f"MED-OTHER-{sfx}"}).json()
        self.created_skus.append(other_sku["id"])

        # Spoofed magic bytes -> 400
        self.assertEqual(
            admin.post(
                f"/api/admin/commerce/products/{p1['id']}/media/upload",
                files={"file": ("evil.jpg", b"not-a-jpeg", "image/jpeg")},
            ).status_code,
            400,
        )
        # Unsupported MIME -> 400
        self.assertEqual(
            admin.post(
                f"/api/admin/commerce/products/{p1['id']}/media/upload",
                files={"file": ("x.txt", b"hello", "text/plain")},
            ).status_code,
            400,
        )
        # Primary video rejected -> 422
        self.assertEqual(
            admin.post(
                f"/api/admin/commerce/products/{p1['id']}/media/upload",
                data={"is_primary": "true"},
                files={"file": ("v.mp4", MP4_BYTES, "video/mp4")},
            ).status_code,
            422,
        )
        # Cross-product SKU rejected -> 422
        self.assertEqual(
            admin.post(
                f"/api/admin/commerce/products/{p1['id']}/media/upload",
                data={"sku_id": other_sku["id"]},
                files={"file": ("a.jpg", JPEG_BYTES, "image/jpeg")},
            ).status_code,
            422,
        )

    def test_02_media_crud_primary_reorder_unpublished_guard_and_cleanup(self) -> None:
        admin = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        cat = admin.post("/api/admin/commerce/categories", json={"name": f"MedCat2 {sfx}"}).json()
        self.created_categories.append(cat["id"])
        prod = admin.post(
            "/api/admin/commerce/products",
            json={"category_id": cat["id"], "name": f"MedProd2 {sfx}", "status": "DRAFT"},
        ).json()
        self.created_products.append(prod["id"])
        sku = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/skus",
            json={"sku_code": f"MED-SKU-{sfx}", "status": "DRAFT"},
        ).json()
        self.created_skus.append(sku["id"])

        # Upload product JPEG (primary), product PNG, SKU JPEG (primary), and product MP4
        m1 = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"is_primary": "true", "alt_text": "Front", "display_order": "0"},
            files={"file": ("front.jpg", JPEG_BYTES, "image/jpeg")},
        )
        self.assertEqual(m1.status_code, 201, m1.text)
        m1_data = m1.json()
        self.assertTrue(storage.local_object_path("commerce-media", m1_data["storage_key"]).is_file())

        m2 = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"is_primary": "false", "alt_text": "Back", "display_order": "1"},
            files={"file": ("back.png", PNG_BYTES, "image/png")},
        ).json()
        m_sku = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"sku_id": sku["id"], "is_primary": "true", "alt_text": "SKU Front"},
            files={"file": ("sku.jpg", JPEG_BYTES, "image/jpeg")},
        ).json()
        m_vid = admin.post(
            f"/api/admin/commerce/products/{prod['id']}/media/upload",
            data={"is_primary": "false", "alt_text": "Demo"},
            files={"file": ("demo.mp4", MP4_BYTES, "video/mp4")},
        ).json()

        # Admin can view unpublished DRAFT product media
        self.assertEqual(admin.get(m1_data["url"]).status_code, 200)

        # Customer route blocks DRAFT product media (404)
        anon = TestClient(app)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m1_data['storage_key']}").status_code, 404)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 404)

        # Activate product & SKU, still blocked (404) until an effectively eligible ACTIVE listing exists
        self.assertEqual(
            admin.patch(f"/api/admin/commerce/products/{prod['id']}/status", json={"expected_version": 1, "status": "ACTIVE"}).status_code,
            200,
        )
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m1_data['storage_key']}").status_code, 404)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 404)

        self.assertEqual(
            admin.patch(f"/api/admin/commerce/skus/{sku['id']}/status", json={"expected_version": 1, "status": "ACTIVE"}).status_code,
            200,
        )
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m1_data['storage_key']}").status_code, 404)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 404)

        # Create ACTIVE seller + ACTIVE listing -> product & SKU media now accessible (200)
        seller = admin.post(
            "/api/admin/commerce/sellers",
            json={"seller_code": f"p1e-sel-{sfx}", "display_name": f"Med Seller {sfx}"},
        ).json()
        self.created_sellers.append(seller["id"])
        listing = admin.post(
            "/api/admin/commerce/listings",
            json={
                "seller_id": seller["id"],
                "sku_id": sku["id"],
                "mrp_paise": 10000,
                "selling_price_paise": 9000,
                "listing_status": "ACTIVE",
            },
        ).json()
        self.created_listings.append(listing["id"])
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m1_data['storage_key']}").status_code, 200)
        self.assertEqual(anon.get(f"/api/commerce/media/file/{m_sku['storage_key']}").status_code, 200)

        # Switch primary image from m1 to m2
        upd = admin.patch(
            f"/api/admin/commerce/products/{prod['id']}/media/{m2['id']}",
            json={"is_primary": True, "alt_text": "New Primary"},
        )
        self.assertEqual(upd.status_code, 200)
        self.assertTrue(upd.json()["is_primary"])
        listed = admin.get(f"/api/admin/commerce/products/{prod['id']}/media").json()["items"]
        m1_refreshed = next(x for x in listed if x["id"] == m1_data["id"])
        self.assertFalse(m1_refreshed["is_primary"])

        # Reorder
        reordered = admin.put(
            f"/api/admin/commerce/products/{prod['id']}/media/reorder",
            json={"media_ids": [m_vid["id"], m2["id"], m1_data["id"], m_sku["id"]]},
        )
        self.assertEqual(reordered.status_code, 200)

        # Failed-upload recovery: DB error after upload cleans up storage object
        with patch.object(repo, "create_product_media", side_effect=RuntimeError("db down")):
            with self.assertRaises(RuntimeError):
                admin.post(
                    f"/api/admin/commerce/products/{prod['id']}/media/upload",
                    files={"file": ("orphan.jpg", JPEG_BYTES, "image/jpeg")},
                )
        prod_dir = self.tmp_dir / "commerce-media" / "products" / prod["id"]
        # Only the 4 committed files exist; no 5th orphan file
        self.assertEqual(len(list(prod_dir.iterdir())), 4)

        # Delete m1 -> DB row & storage file removed + MEDIA_DELETE audit logged
        del_res = admin.delete(f"/api/admin/commerce/products/{prod['id']}/media/{m1_data['id']}")
        self.assertEqual(del_res.status_code, 200)
        self.assertFalse(storage.local_object_path("commerce-media", m1_data["storage_key"]).exists())
        audit = admin.get(f"/api/admin/commerce/audit?entity_type=PRODUCT_MEDIA&entity_id={m1_data['id']}").json()["items"]
        self.assertEqual(audit[0]["action"], "MEDIA_DELETE")
