"""Phase 1 database foundation & account erasure integration tests for Discovery."""
from __future__ import annotations

import json
import unittest
from unittest.mock import patch
import uuid

import psycopg2
from psycopg2.extras import RealDictCursor

from migrations.runners import apply_discovery_migration
from repositories.profiles import _get_connection
from scripts.seeds import seed_discovery_filters
import services.account_erasure_service as account_erasure_svc


class DiscoveryPhase1DatabaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()
        seed_discovery_filters.seed_discovery_filters()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_filters: list[str] = []
        self.created_challenges: list[str] = []
        self.created_stories: list[str] = []

    def tearDown(self) -> None:
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    if self.created_filters:
                        cur.execute("DELETE FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])", (self.created_filters,))
                        cur.execute("DELETE FROM public.discovery_filter_audit_log WHERE filter_id = ANY(%s::uuid[])", (self.created_filters,))
                        cur.execute("DELETE FROM public.discovery_filters WHERE id = ANY(%s::uuid[])", (self.created_filters,))
                    if self.created_stories:
                        cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (self.created_stories,))
                    if self.created_challenges:
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.created_challenges,))
                    if self.created_users:
                        cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                        cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                        cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                        cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                        cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()

    def _create_user(self, label: str, *, alias_uuid: str | None = None) -> str:
        uid = str(uuid.uuid4())
        email = f"disc-{label}-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)", (uid, email, f"Discovery {label}"))
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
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

    def _create_story(self, owner_id: str) -> str:
        sid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.stories (id, user_id, caption, audience, image_urls) VALUES (%s::uuid, %s::uuid, 'Phase 1', 'discover', '[\"https://example.test/a.jpg\"]'::jsonb)",
                    (sid, owner_id),
                )
        finally:
            conn.close()
        self.created_stories.append(sid)
        return sid

    def _create_challenge(self, creator_id: str) -> str:
        cid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.challenges (id, title, status, created_by, challenge_kind) VALUES (%s::uuid, %s, 'ONGOING', %s::uuid, 'OFFICIAL')",
                    (cid, f"Phase 1 Challenge {cid[:8]}", creator_id),
                )
        finally:
            conn.close()
        self.created_challenges.append(cid)
        return cid

    def _create_filter(self, *, content_type: str, selection_mode: str = "HYBRID", created_by: str | None = None, updated_by: str | None = None) -> str:
        fid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.discovery_filters
                        (id, name, content_type, selection_mode, display_order, is_active, created_by, updated_by)
                    VALUES (%s::uuid, %s, %s, %s, 50, TRUE, %s, %s)
                    """,
                    (fid, f"Test Filter {fid[:8]}", content_type, selection_mode, created_by, updated_by),
                )
        finally:
            conn.close()
        self.created_filters.append(fid)
        return fid

    def _assert_integrity_error(self, sql_stmt: str, params: tuple = ()) -> None:
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                with self.assertRaises(psycopg2.IntegrityError):
                    cur.execute(sql_stmt, params)
                conn.rollback()
        finally:
            conn.close()

    def test_01_02_migration_and_reexecution_safety(self) -> None:
        self.assertEqual(apply_discovery_migration.migrate(), {"ddl_applied": 1, "concurrent_indexes": 7})
        self.assertEqual(apply_discovery_migration.migrate(), {"ddl_applied": 1, "concurrent_indexes": 7})
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_name LIKE 'discovery_%' ORDER BY 1")
                self.assertEqual([r[0] for r in cur.fetchall()], ["discovery_filter_audit_log", "discovery_filter_items", "discovery_filters"])
                cur.execute(
                    """
                    SELECT COUNT(*) FROM pg_indexes WHERE schemaname='public' AND indexname IN (
                        'idx_stories_discovery_active_created', 'idx_stories_user_latest_active',
                        'idx_story_likes_created_story', 'idx_story_fires_created_story',
                        'idx_story_comments_created_story', 'idx_challenges_official_discoverable',
                        'idx_config_versions_challenge_ver_desc'
                    )
                    """
                )
                self.assertEqual(cur.fetchone()[0], 7)
        finally:
            conn.close()

    def test_03_valid_profile_story_and_challenge_mappings(self) -> None:
        admin_id = self._create_user("admin3")
        user_id = self._create_user("user3")
        story_id = self._create_story(user_id)
        challenge_id = self._create_challenge(admin_id)
        f_prof, f_story, f_chal = self._create_filter(content_type="PROFILE"), self._create_filter(content_type="STORY"), self._create_filter(content_type="CHALLENGE")

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action, pin_order, added_by) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'PIN', 0, %s::uuid)", (f_prof, user_id, user_id, admin_id))
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, story_id, item_action, added_by) VALUES (%s::uuid, 'STORY', %s::uuid, %s::uuid, 'INCLUDE', %s::uuid)", (f_story, story_id, story_id, admin_id))
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, challenge_id, item_action, added_by) VALUES (%s::uuid, 'CHALLENGE', %s::uuid, %s::uuid, 'EXCLUDE', %s::uuid)", (f_chal, challenge_id, challenge_id, admin_id))
                cur.execute("SELECT COUNT(*) FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])", ([f_prof, f_story, f_chal],))
                self.assertEqual(cur.fetchone()[0], 3)
        finally:
            conn.close()

    def test_04_05_06_07_08_constraints_fk_mismatch_null_duplicates_and_pins(self) -> None:
        u1 = self._create_user("u_c1")
        u2 = self._create_user("u_c2")
        story_id = self._create_story(u1)
        f_prof = self._create_filter(content_type="PROFILE")
        f_story = self._create_filter(content_type="STORY")
        f_chal = self._create_filter(content_type="CHALLENGE")
        missing = str(uuid.uuid4())

        # #4 Invalid FKs
        for stmt, params in (
            ("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'INCLUDE')", (f_prof, missing, missing)),
            ("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, story_id, item_action) VALUES (%s::uuid, 'STORY', %s::uuid, %s::uuid, 'INCLUDE')", (f_story, missing, missing)),
            ("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, challenge_id, item_action) VALUES (%s::uuid, 'CHALLENGE', %s::uuid, %s::uuid, 'INCLUDE')", (f_chal, missing, missing)),
        ):
            self._assert_integrity_error(stmt, params)

        # #5 Content-type mismatch & changing parent type with items
        self._assert_integrity_error("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, story_id, item_action) VALUES (%s::uuid, 'STORY', %s::uuid, %s::uuid, 'INCLUDE')", (f_prof, story_id, story_id))

        # #6 NULL, extra, or mismatched typed FKs (prevents UNKNOWN CHECK bypass)
        self._assert_integrity_error("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, story_id, challenge_id, item_action) VALUES (%s::uuid, 'PROFILE', %s::uuid, NULL, NULL, NULL, 'INCLUDE')", (f_prof, u1))
        self._assert_integrity_error("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, story_id, item_action) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, %s::uuid, 'INCLUDE')", (f_prof, u1, u1, story_id))
        self._assert_integrity_error("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'INCLUDE')", (f_prof, u1, u2))

        # #7 Duplicate mappings, state checks, and PII rejection
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action, pin_order) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'PIN', 0)", (f_prof, u1, u1))
        finally:
            conn.close()

        self._assert_integrity_error("UPDATE public.discovery_filters SET content_type = 'STORY' WHERE id = %s::uuid", (f_prof,))
        self._assert_integrity_error("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'EXCLUDE')", (f_prof, u1, u1))
        self._assert_integrity_error("UPDATE public.discovery_filters SET deleted_at = NOW(), is_active = TRUE WHERE id = %s::uuid", (f_prof,))
        self._assert_integrity_error("INSERT INTO public.discovery_filters (name, content_type, selection_mode, rules_json) VALUES ('Bad Manual', 'PROFILE', 'MANUAL', '{\"k\":1}'::jsonb)")
        self._assert_integrity_error("INSERT INTO public.discovery_filter_audit_log (filter_id, action, new_values) VALUES (%s::uuid, 'CREATE', '{\"email\":\"x@y.com\"}'::jsonb)", (f_prof,))

        # #8 Invalid pin configurations + duplicate pin_order
        for action, pin_order in (("PIN", None), ("PIN", -1), ("INCLUDE", 1), ("EXCLUDE", 2), ("PIN", 0)):
            self._assert_integrity_error(
                "INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action, pin_order) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, %s, %s)",
                (f_prof, u2, u2, action, pin_order),
            )

    def test_09_hard_deletion_cascades(self) -> None:
        admin_id = self._create_user("admin9")
        user_id = self._create_user("user9")
        story_id = self._create_story(user_id)
        challenge_id = self._create_challenge(admin_id)
        f_story, f_chal = self._create_filter(content_type="STORY"), self._create_filter(content_type="CHALLENGE")

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, story_id, item_action) VALUES (%s::uuid, 'STORY', %s::uuid, %s::uuid, 'INCLUDE')", (f_story, story_id, story_id))
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, challenge_id, item_action) VALUES (%s::uuid, 'CHALLENGE', %s::uuid, %s::uuid, 'INCLUDE')", (f_chal, challenge_id, challenge_id))
                cur.execute("DELETE FROM public.stories WHERE id = %s::uuid", (story_id,))
                cur.execute("DELETE FROM public.challenges WHERE id = %s::uuid", (challenge_id,))
                cur.execute("SELECT COUNT(*) FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])", ([f_story, f_chal],))
                self.assertEqual(cur.fetchone()[0], 0)
        finally:
            conn.close()

    def test_10_12_13_admin_erasure_preserves_history_and_other_admins(self) -> None:
        admin_del = self._create_user("admin_del")
        admin_keep = self._create_user("admin_keep")
        member_id = self._create_user("member_keep")
        f1 = self._create_filter(content_type="PROFILE", created_by=admin_keep, updated_by=admin_del)
        f2 = self._create_filter(content_type="PROFILE", created_by=admin_del, updated_by=admin_keep)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action, added_by) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'INCLUDE', %s::uuid)", (f1, member_id, member_id, admin_del))
                cur.execute(
                    "INSERT INTO public.discovery_filter_audit_log (filter_id, actor_user_id, action, new_values) VALUES (%s::uuid, %s::uuid, 'UPDATE', '{\"name\":\"Kept\"}'::jsonb), (%s::uuid, %s::uuid, 'CREATE', '{\"name\":\"Other\"}'::jsonb)",
                    (f1, admin_del, f2, admin_keep),
                )

            with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
                for domain in ("social_graph", "auth", "shared", "profile"):
                    account_erasure_svc.execute_erasure_domain(admin_del, domain)

            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT COUNT(*) AS cnt FROM public.profiles WHERE id = %s::uuid", (admin_del,))
                self.assertEqual(cur.fetchone()["cnt"], 0)
                cur.execute("SELECT id::text, created_by::text, updated_by::text FROM public.discovery_filters WHERE id = ANY(%s::uuid[])", ([f1, f2],))
                by_id = {r["id"]: r for r in cur.fetchall()}
                self.assertEqual(by_id[f1]["created_by"], admin_keep)
                self.assertIsNone(by_id[f1]["updated_by"])
                self.assertIsNone(by_id[f2]["created_by"])
                self.assertEqual(by_id[f2]["updated_by"], admin_keep)
                cur.execute("SELECT added_by::text FROM public.discovery_filter_items WHERE filter_id = %s::uuid", (f1,))
                self.assertIsNone(cur.fetchone()["added_by"])
                cur.execute("SELECT action, actor_user_id::text, new_values FROM public.discovery_filter_audit_log WHERE filter_id = ANY(%s::uuid[])", ([f1, f2],))
                logs = {r["action"]: r for r in cur.fetchall()}
                self.assertEqual(logs["CREATE"]["actor_user_id"], admin_keep)
                self.assertIsNone(logs["UPDATE"]["actor_user_id"])
                self.assertEqual(logs["UPDATE"]["new_values"], {"name": "Kept"})
        finally:
            conn.close()

    def test_11_12_regular_user_erasure_and_audit_redaction(self) -> None:
        admin_id = self._create_user("admin11")
        alias_uuid = str(uuid.uuid4())
        user_del = self._create_user("user11_del", alias_uuid=alias_uuid)
        user_keep = self._create_user("user11_keep")
        story_del = self._create_story(alias_uuid)
        f_prof, f_story = self._create_filter(content_type="PROFILE", created_by=admin_id), self._create_filter(content_type="STORY", created_by=admin_id)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, profile_id, item_action, pin_order, added_by) VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'PIN', 0, %s::uuid), (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'INCLUDE', NULL, %s::uuid)",
                    (f_prof, user_del, user_del, admin_id, f_prof, user_keep, user_keep, admin_id),
                )
                cur.execute("INSERT INTO public.discovery_filter_items (filter_id, entity_type, entity_id, story_id, item_action, added_by) VALUES (%s::uuid, 'STORY', %s::uuid, %s::uuid, 'INCLUDE', %s::uuid)", (f_story, story_del, story_del, admin_id))
                cur.execute(
                    """
                    INSERT INTO public.discovery_filter_audit_log (filter_id, actor_user_id, action, old_values, new_values) VALUES
                        (%s::uuid, %s::uuid, 'ITEM_ADD', %s::jsonb, %s::jsonb),
                        (%s::uuid, %s::uuid, 'ITEM_ADD', NULL, %s::jsonb),
                        (%s::uuid, %s::uuid, 'ITEM_ADD', NULL, %s::jsonb)
                    """,
                    (
                        f_prof, admin_id, json.dumps({"alias_ref": alias_uuid}), json.dumps({"entity_type": "PROFILE", "entity_id": user_del, "item_action": "PIN"}),
                        f_story, admin_id, json.dumps({"entity_type": "STORY", "entity_id": story_del, "item_action": "INCLUDE"}),
                        f_prof, admin_id, json.dumps({"entity_type": "PROFILE", "entity_id": user_keep, "item_action": "INCLUDE"}),
                    ),
                )

            with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
                for domain in ("stories", "social_graph", "auth", "shared", "profile"):
                    account_erasure_svc.execute_erasure_domain(user_del, domain)

            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT COUNT(*) AS cnt FROM public.discovery_filter_items WHERE profile_id = %s::uuid OR story_id = %s::uuid", (user_del, story_del))
                self.assertEqual(cur.fetchone()["cnt"], 0)
                cur.execute("SELECT COUNT(*) AS cnt FROM public.discovery_filter_items WHERE filter_id = %s::uuid AND profile_id = %s::uuid", (f_prof, user_keep))
                self.assertEqual(cur.fetchone()["cnt"], 1)
                cur.execute("SELECT old_values, new_values FROM public.discovery_filter_audit_log WHERE filter_id = ANY(%s::uuid[])", ([f_prof, f_story],))
                dumped = json.dumps(cur.fetchall())
                for erased in (user_del, alias_uuid, story_del):
                    self.assertNotIn(erased, dumped)
                self.assertIn(user_keep, dumped)
                self.assertIn("[erased]", dumped)
        finally:
            conn.close()

    def test_15_seed_idempotency_after_admin_edits(self) -> None:
        conn = _get_connection()
        try:
            conn.autocommit = False
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT seed_key, is_active, rules_json, sort_config FROM public.discovery_filters WHERE seed_key IN ('for_you', 'trending', 'challenge')")
                initial = {r["seed_key"]: r for r in cur.fetchall()}
                self.assertEqual(set(initial), {"for_you", "trending", "challenge"})
                expected = {item["seed_key"]: item for item in seed_discovery_filters.DEFAULT_FILTERS}
                for seed_key, row in initial.items():
                    self.assertFalse(row["is_active"])
                    self.assertEqual(row["rules_json"], expected[seed_key]["rules_json"])
                    self.assertEqual(row["sort_config"], expected[seed_key]["sort_config"])

                cur.execute("UPDATE public.discovery_filters SET name = 'For You Custom', is_active = TRUE WHERE seed_key = 'for_you'")
                cur.execute("UPDATE public.discovery_filters SET is_active = FALSE WHERE seed_key = 'trending'")
                cur.execute("UPDATE public.discovery_filters SET deleted_at = NOW(), is_active = FALSE WHERE seed_key = 'challenge'")
            self.assertEqual(seed_discovery_filters.seed_discovery_filters(conn=conn), {"inserted": 0, "upgraded": 0, "skipped": 3})
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT seed_key, name, is_active, deleted_at FROM public.discovery_filters WHERE seed_key IN ('for_you', 'trending', 'challenge')")
                rows = {r["seed_key"]: r for r in cur.fetchall()}
                self.assertEqual(rows["for_you"]["name"], "For You Custom")
                self.assertTrue(rows["for_you"]["is_active"])
                self.assertFalse(rows["trending"]["is_active"])
                self.assertFalse(rows["challenge"]["is_active"])
                self.assertIsNotNone(rows["challenge"]["deleted_at"])
                cur.execute("SELECT COUNT(*) AS cnt FROM public.discovery_filters WHERE seed_key IN ('for_you', 'trending', 'challenge')")
                self.assertEqual(cur.fetchone()["cnt"], 3)
            conn.rollback()
        finally:
            conn.close()


if __name__ == "__main__":
    unittest.main()
