"""Phase 3 Dynamic Discovery Filtering Engine PostgreSQL integration tests."""
from __future__ import annotations

import ast
import asyncio
from datetime import datetime, timedelta, timezone
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import AsyncMock, patch
import uuid

from fastapi.testclient import TestClient

from auth_deps import get_current_user
from healthtribe_cache.core import CacheKeys, CacheSettings
from main import app
from migrations.runners import apply_discovery_migration
from repositories import discovery as admin_repo
from repositories import discovery_engine as engine_repo
from repositories.profiles import _get_connection
from schemas.discovery import DISCOVERY_RUNTIME_READY, REGISTRY
from scripts.seeds.seed_discovery_filters import seed_discovery_filters
from services import discovery_engine as engine_svc


class _FakeCache:
    def __init__(self) -> None:
        self.settings = CacheSettings(namespace="ht", environment="dev", enabled=True)
        self.client = object()
        self.keys = CacheKeys(self.settings)
        self.invalidate = AsyncMock()


class DiscoveryPhase3EngineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()

    def setUp(self) -> None:
        self.users: list[str] = []
        self.filters: list[str] = []
        self.stories: list[str] = []
        self.challenges: list[str] = []
        self.templates: list[str] = []
        self.fake_cache = _FakeCache()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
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
                if self.templates:
                    cur.execute("DELETE FROM public.challenge_templates WHERE id = ANY(%s::uuid[])", (self.templates,))
                if self.users:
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

    def _uid(self, prefix: str) -> str:
        return f"p3-{prefix}-{str(uuid.uuid4())[:8]}"

    def _create_user(
        self,
        label: str,
        *,
        full_name: str | None = None,
        avatar_url: str | None = None,
        fitness_goal: str | None = None,
        food_pref: str | None = None,
        wo_pref: list[str] | None = None,
        wo_freq: str | None = None,
        join_goals: list[str] | None = None,
        hlth_issues: list[str] | None = None,
        is_private: bool = False,
        is_hidden: bool = False,
        is_deactivated: bool = False,
        is_deleted: bool = False,
        lifecycle_status: str = "active",
        followers_count: int = 0,
        is_admin: bool = False,
        alias_uuid: str | None = None,
        link_active: bool = True,
        create_onboarding: bool = True,
    ) -> str:
        uid = str(uuid.uuid4())
        tag = self._uid(label)
        email = f"{tag}@example.test"
        fname = f"P3 {label}" if full_name is None else full_name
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
                    (uid, email, fname, avatar_url, fitness_goal, is_private, is_hidden, is_deactivated, is_deleted, followers_count),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, %s)",
                    (uid, "deleted" if is_deleted else lifecycle_status),
                )
                cur.execute(
                    """
                    INSERT INTO public.user_identity_links
                        (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                    VALUES (%s::uuid, %s::uuid, 'canonical', true, %s)
                    """,
                    (uid, uid, link_active),
                )
                if create_onboarding:
                    cur.execute(
                        """
                        INSERT INTO public.user_onboarding
                            (user_id, food_pref, wo_pref, wo_freq, join_goals, hlth_issues)
                        VALUES (%s::uuid, %s, %s::text[], %s, %s::text[], %s::text[])
                        """,
                        (uid, food_pref, wo_pref or [], wo_freq, join_goals or [], hlth_issues or []),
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
        caption: str = "Discovery Story",
        likes_count: int = 0,
        fire_count: int = 0,
        comments_count: int = 0,
        hours_old: int = 1,
        expired: bool = False,
        deleted: bool = False,
        image_urls: list[str] | None = None,
    ) -> str:
        sid = str(uuid.uuid4())
        created_at = datetime.now(timezone.utc) - timedelta(hours=hours_old)
        expires_at = datetime.now(timezone.utc) + timedelta(hours=-1 if expired else 24)
        urls = image_urls if image_urls is not None else [f"private-assets/story-assets/{owner_id}/pic.jpg"]
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.stories
                        (id, user_id, caption, audience, image_urls, likes_count, fire_count,
                         comments_count, created_at, expires_at, deleted_at)
                    VALUES (%s::uuid, %s::uuid, %s, %s, %s::jsonb, %s, %s, %s, %s, %s, CASE WHEN %s THEN NOW() ELSE NULL END)
                    """,
                    (sid, owner_id, caption, audience, __import__("json").dumps(urls), likes_count, fire_count, comments_count, created_at, expires_at, deleted),
                )
        finally:
            conn.close()
        self.stories.append(sid)
        return sid

    def _create_challenge(
        self,
        creator_id: str,
        *,
        title: str | None = None,
        kind: str = "OFFICIAL",
        status: str = "ONGOING",
        published: bool = True,
        config_status: str = "PUBLISHED",
        duration_days: int = 14,
        completion_mode: str = "STREAK",
        intensity: str | None = "MEDIUM",
        source_types: tuple[str, ...] = ("WORKOUT_SESSION",),
        is_reward_enabled: bool = False,
        joined_count: int | None = None,
        withdrawn: bool = False,
        ended: bool = False,
        card_image_key: str | None = "admin-uploads/challenges/card.png",
    ) -> str:
        cid = str(uuid.uuid4())
        tid = None
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if intensity is not None:
                    tid = str(uuid.uuid4())
                    cur.execute(
                        "INSERT INTO public.challenge_templates (id, title, intensity) VALUES (%s::uuid, %s, %s)",
                        (tid, f"Tpl {cid[:6]}", intensity),
                    )
                    self.templates.append(tid)
                cur.execute(
                    """
                    INSERT INTO public.challenges
                        (id, template_id, title, description, card_image_key, status, created_by,
                         challenge_kind, published_at, withdrawn_at, end_at, is_reward_enabled)
                    VALUES (%s::uuid, %s::uuid, %s, 'Discoverable challenge', %s, %s, %s::uuid,
                            %s, CASE WHEN %s THEN NOW() ELSE NULL END,
                            CASE WHEN %s THEN NOW() ELSE NULL END,
                            CASE WHEN %s THEN NOW() - INTERVAL '1 hour' ELSE NOW() + INTERVAL '14 days' END,
                            %s)
                    """,
                    (cid, tid, title or f"P3 Challenge {cid[:6]}", card_image_key, status, creator_id, kind, published, withdrawn, ended, is_reward_enabled),
                )
                cv_id = str(uuid.uuid4())
                cur.execute(
                    """
                    INSERT INTO public.challenge_config_versions
                        (id, challenge_id, version_number, status, duration_days, completion_mode, rules, created_by, published_at)
                    VALUES (%s::uuid, %s::uuid, 1, %s, %s, %s, '{"schema_version":1}'::jsonb, %s::uuid,
                            CASE WHEN %s = 'PUBLISHED' THEN NOW() ELSE NULL END)
                    """,
                    (cv_id, cid, config_status, duration_days, completion_mode, creator_id, config_status),
                )
                for idx, st in enumerate(source_types):
                    cur.execute(
                        """
                        INSERT INTO public.challenge_activities
                            (config_version_id, challenge_id, activity_code, activity_name, source_type, is_active, sort_order)
                        VALUES (%s::uuid, %s::uuid, %s, %s, %s, TRUE, %s)
                        """,
                        (cv_id, cid, f"act_{idx}", f"Activity {st}", st, idx),
                    )
                if joined_count is not None:
                    cur.execute(
                        "INSERT INTO public.challenge_counter (challenge_id, current_joined_count) VALUES (%s::uuid, %s)",
                        (cid, joined_count),
                    )
        finally:
            conn.close()
        self.challenges.append(cid)
        return cid

    def _create_filter(self, admin_id: str, **overrides) -> dict:
        payload = {
            "name": f"P3-{uuid.uuid4().hex[:8]}",
            "description": "Phase 3 test filter",
            "content_type": "PROFILE",
            "selection_mode": "AUTOMATIC",
            "rules_json": {"field": "fitness_goal", "op": "eq", "value": "weight_loss"},
            "sort_config": {},
            "display_order": 50,
            **overrides,
        }
        row = admin_repo.create_filter(admin_id, payload)
        self.filters.append(row["id"])
        return row

    def _add_item(self, flt_id: str, admin_id: str, expected_version: int, etype: str, eid: str, action: str, pin_order: int | None = None) -> int:
        res = admin_repo.add_filter_item(
            flt_id,
            admin_id,
            {"expected_version": expected_version, "entity_type": etype, "entity_id": eid, "item_action": action, "pin_order": pin_order},
        )
        return res["filter_version"]

    # --- Tests ---

    def test_01_manual_automatic_hybrid_precedence_and_dedup(self) -> None:
        admin = self._create_user("admin1", is_admin=True)
        p_pin = self._create_user("pin", fitness_goal="muscle_gain", followers_count=5)
        p_inc = self._create_user("inc", fitness_goal="muscle_gain", followers_count=50)
        p_auto_and_inc = self._create_user("both", fitness_goal="weight_loss", followers_count=100)
        p_auto = self._create_user("auto", fitness_goal="weight_loss", followers_count=30)
        p_excl = self._create_user("excl", fitness_goal="weight_loss", followers_count=999)
        p_priv = self._create_user("priv", fitness_goal="weight_loss", is_private=True, followers_count=999)

        # MANUAL filter
        f_man = self._create_filter(admin, content_type="PROFILE", selection_mode="MANUAL", rules_json={})
        ver = self._add_item(f_man["id"], admin, f_man["version"], "PROFILE", p_inc, "INCLUDE")
        ver = self._add_item(f_man["id"], admin, ver, "PROFILE", p_pin, "PIN", pin_order=0)
        ver = self._add_item(f_man["id"], admin, ver, "PROFILE", p_excl, "EXCLUDE")
        man_res = engine_repo.evaluate_filter_content(
            content_type="PROFILE", selection_mode="MANUAL", rules_json={}, sort_config={}, filter_id=f_man["id"], mode="PREVIEW", limit=50
        )
        self.assertEqual([r["id"] for r in man_res["items"]], [p_pin, p_inc])

        # HYBRID filter: PIN > INCLUDE & AUTOMATIC, EXCLUDE removes match, p_auto_and_inc deduplicated, private blocked
        f_hyb = self._create_filter(
            admin,
            content_type="PROFILE",
            selection_mode="HYBRID",
            rules_json={"field": "fitness_goal", "op": "eq", "value": "weight_loss"},
            sort_config={"field": "followers_count", "direction": "DESC"},
        )
        ver = self._add_item(f_hyb["id"], admin, f_hyb["version"], "PROFILE", p_pin, "PIN", pin_order=0)
        ver = self._add_item(f_hyb["id"], admin, ver, "PROFILE", p_inc, "INCLUDE")
        ver = self._add_item(f_hyb["id"], admin, ver, "PROFILE", p_auto_and_inc, "INCLUDE")
        ver = self._add_item(f_hyb["id"], admin, ver, "PROFILE", p_excl, "EXCLUDE")
        hyb_res = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="HYBRID",
            rules_json=f_hyb["rules_json"],
            sort_config=f_hyb["sort_config"],
            filter_id=f_hyb["id"],
            mode="PREVIEW",
            limit=50,
        )
        ids = [r["id"] for r in hyb_res["items"]]
        self.assertNotIn(p_excl, ids)
        self.assertNotIn(p_priv, ids)
        self.assertEqual(len(ids), len(set(ids)))  # no duplicates
        self.assertEqual(ids[0], p_pin)
        # Included & auto items sorted by followers_count DESC: p_auto_and_inc (100) -> p_inc (50) -> p_auto (30)
        subset = [i for i in ids if i in {p_auto_and_inc, p_inc, p_auto}]
        self.assertEqual(subset, [p_auto_and_inc, p_inc, p_auto])

        # Empty rules_json on AUTOMATIC returns 0 rows
        empty_auto = engine_repo.evaluate_filter_content(
            content_type="PROFILE", selection_mode="AUTOMATIC", rules_json={}, sort_config={}, mode="PREVIEW"
        )
        self.assertEqual(empty_auto["items"], [])

    def test_02_story_eight_checks_alias_privacy_and_profile_has_active_story(self) -> None:
        admin = self._create_user("admin2", is_admin=True)
        viewer = self._create_user("viewer2")
        buddy = self._create_user("buddy2", fitness_goal="improve_nutrition")
        blocked_user = self._create_user("blk2", fitness_goal="improve_nutrition")
        muted_user = self._create_user("mut2", fitness_goal="improve_nutrition")
        priv_owner = self._create_user("priv2", fitness_goal="improve_nutrition", is_private=True)
        susp_owner = self._create_user("susp2", fitness_goal="improve_nutrition")
        alias_id = str(uuid.uuid4())
        alias_owner = self._create_user("alias_owner", full_name="  ", alias_uuid=alias_id, fitness_goal="improve_nutrition")

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (viewer, buddy))
                cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (blocked_user, viewer))
                cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (viewer, muted_user))
                cur.execute(
                    "INSERT INTO public.moderation_restrictions (user_id, restriction_type, status, source_rule, reason_code) VALUES (%s::uuid, 'SOCIAL_DISABLED', 'ACTIVE', 'MANUAL', 'TEST')",
                    (susp_owner,),
                )
        finally:
            conn.close()

        s_friends = self._create_story(buddy, audience="friends", caption="Buddy Friends Story")
        s_alias_pub = self._create_story(alias_id, audience="discover", caption="Alias Discover Story")
        s_priv_pub = self._create_story(priv_owner, audience="discover", caption="Private Owner Discover Story")
        s_expired = self._create_story(buddy, audience="discover", expired=True)
        s_deleted = self._create_story(buddy, audience="discover", deleted=True)
        s_blocked = self._create_story(blocked_user, audience="discover")
        s_muted = self._create_story(muted_user, audience="discover")
        s_susp = self._create_story(susp_owner, audience="discover")
        s_soft_hidden = self._create_story(alias_id, audience="discover")

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.moderation_content_state (target_type, target_id, owner_user_id, state, reason_code) VALUES ('STORY', %s::uuid, %s::uuid, 'SOFT_HIDDEN', 'TEST_MOD')",
                    (s_soft_hidden, alias_owner),
                )
        finally:
            conn.close()

        # PREVIEW mode: only public discover/challenges non-private non-moderated stories (s_alias_pub)
        prev = asyncio.run(
            engine_svc.preview_draft_filter(
                {
                    "content_type": "STORY",
                    "selection_mode": "AUTOMATIC",
                    "rules_json": {"field": "audience", "op": "in", "value": ["discover", "challenges", "discover"]},
                    "sort_config": {},
                    "page": 1,
                    "limit": 50,
                }
            )
        )
        prev_ids = {r["id"] for r in prev["items"]}
        self.assertIn(s_alias_pub, prev_ids)
        for forbidden in (s_friends, s_priv_pub, s_expired, s_deleted, s_soft_hidden):
            self.assertNotIn(forbidden, prev_ids)
        alias_card = next(r for r in prev["items"] if r["id"] == s_alias_pub)
        self.assertEqual(alias_card["author_id"], alias_owner)
        self.assertEqual(alias_card["author_name"], "Tribe Member")  # blank full_name falls back without email
        self.assertNotIn("email", alias_card)

        # USER mode (buddy viewer): sees s_friends + s_alias_pub, NOT blocked/muted/private/suspended/moderated/expired/deleted
        usr = asyncio.run(
            engine_svc.evaluate_filter_for_user(
                filter_config={
                    "content_type": "STORY",
                    "selection_mode": "AUTOMATIC",
                    "rules_json": {"field": "created_at", "op": "within_hours", "value": 48},
                    "sort_config": {},
                },
                viewer_id=viewer,
                limit=50,
            )
        )
        usr_ids = {r["id"] for r in usr["items"]}
        self.assertIn(s_friends, usr_ids)
        self.assertIn(s_alias_pub, usr_ids)
        for forbidden in (s_priv_pub, s_expired, s_deleted, s_blocked, s_muted, s_susp, s_soft_hidden):
            self.assertNotIn(forbidden, usr_ids)

        # PROFILE has_active_story parity: buddy has s_friends (true for viewer, false in preview!)
        p_res_user = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="AUTOMATIC",
            rules_json={
                "match": "ALL",
                "conditions": [
                    {"field": "fitness_goal", "op": "eq", "value": "improve_nutrition"},
                    {"field": "has_active_story", "op": "eq", "value": True},
                ],
            },
            sort_config={},
            mode="USER",
            viewer_id=viewer,
            limit=50,
        )
        p_ids_user = {r["id"] for r in p_res_user["items"]}
        self.assertIn(buddy, p_ids_user)
        self.assertIn(alias_owner, p_ids_user)
        self.assertNotIn(blocked_user, p_ids_user)
        self.assertNotIn(muted_user, p_ids_user)
        self.assertNotIn(susp_owner, p_ids_user)
        self.assertNotIn(priv_owner, p_ids_user)

    def test_03_challenges_v2_visibility_and_rules_including_nulls_and_arrays(self) -> None:
        admin = self._create_user("admin3", is_admin=True)
        c_good = self._create_challenge(
            admin, duration_days=21, completion_mode="TOTAL_DAYS", intensity="HIGH",
            source_types=("WORKOUT_SESSION", "STEP_COUNT"), is_reward_enabled=True, joined_count=42,
        )
        c_null_int = self._create_challenge(
            admin, duration_days=14, completion_mode="STREAK", intensity=None,
            source_types=("MANUAL",), is_reward_enabled=False, joined_count=None,
        )
        c_social = self._create_challenge(admin, kind="SOCIAL", published=False, config_status="DRAFT")
        c_withdrawn = self._create_challenge(admin, withdrawn=True)
        c_ended = self._create_challenge(admin, ended=True)
        c_draft_cfg = self._create_challenge(admin, config_status="DRAFT")

        # Attempt MANUAL PIN on withdrawn challenge -> excluded at evaluation time if later withdrawn
        flt = self._create_filter(admin, content_type="CHALLENGE", selection_mode="AUTOMATIC", rules_json={"field": "duration_days", "op": "gte", "value": 1})
        res = asyncio.run(
            engine_svc.preview_saved_filter(flt["id"], limit=50)
        )
        ids = {r["id"] for r in res["items"]}
        self.assertIn(c_good, ids)
        self.assertIn(c_null_int, ids)
        for ineligible in (c_social, c_withdrawn, c_ended, c_draft_cfg):
            self.assertNotIn(ineligible, ids)

        good_card = next(r for r in res["items"] if r["id"] == c_good)
        self.assertIn("/api/v1/media/admin-uploads/", good_card["card_image_url"])
        self.assertEqual(good_card["card_image_url"], good_card["image_url"])
        self.assertFalse(good_card["is_svg"])

        # PIN on a challenge that is later withdrawn is suppressed by eligibility precedence
        c_pin_then_withdraw = self._create_challenge(admin, duration_days=30, completion_mode="STREAK")
        f_ch_man = self._create_filter(admin, content_type="CHALLENGE", selection_mode="MANUAL", rules_json={})
        self._add_item(f_ch_man["id"], admin, f_ch_man["version"], "CHALLENGE", c_pin_then_withdraw, "PIN", pin_order=0)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.challenges SET withdrawn_at = NOW() WHERE id = %s::uuid", (c_pin_then_withdraw,))
        finally:
            conn.close()
        ch_man_res = asyncio.run(engine_svc.preview_saved_filter(f_ch_man["id"], limit=50))
        self.assertNotIn(c_pin_then_withdraw, {r["id"] for r in ch_man_res["items"]})

        # Negation NULL semantics: template_intensity neq 'HIGH' includes NULL intensity challenge c_null_int!
        neq_res = engine_repo.evaluate_filter_content(
            content_type="CHALLENGE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "template_intensity", "op": "neq", "value": "HIGH"},
            sort_config={"field": "joined_count", "direction": "DESC"},
            mode="PREVIEW",
            limit=50,
        )
        neq_ids = {r["id"] for r in neq_res["items"]}
        self.assertIn(c_null_int, neq_ids)
        self.assertNotIn(c_good, neq_ids)

        # activity_source_type contains_all requires both WORKOUT_SESSION & STEP_COUNT
        all_act = engine_repo.evaluate_filter_content(
            content_type="CHALLENGE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "activity_source_type", "op": "contains_all", "value": ["WORKOUT_SESSION", "STEP_COUNT"]},
            sort_config={},
            mode="PREVIEW",
            limit=50,
        )
        all_ids = {r["id"] for r in all_act["items"]}
        self.assertIn(c_good, all_ids)
        self.assertNotIn(c_null_int, all_ids)

    def test_04_trending_windowing_interest_overlap_and_empty_viewer_fallback(self) -> None:
        viewer = self._create_user(
            "viewer4",
            fitness_goal="weight_loss",
            food_pref="vegetarian",
            wo_pref=["strength_training"],
            join_goals=["motivation"],
            hlth_issues=["diabetes"],
        )
        high_match = self._create_user(
            "high4", fitness_goal="weight_loss", food_pref="vegetarian", wo_pref=["strength_training"], join_goals=["motivation"], followers_count=1
        )
        low_match = self._create_user(
            "low4", fitness_goal="weight_loss", food_pref="meat_poultry", wo_pref=["yoga"], followers_count=500
        )
        health_only = self._create_user(
            "hlth4", fitness_goal="muscle_gain", food_pref="meat_poultry", wo_pref=["running"], hlth_issues=["diabetes"], followers_count=999
        )
        empty_viewer = self._create_user("empty_v4", create_onboarding=False)

        ov = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "viewer_interest_overlap", "op": "eq", "value": True},
            sort_config={"field": "interest_match", "direction": "DESC"},
            mode="USER",
            viewer_id=viewer,
            limit=50,
        )
        ov_ids = [r["id"] for r in ov["items"]]
        self.assertIn(high_match, ov_ids)
        self.assertIn(low_match, ov_ids)
        self.assertNotIn(health_only, ov_ids)  # hlth_issues NEVER matched!
        self.assertLess(ov_ids.index(high_match), ov_ids.index(low_match))

        # Empty-onboarding viewer gets graceful non-empty fallback
        fb = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "viewer_interest_overlap", "op": "eq", "value": True},
            sort_config={"field": "interest_match", "direction": "DESC"},
            mode="USER",
            viewer_id=empty_viewer,
            limit=20,
        )
        self.assertGreater(len(fb["items"]), 0)

        # Trending engagement windowing: recent 2h likes beat stale 72h likes
        s_stale = self._create_story(high_match, likes_count=99, hours_old=10)
        s_fresh = self._create_story(low_match, likes_count=2, hours_old=10)
        u_reactor = [self._create_user(f"rx{i}") for i in range(4)]
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                for uid in u_reactor:
                    cur.execute("INSERT INTO public.story_likes (story_id, user_id, created_at) VALUES (%s::uuid, %s::uuid, NOW() - INTERVAL '72 hours')", (s_stale, uid))
                for uid in u_reactor[:2]:
                    cur.execute("INSERT INTO public.story_fires (story_id, user_id, created_at) VALUES (%s::uuid, %s::uuid, NOW() - INTERVAL '2 hours')", (s_fresh, uid))
        finally:
            conn.close()

        tr = engine_repo.evaluate_filter_content(
            content_type="STORY",
            selection_mode="AUTOMATIC",
            rules_json={"field": "created_at", "op": "within_hours", "value": 48},
            sort_config={"field": "trending_engagement", "direction": "DESC", "window_hours": 24},
            mode="PREVIEW",
            limit=50,
        )
        tr_ids = [r["id"] for r in tr["items"]]
        self.assertIn(s_fresh, tr_ids)
        self.assertIn(s_stale, tr_ids)
        self.assertLess(tr_ids.index(s_fresh), tr_ids.index(s_stale))

    def test_05_registry_parity_pagination_canonical_strict_and_injection_safety(self) -> None:
        # Execute a representative query for every registered field across PROFILE, STORY, CHALLENGE
        sample_rules = {
            "PROFILE": [
                {"field": "has_active_story", "op": "eq", "value": False},
                {"field": "viewer_interest_overlap", "op": "eq", "value": True},
                {"field": "fitness_goal", "op": "in", "value": ["weight_loss", "muscle_gain"]},
                {"field": "food_pref", "op": "not_in", "value": ["vegan"]},
                {"field": "wo_pref", "op": "contains_any", "value": ["strength_training"]},
                {"field": "wo_freq", "op": "neq", "value": "5_plus_days"},
                {"field": "join_goals", "op": "not_contains_any", "value": ["community"]},
            ],
            "STORY": [
                {"field": "audience", "op": "eq", "value": "discover"},
                {"field": "created_at", "op": "within_hours", "value": 24},
                {"field": "likes_count", "op": "gte", "value": 0},
                {"field": "fire_count", "op": "between", "value": [0, 1000]},
                {"field": "comments_count", "op": "lt", "value": 999},
            ],
            "CHALLENGE": [
                {"field": "duration_days", "op": "between", "value": [1, 365]},
                {"field": "completion_mode", "op": "eq", "value": "STREAK"},
                {"field": "activity_source_type", "op": "not_contains_any", "value": ["EXTERNAL"]},
                {"field": "template_intensity", "op": "in", "value": ["LOW", "MEDIUM"]},
                {"field": "is_reward_enabled", "op": "eq", "value": False},
                {"field": "joined_count", "op": "lte", "value": 100000},
            ],
        }
        for ctype, rules in sample_rules.items():
            self.assertEqual(set(r["field"] for r in rules), set(REGISTRY["fields_by_content_type"][ctype]))
            for rule in rules:
                res = engine_repo.evaluate_filter_content(
                    content_type=ctype, selection_mode="AUTOMATIC", rules_json=rule, sort_config={}, mode="PREVIEW", limit=5
                )
                self.assertIn("items", res)

        # Pagination: deterministic non-overlapping page 1 and page 2
        self._create_user("admin5", is_admin=True)
        for i in range(3):
            self._create_user(f"pg{i}", fitness_goal="endurance", followers_count=10)
        p1 = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "fitness_goal", "op": "eq", "value": "endurance"},
            sort_config={"field": "followers_count", "direction": "DESC"},
            mode="PREVIEW",
            page=1,
            limit=2,
        )
        p2 = engine_repo.evaluate_filter_content(
            content_type="PROFILE",
            selection_mode="AUTOMATIC",
            rules_json={"field": "fitness_goal", "op": "eq", "value": "endurance"},
            sort_config={"field": "followers_count", "direction": "DESC"},
            mode="PREVIEW",
            page=2,
            limit=2,
        )
        self.assertTrue(p1["has_more"])
        self.assertEqual(len(p1["items"]), 2)
        self.assertTrue(set(i["id"] for i in p1["items"]).isdisjoint(i["id"] for i in p2["items"]))

        # Unmapped viewer strict failure (503, no fallback)
        with self.assertRaises(admin_repo.DiscoveryValidationError) as ctx:
            asyncio.run(
                engine_svc.evaluate_filter_for_user(
                    filter_config={"content_type": "PROFILE", "selection_mode": "AUTOMATIC", "rules_json": {}},
                    viewer_id=str(uuid.uuid4()),
                )
            )
        self.assertEqual(ctx.exception.status_code, 503)

        # Invalid rule depth / SQL injection attempt blocked at compilation
        with self.assertRaises(admin_repo.DiscoveryValidationError):
            engine_repo.compile_rules_to_sql(
                {"field": "fitness_goal; DROP TABLE profiles; --", "op": "eq", "value": "x"},
                content_type="PROFILE",
                selection_mode="AUTOMATIC",
                mode="PREVIEW",
                viewer_id=None,
            )

    def test_06_admin_preview_endpoints_readonly_bounded_queries_isolation_and_seed(self) -> None:
        # Module isolation check (no FastAPI or router imports in repositories/services)
        for rel_path in ("repositories/discovery_engine.py", "services/discovery_engine.py"):
            tree = ast.parse(Path(rel_path).read_text(encoding="utf-8"))
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    for alias in node.names:
                        self.assertFalse(alias.name.startswith(("fastapi", "routers")))
                elif isinstance(node, ast.ImportFrom) and node.module:
                    self.assertFalse(node.module.startswith(("fastapi", "routers")))
        self.assertTrue(DISCOVERY_RUNTIME_READY)

        member = self._create_user("mem6", is_admin=False)
        admin = self._create_user("adm6", is_admin=True)
        flt = self._create_filter(
            admin,
            content_type="STORY",
            selection_mode="AUTOMATIC",
            rules_json={"field": "audience", "op": "eq", "value": "discover"},
        )
        sid = self._create_story(admin, caption="Preview Story")

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid", (flt["id"],))
                audit_before = cur.fetchone()[0]
        finally:
            conn.close()

        # Verify bounded query count via _get_connection call spy (saved preview <= 2 queries, draft == 1 query)
        call_count = 0
        orig_get_conn = engine_repo._get_connection

        def _counting_conn():
            nonlocal call_count
            call_count += 1
            return orig_get_conn()

        with TestClient(app) as client:
            app.state.ht_cache = self.fake_cache
            self.assertEqual(client.post("/api/admin/discovery/filters/preview", json={"content_type": "STORY", "selection_mode": "AUTOMATIC", "rules_json": {}}).status_code, 401)
            app.dependency_overrides[get_current_user] = lambda: member
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{flt['id']}/preview", json={}).status_code, 403)

            app.dependency_overrides[get_current_user] = lambda: admin
            with patch.object(engine_repo, "_get_connection", side_effect=_counting_conn):
                r_saved = client.post(f"/api/admin/discovery/filters/{flt['id']}/preview", json={"page": 1, "limit": 20})
                saved_queries = call_count
                call_count = 0
                r_draft = client.post(
                    "/api/admin/discovery/filters/preview",
                    json={"content_type": "STORY", "selection_mode": "AUTOMATIC", "rules_json": {"field": "audience", "op": "eq", "value": "discover"}, "page": 1, "limit": 20},
                )
                draft_queries = call_count

            self.assertEqual(r_saved.status_code, 200, r_saved.text)
            self.assertEqual(r_draft.status_code, 200, r_draft.text)
            self.assertLessEqual(saved_queries, 2)
            self.assertEqual(draft_queries, 1)
            body = r_saved.json()
            self.assertEqual(body["preview_mode"], "ANONYMOUS_PUBLIC")
            self.assertTrue(body["personalization_notice"])
            self.assertIn(sid, {item["id"] for item in body["items"]})
            self.fake_cache.invalidate.assert_not_called()

            # Soft-deleted filter preview -> 404
            admin_repo.soft_delete_filter(flt["id"], admin, flt["version"])
            self.assertEqual(client.post(f"/api/admin/discovery/filters/{flt['id']}/preview", json={}).status_code, 404)

        # Audit log and version untouched by preview (only CREATE + SOFT_DELETE exist)
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.discovery_filter_audit_log WHERE filter_id = %s::uuid", (flt["id"],))
                self.assertEqual(cur.fetchone()[0], audit_before + 1)
                cur.execute("SELECT COUNT(*) FROM public.discovery_filters WHERE seed_key IS NOT NULL AND is_active = TRUE")
                self.assertEqual(cur.fetchone()[0], 0)
        finally:
            conn.close()

        # Re-running seed preserves existing admin customizations and inactive state
        res_seed = seed_discovery_filters(apply_phase3_defaults=True)
        self.assertEqual(res_seed["inserted"], 0)
        self.assertEqual(res_seed["upgraded"], 0)
        self.assertEqual(res_seed["skipped"], 3)

    def test_07_profile_avatar_latest_story_revalidation_and_preview(self) -> None:
        from integrations.storage import public_media_api_url

        admin = self._create_user("adm7", is_admin=True)
        viewer_alias = str(uuid.uuid4())
        viewer = self._create_user("vw7", alias_uuid=viewer_alias)
        stranger = self._create_user("str7")

        # Profile with standard B7 API avatar URL + alias + public story + newer friends-only story
        owner_alias = str(uuid.uuid4())
        p_with_photo = self._create_user(
            "photo7",
            fitness_goal="weight_gain",
            avatar_url=public_media_api_url("profile-images", f"{owner_alias}/avatar.jpg"),
            alias_uuid=owner_alias,
        )
        # Profile without photo (null avatar_url) and no story
        p_no_photo = self._create_user("nophoto7", fitness_goal="weight_gain", avatar_url=None)
        # Profile with corrupted/private storage URL (must sanitize to None)
        p_private_path = self._create_user(
            "privpath7",
            fitness_goal="weight_gain",
            avatar_url="/api/health/documents/file/secret/lab.pdf",
        )
        # Legacy Supabase public avatar path (matching profile owner UUID)
        p_legacy = self._create_user("legacy7", fitness_goal="weight_gain")
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid",
                    (f"https://proj.supabase.co/storage/v1/object/public/profile-images/{p_legacy}/avatar.png", p_legacy),
                )
        finally:
            conn.close()

        s_pub = self._create_story(owner_alias, audience="discover", caption="Public story", hours_old=3)
        s_friends = self._create_story(owner_alias, audience="friends", caption="Friends latest", hours_old=1)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')",
                    (viewer, p_with_photo),
                )
        finally:
            conn.close()

        # Bulk USER evaluation: single DB query resolves all photos + viewer-specific latest_story_id
        db_calls = 0
        orig_conn = engine_repo._get_connection

        def _spy():
            nonlocal db_calls
            db_calls += 1
            return orig_conn()

        cfg = {
            "content_type": "PROFILE",
            "selection_mode": "AUTOMATIC",
            "rules_json": {"field": "fitness_goal", "op": "eq", "value": "weight_gain"},
            "sort_config": {},
        }
        with patch.dict(os.environ, {"SUPABASE_URL": "https://proj.supabase.co"}):
            with patch.object(engine_repo, "_get_connection", side_effect=_spy):
                buddy_feed = asyncio.run(engine_svc.evaluate_filter_for_user(filter_config=cfg, viewer_id=viewer_alias, limit=50))
        self.assertEqual(db_calls, 1)

        by_id = {row["id"]: row for row in buddy_feed["items"]}
        self.assertEqual(by_id[p_with_photo]["avatar_url"], public_media_api_url("profile-images", f"{owner_alias}/avatar.jpg"))
        self.assertTrue(by_id[p_with_photo]["has_active_story"])
        self.assertEqual(by_id[p_with_photo]["latest_story_id"], s_friends)
        self.assertIsNone(by_id[p_no_photo]["avatar_url"])
        self.assertFalse(by_id[p_no_photo]["has_active_story"])
        self.assertIsNone(by_id[p_no_photo]["latest_story_id"])
        self.assertIsNone(by_id[p_private_path]["avatar_url"])
        self.assertEqual(by_id[p_legacy]["avatar_url"], public_media_api_url("profile-images", f"{p_legacy}/avatar.png"))
        for card in by_id.values():
            for forbidden in ("email", "fitness_goal", "mobile_no", "hlth_issues", "owner_ids"):
                self.assertNotIn(forbidden, card)

        # Non-buddy stranger sees public story only, never friends story
        stranger_feed = asyncio.run(engine_svc.evaluate_filter_for_user(filter_config=cfg, viewer_id=stranger, limit=50))
        s_card = next(r for r in stranger_feed["items"] if r["id"] == p_with_photo)
        self.assertEqual(s_card["latest_story_id"], s_pub)

        # Updated profile photo propagates immediately to PROFILE, STORY, and Admin Preview
        updated_avatar = public_media_api_url("profile-images", f"{p_with_photo}/avatar.webp")
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (updated_avatar, p_with_photo))
        finally:
            conn.close()

        story_res = asyncio.run(
            engine_svc.evaluate_filter_for_user(
                filter_config={
                    "content_type": "STORY",
                    "selection_mode": "AUTOMATIC",
                    "rules_json": {"field": "audience", "op": "eq", "value": "discover"},
                    "sort_config": {},
                },
                viewer_id=stranger,
                limit=50,
            )
        )
        story_card = next(r for r in story_res["items"] if r["id"] == s_pub)
        self.assertEqual(story_card["author_id"], p_with_photo)
        self.assertEqual(story_card["author_name"], "P3 photo7")
        self.assertEqual(story_card["author_avatar_url"], updated_avatar)

        # Admin preview returns sanitized avatars & public latest_story_id (not friends story)
        with TestClient(app) as client:
            app.state.ht_cache = self.fake_cache
            app.dependency_overrides[get_current_user] = lambda: admin
            r_prev = client.post(
                "/api/admin/discovery/filters/preview",
                json={
                    "content_type": "PROFILE",
                    "selection_mode": "AUTOMATIC",
                    "rules_json": {"field": "fitness_goal", "op": "eq", "value": "weight_gain"},
                    "limit": 50,
                },
            )
            self.assertEqual(r_prev.status_code, 200)
            prev_by_id = {r["id"]: r for r in r_prev.json()["items"]}
            self.assertEqual(prev_by_id[p_with_photo]["avatar_url"], updated_avatar)
            self.assertEqual(prev_by_id[p_with_photo]["latest_story_id"], s_pub)
            self.assertIsNone(prev_by_id[p_no_photo]["avatar_url"])
            self.assertIsNone(prev_by_id[p_private_path]["avatar_url"])

        # Click revalidation: accessible now, blocked after soft-delete & block
        reval_ok = asyncio.run(
            engine_svc.revalidate_profile_latest_story(
                target_user_id=owner_alias, viewer_id=viewer_alias, expected_story_id=s_friends
            )
        )
        self.assertTrue(reval_ok["accessible"])
        self.assertEqual(reval_ok["latest_story_id"], s_friends)
        self.assertEqual(reval_ok["story"]["author_avatar_url"], updated_avatar)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.stories SET deleted_at = NOW() WHERE id = %s::uuid", (s_friends,))
        finally:
            conn.close()

        reval_deleted = asyncio.run(
            engine_svc.revalidate_profile_latest_story(
                target_user_id=p_with_photo, viewer_id=viewer, expected_story_id=s_friends
            )
        )
        self.assertFalse(reval_deleted["accessible"])
        self.assertIsNone(reval_deleted["latest_story_id"])
        self.assertIsNone(reval_deleted["story"])

        # Blocking target user makes remaining public story inaccessible too
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (p_with_photo, viewer))
        finally:
            conn.close()

        reval_blocked = asyncio.run(
            engine_svc.revalidate_profile_latest_story(target_user_id=p_with_photo, viewer_id=viewer)
        )
        self.assertFalse(reval_blocked["accessible"])
        self.assertIsNone(reval_blocked["story"])

        # Unsafe path helper direct checks
        for bad in (
            None,
            "",
            "story-assets/uid/a.jpg",
            "/api/stories/assets/file/uid/a.jpg",
            "/storage/v1/object/sign/profile-images/a.png?token=x",
            "s3://private-bucket/avatar.png",
            "file:///etc/passwd",
            "C:\\temp\\avatar.png",
        ):
            self.assertIsNone(engine_svc.resolve_safe_profile_avatar_url(bad))
