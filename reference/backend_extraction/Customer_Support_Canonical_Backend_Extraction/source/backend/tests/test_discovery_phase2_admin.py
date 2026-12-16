"""Phase 2 Admin-Controlled Discovery CRUD API integration tests."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import json
import unittest
from unittest.mock import AsyncMock, patch
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from healthtribe_cache.core import CacheKeys, CacheSettings
from main import app
from migrations.runners import apply_discovery_migration
from repositories.profiles import _get_connection
import services.account_erasure_service as account_erasure_svc


class _FakeCache:
    def __init__(self) -> None:
        self.settings = CacheSettings(namespace="ht", environment="dev", enabled=True)
        self.client = object()
        self.keys = CacheKeys(self.settings)
        self.invalidate = AsyncMock()


class AdminDiscoveryPhase2Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_filters: list[str] = []
        self.created_stories: list[str] = []
        self.created_challenges: list[str] = []
        self._seeded_snapshot = self._snapshot_seeded_filters()
        self.orig_cache = getattr(app.state, "ht_cache", None)
        self.fake_cache = _FakeCache()
        app.state.ht_cache = self.fake_cache

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        app.state.ht_cache = self.orig_cache
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_filters:
                    cur.execute("DELETE FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])", (self.created_filters,))
                    cur.execute("DELETE FROM public.discovery_filter_audit_log WHERE filter_id = ANY(%s::uuid[])", (self.created_filters,))
                    cur.execute("DELETE FROM public.discovery_filters WHERE id = ANY(%s::uuid[])", (self.created_filters,))
                for row in self._seeded_snapshot:
                    cur.execute(
                        "DELETE FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid AND action = 'REORDER'",
                        (row["id"],),
                    )
                    cur.execute(
                        "UPDATE public.discovery_filters SET display_order = %s, version = %s WHERE id = %s::uuid",
                        (row["display_order"], row["version"], row["id"]),
                    )
                if self.created_stories:
                    cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (self.created_stories,))
                if self.created_challenges:
                    cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.created_challenges,))
                if self.created_users:
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()

    def _snapshot_seeded_filters(self) -> list[dict]:
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id::text, display_order, version FROM public.discovery_filters WHERE seed_key IS NOT NULL"
                )
                return [{"id": r[0], "display_order": r[1], "version": r[2]} for r in cur.fetchall()]
        finally:
            conn.close()

    def _create_user(
        self,
        label: str,
        *,
        is_admin: bool = False,
        alias_uuid: str | None = None,
        is_deleted: bool = False,
        link_active: bool = True,
    ) -> str:
        uid = str(uuid.uuid4())
        email = f"p2-{label}-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, is_deleted) VALUES (%s::uuid, %s, %s, %s)",
                    (uid, email, f"P2 {label}", is_deleted),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, %s)",
                    (uid, "deleted" if is_deleted else "active"),
                )
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, %s)",
                    (uid, uid, link_active),
                )
                if is_admin:
                    cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin')", (uid,))
                if alias_uuid:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (alias_uuid, f"alias-{alias_uuid[:8]}@example.test"))
                    cur.execute(
                        "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'mobile', true, true)",
                        (alias_uuid, uid),
                    )
        finally:
            conn.close()
        self.created_users.extend([uid, alias_uuid] if alias_uuid else [uid])
        return uid

    def _create_story(self, owner_id: str, *, deleted: bool = False) -> str:
        sid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.stories (id, user_id, caption, audience, image_urls, deleted_at) VALUES (%s::uuid, %s::uuid, 'Private caption test', 'discover', '[\"https://example.test/x.jpg\"]'::jsonb, CASE WHEN %s THEN NOW() ELSE NULL END)",
                    (sid, owner_id, deleted),
                )
        finally:
            conn.close()
        self.created_stories.append(sid)
        return sid

    def _create_challenge(self, creator_id: str, *, published: bool = True, kind: str = "OFFICIAL") -> str:
        cid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.challenges (id, title, status, created_by, challenge_kind, published_at) VALUES (%s::uuid, %s, 'ONGOING', %s::uuid, %s, CASE WHEN %s THEN NOW() ELSE NULL END)",
                    (cid, f"P2 Challenge {cid[:8]}", creator_id, kind, published and kind == "OFFICIAL"),
                )
                if kind == "OFFICIAL":
                    cur.execute(
                        "INSERT INTO public.challenge_config_versions (challenge_id, version_number, status, duration_days, completion_mode, rules, created_by, published_at) VALUES (%s::uuid, 1, %s, 7, 'STREAK', '{\"schema_version\":1}'::jsonb, %s::uuid, CASE WHEN %s THEN NOW() ELSE NULL END)",
                        (cid, "PUBLISHED" if published else "DRAFT", creator_id, published),
                    )
        finally:
            conn.close()
        self.created_challenges.append(cid)
        return cid

    def _as_user(self, uid: str) -> None:
        app.dependency_overrides[get_current_user] = lambda: uid

    def test_01_authorization_and_registry(self) -> None:
        member = self._create_user("non_admin", is_admin=False)
        admin = self._create_user("admin_auth", is_admin=True)

        with TestClient(app) as client:
            # Unauthenticated -> 401
            self.assertEqual(client.get("/api/admin/discovery/registry").status_code, 401)
            self.assertEqual(client.get("/api/admin/discovery/filters").status_code, 401)

            # Authenticated non-admin -> 403 (real require_admin_role check against user_roles)
            self._as_user(member)
            self.assertEqual(client.get("/api/admin/discovery/registry").status_code, 403)
            self.assertEqual(client.post("/api/admin/discovery/filters", json={
                "name": "Blocked", "content_type": "PROFILE", "selection_mode": "MANUAL"
            }).status_code, 403)

            # Admin -> 200 registry with verified fields and no sensitive/nonexistent fields
            self._as_user(admin)
            reg_resp = client.get("/api/admin/discovery/registry")
            self.assertEqual(reg_resp.status_code, 200)
            reg = reg_resp.json()
            self.assertTrue(reg["runtime_ready"])
            self.assertIsNone(reg["activation_blocked_reason"])
            self.assertEqual(reg["content_types"], ["PROFILE", "STORY", "CHALLENGE"])
            self.assertEqual(reg["max_rule_depth"], 2)
            self.assertEqual(reg["max_conditions"], 20)
            prof_fields = set(reg["fields_by_content_type"]["PROFILE"])
            for forbidden in ("hlth_issues", "gender", "date_of_birth", "age_cat", "weight_kg", "height_cm", "email", "mobile_no"):
                self.assertNotIn(forbidden, prof_fields)
            self.assertNotIn("views_count", reg["fields_by_content_type"]["STORY"])
            for forbidden_ch in ("difficulty", "category"):
                self.assertNotIn(forbidden_ch, reg["fields_by_content_type"]["CHALLENGE"])

    def test_02_filter_crud_validation_audit_cache_and_activation_gate(self) -> None:
        admin = self._create_user("admin_crud", is_admin=True)
        self._as_user(admin)

        with TestClient(app) as client:
            app.state.ht_cache = self.fake_cache
            # Invalid configs rejected cleanly (422) without touching cache
            bad_payloads = (
                {"name": "Sensitive", "content_type": "PROFILE", "selection_mode": "AUTOMATIC", "rules_json": {"match": "ALL", "conditions": [{"field": "hlth_issues", "op": "contains_any", "value": ["diabetes"]}]}},
                {"name": "BadStory", "content_type": "STORY", "selection_mode": "AUTOMATIC", "rules_json": {"match": "ALL", "conditions": [{"field": "views_count", "op": "gt", "value": 5}]}},
                {"name": "BoolInt", "content_type": "STORY", "selection_mode": "AUTOMATIC", "rules_json": {"match": "ALL", "conditions": [{"field": "likes_count", "op": "gt", "value": True}]}},
                {"name": "BadManual", "content_type": "PROFILE", "selection_mode": "MANUAL", "rules_json": {"match": "ALL", "conditions": [{"field": "has_active_story", "op": "eq", "value": True}]}},
                {"name": "TooDeep", "content_type": "STORY", "selection_mode": "AUTOMATIC", "rules_json": {"match": "ALL", "conditions": [{"match": "ANY", "conditions": [{"match": "ALL", "conditions": [{"field": "likes_count", "op": "gte", "value": 1}]}]}]}},
                {"name": "BadSort", "content_type": "CHALLENGE", "selection_mode": "AUTOMATIC", "sort_config": {"field": "difficulty"}},
            )
            for payload in bad_payloads:
                r = client.post("/api/admin/discovery/filters", json=payload)
                self.assertEqual(r.status_code, 422, r.text)
            self.fake_cache.invalidate.assert_not_awaited()

            # Valid create -> defaults is_active=False, version=1
            create_resp = client.post("/api/admin/discovery/filters", json={
                "name": "Meal Champions",
                "description": "Nutrition challenge spotlight",
                "content_type": "CHALLENGE",
                "selection_mode": "HYBRID",
                "rules_json": {
                    "match": "ALL",
                    "conditions": [{"field": "activity_source_type", "op": "contains_any", "value": ["NUTRITION_DIARY"]}],
                },
                "sort_config": {"field": "joined_count", "direction": "DESC"},
                "display_order": 10,
            })
            self.assertEqual(create_resp.status_code, 201, create_resp.text)
            created = create_resp.json()
            fid = created["id"]
            self.created_filters.append(fid)
            self.assertFalse(created["is_active"])
            self.assertEqual(created["version"], 1)
            self.fake_cache.invalidate.assert_awaited_once_with(self.fake_cache.keys.discovery_filters_active())
            self.fake_cache.invalidate.reset_mock()

            # Duplicate case-insensitive name -> 409, no cache invalidation
            dup = client.post("/api/admin/discovery/filters", json={
                "name": "  meal champions  ",
                "content_type": "PROFILE",
                "selection_mode": "MANUAL",
            })
            self.assertEqual(dup.status_code, 409)
            self.fake_cache.invalidate.assert_not_awaited()

            # Retrieval (list + detail)
            listed = client.get("/api/admin/discovery/filters").json()["filters"]
            self.assertTrue(any(f["id"] == fid for f in listed))
            self.assertEqual(client.get(f"/api/admin/discovery/filters/{fid}").json()["name"], "Meal Champions")

            # Activation blocked when runtime readiness gate is False -> 409, version unchanged, no cache invalidation
            with patch("services.discovery_admin.DISCOVERY_RUNTIME_READY", False):
                act = client.patch(f"/api/admin/discovery/filters/{fid}/activate", json={"expected_version": 1})
                self.assertEqual(act.status_code, 409)
                self.assertIn("not ready", act.text.lower())
            self.assertEqual(client.get(f"/api/admin/discovery/filters/{fid}").json()["version"], 1)
            self.fake_cache.invalidate.assert_not_awaited()

            # Activation succeeds when runtime ready -> version becomes 2, then update/deactivate/delete
            act_ok = client.patch(f"/api/admin/discovery/filters/{fid}/activate", json={"expected_version": 1})
            self.assertEqual(act_ok.status_code, 200, act_ok.text)
            self.assertTrue(act_ok.json()["is_active"])
            self.assertEqual(act_ok.json()["version"], 2)
            self.fake_cache.invalidate.assert_awaited_once()
            self.fake_cache.invalidate.reset_mock()

            # Stale version update -> 409, no cache invalidation
            stale = client.patch(f"/api/admin/discovery/filters/{fid}", json={"expected_version": 99, "name": "Stale"})
            self.assertEqual(stale.status_code, 409)
            self.fake_cache.invalidate.assert_not_awaited()

            # Valid update -> version becomes 3, cache invalidated once
            upd = client.patch(f"/api/admin/discovery/filters/{fid}", json={
                "expected_version": 2,
                "name": "Meal Champions V2",
                "description": "Updated",
                "display_order": 12,
            })
            self.assertEqual(upd.status_code, 200, upd.text)
            self.assertEqual(upd.json()["version"], 3)
            self.fake_cache.invalidate.assert_awaited_once()
            self.fake_cache.invalidate.reset_mock()

            # Deactivate -> version becomes 4
            deact = client.patch(f"/api/admin/discovery/filters/{fid}/deactivate", json={"expected_version": 3})
            self.assertEqual(deact.status_code, 200)
            self.assertEqual(deact.json()["version"], 4)
            self.assertFalse(deact.json()["is_active"])
            self.fake_cache.invalidate.assert_awaited_once()
            self.fake_cache.invalidate.reset_mock()

            # Soft delete -> 404 on normal GET, visible on include_deleted=true, audit preserved without PII
            deleted = client.delete(f"/api/admin/discovery/filters/{fid}?expected_version=4")
            self.assertEqual(deleted.status_code, 200)
            self.assertIsNotNone(deleted.json()["deleted_at"])
            self.assertEqual(client.get(f"/api/admin/discovery/filters/{fid}").status_code, 404)
            self.assertEqual(client.get(f"/api/admin/discovery/filters/{fid}?include_deleted=true").status_code, 200)

            audits = client.get(f"/api/admin/discovery/audit?filter_id={fid}").json()["items"]
            actions = [a["action"] for a in audits]
            self.assertEqual(actions, ["SOFT_DELETE", "DEACTIVATE", "UPDATE", "ACTIVATE", "CREATE"])
            audit_dump = json.dumps(audits)
            for pii in ("email", "mobile_no", "phone", "full_name", "@example.test"):
                self.assertNotIn(pii, audit_dump)

    def test_03_content_mapping_crud_canonical_and_mode_guards(self) -> None:
        admin = self._create_user("admin_items", is_admin=True)
        alias_uuid = str(uuid.uuid4())
        user_canon = self._create_user("member_canon", alias_uuid=alias_uuid)
        user_deleted = self._create_user("member_del", is_deleted=True)
        unmapped_uuid = str(uuid.uuid4())

        story_live = self._create_story(user_canon, deleted=False)
        story_deleted = self._create_story(user_canon, deleted=True)
        chal_live = self._create_challenge(admin, published=True, kind="OFFICIAL")
        chal_draft = self._create_challenge(admin, published=False, kind="OFFICIAL")
        chal_social = self._create_challenge(admin, published=False, kind="SOCIAL")

        self._as_user(admin)
        with TestClient(app) as client:
            f_prof = client.post("/api/admin/discovery/filters", json={"name": "Curated Profiles", "content_type": "PROFILE", "selection_mode": "HYBRID"}).json()
            f_story = client.post("/api/admin/discovery/filters", json={"name": "Curated Stories", "content_type": "STORY", "selection_mode": "MANUAL"}).json()
            f_chal = client.post("/api/admin/discovery/filters", json={"name": "Curated Challenges", "content_type": "CHALLENGE", "selection_mode": "AUTOMATIC"}).json()
            self.created_filters.extend([f_prof["id"], f_story["id"], f_chal["id"]])

            # Reject invalid references, deleted/unpublished targets, type mismatches, and mode incompatibilities
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={
                "expected_version": 1, "entity_type": "PROFILE", "entity_id": unmapped_uuid, "item_action": "INCLUDE",
            }).status_code, 422)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={
                "expected_version": 1, "entity_type": "PROFILE", "entity_id": user_deleted, "item_action": "PIN", "pin_order": 0,
            }).status_code, 422)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={
                "expected_version": 1, "entity_type": "STORY", "entity_id": story_live, "item_action": "INCLUDE",
            }).status_code, 422)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_story['id']}/items", json={
                "expected_version": 1, "entity_type": "STORY", "entity_id": story_deleted, "item_action": "INCLUDE",
            }).status_code, 422)
            # AUTOMATIC rejects INCLUDE/PIN but allows EXCLUDE
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_chal['id']}/items", json={
                "expected_version": 1, "entity_type": "CHALLENGE", "entity_id": chal_live, "item_action": "PIN", "pin_order": 0,
            }).status_code, 422)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_chal['id']}/items", json={
                "expected_version": 1, "entity_type": "CHALLENGE", "entity_id": chal_draft, "item_action": "EXCLUDE",
            }).status_code, 201)

            # Switch challenge filter to HYBRID and reject draft/social challenge on INCLUDE
            up_chal = client.patch(f"/api/admin/discovery/filters/{f_chal['id']}", json={"expected_version": 2, "selection_mode": "HYBRID"})
            self.assertEqual(up_chal.status_code, 200)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_chal['id']}/items", json={
                "expected_version": 3, "entity_type": "CHALLENGE", "entity_id": chal_draft, "item_action": "INCLUDE",
            }).status_code, 422)
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_chal['id']}/items", json={
                "expected_version": 3, "entity_type": "CHALLENGE", "entity_id": chal_social, "item_action": "PIN", "pin_order": 0,
            }).status_code, 422)

            # Adding PROFILE using historical alias resolves strictly and persists canonical ID
            add_prof = client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={
                "expected_version": 1, "entity_type": "PROFILE", "entity_id": alias_uuid, "item_action": "PIN", "pin_order": 0,
            })
            self.assertEqual(add_prof.status_code, 201, add_prof.text)
            item_p = add_prof.json()
            self.assertEqual(item_p["entity_id"], user_canon)
            self.assertEqual(item_p["filter_version"], 2)

            # Content-type change and incompatible AUTOMATIC switch blocked while PIN item exists
            self.assertEqual(client.patch(f"/api/admin/discovery/filters/{f_prof['id']}", json={
                "expected_version": 2, "content_type": "STORY",
            }).status_code, 409)
            self.assertEqual(client.patch(f"/api/admin/discovery/filters/{f_prof['id']}", json={
                "expected_version": 2, "selection_mode": "AUTOMATIC",
            }).status_code, 409)

            # Update mapping (PIN -> EXCLUDE) and remove mapping; original profile remains intact
            upd_item = client.patch(f"/api/admin/discovery/filters/{f_prof['id']}/items/{item_p['id']}", json={
                "expected_version": 2, "item_action": "EXCLUDE", "pin_order": None,
            })
            self.assertEqual(upd_item.status_code, 200)
            self.assertEqual(upd_item.json()["filter_version"], 3)
            self.assertEqual(len(client.get(f"/api/admin/discovery/filters/{f_prof['id']}/items").json()["items"]), 1)

            rem = client.delete(f"/api/admin/discovery/filters/{f_prof['id']}/items/{item_p['id']}?expected_version=3")
            self.assertEqual(rem.status_code, 200)
            self.assertEqual(rem.json()["filter_version"], 4)
            self.assertEqual(client.get(f"/api/admin/discovery/filters/{f_prof['id']}/items").json()["items"], [])

            # Source profile was never deleted
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT COUNT(*) FROM public.profiles WHERE id = %s::uuid", (user_canon,))
                    self.assertEqual(cur.fetchone()[0], 1)
            finally:
                conn.close()

    def test_04_reorder_concurrency_and_admin_erasure_compatibility(self) -> None:
        admin = self._create_user("admin_conc", is_admin=True)
        member = self._create_user("member_conc")
        self._as_user(admin)

        with TestClient(app) as client:
            f1 = client.post("/api/admin/discovery/filters", json={"name": "Conc A", "content_type": "PROFILE", "selection_mode": "MANUAL", "display_order": 10}).json()
            f2 = client.post("/api/admin/discovery/filters", json={"name": "Conc B", "content_type": "PROFILE", "selection_mode": "MANUAL", "display_order": 11}).json()
            self.created_filters.extend([f1["id"], f2["id"]])

            # Concurrent conflicting PATCH updates with same expected_version=1
            def _race(new_name: str) -> int:
                with TestClient(app) as race_client:
                    return race_client.patch(
                        f"/api/admin/discovery/filters/{f1['id']}",
                        json={"expected_version": 1, "name": new_name},
                    ).status_code

            with ThreadPoolExecutor(max_workers=2) as pool:
                statuses = list(pool.map(_race, ["Conc A Win", "Conc A Lose"]))
            self.assertEqual(sorted(statuses), [200, 409])

            # Partial reorder payload missing existing non-deleted filters -> 409
            self.assertEqual(client.put("/api/admin/discovery/filters/reorder", json={
                "filters": [{"filter_id": f1["id"], "expected_version": 2}]
            }).status_code, 409)

            # Full reorder across all non-deleted filters succeeds atomically
            all_filters = client.get("/api/admin/discovery/filters").json()["filters"]
            reversed_payload = [
                {"filter_id": row["id"], "expected_version": row["version"]}
                for row in reversed(all_filters)
            ]
            reordered = client.put("/api/admin/discovery/filters/reorder", json={"filters": reversed_payload})
            self.assertEqual(reordered.status_code, 200, reordered.text)
            out_ids = [f["id"] for f in reordered.json()["filters"]]
            self.assertEqual(out_ids, [row["id"] for row in reversed(all_filters)])

            # Add item so admin authored filter + item + audit log before erasure
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f2['id']}/items", json={
                "expected_version": 2, "entity_type": "PROFILE", "entity_id": member, "item_action": "INCLUDE",
            }).status_code, 201)

        # Delete admin account via ordered erasure; filter, item, and non-PII audit history stay intact
        with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
            for domain in ("social_graph", "auth", "shared", "profile"):
                account_erasure_svc.execute_erasure_domain(admin, domain)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.profiles WHERE id = %s::uuid", (admin,))
                self.assertEqual(cur.fetchone()[0], 0)
                cur.execute("SELECT created_by, updated_by FROM public.discovery_filters WHERE id = %s::uuid", (f2["id"],))
                self.assertEqual(cur.fetchone(), (None, None))
                cur.execute("SELECT COUNT(*), COUNT(actor_user_id) FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid", (f2["id"],))
                total_logs, non_null_actors = cur.fetchone()
                self.assertGreaterEqual(total_logs, 3)
                self.assertEqual(non_null_actors, 0)
        finally:
            conn.close()


if __name__ == "__main__":
    unittest.main()
