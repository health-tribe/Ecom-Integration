"""Phase 1 Universal Challenge Engine (UCGE) tests.

Covers rule evaluation (ALL, ANY, AT_LEAST, nested), daily/weekly/cumulative
targets, required/optional activities, STREAK vs TOTAL_DAYS, resets_streak_on_miss,
terminates_on_miss, deterministic expiry/FAILED lifecycle, RETAIN vs REVERSE,
nutrition UTC-vs-IST timezone boundaries, publish configuration safety, and
canonical alias parity on /overview.
"""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import unittest
from unittest.mock import patch
import uuid
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.challenges import get_current_user, require_admin_role
import routers.activity as activity_routes
import services.official_challenge_activity as oca_svc
from workers.official_challenge_lifecycle_worker import reconcile_official_challenge_lifecycles
from services.universal_challenge_engine import evaluate_activities
from services.universal_completion_rules import (
    evaluate_completion_rule,
    evaluate_daily_condition,
    evaluate_rule_progress,
    extract_daily_condition,
)

IST = ZoneInfo("Asia/Kolkata")


class TestUCGEPhase1Unit(unittest.TestCase):
    """Pure unit tests for Universal Rule Engine, daily extraction, and progress."""

    def test_all_any_at_least_and_nested_daily_rules(self):
        rule = {
            "op": "PERIOD_COUNT",
            "period": "DAY",
            "minimum": 2,
            "condition": {
                "op": "ALL",
                "rules": [
                    {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                    {
                        "op": "ANY",
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "BREAKFAST", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "DINNER", "period": "DAY"},
                        ],
                    },
                ],
            },
        }
        daily_cond = extract_daily_condition({"schema_version": 1, "completion_rule": rule})
        self.assertIsNotNone(daily_cond)

        day1 = date(2026, 12, 1)
        # STEPS + BREAKFAST -> True (2/2)
        done, comp, req = evaluate_daily_condition(
            daily_cond, {"STEPS": True, "BREAKFAST": True, "DINNER": False}, day1
        )
        self.assertTrue(done)
        self.assertEqual((comp, req), (2, 2))

        # STEPS only -> False (1/2)
        done2, comp2, req2 = evaluate_daily_condition(
            daily_cond, {"STEPS": True, "BREAKFAST": False, "DINNER": False}, day1
        )
        self.assertFalse(done2)
        self.assertEqual((comp2, req2), (1, 2))

        # AT_LEAST(2 of 3)
        at_least = {
            "op": "AT_LEAST",
            "minimum": 2,
            "rules": [
                {"op": "ACTIVITY", "activity_code": "A", "period": "DAY"},
                {"op": "ACTIVITY", "activity_code": "B", "period": "DAY"},
                {"op": "ACTIVITY", "activity_code": "C", "period": "DAY"},
            ],
        }
        done3, comp3, req3 = evaluate_daily_condition(at_least, {"A": True, "B": False, "C": True}, day1)
        self.assertTrue(done3)
        self.assertEqual((comp3, req3), (2, 2))

    def test_silent_zero_progress_eliminated_without_completion_rule(self):
        acts = [
            {"activity_code": "STEPS", "is_required": True, "is_active": True},
            {"activity_code": "BONUS", "is_required": False, "is_active": True},
        ]
        daily_cond = extract_daily_condition(
            {"schema_version": 1, "minimum_completed_days": 5}, acts
        )
        self.assertEqual(daily_cond, {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"})

    def test_evaluate_activities_allows_optional_only_when_rule_driven(self):
        acts = [
            {"id": "1", "activity_code": "A", "aggregation": "COUNT", "target_value": 1, "is_required": False, "is_active": True},
            {"id": "2", "activity_code": "B", "aggregation": "COUNT", "target_value": 1, "is_required": False, "is_active": True},
        ]
        res = evaluate_activities(acts, [{"activity_id": "2", "completed_value": 1, "status": "COMPLETED"}])
        self.assertEqual(res["required_activities"], 0)
        self.assertFalse(res["activities"][0]["is_completed"])
        self.assertTrue(res["activities"][1]["is_completed"])

    def test_weekly_and_cumulative_progress_calculation(self):
        day = date(2026, 12, 2)
        weekly_rule = {
            "op": "PERIOD_COUNT",
            "period": "WEEK",
            "minimum": 2,
            "condition": {"op": "ACTIVITY", "activity_code": "WEEK_STEPS", "period": "WEEK"},
        }
        prog_half = evaluate_rule_progress(
            weekly_rule,
            {"DAY": {}, "WEEK": {"2026-W49": {"WEEK_STEPS": True}}, "CHALLENGE": {}},
            as_of_day=day,
        )
        self.assertAlmostEqual(prog_half, 0.5)

        cum_rule = {"op": "ACTIVITY", "activity_code": "TOTAL_STEPS", "period": "CHALLENGE"}
        prog_cum = evaluate_rule_progress(
            cum_rule,
            {"DAY": {}, "WEEK": {}, "CHALLENGE": {"TOTAL_STEPS": False}},
            {("CHALLENGE", "TOTAL_STEPS"): 0.4},
            as_of_day=day,
        )
        self.assertAlmostEqual(prog_cum, 0.4)


class TestUCGEPhase1Integration(unittest.TestCase):
    """DB-backed integration tests against isolated test database."""

    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.alias_id = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_users = [cls.admin_id, cls.user_id, cls.alias_id]

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "UCGE Admin"),
                        (cls.user_id, "UCGE User"),
                        (cls.alias_id, "UCGE Alias"),
                    ):
                        cur.execute(
                            """
                            INSERT INTO auth.users (id, email, is_sso_user, is_anonymous)
                            VALUES (%s::uuid, %s, FALSE, FALSE)
                            ON CONFLICT (id) DO NOTHING
                            """,
                            (uid, f"{uid}@test.local"),
                        )
                        cur.execute(
                            """
                            INSERT INTO public.profiles (id, email, full_name)
                            VALUES (%s::uuid, %s, %s)
                            ON CONFLICT (id) DO NOTHING
                            """,
                            (uid, f"{uid}@test.local", label),
                        )
                    cur.execute(
                        """
                        INSERT INTO public.user_identity_links
                            (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
                        VALUES (%s::uuid, %s::uuid, 'canonical', TRUE, TRUE)
                        ON CONFLICT DO NOTHING
                        """,
                        (cls.alias_id, cls.user_id),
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
                    cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = %s::uuid OR auth_user_id = ANY(%s::uuid[])", (cls.user_id, cls.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def _as_user(self, uid: str | None = None):
        target = uid or self.user_id
        app.dependency_overrides[get_current_user] = lambda: target
        app.dependency_overrides[activity_routes.get_current_user] = lambda: target

    def _create_and_publish(self, payload: dict) -> str:
        self._as_admin()
        r = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(r.status_code, 201, r.text)
        cid = r.json()["challenge_id"]
        self.created_challenges.append(cid)
        rp = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(rp.status_code, 200, rp.text)
        return cid

    def test_01_invalid_configurations_and_publish_safety(self):
        self._as_admin()
        # 1. Nested PERIOD_COUNT rejected at create
        bad_nested = {
            "title": "Bad Nested",
            "duration_days": 7,
            "completion_mode": "TOTAL_DAYS",
            "rules": {
                "schema_version": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "WEEK",
                    "minimum": 1,
                    "condition": {
                        "op": "PERIOD_COUNT",
                        "period": "DAY",
                        "minimum": 2,
                        "condition": {"op": "ACTIVITY", "activity_code": "S", "period": "DAY"},
                    },
                },
            },
            "activities": [{
                "activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT",
                "target_value": 1000, "target_unit": "steps", "aggregation": "MAX",
            }],
        }
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_nested).status_code, 422)

        # 2. STREAK days > duration_days rejected
        bad_streak = {
            "title": "Bad Streak",
            "duration_days": 3,
            "completion_mode": "STREAK",
            "rules": {
                "schema_version": 1,
                "completion_rule": {
                    "op": "STREAK",
                    "days": 5,
                    "condition": {"op": "ACTIVITY", "activity_code": "S", "period": "DAY"},
                },
            },
            "activities": [{
                "activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT",
                "target_value": 1000, "target_unit": "steps", "aggregation": "MAX",
            }],
        }
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_streak).status_code, 422)

        # 3. Contract-only (non-publishable) source_type blocked on publish
        draft_ext = {
            "title": "Contract Only External",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "rules": {"schema_version": 1, "minimum_completed_days": 2},
            "activities": [{
                "activity_code": "E1", "activity_name": "External", "source_type": "EXTERNAL",
                "target_value": 1, "target_unit": "count", "aggregation": "COUNT",
            }],
        }
        rd = self.client.post("/api/challenges-v2/admin/instances", json=draft_ext)
        self.assertEqual(rd.status_code, 201, rd.text)
        cid = rd.json()["challenge_id"]
        self.created_challenges.append(cid)
        rp = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(rp.status_code, 422, rp.text)

    def test_02_mixed_steps_nutrition_any_optional_and_overview_alias(self):
        # Mixed challenge: ANY(DAILY_STEPS, MEAL_LOG) with is_required=False on both,
        # plus optional BONUS_STEPS, 2 days TOTAL_DAYS.
        payload = {
            "title": "Mixed ANY Challenge",
            "duration_days": 4,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 2,
                "resets_streak_on_miss": False,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 2,
                    "condition": {
                        "op": "ANY",
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "DAILY_STEPS", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "MEAL_LOG", "period": "DAY"},
                        ],
                    },
                },
            },
            "activities": [
                {
                    "activity_code": "DAILY_STEPS", "activity_name": "5k Steps",
                    "source_type": "STEP_COUNT", "source_filter": {},
                    "target_value": 5000, "target_unit": "steps", "aggregation": "MAX",
                    "is_required": False, "is_active": True, "sort_order": 0,
                },
                {
                    "activity_code": "MEAL_LOG", "activity_name": "Any Meal",
                    "source_type": "NUTRITION_DIARY", "source_filter": {},
                    "target_value": 1, "target_unit": "meal", "aggregation": "COUNT",
                    "is_required": False, "is_active": True, "sort_order": 1,
                },
            ],
        }
        cid = self._create_and_publish(payload)
        day1 = datetime(2026, 12, 1, 9, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=day1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Overview via linked alias must show is_joined=True
            self._as_user(self.alias_id)
            ov = self.client.get(f"/api/challenges-v2/official/{cid}/overview")
            self.assertEqual(ov.status_code, 200)
            self.assertTrue(ov.json()["is_joined"])

            # Day 1: steps only (5000) -> ANY passes!
            self._as_user(self.user_id)
            rs = self.client.post("/api/v1/activity/steps/sync", json={
                "date": "2026-12-01",
                "steps": 5000,
                "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata",
                "recorded_at": day1.isoformat(),
            })
            self.assertEqual(rs.status_code, 200, rs.text)
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["completed_days"], 1)
            self.assertEqual(prog["days"][0]["status"], "COMPLETED")
            self.assertEqual(prog["progress_percentage"], 50)

            # Reverse steps on Day 1 -> drops to 0 completed
            rs2 = self.client.post("/api/v1/activity/steps/sync", json={
                "date": "2026-12-01",
                "steps": 100,
                "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata",
                "recorded_at": (day1 + timedelta(minutes=5)).isoformat(),
            })
            self.assertEqual(rs2.status_code, 200)
            prog2 = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog2["completed_days"], 0)
            self.assertEqual(prog2["days"][0]["status"], "CURRENT")

    def test_03_terminates_on_miss_and_current_day_not_prematurely_missed(self):
        payload = {
            "title": "Strict Streak Challenge",
            "duration_days": 3,
            "completion_mode": "STREAK",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "required_streak_days": 3,
                "terminates_on_miss": True,
                "resets_streak_on_miss": True,
                "completion_rule": {
                    "op": "STREAK",
                    "days": 3,
                    "condition": {"op": "ACTIVITY", "activity_code": "DAILY_STEPS", "period": "DAY"},
                },
            },
            "activities": [{
                "activity_code": "DAILY_STEPS", "activity_name": "3k Steps",
                "source_type": "STEP_COUNT", "source_filter": {},
                "target_value": 3000, "target_unit": "steps", "aggregation": "MAX",
                "is_required": True, "is_active": True,
            }],
        }
        cid = self._create_and_publish(payload)
        day1 = datetime(2026, 12, 1, 10, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=day1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            # Current day (day 1) with 0 steps must stay ACTIVE (not prematurely missed)
            p1 = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(p1["enrollment_status"], "ACTIVE")
            self.assertEqual(p1["missed_days"], 0)

        # Advance to day 2 without completing day 1 -> terminates_on_miss -> FAILED
        day2 = datetime(2026, 12, 2, 10, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=day2.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            p2 = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(p2["enrollment_status"], "FAILED")
            self.assertEqual(p2["status"], "FAILED")
            self.assertEqual(p2["missed_days"], 1)

    def test_04_deterministic_expiry_and_nutrition_ist_midnight_boundary(self):
        payload = {
            "title": "Midnight IST Nutrition",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 2,
            },
            "activities": [{
                "activity_code": "MEAL_ANY", "activity_name": "Log Meal",
                "source_type": "NUTRITION_DIARY", "source_filter": {},
                "target_value": 1, "target_unit": "meal", "aggregation": "COUNT",
                "is_required": True, "is_active": True,
            }],
        }
        cid = self._create_and_publish(payload)
        # 2026-12-02 01:00 IST == 2026-12-01 19:30 UTC
        early_ist = datetime(2026, 12, 2, 1, 0, tzinfo=IST)
        early_utc = early_ist.astimezone(timezone.utc)
        with patch.object(oca_svc, "current_utc_now", return_value=early_utc):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            # Simulate POST /nutrition/diary omitting date -> UTC date 2026-12-01
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            """
                            INSERT INTO public.nutrition_diary
                                (id, user_id, date, meal_type, name, source, created_at)
                            VALUES (%s::uuid, %s::uuid, %s, 'breakfast', 'Poha', 'manual', %s)
                            """,
                            (str(uuid.uuid4()), self.user_id, early_utc.date(), early_utc),
                        )
            finally:
                conn.close()
            oca_svc.reconcile_nutrition_diary_challenges(user_id=self.user_id, target_date=early_utc.date())
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["completed_days"], 1)
            self.assertEqual(prog["days"][0]["date"], "2026-12-02")
            self.assertEqual(prog["days"][0]["status"], "COMPLETED")

        # Advance past 2-day window -> expires to FAILED enrollment_status (EXPIRED API status)
        after_end = datetime(2026, 12, 5, 10, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=after_end.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            prog_exp = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog_exp["enrollment_status"], "FAILED")
            self.assertEqual(prog_exp["status"], "EXPIRED")

    def test_05_nested_and_at_least_e2e_with_truthful_counts(self):
        # Nested rule: ALL(STEPS, ANY(BREAKFAST, DINNER)) + AT_LEAST(2 of 3) tested
        nested_payload = {
            "title": "Nested Steps + Meal",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 1,
                    "condition": {
                        "op": "ALL",
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                            {
                                "op": "ANY",
                                "rules": [
                                    {"op": "ACTIVITY", "activity_code": "BF", "period": "DAY"},
                                    {"op": "ACTIVITY", "activity_code": "DIN", "period": "DAY"},
                                ],
                            },
                        ],
                    },
                },
            },
            "activities": [
                {"activity_code": "STEPS", "activity_name": "4k Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 4000, "target_unit": "steps", "aggregation": "MAX", "is_required": False, "is_active": True, "sort_order": 0},
                {"activity_code": "BF", "activity_name": "Breakfast", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "breakfast"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": False, "is_active": True, "sort_order": 1},
                {"activity_code": "DIN", "activity_name": "Dinner", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "dinner"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": False, "is_active": True, "sort_order": 2},
            ],
        }
        cid = self._create_and_publish(nested_payload)
        d1 = datetime.now(IST) + timedelta(seconds=1)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 4000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d1.isoformat(),
            })
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, source, created_at) VALUES (%s::uuid, %s::uuid, %s, 'breakfast', 'Idli', 'manual', %s)",
                            (str(uuid.uuid4()), self.user_id, d1.date(), d1.astimezone(timezone.utc)),
                        )
            finally:
                conn.close()
            oca_svc.reconcile_nutrition_diary_challenges(user_id=self.user_id, target_date=d1.date())
            prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["enrollment_status"], "COMPLETED")
            day0 = prog["days"][0]
            self.assertEqual(day0["rule_completed_count"], 2)
            self.assertEqual(day0["rule_required_count"], 2)
            self.assertEqual(day0["individual_completed_activities"], 2)
            self.assertEqual(day0["individual_total_activities"], 3)

        # AT_LEAST(2 of 3) E2E
        at_least_payload = {
            "title": "AT_LEAST 2 of 3",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 1,
                    "condition": {
                        "op": "AT_LEAST",
                        "minimum": 2,
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "S1", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "S2", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "M1", "period": "DAY"},
                        ],
                    },
                },
            },
            "activities": [
                {"activity_code": "S1", "activity_name": "2k Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 2000, "target_unit": "steps", "aggregation": "MAX", "is_required": False, "is_active": True, "sort_order": 0},
                {"activity_code": "S2", "activity_name": "4k Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 4000, "target_unit": "steps", "aggregation": "MAX", "is_required": False, "is_active": True, "sort_order": 1},
                {"activity_code": "M1", "activity_name": "Lunch", "source_type": "NUTRITION_DIARY", "source_filter": {"meal_type": "lunch"}, "target_value": 1, "target_unit": "meal", "aggregation": "COUNT", "is_required": False, "is_active": True, "sort_order": 2},
            ],
        }
        cid2 = self._create_and_publish(at_least_payload)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid2}/join").status_code, 200)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 4500, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": (d1 + timedelta(minutes=1)).isoformat(),
            })
            prog2 = self.client.get(f"/api/challenges-v2/official/{cid2}/progress").json()
            self.assertEqual(prog2["enrollment_status"], "COMPLETED")
            self.assertEqual(prog2["days"][0]["rule_completed_count"], 2)
            self.assertEqual(prog2["days"][0]["rule_required_count"], 2)

    def test_06_weekly_and_cumulative_targets_e2e(self):
        # Weekly: 10,000 steps total in 1 week (SUM)
        weekly_payload = {
            "title": "Weekly 10k Steps",
            "duration_days": 7,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "WEEK",
                    "minimum": 1,
                    "condition": {"op": "ACTIVITY", "activity_code": "W_STEPS", "period": "WEEK"},
                },
            },
            "activities": [
                {"activity_code": "W_STEPS", "activity_name": "Weekly Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 10000, "target_unit": "steps", "aggregation": "SUM", "is_required": True, "is_active": True},
            ],
        }
        cid_w = self._create_and_publish(weekly_payload)
        # Cumulative: 15,000 steps across challenge (SUM)
        cum_payload = {
            "title": "Cumulative 15k Steps",
            "duration_days": 10,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {
                "schema_version": 1,
                "completion_rule": {"op": "ACTIVITY", "activity_code": "C_STEPS", "period": "CHALLENGE"},
            },
            "activities": [
                {"activity_code": "C_STEPS", "activity_name": "Total Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 15000, "target_unit": "steps", "aggregation": "SUM", "is_required": True, "is_active": True},
            ],
        }
        cid_c = self._create_and_publish(cum_payload)

        d1 = datetime.now(IST) + timedelta(minutes=10)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_w}/join").status_code, 200)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_c}/join").status_code, 200)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 6000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d1.isoformat(),
            })
            pw1 = self.client.get(f"/api/challenges-v2/official/{cid_w}/progress").json()
            pc1 = self.client.get(f"/api/challenges-v2/official/{cid_c}/progress").json()
            self.assertEqual(pw1["enrollment_status"], "ACTIVE")
            self.assertEqual(pw1["progress_percentage"], 60)
            self.assertEqual(pc1["enrollment_status"], "ACTIVE")
            self.assertEqual(pc1["progress_percentage"], 40)

        d2 = d1 + timedelta(days=1)
        with patch.object(oca_svc, "current_utc_now", return_value=d2.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.client.post("/api/v1/activity/steps/sync", json={
                "date": d2.date().isoformat(), "steps": 9000, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": d2.isoformat(),
            })
            pw2 = self.client.get(f"/api/challenges-v2/official/{cid_w}/progress").json()
            pc2 = self.client.get(f"/api/challenges-v2/official/{cid_c}/progress").json()
            self.assertEqual(pw2["enrollment_status"], "COMPLETED")
            self.assertEqual(pw2["progress_percentage"], 100)
            self.assertEqual(pc2["enrollment_status"], "COMPLETED")
            self.assertEqual(pc2["progress_percentage"], 100)

    def test_07_independent_worker_expiry_and_idempotency_without_user_api(self):
        exp_payload = {
            "title": "Worker Expiry Test",
            "duration_days": 2,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "minimum_completed_days": 2},
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 5000, "target_unit": "steps", "aggregation": "MAX", "is_required": True, "is_active": True},
            ],
        }
        term_payload = {
            "title": "Worker Terminates On Miss Test",
            "duration_days": 3,
            "completion_mode": "STREAK",
            "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "required_streak_days": 3, "terminates_on_miss": True},
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 5000, "target_unit": "steps", "aggregation": "MAX", "is_required": True, "is_active": True},
            ],
        }
        cid_exp = self._create_and_publish(exp_payload)
        cid_term = self._create_and_publish(term_payload)

        d1 = datetime(2026, 12, 1, 9, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_exp}/join").status_code, 200)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_term}/join").status_code, 200)
            # On Day 1 (incomplete current day), worker must NOT mark either FAILED
            w1 = reconcile_official_challenge_lifecycles(batch_size=10)
            self.assertEqual(w1["failed"], 0)
            self.assertEqual(w1["errors"], 0)

        # Advance past both windows WITHOUT calling any user API endpoint
        d5 = datetime(2026, 12, 6, 9, 0, tzinfo=IST)
        with patch.object(oca_svc, "current_utc_now", return_value=d5.astimezone(timezone.utc)):
            w2 = reconcile_official_challenge_lifecycles(batch_size=1)
            self.assertGreaterEqual(w2["failed"], 2)
            self.assertEqual(w2["errors"], 0)

            # Repeated worker execution is idempotent
            w3 = reconcile_official_challenge_lifecycles(batch_size=10)
            self.assertEqual(w3["updated"], 0)

            # Verify DB state directly + API distinction after window ends
            self._as_user(self.user_id)
            p_exp = self.client.get(f"/api/challenges-v2/official/{cid_exp}/progress").json()
            p_term = self.client.get(f"/api/challenges-v2/official/{cid_term}/progress").json()
            self.assertEqual(p_exp["enrollment_status"], "FAILED")
            self.assertEqual(p_exp["status"], "EXPIRED")
            self.assertEqual(p_term["enrollment_status"], "FAILED")
            self.assertEqual(p_term["status"], "FAILED")

    def test_08_concurrent_worker_lock_delayed_activity_and_cursor_pagination(self):
        # 1. Delayed valid activity on TOTAL_DAYS challenge (terminates_on_miss=False)
        delayed_payload = {
            "title": "Delayed Sync Challenge",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "minimum_completed_days": 3, "terminates_on_miss": False},
            "activities": [
                {"activity_code": "S", "activity_name": "Steps", "source_type": "STEP_COUNT", "source_filter": {}, "target_value": 5000, "target_unit": "steps", "aggregation": "MAX", "is_required": True, "is_active": True},
            ],
        }
        cid_d = self._create_and_publish(delayed_payload)
        cid_b = self._create_and_publish(delayed_payload)

        d1 = datetime.now(IST) + timedelta(minutes=20)
        with patch.object(oca_svc, "current_utc_now", return_value=d1.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_d}/join").status_code, 200)
            self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_b}/join").status_code, 200)

        # Day 2: sync Day 1 (delayed valid activity) -> Day 1 becomes COMPLETED
        d2 = d1 + timedelta(days=1)
        with patch.object(oca_svc, "current_utc_now", return_value=d2.astimezone(timezone.utc)):
            self._as_user(self.user_id)
            rs = self.client.post("/api/v1/activity/steps/sync", json={
                "date": d1.date().isoformat(), "steps": 5500, "source": "HEALTH_CONNECT",
                "timezone": "Asia/Kolkata", "recorded_at": (d1 + timedelta(minutes=1)).isoformat(),
            })
            self.assertEqual(rs.status_code, 200, rs.text)
            p_del = self.client.get(f"/api/challenges-v2/official/{cid_d}/progress").json()
            self.assertGreaterEqual(p_del["completed_days"], 1)
            self.assertEqual(p_del["days"][0]["status"], "COMPLETED")

        # 2. Bounded batch + cursor pagination (max_batches=1, batch_size=1) does not starve 2nd enrollment
        d5 = d1 + timedelta(days=5)
        with patch.object(oca_svc, "current_utc_now", return_value=d5.astimezone(timezone.utc)):
            # Hold FOR UPDATE lock on cid_d's participant in a separate connection to simulate concurrent sync
            lock_conn = _get_connection()
            try:
                lock_conn.autocommit = False
                with lock_conn.cursor() as lcur:
                    lcur.execute(
                        "SELECT id FROM public.challenge_participants WHERE challenge_id = %s::uuid AND user_id = %s::uuid FOR UPDATE",
                        (cid_d, self.user_id),
                    )
                    # Concurrent worker must NOT block or error (SKIP LOCKED)
                    w_locked = reconcile_official_challenge_lifecycles(batch_size=1, max_batches=1)
                    self.assertEqual(w_locked["errors"], 0)
                lock_conn.rollback()
            finally:
                lock_conn.close()

            # Cursor pagination across batch_size=1, max_batches=1 ticks reaches remaining enrollments
            cursor = None
            total_failed = int(w_locked["failed"])
            for _ in range(5):
                res = reconcile_official_challenge_lifecycles(
                    batch_size=1, max_batches=1, start_after_id=cursor
                )
                total_failed += int(res["failed"])
                cursor = res["next_cursor"]
                if cursor is None:
                    break
            self.assertGreaterEqual(total_failed, 2)
            self.assertIsNone(cursor)
