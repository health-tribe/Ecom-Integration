"""Focused tests for UCGE Phase 6 — Universal Streak Freeze & Repair Engine."""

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
from services.wallet_service import credit_wallet, get_active_currency_config, get_wallet_balance, reconcile_wallet
from workers.official_challenge_lifecycle_worker import reconcile_official_challenge_lifecycles

IST = ZoneInfo("Asia/Kolkata")


class TestUCGEPhase6StreakFreeze(unittest.TestCase):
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
                    for uid, label in ((cls.admin_id, "F Admin"), (cls.user_id, "F User")):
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
                        cur.execute("DELETE FROM public.challenge_streak_recoveries WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))
                    cur.execute("DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def _as_user(self):
        app.dependency_overrides[get_current_user] = lambda: self.user_id
        app.dependency_overrides[activity_routes.get_current_user] = lambda: self.user_id

    def test_01_auto_freeze_milestone_grant_and_open_window_protection(self):
        # 5-day streak challenge with terminates_on_miss=True, initial_free_freezes=1,
        # auto_consume_freeze=True, milestone grant at 1-day streak, qualifies_for_milestones=False
        payload = {
            "title": "Auto-Freeze Streak",
            "duration_days": 5,
            "completion_mode": "STREAK",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "required_streak_days": 5,
                "terminates_on_miss": True,
                "streak_recovery": {
                    "enabled": True,
                    "initial_free_freezes": 1,
                    "max_freeze_inventory": 3,
                    "milestone_freeze_grants": [{"streak_days": 1, "grant_count": 1}],
                    "auto_consume_freeze": True,
                    "recovery_days": 3,
                    "qualifies_for_milestones": False,
                    "qualifies_for_completion": True,
                },
            },
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 5000, "target_unit": "steps", "aggregation": "MAX"},
            ],
            "rewards": [
                {"reward_code": "M_3D", "reward_name": "3d Milestone", "silver_amount": 50, "trigger_type": "CONSECUTIVE_DAYS", "trigger_value": 3},
            ],
        }
        self._as_admin()
        r = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(r.status_code, 201, r.text)
        cid = r.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        d1 = datetime.now(IST) + timedelta(seconds=1)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user()
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            sp = self.client.get(f"/api/challenges-v2/official/{cid}/streak-protection").json()
            self.assertEqual(sp["free_frz_count"], 1)

            # Complete Day 1 -> triggers 1-day milestone freeze grant (+1 => 2 free freezes)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 5000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d1.isoformat(),
            })
            sp2 = self.client.get(f"/api/challenges-v2/official/{cid}/streak-protection").json()
            self.assertEqual(sp2["free_frz_count"], 2)

        # Skip Day 2, sync Day 3 -> auto_consume_freeze protects Day 2 without terminating!
        d3 = d1 + timedelta(days=2)
        with patch.object(oca_svc, "current_utc_now", return_value=d3.astimezone(timezone.utc)):
            self._as_user()
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d3.date().isoformat(), "steps": 5000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d3.isoformat(),
            })
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["enrollment_status"], "ACTIVE")
            self.assertEqual(prog["current_streak"], 2)  # Day 1 + Day 3 bridged over Day 2
            self.assertEqual(prog["streak_protection"]["free_frz_count"], 1)
            self.assertEqual(prog["streak_protection"]["strk_frz_count"], 1)
            # Protected streak does NOT qualify for M_3D milestone (qualifies_for_milestones=False)
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], 0)

    def test_02_paid_repair_preview_insufficient_balance_idempotency_and_delayed_refund(self):
        payload = {
            "title": "Paid Coin Repair",
            "duration_days": 4,
            "completion_mode": "STREAK",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "required_streak_days": 4,
                "streak_recovery": {
                    "enabled": True,
                    "initial_free_freezes": 0,
                    "auto_consume_freeze": False,
                    "allow_free_freeze": False,
                    "allow_coin_repair": True,
                    "repair_cost_silver": 50,
                    "recovery_days": 3,
                    "max_recoveries_per_challenge": 1,
                },
            },
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 4000, "target_unit": "steps", "aggregation": "MAX"},
            ],
        }
        self._as_admin()
        r = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(r.status_code, 201, r.text)
        cid = r.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        d1 = datetime.now(IST) + timedelta(minutes=5)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user()
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 4000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d1.isoformat(),
            })

        # Day 3: Day 2 missed -> preview shows 50 Silver cost; repair fails with 0 balance
        d2 = d1 + timedelta(days=1)
        d3 = d1 + timedelta(days=2)
        with patch.object(oca_svc, "current_utc_now", return_value=d3.astimezone(timezone.utc)):
            self._as_user()
            prev = self.client.get(f"/api/challenges-v2/official/{cid}/streak-protection/preview", params={"missed_date": d2.date().isoformat()})
            self.assertEqual(prev.status_code, 200)
            self.assertEqual(prev.json()["cost_silver"], 50)

            bad_rep = self.client.post(f"/api/challenges-v2/official/{cid}/streak-protection/repair", json={"missed_date": d2.date().isoformat(), "recovery_method": "COINS"})
            self.assertEqual(bad_rep.status_code, 400)

            # Credit 1 Gold (spg Silver) -> repair Day 2 (-50 Silver -> spg-50 Silver left)
            spg = int(get_active_currency_config()["silver_per_gold"])
            credit_wallet(user_id=self.user_id, gold_amount=1, source_type="TEST_SEED", idempotency_key="p6-seed-1")
            ok_rep = self.client.post(f"/api/challenges-v2/official/{cid}/streak-protection/repair", json={"missed_date": d2.date().isoformat(), "recovery_method": "COINS"})
            self.assertEqual(ok_rep.status_code, 200, ok_rep.text)
            self.assertTrue(ok_rep.json()["applied"])
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], spg - 50)

            # Idempotent retry does not double-spend
            dup_rep = self.client.post(f"/api/challenges-v2/official/{cid}/streak-protection/repair", json={"missed_date": d2.date().isoformat(), "recovery_method": "COINS"})
            self.assertEqual(dup_rep.status_code, 200)
            self.assertTrue(dup_rep.json()["duplicate"])
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], spg - 50)

            # Delayed valid step sync for Day 2 -> refunds the 50 Silver!
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d2.date().isoformat(), "steps": 4500, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": (d2 + timedelta(minutes=1)).isoformat(),
            })
            self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], spg)
            self.assertTrue(reconcile_wallet(self.user_id)["is_balanced"])
            hist = self.client.get(f"/api/challenges-v2/official/{cid}/streak-protection/history").json()
            self.assertEqual(hist["history"][0]["status"], "REFUNDED")
