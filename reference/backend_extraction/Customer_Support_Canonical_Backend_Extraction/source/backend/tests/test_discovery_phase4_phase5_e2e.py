"""Phase 4 User-Facing Discovery API & Phase 5 End-to-End Integration Tests."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import unittest
from unittest.mock import AsyncMock
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from healthtribe_cache.core import CacheKeys, CacheSettings
from integrations.storage import local_object_path, public_media_api_url
from main import app
from migrations.runners import apply_discovery_migration
from repositories import discovery as admin_repo
from repositories.profiles import _get_connection
from scripts.maintenance.backfill_legacy_story_media import backfill_legacy_story_media
from services import discovery_admin as admin_svc


class _MemoryCache:
    def __init__(self) -> None:
        self.settings = CacheSettings(namespace="ht", environment="dev", enabled=True)
        self.client = object()
        self.keys = CacheKeys(self.settings)
        self.store: dict[str, object] = {}
        self.invalidate_calls = 0

    async def get_json(self, key: str):
        return self.store.get(key)

    async def put_json(self, key: str, value, ttl_seconds: int = 120) -> None:
        self.store[key] = json.loads(json.dumps(value))

    async def invalidate(self, *keys: str) -> None:
        self.invalidate_calls += 1
        for k in keys:
            self.store.pop(k, None)


class DiscoveryPhase4Phase5E2ETests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()

    def setUp(self) -> None:
        self.users: list[str] = []
        self.filters: list[str] = []
        self.stories: list[str] = []
        self.challenges: list[str] = []
        self.templates: list[str] = []
        self.local_files: list = []
        self.cache = _MemoryCache()
        self._seeded_snapshot = self._snapshot_seeded_filters()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        for fpath in self.local_files:
            try:
                if fpath.exists():
                    fpath.unlink()
            except OSError:
                pass
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.filters:
                    cur.execute("DELETE FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])", (self.filters,))
                    cur.execute("DELETE FROM public.discovery_filter_audit_log WHERE filter_id = ANY(%s::uuid[])", (self.filters,))
                    cur.execute("DELETE FROM public.discovery_filters WHERE id = ANY(%s::uuid[])", (self.filters,))
                for row in self._seeded_snapshot:
                    cur.execute("DELETE FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid AND action = 'REORDER'", (row["id"],))
                    cur.execute("UPDATE public.discovery_filters SET display_order = %s, version = %s WHERE id = %s::uuid", (row["display_order"], row["version"], row["id"]))
                if self.stories:
                    cur.execute("DELETE FROM public.story_likes WHERE story_id = ANY(%s::uuid[])", (self.stories,))
                    cur.execute("DELETE FROM public.story_fires WHERE story_id = ANY(%s::uuid[])", (self.stories,))
                    cur.execute("DELETE FROM public.story_comments WHERE story_id = ANY(%s::uuid[])", (self.stories,))
                    cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (self.stories,))
                if self.challenges:
                    cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (self.challenges,))
                    cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])", (self.challenges,))
                    cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.challenges,))
                    cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.challenges,))
                if self.templates:
                    cur.execute("DELETE FROM public.challenge_templates WHERE id = ANY(%s::uuid[])", (self.templates,))
                if self.users:
                    cur.execute("DELETE FROM public.moderation_legacy_media_attachments WHERE owner_user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.moderation_content_state WHERE owner_user_id = ANY(%s::uuid[]) OR target_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.moderation_restrictions WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.user_blocks WHERE blocker_user_id = ANY(%s::uuid[]) OR blocked_user_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.user_mutes WHERE muter_user_id = ANY(%s::uuid[]) OR muted_user_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.buddies WHERE user_id = ANY(%s::uuid[]) OR buddy_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.user_relationships WHERE follower_id = ANY(%s::uuid[]) OR following_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.user_follows WHERE follower_id = ANY(%s::uuid[]) OR following_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.user_onboarding WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.users, self.users))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.users,))
        finally:
            conn.close()

    def _snapshot_seeded_filters(self) -> list[dict]:
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT id::text, display_order, version FROM public.discovery_filters WHERE deleted_at IS NULL")
                return [{"id": r[0], "display_order": r[1], "version": r[2]} for r in cur.fetchall()]
        finally:
            conn.close()

    def _create_user(
        self,
        label: str,
        *,
        fitness_goal: str | None = "endurance",
        avatar_url: str | None = None,
        is_private: bool = False,
        is_hidden: bool = False,
        is_deactivated: bool = False,
        is_deleted: bool = False,
        is_admin: bool = False,
        followers_count: int = 0,
        alias_uuid: str | None = None,
        link_active: bool = True,
    ) -> str:
        uid = str(uuid.uuid4())
        email = f"e2e-{label}-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    """
                    INSERT INTO public.profiles
                        (id, email, full_name, avatar_url, fitness_goal, is_private, is_hidden_from_search,
                         is_deactivated, is_deleted, followers_count)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                    """,
                    (uid, email, f"E2E {label}", avatar_url, fitness_goal, is_private, is_hidden, is_deactivated, is_deleted, followers_count),
                )
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, %s)", (uid, "deleted" if is_deleted else "active"))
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
        self.users.extend([uid, alias_uuid] if alias_uuid else [uid])
        return uid

    def _create_story(
        self,
        owner_id: str,
        *,
        audience: str = "discover",
        caption: str = "E2E Story",
        hours_old: int = 1,
        expired: bool = False,
        deleted: bool = False,
        write_file_owner: str | None = None,
    ) -> tuple[str, str]:
        sid = str(uuid.uuid4())
        file_owner = write_file_owner or owner_id
        obj_path = f"{file_owner}/{sid[:8]}.jpg"
        st_file = local_object_path("story-assets", obj_path)
        st_file.parent.mkdir(parents=True, exist_ok=True)
        st_file.write_bytes(b"\xff\xd8\xffstory")
        self.local_files.append(st_file)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.stories
                        (id, user_id, caption, audience, image_urls, likes_count, created_at, expires_at, deleted_at)
                    VALUES (%s::uuid, %s::uuid, %s, %s, %s::jsonb, 3, %s, %s, CASE WHEN %s THEN NOW() ELSE NULL END)
                    """,
                    (
                        sid,
                        owner_id,
                        caption,
                        audience,
                        json.dumps([f"http://127.0.0.1:8000/api/stories/assets/file/{obj_path}"]),
                        datetime.now(timezone.utc) - timedelta(hours=hours_old),
                        datetime.now(timezone.utc) + timedelta(hours=-1 if expired else 24),
                        deleted,
                    ),
                )
        finally:
            conn.close()
        self.stories.append(sid)
        return sid, obj_path

    def _create_challenge(self, creator_id: str, *, status: str = "ONGOING", published: bool = True, withdrawn: bool = False, ended: bool = False, duration_days: int = 21) -> str:
        cid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.challenges
                        (id, title, description, card_image_key, status, created_by,
                         challenge_kind, published_at, withdrawn_at, end_at, is_reward_enabled)
                    VALUES (%s::uuid, %s, 'E2E challenge', 'admin-uploads/challenges/card.png', %s, %s::uuid,
                            'OFFICIAL', CASE WHEN %s THEN NOW() ELSE NULL END,
                            CASE WHEN %s THEN NOW() ELSE NULL END,
                            CASE WHEN %s THEN NOW() - INTERVAL '1 hour' ELSE NOW() + INTERVAL '14 days' END, TRUE)
                    """,
                    (cid, f"E2E Ch {cid[:6]}", status, creator_id, published, withdrawn, ended),
                )
                cv_id = str(uuid.uuid4())
                cur.execute(
                    "INSERT INTO public.challenge_config_versions (id, challenge_id, version_number, status, duration_days, completion_mode, rules, created_by, published_at) VALUES (%s::uuid, %s::uuid, 1, %s, %s, 'STREAK', '{\"schema_version\":1}'::jsonb, %s::uuid, CASE WHEN %s THEN NOW() ELSE NULL END)",
                    (cv_id, cid, "PUBLISHED" if published else "DRAFT", duration_days, creator_id, published),
                )
        finally:
            conn.close()
        self.challenges.append(cid)
        return cid

    def test_scenario_a_to_g_full_lifecycle_modes_privacy_media_and_challenges(self) -> None:
        admin = self._create_user("admin", is_admin=True)
        user_a_alias = str(uuid.uuid4())
        user_a = self._create_user("userA", fitness_goal="weight_loss", followers_count=50, alias_uuid=user_a_alias)
        user_b = self._create_user("userB", fitness_goal="weight_loss", avatar_url="https://bad.invalid/x.jpg", followers_count=100)
        # Fix user_a valid photo & private-board poisoned photo on user_hidden_bg
        valid_avatar = public_media_api_url("profile-images", f"{user_a}/avatar.jpg")
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (valid_avatar, user_a))
        finally:
            conn.close()

        buddy = self._create_user("buddy", fitness_goal="muscle_gain")
        priv_profile = self._create_user("priv", fitness_goal="weight_loss", is_private=True)
        hidden_profile = self._create_user("hid", fitness_goal="weight_loss", is_hidden=True)
        deact_profile = self._create_user("deact", fitness_goal="weight_loss", is_deactivated=True)
        restr_author = self._create_user("restr", fitness_goal="weight_loss")

        s_old, s_old_obj = self._create_story(user_a_alias, audience="discover", caption="Older public", hours_old=4, write_file_owner=user_a)
        s_friends, s_fr_obj = self._create_story(user_a_alias, audience="friends", caption="Newer friends", hours_old=1, write_file_owner=user_a)
        s_exp, _ = self._create_story(user_a, audience="discover", expired=True)
        s_del, _ = self._create_story(user_a, audience="discover", deleted=True)
        s_priv_own, _ = self._create_story(priv_profile, audience="discover")
        s_mod, _ = self._create_story(buddy, audience="discover")
        backfill_legacy_story_media(apply=True)

        c_pub = self._create_challenge(admin, duration_days=21)
        c_draft = self._create_challenge(admin, status="ONGOING", published=False, duration_days=21)
        c_withdrawn = self._create_challenge(admin, withdrawn=True, duration_days=21)
        c_ended = self._create_challenge(admin, ended=True, duration_days=21)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (buddy, user_a))
                cur.execute("INSERT INTO public.moderation_content_state (target_type, target_id, owner_user_id, state, reason_code) VALUES ('STORY', %s::uuid, %s::uuid, 'SOFT_HIDDEN', 'MOD')", (s_mod, buddy))
                cur.execute("INSERT INTO public.moderation_restrictions (user_id, restriction_type, status, source_rule, reason_code) VALUES (%s::uuid, 'SOCIAL_DISABLED', 'ACTIVE', 'MANUAL', 'MOD')", (restr_author,))
        finally:
            conn.close()

        with TestClient(app) as client:
            app.state.ht_cache = self.cache

            # Auth guards (unauthenticated 401; non-admin rejected from admin routes 403; inactive viewer 503)
            self.assertEqual(client.get("/api/discovery/filters").status_code, 401)
            app.dependency_overrides[get_current_user] = lambda: str(uuid.uuid4())
            self.assertEqual(client.get("/api/discovery/filters").status_code, 503)

            app.dependency_overrides[get_current_user] = lambda: buddy
            self.assertEqual(client.post("/api/admin/discovery/filters", json={"name": "Blocked", "content_type": "PROFILE", "selection_mode": "MANUAL"}).status_code, 403)

            # Seeded default filters remain inactive
            init_tabs = client.get("/api/discovery/filters")
            self.assertEqual(init_tabs.status_code, 200)
            self.assertEqual(init_tabs.headers.get("cache-control"), "private, no-store")
            self.assertEqual(init_tabs.json()["filters"], [])

            # --- Scenario A: Admin Create -> Preview -> Activate -> Rename -> Reorder -> Deactivate -> Soft-delete ---
            app.dependency_overrides[get_current_user] = lambda: admin
            r_hyb = client.post(
                "/api/admin/discovery/filters",
                json={
                    "name": "E2E People",
                    "description": "E2E dynamic tab",
                    "content_type": "PROFILE",
                    "selection_mode": "HYBRID",
                    "rules_json": {"field": "fitness_goal", "op": "eq", "value": "weight_loss"},
                    "sort_config": {"field": "followers_count", "direction": "DESC"},
                    "display_order": 0,
                },
            )
            self.assertEqual(r_hyb.status_code, 201, r_hyb.text)
            f_prof = r_hyb.json()
            self.filters.append(f_prof["id"])

            # Scenario D items: PIN buddy (doesn't match weight_loss), EXCLUDE user_b (does match), PIN priv_profile (must NOT bypass privacy)
            r_pin_bud = client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={"expected_version": 1, "entity_type": "PROFILE", "entity_id": buddy, "item_action": "PIN", "pin_order": 0})
            self.assertEqual(r_pin_bud.status_code, 201)
            v = r_pin_bud.json()["filter_version"]
            v = client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={"expected_version": v, "entity_type": "PROFILE", "entity_id": user_b, "item_action": "EXCLUDE"}).json()["filter_version"]
            v = client.post(f"/api/admin/discovery/filters/{f_prof['id']}/items", json={"expected_version": v, "entity_type": "PROFILE", "entity_id": priv_profile, "item_action": "PIN", "pin_order": 1}).json()["filter_version"]

            # Preview works while inactive
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{f_prof['id']}/preview", json={}).status_code, 200)

            # Regular user sees empty active list while inactive & 404 on direct content access
            app.dependency_overrides[get_current_user] = lambda: buddy
            self.assertEqual(client.get("/api/discovery/filters").json()["filters"], [])
            r_inact = client.get(f"/api/discovery/filters/{f_prof['id']}/content")
            self.assertEqual(r_inact.status_code, 404)
            self.assertEqual(r_inact.json()["error"]["code"], "DISCOVERY_FILTER_NOT_FOUND")

            # Admin activates filter
            app.dependency_overrides[get_current_user] = lambda: admin
            v = client.patch(f"/api/admin/discovery/filters/{f_prof['id']}/activate", json={"expected_version": v}).json()["version"]

            # Scenario B (MANUAL Story) & Scenario C/G (AUTOMATIC Challenge) filters
            f_man = client.post("/api/admin/discovery/filters", json={"name": "E2E Manual Stories", "content_type": "STORY", "selection_mode": "MANUAL", "rules_json": {}, "display_order": 1}).json()
            self.filters.append(f_man["id"])
            vm = client.post(f"/api/admin/discovery/filters/{f_man['id']}/items", json={"expected_version": 1, "entity_type": "STORY", "entity_id": s_old, "item_action": "INCLUDE"}).json()["filter_version"]
            vm = client.post(f"/api/admin/discovery/filters/{f_man['id']}/items", json={"expected_version": vm, "entity_type": "STORY", "entity_id": s_friends, "item_action": "PIN", "pin_order": 0}).json()["filter_version"]
            vm = client.patch(f"/api/admin/discovery/filters/{f_man['id']}/activate", json={"expected_version": vm}).json()["version"]

            f_ch = client.post("/api/admin/discovery/filters", json={"name": "E2E Challenges", "content_type": "CHALLENGE", "selection_mode": "AUTOMATIC", "rules_json": {"field": "duration_days", "op": "eq", "value": 21}, "display_order": 2}).json()
            self.filters.append(f_ch["id"])
            vc = client.patch(f"/api/admin/discovery/filters/{f_ch['id']}/activate", json={"expected_version": 1}).json()["version"]

            # User sees active tabs ordered dynamically + cache populated + no rules_json leaked
            app.dependency_overrides[get_current_user] = lambda: buddy
            tabs_resp = client.get("/api/discovery/filters").json()["filters"]
            self.assertEqual([t["id"] for t in tabs_resp], [f_prof["id"], f_man["id"], f_ch["id"]])
            for t in tabs_resp:
                self.assertNotIn("rules_json", t)
                self.assertNotIn("sort_config", t)

            # User evaluates HYBRID profile tab -> buddy (PIN) then user_a (AUTO), private/hidden/deactivated/restricted/excluded suppressed
            prof_resp = client.get(f"/api/discovery/filters/{f_prof['id']}/content").json()
            self.assertEqual(prof_resp["content_type"], "PROFILE")
            p_ids = [item["id"] for item in prof_resp["items"]]
            self.assertIn(buddy, p_ids)
            self.assertIn(user_a, p_ids)
            self.assertLess(p_ids.index(buddy), p_ids.index(user_a))
            for blocked_id in (user_b, priv_profile, hidden_profile, deact_profile, restr_author):
                self.assertNotIn(blocked_id, p_ids)
            ua_card = next(i for i in prof_resp["items"] if i["id"] == user_a)
            self.assertEqual(ua_card["avatar_url"], valid_avatar)
            self.assertTrue(ua_card["has_active_story"])
            self.assertEqual(ua_card["latest_story_id"], s_friends)
            self.assertNotIn("fitness_goal", ua_card)

            # User evaluates MANUAL story tab -> buddy sees PIN s_friends then INCLUDE s_old, and authorized story asset loads cleanly
            man_resp = client.get(f"/api/discovery/filters/{f_man['id']}/content").json()
            self.assertEqual([i["id"] for i in man_resp["items"]], [s_friends, s_old])
            st_asset = client.get(f"/api/stories/assets/file/{s_fr_obj}", follow_redirects=False)
            self.assertEqual(st_asset.status_code, 302)
            self.assertEqual(client.get(st_asset.headers["location"]).status_code, 200)

            # Non-buddy user_b sees s_old only, cannot open friends asset
            app.dependency_overrides[get_current_user] = lambda: user_b
            man_stranger = client.get(f"/api/discovery/filters/{f_man['id']}/content").json()
            self.assertEqual([i["id"] for i in man_stranger["items"]], [s_old])
            self.assertIn(client.get(f"/api/stories/assets/file/{s_fr_obj}", follow_redirects=False).status_code, (403, 404))

            # --- Scenario E & F: Click-time story revalidation & privacy/block checks ---
            app.dependency_overrides[get_current_user] = lambda: buddy
            latest1 = client.get(f"/api/discovery/profiles/{user_a_alias}/stories/latest")
            self.assertEqual(latest1.status_code, 200)
            self.assertTrue(latest1.json()["has_story"])
            self.assertEqual(latest1.json()["story"]["id"], s_friends)

            # Latest expires -> falls back to s_old
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("UPDATE public.stories SET expires_at = NOW() - INTERVAL '1 minute' WHERE id = %s::uuid", (s_friends,))
            finally:
                conn.close()
            latest2 = client.get(f"/api/discovery/profiles/{user_a}/stories/latest").json()
            self.assertTrue(latest2["has_story"])
            self.assertEqual(latest2["story"]["id"], s_old)

            # Soft-delete remaining story -> safe no-story response
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("UPDATE public.stories SET deleted_at = NOW() WHERE id = %s::uuid", (s_old,))
            finally:
                conn.close()
            latest3 = client.get(f"/api/discovery/profiles/{user_a}/stories/latest").json()
            self.assertFalse(latest3["has_story"])
            self.assertIsNone(latest3["story"])

            # Private non-follower -> 403; deleted/deactivated -> 404; muted -> 200 has_story=False; blocked -> 403
            self.assertEqual(client.get(f"/api/discovery/profiles/{priv_profile}/stories/latest").status_code, 403)
            self.assertEqual(client.get(f"/api/discovery/profiles/{deact_profile}/stories/latest").status_code, 404)

            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (buddy, user_a))
                    cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (user_b, buddy))
            finally:
                conn.close()
            muted_latest = client.get(f"/api/discovery/profiles/{user_a}/stories/latest")
            self.assertEqual(muted_latest.status_code, 200)
            self.assertFalse(muted_latest.json()["has_story"])
            self.assertEqual(client.get(f"/api/discovery/profiles/{user_b}/stories/latest").status_code, 403)
            # Clean mute & block so Scenario A rename/deactivate steps below continue cleanly
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("DELETE FROM public.user_mutes WHERE muter_user_id = %s::uuid", (buddy,))
                    cur.execute("DELETE FROM public.user_blocks WHERE blocker_user_id = %s::uuid", (user_b,))
            finally:
                conn.close()

            # Scenario C pagination & cache check
            self.assertGreaterEqual(self.cache.invalidate_calls, 1)
            paged_c = client.get(f"/api/discovery/filters/{f_ch['id']}/content?page=1&limit=1").json()
            self.assertEqual(paged_c["page"], 1)
            self.assertEqual(paged_c["limit"], 1)
            self.assertLessEqual(len(paged_c["items"]), 1)

            # Scenario B item removal update reflected live
            app.dependency_overrides[get_current_user] = lambda: admin
            man_items = client.get(f"/api/admin/discovery/filters/{f_man['id']}/items").json()["items"]
            pin_item_id = next(it["id"] for it in man_items if it["entity_id"] == s_friends)
            del_item_res = client.delete(f"/api/admin/discovery/filters/{f_man['id']}/items/{pin_item_id}?expected_version={vm}")
            self.assertEqual(del_item_res.status_code, 200)

            # --- Scenario G: Official Challenge compatibility ---
            ch_resp = client.get(f"/api/discovery/filters/{f_ch['id']}/content").json()
            ch_ids = {i["id"] for i in ch_resp["items"]}
            self.assertIn(c_pub, ch_ids)
            for excl_c in (c_draft, c_withdrawn, c_ended):
                self.assertNotIn(excl_c, ch_ids)
            # Existing official challenge catalog & overview endpoints unaffected and card-compatible
            c_card = next(i for i in ch_resp["items"] if i["id"] == c_pub)
            avail_resp = client.get("/api/challenges-v2/official/available")
            self.assertEqual(avail_resp.status_code, 200)
            catalog_by_id = {item["id"]: item for item in avail_resp.json()}
            self.assertIn(c_pub, catalog_by_id)
            self.assertEqual(catalog_by_id[c_pub]["duration_days"], 21)
            ov_resp = client.get(f"/api/challenges-v2/official/{c_pub}/overview")
            self.assertEqual(ov_resp.status_code, 200)
            self.assertEqual(ov_resp.json()["title"], c_card["title"])
            self.assertEqual(ov_resp.json()["card_image_url"], c_card["card_image_url"])

            # --- Scenario A continued: Rename -> Reorder -> Deactivate -> Soft Delete ---
            app.dependency_overrides[get_current_user] = lambda: admin
            v = client.patch(f"/api/admin/discovery/filters/{f_prof['id']}", json={"expected_version": v, "name": "E2E Renamed"}).json()["version"]
            all_curr = client.get("/api/admin/discovery/filters").json()["filters"]
            # Put f_ch first, f_prof second
            by_id = {x["id"]: x for x in all_curr}
            ordered = [by_id[f_ch["id"]], by_id[f_prof["id"]]] + [x for x in all_curr if x["id"] not in {f_ch["id"], f_prof["id"]}]
            reordered = client.put("/api/admin/discovery/filters/reorder", json={"filters": [{"filter_id": x["id"], "expected_version": x["version"]} for x in ordered]})
            self.assertEqual(reordered.status_code, 200)
            new_v = next(x["version"] for x in reordered.json()["filters"] if x["id"] == f_prof["id"])

            app.dependency_overrides[get_current_user] = lambda: buddy
            tabs_after = client.get("/api/discovery/filters").json()["filters"]
            self.assertEqual(next(t["name"] for t in tabs_after if t["id"] == f_prof["id"]), "E2E Renamed")
            self.assertLess([t["id"] for t in tabs_after].index(f_ch["id"]), [t["id"] for t in tabs_after].index(f_prof["id"]))

            # Deactivate & soft-delete -> vanished & 404
            app.dependency_overrides[get_current_user] = lambda: admin
            v_deact = client.patch(f"/api/admin/discovery/filters/{f_prof['id']}/deactivate", json={"expected_version": new_v}).json()["version"]
            app.dependency_overrides[get_current_user] = lambda: buddy
            self.assertNotIn(f_prof["id"], {t["id"] for t in client.get("/api/discovery/filters").json()["filters"]})
            self.assertEqual(client.get(f"/api/discovery/filters/{f_prof['id']}/content").status_code, 404)

            app.dependency_overrides[get_current_user] = lambda: admin
            client.delete(f"/api/admin/discovery/filters/{f_prof['id']}?expected_version={v_deact}")
            app.dependency_overrides[get_current_user] = lambda: buddy
            self.assertEqual(client.get(f"/api/discovery/filters/{f_prof['id']}/content").status_code, 404)
