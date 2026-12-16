"""Focused tests for UCGE Phase 8 — Universal Leaderboards & Achievements Engine."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
import unittest
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.challenges import get_current_user, require_admin_role
from services.wallet_service import get_active_currency_config, get_wallet_balance
from services.xp_service import credit_xp, get_xp_summary


class TestUCGEPhase8LeaderboardsAchievements(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_1 = str(uuid.uuid4())
        cls.user_2 = str(uuid.uuid4())
        cls.user_3 = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_lbs: list[str] = []
        cls.created_achs: list[str] = []

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "P8 Admin"),
                        (cls.user_1, "P8 User1"),
                        (cls.user_2, "P8 User2"),
                        (cls.user_3, "P8 User3"),
                    ):
                        cur.execute(
                            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local"),
                        )
                        cur.execute(
                            "INSERT INTO public.profiles (id, email, full_name, username) VALUES (%s::uuid, %s, %s, %s) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local", label, label.lower().replace(" ", "_")),
                        )
        finally:
            conn.close()

    def setUp(self):
        self.active_user = self.admin_id
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id
        app.dependency_overrides[get_current_user] = lambda: self.active_user

    def tearDown(self):
        app.dependency_overrides.clear()

    @classmethod
    def tearDownClass(cls):
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    if cls.created_achs:
                        cur.execute("UPDATE public.user_achievements SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (cls.created_achs,))
                    if cls.created_lbs:
                        cur.execute("DELETE FROM public.leaderboard_definitions WHERE id = ANY(%s::uuid[])", (cls.created_lbs,))
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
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
                    for uid in (cls.admin_id, cls.user_1, cls.user_2, cls.user_3):
                        cur.execute("DELETE FROM public.user_leaderboard_preferences WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def test_01_leaderboards_ranking_ties_privacy_and_periods(self):
        # 1. Admin auth enforcement
        app.dependency_overrides.pop(require_admin_role, None)
        unauth = self.client.get("/api/leaderboards/admin")
        self.assertIn(unauth.status_code, (401, 403))
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

        # 2. Seed XP for user_1 (tie-breaker higher), user_2, user_3
        now = datetime.now(timezone.utc)
        credit_xp(user_id=self.user_1, xp_amount=300, source_type="ADMIN_BONUS", source_reference="p8-1", idempotency_key=f"p8-xp-1-{uuid.uuid4()}", description="P8 seed")
        credit_xp(user_id=self.user_2, xp_amount=100, source_type="ADMIN_BONUS", source_reference="p8-2", idempotency_key=f"p8-xp-2-{uuid.uuid4()}", description="P8 seed")
        credit_xp(user_id=self.user_3, xp_amount=50, source_type="ADMIN_BONUS", source_reference="p8-3", idempotency_key=f"p8-xp-3-{uuid.uuid4()}", description="P8 seed")

        # 3. Create challenge + participants + activity logs (user_1 and user_2 tie at 5000 steps; user_3 has 8000)
        c_res = self.client.post(
            "/api/challenges-v2/admin/instances",
            json={
                "title": "Phase 8 LB Challenge",
                "duration_days": 5,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "UTC",
                "activity_reversal_policy": "REVERSE",
                "rules": {"schema_version": 1, "minimum_completed_days": 1},
                "activities": [
                    {
                        "activity_code": "STEPS",
                        "activity_name": "Steps",
                        "source_type": "STEP_COUNT",
                        "target_value": 5000,
                        "target_unit": "steps",
                        "aggregation": "SUM",
                        "is_required": True,
                        "is_active": True,
                    }
                ],
                "rewards": [],
            },
        )
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        for uid in (self.user_1, self.user_2, self.user_3):
            self.active_user = uid
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("SELECT id::text, config_version_id::text FROM public.challenge_activities WHERE challenge_id = %s::uuid", (cid,))
                    act_id, cv_id = cur.fetchone()
                    for uid, val, ts in (
                        (self.user_1, 5000, now),
                        (self.user_2, 5000, now),
                        (self.user_3, 8000, now - timedelta(days=2)),
                    ):
                        cur.execute(
                            "SELECT id::text FROM public.challenge_participants WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (cid, uid),
                        )
                        pid = cur.fetchone()[0]
                        cur.execute(
                            """
                            INSERT INTO public.challenge_activity_logs (
                                participant_id, challenge_id, config_version_id, activity_id,
                                activity_date, event_at, source_type, source_reference_id,
                                completed_value, status
                            )
                            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, 'STEP_COUNT', %s, %s, 'COMPLETED')
                            """,
                            (pid, cid, cv_id, act_id, ts.date(), ts, str(uuid.uuid4()), val),
                        )
        finally:
            conn.close()

        # 4. Create DAILY and LIFETIME challenge leaderboards (tie_breaker=XP)
        lb_daily = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"P8_DAILY_{uuid.uuid4().hex[:6]}",
                "name": "Daily Steps LB",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "STEPS",
                "period_type": "DAILY",
                "tie_breaker": "XP",
            },
        )
        self.assertEqual(lb_daily.status_code, 201, lb_daily.text)
        lb_daily_id = lb_daily.json()["id"]
        self.created_lbs.append(lb_daily_id)

        lb_life = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"P8_LIFE_{uuid.uuid4().hex[:6]}",
                "name": "Lifetime Steps LB",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "STEPS",
                "period_type": "LIFETIME",
                "tie_breaker": "XP",
            },
        )
        self.assertEqual(lb_life.status_code, 201, lb_life.text)
        lb_life_id = lb_life.json()["id"]
        self.created_lbs.append(lb_life_id)

        # 5. Privacy preferences: user_2 ANONYMOUS, user_3 HIDDEN on lifetime
        self.active_user = self.user_2
        self.assertEqual(
            self.client.put("/api/leaderboards/preferences", json={"is_opted_in": True, "display_mode": "ANONYMOUS"}).status_code,
            200,
        )

        # DAILY should exclude user_3 (logged 2 days ago) and tie user_1 & user_2 at rank 1 (user_1 first via XP tie-breaker)
        self.active_user = self.user_1
        r_daily = self.client.get(f"/api/leaderboards/{lb_daily_id}/rankings")
        self.assertEqual(r_daily.status_code, 200, r_daily.text)
        entries_d = r_daily.json()["entries"]
        self.assertEqual(len(entries_d), 2)
        self.assertEqual(entries_d[0]["user_id"], self.user_1)
        self.assertEqual(entries_d[0]["rank"], 1)
        self.assertEqual(entries_d[1]["rank"], 1)
        self.assertTrue(entries_d[1]["is_anonymous"])
        self.assertIsNone(entries_d[1]["user_id"])
        self.assertNotIn("email", entries_d[0])

        # LIFETIME includes user_3 at #1 (8000), then user_1, user_2
        r_life = self.client.get(f"/api/leaderboards/{lb_life_id}/rankings")
        self.assertEqual(r_life.status_code, 200)
        self.assertEqual(r_life.json()["entries"][0]["user_id"], self.user_3)
        self.assertEqual(r_life.json()["my_entry"]["position"], 2)
        self.assertTrue(len(r_life.json()["nearby"]) >= 2)

        # Hide user_3 and verify exclusion
        self.active_user = self.user_3
        self.assertEqual(
            self.client.put("/api/leaderboards/preferences", json={"is_opted_in": True, "display_mode": "HIDDEN"}).status_code,
            200,
        )
        r_life_after = self.client.get(f"/api/leaderboards/{lb_life_id}/rankings")
        self.assertEqual(r_life_after.json()["total_participants"], 2)

        # Deactivate check
        self.assertEqual(self.client.post(f"/api/leaderboards/admin/{lb_daily_id}/deactivate").status_code, 200)
        self.assertEqual(self.client.get(f"/api/leaderboards/{lb_daily_id}/rankings").status_code, 404)

    def test_02_achievements_custom_rules_idempotency_rewards_and_reversal(self):
        # Create reversible achievement: >= 4000 STEP_COUNT AND XP_MIN 100 -> awards 1 Gold + 50 Silver + 40 XP
        ach_res = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"P8_STEP_HERO_{uuid.uuid4().hex[:6]}",
                "name": "Step Hero",
                "description": "Walk 4000 steps",
                "rule_ast": {
                    "op": "ALL",
                    "rules": [
                        {"op": "ACTIVITY_TARGET", "source_type": "STEP_COUNT", "target_value": 9000},
                        {"op": "XP_MIN", "minimum": 100},
                    ],
                },
                "evaluation_period": "LIFETIME",
                "repeatable": False,
                "gold_amount": 1,
                "silver_amount": 50,
                "xp_amount": 40,
                "reversal_policy": "REVERSE",
            },
        )
        self.assertEqual(ach_res.status_code, 201, ach_res.text)
        ach_id = ach_res.json()["id"]
        self.created_achs.append(ach_id)

        # Preview read-only check
        prev = self.client.post(
            f"/api/achievements/admin/{ach_id}/preview",
            json={"activity_totals": {"STEP_COUNT": 10000}, "total_xp": 150},
        )
        spg = int(get_active_currency_config()["silver_per_gold"])
        expected_award = spg + 50
        self.assertEqual(prev.status_code, 200)
        self.assertTrue(prev.json()["unlocked"])
        self.assertEqual(prev.json()["would_award_silver"], expected_award)

        # Seed user_1 with 150 XP and 5000 step log
        credit_xp(user_id=self.user_1, xp_amount=150, source_type="ADMIN_BONUS", source_reference="p8-ach", idempotency_key=f"p8-ach-xp-{uuid.uuid4()}", description="P8 ach seed")
        c_res = self.client.post(
            "/api/challenges-v2/admin/instances",
            json={
                "title": "Phase 8 Ach Challenge",
                "duration_days": 3,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "UTC",
                "activity_reversal_policy": "REVERSE",
                "rules": {"schema_version": 1, "minimum_completed_days": 1},
                "activities": [
                    {
                        "activity_code": "STEPS",
                        "activity_name": "Steps",
                        "source_type": "STEP_COUNT",
                        "target_value": 4000,
                        "target_unit": "steps",
                        "aggregation": "SUM",
                        "is_required": True,
                        "is_active": True,
                    }
                ],
                "rewards": [],
            },
        )
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.active_user = self.user_1
        self.client.post(f"/api/challenges-v2/official/{cid}/join")

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("SELECT id::text, config_version_id::text FROM public.challenge_activities WHERE challenge_id = %s::uuid", (cid,))
                    act_id, cv_id = cur.fetchone()
                    cur.execute(
                        "SELECT id::text FROM public.challenge_participants WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                        (cid, self.user_1),
                    )
                    pid = cur.fetchone()[0]
                    now_ts = datetime.now(timezone.utc)
                    cur.execute(
                        """
                        INSERT INTO public.challenge_activity_logs (
                            participant_id, challenge_id, config_version_id, activity_id,
                            activity_date, event_at, source_type, source_reference_id,
                            completed_value, status
                        )
                        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, 'STEP_COUNT', %s, 5000, 'COMPLETED')
                        """,
                        (pid, cid, cv_id, act_id, now_ts.date(), now_ts, str(uuid.uuid4())),
                    )
        finally:
            conn.close()

        before_silver = get_wallet_balance(self.user_1)["balance_silver"]
        before_xp = get_xp_summary(self.user_1)["total_xp"]

        # Evaluate twice -> idempotent unlock + single reward issuance
        ev1 = self.client.post("/api/achievements/evaluate")
        self.assertEqual(ev1.status_code, 200, ev1.text)
        self.assertEqual(len(ev1.json()["unlocked_now"]), 1)
        self.assertEqual(get_wallet_balance(self.user_1)["balance_silver"], before_silver + expected_award)
        self.assertEqual(get_xp_summary(self.user_1)["total_xp"], before_xp + 40)

        ev2 = self.client.post("/api/achievements/evaluate")
        self.assertEqual(ev2.status_code, 200)
        self.assertEqual(len(ev2.json()["unlocked_now"]), 0)
        self.assertEqual(get_wallet_balance(self.user_1)["balance_silver"], before_silver + expected_award)

        # Delete activity log -> re-evaluate -> achievement revoked & coins/XP reversed!
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = %s::uuid", (cid,))
        finally:
            conn.close()

        ev3 = self.client.post("/api/achievements/evaluate")
        self.assertEqual(ev3.status_code, 200)
        self.assertEqual(len(ev3.json()["revoked_now"]), 1)
        self.assertEqual(get_wallet_balance(self.user_1)["balance_silver"], before_silver)
        self.assertEqual(get_xp_summary(self.user_1)["total_xp"], before_xp)

        hist = self.client.get("/api/achievements/unlocked")
        self.assertEqual(hist.status_code, 200)
        self.assertEqual(hist.json()["items"][0]["status"], "REVOKED")

        analytics = self.client.get(f"/api/achievements/admin/{ach_id}/analytics")
        self.assertEqual(analytics.status_code, 200)
        self.assertEqual(analytics.json()["total_revoked"], 1)
