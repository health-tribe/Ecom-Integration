from __future__ import annotations

from contextlib import closing
from datetime import datetime, time, timedelta, timezone
import os
import unittest
from unittest.mock import patch
from uuid import uuid4
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from repositories.running import RunningSessionConflictError
import routers.activity as activity_router
import routers.admin as admin_router
import routers.challenges as challenges_router
import routers.nutrition as nutrition_router
import routers.running as running_router
from schemas.running import GPSPoint, RunningCompleteRequest
from services.activity_adapters import reconcile_running_session_challenges
import services.official_challenge_activity as oca_svc
from services.running_service import (
    complete_running_session,
    recover_pending_running_challenges,
    sync_running_session_to_challenges,
)
from services.wallet_service import credit_wallet, debit_wallet, get_wallet_balance
from services.xp_service import get_xp_summary
from workers.official_challenge_lifecycle_worker import run_lifecycle_worker_loop

IST = ZoneInfo("Asia/Kolkata")


def _gps_pts(t0: datetime, *, count: int = 4, step_seconds: int = 10, lat_step: float = 0.00045, lon_offset: float = 0.0) -> list[GPSPoint]:
    return [
        GPSPoint(
            sequence_number=i,
            segment_index=0,
            latitude=12.9716 + i * lat_step,
            longitude=77.5946 + lon_offset,
            accuracy_metres=5.0,
            recorded_at=t0 + timedelta(seconds=i * step_seconds),
        )
        for i in range(count)
    ]


