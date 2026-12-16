"""Phase 2 Universal Activity Tracking Engine (UCGE) focused tests.

Tests the central activity capability registry, publish/config validation,
and adapters for WORKOUT_SESSION, STORY, USER_VITAL, MANUAL, and EXTERNAL
against the isolated healthtribe_test database.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.challenges import get_current_user, require_admin_role
import services.official_challenge_activity as oca_svc
from services.activity_adapters import (
    record_external_official_activity,
    reconcile_story_challenges,
    reconcile_user_vital_challenges,
    reconcile_workout_session_challenges,
    revoke_story_challenges,
    revoke_user_vital_challenges,
)

IST = ZoneInfo("Asia/Kolkata")


class TestUCGEPhase2Adapters(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_users = [cls.admin_id, cls.user_id]
        cls.created_sessions: list[str] = []
        cls.created_stories: list[str] = []
        cls.created_vitals: list[str] = []

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in ((cls.admin_id, "P2 Admin"), (cls.user_id, "P2 User")):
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
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))
                    if cls.created_sessions:
                        cur.execute("DELETE FROM public.workout_sessions WHERE id = ANY(%s::uuid[])", (cls.created_sessions,))
                    if cls.created_stories:
                        cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (cls.created_stories,))
                    if cls.created_vitals:
                        cur.execute("DELETE FROM public.user_vitals WHERE id = ANY(%s::uuid[])", (cls.created_vitals,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def _as_user(self):
        app.dependency_overrides[get_current_user] = lambda: self.user_id

    def _create_and_publish(self, payload: dict) -> str:
        self._as_admin()
        r = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(r.status_code, 201, r.text)
        cid = r.json()["challenge_id"]
        self.created_challenges.append(cid)
        rp = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(rp.status_code, 200, rp.text)
        return cid

    def test_01_capability_registry_and_validation(self):
        self._as_admin()
        reg = self.client.get("/api/challenges-v2/admin/activity-sources")
        self.assertEqual(reg.status_code, 200, reg.text)
        by_type = {s["source_type"]: s for s in reg.json()["sources"]}
        self.assertEqual(set(by_type), {"STEP_COUNT", "NUTRITION_DIARY", "RUNNING_DISTANCE", "WORKOUT_SESSION", "STORY", "USER_VITAL", "MANUAL", "EXTERNAL"})
        self.assertFalse(by_type["EXTERNAL"]["publishable"])
        self.assertEqual(by_type["EXTERNAL"]["capability_status"], "CONTRACT_ONLY")
        for src in ("WORKOUT_SESSION", "STORY", "USER_VITAL", "MANUAL"):
            self.assertTrue(by_type[src]["publishable"])

        # Bad WORKOUT_SESSION metric -> 422
        bad_wo = {
            "title": "Bad Workout Filter", "duration_days": 3, "completion_mode": "TOTAL_DAYS",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "W", "activity_name": "W", "source_type": "WORKOUT_SESSION", "source_filter": {"metric": "bad"}, "target_value": 1, "aggregation": "COUNT"}],
        }
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_wo).status_code, 422)

        # Non-empty MANUAL filter -> 422
        bad_man = {
            "title": "Bad Manual Filter", "duration_days": 3, "completion_mode": "TOTAL_DAYS",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "M", "activity_name": "M", "source_type": "MANUAL", "source_filter": {"foo": "bar"}, "target_value": 1, "aggregation": "COUNT"}],
        }
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_man).status_code, 422)

        # EXTERNAL draft allowed, publish blocked -> 422
        ext_draft = {
            "title": "External Contract", "duration_days": 3, "completion_mode": "TOTAL_DAYS",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "E", "activity_name": "Ext", "source_type": "EXTERNAL", "source_filter": {}, "target_value": 1, "aggregation": "COUNT"}],
        }
        r_ext = self.client.post("/api/challenges-v2/admin/instances", json=ext_draft)
        self.assertEqual(r_ext.status_code, 201, r_ext.text)
        cid_ext = r_ext.json()["challenge_id"]
        self.created_challenges.append(cid_ext)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid_ext}/publish").status_code, 422)

    def test_02_workout_story_and_vital_adapters_multi_challenge_and_reversal(self):
        # 1. Workout Session challenge (duration_minutes >= 20)
        wo_cid = self._create_and_publish({
            "title": "20m Workout", "duration_days": 3, "completion_mode": "TOTAL_DAYS", "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "WO_20M", "activity_name": "20m Workout", "source_type": "WORKOUT_SESSION", "source_filter": {"metric": "duration_minutes"}, "target_value": 20, "target_unit": "min", "aggregation": "SUM"}],
        })
        # 2. Story challenge (audience=challenges, REVERSE)
        st_cid = self._create_and_publish({
            "title": "Share Challenge Story", "duration_days": 3, "completion_mode": "TOTAL_DAYS", "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "SHARE_STORY", "activity_name": "Share Story", "source_type": "STORY", "source_filter": {"audience": "challenges"}, "target_value": 1, "target_unit": "story", "aggregation": "COUNT"}],
        })
        # 3. User Vital challenge (metric_type=water_ml, SUM >= 2000, REVERSE)
        vt_cid = self._create_and_publish({
            "title": "Hydration 2L", "duration_days": 3, "completion_mode": "TOTAL_DAYS", "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [{"activity_code": "WATER_2L", "activity_name": "Drink 2L", "source_type": "USER_VITAL", "source_filter": {"metric_type": "water_ml"}, "target_value": 2000, "target_unit": "ml", "aggregation": "SUM"}],
        })

        now_ist = datetime.now(IST) + timedelta(seconds=1)
        now_utc = now_ist.astimezone(timezone.utc)
        with patch.object(oca_svc, "current_utc_now", return_value=now_utc):
            self._as_user()
            for cid in (wo_cid, st_cid, vt_cid):
                self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            sid = str(uuid.uuid4())
            stid = str(uuid.uuid4())
            vid = str(uuid.uuid4())
            self.created_sessions.append(sid)
            self.created_stories.append(stid)
            self.created_vitals.append(vid)

            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "INSERT INTO public.workout_sessions (id, user_id, status, started_at, completed_at, duration_seconds, total_paused_seconds, metadata) VALUES (%s::uuid, %s::uuid, 'COMPLETED', %s, %s, 1500, 0, '{}'::jsonb)",
                            (sid, self.user_id, now_utc - timedelta(minutes=25), now_utc),
                        )
                        cur.execute(
                            "INSERT INTO public.stories (id, user_id, caption, audience, image_urls, created_at) VALUES (%s::uuid, %s::uuid, 'Done!', 'challenges', '[]'::jsonb, %s)",
                            (stid, self.user_id, now_utc),
                        )
                        cur.execute(
                            "INSERT INTO public.user_vitals (id, user_id, metric_type, value, unit, recorded_at, source) VALUES (%s::uuid, %s::uuid, 'water_ml', 2200, 'ml', %s, 'manual')",
                            (vid, self.user_id, now_utc),
                        )
            finally:
                conn.close()

            reconcile_workout_session_challenges(user_id=self.user_id, session_id=sid)
            # Duplicate call is idempotent
            reconcile_workout_session_challenges(user_id=self.user_id, session_id=sid)
            reconcile_story_challenges(user_id=self.user_id, story_id=stid)
            reconcile_user_vital_challenges(user_id=self.user_id, vital_id=vid)

            for cid in (wo_cid, st_cid, vt_cid):
                p = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
                self.assertEqual(p["enrollment_status"], "COMPLETED")

            # Revoke story & vital under REVERSE -> reverts COMPLETED -> ACTIVE
            revoke_story_challenges(user_id=self.user_id, story_id=stid)
            revoke_user_vital_challenges(user_id=self.user_id, vital_id=vid)
            self.assertEqual(self.client.get(f"/api/challenges-v2/official/{st_cid}/progress").json()["enrollment_status"], "ACTIVE")
            self.assertEqual(self.client.get(f"/api/challenges-v2/official/{vt_cid}/progress").json()["enrollment_status"], "ACTIVE")

    def test_03_manual_check_in_integrity_and_external_contract(self):
        # Mixed challenge: MANUAL + STEP_COUNT
        cid = self._create_and_publish({
            "title": "Manual + Steps", "duration_days": 3, "completion_mode": "TOTAL_DAYS", "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT", "period": "DAY", "minimum": 1,
                    "condition": {"op": "ALL", "rules": [
                        {"op": "ACTIVITY", "activity_code": "CHECKIN", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                    ]},
                },
            },
            "activities": [
                {"activity_code": "CHECKIN", "activity_name": "Meditation", "source_type": "MANUAL", "source_filter": {}, "target_value": 1, "target_unit": "count", "aggregation": "COUNT"},
                {"activity_code": "STEPS", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 1000, "target_unit": "steps", "aggregation": "MAX"},
            ],
        })

        now_ist = datetime.now(IST) + timedelta(seconds=2)
        with patch.object(oca_svc, "current_utc_now", return_value=now_ist.astimezone(timezone.utc)):
            self._as_user()
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Cannot use manual check-in for STEP_COUNT activity -> 422
            bad_ci = self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "STEPS"})
            self.assertEqual(bad_ci.status_code, 422)

            # Future check-in rejected -> 400
            fut_ci = self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={
                "activity_code": "CHECKIN",
                "activity_date": (now_ist.date() + timedelta(days=1)).isoformat(),
            })
            self.assertEqual(fut_ci.status_code, 400)

            # Valid check-in + idempotent duplicate
            ok1 = self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN"})
            self.assertEqual(ok1.status_code, 200, ok1.text)
            self.assertTrue(ok1.json()["inserted"])
            ok2 = self.client.post(f"/api/challenges-v2/official/{cid}/check-in", json={"activity_code": "CHECKIN"})
            self.assertEqual(ok2.status_code, 200)
            self.assertTrue(ok2.json()["duplicate"])

            # Undo check-in under REVERSE
            undo = self.client.delete(f"/api/challenges-v2/official/{cid}/check-in", params={"activity_date": now_ist.date().isoformat()})
            self.assertEqual(undo.status_code, 200)
            self.assertTrue(undo.json()["revoked"])

        # EXTERNAL contract helper raises if source verifier returns None
        with self.assertRaises(ValueError):
            record_external_official_activity(
                challenge_id=cid,
                user_id=self.user_id,
                activity_code="CHECKIN",
                source_reference_id="ext:1",
                verify_source=lambda _c, _u, _r: None,
            )
