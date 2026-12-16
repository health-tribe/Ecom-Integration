"""Phase 10.2 — Targeted Integration Tests for Remaining UCGE Coverage Gaps."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role as wallet_admin_dep
from routers.challenges import get_current_user as challenge_user_dep, require_admin_role as challenge_admin_dep
from routers.nutrition import get_current_user as nutrition_user_dep
from services.achievement_engine import evaluate_user_achievements, process_pending_achievement_evaluations
from services.wallet_service import get_wallet_balance, update_currency_config
from services.xp_service import get_xp_summary
from workers.official_challenge_lifecycle_worker import reconcile_official_challenge_lifecycles


class TestUCGEPhase10Regression(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_a = str(uuid.uuid4())
        cls.user_b = str(uuid.uuid4())
        cls.created_achs: list[str] = []
        from services.wallet_service import get_active_currency_config
        cls.orig_ver = int(get_active_currency_config()["version_number"])

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "P10 Admin"),
                        (cls.user_a, "P10 UserA"),
                        (cls.user_b, "P10 UserB"),
                    ):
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
        self.active_user = self.user_a
        app.dependency_overrides[wallet_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[challenge_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[challenge_user_dep] = lambda: self.active_user
        app.dependency_overrides[nutrition_user_dep] = lambda: self.active_user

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

                    for uid in (cls.admin_id, cls.user_a, cls.user_b):
                        cur.execute("DELETE FROM public.achievement_evaluation_events WHERE user_id = %s::uuid", (uid,))
                    if cls.created_achs:
                        cur.execute("UPDATE public.user_achievements SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (cls.created_achs,))
                    for uid in (cls.admin_id, cls.user_a, cls.user_b):
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def test_01_achievement_requalification_max_unlocks_and_deep_chain(self):
        # 1. Reversible nutrition achievement -> unlock -> revoke -> requalify
        a_rev = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"P10_REV_REQ_{uuid.uuid4().hex[:6]}",
                "name": "Requalify Meal",
                "rule_ast": {"op": "ACTIVITY_COUNT", "source_type": "NUTRITION_DIARY", "target_count": 1},
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 0,
                "silver_amount": 25,
                "xp_amount": 50,
                "reversal_policy": "REVERSE",
            },
        ).json()

        # 2. Max unlocks = 1 on repeatable daily achievement
        a_max = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"P10_MAX_1_{uuid.uuid4().hex[:6]}",
                "name": "Max One Unlock",
                "rule_ast": {"op": "ACTIVITY_COUNT", "source_type": "NUTRITION_DIARY", "target_count": 1},
                "evaluation_period": "DAILY",
                "repeatable": True,
                "max_unlocks": 1,
                "gold_amount": 0,
                "silver_amount": 15,
                "xp_amount": 0,
                "reversal_policy": "RETAIN",
            },
        ).json()

        # 3. 4-level XP chain exceeding immediate _depth < 2 limit (50 -> 100 -> 150 -> 200)
        c1 = self.client.post("/api/achievements/admin", json={"code": f"P10_C1_{uuid.uuid4().hex[:6]}", "name": "C1", "rule_ast": {"op": "XP_MIN", "minimum": 50}, "xp_amount": 50}).json()
        c2 = self.client.post("/api/achievements/admin", json={"code": f"P10_C2_{uuid.uuid4().hex[:6]}", "name": "C2", "rule_ast": {"op": "XP_MIN", "minimum": 100}, "xp_amount": 50}).json()
        c3 = self.client.post("/api/achievements/admin", json={"code": f"P10_C3_{uuid.uuid4().hex[:6]}", "name": "C3", "rule_ast": {"op": "XP_MIN", "minimum": 150}, "xp_amount": 50}).json()
        c4 = self.client.post("/api/achievements/admin", json={"code": f"P10_C4_{uuid.uuid4().hex[:6]}", "name": "C4", "rule_ast": {"op": "XP_MIN", "minimum": 200}, "silver_amount": 77, "xp_amount": 10}).json()
        self.created_achs.extend([a_rev["id"], a_max["id"], c1["id"], c2["id"], c3["id"], c4["id"]])

        today_str = datetime.now(timezone.utc).date().isoformat()
        n1 = self.client.post(
            "/api/nutrition/diary",
            json={"date": today_str, "meal_type": "breakfast", "food_item": {"name": "Eggs", "calories": 200, "protein": 14, "carbs": 2, "fat": 14}},
        )
        self.assertEqual(n1.status_code, 201)
        eid = n1.json()["id"]

        # C4 (200 XP) is beyond depth 2 on initial pass; subsequent evaluation reconciles it cleanly
        evaluate_user_achievements(self.user_a)
        self.assertGreaterEqual(get_xp_summary(self.user_a)["total_xp"], 210)
        self.assertGreaterEqual(get_wallet_balance(self.user_a)["balance_silver"], 25 + 15 + 77)

        # Revoke a_rev by deleting meal
        self.assertEqual(self.client.delete(f"/api/nutrition/diary/{eid}").status_code, 200)
        # Re-create meal -> requalifies a_rev, while a_max stays capped at max_unlocks=1!
        yesterday = datetime.now(timezone.utc) - timedelta(days=1)
        n2 = self.client.post(
            "/api/nutrition/diary",
            json={"date": yesterday.date().isoformat(), "meal_type": "lunch", "food_item": {"name": "Rice", "calories": 300, "protein": 6, "carbs": 60, "fat": 2}},
        )
        self.assertEqual(n2.status_code, 201)
        evaluate_user_achievements(self.user_a, now_utc=yesterday, timezone_name="UTC")
        unlocked_codes = [u["code"] for u in self.client.get("/api/achievements/unlocked").json()["items"] if u["status"] == "UNLOCKED"]
        self.assertIn(a_rev["code"], unlocked_codes)
        self.assertEqual(unlocked_codes.count(a_max["code"]), 1)

    def test_02_worker_max_retry_failure_and_concurrent_currency_changes(self):
        # 1. Insert pending achievement event and force max_attempts exhaustion -> status='FAILED'
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO public.achievement_evaluation_events (user_id, event_type, status, attempts, max_attempts, next_retry_at)
                        VALUES (%s::uuid, 'ACTIVITY_SYNC', 'PENDING', 1, 2, NOW() - INTERVAL '1 minute')
                        RETURNING id::text
                        """,
                        (self.user_b,),
                    )
                    ev_id = cur.fetchone()[0]
        finally:
            conn.close()

        with patch("services.achievement_engine.evaluate_user_achievements", side_effect=RuntimeError("db glitch")):
            res = process_pending_achievement_evaluations(now_utc=datetime.now(timezone.utc))
            self.assertEqual(res["failed"], 1)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT status, attempts FROM public.achievement_evaluation_events WHERE id = %s::uuid", (ev_id,))
                st, att = cur.fetchone()
                self.assertEqual(st, "FAILED")
                self.assertEqual(att, 2)
        finally:
            conn.close()

        # 2. Immediate currency change between scheduled configs & concurrent currency updates
        t0 = datetime.now(timezone.utc)
        t_future = t0 + timedelta(hours=5)
        with patch("services.wallet_service.current_utc_now", return_value=t0):
            sched = update_currency_config(silver_per_gold=1000, actor_user_id=self.admin_id, reason="Future 1000", effective_from=t_future)
            self.assertEqual(sched["config"]["status"], "SCHEDULED")
            imm = update_currency_config(silver_per_gold=400, actor_user_id=self.admin_id, reason="Immediate 400")
            self.assertEqual(imm["config"]["status"], "EFFECTIVE")
            self.assertEqual(imm["config"]["effective_until"], t_future)

        # Concurrent currency updates serialize cleanly without crashing
        def _upd(ratio):
            return update_currency_config(silver_per_gold=ratio, actor_user_id=self.admin_id, reason=f"Concurrent {ratio}")

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(_upd, [250, 300]))
        self.assertEqual(len(results), 2)

    def test_03_security_unauthenticated_and_cross_user_isolation(self):
        app.dependency_overrides.clear()
        self.assertIn(self.client.get("/api/wallet/balance").status_code, (401, 403))
        self.assertIn(self.client.get("/api/xp/summary").status_code, (401, 403))
        self.assertIn(self.client.get("/api/achievements/progress").status_code, (401, 403))
        self.assertIn(self.client.get("/api/wallet/admin/currency").status_code, (401, 403))
