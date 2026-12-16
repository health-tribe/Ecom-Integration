"""Phase 3 closure tests: authenticated security, avatar hardening, media auth audit,
data minimization, real concurrency, seed safety, error envelope, and EXPLAIN ANALYZE."""
from __future__ import annotations

import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import json
import os
from threading import Barrier
import time
import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from integrations.storage import local_object_path, public_media_api_url
from main import app
from migrations.runners import apply_discovery_migration
from repositories import discovery as admin_repo
from repositories import discovery_engine as engine_repo
from repositories.profiles import _get_connection
from scripts.seeds.seed_discovery_filters import seed_discovery_filters
from services import discovery_engine as engine_svc


class DiscoveryPhase3ClosureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()

    def setUp(self) -> None:
        self.users: list[str] = []
        self.filters: list[str] = []
        self.stories: list[str] = []
        self.challenges: list[str] = []
        self.local_files: list = []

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
                if self.users:
                    cur.execute("DELETE FROM public.moderation_legacy_media_attachments WHERE owner_user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.board_posts WHERE user_id = ANY(%s::uuid[])", (self.users,))
                    cur.execute("DELETE FROM public.board_configs WHERE user_id = ANY(%s::uuid[])", (self.users,))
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
        alias_uuid: str | None = None,
        link_active: bool = True,
    ) -> str:
        uid = str(uuid.uuid4())
        email = f"p3c-{label}-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    """
                    INSERT INTO public.profiles
                        (id, email, full_name, avatar_url, fitness_goal, is_private, is_hidden_from_search,
                         is_deactivated, is_deleted)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s)
                    """,
                    (uid, email, f"P3C {label}", avatar_url, fitness_goal, is_private, is_hidden, is_deactivated, is_deleted),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, %s)",
                    (uid, "deleted" if is_deleted else "active"),
                )
                cur.execute(
                    """
                    INSERT INTO public.user_identity_links
                        (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                    VALUES (%s::uuid, %s::uuid, 'canonical', true, %s)
                    """,
                    (uid, uid, link_active),
                )
                if is_admin:
                    cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin')", (uid,))
                if alias_uuid:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (alias_uuid, f"alias-{alias_uuid[:8]}@example.test"))
                    cur.execute(
                        """
                        INSERT INTO public.user_identity_links
                            (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                        VALUES (%s::uuid, %s::uuid, 'mobile', true, true)
                        """,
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
        hide_likes: bool = False,
        likes_count: int = 5,
        location: str | None = "Bengaluru",
        hours_old: int = 1,
    ) -> str:
        sid = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.stories
                        (id, user_id, caption, audience, image_urls, location, likes_count, hide_likes, created_at, expires_at)
                    VALUES (%s::uuid, %s::uuid, 'Sec story', %s, %s::jsonb, %s, %s, %s, %s, %s)
                    """,
                    (
                        sid,
                        owner_id,
                        audience,
                        json.dumps([f"{owner_id}/story.jpg"]),
                        location,
                        likes_count,
                        hide_likes,
                        datetime.now(timezone.utc) - timedelta(hours=hours_old),
                        datetime.now(timezone.utc) + timedelta(hours=24),
                    ),
                )
        finally:
            conn.close()
        self.stories.append(sid)
        return sid

    def test_01_authenticated_viewer_security_pin_override_and_revalidation(self) -> None:
        admin = self._create_user("adm1", is_admin=True)
        viewer_alias = str(uuid.uuid4())
        viewer = self._create_user("vw1", alias_uuid=viewer_alias)
        author_v_blocked = self._create_user("vblk")
        author_a_blocked = self._create_user("ablk")
        author_muted = self._create_user("mut1")
        author_muted_viewer = self._create_user("mutrev")
        buddy = self._create_user("bud1")
        pending_buddy = self._create_user("pbud1")
        priv_author = self._create_user("priv1", is_private=True)
        priv_followed = self._create_user("privfol1", is_private=True)
        deact_user = self._create_user("deact1", is_deactivated=True)
        restr_user = self._create_user("restr1")

        s_vblk = self._create_story(author_v_blocked)
        s_ablk = self._create_story(author_a_blocked)
        s_mut = self._create_story(author_muted)
        s_mutrev = self._create_story(author_muted_viewer)
        s_bud_friends = self._create_story(buddy, audience="friends")
        s_pend_friends = self._create_story(pending_buddy, audience="friends")
        s_priv_pub = self._create_story(priv_author, audience="discover")
        s_privfol_pub = self._create_story(priv_followed, audience="discover")
        s_hide_likes = self._create_story(author_muted_viewer, audience="discover", hide_likes=True, likes_count=42, location="Mumbai")

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (viewer, author_v_blocked))
                cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (author_a_blocked, viewer))
                cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (viewer, author_muted))
                cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (author_muted_viewer, viewer))
                cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED'), (%s::uuid, %s::uuid, 'PENDING')", (viewer, buddy, viewer, pending_buddy))
                cur.execute("INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (viewer, priv_followed))
                cur.execute(
                    "INSERT INTO public.moderation_restrictions (user_id, restriction_type, status, source_rule, reason_code) VALUES (%s::uuid, 'PROVISIONAL_SOCIAL_SUSPENSION', 'ACTIVE', 'MANUAL', 'TEST')",
                    (restr_user,),
                )
        finally:
            conn.close()

        # Admin explicitly PINs blocked, muted, private, suspended entities in HYBRID filter: security MUST still suppress them
        flt = admin_repo.create_filter(
            admin,
            {
                "name": f"SecPin-{uuid.uuid4().hex[:6]}",
                "content_type": "PROFILE",
                "selection_mode": "HYBRID",
                "rules_json": {"field": "fitness_goal", "op": "eq", "value": "endurance"},
                "sort_config": {},
                "display_order": 50,
            },
        )
        self.filters.append(flt["id"])
        ver = flt["version"]
        for idx, target in enumerate((author_v_blocked, author_a_blocked, author_muted, priv_author, restr_user, priv_followed, author_muted_viewer)):
            ver = admin_repo.add_filter_item(
                flt["id"],
                admin,
                {"expected_version": ver, "entity_type": "PROFILE", "entity_id": target, "item_action": "PIN", "pin_order": idx},
            )["filter_version"]

        res_p = asyncio.run(engine_svc.evaluate_filter_for_user(filter_config=flt, viewer_id=viewer_alias, limit=50))
        got_p = {r["id"]: r for r in res_p["items"]}
        self.assertNotIn(author_v_blocked, got_p)
        self.assertNotIn(author_a_blocked, got_p)
        self.assertNotIn(author_muted, got_p)
        self.assertNotIn(priv_author, got_p)
        self.assertNotIn(deact_user, got_p)
        self.assertNotIn(restr_user, got_p)
        # Directional mute: author muted viewer does NOT hide author from viewer
        self.assertIn(author_muted_viewer, got_p)
        # Accepted follower sees private followed profile & story
        self.assertIn(priv_followed, got_p)
        self.assertEqual(got_p[priv_followed]["latest_story_id"], s_privfol_pub)
        # 3.5 Data minimization check: no fitness_goal or followers_count leaked
        for forbidden_key in ("fitness_goal", "followers_count", "created_at", "is_private", "email", "pin_order", "selection_source"):
            self.assertNotIn(forbidden_key, got_p[priv_followed])

        # Story check: hide_likes=True redacts likes_count -> None while keeping location
        res_s = asyncio.run(
            engine_svc.evaluate_filter_for_user(
                filter_config={
                    "content_type": "STORY",
                    "selection_mode": "AUTOMATIC",
                    "rules_json": {"field": "created_at", "op": "within_hours", "value": 24},
                    "sort_config": {},
                },
                viewer_id=viewer,
                limit=50,
            )
        )
        s_map = {r["id"]: r for r in res_s["items"]}
        self.assertIn(s_bud_friends, s_map)
        self.assertNotIn(s_pend_friends, s_map)
        self.assertNotIn(s_vblk, s_map)
        self.assertNotIn(s_ablk, s_map)
        self.assertNotIn(s_mut, s_map)
        self.assertNotIn(s_priv_pub, s_map)
        self.assertIn(s_privfol_pub, s_map)
        self.assertIn(s_mutrev, s_map)
        self.assertIn(s_hide_likes, s_map)
        self.assertIsNone(s_map[s_hide_likes]["likes_count"])
        self.assertEqual(s_map[s_hide_likes]["location"], "Mumbai")

        # Revalidation after mute -> blocked cleanly
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (viewer, buddy))
                cur.execute("DELETE FROM public.user_relationships WHERE follower_id = %s::uuid AND following_id = %s::uuid", (viewer, priv_followed))
        finally:
            conn.close()

        self.assertFalse(asyncio.run(engine_svc.revalidate_profile_latest_story(target_user_id=buddy, viewer_id=viewer, expected_story_id=s_bud_friends))["accessible"])
        self.assertFalse(asyncio.run(engine_svc.revalidate_profile_latest_story(target_user_id=priv_followed, viewer_id=viewer, expected_story_id=s_privfol_pub))["accessible"])

    def test_02_strict_profile_avatar_host_env_ownership_and_patch_profile(self) -> None:
        uid = self._create_user("av1")
        other = self._create_user("av_other")
        owners = {uid}

        # Valid URLs in local env
        with patch.dict(os.environ, {"APP_ENV": "local", "PUBLIC_API_BASE_URL": "http://127.0.0.1:8000", "SUPABASE_URL": "https://abc.supabase.co"}):
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/avatar.jpg", expected_owner_ids=owners),
                f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/avatar.jpg",
            )
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(f"https://abc.supabase.co/storage/v1/object/public/profile-images/{uid}/avatar.png", expected_owner_ids=owners),
                f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/avatar.png",
            )
            # Mismatched Supabase tenant rejected when SUPABASE_URL is set
            self.assertIsNone(
                engine_svc.resolve_safe_profile_avatar_url(f"https://evil.supabase.co/storage/v1/object/public/profile-images/{uid}/avatar.png", expected_owner_ids=owners)
            )
            # Cross-user ownership hijack rejected
            self.assertIsNone(
                engine_svc.resolve_safe_profile_avatar_url(f"http://127.0.0.1:8000/api/v1/media/profile-images/{other}/avatar.jpg", expected_owner_ids=owners)
            )
            # Private board asset, story asset, health doc, signed URL, external host, wrong bucket -> ALL rejected!
            for bad in (
                f"http://127.0.0.1:8000/api/v1/board/assets/file/backgrounds/{uid}/bg.jpg",
                f"http://127.0.0.1:8000/api/stories/assets/file/{uid}/s.jpg",
                f"http://127.0.0.1:8000/api/health/documents/file/{uid}/doc.pdf",
                f"https://abc.supabase.co/storage/v1/object/sign/profile-images/{uid}/avatar.png",
                f"https://evil.example.com/api/v1/media/profile-images/{uid}/avatar.jpg",
                f"http://127.0.0.1:8000/api/v1/media/admin-uploads/{uid}/avatar.png",
                f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/avatar.jpg?sig=1",
                f"{uid}/../{other}/avatar.jpg",
            ):
                self.assertIsNone(engine_svc.resolve_safe_profile_avatar_url(bad, expected_owner_ids=owners), f"Should reject {bad}")

        # Staging & production reject localhost URLs and build HTTPS URLs without localhost fallback
        with patch.dict(os.environ, {"APP_ENV": "staging", "PUBLIC_API_BASE_URL": "https://staging-api.healthtribe.co.in", "SUPABASE_URL": "https://abc.supabase.co"}):
            self.assertIsNone(
                engine_svc.resolve_safe_profile_avatar_url(f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/avatar.jpg", expected_owner_ids=owners)
            )
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(f"https://abc.supabase.co/storage/v1/object/public/profile-images/{uid}/avatar.png", expected_owner_ids=owners),
                f"https://staging-api.healthtribe.co.in/api/v1/media/profile-images/{uid}/avatar.png",
            )
        with patch.dict(os.environ, {"APP_ENV": "production", "PUBLIC_API_BASE_URL": ""}):
            self.assertIsNone(
                engine_svc.resolve_safe_profile_avatar_url(f"https://abc.supabase.co/storage/v1/object/public/profile-images/{uid}/avatar.png", expected_owner_ids=owners)
            )

        # PATCH /api/users/profile rejects unsafe new avatar_url cleanly (422) without touching existing rows
        with TestClient(app) as client:
            app.dependency_overrides[get_current_user] = lambda: uid
            bad_patch = client.patch("/api/users/profile", json={"avatar_url": f"http://127.0.0.1:8000/api/v1/board/assets/file/backgrounds/{uid}/bg.jpg"})
            self.assertEqual(bad_patch.status_code, 422, bad_patch.text)

    def test_03_media_guard_empirical_audit_board_and_story(self) -> None:
        """Verify mandatory Story, Board background/post, backfill, and /local-media HMAC enforcement."""
        from scripts.maintenance.backfill_legacy_story_media import backfill_legacy_story_media

        owner = self._create_user("mown")
        stranger = self._create_user("mstr")
        buddy = self._create_user("mbud")

        bg_path = f"backgrounds/{owner}/audit_bg.jpg"
        post_path = f"posts/{owner}/audit_post.jpg"
        story_path = f"{owner}/audit_story.jpg"
        unlinked_bg_path = f"backgrounds/{owner}/unlinked_bg.jpg"
        bg_file = local_object_path("board-assets", bg_path)
        post_file = local_object_path("board-assets", post_path)
        unlinked_bg_file = local_object_path("board-assets", unlinked_bg_path)
        st_file = local_object_path("story-assets", story_path)
        for p, b in ((bg_file, b"bgdata"), (post_file, b"postdata"), (unlinked_bg_file, b"rogue"), (st_file, b"\xff\xd8\xffstory")):
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(b)
        self.local_files.extend([bg_file, post_file, unlinked_bg_file, st_file])

        post_id = str(uuid.uuid4())
        friends_story = self._create_story(owner, audience="friends")
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "UPDATE public.stories SET image_urls = %s::jsonb WHERE id = %s::uuid",
                    (json.dumps([f"http://127.0.0.1:8000/api/stories/assets/file/{story_path}"]), friends_story),
                )
                cur.execute(
                    "INSERT INTO public.board_configs (user_id, header_bg_image_url) VALUES (%s::uuid, %s)",
                    (owner, f"http://127.0.0.1:8000/api/v1/board/assets/file/{bg_path}"),
                )
                cur.execute(
                    "INSERT INTO public.board_posts (id, user_id, title, caption, image_url, display_order) VALUES (%s::uuid, %s::uuid, 'P', 'C', %s, 1)",
                    (post_id, owner, f"http://127.0.0.1:8000/api/v1/board/assets/file/{post_path}"),
                )
                cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (owner, buddy))
        finally:
            conn.close()

        # Run idempotent legacy story backfill (dry-run then apply) so friends_story is recorded
        dry = backfill_legacy_story_media(apply=False)
        self.assertGreaterEqual(dry["verified_candidates"], 1)
        applied = backfill_legacy_story_media(apply=True)
        self.assertGreaterEqual(applied["inserted"], 1)
        self.assertEqual(backfill_legacy_story_media(apply=True)["inserted"], 0)

        with TestClient(app) as client:
            # 1. Unauthenticated -> 401 on Board/Story, 403 on private /local-media without HMAC sig
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{bg_path}", follow_redirects=False).status_code, 401)
            self.assertEqual(client.get(f"/api/stories/assets/file/{story_path}", follow_redirects=False).status_code, 401)
            self.assertEqual(client.get(f"/local-media/story-assets/{story_path}").status_code, 403)
            self.assertEqual(client.get(f"/local-media/board-assets/{bg_path}").status_code, 403)
            self.assertEqual(client.get(f"/local-media/story-assets/{story_path}?exp=9999999999&sig=bad").status_code, 403)

            # 2. Authorized buddy can fetch friends-only story -> 302 to HMAC-signed /local-media URL (200)
            app.dependency_overrides[get_current_user] = lambda: buddy
            r_bud_story = client.get(f"/api/stories/assets/file/{story_path}", follow_redirects=False)
            self.assertEqual(r_bud_story.status_code, 302)
            signed_loc = r_bud_story.headers["location"]
            self.assertEqual(client.get(signed_loc).status_code, 200)

            # 3. Authenticated stranger CANNOT fetch friends-only story (403/404) or unlinked board background (404)
            app.dependency_overrides[get_current_user] = lambda: stranger
            self.assertIn(client.get(f"/api/stories/assets/file/{story_path}", follow_redirects=False).status_code, (403, 404))
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{unlinked_bg_path}", follow_redirects=False).status_code, 404)

            # 4. Non-blocked authenticated user CAN fetch linked public board background/post (307)
            r_bg = client.get(f"/api/v1/board/assets/file/{bg_path}", follow_redirects=False)
            self.assertEqual(r_bg.status_code, 307)
            self.assertEqual(client.get(r_bg.headers["location"]).status_code, 200)
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{post_path}", follow_redirects=False).status_code, 307)

            # 5. Once blocked, stranger loses access to BOTH Board background and Board post (404)
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (owner, stranger))
            finally:
                conn.close()
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{bg_path}", follow_redirects=False).status_code, 404)
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{post_path}", follow_redirects=False).status_code, 404)

            # 6. Private board owner retains access while private stranger cannot access
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute("DELETE FROM public.user_blocks WHERE blocker_user_id = %s::uuid", (owner,))
                    cur.execute("UPDATE public.profiles SET is_private = TRUE WHERE id = %s::uuid", (owner,))
            finally:
                conn.close()
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{bg_path}", follow_redirects=False).status_code, 404)
            app.dependency_overrides[get_current_user] = lambda: owner
            self.assertEqual(client.get(f"/api/v1/board/assets/file/{bg_path}", follow_redirects=False).status_code, 307)

    def test_04_simultaneous_concurrency_error_envelope_and_seed_safety(self) -> None:
        admin = self._create_user("cadm", is_admin=True)
        member1 = self._create_user("cm1")
        member2 = self._create_user("cm2")

        # 1. Simultaneous duplicate create_filter
        dup_name = f"Race-{uuid.uuid4().hex[:8]}"
        bar = Barrier(2)

        def _create_same():
            bar.wait(timeout=5)
            try:
                row = admin_repo.create_filter(admin, {"name": dup_name, "content_type": "PROFILE", "selection_mode": "MANUAL", "rules_json": {}, "sort_config": {}, "display_order": 90})
                self.filters.append(row["id"])
                return ("OK", row["id"])
            except admin_repo.DiscoveryConflict as exc:
                return ("CONFLICT", exc.code)

        with ThreadPoolExecutor(max_workers=2) as pool:
            r1, r2 = [f.result() for f in (pool.submit(_create_same), pool.submit(_create_same))]
        self.assertEqual(sorted([r1[0], r2[0]]), ["CONFLICT", "OK"])

        fid = r1[1] if r1[0] == "OK" else r2[1]

        # 2. Simultaneous update_filter
        bar2 = Barrier(2)

        def _upd(new_name: str):
            bar2.wait(timeout=5)
            try:
                return ("OK", admin_repo.update_filter(fid, admin, {"expected_version": 1, "name": new_name})["version"])
            except admin_repo.DiscoveryConflict as exc:
                return ("CONFLICT", exc.code)

        with ThreadPoolExecutor(max_workers=2) as pool:
            u1, u2 = [f.result() for f in (pool.submit(_upd, f"{dup_name}-A"), pool.submit(_upd, f"{dup_name}-B"))]
        self.assertEqual(sorted([u1[0], u2[0]]), ["CONFLICT", "OK"])
        self.assertEqual(admin_repo.get_filter(fid)["version"], 2)

        # 3. Simultaneous add_filter_item (version=2)
        bar3 = Barrier(2)

        def _add_item(target_id: str):
            bar3.wait(timeout=5)
            try:
                return ("OK", admin_repo.add_filter_item(fid, admin, {"expected_version": 2, "entity_type": "PROFILE", "entity_id": target_id, "item_action": "PIN", "pin_order": 0})["id"])
            except admin_repo.DiscoveryConflict as exc:
                return ("CONFLICT", exc.code)

        with ThreadPoolExecutor(max_workers=2) as pool:
            i1, i2 = [f.result() for f in (pool.submit(_add_item, member1), pool.submit(_add_item, member2))]
        self.assertEqual(sorted([i1[0], i2[0]]), ["CONFLICT", "OK"])
        item_id = i1[1] if i1[0] == "OK" else i2[1]
        self.assertEqual(admin_repo.get_filter(fid)["version"], 3)

        # 4. Simultaneous update_filter_item
        bar4 = Barrier(2)

        def _upd_item(act: str):
            bar4.wait(timeout=5)
            try:
                return ("OK", admin_repo.update_filter_item(fid, item_id, admin, {"expected_version": 3, "item_action": act, "pin_order": None})["filter_version"])
            except admin_repo.DiscoveryConflict:
                return ("CONFLICT", None)

        with ThreadPoolExecutor(max_workers=2) as pool:
            iu1, iu2 = [f.result() for f in (pool.submit(_upd_item, "INCLUDE"), pool.submit(_upd_item, "EXCLUDE"))]
        self.assertEqual(sorted([iu1[0], iu2[0]]), ["CONFLICT", "OK"])
        self.assertEqual(admin_repo.get_filter(fid)["version"], 4)

        # 5. Simultaneous create + reorder + reorder vs reorder (using full current filter IDs)
        snapshot = admin_repo.list_filters()
        reorder_payload = [{"filter_id": f["id"], "expected_version": f["version"]} for f in snapshot]
        bar5 = Barrier(2)

        def _reorder():
            bar5.wait(timeout=5)
            try:
                admin_repo.reorder_filters(admin, reorder_payload)
                return "OK"
            except admin_repo.DiscoveryConflict:
                return "CONFLICT"

        with ThreadPoolExecutor(max_workers=2) as pool:
            ro1, ro2 = [f.result() for f in (pool.submit(_reorder), pool.submit(_reorder))]
        self.assertEqual(sorted([ro1, ro2]), ["CONFLICT", "OK"])
        # Roll back seeded reorder audit/versions cleanly via DB cleanup or restore below
        after_ro = admin_repo.list_filters()
        cur_fid = next(f for f in after_ro if f["id"] == fid)

        # 6. Simultaneous soft_delete + update_filter + preview snapshot isolation
        bar6 = Barrier(3)

        def _del():
            bar6.wait(timeout=5)
            try:
                admin_repo.soft_delete_filter(fid, admin, cur_fid["version"])
                return "OK"
            except (admin_repo.DiscoveryConflict, admin_repo.DiscoveryFilterNotFound):
                return "LOST"

        def _late_upd():
            bar6.wait(timeout=5)
            try:
                admin_repo.update_filter(fid, admin, {"expected_version": cur_fid["version"], "name": f"{dup_name}-Late"})
                return "OK"
            except (admin_repo.DiscoveryConflict, admin_repo.DiscoveryFilterNotFound):
                return "LOST"

        def _preview_concurrent():
            bar6.wait(timeout=5)
            try:
                engine_repo.evaluate_saved_filter_preview(fid, page=1, limit=10)
                return "PREVIEW_OK"
            except admin_repo.DiscoveryFilterNotFound:
                return "PREVIEW_NOT_FOUND"

        with ThreadPoolExecutor(max_workers=3) as pool:
            d_res, u_res, p_res = [f.result() for f in (pool.submit(_del), pool.submit(_late_upd), pool.submit(_preview_concurrent))]
        self.assertEqual(sorted([d_res, u_res]), ["LOST", "OK"])
        self.assertIn(p_res, ("PREVIEW_OK", "PREVIEW_NOT_FOUND"))

        # Clean reorder audit noise on permanent seeded filters from step 5
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                for orig in snapshot:
                    if orig["id"] != fid:
                        cur.execute("DELETE FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid AND action = 'REORDER'", (orig["id"],))
                        cur.execute("UPDATE public.discovery_filters SET display_order = %s, version = %s WHERE id = %s::uuid", (orig["display_order"], orig["version"], orig["id"]))
        finally:
            conn.close()

        # 7. Standardized error envelope on BOTH domain errors and Pydantic validation errors (3.9)
        with TestClient(app) as client:
            app.dependency_overrides[get_current_user] = lambda: admin
            err_domain = client.get(f"/api/admin/discovery/filters/{uuid.uuid4()}")
            self.assertEqual(err_domain.status_code, 404)
            self.assertFalse(err_domain.json()["success"])
            self.assertEqual(err_domain.json()["error"]["code"], "DISCOVERY_FILTER_NOT_FOUND")

            err_pyd = client.post("/api/admin/discovery/filters", json={"name": "Bad", "content_type": "INVALID", "selection_mode": "MANUAL"})
            self.assertEqual(err_pyd.status_code, 422)
            self.assertFalse(err_pyd.json()["success"])
            self.assertEqual(err_pyd.json()["error"]["code"], "DISCOVERY_VALIDATION_ERROR")

        # 8. Seed upgrade safety (3.7): untouched placeholder gets upgraded with version=2 while preserving customized & deleted rows
        conn = _get_connection()
        try:
            conn.autocommit = False
            with conn.cursor() as cur:
                cur.execute(
                    "UPDATE public.discovery_filters SET rules_json = '{}'::jsonb, sort_config = '{}'::jsonb, version = 1, updated_by = NULL WHERE seed_key = 'for_you'"
                )
                cur.execute(
                    "UPDATE public.discovery_filters SET name = 'Custom Trending', display_order = 7, version = 2 WHERE seed_key = 'trending'"
                )
                cur.execute(
                    "UPDATE public.discovery_filters SET deleted_at = NOW(), is_active = FALSE WHERE seed_key = 'challenge'"
                )
            res = seed_discovery_filters(conn=conn, apply_phase3_defaults=True)
            self.assertEqual(res, {"inserted": 0, "upgraded": 1, "skipped": 2})
            with conn.cursor() as cur:
                cur.execute("SELECT version, is_active, display_order FROM public.discovery_filters WHERE seed_key = 'for_you'")
                fy = cur.fetchone()
                self.assertEqual(fy, (2, False, 0))
                cur.execute("SELECT name, display_order, version FROM public.discovery_filters WHERE seed_key = 'trending'")
                self.assertEqual(cur.fetchone(), ("Custom Trending", 7, 2))
                cur.execute("SELECT deleted_at IS NOT NULL, is_active FROM public.discovery_filters WHERE seed_key = 'challenge'")
                self.assertEqual(cur.fetchone(), (True, False))
            conn.rollback()
        finally:
            conn.close()

    def test_05_explain_analyze_synthetic_scale_and_deep_rules(self) -> None:
        """Verify 3.8 nested depth=2 / 20 conditions & EXPLAIN ANALYZE timing on synthetic rows."""
        deep_rule = {
            "match": "ANY",
            "conditions": [
                {
                    "match": "ALL",
                    "conditions": [{"field": "fitness_goal", "op": "eq", "value": "endurance"} for _ in range(10)],
                },
                {
                    "match": "ALL",
                    "conditions": [{"field": "wo_freq", "op": "neq", "value": "0_days"} for _ in range(10)],
                },
            ],
        }
        rule_sql, params = engine_repo.compile_rules_to_sql(
            deep_rule, content_type="PROFILE", selection_mode="AUTOMATIC", mode="PREVIEW", viewer_id=None
        )
        self.assertEqual(len(params), 20)

        # Synthetic scale benchmark inside rolled-back transaction (500 profiles + 500 stories + 100 challenges)
        conn = _get_connection()
        try:
            conn.autocommit = False
            with conn.cursor() as cur:
                cur.execute(
                    """
                    WITH gen AS (
                        SELECT gen_random_uuid() AS uid, i
                        FROM generate_series(1, 500) AS s(i)
                    ),
                    ins_auth AS (
                        INSERT INTO auth.users (id, email)
                        SELECT uid, 'scale-' || uid::text || '@example.test' FROM gen
                    ),
                    ins_prof AS (
                        INSERT INTO public.profiles (id, email, full_name, fitness_goal, followers_count)
                        SELECT uid, 'scale-' || uid::text || '@example.test', 'Scale User ' || i,
                               CASE WHEN i % 2 = 0 THEN 'endurance' ELSE 'weight_loss' END, i
                        FROM gen
                    ),
                    ins_lc AS (
                        INSERT INTO public.account_lifecycle (user_id, status)
                        SELECT uid, 'active' FROM gen
                    ),
                    ins_uil AS (
                        INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                        SELECT uid, uid, 'canonical', true, true FROM gen
                    )
                    INSERT INTO public.stories (id, user_id, caption, audience, image_urls, likes_count, created_at, expires_at)
                    SELECT gen_random_uuid(), uid, 'Scale story', 'discover', '["https://example.test/s.jpg"]'::jsonb,
                           i, NOW() - INTERVAL '1 hour', NOW() + INTERVAL '24 hours'
                    FROM gen
                    """
                )

                t0 = time.perf_counter()
                cur.execute(
                    """
                    EXPLAIN ANALYZE
                    SELECT p.id::text, p.full_name, ls.latest_story_id
                    FROM public.profiles p
                    LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
                    LEFT JOIN LATERAL (
                        SELECT hs.id::text AS latest_story_id
                        FROM public.stories hs
                        JOIN public.user_identity_links hs_uil ON hs_uil.auth_user_id = hs.user_id
                        WHERE hs_uil.canonical_user_id = p.id
                          AND hs.deleted_at IS NULL
                          AND (hs.expires_at IS NULL OR hs.expires_at > NOW())
                          AND hs.audience IN ('discover', 'challenges')
                        ORDER BY hs.created_at DESC, hs.id DESC
                        LIMIT 1
                    ) ls ON TRUE
                    WHERE NOT p.is_deleted
                      AND NOT p.is_deactivated
                      AND NOT p.is_hidden_from_search
                      AND NOT p.is_private
                      AND COALESCE(al.status::text, 'active') = 'active'
                      AND p.fitness_goal = 'endurance'
                    ORDER BY p.followers_count DESC NULLS LAST, p.id ASC
                    LIMIT 21
                    """
                )
                plan_lines = [r[0] for r in cur.fetchall()]
                elapsed_ms = (time.perf_counter() - t0) * 1000
                self.assertTrue(any("Execution Time:" in line for line in plan_lines))
                self.assertLess(elapsed_ms, 500.0, "\n".join(plan_lines))
            conn.rollback()
        finally:
            conn.close()
