"""Phase 1B Universal Commerce Engine — Dynamic Category Attributes tests (healthtribe_test)."""
from __future__ import annotations

import unittest
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from main import app
from migrations.runners import apply_commerce_phase1b_migration
from repositories.profiles import _get_connection


class CommercePhase1BTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_commerce_phase1b_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_categories: list[str] = []
        self.created_attributes: list[str] = []
        self.admin_id = self._create_user(is_admin=True)
        self.regular_user_id = self._create_user(is_admin=False)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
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
        email = f"p1b-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                    (uid, email, "Phase 1B User"),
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
        self.assertEqual(anon.get("/api/admin/commerce/attributes").status_code, 401)
        self.assertEqual(
            anon.post("/api/admin/commerce/attributes", json={"code": "color", "label": "Color", "data_type": "TEXT"}).status_code,
            401,
        )

        non_admin = self._as_user(self.regular_user_id)
        self.assertEqual(non_admin.get("/api/admin/commerce/attributes").status_code, 403)
        self.assertEqual(
            non_admin.post("/api/admin/commerce/attributes", json={"code": "color", "label": "Color", "data_type": "TEXT"}).status_code,
            403,
        )

    def test_02_attribute_definitions_crud_types_and_conflicts(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        # Invalid shape rejections
        self.assertEqual(
            client.post("/api/admin/commerce/attributes", json={"code": f"e_{sfx}", "label": "E", "data_type": "ENUM", "options_json": []}).status_code,
            422,
        )
        self.assertEqual(
            client.post("/api/admin/commerce/attributes", json={"code": f"t_{sfx}", "label": "T", "data_type": "TEXT", "options_json": ["A"]}).status_code,
            422,
        )
        self.assertEqual(
            client.post("/api/admin/commerce/attributes", json={"code": f"b_{sfx}", "label": "B", "data_type": "BOOLEAN", "unit": "kg"}).status_code,
            422,
        )
        self.assertEqual(
            client.post("/api/admin/commerce/attributes", json={"code": f"d_{sfx}", "label": "D", "data_type": "ENUM", "options_json": ["Mint", "mint"]}).status_code,
            422,
        )

        # Create NUMBER with unit
        r_num = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"weight_{sfx}", "label": "Net Weight", "data_type": "NUMBER", "unit": "g"},
        )
        self.assertEqual(r_num.status_code, 201, r_num.text)
        attr = r_num.json()
        self.created_attributes.append(attr["id"])

        # Duplicate code -> 409
        r_dup = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"weight_{sfx}", "label": "Other", "data_type": "NUMBER"},
        )
        self.assertEqual(r_dup.status_code, 409)
        self.assertEqual(r_dup.json()["error"]["code"], "COMMERCE_DUPLICATE_ATTRIBUTE")

        # Update + stale version conflict -> 409
        r_upd = client.patch(
            f"/api/admin/commerce/attributes/{attr['id']}",
            json={"expected_version": 1, "label": "Pack Weight"},
        )
        self.assertEqual(r_upd.status_code, 200)
        self.assertEqual(r_upd.json()["version"], 2)
        self.assertEqual(
            client.patch(f"/api/admin/commerce/attributes/{attr['id']}", json={"expected_version": 1, "label": "Stale"}).status_code,
            409,
        )

        # Deactivate -> Activate -> Soft delete -> Recreate same code
        self.assertFalse(
            client.patch(f"/api/admin/commerce/attributes/{attr['id']}/deactivate", json={"expected_version": 2}).json()["is_active"]
        )
        self.assertTrue(
            client.patch(f"/api/admin/commerce/attributes/{attr['id']}/activate", json={"expected_version": 3}).json()["is_active"]
        )
        self.assertEqual(
            client.delete(f"/api/admin/commerce/attributes/{attr['id']}?expected_version=4").status_code,
            200,
        )
        r_recreate = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"weight_{sfx}", "label": "Recreated Weight", "data_type": "NUMBER", "unit": "g"},
        )
        self.assertEqual(r_recreate.status_code, 201)
        self.created_attributes.append(r_recreate.json()["id"])

    def test_03_category_mapping_inheritance_and_payload_validation(self) -> None:
        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        # Create 5 attribute types
        defs = {}
        specs = [
            ("origin", "Country of Origin", "TEXT", None, []),
            ("servings", "Servings", "NUMBER", "scoops", []),
            ("vegan", "Vegan", "BOOLEAN", None, []),
            ("flavor", "Flavor", "ENUM", None, ["Chocolate", "Vanilla"]),
            ("allergens", "Allergens", "MULTI_ENUM", None, ["Soy", "Dairy", "Gluten"]),
        ]
        for key, label, dtype, unit, opts in specs:
            r = client.post(
                "/api/admin/commerce/attributes",
                json={"code": f"{key}_{sfx}", "label": label, "data_type": dtype, "unit": unit, "options_json": opts},
            )
            self.assertEqual(r.status_code, 201, r.text)
            defs[key] = r.json()
            self.created_attributes.append(defs[key]["id"])

        # Inactive attribute cannot be mapped
        inactive_attr = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"inact_{sfx}", "label": "Inactive", "data_type": "TEXT", "is_active": False},
        ).json()
        self.created_attributes.append(inactive_attr["id"])

        parent = client.post("/api/admin/commerce/categories", json={"name": f"Nutrition {sfx}"}).json()
        self.created_categories.append(parent["id"])
        child = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": parent["id"], "name": f"Protein {sfx}"},
        ).json()
        self.created_categories.append(child["id"])

        # Duplicate attribute_id in PUT rejected (422)
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{parent['id']}/attributes",
                json={
                    "expected_version": 1,
                    "attributes": [
                        {"attribute_id": defs["origin"]["id"]},
                        {"attribute_id": defs["origin"]["id"]},
                    ],
                },
            ).status_code,
            422,
        )

        # BOOLEAN cannot be a variant axis (422)
        r_bad_axis = client.put(
            f"/api/admin/commerce/categories/{parent['id']}/attributes",
            json={
                "expected_version": 1,
                "attributes": [{"attribute_id": defs["vegan"]["id"], "is_variant_axis": True}],
            },
        )
        self.assertEqual(r_bad_axis.status_code, 422)
        self.assertEqual(r_bad_axis.json()["error"]["code"], "COMMERCE_ATTRIBUTE_CONFIG_CONFLICT")

        # Inactive attribute mapping rejected (422)
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{parent['id']}/attributes",
                json={
                    "expected_version": 1,
                    "attributes": [{"attribute_id": inactive_attr["id"]}],
                },
            ).status_code,
            422,
        )

        # Map origin (required), vegan, flavor (variant axis, required) on parent
        r_map_parent = client.put(
            f"/api/admin/commerce/categories/{parent['id']}/attributes",
            json={
                "expected_version": 1,
                "attributes": [
                    {"attribute_id": defs["origin"]["id"], "is_required": True, "is_filterable": True, "display_order": 1},
                    {"attribute_id": defs["vegan"]["id"], "is_required": False, "is_filterable": True, "display_order": 2},
                    {"attribute_id": defs["flavor"]["id"], "is_required": True, "is_variant_axis": True, "display_order": 3},
                ],
            },
        )
        self.assertEqual(r_map_parent.status_code, 200, r_map_parent.text)
        self.assertEqual(r_map_parent.json()["category_version"], 2)

        # In-use attribute cannot change data_type or be soft-deleted
        r_in_use_type = client.patch(
            f"/api/admin/commerce/attributes/{defs['origin']['id']}",
            json={"expected_version": 1, "data_type": "NUMBER"},
        )
        self.assertEqual(r_in_use_type.status_code, 409)
        self.assertEqual(r_in_use_type.json()["error"]["code"], "COMMERCE_ATTRIBUTE_IN_USE")
        self.assertEqual(
            client.delete(f"/api/admin/commerce/attributes/{defs['origin']['id']}?expected_version=1").status_code,
            409,
        )

        # Inheritance conflict: child cannot weaken parent's is_required=True -> False
        r_weaken = client.put(
            f"/api/admin/commerce/categories/{child['id']}/attributes",
            json={
                "expected_version": 1,
                "attributes": [{"attribute_id": defs["origin"]["id"], "is_required": False}],
            },
        )
        self.assertEqual(r_weaken.status_code, 409)
        self.assertEqual(r_weaken.json()["error"]["code"], "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT")

        # Inheritance conflict: child cannot flip flavor's is_variant_axis=True -> False
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{child['id']}/attributes",
                json={
                    "expected_version": 1,
                    "attributes": [{"attribute_id": defs["flavor"]["id"], "is_required": True, "is_variant_axis": False}],
                },
            ).status_code,
            409,
        )

        # Map servings + allergens directly on child; verify inherited + direct merge
        r_map_child = client.put(
            f"/api/admin/commerce/categories/{child['id']}/attributes",
            json={
                "expected_version": 1,
                "attributes": [
                    {"attribute_id": defs["servings"]["id"], "is_required": True, "is_filterable": True, "display_order": 4},
                    {"attribute_id": defs["allergens"]["id"], "is_required": False, "is_filterable": True, "display_order": 5},
                ],
            },
        )
        self.assertEqual(r_map_child.status_code, 200, r_map_child.text)
        body = r_map_child.json()
        self.assertEqual(len(body["direct_attributes"]), 2)
        self.assertEqual(len(body["inherited_attributes"]), 3)
        self.assertEqual(len(body["effective_attributes"]), 5)

        # Validate valid payload against child's effective schema
        v_ok = client.post(
            f"/api/admin/commerce/categories/{child['id']}/attributes/validate",
            json={
                "attributes": {
                    f"origin_{sfx}": "India",
                    f"servings_{sfx}": 30,
                    f"vegan_{sfx}": True,
                    f"allergens_{sfx}": ["Soy"],
                },
                "variant_attributes": {f"flavor_{sfx}": "Chocolate"},
            },
        )
        self.assertEqual(v_ok.status_code, 200)
        self.assertTrue(v_ok.json()["valid"], v_ok.json())

        # Validate invalid payload (missing required, bool as NUMBER, invalid ENUM, unknown key)
        v_bad = client.post(
            f"/api/admin/commerce/categories/{child['id']}/attributes/validate",
            json={
                "attributes": {
                    f"servings_{sfx}": True,
                    f"unknown_{sfx}": "x",
                },
                "variant_attributes": {f"flavor_{sfx}": "Mango"},
            },
        )
        self.assertEqual(v_bad.status_code, 200)
        self.assertFalse(v_bad.json()["valid"])
        self.assertGreaterEqual(len(v_bad.json()["errors"]), 4)

        # Audit log contains ATTRIBUTE and CATEGORY_ATTRIBUTE entries
        audit = client.get(f"/api/admin/commerce/audit?entity_type=CATEGORY_ATTRIBUTE&entity_id={child['id']}")
        self.assertEqual(audit.status_code, 200)
        self.assertEqual(audit.json()["items"][0]["action"], "MAP_SET")

    def test_04_parent_update_reparenting_deactivation_options_and_audit_atomicity(self) -> None:
        from unittest.mock import patch
        from repositories import commerce_catalog as repo

        client = self._as_user(self.admin_id)
        sfx = uuid.uuid4().hex[:6]

        attr = client.post(
            "/api/admin/commerce/attributes",
            json={"code": f"size_{sfx}", "label": "Size", "data_type": "ENUM", "options_json": ["S", "M"]},
        ).json()
        self.created_attributes.append(attr["id"])

        parent = client.post("/api/admin/commerce/categories", json={"name": f"Apparel {sfx}"}).json()
        self.created_categories.append(parent["id"])
        child = client.post(
            "/api/admin/commerce/categories",
            json={"parent_id": parent["id"], "name": f"Tees {sfx}"},
        ).json()
        self.created_categories.append(child["id"])
        other_parent = client.post("/api/admin/commerce/categories", json={"name": f"Gear {sfx}"}).json()
        self.created_categories.append(other_parent["id"])

        # Map size on child with is_required=False
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{child['id']}/attributes",
                json={"expected_version": 1, "attributes": [{"attribute_id": attr["id"], "is_required": False}]},
            ).status_code,
            200,
        )

        # 1. Parent update trying to enforce is_required=True conflicts with child's is_required=False
        r_par_conflict = client.put(
            f"/api/admin/commerce/categories/{parent['id']}/attributes",
            json={"expected_version": 1, "attributes": [{"attribute_id": attr["id"], "is_required": True}]},
        )
        self.assertEqual(r_par_conflict.status_code, 409)
        self.assertEqual(r_par_conflict.json()["error"]["code"], "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT")

        # 2. Reparenting child under other_parent (which requires size) conflicts (409)
        self.assertEqual(
            client.put(
                f"/api/admin/commerce/categories/{other_parent['id']}/attributes",
                json={"expected_version": 1, "attributes": [{"attribute_id": attr["id"], "is_required": True}]},
            ).status_code,
            200,
        )
        r_reparent = client.patch(
            f"/api/admin/commerce/categories/{child['id']}",
            json={"expected_version": 2, "parent_id": other_parent["id"]},
        )
        self.assertEqual(r_reparent.status_code, 409)
        self.assertEqual(r_reparent.json()["error"]["code"], "COMMERCE_ATTRIBUTE_INHERITANCE_CONFLICT")

        # 3. Option change immediately reflected in validation
        r_opt = client.patch(
            f"/api/admin/commerce/attributes/{attr['id']}",
            json={"expected_version": 1, "options_json": ["S", "M", "L"]},
        )
        self.assertEqual(r_opt.status_code, 200)
        self.assertTrue(
            client.post(
                f"/api/admin/commerce/categories/{child['id']}/attributes/validate",
                json={"attributes": {f"size_{sfx}": "L"}},
            ).json()["valid"]
        )

        # 4. Deactivating attribute causes validate to treat it as unmapped
        self.assertEqual(
            client.patch(f"/api/admin/commerce/attributes/{attr['id']}/deactivate", json={"expected_version": 2}).status_code,
            200,
        )
        self.assertFalse(
            client.post(
                f"/api/admin/commerce/categories/{child['id']}/attributes/validate",
                json={"attributes": {f"size_{sfx}": "L"}},
            ).json()["valid"]
        )

        # 5. Audit atomicity on attribute update
        before_cnt = len(client.get(f"/api/admin/commerce/audit?entity_type=ATTRIBUTE&entity_id={attr['id']}").json()["items"])
        with patch.object(repo, "_write_audit", side_effect=RuntimeError("simulated audit failure")):
            with self.assertRaises(RuntimeError):
                repo.update_attribute(attr["id"], self.admin_id, {"expected_version": 3, "label": "RolledBack"})
        self.assertEqual(client.get(f"/api/admin/commerce/attributes/{attr['id']}").json()["version"], 3)
        self.assertEqual(
            len(client.get(f"/api/admin/commerce/audit?entity_type=ATTRIBUTE&entity_id={attr['id']}").json()["items"]),
            before_cnt,
        )