class RunningPhase5E2ETests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_ids: list[str] = []
        self.challenge_ids: list[str] = []
        self.leaderboard_ids: list[str] = []
        self.achievement_ids: list[str] = []
        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.running_sessions")
                self.baseline_running_count = cur.fetchone()[0]
        self.admin_id = self._create_user("admin")
        self.user_a = self._create_user("runner_a")
        self.user_b = self._create_user("runner_b")
        self.active_user = self.user_a
        for dep in (
            challenges_router.get_current_user,
            activity_router.get_current_user,
            nutrition_router.get_current_user,
            running_router.get_current_user,
        ):
            app.dependency_overrides[dep] = lambda: self.active_user
        app.dependency_overrides[challenges_router.require_admin_role] = lambda: self.admin_id
        app.dependency_overrides[admin_router.require_admin_role] = lambda: self.admin_id
        self.client = TestClient(app)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    if self.challenge_ids:
                        cur.execute(
                            "UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])",
                            (self.challenge_ids,),
                        )
                    if self.user_ids:
                        cur.execute("DELETE FROM public.achievement_evaluation_events WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_leaderboard_preferences WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_achievements WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                    if self.leaderboard_ids:
                        cur.execute("DELETE FROM public.leaderboard_definitions WHERE id = ANY(%s::uuid[])", (self.leaderboard_ids,))
                    if self.achievement_ids:
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (self.achievement_ids,))
                    if self.challenge_ids:
                        cur.execute("DELETE FROM public.admin_challenge_audit_log WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.challenge_ids,))
                    if self.user_ids:
                        cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.user_ids, self.user_ids))
                        cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.user_ids,))
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.running_sessions")
                self.assertEqual(cur.fetchone()[0], self.baseline_running_count)

    def _create_user(self, tag: str) -> str:
        uid = str(uuid4())
        self.user_ids.append(uid)
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s, %s)", (uid, f"{tag}-{uid}@example.invalid"))
                    cur.execute("INSERT INTO public.profiles (id) VALUES (%s) ON CONFLICT DO NOTHING", (uid,))
                    cur.execute(
                        "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s, %s, 'canonical', TRUE, TRUE) ON CONFLICT DO NOTHING",
                        (uid, uid),
                    )
        return uid

    def test_01_default_reward_gates_block_challenges_and_achievements(self) -> None:
        # 1. Default env: reward-bearing running achievement blocked (422)
        ach_blocked = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"BLK_RUN_{uuid4().hex[:8]}",
                "name": "Blocked Reward Run Ach",
                "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "RUNNING_DISTANCE", "target_value": 100},
                "gold_amount": 0,
                "silver_amount": 50,
                "xp_amount": 10,
            },
        )
        self.assertEqual(ach_blocked.status_code, 422, ach_blocked.text)

        # 2. Non-reward running badge (0 coins, 0 xp) allowed by default
        ach_badge = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"BADGE_RUN_{uuid4().hex[:8]}",
                "name": "Badge Only Run Ach",
                "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "RUNNING_DISTANCE", "target_value": 100},
                "gold_amount": 0,
                "silver_amount": 0,
                "xp_amount": 0,
            },
        )
        self.assertEqual(ach_badge.status_code, 201, ach_badge.text)
        self.achievement_ids.append(ach_badge.json()["id"])

        # 3. Non-local APP_ENV keeps gate blocked even if test env var is set
        with patch.dict(os.environ, {"HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST": "1", "APP_ENV": "production"}):
            ach_prod = self.client.post(
                "/api/achievements/admin",
                json={
                    "code": f"PROD_BLK_{uuid4().hex[:8]}",
                    "name": "Prod Blocked",
                    "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "RUNNING_DISTANCE", "target_value": 100},
                    "silver_amount": 20,
                },
            )
            self.assertEqual(ach_prod.status_code, 422, ach_prod.text)

    def test_02_real_publish_milestone_invalidation_spent_clawback_and_no_recredit(self) -> None:
        d1 = (datetime.now(timezone.utc) - timedelta(days=3)).replace(hour=10, minute=0, second=0, microsecond=0)
        d2 = d1 + timedelta(days=1)

        with patch.dict(os.environ, {"HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST": "1", "APP_ENV": "local"}):
            # Create REVERSE-policy running achievement
            ach = self.client.post(
                "/api/achievements/admin",
                json={
                    "code": f"REV_RUN_{uuid4().hex[:8]}",
                    "name": "Reversible 250m Run",
                    "rule_ast": {"op": "ACTIVITY_TARGET", "source_type": "RUNNING_DISTANCE", "target_value": 250},
                    "silver_amount": 60,
                    "xp_amount": 100,
                    "reversal_policy": "REVERSE",
                },
            )
            self.assertEqual(ach.status_code, 201, ach.text)
            ach_id = ach.json()["id"]
            self.achievement_ids.append(ach_id)

            # Create & publish via REAL Admin HTTP API (zero direct SQL activation)
            with patch.object(oca_svc, "current_utc_now", return_value=d1 - timedelta(minutes=5)):
                ch_res = self.client.post(
                    "/api/challenges-v2/admin/instances",
                    json={
                        "title": "2-Day Milestone Run",
                        "duration_days": 2,
                        "completion_mode": "TOTAL_DAYS",
                        "timezone": "UTC",
                        "activity_reversal_policy": "REVERSE",
                        "rules": {
                            "schema_version": 1,
                            "minimum_completed_days": 2,
                            "daily_completion_required": True,
                            "completion_rule": {
                                "op": "PERIOD_COUNT",
                                "period": "DAY",
                                "minimum": 2,
                                "condition": {"op": "ACTIVITY", "activity_code": "DAILY_RUN", "period": "DAY"},
                            },
                        },
                        "activities": [{
                            "activity_code": "DAILY_RUN",
                            "activity_name": "Run 100m",
                            "source_type": "RUNNING_DISTANCE",
                            "target_value": 100,
                            "target_unit": "metres",
                            "aggregation": "SUM",
                        }],
                        "rewards": [
                            {
                                "reward_code": "M_DAY",
                                "reward_name": "Daily Run",
                                "trigger_type": "DAILY_COMPLETION",
                                "trigger_value": 1,
                                "frequency": "DAILY",
                                "silver_amount": 30,
                                "xp_amount": 50,
                                "reversal_policy": "REVERSE",
                            },
                            {
                                "reward_code": "M_COMP",
                                "reward_name": "2-Day Milestone",
                                "trigger_type": "TOTAL_COMPLETED_DAYS",
                                "trigger_value": 2,
                                "silver_amount": 100,
                                "xp_amount": 150,
                                "reversal_policy": "REVERSE",
                            },
                        ],
                    },
                )
                self.assertEqual(ch_res.status_code, 201, ch_res.text)
                cid = ch_res.json()["challenge_id"]
                self.challenge_ids.append(cid)
                pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
                self.assertEqual(pub.status_code, 200, pub.text)
                self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Day 1 (~150m) + Day 2 (~150m) -> completes 2-day milestone + 250m achievement
            with patch.object(oca_svc, "current_utc_now", return_value=d1 + timedelta(minutes=2)):
                r1 = complete_running_session(
                    self.user_a,
                    RunningCompleteRequest(
                        client_session_id=uuid4(),
                        started_at=d1,
                        ended_at=d1 + timedelta(seconds=30),
                        points=_gps_pts(d1),
                    ),
                )
                self.assertEqual(r1.challenge_sync_status, "SYNCED")

            with patch.object(oca_svc, "current_utc_now", return_value=d2 + timedelta(minutes=2)):
                r2 = complete_running_session(
                    self.user_a,
                    RunningCompleteRequest(
                        client_session_id=uuid4(),
                        started_at=d2,
                        ended_at=d2 + timedelta(seconds=30),
                        points=_gps_pts(d2, lon_offset=0.0001),
                    ),
                )
                self.assertEqual(r2.challenge_sync_status, "SYNCED")

            # Verify milestone + achievement credited (30*2 + 100 + 60 = 220 silver, 50*2 + 150 + 100 = 350 XP)
            bal_before = get_wallet_balance(self.user_a)["balance_silver"]
            xp_before = get_xp_summary(self.user_a)["total_xp"]
            self.assertEqual(bal_before, 220)
            self.assertEqual(xp_before, 350)

            # User spends 180 silver before admin invalidates Day 2 run (leaves 40 silver, reversal needs 190!)
            debit_wallet(
                user_id=self.user_a,
                silver_amount=180,
                source_type="TEST_SPEND",
                source_reference="spend-1",
                idempotency_key=f"spend-{uuid4()}",
                description="Test spend before invalidation",
            )
            self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], 40)

            # Admin invalidates Day 2 run via HTTP endpoint
            with patch.object(oca_svc, "current_utc_now", return_value=d2 + timedelta(minutes=5)):
                inv = self.client.post(
                    f"/api/v1/activity/running/admin/sessions/{r2.session_id}/invalidate",
                    json={"reason": "Confirmed GPS spoofing audit"},
                )
            self.assertEqual(inv.status_code, 200, inv.text)
            self.assertEqual(inv.json()["session"]["validation_status"], "REJECTED")

            # Wallet clamped to 0 with outstanding_recovery_silver > 0, XP downgraded!
            w_after = get_wallet_balance(self.user_a)
            self.assertEqual(w_after["balance_silver"], 0)
            self.assertGreater(w_after["outstanding_recovery_silver"], 0)
            self.assertLess(get_xp_summary(self.user_a)["total_xp"], xp_before)

            # Subsequent credit automatically claws back outstanding_recovery_silver
            outstanding = w_after["outstanding_recovery_silver"]
            credit_wallet(
                user_id=self.user_a,
                silver_amount=outstanding + 25,
                source_type="TEST_EARN",
                source_reference="earn-after-rev",
                idempotency_key=f"earn-{uuid4()}",
                description="Earn after reversal",
            )
            w_recovered = get_wallet_balance(self.user_a)
            self.assertEqual(w_recovered["outstanding_recovery_silver"], 0)
            self.assertEqual(w_recovered["balance_silver"], 25)

            # Reversed session must NEVER be re-credited by sync, recovery, or direct reconcile
            with patch.object(oca_svc, "current_utc_now", return_value=d2 + timedelta(minutes=10)):
                sync_running_session_to_challenges(self.user_a, str(r2.session_id))
                recover_pending_running_challenges(user_id=self.user_a)
                reconcile_running_session_challenges(user_id=self.user_a, session_id=str(r2.session_id))
            with closing(_get_connection()) as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "SELECT status FROM public.challenge_activity_logs WHERE source_reference_id = %s",
                        (f"run:{r2.session_id}",),
                    )
                    statuses = [row[0] for row in cur.fetchall()]
                    self.assertTrue(all(s == "REVOKED" for s in statuses))

    def test_03_any_at_least_privacy_midnight_crossing_and_worker_loop(self) -> None:
        # 1. AT_LEAST(2, [RUNNING_DISTANCE, STEP_COUNT, MANUAL]) + ANY rule
        ch = self.client.post(
            "/api/challenges-v2/admin/instances",
            json={
                "title": "AT_LEAST 2 of 3 Run+Steps+Checkin",
                "duration_days": 2,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "Asia/Kolkata",
                "rules": {
                    "schema_version": 1,
                    "minimum_completed_days": 1,
                    "completion_rule": {
                        "op": "AT_LEAST",
                        "minimum": 2,
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "RUN_100", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "STEPS_3K", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "CHECKIN", "period": "DAY"},
                        ],
                    },
                },
                "activities": [
                    {"activity_code": "RUN_100", "activity_name": "Run 100m", "source_type": "RUNNING_DISTANCE", "target_value": 100, "target_unit": "metres", "aggregation": "SUM", "is_required": False},
                    {"activity_code": "STEPS_3K", "activity_name": "3000 steps", "source_type": "STEP_COUNT", "target_value": 3000, "target_unit": "steps", "aggregation": "MAX", "is_required": False},
                    {"activity_code": "CHECKIN", "activity_name": "Daily check-in", "source_type": "MANUAL", "target_value": 1, "target_unit": "count", "aggregation": "COUNT", "is_required": False},
                ],
            },
        )
        self.assertEqual(ch.status_code, 201, ch.text)
        cid = ch.json()["challenge_id"]
        self.challenge_ids.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        # Midnight-crossing run: 23:55 IST -> 00:05 IST next day
        base_ist = (datetime.now(IST) - timedelta(days=2)).date()
        join_utc = datetime.combine(base_ist, time(23, 0), tzinfo=IST).astimezone(timezone.utc)
        cross_start = datetime.combine(base_ist, time(23, 55), tzinfo=IST).astimezone(timezone.utc)
        cross_end = datetime.combine(base_ist + timedelta(days=1), time(0, 5), tzinfo=IST).astimezone(timezone.utc)

        with patch.object(oca_svc, "current_utc_now", return_value=join_utc):
            self.active_user = self.user_a
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            self.active_user = self.user_b
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        # Complete midnight-crossing run for user_a with simulated failure -> standalone worker loop heals it
        pts_cross = [
            GPSPoint(sequence_number=0, segment_index=0, latitude=12.9716, longitude=77.5946, accuracy_metres=5.0, recorded_at=cross_start),
            GPSPoint(sequence_number=1, segment_index=0, latitude=12.9721, longitude=77.5946, accuracy_metres=5.0, recorded_at=cross_start + timedelta(seconds=15)),
            GPSPoint(sequence_number=2, segment_index=0, latitude=12.9726, longitude=77.5946, accuracy_metres=5.0, recorded_at=cross_start + timedelta(seconds=30)),
            GPSPoint(sequence_number=3, segment_index=0, latitude=12.9731, longitude=77.5946, accuracy_metres=5.0, recorded_at=cross_end),
        ]
        with patch.object(oca_svc, "current_utc_now", return_value=cross_end + timedelta(minutes=1)):
            with patch("services.activity_adapters.reconcile_running_session_challenges", side_effect=RuntimeError("transient")):
                ra = complete_running_session(
                    self.user_a,
                    RunningCompleteRequest(
                        client_session_id=uuid4(),
                        started_at=cross_start,
                        ended_at=cross_end,
                        points=pts_cross,
                    ),
                )
            self.assertEqual(ra.challenge_sync_status, "FAILED")
            # Standalone worker loop (1 iteration) heals FAILED run -> SYNCED and credits next IST day!
            run_lifecycle_worker_loop(interval_seconds=0, batch_size=50, max_batches=1, max_iterations=1)

            # Sync steps on base_ist+1 -> satisfies AT_LEAST(2 of 3) -> COMPLETED
            self.active_user = self.user_a
            s_res = self.client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": (base_ist + timedelta(days=1)).isoformat(),
                    "steps": 4000,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (cross_end + timedelta(seconds=30)).isoformat(),
                },
            )
            self.assertEqual(s_res.status_code, 200, s_res.text)
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["status"], "COMPLETED")
            days_map = {d["date"]: d for d in prog["days"]}
            self.assertEqual(days_map[(base_ist + timedelta(days=1)).isoformat()]["status"], "COMPLETED")

            # user_b completes run too, then sets HIDDEN privacy on leaderboard
            complete_running_session(
                self.user_b,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=cross_start,
                    ended_at=cross_end,
                    points=pts_cross,
                ),
            )
            self.active_user = self.user_b
            pref = self.client.put(
                "/api/leaderboards/preferences",
                json={"is_opted_in": True, "display_mode": "HIDDEN"},
            )
            self.assertEqual(pref.status_code, 200, pref.text)

        lb = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"PRIV_RUN_{uuid4().hex[:8]}",
                "name": "Privacy Running LB",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "CUSTOM_ACTIVITY",
                "source_type": "RUNNING_DISTANCE",
                "period_type": "CHALLENGE_WINDOW",
            },
        )
        self.assertEqual(lb.status_code, 201, lb.text)
        lb_id = lb.json()["id"]
        self.leaderboard_ids.append(lb_id)

        self.active_user = self.user_a
        rankings = self.client.get(f"/api/leaderboards/{lb_id}/rankings").json()["entries"]
        ranked_uids = [e["user_id"] for e in rankings]
        self.assertIn(self.user_a, ranked_uids)
        self.assertNotIn(self.user_b, ranked_uids)

    def test_04_phase5a_security_closure(self) -> None:
        # 1. Create & publish ANY(RUNNING_DISTANCE, STEP_COUNT) + CHALLENGE_COMPLETION reward under local gate
        with patch.dict(os.environ, {"HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST": "1", "APP_ENV": "local"}):
            ch = self.client.post(
                "/api/challenges-v2/admin/instances",
                json={
                    "title": "ANY Run or Steps Overall Completion",
                    "duration_days": 2,
                    "completion_mode": "TOTAL_DAYS",
                    "timezone": "UTC",
                    "activity_reversal_policy": "REVERSE",
                    "rules": {
                        "schema_version": 1,
                        "minimum_completed_days": 1,
                        "completion_rule": {
                            "op": "ANY",
                            "rules": [
                                {"op": "ACTIVITY", "activity_code": "RUN_100", "period": "DAY"},
                                {"op": "ACTIVITY", "activity_code": "STEPS_5K", "period": "DAY"},
                            ],
                        },
                    },
                    "activities": [
                        {"activity_code": "RUN_100", "activity_name": "Run 100m", "source_type": "RUNNING_DISTANCE", "target_value": 100, "target_unit": "metres", "aggregation": "SUM", "is_required": False},
                        {"activity_code": "STEPS_5K", "activity_name": "5000 steps", "source_type": "STEP_COUNT", "target_value": 5000, "target_unit": "steps", "aggregation": "MAX", "is_required": False},
                    ],
                    "rewards": [
                        {"reward_code": "ANY_JOIN", "reward_name": "Join", "trigger_type": "JOIN", "trigger_value": 0, "silver_amount": 25, "xp_amount": 10},
                        {"reward_code": "ANY_COMP", "reward_name": "Overall Complete", "trigger_type": "CHALLENGE_COMPLETION", "trigger_value": 1, "silver_amount": 75, "xp_amount": 90, "reversal_policy": "REVERSE"},
                    ],
                },
            )
            self.assertEqual(ch.status_code, 201, ch.text)
            cid = ch.json()["challenge_id"]
            self.challenge_ids.append(cid)
            self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

            # user_a joins & completes ANY via running alone -> exact JOIN + CHALLENGE_COMPLETION rewards
            self.active_user = self.user_a
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
            pts_a = _gps_pts(t0, count=4, lat_step=0.00045)
            run_a = complete_running_session(
                self.user_a,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0,
                    ended_at=t0 + timedelta(seconds=30),
                    points=pts_a,
                ),
            )
            self.assertEqual(run_a.challenge_sync_status, "SYNCED")
            self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], 100)
            self.assertEqual(get_xp_summary(self.user_a)["total_xp"], 100)

        # Create leaderboard & verify user_a is ranked with exact metres
        lb = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"SEC_LB_{uuid4().hex[:8]}",
                "name": "Security Closure Running LB",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "CUSTOM_ACTIVITY",
                "source_type": "RUNNING_DISTANCE",
                "period_type": "CHALLENGE_WINDOW",
            },
        )
        self.assertEqual(lb.status_code, 201, lb.text)
        lb_id = lb.json()["id"]
        self.leaderboard_ids.append(lb_id)
        entries_before = self.client.get(f"/api/leaderboards/{lb_id}/rankings").json()["entries"]
        self.assertEqual(len(entries_before), 1)
        self.assertAlmostEqual(float(entries_before[0]["score"]), run_a.distance_metres, places=1)

        # 2. Gate is now DISABLED: user_b joins & completes -> ZERO new coins/XP issued
        self.active_user = self.user_b
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
        t_b = t0 + timedelta(seconds=40)
        run_b = complete_running_session(
            self.user_b,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t_b,
                ended_at=t_b + timedelta(seconds=30),
                points=_gps_pts(t_b, lon_offset=0.0002),
            ),
        )
        self.assertEqual(run_b.challenge_sync_status, "SYNCED")
        self.assertEqual(get_wallet_balance(self.user_b)["balance_silver"], 0)
        self.assertEqual(get_xp_summary(self.user_b)["total_xp"], 0)

        # 3. Non-admin invalidation access MUST be rejected (401 for unauth, 403 for non-admin)
        saved_overrides = dict(app.dependency_overrides)
        app.dependency_overrides.clear()
        try:
            import local_auth

            unauth = self.client.post(
                f"/api/v1/activity/running/admin/sessions/{run_a.session_id}/invalidate",
                json={"reason": "unauth attempt"},
            )
            self.assertEqual(unauth.status_code, 401, unauth.text)

            non_admin_tok = local_auth.issue_local_tokens(self.user_a)["access_token"]
            forbid = self.client.post(
                f"/api/v1/activity/running/admin/sessions/{run_a.session_id}/invalidate",
                json={"reason": "non-admin attempt"},
                headers={"Authorization": f"Bearer {non_admin_tok}"},
            )
            self.assertEqual(forbid.status_code, 403, forbid.text)
        finally:
            app.dependency_overrides.update(saved_overrides)

        # 4. Admin invalidates user_a's run (even with gate OFF) -> exact coin/XP reversal & leaderboard correction
        inv = self.client.post(
            f"/api/v1/activity/running/admin/sessions/{run_a.session_id}/invalidate",
            json={"reason": "Phase 5A exact reversal audit"},
        )
        self.assertEqual(inv.status_code, 200, inv.text)
        self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], 25)
        self.assertEqual(get_xp_summary(self.user_a)["total_xp"], 10)
        entries_after = self.client.get(f"/api/leaderboards/{lb_id}/rankings").json()["entries"]
        self.assertNotIn(self.user_a, [e["user_id"] for e in entries_after])

        # 5. Invalidated GPS trace replayed under a new client_session_id MUST be rejected (409)
        shift = timedelta(minutes=2)
        shifted_pts = [
            GPSPoint(
                sequence_number=p.sequence_number,
                segment_index=p.segment_index,
                latitude=p.latitude,
                longitude=p.longitude,
                accuracy_metres=p.accuracy_metres,
                recorded_at=p.recorded_at + shift,
            )
            for p in pts_a
        ]
        with self.assertRaises(RunningSessionConflictError):
            complete_running_session(
                self.user_a,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0 + shift,
                    ended_at=t0 + shift + timedelta(seconds=30),
                    points=shifted_pts,
                ),
            )


if __name__ == "__main__":
    unittest.main()
