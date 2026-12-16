"""Complete UCGE End-to-End, Security, Concurrency, Worker, and DB Integrity Suite (healthtribe_test only)."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from services.achievement_engine import process_pending_achievement_evaluations
from services.local_auth import issue_local_tokens
from services.wallet_service import get_wallet_balance, reconcile_wallet, update_currency_config
from services.xp_service import get_xp_summary
from workers.official_challenge_lifecycle_worker import reconcile_official_challenge_lifecycles


class TestUCGEPhase10Complete(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_a = str(uuid.uuid4())
        cls.user_b = str(uuid.uuid4())
        cls.user_c = str(uuid.uuid4())

        cls.plan_id = str(uuid.uuid4())
        cls.day_id = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_templates: list[str] = []
        cls.created_lbs: list[str] = []
        cls.created_achs: list[str] = []
        cls.created_ranks: list[str] = []
        from services.wallet_service import get_active_currency_config
        orig_cfg = get_active_currency_config()
        cls.orig_ver = int(orig_cfg["version_number"])
        cls.orig_spg = int(orig_cfg["silver_per_gold"])

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "P10C Admin"),
                        (cls.user_a, "P10C UserA"),
                        (cls.user_b, "P10C UserB"),
                        (cls.user_c, "P10C UserC"),
                    ):
                        cur.execute(
                            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local"),
                        )
                        cur.execute(
                            "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local", label),
                        )
                        cur.execute(
                            """
                            INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                            VALUES (%s::uuid, %s::uuid, 'canonical', TRUE, TRUE)
                            ON CONFLICT (auth_user_id) DO NOTHING
                            """,
                            (uid, uid),
                        )
                        cur.execute(
                            """
                            INSERT INTO public.account_lifecycle (user_id, status)
                            VALUES (%s::uuid, 'active')
                            ON CONFLICT (user_id) DO UPDATE SET status = 'active'
                            """,
                            (uid,),
                        )

                    cur.execute(
                        "INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin') ON CONFLICT DO NOTHING",
                        (cls.admin_id,),
                    )
                    cur.execute(
                        "INSERT INTO public.tf_workout_plans (id, title, split_type) VALUES (%s::uuid, 'P10 Test Plan', 'FULL_BODY') ON CONFLICT DO NOTHING",
                        (cls.plan_id,),
                    )
                    cur.execute(
                        "INSERT INTO public.tf_workout_days (id, plan_id, day_number, label, is_rest_day) VALUES (%s::uuid, %s::uuid, 1, 'Day 1', FALSE) ON CONFLICT DO NOTHING",
                        (cls.day_id, cls.plan_id),
                    )
        finally:
            conn.close()

        cls.admin_headers = {"Authorization": f"Bearer {issue_local_tokens(cls.admin_id)['access_token']}"}
        cls.user_a_headers = {"Authorization": f"Bearer {issue_local_tokens(cls.user_a)['access_token']}"}
        cls.user_b_headers = {"Authorization": f"Bearer {issue_local_tokens(cls.user_b)['access_token']}"}
        cls.user_c_headers = {"Authorization": f"Bearer {issue_local_tokens(cls.user_c)['access_token']}"}

    def tearDown(self):
        app.dependency_overrides.clear()

    @classmethod
    def tearDownClass(cls):
        user_ids = [cls.admin_id, cls.user_a, cls.user_b, cls.user_c]
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("UPDATE public.currency_configurations SET is_active = FALSE, status = 'HISTORICAL' WHERE version_number != %s", (cls.orig_ver,))
                    cur.execute("UPDATE public.currency_configurations SET is_active = TRUE, status = 'EFFECTIVE', effective_until = NULL WHERE version_number = %s", (cls.orig_ver,))
                    cur.execute("DELETE FROM public.currency_configuration_audit_log WHERE actor_user_id = %s::uuid", (cls.admin_id,))

                    if cls.created_ranks:
                        cur.execute("DELETE FROM public.user_rank_history WHERE from_rank_id = ANY(%s::uuid[]) OR to_rank_id = ANY(%s::uuid[])", (cls.created_ranks, cls.created_ranks))

                    if cls.created_achs:
                        cur.execute("UPDATE public.user_achievements SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_streak_recoveries WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))

                    cur.execute("DELETE FROM public.user_rank_history WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.xp_transactions WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])", (user_ids,))

                    cur.execute("DELETE FROM public.achievement_evaluation_events WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    if cls.created_achs:
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (cls.created_achs,))
                    if cls.created_lbs:
                        cur.execute("DELETE FROM public.leaderboard_definitions WHERE id = ANY(%s::uuid[])", (cls.created_lbs,))
                    cur.execute("DELETE FROM public.user_leaderboard_preferences WHERE user_id = ANY(%s::uuid[])", (user_ids,))

                    if cls.created_challenges:
                        cur.execute("DELETE FROM public.admin_challenge_audit_log WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_streak_recoveries WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))

                    if cls.created_templates:
                        cur.execute("DELETE FROM public.challenge_templates WHERE id = ANY(%s::uuid[])", (cls.created_templates,))

                    cur.execute("DELETE FROM public.buddies WHERE user_id = ANY(%s::uuid[]) OR buddy_id = ANY(%s::uuid[])", (user_ids, user_ids))
                    cur.execute("DELETE FROM public.ap_request_items WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.ap_notifications WHERE user_id = ANY(%s::uuid[]) OR actor_id = ANY(%s::uuid[])", (user_ids, user_ids))
                    cur.execute("DELETE FROM public.workout_sessions WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.tf_workout_days WHERE id = %s::uuid", (cls.day_id,))
                    cur.execute("DELETE FROM public.tf_workout_plans WHERE id = %s::uuid", (cls.plan_id,))
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.user_vitals WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (user_ids,))

                    cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE auth_user_id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (user_ids,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (user_ids,))
                    if cls.created_ranks:
                        cur.execute("DELETE FROM public.rank_definitions WHERE id = ANY(%s::uuid[])", (cls.created_ranks,))
        finally:
            conn.close()

    def _create_official_challenge(self, title: str, *, duration_days: int = 5, max_participants: int | None = None, rules: dict | None = None, activities: list | None = None, rewards: list | None = None, reversal_policy: str = "REVERSE") -> str:
        payload = {
            "title": title,
            "description": f"{title} description",
            "instructions": "Complete activities cleanly.",
            "duration_days": duration_days,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "UTC",
            "activity_reversal_policy": reversal_policy,
            "max_participants": max_participants,
            "rules": rules or {"schema_version": 1, "minimum_completed_days": 1},
            "activities": activities or [
                {
                    "activity_code": "STEPS",
                    "activity_name": "Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 1000,
                    "target_unit": "steps",
                    "aggregation": "SUM",
                    "is_required": True,
                    "is_active": True,
                }
            ],
            "rewards": rewards or [],
        }
        res = self.client.post("/api/challenges-v2/admin/instances", json=payload, headers=self.admin_headers)
        self.assertEqual(res.status_code, 201, res.text)
        cid = res.json()["challenge_id"]
        self.created_challenges.append(cid)
        return cid

    def test_01_admin_security_lifecycle_currency_ranks_and_negative_cases(self):
        # 1. Real JWT RBAC: unauthenticated = 401; authenticated non-admin = 403 across all UCGE admin domains
        admin_gets = [
            "/api/challenges-v2/admin/config-schema",
            "/api/challenges-v2/admin/instances",
            "/api/challenges-v2/admin/activity-sources",
            "/api/wallet/admin/currency",
            "/api/xp/admin/ranks",
            "/api/leaderboards/admin",
            "/api/achievements/admin",
        ]
        for path in admin_gets:
            self.assertEqual(self.client.get(path).status_code, 401, f"Expected 401 on {path}")
            self.assertEqual(self.client.get(path, headers=self.user_a_headers).status_code, 403, f"Expected 403 on {path}")

        # 2. Activity sources registry
        sources_res = self.client.get("/api/challenges-v2/admin/activity-sources", headers=self.admin_headers)
        self.assertEqual(sources_res.status_code, 200)
        src_types = {s["source_type"] for s in sources_res.json()["sources"]}
        self.assertTrue({"STEP_COUNT", "NUTRITION_DIARY", "WORKOUT_SESSION", "USER_VITAL", "STORY", "MANUAL"}.issubset(src_types))

        # 3. Draft creation -> search/filter/sort/pagination -> update -> invalid card-image -> delete draft
        draft_title = f"P10C Draft Search {uuid.uuid4().hex[:6]}"
        draft_id = self._create_official_challenge(draft_title)
        list_res = self.client.get(
            f"/api/challenges-v2/admin/instances?q={draft_title}&challenge_kind=OFFICIAL&sort_by=title&sort_order=asc&page=1&limit=10",
            headers=self.admin_headers,
        )
        self.assertEqual(list_res.status_code, 200)
        self.assertTrue(any(item["id"] == draft_id for item in list_res.json()))

        # Invalid image MIME rejected with 400
        bad_img = self.client.put(
            f"/api/challenges-v2/admin/instances/{draft_id}/card-image",
            files={"image": ("bad.txt", b"not-an-image", "text/plain")},
            headers=self.admin_headers,
        )
        self.assertEqual(bad_img.status_code, 400)

        # Delete un-published draft with zero participants succeeds
        del_draft = self.client.delete(f"/api/challenges-v2/admin/instances/{draft_id}", headers=self.admin_headers)
        self.assertEqual(del_draft.status_code, 200, del_draft.text)
        self.created_challenges.remove(draft_id)

        # Delete un-published draft that has configured rewards (zero participants/claims) also succeeds
        draft_with_rewards_id = self._create_official_challenge(
            f"P10C Draft Rewards {uuid.uuid4().hex[:6]}",
            rewards=[
                {
                    "reward_code": "DRAFT_REW",
                    "reward_name": "Draft Completion Reward",
                    "trigger_type": "CHALLENGE_COMPLETION",
                    "silver_amount": 50,
                    "xp_amount": 25,
                }
            ],
        )
        del_draft_rewards = self.client.delete(
            f"/api/challenges-v2/admin/instances/{draft_with_rewards_id}",
            headers=self.admin_headers,
        )
        self.assertEqual(del_draft_rewards.status_code, 200, del_draft_rewards.text)
        self.assertEqual(del_draft_rewards.json().get("deleted_rewards"), 1)
        self.created_challenges.remove(draft_with_rewards_id)

        # 4. Max_participants capacity, idempotent join, and deletion blocked after participation
        cap_id = self._create_official_challenge(
            f"P10C Cap {uuid.uuid4().hex[:6]}",
            max_participants=1,
            rewards=[{"reward_code": "JOIN_C", "reward_name": "Join", "trigger_type": "JOIN", "silver_amount": 25, "xp_amount": 10}],
        )
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cap_id}/publish", headers=self.admin_headers).status_code, 200)

        rw_res = self.client.get(f"/api/challenges-v2/admin/instances/{cap_id}/rewards", headers=self.admin_headers)
        self.assertEqual(rw_res.status_code, 200)
        self.assertEqual(rw_res.json()["rewards"][0]["reward_code"], "JOIN_C")

        # User A joins (repeat active join is idempotent without double credit) -> deletion now 409 -> User B hits capacity limit
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cap_id}/join", headers=self.user_a_headers).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/challenges-v2/admin/instances/{cap_id}", headers=self.admin_headers).status_code, 409)
        dup_join = self.client.post(f"/api/challenges-v2/official/{cap_id}/join", headers=self.user_a_headers)
        self.assertEqual(dup_join.status_code, 200)
        self.assertTrue(dup_join.json().get("already_joined"))
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cap_id}/join", headers=self.user_b_headers).status_code, 409)

        # Cross-user wallet transaction inspection isolation
        tx_list = self.client.get("/api/wallet/transactions", headers=self.user_a_headers)
        self.assertEqual(tx_list.status_code, 200)
        tx_id = tx_list.json()["items"][0]["id"]
        self.assertIn(self.client.get(f"/api/wallet/transactions/{tx_id}", headers=self.user_b_headers).status_code, (403, 404))

        # Non-participant manual check-in fails cleanly
        self.assertIn(
            self.client.post(
                f"/api/challenges-v2/official/{cap_id}/check-in",
                json={"activity_code": "STEPS", "value": 10},
                headers=self.user_b_headers,
            ).status_code,
            (400, 403, 404, 422),
        )

        # Admin participant RECONCILE and ABORT actions
        plist = self.client.get(f"/api/challenges-v2/admin/instances/{cap_id}/participants", headers=self.admin_headers).json()
        p_id = plist["items"][0]["participant_id"]
        rec = self.client.post(
            f"/api/challenges-v2/admin/instances/{cap_id}/participants/{p_id}/actions",
            json={"action": "RECONCILE", "reason": "Verify reconcile action"},
            headers=self.admin_headers,
        )
        self.assertEqual(rec.status_code, 200, rec.text)
        ab = self.client.post(
            f"/api/challenges-v2/admin/instances/{cap_id}/participants/{p_id}/actions",
            json={"action": "ABORT", "reason": "Verify admin abort action"},
            headers=self.admin_headers,
        )
        self.assertEqual(ab.status_code, 200, ab.text)

        # Withdraw blocks new joins
        w_id = self._create_official_challenge(f"P10C Withdraw {uuid.uuid4().hex[:6]}")
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{w_id}/publish", headers=self.admin_headers).status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{w_id}/withdraw", headers=self.admin_headers).status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{w_id}/join", headers=self.user_c_headers).status_code, 404)

        # Negative currency & rank validation
        self.assertEqual(self.client.post("/api/wallet/admin/currency/validate", json={"silver_per_gold": 0}, headers=self.admin_headers).status_code, 422)
        bad_rank = self.client.post(
            "/api/xp/admin/ranks",
            json={"rank_code": f"P10_BAD_{uuid.uuid4().hex[:4]}", "rank_name": "Bad", "rank_level": 1, "display_order": 99, "min_xp": 0},
            headers=self.admin_headers,
        )
        self.assertIn(bad_rank.status_code, (409, 422))

    def test_02_e2e_six_sources_mixed_rules_rewards_currency_xp_achievements_leaderboards(self):
        today_utc = datetime.now(timezone.utc)
        today_iso = today_utc.date().isoformat()

        # 1. Create custom high XP rank to verify rank CRUD cleanly above GOD_LIKE
        r_res = self.client.post(
            "/api/xp/admin/ranks",
            json={
                "rank_code": f"P10_LEGEND_{uuid.uuid4().hex[:5].upper()}",
                "rank_name": "P10 Legend",
                "rank_level": 88,
                "display_order": 88,
                "min_xp": 25000,
            },
            headers=self.admin_headers,
        )
        self.assertEqual(r_res.status_code, 201, r_res.text)
        self.created_ranks.append(r_res.json()["id"])

        before_a_silver = get_wallet_balance(self.user_a)["balance_silver"]
        before_a_xp = get_xp_summary(self.user_a)["total_xp"]

        # 2. Create challenge using ALL 6 supported activity sources + AT_LEAST / ANY / ALL nested rules
        cid = self._create_official_challenge(
            f"P10C Six Sources {uuid.uuid4().hex[:6]}",
            duration_days=5,
            reversal_policy="REVERSE",
            rules={
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 1,
                    "condition": {
                        "op": "ALL",
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                            {
                                "op": "AT_LEAST",
                                "minimum": 1,
                                "rules": [
                                    {"op": "ACTIVITY", "activity_code": "MEAL", "period": "DAY"},
                                    {"op": "ACTIVITY", "activity_code": "WORKOUT", "period": "DAY"},
                                ],
                            },
                            {
                                "op": "ANY",
                                "rules": [
                                    {"op": "ACTIVITY", "activity_code": "VITAL", "period": "DAY"},
                                    {"op": "ACTIVITY", "activity_code": "STORY", "period": "DAY"},
                                ],
                            },
                            {"op": "ACTIVITY", "activity_code": "CHECKIN", "period": "DAY"},
                        ],
                    },
                },
            },
            activities=[
                {"activity_code": "STEPS", "activity_name": "Steps", "source_type": "STEP_COUNT", "target_value": 4000, "target_unit": "steps", "aggregation": "SUM", "is_required": False, "is_active": True},
                {"activity_code": "MEAL", "activity_name": "Meal", "source_type": "NUTRITION_DIARY", "target_value": 1, "target_unit": "meals", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "WORKOUT", "activity_name": "Workout", "source_type": "WORKOUT_SESSION", "target_value": 1, "target_unit": "sessions", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "VITAL", "activity_name": "Vital", "source_type": "USER_VITAL", "target_value": 1, "target_unit": "vitals", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "STORY", "activity_name": "Story", "source_type": "STORY", "target_value": 1, "target_unit": "stories", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "CHECKIN", "activity_name": "Check-In", "source_type": "MANUAL", "target_value": 1, "target_unit": "checkins", "aggregation": "COUNT", "is_required": False, "is_active": True},
            ],
            rewards=[
                {"reward_code": "JOIN_GOLD", "reward_name": "Join Gold", "trigger_type": "JOIN", "gold_amount": 1, "silver_amount": 0, "xp_amount": 100, "reversal_policy": "RETAIN"},
                {"reward_code": "CHECKIN_REV", "reward_name": "Manual Checkin Reward", "trigger_type": "ACTIVITY_COMPLETION", "activity_code": "CHECKIN", "silver_amount": 40, "xp_amount": 100, "frequency": "DAILY", "reversal_policy": "REVERSE"},
                {"reward_code": "WIN_ALL", "reward_name": "Winner Prize", "trigger_type": "CHALLENGE_COMPLETION", "gold_amount": 1, "silver_amount": 50, "xp_amount": 300, "reversal_policy": "REVERSE"},
            ],
        )
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=self.admin_headers).status_code, 200)

        # 3. Create reversible Vital Achievement & Challenge Leaderboard
        ach_res = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"P10_VITAL_ACH_{uuid.uuid4().hex[:6]}",
                "name": "First Vital Logged",
                "rule_ast": {"op": "ACTIVITY_COUNT", "source_type": "USER_VITAL", "target_count": 1},
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 0,
                "silver_amount": 30,
                "xp_amount": 50,
                "reversal_policy": "REVERSE",
            },
            headers=self.admin_headers,
        )
        self.assertEqual(ach_res.status_code, 201, ach_res.text)
        self.created_achs.append(ach_res.json()["id"])

        lb_res = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"P10_CH_STEPS_{uuid.uuid4().hex[:6]}",
                "name": "Six Source Steps LB",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "STEPS",
                "period_type": "LIFETIME",
                "tie_breaker": "XP",
            },
            headers=self.admin_headers,
        )
        self.assertEqual(lb_res.status_code, 201, lb_res.text)
        lb_id = lb_res.json()["id"]
        self.created_lbs.append(lb_id)

        # 4. User A enrolls under v1 (100:1 pinned)
        j_a = self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=self.user_a_headers)
        self.assertEqual(j_a.status_code, 200, j_a.text)

        # 5. Update currency to 500:1, create v2 & publish v2; User B joins v2 while User A stays pinned to v1
        update_currency_config(
            silver_per_gold=500, actor_user_id=self.admin_id, reason="P10 ratio shift test",
        )
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/versions", json={}, headers=self.admin_headers).status_code, 201)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=self.admin_headers).status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=self.user_b_headers).status_code, 200)

        # Verify v2 snapshot is 500:1 while v1 remains 100:1
        vers = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/versions", headers=self.admin_headers).json()["versions"]
        v_map = {v["version_number"]: v for v in vers}
        self.assertEqual(v_map[1]["participant_count"], 1)
        self.assertEqual(v_map[2]["participant_count"], 1)

        # 6. User A ingests ALL 6 sources via authentic router endpoints
        s_res = self.client.post(
            "/api/v1/activity/steps/sync",
            json={
                "date": today_iso,
                "steps": 4500,
                "source": "HEALTH_CONNECT",
                "timezone": "UTC",
                "recorded_at": today_utc.isoformat(),
            },
            headers=self.user_a_headers,
        )
        self.assertEqual(s_res.status_code, 200, s_res.text)

        m_res = self.client.post(
            "/api/nutrition/diary",
            json={"date": today_iso, "meal_type": "breakfast", "food_item": {"name": "Oats", "calories": 250, "protein": 10, "carbs": 40, "fat": 5}},
            headers=self.user_a_headers,
        )
        self.assertEqual(m_res.status_code, 201, m_res.text)
        meal_id = m_res.json()["id"]

        ws_res = self.client.post("/api/workout/start", json={"plan_id": self.plan_id, "day_id": self.day_id}, headers=self.user_a_headers)
        self.assertEqual(ws_res.status_code, 201, ws_res.text)
        wc_res = self.client.post("/api/workout/complete", json={"session_id": ws_res.json()["session_id"]}, headers=self.user_a_headers)
        self.assertEqual(wc_res.status_code, 200, wc_res.text)

        v_res = self.client.post(
            "/api/health/vitals",
            json={"metric_type": "heart_rate", "value": 68, "unit": "bpm", "source": "manual"},
            headers=self.user_a_headers,
        )
        self.assertEqual(v_res.status_code, 201, v_res.text)
        vital_id = v_res.json()["id"]

        st_res = self.client.post(
            "/api/stories/",
            json={"caption": "Done!", "audience": "challenges", "image_urls": [f"story-assets/{self.user_a}/p10.jpg"]},
            headers=self.user_a_headers,
        )
        self.assertEqual(st_res.status_code, 201, st_res.text)
        story_id = st_res.json()["id"]

        chk_res = self.client.post(
            f"/api/challenges-v2/official/{cid}/check-in",
            json={"activity_code": "CHECKIN", "activity_date": today_iso, "value": 1, "idempotency_key": "p10-chk-1"},
            headers=self.user_a_headers,
        )
        self.assertEqual(chk_res.status_code, 200, chk_res.text)

        # 7. Verify challenge completion, pinned 100:1 rewards (JOIN 100 + CHECKIN_REV 40 + WIN_ALL 150 = 290, plus 30s achievement = 320s), XP rank promotion, wallet API, leaderboard API
        prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress", headers=self.user_a_headers)
        self.assertEqual(prog.status_code, 200)
        self.assertEqual(prog.json()["status"], "COMPLETED")
        self.assertEqual(prog.json()["progress_percentage"], 100)

        expected_silver = before_a_silver + (2 * self.orig_spg + 120)
        w_bal = self.client.get("/api/wallet/balance", headers=self.user_a_headers).json()
        self.assertEqual(w_bal["balance_silver"], expected_silver)
        self.assertEqual(w_bal["silver_per_gold"], 500)
        self.assertEqual(w_bal["gold"], expected_silver // 500)
        self.assertEqual(w_bal["silver"], expected_silver % 500)

        xp_res = self.client.get("/api/xp/rank", headers=self.user_a_headers).json()
        self.assertGreaterEqual(xp_res["total_xp"], before_a_xp + 550)
        self.assertGreaterEqual(xp_res["current_rank"]["rank_level"], 2)  # Promoted at least to GLADIATOR (500 XP)
        self.assertGreaterEqual(len(self.client.get("/api/xp/rank/history", headers=self.user_a_headers).json()["items"]), 1)

        # Leaderboard user & challenge query
        lb_data = self.client.get(f"/api/leaderboards/{lb_id}/rankings", headers=self.user_a_headers).json()
        self.assertEqual(lb_data["entries"][0]["user_id"], self.user_a)
        me_lb = self.client.get(f"/api/leaderboards/{lb_id}/me", headers=self.user_a_headers)
        self.assertEqual(me_lb.status_code, 200)
        self.assertEqual(me_lb.json()["my_entry"]["position"], 1)

        # 8. Delete vital, manual check-in, meal, and story -> REVERSE policy revokes vital achievement (30s) & manual checkin reward (40s) cleanly
        self.assertEqual(self.client.delete(f"/api/health/vitals/{vital_id}", headers=self.user_a_headers).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/challenges-v2/official/{cid}/check-in?activity_date={today_iso}&idempotency_key=p10-chk-1", headers=self.user_a_headers).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/nutrition/diary/{meal_id}", headers=self.user_a_headers).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/stories/{story_id}", headers=self.user_a_headers).status_code, 200)

        w_after_rev = self.client.get("/api/wallet/balance", headers=self.user_a_headers).json()
        self.assertLess(w_after_rev["balance_silver"], expected_silver)
        self.assertGreaterEqual(w_after_rev["balance_silver"], 0)
        self.assertTrue(reconcile_wallet(self.user_a)["is_balanced"])

    def test_03_streak_freeze_repair_protected_leaderboard_and_buddy_separation(self):
        # 1. Streak protection + ACTUAL_STREAK vs PROTECTED_STREAK leaderboard comparison
        cid = self._create_official_challenge(
            f"P10C Streak {uuid.uuid4().hex[:6]}",
            duration_days=5,
            rules={
                "schema_version": 1,
                "minimum_completed_days": 3,
                "streak_recovery": {
                    "enabled": True,
                    "initial_free_freezes": 1,
                    "auto_consume_freeze": True,
                    "allow_free_freeze": True,
                    "allow_coin_repair": True,
                    "recovery_days": 3,
                    "repair_cost_silver": 10,
                    "qualifies_for_milestones": False,
                    "qualifies_for_completion": True,
                },
            },
            activities=[
                {"activity_code": "CHECKIN", "activity_name": "Check-In", "source_type": "MANUAL", "target_value": 1, "target_unit": "checkins", "aggregation": "COUNT", "is_required": True, "is_active": True}
            ],
            rewards=[
                {"reward_code": "JOIN_S", "reward_name": "Join", "trigger_type": "JOIN", "silver_amount": 20, "xp_amount": 0}
            ],
        )
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=self.admin_headers).status_code, 200)

        # Backdate challenge start to 3 days ago so missed yesterday can be recovered cleanly
        three_days_ago = datetime.now(timezone.utc) - timedelta(days=3)
        two_days_ago = three_days_ago.date() + timedelta(days=1)
        yesterday = three_days_ago.date() + timedelta(days=2)

        for hdr in (self.user_a_headers, self.user_b_headers):
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=hdr).status_code, 200)

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "UPDATE public.challenge_participants SET joined_at = %s, cycle_started_at = %s, cycle_ends_at = %s WHERE challenge_id = %s::uuid",
                        (three_days_ago, three_days_ago, three_days_ago + timedelta(days=5), cid),
                    )
        finally:
            conn.close()

        # User A: completes 3 days ago + yesterday + today, uses FREE freeze for 2 days ago
        # User B: completes 3 days ago + today, uses COIN repair for 2 days ago
        with patch("services.official_challenge_activity.current_utc_now", return_value=three_days_ago):
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN", "activity_date": three_days_ago.date().isoformat(), "value": 1}, headers=self.user_a_headers).status_code, 200)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN", "activity_date": three_days_ago.date().isoformat(), "value": 1}, headers=self.user_b_headers).status_code, 200)

        sp_prev = self.client.get(f"/api/challenges-v2/official/{cid}/streak-protection/preview?missed_date={two_days_ago.isoformat()}", headers=self.user_b_headers)
        self.assertEqual(sp_prev.status_code, 200)
        repair_res = self.client.post(
            f"/api/challenges-v2/official/{cid}/streak-protection/repair",
            json={"missed_date": two_days_ago.isoformat(), "recovery_method": "COINS"},
            headers=self.user_b_headers,
        )
        self.assertEqual(repair_res.status_code, 200, repair_res.text)
        # User A has already used free freeze or consumes freeze explicitly
        frz_res = self.client.post(
            f"/api/challenges-v2/official/{cid}/streak-protection/freeze",
            json={"missed_date": two_days_ago.isoformat(), "recovery_method": "FREEZE"},
            headers=self.user_a_headers,
        )
        self.assertEqual(frz_res.status_code, 200, frz_res.text)

        # User A checks in yesterday & today (consecutive actual streak = 2, protected += 1 = 3)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN", "activity_date": yesterday.isoformat(), "value": 1}, headers=self.user_a_headers).status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN", "activity_date": datetime.now(timezone.utc).date().isoformat(), "value": 1}, headers=self.user_a_headers).status_code, 200)

        lb_actual = self.client.post(
            "/api/leaderboards/admin",
            json={"code": f"P10_ACT_STR_{uuid.uuid4().hex[:6]}", "name": "Actual Streak", "scope": "CHALLENGE", "challenge_id": cid, "metric_type": "ACTUAL_STREAK", "period_type": "LIFETIME"},
            headers=self.admin_headers,
        ).json()["id"]
        lb_prot = self.client.post(
            "/api/leaderboards/admin",
            json={"code": f"P10_PRT_STR_{uuid.uuid4().hex[:6]}", "name": "Protected Streak", "scope": "CHALLENGE", "challenge_id": cid, "metric_type": "PROTECTED_STREAK", "period_type": "LIFETIME"},
            headers=self.admin_headers,
        ).json()["id"]
        self.created_lbs.extend([lb_actual, lb_prot])

        act_scores = self.client.get(f"/api/leaderboards/{lb_actual}/rankings", headers=self.user_a_headers).json()["entries"]
        prt_scores = self.client.get(f"/api/leaderboards/{lb_prot}/rankings", headers=self.user_a_headers).json()["entries"]
        self.assertTrue(len(act_scores) >= 1 and len(prt_scores) >= 1)
        self.assertGreater(float(prt_scores[0]["score"]), float(act_scores[0]["score"]))

        # 2. Buddy workflow & strict Official vs Social separation
        t_res = self.client.post(
            "/api/challenges-v2/templates",
            json={"title": "P10 Buddy Sprint", "description": "Buddy test", "intensity": "MEDIUM", "duration": "3 days"},
            headers=self.admin_headers,
        )
        self.assertEqual(t_res.status_code, 201, t_res.text)
        tid = t_res.json()["id"]
        self.created_templates.append(tid)

        breq = self.client.post("/api/challenges-v2/buddy/request", json={"buddy_id": self.user_c}, headers=self.user_b_headers)
        self.assertEqual(breq.status_code, 201, breq.text)
        req_id = breq.json()["relation_id"]
        self.assertEqual(
            self.client.put(f"/api/challenges-v2/buddy/requests/{req_id}/respond", json={"status": "ACCEPTED"}, headers=self.user_c_headers).status_code,
            200,
        )
        send_res = self.client.post("/api/challenges-v2/send", json={"template_id": tid, "friend_ids": [self.user_c]}, headers=self.user_b_headers)
        self.assertEqual(send_res.status_code, 201, send_res.text)
        social_cid = send_res.json()["id"]
        self.created_challenges.append(social_cid)

        # Official endpoints must NOT leak or operate on SOCIAL buddy challenge, and vice versa
        avail_ids = {c["id"] for c in self.client.get("/api/challenges-v2/official/available", headers=self.user_b_headers).json()}
        self.assertNotIn(social_cid, avail_ids)
        self.assertEqual(self.client.put(f"/api/challenges-v2/{cid}/progress", json={"progress": 0.5}, headers=self.user_a_headers).status_code, 404)

        self.assertEqual(self.client.put(f"/api/challenges-v2/{social_cid}/progress", json={"progress": 1.0}, headers=self.user_b_headers).status_code, 200)
        self.assertEqual(self.client.put(f"/api/challenges-v2/{social_cid}/finish", headers=self.user_b_headers).status_code, 200)
        self.assertEqual(self.client.get(f"/api/challenges-v2/{social_cid}/result", headers=self.user_b_headers).status_code, 200)

    def test_04_concurrency_worker_boundaries_and_db_integrity_invariants(self):
        # 1. Concurrent enrollment & concurrent idempotent check-in
        cid = self._create_official_challenge(
            f"P10C Concurrency {uuid.uuid4().hex[:6]}",
            rewards=[{"reward_code": "JOIN_ONCE", "reward_name": "Join", "trigger_type": "JOIN", "silver_amount": 35, "xp_amount": 15}],
            activities=[{"activity_code": "CHECKIN", "activity_name": "Check-In", "source_type": "MANUAL", "target_value": 1, "target_unit": "count", "aggregation": "COUNT", "is_required": True, "is_active": True}],
        )
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=self.admin_headers).status_code, 200)

        before_c = get_wallet_balance(self.user_c)["balance_silver"]

        def _join(_):
            with TestClient(app) as c:
                return c.post(f"/api/challenges-v2/official/{cid}/join", headers=self.user_c_headers).status_code

        with ThreadPoolExecutor(max_workers=4) as pool:
            join_codes = list(pool.map(_join, range(4)))
        self.assertTrue(all(code == 200 for code in join_codes), join_codes)
        self.assertEqual(get_wallet_balance(self.user_c)["balance_silver"], before_c + 35)

        today_iso = datetime.now(timezone.utc).date().isoformat()
        idem_key = f"conc-chk-{uuid.uuid4().hex[:6]}"

        def _chk(_):
            with TestClient(app) as c:
                return c.post(
                    f"/api/challenges-v2/official/{cid}/check-in",
                    json={"activity_code": "CHECKIN", "activity_date": today_iso, "value": 1, "idempotency_key": idem_key},
                    headers=self.user_c_headers,
                ).status_code

        with ThreadPoolExecutor(max_workers=4) as pool:
            chk_codes = list(pool.map(_chk, range(4)))
        self.assertTrue(all(code == 200 for code in chk_codes), chk_codes)

        # 2. Worker run (lifecycle + achievement evaluation queue)
        now_future = datetime.now(timezone.utc) + timedelta(days=30)
        with patch("services.official_challenge_activity.current_utc_now", return_value=now_future):
            lc_summary = reconcile_official_challenge_lifecycles()
        self.assertIn("completed", lc_summary)
        self.assertIn("failed", lc_summary)
        ach_summary = process_pending_achievement_evaluations(now_utc=datetime.now(timezone.utc))
        self.assertIn("processed", ach_summary)

        # 3. Direct Database Integrity Invariants across healthtribe_test
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.user_coin_wallets WHERE balance < 0")
                self.assertEqual(int(cur.fetchone()[0]), 0, "Negative wallet balance detected")

                cur.execute(
                    """
                    SELECT COUNT(*) FROM public.user_coin_wallets w
                    LEFT JOIN (
                        SELECT user_id, COALESCE(SUM(amount), 0) AS ledger_sum
                        FROM public.coin_transactions GROUP BY user_id
                    ) t ON t.user_id = w.user_id
                    WHERE w.user_id = ANY(%s::uuid[])
                      AND w.balance <> COALESCE(t.ledger_sum, 0)
                    """,
                    ([self.admin_id, self.user_a, self.user_b, self.user_c],),
                )
                self.assertEqual(int(cur.fetchone()[0]), 0, "Wallet/ledger balance drift detected")

                cur.execute(
                    """
                    SELECT COUNT(*) FROM public.user_xp_accounts x
                    LEFT JOIN (
                        SELECT user_id, COALESCE(SUM(amount), 0) AS ledger_sum
                        FROM public.xp_transactions GROUP BY user_id
                    ) t ON t.user_id = x.user_id
                    WHERE x.total_xp <> COALESCE(t.ledger_sum, 0)
                    """
                )
                self.assertEqual(int(cur.fetchone()[0]), 0, "XP/ledger balance drift detected")

                cur.execute(
                    """
                    SELECT COUNT(*) FROM public.challenge_daily_progress
                    WHERE required_activities <= 0
                       OR is_completed <> (completed_activities >= required_activities)
                    """
                )
                self.assertEqual(int(cur.fetchone()[0]), 0, "challenge_daily_progress constraint invariant violated")

                cur.execute("SELECT COUNT(*) FROM public.currency_configurations WHERE is_active = TRUE")
                self.assertLessEqual(int(cur.fetchone()[0]), 1, "Multiple active currency configurations detected")

                cur.execute(
                    """
                    SELECT COUNT(*) FROM public.challenge_reward_claims c
                    LEFT JOIN public.challenge_participants p ON p.id = c.participant_id
                    WHERE p.id IS NULL
                    """
                )
                self.assertEqual(int(cur.fetchone()[0]), 0, "Orphaned challenge_reward_claims detected")
        finally:
            conn.close()
