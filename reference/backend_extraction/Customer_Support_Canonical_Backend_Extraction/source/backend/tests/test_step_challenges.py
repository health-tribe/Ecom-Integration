"""Comprehensive integration tests for Dynamic Step-Based Challenges & Step Ingestion.

Uses disposable random-UUID local DB records and cleans up every created record
in tearDownClass. Never modifies existing production or seed rows.
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient
import psycopg2

from canonical_identity import CanonicalIdentityLookupError
from main import app
from repositories.profiles import _get_connection
import routers.activity as activity_routes
from routers.challenges import _enrich_participants, get_current_user, require_admin_role
import services.account_erasure_service as account_erasure_svc
import services.official_challenge_activity as official_challenge_activity_svc
from services.official_challenge_activity import reconcile_step_challenges

IST = ZoneInfo("Asia/Kolkata")


def _step_challenge_payload(
    *,
    duration_days: int = 4,
    target_steps: int = 10000,
    title: str = "10K Steps Challenge",
    completion_mode: str = "STREAK",
    reversal_policy: str = "REVERSE",
    activity_code: str = "DAILY_STEPS",
    source_filter: dict | None = None,
) -> dict:
    if completion_mode == "STREAK":
        completion_rule = {
            "op": "STREAK",
            "days": duration_days,
            "condition": {
                "op": "ALL",
                "rules": [{"op": "ACTIVITY", "activity_code": activity_code, "period": "DAY"}],
            },
        }
        rules = {
            "schema_version": 1,
            "minimum_completed_days": duration_days,
            "required_streak_days": duration_days,
            "daily_completion_required": True,
            "resets_streak_on_miss": True,
            "terminates_on_miss": False,
            "completion_rule": completion_rule,
        }
    else:
        completion_rule = {
            "op": "PERIOD_COUNT",
            "period": "DAY",
            "minimum": duration_days,
            "condition": {
                "op": "ALL",
                "rules": [{"op": "ACTIVITY", "activity_code": activity_code, "period": "DAY"}],
            },
        }
        rules = {
            "schema_version": 1,
            "minimum_completed_days": duration_days,
            "daily_completion_required": True,
            "completion_rule": completion_rule,
        }

    return {
        "template_id": None,
        "title": title,
        "description": f"Walk {target_steps:,} steps daily for {duration_days} days.",
        "progress_prompt_text": "Sync your daily steps",
        "duration_days": duration_days,
        "completion_mode": completion_mode,
        "timezone": "Asia/Kolkata",
        "activity_reversal_policy": reversal_policy,
        "rules": rules,
        "activities": [
            {
                "activity_code": activity_code,
                "activity_name": f"Walk {target_steps:,} Steps",
                "source_type": "STEP_COUNT",
                "source_filter": source_filter or {},
                "target_value": target_steps,
                "target_unit": "steps",
                "aggregation": "MAX",
                "is_required": True,
                "is_active": True,
                "sort_order": 0,
            }
        ],
    }


class StepChallengeIntegrationTests(unittest.TestCase):
    created_users: list[str] = []
    created_challenges: list[str] = []
    created_diary_ids: list[str] = []
    created_inference_ids: list[str] = []

    @classmethod
    def _create_disposable_user(cls, name: str) -> str:
        uid = str(uuid.uuid4())
        email = f"step-test-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                    cur.execute(
                        "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                        (uid, email, name),
                    )
                    cur.execute(
                        "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')",
                        (uid,),
                    )
                    cur.execute(
                        "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) "
                        "VALUES (%s::uuid, %s::uuid, 'canonical', true, true) ON CONFLICT (auth_user_id) DO NOTHING",
                        (uid, uid),
                    )
        finally:
            conn.close()
        cls.created_users.append(uid)
        return uid

    @classmethod
    def setUpClass(cls) -> None:
        cls.created_users = []
        cls.created_challenges = []
        cls.created_diary_ids = []
        cls.created_inference_ids = []
        cls.admin_id = cls._create_disposable_user("Step Admin")
        cls.user_a = cls._create_disposable_user("Step User A")
        cls.user_b = cls._create_disposable_user("Step User B")

    @classmethod
    def tearDownClass(cls) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    if cls.created_challenges:
                        cur.execute(
                            "DELETE FROM public.coin_transactions WHERE reward_claim_id IN (SELECT id FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[]))",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_streak_recoveries WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                    if cls.created_users:
                        cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute("DELETE FROM public.user_events WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute("DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute(
                            "DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])",
                            (cls.created_users, cls.created_users),
                        )
                        cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                        cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id
        app.dependency_overrides[get_current_user] = lambda: self.admin_id

    def _as_user(self, uid: str):
        app.dependency_overrides.pop(require_admin_role, None)
        app.dependency_overrides[get_current_user] = lambda: uid

    def _create_and_publish(self, client: TestClient, payload: dict) -> str:
        self._as_admin()
        r = client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(r.status_code, 201, r.text)
        cid = r.json()["challenge_id"]
        self.created_challenges.append(cid)
        p = client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(p.status_code, 200, p.text)
        return cid

    def test_01_step_sync_validation_security_and_history(self):
        now_ist = datetime.now(IST)
        today = now_ist.date()
        rec_ts = datetime(today.year, today.month, today.day, 10, 0, tzinfo=IST)

        with TestClient(app) as client:
            # Unauthorized rejected
            app.dependency_overrides.clear()
            self.assertEqual(
                client.post(
                    "/api/v1/activity/steps/sync",
                    json={
                        "date": today.isoformat(),
                        "steps": 1000,
                        "source": "HEALTH_CONNECT",
                        "timezone": "Asia/Kolkata",
                        "recorded_at": rec_ts.isoformat(),
                    },
                ).status_code,
                401,
            )
            self.assertEqual(client.get("/api/v1/activity/steps/today").status_code, 401)
            self.assertEqual(
                client.get(f"/api/v1/activity/steps/history?start_date={today.isoformat()}&end_date={today.isoformat()}").status_code,
                401,
            )

            # Invalid payloads rejected (422)
            self._as_user(self.user_a)
            invalid_cases = [
                # negative
                {"date": today.isoformat(), "steps": -1, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                # invalid types: string/float/bool steps
                {"date": today.isoformat(), "steps": "5000", "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                {"date": today.isoformat(), "steps": 5000.5, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                {"date": today.isoformat(), "steps": True, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                # exceeds max daily step threshold
                {"date": today.isoformat(), "steps": 500000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                # unsupported source
                {"date": today.isoformat(), "steps": 5000, "source": "MANUAL", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                {"date": today.isoformat(), "steps": 5000, "source": "FITBIT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                # invalid timezone
                {"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Invalid/Zone", "recorded_at": rec_ts.isoformat()},
                {"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "IST", "recorded_at": rec_ts.isoformat()},
                # future date & future timestamp
                {"date": (today + timedelta(days=1)).isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (now_ist + timedelta(days=1)).isoformat()},
                {"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (now_ist + timedelta(hours=2)).isoformat()},
                # naive recorded_at
                {"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": f"{today.isoformat()}T10:00:00"},
                # inconsistent recorded_at date vs activity date in timezone
                {"date": (today - timedelta(days=1)).isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
                # restricted historical backdating beyond 7-day window
                {"date": (today - timedelta(days=10)).isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (rec_ts - timedelta(days=10)).isoformat()},
                # spoofing user_id field rejected
                {"user_id": self.user_b, "date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": rec_ts.isoformat()},
            ]
            for bad in invalid_cases:
                resp = client.post("/api/v1/activity/steps/sync", json=bad)
                self.assertEqual(resp.status_code, 422, f"Expected 422 for {bad}, got {resp.status_code}: {resp.text}")

            # Today unsynced -> has_data False, steps None (distinct from 0!)
            unsynced_today = client.get("/api/v1/activity/steps/today")
            self.assertEqual(unsynced_today.status_code, 200)
            self.assertFalse(unsynced_today.json()["has_data"])
            self.assertIsNone(unsynced_today.json()["steps"])

            # Invalid /steps/today timezone rejected
            self.assertEqual(client.get("/api/v1/activity/steps/today?timezone=Mars/Olympus").status_code, 422)

            # Sync 0 steps -> has_data True, steps 0
            ts0 = now_ist - timedelta(minutes=20)
            ts0_date = ts0.date()
            # Ensure ts0 stays on same IST calendar day; fall back to 00:01 today if right after midnight
            if ts0_date != today:
                ts0 = datetime(today.year, today.month, today.day, 0, 0, 5, tzinfo=IST)
            r0 = client.post(
                "/api/v1/activity/steps/sync",
                json={"date": today.isoformat(), "steps": 0, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts0.isoformat()},
            )
            self.assertEqual(r0.status_code, 200, r0.text)
            self.assertEqual(r0.json()["sync_status"], "SYNCED")
            self.assertEqual(r0.json()["steps"], 0)

            today_zero = client.get("/api/v1/activity/steps/today")
            self.assertEqual(today_zero.status_code, 200)
            self.assertTrue(today_zero.json()["has_data"])
            self.assertEqual(today_zero.json()["steps"], 0)

            # Sync yesterday with explicit APPLE_HEALTHKIT & verify history ordering and missing vs zero
            yday = today - timedelta(days=1)
            y_ts = datetime(yday.year, yday.month, yday.day, 21, 0, tzinfo=IST)
            ry = client.post(
                "/api/v1/activity/steps/sync",
                json={"date": yday.isoformat(), "steps": 6800, "source": "APPLE_HEALTHKIT", "timezone": "Asia/Kolkata", "recorded_at": y_ts.isoformat()},
            )
            self.assertEqual(ry.status_code, 200, ry.text)

            start_h = today - timedelta(days=2)
            hist = client.get(f"/api/v1/activity/steps/history?start_date={start_h.isoformat()}&end_date={today.isoformat()}")
            self.assertEqual(hist.status_code, 200, hist.text)
            hjson = hist.json()
            self.assertEqual([d["date"] for d in hjson["days"]], [start_h.isoformat(), yday.isoformat(), today.isoformat()])
            self.assertFalse(hjson["days"][0]["has_data"])
            self.assertIsNone(hjson["days"][0]["steps"])
            self.assertTrue(hjson["days"][1]["has_data"])
            self.assertEqual(hjson["days"][1]["steps"], 6800)
            self.assertEqual(hjson["days"][1]["source"], "APPLE_HEALTHKIT")
            self.assertTrue(hjson["days"][2]["has_data"])
            self.assertEqual(hjson["days"][2]["steps"], 0)

            # History validation bounds
            self.assertEqual(client.get(f"/api/v1/activity/steps/history?start_date={today.isoformat()}&end_date={yday.isoformat()}").status_code, 422)
            self.assertEqual(client.get(f"/api/v1/activity/steps/history?start_date={(today - timedelta(days=120)).isoformat()}&end_date={today.isoformat()}").status_code, 422)

            # Cross-user isolation: user_b has no steps on today
            self._as_user(self.user_b)
            b_today = client.get("/api/v1/activity/steps/today")
            self.assertEqual(b_today.status_code, 200)
            self.assertFalse(b_today.json()["has_data"])
            self.assertIsNone(b_today.json()["steps"])

    def test_02_sync_idempotency_stale_identical_ts_conflict_multi_source_and_concurrency(self):
        user_c = self._create_disposable_user("Step User C")
        today = datetime.now(IST).date()
        base_ts = datetime(today.year, today.month, today.day, 0, 1, tzinfo=IST)
        ts_1 = base_ts
        ts_2 = base_ts + timedelta(minutes=2)
        ts_0 = base_ts - timedelta(seconds=30)

        with TestClient(app) as client:
            self._as_user(user_c)

            # Sync ts_1 = 5,000 HEALTH_CONNECT
            r1 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_1.isoformat()})
            self.assertEqual(r1.status_code, 200, r1.text)
            self.assertEqual(r1.json()["steps"], 5000)
            self.assertEqual(r1.json()["sync_status"], "SYNCED")

            # Identical duplicate -> 200 DUPLICATE
            r_dup = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_1.isoformat()})
            self.assertEqual(r_dup.status_code, 200, r_dup.text)
            self.assertEqual(r_dup.json()["steps"], 5000)
            self.assertEqual(r_dup.json()["sync_status"], "DUPLICATE")

            # Identical timestamp with differing steps -> 409 Conflict
            r_conf1 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 7500, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_1.isoformat()})
            self.assertEqual(r_conf1.status_code, 409, r_conf1.text)

            # Identical timestamp with differing source -> 409 Conflict
            r_conf2 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 5000, "source": "APPLE_HEALTHKIT", "timezone": "Asia/Kolkata", "recorded_at": ts_1.isoformat()})
            self.assertEqual(r_conf2.status_code, 409, r_conf2.text)

            # Newer timestamp on APPLE_HEALTHKIT (8,000 -> replaces 5,000, NEVER sums to 13,000!)
            r_multi = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 8000, "source": "APPLE_HEALTHKIT", "timezone": "Asia/Kolkata", "recorded_at": ts_2.isoformat()})
            self.assertEqual(r_multi.status_code, 200, r_multi.text)
            self.assertEqual(r_multi.json()["steps"], 8000)
            self.assertEqual(r_multi.json()["source"], "APPLE_HEALTHKIT")
            self.assertEqual(r_multi.json()["sync_status"], "SYNCED")

            # Stale snapshot (ts_0 or ts_1 < ts_2) -> STALE_IGNORED, stored remains 8,000
            r_stale = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 12000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_1.isoformat()})
            self.assertEqual(r_stale.status_code, 200, r_stale.text)
            self.assertEqual(r_stale.json()["sync_status"], "STALE_IGNORED")
            self.assertEqual(r_stale.json()["steps"], 8000)
            self.assertEqual(r_stale.json()["source"], "APPLE_HEALTHKIT")

            # Concurrent syncs on a fresh day (yesterday) with different timestamps -> highest timestamp wins, single row
            yday = today - timedelta(days=1)
            y_base = datetime(yday.year, yday.month, yday.day, 10, 0, tzinfo=IST)
            concurrent_payloads = [
                {"date": yday.isoformat(), "steps": 3000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (y_base + timedelta(minutes=1)).isoformat()},
                {"date": yday.isoformat(), "steps": 6000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (y_base + timedelta(minutes=2)).isoformat()},
                {"date": yday.isoformat(), "steps": 9500, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (y_base + timedelta(minutes=3)).isoformat()},
                {"date": yday.isoformat(), "steps": 9500, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (y_base + timedelta(minutes=3)).isoformat()},
            ]

            def _post_sync(payload):
                with TestClient(app) as c:
                    return c.post("/api/v1/activity/steps/sync", json=payload)

            with ThreadPoolExecutor(max_workers=4) as pool:
                resps = list(pool.map(_post_sync, concurrent_payloads))
            for r in resps:
                self.assertEqual(r.status_code, 200, r.text)

            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute(
                        "SELECT step_count, COUNT(*) FROM public.user_daily_steps WHERE user_id = %s::uuid AND activity_date = %s GROUP BY step_count",
                        (user_c, yday),
                    )
                    rows = cur.fetchall()
                    self.assertEqual(len(rows), 1)
                    self.assertEqual(rows[0][0], 9500)
            finally:
                conn.close()

    def test_03_admin_config_progress_thresholds_4d_30d_multi_target(self):
        user_d = self._create_disposable_user("Step User D")
        today = datetime.now(IST).date()
        t_base = datetime(today.year, today.month, today.day, 0, 0, 10, tzinfo=IST)

        with TestClient(app) as client:
            # Invalid STEP_COUNT admin configs rejected (COUNT aggregation or invalid source_filter)
            self._as_admin()
            bad_agg = _step_challenge_payload(target_steps=10000, title="Bad Agg")
            bad_agg["activities"][0]["aggregation"] = "COUNT"
            self.assertEqual(client.post("/api/challenges-v2/admin/instances", json=bad_agg).status_code, 422)

            bad_filter = _step_challenge_payload(target_steps=10000, title="Bad Filter")
            bad_filter["activities"][0]["source_filter"] = {"source": "FITBIT"}
            self.assertEqual(client.post("/api/challenges-v2/admin/instances", json=bad_filter).status_code, 422)

            # Create & publish simultaneous 4D (5k, 10k, 15k) and 30D (10k TOTAL_DAYS) challenges
            cid_5k = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=5000, title=f"5K 4D {uuid.uuid4().hex[:5]}"))
            cid_10k = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"10K 4D {uuid.uuid4().hex[:5]}"))
            cid_15k = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=15000, title=f"15K 4D {uuid.uuid4().hex[:5]}"))
            cid_30d = self._create_and_publish(client, _step_challenge_payload(duration_days=30, target_steps=10000, title=f"10K 30D {uuid.uuid4().hex[:5]}", completion_mode="TOTAL_DAYS"))

            self._as_user(user_d)
            for cid in (cid_5k, cid_10k, cid_15k, cid_30d):
                self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            self.assertEqual(len(client.get(f"/api/challenges-v2/official/{cid_30d}/progress").json()["days"]), 30)

            # 1. Sync 5,000 steps -> 5k completed (100%), 10k 50%, 15k 33%
            s1 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 5000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (t_base + timedelta(seconds=10)).isoformat()})
            self.assertEqual(s1.status_code, 200, s1.text)
            upd1 = {u["challenge_id"]: u for u in s1.json()["challenge_updates"]}
            self.assertTrue(upd1[cid_5k]["is_completed"])
            self.assertEqual(upd1[cid_5k]["remaining_steps"], 0)
            self.assertFalse(upd1[cid_10k]["is_completed"])
            self.assertEqual(upd1[cid_10k]["progress_percentage"], 50)
            self.assertEqual(upd1[cid_10k]["remaining_steps"], 5000)

            # Verify progress endpoint for 10k (50%, IN_PROGRESS, overall 0%)
            p10 = client.get(f"/api/challenges-v2/official/{cid_10k}/progress").json()
            self.assertEqual(p10["duration_days"], 4)
            self.assertEqual(p10["completed_days"], 0)
            self.assertEqual(p10["progress_percentage"], 0)
            self.assertEqual(p10["status"], "ONGOING")
            self.assertIsNotNone(p10["last_synced_at"])
            d1_act = p10["days"][0]["activities"][0]
            self.assertEqual(d1_act["current_value"], 5000)
            self.assertEqual(d1_act["remaining_value"], 5000)
            self.assertEqual(d1_act["progress_percentage"], 50)
            self.assertEqual(d1_act["status"], "IN_PROGRESS")
            self.assertFalse(d1_act["is_completed"])

            # 2. Sync 9,999 steps -> NOT 100%, remains incomplete (< target)
            s2 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 9999, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (t_base + timedelta(seconds=20)).isoformat()})
            self.assertEqual(s2.status_code, 200)
            upd2 = {u["challenge_id"]: u for u in s2.json()["challenge_updates"]}
            self.assertFalse(upd2[cid_10k]["is_completed"])
            self.assertEqual(upd2[cid_10k]["remaining_steps"], 1)
            self.assertEqual(upd2[cid_10k]["progress_percentage"], 99)

            # 3. Sync 10,000 steps -> 10k Day 1 COMPLETED, 25% overall
            s3 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 10000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (t_base + timedelta(seconds=30)).isoformat()})
            self.assertEqual(s3.status_code, 200)
            p10_done = client.get(f"/api/challenges-v2/official/{cid_10k}/progress").json()
            self.assertEqual(p10_done["days"][0]["status"], "COMPLETED")
            self.assertEqual(p10_done["completed_days"], 1)
            self.assertEqual(p10_done["current_streak"], 1)
            self.assertEqual(p10_done["progress_percentage"], 25)
            self.assertTrue(p10_done["days"][0]["activities"][0]["is_completed"])
            self.assertEqual(p10_done["days"][0]["activities"][0]["status"], "COMPLETED")

            # 4. Sync 12,000 steps + duplicate -> still 1 activity log per participant/day, 15k still 80%
            s4 = client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 12000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (t_base + timedelta(seconds=40)).isoformat()})
            self.assertEqual(s4.status_code, 200)
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 12000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (t_base + timedelta(seconds=40)).isoformat()}).json()["sync_status"], "DUPLICATE")
            p15 = client.get(f"/api/challenges-v2/official/{cid_15k}/progress").json()
            self.assertEqual(p15["days"][0]["activities"][0]["current_value"], 12000)
            self.assertEqual(p15["days"][0]["activities"][0]["remaining_value"], 3000)
            self.assertEqual(p15["days"][0]["activities"][0]["progress_percentage"], 80)

            # Verify single step snapshot & single activity log row per challenge
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT COUNT(*) FROM public.user_daily_steps WHERE user_id = %s::uuid AND activity_date = %s", (user_d, today))
                    self.assertEqual(cur.fetchone()[0], 1)
                    cur.execute("SELECT COUNT(*) FROM public.challenge_activity_logs WHERE challenge_id = %s::uuid AND activity_date = %s", (cid_10k, today))
                    self.assertEqual(cur.fetchone()[0], 1)
            finally:
                conn.close()

    def test_04_streaks_missed_late_sync_first_day_pre_join_expiry_quit_withdrawn(self):
        user_e = self._create_disposable_user("Step User E")
        user_f = self._create_disposable_user("Step User F")
        today = datetime.now(IST).date()
        d1 = today - timedelta(days=3)
        d2 = today - timedelta(days=2)
        d3 = today - timedelta(days=1)

        with TestClient(app) as client:
            # Withdrawn challenge cannot be joined
            cid_w = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=5000, title=f"Withdrawn {uuid.uuid4().hex[:5]}"))
            self._as_admin()
            self.assertEqual(client.post(f"/api/challenges-v2/admin/instances/{cid_w}/withdraw").status_code, 200)
            self._as_user(user_e)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_w}/join").status_code, 404)

            # First-day step policy vs Pre-enrollment date rejection
            # Sync yesterday AND today BEFORE joining cid_pre today
            self._as_user(user_f)
            ts_y = datetime(d3.year, d3.month, d3.day, 15, 0, tzinfo=IST)
            ts_t = datetime(today.year, today.month, today.day, 0, 0, 5, tzinfo=IST)
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": d3.isoformat(), "steps": 12000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_y.isoformat()}).status_code, 200)
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 7000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_t.isoformat()}).status_code, 200)

            cid_pre = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"FirstDay {uuid.uuid4().hex[:5]}"))
            self._as_user(user_f)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_pre}/join").status_code, 200)
            # Immediate progress must credit today's earlier 7,000 steps (first-day MVP policy) and ignore yesterday
            p_first = client.get(f"/api/challenges-v2/official/{cid_pre}/progress").json()
            self.assertEqual(p_first["days"][0]["date"], today.isoformat())
            self.assertEqual(p_first["days"][0]["activities"][0]["current_value"], 7000)

            # Late sync + Missed day + Consecutive 4-day completion + Quit
            cid_streak = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"Streak 4D {uuid.uuid4().hex[:5]}"))
            cid_quit = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"Quit 4D {uuid.uuid4().hex[:5]}"))
            cid_exp = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"Expired 4D {uuid.uuid4().hex[:5]}"))

            self._as_user(user_e)
            for cid in (cid_streak, cid_quit, cid_exp):
                self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Shift cid_streak & cid_quit start to d1 (4 days ending today); shift cid_exp to today-5..today-2 (expired yesterday!)
            d1_start = datetime(d1.year, d1.month, d1.day, 6, 0, tzinfo=IST)
            exp_start = today - timedelta(days=5)
            exp_ts = datetime(exp_start.year, exp_start.month, exp_start.day, 6, 0, tzinfo=IST)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = ANY(%s::uuid[]) AND user_id = %s::uuid",
                            (d1_start, [cid_streak, cid_quit], user_e),
                        )
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (exp_ts, cid_exp, user_e),
                        )
            finally:
                conn.close()

            # Sync Day 1 (10k) and Day 3 (10k), leaving Day 2 missed initially
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": d1.isoformat(), "steps": 10000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": (d1_start + timedelta(hours=10)).isoformat()}).status_code, 200)
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": d3.isoformat(), "steps": 10500, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": datetime(d3.year, d3.month, d3.day, 18, 0, tzinfo=IST).isoformat()}).status_code, 200)

            p_missed = client.get(f"/api/challenges-v2/official/{cid_streak}/progress").json()
            self.assertEqual([d["status"] for d in p_missed["days"]], ["COMPLETED", "MISSED", "COMPLETED", "CURRENT"])
            self.assertEqual(p_missed["current_streak"], 1)

            # Quit cid_quit before syncing Day 2/Day 4
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_quit}/quit").status_code, 200)

            # Late sync Day 2 (d2, 10k) -> fills gap in active cid_streak (streak=3!), does NOT reopen ABORTED cid_quit or EXPIRED cid_exp!
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": d2.isoformat(), "steps": 10000, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": datetime(d2.year, d2.month, d2.day, 20, 0, tzinfo=IST).isoformat()}).status_code, 200)

            # Also late sync cid_exp's last day (today - 2) -> cid_exp MUST remain EXPIRED!
            p_exp_after = client.get(f"/api/challenges-v2/official/{cid_exp}/progress").json()
            self.assertEqual(p_exp_after["status"], "EXPIRED")
            self.assertEqual(p_exp_after["days"][3]["status"], "MISSED")

            p_quit_after = client.get(f"/api/challenges-v2/official/{cid_quit}/progress").json()
            self.assertEqual(p_quit_after["status"], "ABORTED")
            self.assertEqual(p_quit_after["days"][1]["status"], "MISSED")

            # Sync Day 4 (today, 10k) -> completes 4-day streak (100% COMPLETED)
            self.assertEqual(client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 10200, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts_t.isoformat()}).status_code, 200)
            p_done = client.get(f"/api/challenges-v2/official/{cid_streak}/progress").json()
            self.assertEqual(p_done["status"], "COMPLETED")
            self.assertEqual(p_done["enrollment_status"], "COMPLETED")
            self.assertEqual(p_done["progress_percentage"], 100)
            self.assertEqual(p_done["current_streak"], 4)
            self.assertEqual(p_done["longest_streak"], 4)

            # Fresh client simulates server restart -> persists cleanly
            with TestClient(app) as fresh:
                self.assertEqual(fresh.get(f"/api/challenges-v2/official/{cid_streak}/progress").json()["status"], "COMPLETED")

    def test_05_mixed_activity_correction_retain_vs_reverse_timezone_and_recovery(self):
        user_g = self._create_disposable_user("Step User G")
        user_h = self._create_disposable_user("Step User H")
        now_ist = datetime.now(IST)
        today = now_ist.date()
        ts1 = datetime(today.year, today.month, today.day, 0, 0, 5, tzinfo=IST)
        ts2 = datetime(today.year, today.month, today.day, 0, 0, 15, tzinfo=IST)
        ts3 = datetime(today.year, today.month, today.day, 0, 0, 25, tzinfo=IST)

        with TestClient(app) as client:
            # 1. Mixed challenge: 10k steps + Klik Breakfast (REVERSE)
            mixed_payload = {
                "template_id": None,
                "title": f"Mixed Steps+Meal {uuid.uuid4().hex[:5]}",
                "description": "Walk 10k steps and Klik breakfast",
                "duration_days": 1,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "Asia/Kolkata",
                "activity_reversal_policy": "REVERSE",
                "rules": {
                    "schema_version": 1,
                    "minimum_completed_days": 1,
                    "daily_completion_required": True,
                    "completion_rule": {
                        "op": "PERIOD_COUNT",
                        "period": "DAY",
                        "minimum": 1,
                        "condition": {
                            "op": "ALL",
                            "rules": [
                                {"op": "ACTIVITY", "activity_code": "DAILY_STEPS", "period": "DAY"},
                                {"op": "ACTIVITY", "activity_code": "BREAKFAST_SNAP", "period": "DAY"},
                            ],
                        },
                    },
                },
                "activities": [
                    {
                        "activity_code": "DAILY_STEPS",
                        "activity_name": "Walk 10,000 Steps",
                        "source_type": "STEP_COUNT",
                        "source_filter": {},
                        "target_value": 10000,
                        "target_unit": "steps",
                        "aggregation": "MAX",
                        "is_required": True,
                        "is_active": True,
                        "sort_order": 0,
                    },
                    {
                        "activity_code": "BREAKFAST_SNAP",
                        "activity_name": "Breakfast",
                        "source_type": "NUTRITION_DIARY",
                        "source_filter": {"meal_type": "breakfast", "source": "ai_scan"},
                        "target_value": 1,
                        "target_unit": "count",
                        "aggregation": "COUNT",
                        "is_required": True,
                        "is_active": True,
                        "sort_order": 1,
                    },
                ],
            }
            cid_mix = self._create_and_publish(client, mixed_payload)
            cid_ret = self._create_and_publish(
                client,
                _step_challenge_payload(duration_days=1, target_steps=10000, title=f"Retain 1D {uuid.uuid4().hex[:5]}", reversal_policy="RETAIN"),
            )

            # Prepare completed scan inference for user_g Breakfast
            inf_id = str(uuid.uuid4())
            self.created_inference_ids.append(inf_id)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "INSERT INTO public.ai_inferences (id, user_id, session_id, inference_type, model, prompt_version, status, image_url, created_at) "
                            "VALUES (%s::uuid, %s::uuid, %s::uuid, 'nutrition_image', 'gemini-2.5-flash', 'scan-food-v1', 'completed', '/img.jpg', %s)",
                            (inf_id, user_g, str(uuid.uuid4()), now_ist),
                        )
            finally:
                conn.close()

            self._as_user(user_g)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_mix}/join").status_code, 200)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_ret}/join").status_code, 200)

            # Log breakfast (1/2 on mixed)
            self.assertEqual(
                client.post(
                    "/api/nutrition/diary",
                    json={"meal_type": "breakfast", "date": today.isoformat(), "food_item": {"name": "Idli", "calories": 150}, "source": "ai_scan", "inference_id": inf_id},
                ).status_code,
                201,
            )
            self.assertEqual(client.get(f"/api/challenges-v2/official/{cid_mix}/progress").json()["days"][0]["completed_activities"], 1)

            # Sync 10,500 steps -> BOTH cid_mix (2/2, 100%) and cid_ret (100%) complete!
            self.assertEqual(
                client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 10500, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts1.isoformat()}).status_code,
                200,
            )
            self.assertEqual(client.get(f"/api/challenges-v2/official/{cid_mix}/progress").json()["status"], "COMPLETED")
            self.assertEqual(client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()["status"], "COMPLETED")

            # Downward correction to 6,800 steps -> cid_mix (REVERSE) reverts to ONGOING (1/2, 68%); cid_ret (RETAIN) stays COMPLETED!
            self.assertEqual(
                client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 6800, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts2.isoformat()}).status_code,
                200,
            )
            p_mix_rev = client.get(f"/api/challenges-v2/official/{cid_mix}/progress").json()
            self.assertEqual(p_mix_rev["status"], "ONGOING")
            self.assertEqual(p_mix_rev["days"][0]["completed_activities"], 1)
            mix_step_act = [a for a in p_mix_rev["days"][0]["activities"] if a["activity_code"] == "DAILY_STEPS"][0]
            self.assertEqual(mix_step_act["current_value"], 6800)
            self.assertEqual(mix_step_act["progress_percentage"], 68)
            self.assertEqual(mix_step_act["status"], "IN_PROGRESS")

            p_ret_keep = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_ret_keep["status"], "COMPLETED")
            self.assertEqual(p_ret_keep["days"][0]["activities"][0]["status"], "COMPLETED")

            # Further downward correction to 0 steps under REVERSE -> revokes cleanly to 0 PENDING (respects >0 CHECK constraint!)
            self.assertEqual(
                client.post("/api/v1/activity/steps/sync", json={"date": today.isoformat(), "steps": 0, "source": "HEALTH_CONNECT", "timezone": "Asia/Kolkata", "recorded_at": ts3.isoformat()}).status_code,
                200,
            )
            p_mix_zero = client.get(f"/api/challenges-v2/official/{cid_mix}/progress").json()
            mix_zero_act = [a for a in p_mix_zero["days"][0]["activities"] if a["activity_code"] == "DAILY_STEPS"][0]
            self.assertEqual(mix_zero_act["current_value"], 0)
            self.assertEqual(mix_zero_act["status"], "PENDING")

            # 2. Timezone boundary check (isolated user_tz) + reconciliation failure recovery for user_h
            user_tz = self._create_disposable_user("Step User TZ")
            cid_rec = self._create_and_publish(client, _step_challenge_payload(duration_days=4, target_steps=10000, title=f"Recover 4D {uuid.uuid4().hex[:5]}"))
            self._as_user(user_tz)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_rec}/join").status_code, 200)

            # Non-matching timezone snapshot (America/New_York) must NOT cross-credit Asia/Kolkata challenge
            ny_today = datetime.now(ZoneInfo("America/New_York")).date()
            ny_ts = datetime(ny_today.year, ny_today.month, ny_today.day, 0, 0, 5, tzinfo=ZoneInfo("America/New_York"))
            if ny_today == today:
                self.assertEqual(
                    client.post("/api/v1/activity/steps/sync", json={"date": ny_today.isoformat(), "steps": 11000, "source": "APPLE_HEALTHKIT", "timezone": "America/New_York", "recorded_at": ny_ts.isoformat()}).status_code,
                    200,
                )
                p_tz = client.get(f"/api/challenges-v2/official/{cid_rec}/progress").json()
                self.assertEqual(p_tz["days"][0]["activities"][0]["current_value"], 0)

            # Reconciliation failure recovery + UTC->IST midnight boundary on user_h
            self._as_user(user_h)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_rec}/join").status_code, 200)
            yday = today - timedelta(days=1)
            # 18:35 UTC yesterday = 00:05 IST today
            ist_after_midnight_utc = datetime(yday.year, yday.month, yday.day, 18, 35, tzinfo=timezone.utc)
            if ist_after_midnight_utc <= datetime.now(timezone.utc):
                with patch.object(activity_routes, "reconcile_step_challenges", side_effect=RuntimeError("simulated transient reconcile error")):
                    r_fail = client.post(
                        "/api/v1/activity/steps/sync",
                        json={
                            "date": today.isoformat(),
                            "steps": 10000,
                            "source": "HEALTH_CONNECT",
                            "timezone": "Asia/Kolkata",
                            "recorded_at": ist_after_midnight_utc.isoformat(),
                        },
                    )
                self.assertEqual(r_fail.status_code, 200, r_fail.text)
                self.assertEqual(r_fail.json()["sync_status"], "SYNCED_PENDING_RECONCILIATION")
                self.assertEqual(r_fail.json()["steps"], 10000)

                # Read-through recovery via GET /progress recovers without user re-syncing!
                p_recovered = client.get(f"/api/challenges-v2/official/{cid_rec}/progress").json()
                self.assertEqual(p_recovered["days"][0]["status"], "COMPLETED")
                self.assertEqual(p_recovered["days"][0]["activities"][0]["current_value"], 10000)
                self.assertEqual(p_recovered["completed_days"], 1)

                # Also test failure injection on downward correction -> auto-recovered on GET /progress!
                with patch.object(activity_routes, "reconcile_step_challenges", side_effect=RuntimeError("simulated transient downward error")):
                    r_fail_down = client.post(
                        "/api/v1/activity/steps/sync",
                        json={
                            "date": today.isoformat(),
                            "steps": 4500,
                            "source": "HEALTH_CONNECT",
                            "timezone": "Asia/Kolkata",
                            "recorded_at": (ist_after_midnight_utc + timedelta(minutes=10)).isoformat(),
                        },
                    )
                self.assertEqual(r_fail_down.status_code, 200)
                self.assertEqual(r_fail_down.json()["sync_status"], "SYNCED_PENDING_RECONCILIATION")
                self.assertEqual(r_fail_down.json()["steps"], 4500)

                p_down_rec = client.get(f"/api/challenges-v2/official/{cid_rec}/progress").json()
                self.assertEqual(p_down_rec["days"][0]["status"], "CURRENT")
                self.assertEqual(p_down_rec["days"][0]["activities"][0]["current_value"], 4500)
                self.assertEqual(p_down_rec["completed_days"], 0)

    def test_06_step_9999_boundary_log_semantics_and_retain_policy(self):
        """Verify 9,999-step boundary, log COMPLETED semantics, and RETAIN policy on downward correction."""
        from psycopg2.extras import RealDictCursor

        user_boundary = self._create_disposable_user("Step Boundary 9999")
        user_retain = self._create_disposable_user("Step Retain User")

        now_ist = datetime.now(IST)
        today = now_ist.date()
        base_ts = max(
            datetime.combine(today, datetime.min.time(), tzinfo=IST),
            now_ist - timedelta(minutes=30),
        )

        with TestClient(app) as client:
            cid_rev = self._create_and_publish(
                client,
                _step_challenge_payload(
                    duration_days=4,
                    target_steps=10000,
                    title="10K Boundary Reverse",
                    reversal_policy="REVERSE",
                ),
            )
            cid_ret = self._create_and_publish(
                client,
                _step_challenge_payload(
                    duration_days=4,
                    target_steps=10000,
                    title="10K Retain Policy",
                    reversal_policy="RETAIN",
                ),
            )

            # 1) 9,999-step boundary: incomplete at API and DB aggregate level
            self._as_user(user_boundary)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_rev}/join").status_code, 200)

            r_9999 = client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 9999,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": base_ts.isoformat(),
                },
            )
            self.assertEqual(r_9999.status_code, 200, r_9999.text)
            self.assertEqual(r_9999.json()["steps"], 9999)

            p_9999 = client.get(f"/api/challenges-v2/official/{cid_rev}/progress").json()
            self.assertEqual(p_9999["status"], "ONGOING")
            self.assertEqual(p_9999["enrollment_status"], "ACTIVE")
            self.assertEqual(p_9999["completed_days"], 0)
            self.assertEqual(p_9999["current_streak"], 0)
            self.assertEqual(p_9999["progress_percentage"], 0)
            day0_9999 = p_9999["days"][0]
            self.assertEqual(day0_9999["status"], "CURRENT")
            self.assertEqual(day0_9999["completed_activities"], 0)
            act_9999 = day0_9999["activities"][0]
            self.assertEqual(act_9999["current_value"], 9999)
            self.assertEqual(act_9999["target_value"], 10000)
            self.assertEqual(act_9999["remaining_value"], 1)
            self.assertEqual(act_9999["progress_percentage"], 99)
            self.assertFalse(act_9999["is_completed"])
            self.assertEqual(act_9999["status"], "IN_PROGRESS")

            # Verify PostgreSQL semantics: challenge_activity_logs.status='COMPLETED' represents
            # an active non-revoked log row (completed_value=9999), while daily/overall progress remain incomplete.
            conn = _get_connection()
            try:
                with conn.cursor(cursor_factory=RealDictCursor) as cur:
                    cur.execute(
                        """
                        SELECT l.status AS log_status,
                               l.completed_value,
                               dp.is_completed AS dp_completed,
                               p.status AS part_status,
                               p.progress AS part_progress
                          FROM public.challenge_participants p
                          JOIN public.challenge_activity_logs l
                            ON l.participant_id = p.id
                           AND l.activity_date = %s
                          LEFT JOIN public.challenge_daily_progress dp
                            ON dp.participant_id = p.id
                           AND dp.activity_date = %s
                         WHERE p.challenge_id = %s::uuid
                           AND p.user_id = %s::uuid
                        """,
                        (today, today, cid_rev, user_boundary),
                    )
                    row_9999 = cur.fetchone()
            finally:
                conn.close()
            self.assertIsNotNone(row_9999)
            self.assertEqual(row_9999["log_status"], "COMPLETED")
            self.assertEqual(float(row_9999["completed_value"]), 9999.0)
            self.assertFalse(row_9999["dp_completed"])
            self.assertEqual(row_9999["part_status"], "ACTIVE")
            self.assertEqual(float(row_9999["part_progress"]), 0.0)

            # Crossing 9,999 -> 10,000 completes Day 1
            r_10000 = client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 10000,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=2)).isoformat(),
                },
            )
            self.assertEqual(r_10000.status_code, 200, r_10000.text)
            p_10000 = client.get(f"/api/challenges-v2/official/{cid_rev}/progress").json()
            self.assertEqual(p_10000["completed_days"], 1)
            self.assertEqual(p_10000["current_streak"], 1)
            self.assertEqual(p_10000["progress_percentage"], 25)
            self.assertEqual(p_10000["days"][0]["status"], "COMPLETED")
            self.assertEqual(p_10000["days"][0]["completed_activities"], 1)
            self.assertTrue(p_10000["days"][0]["activities"][0]["is_completed"])
            self.assertEqual(p_10000["days"][0]["activities"][0]["remaining_value"], 0)
            self.assertEqual(p_10000["days"][0]["activities"][0]["progress_percentage"], 100)
            self.assertEqual(p_10000["days"][0]["activities"][0]["status"], "COMPLETED")

            # 2) RETAIN policy verification: pre-completion correction vs post-completion downward correction
            self._as_user(user_retain)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_ret}/join").status_code, 200)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_rev}/join").status_code, 200)

            # Before completion: 6,800 -> 5,000 updates normally because Day 1 is not yet completed
            client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 6800,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=4)).isoformat(),
                },
            )
            p_pre_6800 = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_pre_6800["days"][0]["activities"][0]["status"], "IN_PROGRESS")
            self.assertEqual(p_pre_6800["days"][0]["activities"][0]["current_value"], 6800)

            client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 5000,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=6)).isoformat(),
                },
            )
            p_pre_5000 = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_pre_5000["days"][0]["activities"][0]["current_value"], 5000)
            self.assertEqual(p_pre_5000["days"][0]["activities"][0]["status"], "IN_PROGRESS")

            # Complete target (10,500)
            client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 10500,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=8)).isoformat(),
                },
            )
            p_ret_done = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_ret_done["days"][0]["status"], "COMPLETED")
            self.assertEqual(p_ret_done["days"][0]["activities"][0]["current_value"], 10500)

            # Downward correction to 6,800 (below 10,000): raw steps update to 6,800; RETAIN stays COMPLETED at 10,500;
            # REVERSE reverses back to 6,800 IN_PROGRESS
            client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 6800,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=10)).isoformat(),
                },
            )
            today_6800 = client.get("/api/v1/activity/steps/today?timezone=Asia/Kolkata").json()
            self.assertEqual(today_6800["steps"], 6800)

            p_ret_6800 = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_ret_6800["days"][0]["status"], "COMPLETED")
            self.assertTrue(p_ret_6800["days"][0]["activities"][0]["is_completed"])
            self.assertEqual(p_ret_6800["days"][0]["activities"][0]["current_value"], 10500)
            self.assertEqual(p_ret_6800["progress_percentage"], 25)
            self.assertEqual(p_ret_6800["completed_days"], 1)

            p_rev_6800 = client.get(f"/api/challenges-v2/official/{cid_rev}/progress").json()
            self.assertEqual(p_rev_6800["days"][0]["status"], "CURRENT")
            self.assertFalse(p_rev_6800["days"][0]["activities"][0]["is_completed"])
            self.assertEqual(p_rev_6800["days"][0]["activities"][0]["current_value"], 6800)
            self.assertEqual(p_rev_6800["progress_percentage"], 0)

            # Extreme downward correction to 0: raw steps=0, RETAIN still COMPLETED at 10,500
            client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 0,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": (base_ts + timedelta(minutes=12)).isoformat(),
                },
            )
            self.assertEqual(client.get("/api/v1/activity/steps/today?timezone=Asia/Kolkata").json()["steps"], 0)
            p_ret_0 = client.get(f"/api/challenges-v2/official/{cid_ret}/progress").json()
            self.assertEqual(p_ret_0["days"][0]["status"], "COMPLETED")
            self.assertEqual(p_ret_0["days"][0]["activities"][0]["current_value"], 10500)
            self.assertEqual(p_ret_0["completed_days"], 1)

    def test_07_four_day_completion_with_controlled_app_clock(self):
        """Verify full 4-day challenge completion & Day 5 expiry using controlled app clock (no OS clock changes)."""
        from psycopg2.extras import RealDictCursor

        user_4d = self._create_disposable_user("Step 4-Day Completer")
        user_exp = self._create_disposable_user("Step Expired User")

        now_real_ist = datetime.now(IST)
        day1_date = now_real_ist.date()
        clock = [
            datetime(day1_date.year, day1_date.month, day1_date.day, 10, 0, tzinfo=IST).astimezone(timezone.utc)
        ]

        with TestClient(app) as client:
            with patch.object(official_challenge_activity_svc, "current_utc_now", side_effect=lambda: clock[0]):
                cid_4d = self._create_and_publish(
                    client,
                    _step_challenge_payload(
                        duration_days=4,
                        target_steps=10000,
                        title="4-Day Controlled Clock 10K",
                        completion_mode="STREAK",
                    ),
                )

                # Enroll both users on Day 1
                for uid in (user_4d, user_exp):
                    self._as_user(uid)
                    self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_4d}/join").status_code, 200)

                daily_steps = [10000, 10250, 10001, 12000]
                for idx, step_target in enumerate(daily_steps, start=1):
                    d_local = day1_date + timedelta(days=idx - 1)
                    clock[0] = datetime(d_local.year, d_local.month, d_local.day, 12, 0, tzinfo=IST).astimezone(timezone.utc)
                    rec_ts = clock[0] - timedelta(minutes=5)

                    # user_exp stops completing after Day 2
                    if idx <= 2:
                        self._as_user(user_exp)
                        r_exp = client.post(
                            "/api/v1/activity/steps/sync",
                            json={
                                "date": d_local.isoformat(),
                                "steps": 10000,
                                "source": "HEALTH_CONNECT",
                                "timezone": "Asia/Kolkata",
                                "recorded_at": rec_ts.isoformat(),
                            },
                        )
                        self.assertEqual(r_exp.status_code, 200, r_exp.text)

                    self._as_user(user_4d)
                    r_sync = client.post(
                        "/api/v1/activity/steps/sync",
                        json={
                            "date": d_local.isoformat(),
                            "steps": step_target,
                            "source": "HEALTH_CONNECT",
                            "timezone": "Asia/Kolkata",
                            "recorded_at": rec_ts.isoformat(),
                        },
                    )
                    self.assertEqual(r_sync.status_code, 200, r_sync.text)

                    prog = client.get(f"/api/challenges-v2/official/{cid_4d}/progress").json()
                    self.assertEqual(len(prog["days"]), 4)
                    self.assertEqual(prog["completed_days"], idx)
                    self.assertEqual(prog["current_streak"], idx)
                    self.assertEqual(prog["progress_percentage"], idx * 25)
                    self.assertEqual(prog["days"][idx - 1]["status"], "COMPLETED")
                    self.assertEqual(prog["days"][idx - 1]["completed_activities"], 1)
                    self.assertTrue(prog["days"][idx - 1]["activities"][0]["is_completed"])
                    self.assertEqual(prog["status"], "COMPLETED" if idx == 4 else "ONGOING")
                    if idx == 4:
                        self.assertEqual(prog["longest_streak"], 4)

                # Verify PostgreSQL participant & 4 daily progress rows for user_4d
                conn = _get_connection()
                try:
                    with conn.cursor(cursor_factory=RealDictCursor) as cur:
                        cur.execute(
                            """
                            SELECT id::text AS participant_id, status, progress
                              FROM public.challenge_participants
                             WHERE challenge_id = %s::uuid AND user_id = %s::uuid
                            """,
                            (cid_4d, user_4d),
                        )
                        p_row = cur.fetchone()
                        cur.execute(
                            """
                            SELECT activity_date, is_completed, current_streak, longest_streak, completed_at
                              FROM public.challenge_daily_progress
                             WHERE participant_id = %s::uuid
                             ORDER BY activity_date ASC
                            """,
                            (p_row["participant_id"],),
                        )
                        dp_rows = cur.fetchall()
                        cur.execute(
                            """
                            SELECT COUNT(*) AS cnt, COALESCE(SUM(completed_value), 0) AS total_steps
                              FROM public.challenge_activity_logs
                             WHERE participant_id = %s::uuid AND status = 'COMPLETED'
                            """,
                            (p_row["participant_id"],),
                        )
                        cal_row = cur.fetchone()
                finally:
                    conn.close()

                self.assertEqual(p_row["status"], "COMPLETED")
                self.assertEqual(float(p_row["progress"]), 1.0)
                self.assertEqual(int(cal_row["cnt"]), 4)
                self.assertEqual(int(cal_row["total_steps"]), sum(daily_steps))
                self.assertEqual(len(dp_rows), 4)
                self.assertTrue(all(r["is_completed"] and r["completed_at"] is not None for r in dp_rows))
                self.assertEqual(int(dp_rows[-1]["current_streak"]), 4)
                self.assertEqual(int(dp_rows[-1]["longest_streak"]), 4)

                # Day 5: user_exp stays EXPIRED at 50%, user_4d remains COMPLETED at 100%
                day5 = day1_date + timedelta(days=4)
                clock[0] = datetime(day5.year, day5.month, day5.day, 12, 0, tzinfo=IST).astimezone(timezone.utc)
                self._as_user(user_exp)
                p_exp = client.get(f"/api/challenges-v2/official/{cid_4d}/progress").json()
                self.assertEqual(p_exp["status"], "EXPIRED")
                self.assertEqual(p_exp["completed_days"], 2)
                self.assertEqual(p_exp["progress_percentage"], 50)

                self._as_user(user_4d)
                p_done = client.get(f"/api/challenges-v2/official/{cid_4d}/progress").json()
                self.assertEqual(p_done["status"], "COMPLETED")
                self.assertEqual(p_done["progress_percentage"], 100)

    def test_08_orphan_participant_prevention_and_account_erasure_integrity(self):
        """Verify FK protection, safe ordered account erasure, send_challenge guard, and strict canonical resolution."""
        from psycopg2.extras import RealDictCursor

        user_del = self._create_disposable_user("Step Erasure User")
        today = datetime.now(IST).date()
        rec_ts = datetime.now(timezone.utc) - timedelta(minutes=5)

        with TestClient(app) as client:
            cid_int = self._create_and_publish(
                client,
                _step_challenge_payload(
                    duration_days=4,
                    target_steps=10000,
                    title="Integrity Erasure 10K",
                ),
            )
            self._as_user(user_del)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_int}/join").status_code, 200)
            r_sync = client.post(
                "/api/v1/activity/steps/sync",
                json={
                    "date": today.isoformat(),
                    "steps": 6800,
                    "source": "HEALTH_CONNECT",
                    "timezone": "Asia/Kolkata",
                    "recorded_at": rec_ts.isoformat(),
                },
            )
            self.assertEqual(r_sync.status_code, 200)

        # 1) Direct out-of-order DELETE FROM public.profiles is blocked by fk_challenge_participants_user_profile
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                with self.assertRaises(psycopg2.IntegrityError):
                    cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (user_del,))
                conn.rollback()
        finally:
            conn.close()

        # 2) Out-of-order auth erasure raises before removing user_identity_links
        with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
            with self.assertRaises(RuntimeError):
                account_erasure_svc.execute_erasure_domain(user_del, "auth")

            # 3) Proper domain order clears logs, daily progress, participants, counter, steps, links, profile
            account_erasure_svc.execute_erasure_domain(user_del, "social_graph")
            account_erasure_svc.execute_erasure_domain(user_del, "fitness")
            account_erasure_svc.execute_erasure_domain(user_del, "auth")
            account_erasure_svc.execute_erasure_domain(user_del, "profile")

        conn = _get_connection()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT
                        (SELECT COUNT(*) FROM public.challenge_participants WHERE user_id = %s::uuid) AS cp_cnt,
                        (SELECT COUNT(*) FROM public.challenge_activity_logs WHERE participant_id IN (SELECT id FROM public.challenge_participants WHERE user_id = %s::uuid)) AS cal_cnt,
                        (SELECT COUNT(*) FROM public.user_daily_steps WHERE user_id = %s::uuid) AS uds_cnt,
                        (SELECT COUNT(*) FROM public.user_identity_links WHERE canonical_user_id = %s::uuid) AS uil_cnt,
                        (SELECT COUNT(*) FROM public.profiles WHERE id = %s::uuid) AS prof_cnt,
                        (SELECT current_joined_count FROM public.challenge_counter WHERE challenge_id = %s::uuid) AS joined_cnt,
                        (SELECT COUNT(*) FROM public.challenge_participants cp LEFT JOIN public.profiles p ON p.id = cp.user_id WHERE p.id IS NULL) AS orphan_cnt
                    """,
                    (user_del, user_del, user_del, user_del, user_del, cid_int),
                )
                counts = cur.fetchone()
        finally:
            conn.close()

        self.assertEqual(int(counts["cp_cnt"]), 0)
        self.assertEqual(int(counts["cal_cnt"]), 0)
        self.assertEqual(int(counts["uds_cnt"]), 0)
        self.assertEqual(int(counts["uil_cnt"]), 0)
        self.assertEqual(int(counts["prof_cnt"]), 0)
        self.assertEqual(int(counts["joined_cnt"]), 0)
        self.assertEqual(int(counts["orphan_cnt"]), 0)

        # 4) Strict canonical resolution remains unweakened & send_challenge blocks unmapped buddies
        unmapped_friend = str(uuid.uuid4())
        tmpl_id = str(uuid.uuid4())
        unmapped_email = f"unmapped-{unmapped_friend[:8]}@example.test"
        with self.assertRaises(CanonicalIdentityLookupError):
            _enrich_participants([{"user_id": unmapped_friend}])

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (unmapped_friend, unmapped_email))
                    cur.execute(
                        "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                        (unmapped_friend, unmapped_email, "Unmapped Friend"),
                    )
                    cur.execute(
                        "INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')",
                        (self.user_a, unmapped_friend),
                    )
                    cur.execute(
                        "INSERT INTO public.challenge_templates (id, title) VALUES (%s::uuid, %s)",
                        (tmpl_id, "Disposable Social Template"),
                    )

            with TestClient(app) as client:
                self._as_user(self.user_a)
                r_send = client.post(
                    "/api/challenges-v2/send",
                    json={"template_id": tmpl_id, "friend_ids": [unmapped_friend]},
                )
                self.assertEqual(r_send.status_code, 400, r_send.text)
                err_payload = r_send.json()
                err_msg = err_payload.get("detail") or err_payload.get("error", {}).get("message", "")
                self.assertIn("identity mapping", err_msg.lower())

            with conn.cursor() as cur:
                cur.execute(
                    "SELECT COUNT(*) FROM public.challenge_participants WHERE user_id = %s::uuid",
                    (unmapped_friend,),
                )
                self.assertEqual(cur.fetchone()[0], 0)
        finally:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "DELETE FROM public.buddies WHERE user_id = %s::uuid OR buddy_id = %s::uuid",
                        (unmapped_friend, unmapped_friend),
                    )
                    cur.execute("DELETE FROM public.challenge_templates WHERE id = %s::uuid", (tmpl_id,))
                    cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (unmapped_friend,))
                    cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (unmapped_friend,))
            conn.close()


if __name__ == "__main__":
    unittest.main()
