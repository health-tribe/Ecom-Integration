from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timedelta, timezone
import os
import unittest
from unittest.mock import patch
from uuid import uuid4

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
import routers.challenges as challenges_router
import routers.running as running_router
from schemas.running import GPSPoint, RunningCompleteRequest
from services.running_service import (
    complete_running_session,
    sync_running_session_to_challenges,
)
from services.wallet_service import get_active_currency_config, get_wallet_balance
from services.xp_service import get_xp_summary
from workers.official_challenge_lifecycle_worker import reconcile_official_challenge_lifecycles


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


class RunningUcgeRewardsTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_ids: list[str] = []
        self.challenge_ids: list[str] = []
        self.leaderboard_ids: list[str] = []
        self.achievement_ids: list[str] = []
        self.admin_id = self._create_user("admin")
        self.user_a = self._create_user("runner_a")
        self.user_b = self._create_user("runner_b")
        self.active_user = self.user_a
        app.dependency_overrides[challenges_router.get_current_user] = lambda: self.active_user
        app.dependency_overrides[running_router.get_current_user] = lambda: self.active_user
        app.dependency_overrides[challenges_router.require_admin_role] = lambda: self.admin_id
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
                    if self.leaderboard_ids:
                        cur.execute("DELETE FROM public.leaderboard_definitions WHERE id = ANY(%s::uuid[])", (self.leaderboard_ids,))
                    if self.achievement_ids:
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (self.achievement_ids,))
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
                cur.execute("SELECT COUNT(*) FROM public.running_sessions WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                self.assertEqual(cur.fetchone()[0], 0)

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

    def _create_running_challenge(
        self,
        *,
        title: str,
        target_metres: int = 100,
        rewards: list[dict] | None = None,
        publish: bool = True,
    ) -> str:
        payload = {
            "title": title,
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "UTC",
            "activity_reversal_policy": "REVERSE",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "daily_completion_required": True,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 1,
                    "condition": {"op": "ACTIVITY", "activity_code": "DAILY_RUN", "period": "DAY"},
                },
            },
            "activities": [{
                "activity_code": "DAILY_RUN",
                "activity_name": f"Run {target_metres}m",
                "source_type": "RUNNING_DISTANCE",
                "target_value": target_metres,
                "target_unit": "metres",
                "aggregation": "SUM",
            }],
        }
        if rewards:
            payload["rewards"] = rewards
        res = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(res.status_code, 201, res.text)
        cid = res.json()["challenge_id"]
        self.challenge_ids.append(cid)
        if publish:
            pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
            self.assertEqual(pub.status_code, 200, pub.text)
        return cid

    def test_01_running_leaderboard_ranking_and_privacy(self) -> None:
        cid = self._create_running_challenge(title="Running Leaderboard Challenge", target_metres=100)
        self.active_user = self.user_a
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
        self.active_user = self.user_b
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        # user_a runs ~150m, user_b runs ~250m
        ra = complete_running_session(
            self.user_a,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t0 + timedelta(seconds=30),
                points=_gps_pts(t0, count=4, lat_step=0.00045),
            ),
        )
        rb = complete_running_session(
            self.user_b,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t0 + timedelta(seconds=50),
                points=_gps_pts(t0, count=6, lat_step=0.00045, lon_offset=0.0001),
            ),
        )
        self.assertEqual(ra.challenge_sync_status, "SYNCED")
        self.assertEqual(rb.challenge_sync_status, "SYNCED")
        self.assertGreater(rb.distance_metres, ra.distance_metres)

        lb_res = self.client.post(
            "/api/leaderboards/admin",
            json={
                "code": f"RUN_LB_{uuid4().hex[:8]}",
                "name": "Running Distance Leaderboard",
                "scope": "CHALLENGE",
                "challenge_id": cid,
                "metric_type": "CUSTOM_ACTIVITY",
                "source_type": "RUNNING_DISTANCE",
                "period_type": "CHALLENGE_WINDOW",
                "sort_order": "DESC",
            },
        )
        self.assertEqual(lb_res.status_code, 201, lb_res.text)
        lb_id = lb_res.json()["id"]
        self.leaderboard_ids.append(lb_id)

        self.active_user = self.user_a
        board = self.client.get(f"/api/leaderboards/{lb_id}/rankings")
        self.assertEqual(board.status_code, 200, board.text)
        entries = board.json()["entries"]
        self.assertEqual(len(entries), 2)
        self.assertEqual(entries[0]["user_id"], self.user_b)
        self.assertEqual(entries[1]["user_id"], self.user_a)
        self.assertAlmostEqual(float(entries[0]["score"]), rb.distance_metres, places=1)
        self.assertAlmostEqual(float(entries[1]["score"]), ra.distance_metres, places=1)

    def test_02_running_achievement_auto_unlock_coins_xp_and_rank(self) -> None:
        with patch.dict(os.environ, {"HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST": "1", "APP_ENV": "local"}):
            ach_res = self.client.post(
                "/api/achievements/admin",
                json={
                    "code": f"RUN_120M_{uuid4().hex[:8]}",
                    "name": "First 120m Run",
                    "rule_ast": {
                        "op": "ACTIVITY_TARGET",
                        "source_type": "RUNNING_DISTANCE",
                        "target_value": 120,
                    },
                    "evaluation_period": "LIFETIME",
                    "gold_amount": 1,
                    "silver_amount": 25,
                    "xp_amount": 150,
                    "reversal_policy": "RETAIN",
                },
            )
            self.assertEqual(ach_res.status_code, 201, ach_res.text)
            ach_id = ach_res.json()["id"]
            self.achievement_ids.append(ach_id)

            ratio = int(get_active_currency_config()["silver_per_gold"])
            expected_silver = 1 * ratio + 25

            # Complete an accepted ~150m run WITHOUT joining any challenge -> auto-unlocks achievement
            t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
            res = complete_running_session(
                self.user_a,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0,
                    ended_at=t0 + timedelta(seconds=30),
                    points=_gps_pts(t0, count=4, lat_step=0.00045),
                ),
            )
            self.assertEqual(res.challenge_sync_status, "SYNCED")

        wallet = get_wallet_balance(self.user_a)
        self.assertEqual(wallet["balance_silver"], expected_silver)
        xp = get_xp_summary(self.user_a)
        self.assertGreaterEqual(xp["total_xp"], 150)

        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT status FROM public.user_achievements WHERE user_id = %s AND achievement_id = %s",
                    (self.user_a, ach_id),
                )
                self.assertEqual(cur.fetchone()[0], "UNLOCKED")
                cur.execute(
                    "SELECT balance_before, balance_after FROM public.coin_transactions WHERE user_id = %s ORDER BY created_at DESC LIMIT 1",
                    (self.user_a,),
                )
                b_before, b_after = cur.fetchone()
                self.assertEqual(b_before, 0)
                self.assertEqual(b_after, expected_silver)
                cur.execute(
                    "SELECT COUNT(*) FROM public.user_rank_history WHERE user_id = %s",
                    (self.user_a,),
                )
                self.assertGreaterEqual(cur.fetchone()[0], 1)

    def test_03_configurable_rewards_wallet_ledger_concurrency_and_audited_reversal(self) -> None:
        cid = self._create_running_challenge(
            title="Reward Running Verification",
            target_metres=100,
            rewards=[
                {
                    "reward_code": "RUN_JOIN",
                    "reward_name": "Join Bonus",
                    "trigger_type": "JOIN",
                    "trigger_value": 0,
                    "gold_amount": 0,
                    "silver_amount": 40,
                    "xp_amount": 20,
                },
                {
                    "reward_code": "RUN_DAY",
                    "reward_name": "Daily Run Bonus",
                    "trigger_type": "DAILY_COMPLETION",
                    "trigger_value": 1,
                    "gold_amount": 1,
                    "silver_amount": 10,
                    "xp_amount": 100,
                },
            ],
            publish=False,
        )

        # Confirm reward-bearing RUNNING_DISTANCE publish remains blocked by default
        pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub.status_code, 422, pub.text)

        # Publish & issue rewards via real Admin HTTP API under local-only test gate
        with patch.dict(os.environ, {"HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST": "1", "APP_ENV": "local"}):
            pub_ok = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
            self.assertEqual(pub_ok.status_code, 200, pub_ok.text)
            with closing(_get_connection()) as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "SELECT silver_per_gold_snapshot FROM public.challenge_config_versions WHERE challenge_id = %s",
                        (cid,),
                    )
                    pinned_ratio = int(cur.fetchone()[0])

            self.active_user = self.user_a
            join_res = self.client.post(f"/api/challenges-v2/official/{cid}/join")
            self.assertEqual(join_res.status_code, 200, join_res.text)
            self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], 40)
            self.assertEqual(get_xp_summary(self.user_a)["total_xp"], 20)

            t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
            run = complete_running_session(
                self.user_a,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0,
                    ended_at=t0 + timedelta(seconds=30),
                    points=_gps_pts(t0, count=4, lat_step=0.00045),
                ),
            )
            self.assertEqual(run.challenge_sync_status, "SYNCED")

            # Concurrent sync retries must not duplicate reward claims or wallet/XP ledger rows
            with ThreadPoolExecutor(max_workers=2) as pool:
                list(pool.map(lambda _: sync_running_session_to_challenges(self.user_a, str(run.session_id)), range(2)))

        expected_day_silver = 1 * pinned_ratio + 10
        expected_total_silver = 40 + expected_day_silver
        self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], expected_total_silver)
        self.assertEqual(get_xp_summary(self.user_a)["total_xp"], 120)

        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT p.id::text, c.id::text, r.reward_code
                      FROM public.challenge_reward_claims c
                      JOIN public.challenge_participants p ON p.id = c.participant_id
                      JOIN public.challenge_rewards r ON r.id = c.reward_id
                     WHERE c.challenge_id = %s
                     ORDER BY r.reward_code
                    """,
                    (cid,),
                )
                claims = cur.fetchall()
        self.assertEqual(len(claims), 2)
        participant_id = claims[0][0]
        day_claim_id = [c[1] for c in claims if c[2] == "RUN_DAY"][0]

        # Audited admin reversal of daily reward claim
        rev = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/participants/{participant_id}/actions",
            json={
                "action": "REVERSE_REWARD_CLAIM",
                "reason": "Phase 4 audited reward reversal test",
                "claim_id": day_claim_id,
            },
        )
        self.assertEqual(rev.status_code, 200, rev.text)
        self.assertEqual(get_wallet_balance(self.user_a)["balance_silver"], 40)

        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT COUNT(*) FROM public.coin_transactions WHERE user_id = %s AND transaction_type = 'REVERSAL'",
                    (self.user_a,),
                )
                self.assertEqual(cur.fetchone()[0], 1)
                cur.execute(
                    "SELECT COUNT(*) FROM public.admin_challenge_audit_log WHERE challenge_id = %s AND action = 'PARTICIPANT_REVERSE_REWARD_CLAIM'",
                    (cid,),
                )
                self.assertEqual(cur.fetchone()[0], 1)

    def test_04_background_worker_recovers_failed_running_sync(self) -> None:
        cid = self._create_running_challenge(title="Worker Recovery Run", target_metres=100)
        self.active_user = self.user_a
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        with patch(
            "services.activity_adapters.reconcile_running_session_challenges",
            side_effect=RuntimeError("transient failure before worker"),
        ):
            run = complete_running_session(
                self.user_a,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0,
                    ended_at=t0 + timedelta(seconds=30),
                    points=_gps_pts(t0),
                ),
            )
        self.assertEqual(run.challenge_sync_status, "FAILED")

        # Background lifecycle worker recovers pending/failed running sync without any user API call
        summary = reconcile_official_challenge_lifecycles(batch_size=50, max_batches=1)
        self.assertGreaterEqual(summary["running_sync_retries"]["synced"], 1)

        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT challenge_sync_status FROM public.running_sessions WHERE id = %s",
                    (str(run.session_id),),
                )
                self.assertEqual(cur.fetchone()[0], "SYNCED")
                cur.execute(
                    "SELECT COUNT(*) FROM public.challenge_activity_logs WHERE source_reference_id = %s AND challenge_id = %s",
                    (f"run:{run.session_id}", cid),
                )
                self.assertEqual(cur.fetchone()[0], 1)


if __name__ == "__main__":
    unittest.main()
