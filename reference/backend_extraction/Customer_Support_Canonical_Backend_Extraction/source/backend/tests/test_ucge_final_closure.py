"""Focused tests for UCGE Final Backend Closure:
Task 1: Automatic Achievement Evaluation & Retry Recovery
Task 2: Scheduled Currency Activation & Protection
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.activity import get_current_user as activity_user_dep
from routers.admin import require_admin_role as wallet_admin_dep
from routers.challenges import get_current_user as challenge_user_dep, require_admin_role as challenge_admin_dep
from routers.nutrition import get_current_user as nutrition_user_dep
from services.achievement_engine import evaluate_user_achievements, process_pending_achievement_evaluations
from services.wallet_service import credit_wallet, get_wallet_balance, list_wallet_transactions, update_currency_config
from services.xp_service import get_xp_summary


class TestUCGEFinalClosure(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.created_achs: list[str] = []
        cls.created_challenges: list[str] = []
        from services.wallet_service import get_active_currency_config
        cls.orig_ver = int(get_active_currency_config()["version_number"])

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in ((cls.admin_id, "Closure Admin"), (cls.user_id, "Closure User")):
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

    def setUp(self):
        app.dependency_overrides[wallet_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[challenge_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[challenge_user_dep] = lambda: self.user_id
        app.dependency_overrides[activity_user_dep] = lambda: self.user_id
        app.dependency_overrides[nutrition_user_dep] = lambda: self.user_id

    def tearDown(self):
        app.dependency_overrides.clear()

    @classmethod
    def tearDownClass(cls):
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("UPDATE public.currency_configurations SET is_active = FALSE, status = 'HISTORICAL' WHERE version_number != %s", (cls.orig_ver,))
                    cur.execute("UPDATE public.currency_configurations SET is_active = TRUE, status = 'EFFECTIVE', effective_until = NULL WHERE version_number = %s", (cls.orig_ver,))
                    cur.execute("DELETE FROM public.currency_configuration_audit_log WHERE actor_user_id = %s::uuid", (cls.admin_id,))

                    cur.execute("DELETE FROM public.achievement_evaluation_events WHERE user_id = %s::uuid", (cls.user_id,))
                    if cls.created_achs:
                        cur.execute("UPDATE public.user_achievements SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (cls.created_achs,))
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                    for uid in (cls.admin_id, cls.user_id):
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = %s::uuid", (uid,))
                    if cls.created_challenges:
                        cur.execute("DELETE FROM public.admin_challenge_audit_log WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))
                    for uid in (cls.admin_id, cls.user_id):
                        cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def test_01_automatic_achievements_chains_concurrency_reversal_and_retry(self):
        # 1. Create Step achievement (awards 1 Gold + 25 Silver + 120 XP) + XP-chain achievement (XP_MIN 100 -> 50 Silver)
        a_step = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"AUTO_STEPS_{uuid.uuid4().hex[:6]}",
                "name": "Auto Step Walker",
                "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "STEP_COUNT", "target_value": 3000},
                "evaluation_period": "DAILY",
                "repeatable": True,
                "gold_amount": 1,
                "silver_amount": 25,
                "xp_amount": 120,
                "reversal_policy": "RETAIN",
            },
        ).json()
        a_xp = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"AUTO_XP_CHAIN_{uuid.uuid4().hex[:6]}",
                "name": "XP Chain Unlocker",
                "rule_ast": {"op": "XP_MIN", "minimum": 100},
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 0,
                "silver_amount": 50,
                "xp_amount": 10,
                "reversal_policy": "RETAIN",
            },
        ).json()
        a_nut = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"AUTO_NUT_{uuid.uuid4().hex[:6]}",
                "name": "Meal Logger",
                "rule_ast": {"op": "ACTIVITY_COUNT", "source_type": "NUTRITION_DIARY", "target_count": 1},
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 0,
                "silver_amount": 30,
                "xp_amount": 20,
                "reversal_policy": "REVERSE",
            },
        ).json()
        self.created_achs.extend([a_step["id"], a_xp["id"], a_nut["id"]])

        # 2. GET /api/achievements/progress is strictly read-only
        prog0 = self.client.get("/api/achievements/progress")
        self.assertEqual(prog0.status_code, 200)
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], 0)

        # 3. Sync steps -> automatically unlocks a_step AND triggers bounded XP chain to unlock a_xp!
        now_iso = datetime.now(timezone.utc).isoformat()
        today_str = datetime.now(timezone.utc).date().isoformat()
        s_res = self.client.post(
            "/api/v1/activity/steps/sync",
            json={"date": today_str, "steps": 3500, "source": "APPLE_HEALTHKIT", "timezone": "UTC", "recorded_at": now_iso},
        )
        self.assertEqual(s_res.status_code, 200, s_res.text)
        # 125 (step) + 50 (xp chain) = 175 Silver; 120 + 10 = 130 XP
        from services.wallet_service import get_active_currency_config
        spg = int(get_active_currency_config()["silver_per_gold"])
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], spg + 75)
        self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 130)

        # 4. Repeated step sync & concurrent evaluation do NOT duplicate rewards
        self.assertEqual(
            self.client.post(
                "/api/v1/activity/steps/sync",
                json={"date": today_str, "steps": 4000, "source": "APPLE_HEALTHKIT", "timezone": "UTC", "recorded_at": datetime.now(timezone.utc).isoformat()},
            ).status_code,
            200,
        )
        with ThreadPoolExecutor(max_workers=3) as pool:
            list(pool.map(lambda _: evaluate_user_achievements(self.user_id), range(3)))
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], spg + 75)

        # 5. Repeatable DAILY boundary: yesterday's step record unlocks a_step a second time (+(spg+25) Silver)
        from repositories.activity import upsert_user_daily_steps
        yesterday = datetime.now(timezone.utc) - timedelta(days=1)
        upsert_user_daily_steps(
            user_id=self.user_id,
            activity_date=yesterday.date(),
            steps=3500,
            source="APPLE_HEALTHKIT",
            timezone_name="UTC",
            recorded_at=yesterday,
        )
        ev_yest = evaluate_user_achievements(self.user_id, now_utc=yesterday, timezone_name="UTC")
        self.assertTrue(any(u["code"] == a_step["code"] for u in ev_yest["unlocked_now"]))
        expected_two_days = 2 * spg + 100
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_two_days)

        # 6. Nutrition diary create -> auto unlock (+30 Silver, +20 XP), then delete -> auto revoke & reverse!
        n_res = self.client.post(
            "/api/nutrition/diary",
            json={
                "date": today_str,
                "meal_type": "lunch",
                "food_item": {"name": "Oats", "calories": 350, "protein": 12, "carbs": 50, "fat": 8},
            },
        )
        self.assertEqual(n_res.status_code, 201, n_res.text)
        entry_id = n_res.json()["id"]
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_two_days + 30)
        self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 270)

        d_res = self.client.delete(f"/api/nutrition/diary/{entry_id}")
        self.assertEqual(d_res.status_code, 200, d_res.text)
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_two_days)
        self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 250)

        # 7. Retry recovery after temporary evaluation failure
        a_retry = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"AUTO_RETRY_{uuid.uuid4().hex[:6]}",
                "name": "Retry Stepper",
                "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "STEP_COUNT", "target_value": 4500},
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 0,
                "silver_amount": 40,
                "xp_amount": 0,
                "reversal_policy": "RETAIN",
            },
        ).json()
        self.created_achs.append(a_retry["id"])

        with patch("services.achievement_engine.evaluate_user_achievements", side_effect=RuntimeError("transient failure")):
            s_fail = self.client.post(
                "/api/v1/activity/steps/sync",
                json={"date": today_str, "steps": 5000, "source": "APPLE_HEALTHKIT", "timezone": "UTC", "recorded_at": datetime.now(timezone.utc).isoformat()},
            )
            self.assertEqual(s_fail.status_code, 200)  # Ingestion remained reliable!
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_two_days)

        retry_res = process_pending_achievement_evaluations(now_utc=datetime.now(timezone.utc) + timedelta(minutes=2))
        self.assertGreaterEqual(retry_res["succeeded"], 1)
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], expected_two_days + 40)

    def test_02_scheduled_currency_activation_boundaries_and_protection(self):
        t0 = datetime.now(timezone.utc) + timedelta(minutes=1)
        with patch("services.wallet_service.current_utc_now", return_value=t0):
            update_currency_config(silver_per_gold=500, actor_user_id=self.admin_id, reason="Immediate 500:1")

            t_2h = t0 + timedelta(hours=2)
            t_4h = t0 + timedelta(hours=4)
            r1000 = update_currency_config(
                silver_per_gold=1000, actor_user_id=self.admin_id,
                reason="Scheduled 1000:1", effective_from=t_2h,
            )
            self.assertEqual(r1000["config"]["status"], "SCHEDULED")
            self.assertFalse(r1000["config"]["is_active"])

            update_currency_config(
                silver_per_gold=2000, actor_user_id=self.admin_id,
                reason="Scheduled 2000:1", effective_from=t_4h,
            )
            with self.assertRaisesRegex(ValueError, "already exists"):
                update_currency_config(
                    silver_per_gold=1500, actor_user_id=self.admin_id,
                    reason="Conflict", effective_from=t_2h,
                )

            # Create published challenge under 500:1 (1 Gold = 500 Silver)
            c_res = self.client.post(
                "/api/challenges-v2/admin/instances",
                json={
                    "title": "Scheduled Currency Pinned Challenge",
                    "duration_days": 3,
                    "completion_mode": "TOTAL_DAYS",
                    "timezone": "UTC",
                    "activity_reversal_policy": "RETAIN",
                    "rules": {"schema_version": 1, "minimum_completed_days": 1},
                    "activities": [
                        {"activity_code": "STEPS", "activity_name": "Steps", "source_type": "STEP_COUNT", "target_value": 1000, "target_unit": "steps", "aggregation": "SUM", "is_required": True, "is_active": True}
                    ],
                    "rewards": [
                        {"reward_code": "JOIN_1G", "reward_name": "Join 1G", "trigger_type": "JOIN", "gold_amount": 1, "silver_amount": 0, "xp_amount": 5}
                    ],
                },
            )
            cid = c_res.json()["challenge_id"]
            self.created_challenges.append(cid)
            self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        # 3. At t0 + 1h (before t_2h): 500:1 is STILL effective, overview distinguishes effective vs scheduled
        with patch("services.wallet_service.current_utc_now", return_value=t0 + timedelta(hours=1)):
            ov = self.client.get("/api/wallet/admin/currency").json()
            self.assertEqual(ov["effective"]["silver_per_gold"], 500)
            self.assertEqual(len(ov["scheduled"]), 2)
            schema1 = self.client.get("/api/challenges-v2/admin/config-schema").json()
            self.assertEqual(schema1["currency"]["silver_per_gold"], 500)
            credit_wallet(user_id=self.user_id, gold_amount=1, silver_amount=0, source_type="ADMIN_GRANT", source_reference="t1", idempotency_key=f"c-t1-{uuid.uuid4()}", description="At 500:1")

        # 4. At t0 + 2h (at activation boundary): 1000:1 becomes effective automatically!
        with patch("services.wallet_service.current_utc_now", return_value=t_2h):
            schema2 = self.client.get("/api/challenges-v2/admin/config-schema").json()
            self.assertEqual(schema2["currency"]["silver_per_gold"], 1000)
            credit_wallet(user_id=self.user_id, gold_amount=1, silver_amount=0, source_type="ADMIN_GRANT", source_reference="t2", idempotency_key=f"c-t2-{uuid.uuid4()}", description="At 1000:1")

        # 5. At t0 + 5h (past t_4h): 2000:1 becomes effective automatically!
        with patch("services.wallet_service.current_utc_now", return_value=t0 + timedelta(hours=5)):
            self.assertEqual(get_wallet_balance(self.user_id)["silver_per_gold"], 2000)
            # Historical transactions preserve 500:1 and 1000:1
            txs = list_wallet_transactions(self.user_id)["items"]
            ratios = [t["silver_per_gold"] for t in txs[:2]]
            self.assertEqual(ratios, [1000, 500])
            # Published challenge still awards pinned 500 Silver on join!
            bal_before_join = get_wallet_balance(self.user_id)["balance_silver"]
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], bal_before_join + 500)
