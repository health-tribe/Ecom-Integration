"""Focused tests for UCGE Phase 5 — Universal Dynamic Reward & Rule Engine."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
import routers.activity as activity_routes
from routers.challenges import get_current_user, require_admin_role
import services.official_challenge_activity as oca_svc
from services.wallet_service import get_active_currency_config, get_wallet_balance, reconcile_wallet
from services.xp_service import get_xp_summary

IST = ZoneInfo("Asia/Kolkata")


class TestUCGEPhase5Rewards(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_users = [cls.admin_id, cls.user_id]

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in ((cls.admin_id, "R Admin"), (cls.user_id, "R User")):
                        cur.execute(
                            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local"),
                        )
                        cur.execute(
                            "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local", label),
                        )
        finally:
            conn.close()

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                    cur.execute("DELETE FROM public.user_rank_history WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.xp_transactions WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    if cls.created_challenges:
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))
                    cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def _as_user(self):
        app.dependency_overrides[get_current_user] = lambda: self.user_id
        app.dependency_overrides[activity_routes.get_current_user] = lambda: self.user_id

    def test_01_invalid_reward_group_rejected(self):
        self._as_admin()
        bad_payload = {
            "title": "Bad Tier Order",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 5000, "target_unit": "steps", "aggregation": "MAX"},
            ],
            "rewards": [
                {"reward_code": "T1", "reward_name": "Tier 1", "gold_amount": 2, "trigger_type": "CUSTOM_RULE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "G1", "tier_order": 1, "reward_rule": {"op": "THRESHOLD", "activity_code": "S", "period": "DAY", "target_value": 1000}},
                {"reward_code": "T2", "reward_name": "Tier 2", "gold_amount": 1, "trigger_type": "CUSTOM_RULE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "G1", "tier_order": 2, "reward_rule": {"op": "THRESHOLD", "activity_code": "S", "period": "DAY", "target_value": 3000}},
            ],
        }
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_payload).status_code, 422)

    def test_02_join_partial_highest_only_differential_stackable_and_reversal(self):
        # Challenge requires 10,000 steps AND all 3 meals for daily challenge completion,
        # while independent rewards grant:
        # - JOIN: 25 Silver + 10 XP
        # - HIGHEST_ONLY group MEAL_TIER (per DAY):
        #     Tier 1 (ANY 1 meal): 50 Silver
        #     Tier 2 (AT_LEAST 2 meals): 1 Gold (100 Silver)
        #     Tier 3 (ALL 3 meals): 3 Gold (300 Silver)
        # - STACKABLE independent threshold: 5,000 steps -> 20 XP (even though challenge target is 10,000!)
        # - STACKABLE PER_ACTIVITY: every meal -> 5 XP
        payload = {
            "title": "Dynamic Rewards Challenge",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT", "period": "DAY", "minimum": 1,
                    "condition": {"op": "ALL", "rules": [
                        {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "BF", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "LU", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "DI", "period": "DAY"},
                    ]},
                },
            },
            "activities": [
                {"activity_code": "STEPS", "activity_name": "10k Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 10000, "target_unit": "steps", "aggregation": "MAX", "is_required": True, "is_active": True, "sort_order": 0},
                {"activity_code": "BF", "activity_name": "Breakfast", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "breakfast"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": True, "is_active": True, "sort_order": 1},
                {"activity_code": "LU", "activity_name": "Lunch", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "lunch"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": True, "is_active": True, "sort_order": 2},
                {"activity_code": "DI", "activity_name": "Dinner", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "dinner"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": True, "is_active": True, "sort_order": 3},
            ],
            "rewards": [
                {"reward_code": "JOIN_BONUS", "reward_name": "Join Bonus", "silver_amount": 25, "xp_amount": 10, "trigger_type": "JOIN", "evaluation_period": "CHALLENGE", "frequency": "ONCE_PER_CYCLE"},
                {"reward_code": "MEAL_T1", "reward_name": "Any 1 Meal", "silver_amount": 50, "trigger_type": "PARTIAL_ACTIVITY", "evaluation_period": "DAY", "frequency": "DAILY", "stacking_mode": "HIGHEST_ONLY", "reward_group": "MEAL_TIER", "tier_order": 1, "reward_rule": {"op": "ANY", "rules": [{"op": "ACTIVITY", "activity_code": "BF", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "LU", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "DI", "period": "DAY"}]}},
                {"reward_code": "MEAL_T2", "reward_name": "Any 2 Meals", "gold_amount": 1, "trigger_type": "PARTIAL_ACTIVITY", "evaluation_period": "DAY", "frequency": "DAILY", "stacking_mode": "HIGHEST_ONLY", "reward_group": "MEAL_TIER", "tier_order": 2, "reward_rule": {"op": "AT_LEAST", "minimum": 2, "rules": [{"op": "ACTIVITY", "activity_code": "BF", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "LU", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "DI", "period": "DAY"}]}},
                {"reward_code": "MEAL_T3", "reward_name": "All 3 Meals", "gold_amount": 3, "trigger_type": "CUSTOM_RULE", "evaluation_period": "DAY", "frequency": "DAILY", "stacking_mode": "HIGHEST_ONLY", "reward_group": "MEAL_TIER", "tier_order": 3, "reward_rule": {"op": "ALL", "rules": [{"op": "ACTIVITY", "activity_code": "BF", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "LU", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "DI", "period": "DAY"}]}},
                {"reward_code": "STEPS_5K", "reward_name": "5k Steps Bonus", "xp_amount": 20, "trigger_type": "PARTIAL_ACTIVITY", "evaluation_period": "DAY", "frequency": "DAILY", "stacking_mode": "STACKABLE", "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "DAY", "target_value": 5000}},
                {"reward_code": "PER_BF", "reward_name": "Per Breakfast", "xp_amount": 5, "trigger_type": "PARTIAL_ACTIVITY", "evaluation_period": "EVENT", "frequency": "PER_EVENT", "stacking_mode": "STACKABLE", "reward_rule": {"op": "PER_ACTIVITY", "activity_code": "BF", "target_value": 1}},
            ],
        }
        self._as_admin()
        rc = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(rc.status_code, 201, rc.text)
        cid = rc.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        # Admin reward config inspection + max issuance
        spg = int(get_active_currency_config()["silver_per_gold"])
        adm_rw = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/rewards")
        self.assertEqual(adm_rw.status_code, 200)
        self.assertTrue(adm_rw.json()["is_reward_enabled"])
        self.assertEqual(adm_rw.json()["estimated_max_issuance"]["max_silver"], 25 + (3 * spg) * 3)

        now_ist = datetime.now(IST) + timedelta(seconds=1)
        now_utc = now_ist.astimezone(timezone.utc)
        with patch.object(oca_svc, "current_utc_now", return_value=now_utc):
            self._as_user()
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            # Join bonus granted: 25 Silver, 10 XP
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], 25)
            self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 10)

            # 5,000 steps (below 10k challenge target) -> daily challenge incomplete, yet 5k XP reward granted!
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": now_ist.date().isoformat(), "steps": 5000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": now_ist.isoformat(),
            })
            self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 30)  # 10 + 20

            # Log Breakfast -> Tier 1 (50 Silver) + PER_BF (5 XP)
            bf_id = str(uuid.uuid4())
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, source, created_at) VALUES (%s::uuid, %s::uuid, %s, 'breakfast', 'Oats', 'manual', %s)",
                            (bf_id, self.user_id, now_ist.date(), now_utc),
                        )
            finally:
                conn.close()
            oca_svc.reconcile_nutrition_diary_challenges(user_id=self.user_id, target_date=now_ist.date())
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], 75)  # 25 + 50
            self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 35)  # 30 + 5

            # Log Lunch -> Tier 2 (1 Gold = spg Silver total for MEAL_TIER -> +(spg-50) differential!)
            lu_id = str(uuid.uuid4())
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, source, created_at) VALUES (%s::uuid, %s::uuid, %s, 'lunch', 'Dal', 'manual', %s)",
                            (lu_id, self.user_id, now_ist.date(), now_utc),
                        )
            finally:
                conn.close()
            oca_svc.reconcile_nutrition_diary_challenges(user_id=self.user_id, target_date=now_ist.date())
            expected_after_t2 = 25 + spg
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_after_t2)

            # User reward APIs
            urw = self.client.get(f"/api/challenges-v2/official/{cid}/rewards")
            self.assertEqual(urw.status_code, 200)
            self.assertEqual(urw.json()["total_earned_silver"], expected_after_t2)
            self.assertEqual(urw.json()["total_earned_xp"], 35)

            usum = self.client.get("/api/challenges-v2/official/rewards/summary")
            self.assertEqual(usum.status_code, 200)
            self.assertEqual(usum.json()["net_silver"], expected_after_t2)

            # Reverse Lunch -> MEAL_T2 claim reversed (-50 Silver)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute("DELETE FROM public.nutrition_diary WHERE id = %s::uuid", (lu_id,))
            finally:
                conn.close()
            oca_svc.reconcile_nutrition_diary_challenges(user_id=self.user_id, target_date=now_ist.date())
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], 75)
            self.assertTrue(reconcile_wallet(self.user_id)["is_balanced"])
