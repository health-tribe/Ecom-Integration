from __future__ import annotations

from contextlib import closing
from datetime import datetime, time, timedelta, timezone
import unittest
from unittest.mock import patch
from uuid import uuid4
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
import routers.activity as activity_router
import routers.challenges as challenges_router
import routers.nutrition as nutrition_router
import routers.running as running_router
from schemas.running import GPSPoint, RunningCompleteRequest
import services.official_challenge_activity as oca_svc
from services.running_service import complete_running_session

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


class RunningUcgeRulesTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_ids: list[str] = []
        self.challenge_ids: list[str] = []
        self.admin_id = self._create_user("admin")
        self.user_id = self._create_user("runner")
        for dep in (
            challenges_router.get_current_user,
            activity_router.get_current_user,
            nutrition_router.get_current_user,
            running_router.get_current_user,
        ):
            app.dependency_overrides[dep] = lambda: self.user_id
        app.dependency_overrides[challenges_router.require_admin_role] = lambda: self.admin_id
        self.client = TestClient(app)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    if self.challenge_ids:
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.challenge_ids,))
                    if self.user_ids:
                        cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_events WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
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

    def _create_and_publish(self, payload: dict) -> str:
        res = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(res.status_code, 201, res.text)
        cid = res.json()["challenge_id"]
        self.challenge_ids.append(cid)
        pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub.status_code, 200, pub.text)
        return cid

    def test_01_dynamic_admin_config_schema_validate_and_preview(self) -> None:
        schema_res = self.client.get("/api/challenges-v2/admin/config-schema")
        self.assertEqual(schema_res.status_code, 200, schema_res.text)
        schema = schema_res.json()
        self.assertTrue(schema["gps_running_publishable"])
        self.assertFalse(schema["running_rewards_publishable"])
        self.assertEqual(schema["experience_hints"]["RUNNING_DISTANCE"], "RUNNING")
        sources = {s["source_type"]: s for s in schema["activity_sources"]}
        self.assertIn("RUNNING_DISTANCE", sources)
        self.assertEqual(sources["RUNNING_DISTANCE"]["supported_aggregations"], ["SUM"])
        self.assertTrue(sources["RUNNING_DISTANCE"]["publishable"])

        # Non-reward running challenge validates & previews cleanly
        cid = self._create_and_publish({
            "title": "Admin Preview Run",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "UTC",
            "rules": {
                "schema_version": 1,
                "completion_rule": {
                    "op": "ACTIVITY",
                    "activity_code": "CUMULATIVE_RUN",
                    "period": "CHALLENGE",
                },
            },
            "activities": [{
                "activity_code": "CUMULATIVE_RUN",
                "activity_name": "Run 500m total",
                "source_type": "RUNNING_DISTANCE",
                "target_value": 500,
                "target_unit": "metres",
                "aggregation": "SUM",
            }],
        })
        val_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/validate")
        self.assertEqual(val_res.status_code, 200, val_res.text)
        self.assertTrue(val_res.json()["valid"])

        prev_res = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/preview",
            json={
                "days": [
                    {"day_index": 1, "activities": {"CUMULATIVE_RUN": 250}},
                    {"day_index": 2, "activities": {"CUMULATIVE_RUN": 250}},
                ]
            },
        )
        self.assertEqual(prev_res.status_code, 200, prev_res.text)
        self.assertTrue(prev_res.json()["completion_evaluation"]["is_completed"])

    def test_02_daily_cumulative_consistency_and_streak_rules(self) -> None:
        d1 = (datetime.now(timezone.utc) - timedelta(days=4)).replace(hour=10, minute=0, second=0, microsecond=0)
        d2 = d1 + timedelta(days=1)
        d3 = d1 + timedelta(days=2)

        with patch.object(oca_svc, "current_utc_now", return_value=d1 - timedelta(minutes=5)):
            cid_cum = self._create_and_publish({
                "title": "Cumulative 400m",
                "duration_days": 3,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "UTC",
                "rules": {
                    "schema_version": 1,
                    "completion_rule": {"op": "ACTIVITY", "activity_code": "RUN_TOTAL", "period": "CHALLENGE"},
                },
                "activities": [{
                    "activity_code": "RUN_TOTAL",
                    "activity_name": "400m total",
                    "source_type": "RUNNING_DISTANCE",
                    "target_value": 400,
                    "target_unit": "metres",
                    "aggregation": "SUM",
                }],
            })
            cid_cons = self._create_and_publish({
                "title": "Consistency 2 of 3 Days",
                "duration_days": 3,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "UTC",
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
                    "activity_name": "100m daily",
                    "source_type": "RUNNING_DISTANCE",
                    "target_value": 100,
                    "target_unit": "metres",
                    "aggregation": "SUM",
                }],
            })
            cid_streak = self._create_and_publish({
                "title": "2-Day Streak",
                "duration_days": 3,
                "completion_mode": "STREAK",
                "timezone": "UTC",
                "rules": {
                    "schema_version": 1,
                    "required_streak_days": 2,
                    "daily_completion_required": True,
                    "resets_streak_on_miss": True,
                    "terminates_on_miss": False,
                    "completion_rule": {
                        "op": "STREAK",
                        "days": 2,
                        "condition": {"op": "ACTIVITY", "activity_code": "DAILY_RUN", "period": "DAY"},
                    },
                },
                "activities": [{
                    "activity_code": "DAILY_RUN",
                    "activity_name": "100m daily",
                    "source_type": "RUNNING_DISTANCE",
                    "target_value": 100,
                    "target_unit": "metres",
                    "aggregation": "SUM",
                }],
            })
            for cid in (cid_cum, cid_cons, cid_streak):
                self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        # Day 1 run (~150m)
        with patch.object(oca_svc, "current_utc_now", return_value=d1 + timedelta(minutes=2)):
            r1 = complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=d1,
                    ended_at=d1 + timedelta(seconds=30),
                    points=_gps_pts(d1),
                ),
            )
            self.assertEqual(r1.challenge_sync_status, "SYNCED")

        # Day 2 run (~150m) -> cumulative now ~300m (<400m), consistency=2/2 COMPLETED, streak=2 COMPLETED
        with patch.object(oca_svc, "current_utc_now", return_value=d2 + timedelta(minutes=2)):
            r2 = complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=d2,
                    ended_at=d2 + timedelta(seconds=30),
                    points=_gps_pts(d2, lon_offset=0.0001),
                ),
            )
            self.assertEqual(r2.challenge_sync_status, "SYNCED")
            p_cum = self.client.get(f"/api/challenges-v2/official/{cid_cum}/progress").json()
            p_cons = self.client.get(f"/api/challenges-v2/official/{cid_cons}/progress").json()
            p_streak = self.client.get(f"/api/challenges-v2/official/{cid_streak}/progress").json()
            self.assertEqual(p_cum["status"], "ONGOING")
            self.assertEqual(p_cons["status"], "COMPLETED")
            self.assertEqual(p_streak["status"], "COMPLETED")
            self.assertEqual(p_streak["current_streak"], 2)

        # Day 3 run (~150m) -> cumulative ~450m >= 400m -> COMPLETED
        with patch.object(oca_svc, "current_utc_now", return_value=d3 + timedelta(minutes=2)):
            r3 = complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=d3,
                    ended_at=d3 + timedelta(seconds=30),
                    points=_gps_pts(d3, lon_offset=0.0002),
                ),
            )
            self.assertEqual(r3.challenge_sync_status, "SYNCED")
            p_cum_end = self.client.get(f"/api/challenges-v2/official/{cid_cum}/progress").json()
            self.assertEqual(p_cum_end["status"], "COMPLETED")
            self.assertEqual(p_cum_end["progress_percentage"], 100.0)

    def test_03_multiple_joined_challenges_and_combined_running_steps_meal(self) -> None:
        cid_run = self._create_and_publish({
            "title": "Pure 100m Run",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {"op": "ACTIVITY", "activity_code": "RUN_100", "period": "DAY"},
            },
            "activities": [{
                "activity_code": "RUN_100",
                "activity_name": "Run 100m",
                "source_type": "RUNNING_DISTANCE",
                "target_value": 100,
                "target_unit": "metres",
                "aggregation": "SUM",
            }],
        })
        cid_combo = self._create_and_publish({
            "title": "Run + Steps + Meal Triathlon",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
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
                            {"op": "ACTIVITY", "activity_code": "RUN_100", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "STEPS_5K", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "KLIK_BF", "period": "DAY"},
                        ],
                    },
                },
            },
            "activities": [
                {
                    "activity_code": "RUN_100",
                    "activity_name": "Run 100m",
                    "source_type": "RUNNING_DISTANCE",
                    "target_value": 100,
                    "target_unit": "metres",
                    "aggregation": "SUM",
                },
                {
                    "activity_code": "STEPS_5K",
                    "activity_name": "Walk 5000 steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 5000,
                    "target_unit": "steps",
                    "aggregation": "MAX",
                },
                {
                    "activity_code": "KLIK_BF",
                    "activity_name": "Klik Breakfast",
                    "source_type": "NUTRITION_DIARY",
                    "source_filter": {"meal_type": "breakfast", "source": "ai_scan"},
                    "target_value": 1,
                    "target_unit": "meals",
                    "aggregation": "COUNT",
                },
            ],
        })
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_run}/join").status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_combo}/join").status_code, 200)

        now_utc = datetime.now(timezone.utc)
        today_ist = now_utc.astimezone(IST).date()

        # 1. GPS run (~150m) -> Pure challenge completes, Combined challenge stays ONGOING (1/3 activities)
        t_run = now_utc + timedelta(seconds=1)
        run_res = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t_run,
                ended_at=t_run + timedelta(seconds=30),
                points=_gps_pts(t_run),
            ),
        )
        self.assertEqual(run_res.challenge_sync_status, "SYNCED")
        self.assertEqual(self.client.get(f"/api/challenges-v2/official/{cid_run}/progress").json()["status"], "COMPLETED")
        combo_mid = self.client.get(f"/api/challenges-v2/official/{cid_combo}/progress").json()
        self.assertEqual(combo_mid["status"], "ONGOING")
        self.assertEqual(combo_mid["experience_hint"], "STANDARD")

        # 2. Sync 6000 steps
        step_res = self.client.post(
            "/api/v1/activity/steps/sync",
            json={
                "date": today_ist.isoformat(),
                "steps": 6000,
                "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata",
                "recorded_at": now_utc.isoformat(),
            },
        )
        self.assertEqual(step_res.status_code, 200, step_res.text)

        # 3. Log verified AI breakfast
        inf_id = str(uuid4())
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO public.ai_inferences (
                            id, user_id, session_id, inference_type, model,
                            prompt_version, status, request_data, response_data, created_at
                        )
                        VALUES (%s, %s, %s, 'nutrition_image', 'gemini-test', 'v1', 'completed', '{}'::jsonb, '{"food_detected": true}'::jsonb, %s)
                        """,
                        (inf_id, self.user_id, str(uuid4()), now_utc),
                    )
                    cur.execute(
                        """
                        INSERT INTO public.user_events (user_id, inference_id, event_type, source, event_data, created_at)
                        VALUES (%s, %s, 'food_scan', 'nutrition', '{"status": "completed"}'::jsonb, %s)
                        """,
                        (self.user_id, inf_id, now_utc),
                    )
        meal_res = self.client.post(
            "/api/nutrition/diary",
            json={
                "date": today_ist.isoformat(),
                "meal_type": "breakfast",
                "food_item": {"name": "Oats", "calories": 250},
                "source": "ai_scan",
                "inference_id": inf_id,
            },
        )
        self.assertEqual(meal_res.status_code, 201, meal_res.text)

        combo_end = self.client.get(f"/api/challenges-v2/official/{cid_combo}/progress").json()
        self.assertEqual(combo_end["status"], "COMPLETED")

    def test_04_timezone_midnight_and_enrollment_boundaries(self) -> None:
        base_ist_day = (datetime.now(IST) - timedelta(days=4)).date()
        join_utc = datetime.combine(base_ist_day, time(15, 30), tzinfo=IST).astimezone(timezone.utc)

        with patch.object(oca_svc, "current_utc_now", return_value=join_utc):
            cid = self._create_and_publish({
                "title": "IST Midnight Boundary Run",
                "duration_days": 3,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "Asia/Kolkata",
                "rules": {
                    "schema_version": 1,
                    "minimum_completed_days": 1,
                    "completion_rule": {"op": "ACTIVITY", "activity_code": "DAILY_RUN", "period": "DAY"},
                },
                "activities": [{
                    "activity_code": "DAILY_RUN",
                    "activity_name": "Run 100m",
                    "source_type": "RUNNING_DISTANCE",
                    "target_value": 100,
                    "target_unit": "metres",
                    "aggregation": "SUM",
                }],
            })
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        # 1. Pre-enrollment run (15:20 IST, 10m before join) -> 0 credit
        pre_t = join_utc - timedelta(minutes=10)
        with patch.object(oca_svc, "current_utc_now", return_value=join_utc + timedelta(minutes=1)):
            complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=pre_t,
                    ended_at=pre_t + timedelta(seconds=30),
                    points=_gps_pts(pre_t),
                ),
            )

        # 2. IST midnight boundary: 00:15 IST on base_ist_day+1 (18:45 UTC on base_ist_day)
        ist_midnight_t = datetime.combine(base_ist_day + timedelta(days=1), time(0, 15), tzinfo=IST).astimezone(timezone.utc)
        with patch.object(oca_svc, "current_utc_now", return_value=ist_midnight_t + timedelta(minutes=1)):
            complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=ist_midnight_t,
                    ended_at=ist_midnight_t + timedelta(seconds=30),
                    points=_gps_pts(ist_midnight_t, lon_offset=0.0001),
                ),
            )

        # 3. Post-window run (base_ist_day + 3 days) -> 0 credit
        post_t = datetime.combine(base_ist_day + timedelta(days=3), time(16, 0), tzinfo=IST).astimezone(timezone.utc)
        with patch.object(oca_svc, "current_utc_now", return_value=post_t + timedelta(minutes=1)):
            complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=post_t,
                    ended_at=post_t + timedelta(seconds=30),
                    points=_gps_pts(post_t, lon_offset=0.0002),
                ),
            )

        with patch.object(oca_svc, "current_utc_now", return_value=ist_midnight_t + timedelta(hours=1)):
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
        days_by_date = {d["date"]: d for d in prog["days"]}
        self.assertEqual(days_by_date[base_ist_day.isoformat()]["activities"][0]["achieved_value"], 0)
        self.assertEqual(days_by_date[(base_ist_day + timedelta(days=1)).isoformat()]["status"], "COMPLETED")


if __name__ == "__main__":
    unittest.main()
