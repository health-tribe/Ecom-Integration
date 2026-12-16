"""Phase 1A Universal Commerce Engine — Category & Brand Management tests (healthtribe_test)."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import unittest
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from main import app
from migrations.runners import apply_commerce_phase1a_migration
from repositories.profiles import _get_connection


class CommercePhase1ATests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_commerce_phase1a_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_categories: list[str] = []
        self.created_brands: list[str] = []
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_categories:
                    cur.execute(
                        "DELETE FROM public.commerce_catalog_audit_log WHERE entity_type = 'CATEGORY' AND entity_id = ANY(%s::uuid[])",
                        (self.created_categories,),
                    )
                    # Delete deepest children first to satisfy ON DELETE RESTRICT self-FK.
                    cur.execute(
                        """
                        WITH RECURSIVE tree AS (
                            SELECT id, 0 AS depth FROM public.commerce_categories
                             WHERE id = ANY(%s::uuid[])
                        )
                        UPDATE public.commerce_categories SET parent_id = NULL WHERE id = ANY(%s::uuid[])
                        """,
                        (self.created_categories, self.created_categories),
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
        email = f"commerce-test-{uid[:8]}@example.test"
        mobile = f"+919{int(uuid.UUID(uid).int % 1000000000):09d}"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s) ON CONFLICT DO NOTHING",
                    (uid, email),
                )
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, mobile_no) VALUES (%s::uuid, %s, %s, %s)",
                    (uid, email, "Commerce Test User", mobile),
                )
                cur.execute(
                    """
                    INSERT INTO public.user_identity_links
                        (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                    VALUES (%s::uuid, %s::uuid, 'canonical', true, true)
                    """,
                    (uid, uid),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')",
                    (uid,),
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

    # ------------------------------------------------------------------
    # Security & RBAC
    # ------------------------------------------------------------------

    def test_01_auth_and_rbac_enforced(self) -> None:
        anon = TestClient(app)
        self.assertEqual(anon.get("/api/admin/commerce/categories").status_code, 401)
        self.assertEqual(anon.post("/api/admin/commerce/brands", json={"name": "Nope"}).status_code, 401)

        non_admin = self._as_user(self.regular_user_id)
        self.assertEqual(non_admin.get("/api/admin/commerce/categories").status_code, 403)
        self.assertEqual(non_admin.post("/api/admin/commerce/categories", json={"name": "Supplements"}).status_code, 403)
        self.assertEqual(non_admin.get("/api/admin/commerce/brands").status_code, 403)

    # ------------------------------------------------------------------
    # Categories CRUD, Hierarchy, Search, Pagination, Soft Delete & Audit
    # ------------------------------------------------------------------

    def test_02_category_hierarchy_search_pagination_and_soft_delete(self) -> None:
        client = self._as_user(self.admin_id)
        suffix = uuid.uuid4().hex[:6]

        r_root = client.post(
            "/api/admin/commerce/categories",
            json={
                "name": f"Supplements {suffix}",
                "description": "Nutrition & supplements",
                "image_key": f"media/commerce/categories/supp-{suffix}.png",
                "display_order": 1,
            },
        )
        self.assertEqual(r_root.status_code, 201, r_root.text)
        root = r_root.json()
        self.created_categories.append(root["id"])
        self.assertEqual(root["version"], 1)
        self.assertTrue(root["slug"].startswith("supplements-"))

        r_child = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": root["id"], "name": f"Protein {suffix}", "display_order": 2},
        )
        self.assertEqual(r_child.status_code, 201, r_child.text)
        child = r_child.json()
        self.created_categories.append(child["id"])

        r_grand = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": child["id"], "name": f"Whey Isolate {suffix}", "display_order": 3},
        )
        self.assertEqual(r_grand.status_code, 201, r_grand.text)
        grand = r_grand.json()
        self.created_categories.append(grand["id"])

        # Tree endpoint
        tree_res = client.get("/api/admin/commerce/categories/tree")
        self.assertEqual(tree_res.status_code, 200)
        root_nodes = [n for n in tree_res.json()["categories"] if n["id"] == root["id"]]
        self.assertEqual(len(root_nodes), 1)
        self.assertEqual(root_nodes[0]["children"][0]["id"], child["id"])
        self.assertEqual(root_nodes[0]["children"][0]["children"][0]["id"], grand["id"])

        # Search + parent_id + pagination
        search_res = client.get(f"/api/admin/commerce/categories?q=Isolate+{suffix}&limit=1&offset=0")
        self.assertEqual(search_res.status_code, 200)
        self.assertEqual(search_res.json()["total"], 1)
        self.assertEqual(search_res.json()["items"][0]["id"], grand["id"])

        children_res = client.get(f"/api/admin/commerce/categories?parent_id={root['id']}")
        self.assertEqual(children_res.status_code, 200)
        self.assertEqual(len(children_res.json()["items"]), 1)

        # Cannot delete parent while child exists
        del_parent = client.delete(f"/api/admin/commerce/categories/{root['id']}?expected_version=1")
        self.assertEqual(del_parent.status_code, 409)
        self.assertEqual(del_parent.json()["error"]["code"], "COMMERCE_CATEGORY_HAS_CHILDREN")

        # Deactivate -> Activate -> Soft Delete leaf
        deact = client.patch(
            f"/api/admin/commerce/categories/{grand['id']}/deactivate",
            json={"expected_version": 1},
        )
        self.assertEqual(deact.status_code, 200)
        self.assertFalse(deact.json()["is_active"])
        self.assertEqual(deact.json()["version"], 2)

        act = client.patch(
            f"/api/admin/commerce/categories/{grand['id']}/activate",
            json={"expected_version": 2},
        )
        self.assertEqual(act.status_code, 200)
        self.assertTrue(act.json()["is_active"])
        self.assertEqual(act.json()["version"], 3)

        deleted = client.delete(f"/api/admin/commerce/categories/{grand['id']}?expected_version=3")
        self.assertEqual(deleted.status_code, 200)
        self.assertIsNotNone(deleted.json()["deleted_at"])
        self.assertFalse(deleted.json()["is_active"])

        # Hidden by default, visible with include_deleted=true
        self.assertEqual(client.get(f"/api/admin/commerce/categories/{grand['id']}").status_code, 404)
        self.assertEqual(
            client.get(f"/api/admin/commerce/categories/{grand['id']}?include_deleted=true").status_code,
            200,
        )

        # Slug/name reusable after soft delete
        recreated = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": child["id"], "name": f"Whey Isolate {suffix}"},
        )
        self.assertEqual(recreated.status_code, 201, recreated.text)
        self.created_categories.append(recreated.json()["id"])

        # Audit log verified
        audit = client.get(f"/api/admin/commerce/audit?entity_type=CATEGORY&entity_id={grand['id']}")
        self.assertEqual(audit.status_code, 200)
        actions = [item["action"] for item in audit.json()["items"]]
        self.assertEqual(actions, ["SOFT_DELETE", "ACTIVATE", "DEACTIVATE", "CREATE"])

    # ------------------------------------------------------------------
    # Circular Hierarchy, Duplicates & Input Validation
    # ------------------------------------------------------------------

    def test_03_circular_hierarchy_duplicates_and_validation(self) -> None:
        client = self._as_user(self.admin_id)
        suffix = uuid.uuid4().hex[:6]

        a = client.post("/api/admin/commerce/categories", json={"name": f"RootA {suffix}"}).json()
        self.created_categories.append(a["id"])
        b = client.post(
            "/api/admin/commerce/categories", json={"parent_id": a["id"], "name": f"ChildB {suffix}"}
        ).json()
        self.created_categories.append(b["id"])
        c = client.post(
            "/api/admin/commerce/categories", json={"parent_id": b["id"], "name": f"GrandC {suffix}"}
        ).json()
        self.created_categories.append(c["id"])

        # Self-parenting blocked
        r_self = client.patch(
            f"/api/admin/commerce/categories/{a['id']}",
            json={"expected_version": 1, "parent_id": a["id"]},
        )
        self.assertEqual(r_self.status_code, 422)
        self.assertEqual(r_self.json()["error"]["code"], "COMMERCE_CIRCULAR_HIERARCHY")

        # Ancestor-under-descendant blocked (A -> C)
        r_cycle = client.patch(
            f"/api/admin/commerce/categories/{a['id']}",
            json={"expected_version": 1, "parent_id": c["id"]},
        )
        self.assertEqual(r_cycle.status_code, 422)
        self.assertEqual(r_cycle.json()["error"]["code"], "COMMERCE_CIRCULAR_HIERARCHY")

        # Duplicate sibling name blocked (case-insensitive)
        r_dup = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": a["id"], "name": f"childb {suffix}", "slug": f"childb-alt-{suffix}"},
        )
        self.assertEqual(r_dup.status_code, 409)
        self.assertEqual(r_dup.json()["error"]["code"], "COMMERCE_DUPLICATE_CATEGORY")

        # Reject absolute URL in image_key and extra unknown fields
        r_bad_key = client.post(
            "/api/admin/commerce/categories",
            json={"name": f"BadKey {suffix}", "image_key": "https://evil.test/x.png"},
        )
        self.assertEqual(r_bad_key.status_code, 422)

        r_extra = client.post(
            "/api/admin/commerce/brands",
            json={"name": f"Extra {suffix}", "unexpected_field": 123},
        )
        self.assertEqual(r_extra.status_code, 422)

    # ------------------------------------------------------------------
    # Brands CRUD & Optimistic Concurrency
    # ------------------------------------------------------------------

    def test_04_brands_crud_and_concurrency_conflict(self) -> None:
        client = self._as_user(self.admin_id)
        suffix = uuid.uuid4().hex[:6]

        r_brand = client.post(
            "/api/admin/commerce/brands",
            json={
                "name": f"HealthTribe Labs {suffix}",
                "logo_key": f"media/commerce/brands/ht-{suffix}.png",
            },
        )
        self.assertEqual(r_brand.status_code, 201, r_brand.text)
        brand = r_brand.json()
        self.created_brands.append(brand["id"])

        # Duplicate brand name rejected
        r_dup = client.post(
            "/api/admin/commerce/brands",
            json={"name": f"healthtribe labs {suffix}", "slug": f"ht-alt-{suffix}"},
        )
        self.assertEqual(r_dup.status_code, 409)
        self.assertEqual(r_dup.json()["error"]["code"], "COMMERCE_DUPLICATE_BRAND")

        # Concurrent updates with same expected_version=1: 1 wins (200), 1 loses (409)
        def _patch(new_name: str) -> int:
            local_client = self._as_user(self.admin_id)
            resp = local_client.patch(
                f"/api/admin/commerce/brands/{brand['id']}",
                json={"expected_version": 1, "name": new_name},
            )
            return resp.status_code

        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = sorted(pool.map(_patch, [f"HT Labs A {suffix}", f"HT Labs B {suffix}"]))
        self.assertEqual(statuses, [200, 409])

        # Brand soft delete with current version=2
        del_res = client.delete(f"/api/admin/commerce/brands/{brand['id']}?expected_version=2")
        self.assertEqual(del_res.status_code, 200)
        self.assertFalse(del_res.json()["is_active"])

    # ------------------------------------------------------------------
    # Hierarchy Integrity, Audit Atomicity & DB Isolation
    # ------------------------------------------------------------------

    def test_05_hierarchy_deactivation_archival_audit_atomicity_and_db_isolation(self) -> None:
        import os
        from unittest.mock import patch
        from repositories import commerce_catalog as repo

        client = self._as_user(self.admin_id)
        suffix = uuid.uuid4().hex[:6]

        parent = client.post("/api/admin/commerce/categories", json={"name": f"ParentH {suffix}"}).json()
        self.created_categories.append(parent["id"])
        child = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": parent["id"], "name": f"ChildH {suffix}"},
        ).json()
        self.created_categories.append(child["id"])

        # Deactivate parent while child is active: active tree must hide branch without promoting child to root
        deact_p = client.patch(
            f"/api/admin/commerce/categories/{parent['id']}/deactivate",
            json={"expected_version": 1},
        )
        self.assertEqual(deact_p.status_code, 200)
        active_tree_ids = [n["id"] for n in client.get("/api/admin/commerce/categories/tree?is_active=true").json()["categories"]]
        self.assertNotIn(parent["id"], active_tree_ids)
        self.assertNotIn(child["id"], active_tree_ids)

        # Archiving parent with active child blocked; deactivating child still blocks archiving parent
        self.assertEqual(
            client.delete(f"/api/admin/commerce/categories/{parent['id']}?expected_version=2").status_code,
            409,
        )
        deact_c = client.patch(
            f"/api/admin/commerce/categories/{child['id']}/deactivate",
            json={"expected_version": 1},
        )
        self.assertEqual(deact_c.status_code, 200)
        del_p_inactive_child = client.delete(f"/api/admin/commerce/categories/{parent['id']}?expected_version=2")
        self.assertEqual(del_p_inactive_child.status_code, 409)
        self.assertEqual(del_p_inactive_child.json()["error"]["code"], "COMMERCE_CATEGORY_HAS_CHILDREN")

        # Audit atomicity: failed brand update must not leave an audit entry
        brand = client.post("/api/admin/commerce/brands", json={"name": f"AtomicBrand {suffix}"}).json()
        self.created_brands.append(brand["id"])
        before_cnt = len(client.get(f"/api/admin/commerce/audit?entity_type=BRAND&entity_id={brand['id']}").json()["items"])
        with patch.object(repo, "_write_audit", side_effect=RuntimeError("simulated audit failure")):
            with self.assertRaises(RuntimeError):
                repo.update_brand(brand["id"], self.admin_id, {"expected_version": 1, "name": f"RolledBack {suffix}"})
        after_brand = client.get(f"/api/admin/commerce/brands/{brand['id']}").json()
        after_cnt = len(client.get(f"/api/admin/commerce/audit?entity_type=BRAND&entity_id={brand['id']}").json()["items"])
        self.assertEqual(after_brand["name"], f"AtomicBrand {suffix}")
        self.assertEqual(after_brand["version"], 1)
        self.assertEqual(after_cnt, before_cnt)

        # Production DB isolation guard
        with patch.dict(os.environ, {"DATABASE_URL": "postgresql://u:p@127.0.0.1:5432/healthtribe", "APP_ENV": "local"}):
            with self.assertRaises(RuntimeError):
                apply_commerce_phase1a_migration._assert_isolated_test_db()
        with patch.dict(os.environ, {"DATABASE_URL": "postgresql://u:p@127.0.0.1:5432/healthtribe_test", "APP_ENV": "production"}):
            with self.assertRaises(RuntimeError):
                apply_commerce_phase1a_migration._assert_isolated_test_db()
