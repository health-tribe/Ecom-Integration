"""End-to-end integration tests for the configurable Klik Your Meal Challenge.

Uses disposable local DB records (unique random UUIDs) and cleans up every
created record in tearDownClass. Never modifies existing production/seed rows.
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
import unittest
from unittest.mock import patch
import uuid
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
import routers.nutrition as nutrition_routes
from routers.challenges import get_current_user, require_admin_role
from services.official_challenge_activity import (
    reconcile_nutrition_diary_challenges,
    record_verified_official_activity,
)
from services.universal_completion_rules import evaluate_completion_rule
from services.universal_freeze_engine import calculate_protected_streak

IST = ZoneInfo("Asia/Kolkata")


def _klik_payload(duration_days: int = 4, title: str = "Klik Your Meal") -> dict:
    return {
        "template_id": None,
        "title": title,
        "description": "Capture your breakfast, lunch and dinner using Klik every day.",
        "progress_prompt_text": "Klik your meals today",
        "duration_days": duration_days,
        "completion_mode": "STREAK",
        "timezone": "Asia/Kolkata",
        "activity_reversal_policy": "REVERSE",
        "rules": {
            "schema_version": 1,
            "minimum_completed_days": duration_days,
            "required_streak_days": duration_days,
            "daily_completion_required": True,
            "resets_streak_on_miss": True,
            "terminates_on_miss": False,
            "completion_rule": {
                "op": "STREAK",
                "days": duration_days,
                "condition": {
                    "op": "ALL",
                    "rules": [
                        {"op": "ACTIVITY", "activity_code": "BREAKFAST_SNAP", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "LUNCH_SNAP", "period": "DAY"},
                        {"op": "ACTIVITY", "activity_code": "DINNER_SNAP", "period": "DAY"},
                    ],
                },
            },
        },
        "activities": [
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
                "sort_order": 0,
            },
            {
                "activity_code": "LUNCH_SNAP",
                "activity_name": "Lunch",
                "source_type": "NUTRITION_DIARY",
                "source_filter": {"meal_type": "lunch", "source": "ai_scan"},
                "target_value": 1,
                "target_unit": "count",
                "aggregation": "COUNT",
                "is_required": True,
                "is_active": True,
                "sort_order": 1,
            },
            {
                "activity_code": "DINNER_SNAP",
                "activity_name": "Dinner",
                "source_type": "NUTRITION_DIARY",
                "source_filter": {"meal_type": "dinner", "source": "ai_scan"},
                "target_value": 1,
                "target_unit": "count",
                "aggregation": "COUNT",
                "is_required": True,
                "is_active": True,
                "sort_order": 2,
            },
        ],
    }


class KlikYourMealIntegrationTests(unittest.TestCase):
    created_users: list[str] = []
    created_challenges: list[str] = []
    created_diary_ids: list[str] = []
    created_inference_ids: list[str] = []

    @classmethod
    def setUpClass(cls) -> None:
        cls.admin_id = str(uuid.uuid4())
        cls.user_a = str(uuid.uuid4())
        cls.user_b = str(uuid.uuid4())
        cls.created_users = [cls.admin_id, cls.user_a, cls.user_b]

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid in cls.created_users:
                        cur.execute(
                            "INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)",
                            (uid, f"klik-test-{uid[:8]}@example.test"),
                        )
                        cur.execute(
                            "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)",
                            (uid, f"klik-test-{uid[:8]}@example.test", f"Test {uid[:6]}"),
                        )
                        cur.execute(
                            "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')",
                            (uid,),
                        )
                        cur.execute(
                            "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true) ON CONFLICT (auth_user_id) DO NOTHING",
                            (uid, uid),
                        )
        finally:
            conn.close()

    @classmethod
    def tearDownClass(cls) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    if cls.created_challenges:
                        cur.execute(
                            "UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])",
                            (cls.created_challenges,),
                        )
                        cur.execute(
                            "UPDATE public.coin_transactions SET related_transaction_id = NULL WHERE reward_claim_id IN (SELECT id FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])) OR related_transaction_id IN (SELECT id FROM public.coin_transactions WHERE reward_claim_id IN (SELECT id FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])))",
                            (cls.created_challenges, cls.created_challenges),
                        )
                        cur.execute(
                            "DELETE FROM public.coin_transactions WHERE related_transaction_id IN (SELECT id FROM public.coin_transactions WHERE reward_claim_id IN (SELECT id FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])))",
                            (cls.created_challenges,),
                        )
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
                        cur.execute(
                            "DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.user_events WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])",
                            (cls.created_users, cls.created_users),
                        )
                        cur.execute(
                            "DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
                        cur.execute(
                            "DELETE FROM auth.users WHERE id = ANY(%s::uuid[])",
                            (cls.created_users,),
                        )
        finally:
            conn.close()

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id
        app.dependency_overrides[get_current_user] = lambda: self.admin_id

    def _as_user(self, uid: str):
        app.dependency_overrides.pop(require_admin_role, None)
        app.dependency_overrides[get_current_user] = lambda: uid

    def _insert_completed_scan_inference(
        self,
        user_id: str,
        *,
        created_at: datetime | None = None,
        status: str = "completed",
    ) -> str:
        inf_id = str(uuid.uuid4())
        sess_id = str(uuid.uuid4())
        ts = created_at or datetime.now(IST)
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO public.ai_inferences
                            (id, user_id, session_id, inference_type, model,
                             prompt_version, status, image_url, created_at)
                        VALUES (%s::uuid, %s::uuid, %s::uuid, 'nutrition_image',
                                'gemini-2.5-flash', 'scan-food-v1', %s, %s, %s)
                        """,
                        (
                            inf_id,
                            user_id,
                            sess_id,
                            status,
                            f"/api/nutrition/images/file/{user_id}/test.jpg" if status == "completed" else None,
                            ts,
                        ),
                    )
        finally:
            conn.close()
        self.created_inference_ids.append(inf_id)
        return inf_id

    def _insert_direct_meal_for_day(
        self,
        user_id: str,
        *,
        meal_date,
        meal_type: str,
        ts: datetime,
    ) -> str:
        inf_id = self._insert_completed_scan_inference(user_id, created_at=ts)
        diary_id = str(uuid.uuid4())
        sess_id = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO public.nutrition_diary
                            (id, user_id, date, meal_type, name, calories, source, image_url, created_at)
                        VALUES (%s::uuid, %s::uuid, %s, %s, %s, 350, 'ai_scan', %s, %s)
                        """,
                        (
                            diary_id,
                            user_id,
                            meal_date,
                            meal_type,
                            f"Test {meal_type}",
                            f"/api/nutrition/images/file/{user_id}/test.jpg",
                            ts,
                        ),
                    )
                    cur.execute(
                        """
                        INSERT INTO public.user_events
                            (id, user_id, session_id, inference_id, event_type,
                             entity_type, entity_id, source, created_at)
                        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'nutrition.meal.logged',
                                'nutrition_diary', %s, 'nutrition.diary', %s)
                        """,
                        (str(uuid.uuid4()), user_id, sess_id, inf_id, diary_id, ts),
                    )
        finally:
            conn.close()
        self.created_diary_ids.append(diary_id)
        return diary_id

    def _create_and_publish(self, client: TestClient, duration_days: int, title: str) -> str:
        self._as_admin()
        resp = client.post("/api/challenges-v2/admin/instances", json=_klik_payload(duration_days, title))
        self.assertEqual(resp.status_code, 201, resp.text)
        cid = resp.json()["challenge_id"]
        self.created_challenges.append(cid)
        pub = client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub.status_code, 200, pub.text)
        return cid

    def test_01_unsupported_source_filter_rejected(self):
        self._as_admin()
        bad = _klik_payload(4, "Bad Filter")
        bad["activities"][0]["source_filter"] = {"meal_type": "breakfast", "unsupported_key": "x"}
        with TestClient(app) as client:
            resp = client.post("/api/challenges-v2/admin/instances", json=bad)
            self.assertEqual(resp.status_code, 422, resp.text)

    def test_02_create_4d_and_30d_publish_join_and_progress(self):
        with TestClient(app) as client:
            # 1. Create 4-day & 30-day drafts
            self._as_admin()
            r4 = client.post("/api/challenges-v2/admin/instances", json=_klik_payload(4, f"Klik 4D {uuid.uuid4().hex[:6]}"))
            self.assertEqual(r4.status_code, 201, r4.text)
            cid4 = r4.json()["challenge_id"]
            self.created_challenges.append(cid4)
            self.assertEqual(r4.json()["config_status"], "DRAFT")
            self.assertEqual(r4.json()["activity_count"], 3)

            r30 = client.post("/api/challenges-v2/admin/instances", json=_klik_payload(30, f"Klik 30D {uuid.uuid4().hex[:6]}"))
            self.assertEqual(r30.status_code, 201, r30.text)
            cid30 = r30.json()["challenge_id"]
            self.created_challenges.append(cid30)

            # 2. Publish both -> visible in /official/available
            self.assertEqual(client.post(f"/api/challenges-v2/admin/instances/{cid4}/publish").status_code, 200)
            self.assertEqual(client.post(f"/api/challenges-v2/admin/instances/{cid30}/publish").status_code, 200)

            self._as_user(self.user_a)
            avail = client.get("/api/challenges-v2/official/available", params={"limit": 50})
            self.assertEqual(avail.status_code, 200)
            avail_ids = {x["id"] for x in avail.json()}
            self.assertIn(cid4, avail_ids)
            self.assertIn(cid30, avail_ids)

            # 3. Join both -> enrollments + duplicate join idempotent
            j4 = client.post(f"/api/challenges-v2/official/{cid4}/join")
            self.assertEqual(j4.status_code, 200, j4.text)
            self.assertEqual(j4.json()["status"], "ACTIVE")
            self.assertFalse(j4.json()["already_joined"])

            j4_dup = client.post(f"/api/challenges-v2/official/{cid4}/join")
            self.assertEqual(j4_dup.status_code, 200)
            self.assertTrue(j4_dup.json()["already_joined"])
            self.assertEqual(j4_dup.json()["enrollment_id"], j4.json()["enrollment_id"])

            j30 = client.post(f"/api/challenges-v2/official/{cid30}/join")
            self.assertEqual(j30.status_code, 200)

            enr = client.get("/api/challenges-v2/enrollments")
            self.assertEqual(enr.status_code, 200, enr.text)
            self.assertTrue({cid4, cid30}.issubset({e["challenge_id"] for e in enr.json()}))

            # 4. Fetch progress after joining -> exact day counts
            p4 = client.get(f"/api/challenges-v2/{cid4}/progress")
            self.assertEqual(p4.status_code, 200, p4.text)
            body4 = p4.json()
            self.assertEqual(body4["duration_days"], 4)
            self.assertEqual(len(body4["days"]), 4)
            self.assertEqual(body4["days"][0]["status"], "CURRENT")
            self.assertEqual(body4["days"][1]["status"], "UPCOMING")
            self.assertEqual(body4["days"][0]["completed_activities"], 0)
            self.assertEqual(body4["days"][0]["total_activities"], 3)

            p30 = client.get(f"/api/challenges-v2/official/{cid30}/progress")
            self.assertEqual(p30.status_code, 200)
            self.assertEqual(len(p30.json()["days"]), 30)

            # 5. Unauthorized user access
            self._as_user(self.user_b)
            self.assertEqual(client.get(f"/api/challenges-v2/{cid4}/progress").status_code, 403)
            app.dependency_overrides.pop(get_current_user, None)
            self.assertEqual(client.get(f"/api/challenges-v2/{cid4}/progress").status_code, 401)
            self.assertEqual(client.get("/api/challenges-v2/enrollments").status_code, 401)

    def test_03_meal_logging_provenance_dedup_delete_and_future_day(self):
        today_ist = datetime.now(IST).date()
        today_str = today_ist.isoformat()
        tomorrow_str = (today_ist + timedelta(days=1)).isoformat()

        with TestClient(app) as client:
            cid = self._create_and_publish(client, 4, f"Klik Meal Flow {uuid.uuid4().hex[:6]}")
            self._as_user(self.user_a)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Manual, voice, search, spoofed ai_scan, not_food inference, failed save, future day
            # Manual breakfast -> 0/3
            r_man = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Oats", "calories": 200}, "source": "manual",
            })
            self.assertEqual(r_man.status_code, 201)

            # Voice breakfast -> 0/3
            r_voice = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Toast", "calories": 150}, "source": "voice",
            })
            self.assertEqual(r_voice.status_code, 201)

            # Spoofed ai_scan without inference_id -> 0/3
            r_spoof = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Spoofed Eggs", "calories": 200}, "source": "ai_scan",
            })
            self.assertEqual(r_spoof.status_code, 201)

            # not_food inference -> 0/3
            not_food_inf = self._insert_completed_scan_inference(self.user_a, status="not_food")
            r_nf = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Rock", "calories": 0}, "source": "ai_scan",
                "inference_id": not_food_inf,
            })
            self.assertEqual(r_nf.status_code, 201)

            # Failed diary save (unowned/nonexistent inference_id) -> 400 -> 0/3
            r_fail = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Bad", "calories": 100}, "source": "ai_scan",
                "inference_id": str(uuid.uuid4()),
            })
            self.assertEqual(r_fail.status_code, 400)

            # Future day completion attempt -> excluded!
            future_inf = self._insert_completed_scan_inference(self.user_a)
            r_fut = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": tomorrow_str,
                "food_item": {"name": "Future Idli", "calories": 250}, "source": "ai_scan",
                "inference_id": future_inf,
            })
            self.assertEqual(r_fut.status_code, 201)

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 0)
            self.assertEqual(prog["days"][1]["completed_activities"], 0)
            self.assertEqual(prog["days"][1]["status"], "UPCOMING")

            # Valid Klik breakfast scan with MULTIPLE food items (3 items sharing 1 inference_id)
            bf_inf_1 = self._insert_completed_scan_inference(self.user_a)
            bf_item_ids = []
            for item_name in ("Idli", "Sambar", "Chutney"):
                r_bf = client.post("/api/nutrition/diary", json={
                    "meal_type": "breakfast", "date": today_str,
                    "food_item": {"name": item_name, "calories": 120}, "source": "ai_scan",
                    "inference_id": bf_inf_1,
                })
                self.assertEqual(r_bf.status_code, 201)
                bf_item_ids.append(r_bf.json()["id"])

            # Attempt to reuse bf_inf_1 for lunch -> must NOT satisfy lunch!
            r_reuse = client.post("/api/nutrition/diary", json={
                "meal_type": "lunch", "date": today_str,
                "food_item": {"name": "Reused Idli", "calories": 120}, "source": "ai_scan",
                "inference_id": bf_inf_1,
            })
            self.assertEqual(r_reuse.status_code, 201)

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            day1 = prog["days"][0]
            self.assertEqual(day1["completed_activities"], 1)
            acts = {a["activity_code"]: a for a in day1["activities"]}
            self.assertEqual(acts["BREAKFAST_SNAP"]["status"], "COMPLETED")
            self.assertEqual(acts["BREAKFAST_SNAP"]["achieved_value"], 1)
            self.assertEqual(acts["LUNCH_SNAP"]["status"], "PENDING")
            self.assertEqual(acts["DINNER_SNAP"]["status"], "PENDING")

            # Capture breakfast two more times (total 3 separate scans) -> ONLY breakfast completed!
            bf_inf_2 = self._insert_completed_scan_inference(self.user_a)
            r_bf2 = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Poha", "calories": 250}, "source": "ai_scan",
                "inference_id": bf_inf_2,
            })
            self.assertEqual(r_bf2.status_code, 201)
            bf2_id = r_bf2.json()["id"]

            bf_inf_3 = self._insert_completed_scan_inference(self.user_a)
            self.assertEqual(client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Fruit", "calories": 90}, "source": "ai_scan",
                "inference_id": bf_inf_3,
            }).status_code, 201)

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 1)
            self.assertEqual(prog["days"][0]["status"], "CURRENT")

            # Delete one of two+ valid breakfasts -> breakfast remains COMPLETED
            self.assertEqual(client.delete(f"/api/nutrition/diary/{bf2_id}").status_code, 200)
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            acts = {a["activity_code"]: a for a in prog["days"][0]["activities"]}
            self.assertEqual(acts["BREAKFAST_SNAP"]["status"], "COMPLETED")

            # Save lunch -> 2/3
            ln_inf = self._insert_completed_scan_inference(self.user_a)
            self.assertEqual(client.post("/api/nutrition/diary", json={
                "meal_type": "lunch", "date": today_str,
                "food_item": {"name": "Dal Rice", "calories": 550}, "source": "ai_scan",
                "inference_id": ln_inf,
            }).status_code, 201)
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 2)
            self.assertEqual(prog["days"][0]["status"], "CURRENT")

            # Save dinner -> 3/3 Day completed!
            dn_inf = self._insert_completed_scan_inference(self.user_a)
            r_dn = client.post("/api/nutrition/diary", json={
                "meal_type": "dinner", "date": today_str,
                "food_item": {"name": "Roti Sabzi", "calories": 480}, "source": "ai_scan",
                "inference_id": dn_inf,
            })
            self.assertEqual(r_dn.status_code, 201)
            dn_id = r_dn.json()["id"]

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 3)
            self.assertEqual(prog["days"][0]["status"], "COMPLETED")
            self.assertEqual(prog["completed_days"], 1)
            self.assertEqual(prog["current_streak"], 1)

            # User B cannot delete User A's dinner
            self._as_user(self.user_b)
            self.assertEqual(client.delete(f"/api/nutrition/diary/{dn_id}").status_code, 403)

            # User A deletes dinner -> Day re-evaluated to 2/3 CURRENT
            self._as_user(self.user_a)
            self.assertEqual(client.delete(f"/api/nutrition/diary/{dn_id}").status_code, 200)
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 2)
            self.assertEqual(prog["days"][0]["status"], "CURRENT")
            self.assertEqual(prog["completed_days"], 0)
            self.assertEqual(prog["current_streak"], 0)

    def test_04_missed_day_and_streak_reset(self):
        today_ist = datetime.now(IST).date()
        day1_date = today_ist - timedelta(days=3)
        day3_date = today_ist - timedelta(days=1)

        with TestClient(app) as client:
            cid = self._create_and_publish(client, 4, f"Klik Missed Day {uuid.uuid4().hex[:6]}")
            self._as_user(self.user_b)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Shift enrollment window start back 3 days so today is Day 4
            day1_start = datetime(day1_date.year, day1_date.month, day1_date.day, 6, 0, tzinfo=IST)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (day1_start, cid, self.user_b),
                        )
            finally:
                conn.close()

            # Complete Day 1
            for mt in ("breakfast", "lunch", "dinner"):
                self._insert_direct_meal_for_day(
                    self.user_b,
                    meal_date=day1_date,
                    meal_type=mt,
                    ts=day1_start + timedelta(hours=2),
                )
            reconcile_nutrition_diary_challenges(user_id=self.user_b, target_date=day1_date)

            # Miss Day 2, check progress on Day 4
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["status"], "COMPLETED")
            self.assertEqual(prog["days"][1]["status"], "MISSED")
            self.assertEqual(prog["days"][2]["status"], "MISSED")
            self.assertEqual(prog["days"][3]["status"], "CURRENT")
            self.assertEqual(prog["current_streak"], 0)
            self.assertEqual(prog["longest_streak"], 1)
            self.assertEqual(prog["status"], "ONGOING")

            # Complete Day 3 -> streak restarts at 1 (not 2)
            day3_ts = datetime(day3_date.year, day3_date.month, day3_date.day, 9, 0, tzinfo=IST)
            for mt in ("breakfast", "lunch", "dinner"):
                self._insert_direct_meal_for_day(self.user_b, meal_date=day3_date, meal_type=mt, ts=day3_ts)
            reconcile_nutrition_diary_challenges(user_id=self.user_b, target_date=day3_date)

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][2]["status"], "COMPLETED")
            self.assertEqual(prog["completed_days"], 2)
            self.assertEqual(prog["current_streak"], 1)
            self.assertEqual(prog["longest_streak"], 1)

    def test_05_concurrent_submissions_complete_challenge_rewards_and_restart(self):
        today_ist = datetime.now(IST).date()
        day1_date = today_ist - timedelta(days=3)
        day1_start = datetime(day1_date.year, day1_date.month, day1_date.day, 6, 0, tzinfo=IST)

        # Dedicated disposable user for clean reward & concurrency verification
        user_c = str(uuid.uuid4())
        self.created_users.append(user_c)
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (user_c, f"c-{user_c[:8]}@example.test"))
                    cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, 'User C')", (user_c, f"c-{user_c[:8]}@example.test"))
                    cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (user_c,))
        finally:
            conn.close()

        with TestClient(app) as client:
            cid = self._create_and_publish(client, 4, f"Klik Complete Rewards {uuid.uuid4().hex[:6]}")
            self._as_user(user_c)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Configure disposable 250-coin completion reward on this test challenge
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (day1_start, cid, user_c),
                        )
                        cur.execute("UPDATE public.challenges SET is_reward_enabled = TRUE WHERE id = %s::uuid", (cid,))
                        cur.execute(
                            "SELECT config_version_id FROM public.challenge_participants WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (cid, user_c),
                        )
                        cvid = cur.fetchone()[0]
                        cur.execute(
                            """
                            INSERT INTO public.challenge_rewards
                                (config_version_id, challenge_id, reward_code, reward_name,
                                 trigger_type, trigger_value, coins, max_claims_per_cycle, is_active)
                            VALUES (%s::uuid, %s::uuid, 'KLIK_4D_COMPLETE', '4-Day Completion Bonus',
                                    'CONSECUTIVE_DAYS', 4, 250, 1, TRUE)
                            """,
                            (cvid, cid),
                        )
            finally:
                conn.close()

            # Complete Days 1, 2, 3
            for offset in range(3):
                d = day1_date + timedelta(days=offset)
                ts = datetime(d.year, d.month, d.day, 10, 0, tzinfo=IST)
                for mt in ("breakfast", "lunch", "dinner"):
                    self._insert_direct_meal_for_day(user_c, meal_date=d, meal_type=mt, ts=ts)
                reconcile_nutrition_diary_challenges(user_id=user_c, target_date=d)

            # Day 4: Concurrent meal submissions (breakfast x2 same scan + lunch + dinner)
            bf_inf = self._insert_completed_scan_inference(user_c)
            ln_inf = self._insert_completed_scan_inference(user_c)
            dn_inf = self._insert_completed_scan_inference(user_c)
            today_str = today_ist.isoformat()
            payloads = [
                {"meal_type": "breakfast", "date": today_str, "food_item": {"name": "Egg 1", "calories": 80}, "source": "ai_scan", "inference_id": bf_inf},
                {"meal_type": "breakfast", "date": today_str, "food_item": {"name": "Egg 2", "calories": 80}, "source": "ai_scan", "inference_id": bf_inf},
                {"meal_type": "lunch", "date": today_str, "food_item": {"name": "Chicken Rice", "calories": 500}, "source": "ai_scan", "inference_id": ln_inf},
                {"meal_type": "dinner", "date": today_str, "food_item": {"name": "Soup", "calories": 250}, "source": "ai_scan", "inference_id": dn_inf},
            ]

            def _submit(body):
                with TestClient(app) as c:
                    return c.post("/api/nutrition/diary", json=body)

            with ThreadPoolExecutor(max_workers=4) as pool:
                responses = list(pool.map(_submit, payloads))

            for r in responses:
                self.assertEqual(r.status_code, 201, r.text)
            dinner_entry_id = responses[3].json()["id"]

            # Verify completed state & single 250-coin reward
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["status"], "COMPLETED")
            self.assertEqual(prog["enrollment_status"], "COMPLETED")
            self.assertEqual(prog["progress_percentage"], 100)
            self.assertEqual(prog["completed_days"], 4)
            self.assertEqual(prog["current_streak"], 4)

            # Repeat reward processing -> no duplicate reward!
            reconcile_nutrition_diary_challenges(user_id=user_c, target_date=today_ist)
            reconcile_nutrition_diary_challenges(user_id=user_c, target_date=today_ist)

            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT balance, lifetime_earned FROM public.user_coin_wallets WHERE user_id = %s::uuid", (user_c,))
                    self.assertEqual(cur.fetchone(), (250, 250))
                    cur.execute("SELECT COUNT(*) FROM public.challenge_reward_claims WHERE challenge_id = %s::uuid", (cid,))
                    self.assertEqual(cur.fetchone()[0], 1)
                    cur.execute("SELECT COUNT(*) FROM public.coin_transactions WHERE user_id = %s::uuid AND transaction_type = 'EARN'", (user_c,))
                    self.assertEqual(cur.fetchone()[0], 1)
            finally:
                conn.close()

            # Re-fetch progress with a brand new TestClient (simulating restart)
            with TestClient(app) as fresh_client:
                restored = fresh_client.get(f"/api/challenges-v2/{cid}/progress")
                self.assertEqual(restored.status_code, 200)
                self.assertEqual(restored.json()["status"], "COMPLETED")
                self.assertEqual(restored.json()["completed_days"], 4)

            # Delete Day 4 dinner under REVERSE policy -> challenge reverts to ONGOING and coins reversed!
            del_resp = client.delete(f"/api/nutrition/diary/{dinner_entry_id}")
            self.assertEqual(del_resp.status_code, 200)

            reverted = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(reverted["status"], "ONGOING")
            self.assertEqual(reverted["days"][3]["completed_activities"], 2)
            self.assertEqual(reverted["completed_days"], 3)

            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT balance, lifetime_reversed FROM public.user_coin_wallets WHERE user_id = %s::uuid", (user_c,))
                    self.assertEqual(cur.fetchone(), (0, 250))
            finally:
                conn.close()

    def test_06_duplicate_save_search_meal_and_put_meal_type_change(self):
        today_str = datetime.now(IST).date().isoformat()
        with TestClient(app) as client:
            cid = self._create_and_publish(client, 4, f"Klik Dedup Edit {uuid.uuid4().hex[:6]}")
            self._as_user(self.user_a)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Search-based meal must NOT qualify
            r_search = client.post("/api/nutrition/diary", json={
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Apple", "calories": 95}, "source": "search",
            })
            self.assertEqual(r_search.status_code, 201)
            self.assertEqual(client.get(f"/api/challenges-v2/{cid}/progress").json()["days"][0]["completed_activities"], 0)

            # Duplicate save request with identical payload + inference_id -> 1 activity credit
            bf_inf = self._insert_completed_scan_inference(self.user_a)
            dup_payload = {
                "meal_type": "breakfast", "date": today_str,
                "food_item": {"name": "Dosa", "calories": 220}, "source": "ai_scan",
                "inference_id": bf_inf,
            }
            r1 = client.post("/api/nutrition/diary", json=dup_payload)
            r2 = client.post("/api/nutrition/diary", json=dup_payload)
            self.assertEqual(r1.status_code, 201)
            self.assertEqual(r2.status_code, 201)
            d1_id = r1.json()["id"]
            d2_id = r2.json()["id"]

            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            self.assertEqual(prog["days"][0]["completed_activities"], 1)
            acts = {a["activity_code"]: a for a in prog["days"][0]["activities"]}
            self.assertEqual(acts["BREAKFAST_SNAP"]["achieved_value"], 1)

            # Delete d1, d2 still backs scan -> breakfast stays COMPLETED
            self.assertEqual(client.delete(f"/api/nutrition/diary/{d1_id}").status_code, 200)
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            acts = {a["activity_code"]: a for a in prog["days"][0]["activities"]}
            self.assertEqual(acts["BREAKFAST_SNAP"]["status"], "COMPLETED")

            # Update d2 meal_type from breakfast -> lunch -> breakfast reverts, lunch completes
            self.assertEqual(client.put(f"/api/nutrition/diary/{d2_id}", json={"meal_type": "lunch"}).status_code, 200)
            prog = client.get(f"/api/challenges-v2/{cid}/progress").json()
            acts = {a["activity_code"]: a for a in prog["days"][0]["activities"]}
            self.assertEqual(acts["BREAKFAST_SNAP"]["status"], "PENDING")
            self.assertEqual(acts["LUNCH_SNAP"]["status"], "COMPLETED")

    def test_07_user_event_failure_reconcile_failure_recovery_and_date_move(self):
        today_ist = datetime.now(IST).date()
        yesterday_ist = today_ist - timedelta(days=1)
        today_str = today_ist.isoformat()
        yesterday_str = yesterday_ist.isoformat()

        user_d = str(uuid.uuid4())
        self.created_users.append(user_d)
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (user_d, f"d-{user_d[:8]}@example.test"))
                    cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, 'User D')", (user_d, f"d-{user_d[:8]}@example.test"))
                    cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (user_d,))
                    cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (user_d, user_d))
        finally:
            conn.close()

        with TestClient(app) as client:
            cid = self._create_and_publish(client, 4, f"Klik Resilience {uuid.uuid4().hex[:6]}")
            self._as_user(user_d)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

            # Shift joined_at back 1 day so Day 1 = yesterday, Day 2 = today
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (datetime(yesterday_ist.year, yesterday_ist.month, yesterday_ist.day, 6, 0, tzinfo=IST), cid, user_d),
                        )
            finally:
                conn.close()

            # 1. _persist_user_event_best_effort fails -> known_inferences fallback still credits Day 2
            inf_1 = self._insert_completed_scan_inference(user_d)
            with patch.object(nutrition_routes, "_persist_user_event_best_effort", return_value=None):
                r1 = client.post("/api/nutrition/diary", json={
                    "meal_type": "breakfast", "date": today_str,
                    "food_item": {"name": "Fallback Oats", "calories": 200},
                    "source": "ai_scan", "inference_id": inf_1,
                })
            self.assertEqual(r1.status_code, 201)
            prog = client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog["days"][1]["completed_activities"], 1)

            # 2. reconcile_nutrition_diary_challenges fails after diary save -> 201 returned,
            # automatic recovery happens on GET /progress without re-capturing or manual reconcile!
            inf_2 = self._insert_completed_scan_inference(user_d)
            with patch.object(nutrition_routes, "reconcile_nutrition_diary_challenges", side_effect=RuntimeError("simulated transient error")):
                r2 = client.post("/api/nutrition/diary", json={
                    "meal_type": "lunch", "date": today_str,
                    "food_item": {"name": "Recovered Lunch", "calories": 400},
                    "source": "ai_scan", "inference_id": inf_2,
                })
            self.assertEqual(r2.status_code, 201)
            lunch_id = r2.json()["id"]

            # GET /progress automatically detects pending nutrition_diary row and reconciles it!
            prog_after_rec = client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog_after_rec["days"][1]["completed_activities"], 2)

            # 2b. Delete fails reconciliation -> GET /progress automatically detects missing diary row and revokes!
            with patch.object(nutrition_routes, "reconcile_nutrition_diary_challenges", side_effect=RuntimeError("simulated delete transient error")):
                rd_fail = client.delete(f"/api/nutrition/diary/{lunch_id}")
            self.assertEqual(rd_fail.status_code, 200)
            prog_after_del_rec = client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(prog_after_del_rec["days"][1]["completed_activities"], 1)

            # 3. Date move on PUT /api/nutrition/diary/{id} recalculates both old_date and new_date
            inf_y = self._insert_completed_scan_inference(
                user_d,
                created_at=datetime(yesterday_ist.year, yesterday_ist.month, yesterday_ist.day, 12, 0, tzinfo=IST),
            )
            y_entry_id = str(uuid.uuid4())
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        ts_y = datetime(yesterday_ist.year, yesterday_ist.month, yesterday_ist.day, 12, 5, tzinfo=IST)
                        cur.execute(
                            "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, calories, source, created_at) VALUES (%s::uuid, %s::uuid, %s, 'dinner', 'Yesterday Dinner', 400, 'ai_scan', %s)",
                            (y_entry_id, user_d, yesterday_ist, ts_y),
                        )
                        cur.execute(
                            "INSERT INTO public.user_events (id, user_id, session_id, inference_id, event_type, entity_type, entity_id, source, created_at) VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'nutrition.meal.logged', 'nutrition_diary', %s, 'nutrition.diary', %s)",
                            (str(uuid.uuid4()), user_d, str(uuid.uuid4()), inf_y, y_entry_id, ts_y),
                        )
            finally:
                conn.close()
            reconcile_nutrition_diary_challenges(user_id=user_d, target_date=yesterday_ist)
            self.assertEqual(client.get(f"/api/challenges-v2/official/{cid}/progress").json()["days"][0]["completed_activities"], 1)

            tomorrow_str = (today_ist + timedelta(days=1)).isoformat()
            self.assertEqual(client.put(f"/api/nutrition/diary/{y_entry_id}", json={"date": tomorrow_str}).status_code, 200)
            p_moved = client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(p_moved["days"][0]["completed_activities"], 0)
            self.assertEqual(p_moved["days"][2]["completed_activities"], 0)

            self.assertEqual(client.put(f"/api/nutrition/diary/{y_entry_id}", json={"date": yesterday_str}).status_code, 200)
            p_restored = client.get(f"/api/challenges-v2/official/{cid}/progress").json()
            self.assertEqual(p_restored["days"][0]["completed_activities"], 1)

    def test_08_expiry_without_activity_and_generic_engine_compatibility(self):
        today_ist = datetime.now(IST).date()
        expired_start = today_ist - timedelta(days=5)

        with TestClient(app) as client:
            # 1. Expired challenge without subsequent meal activity
            user_e = str(uuid.uuid4())
            self.created_users.append(user_e)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (user_e, f"e-{user_e[:8]}@example.test"))
                        cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, 'User E')", (user_e, f"e-{user_e[:8]}@example.test"))
                        cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (user_e,))
                        cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (user_e, user_e))
            finally:
                conn.close()

            cid_exp = self._create_and_publish(client, 4, f"Klik Expired {uuid.uuid4().hex[:6]}")
            self._as_user(user_e)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_exp}/join").status_code, 200)
            start_ts = datetime(expired_start.year, expired_start.month, expired_start.day, 6, 0, tzinfo=IST)
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "UPDATE public.challenge_participants SET joined_at = %s WHERE challenge_id = %s::uuid AND user_id = %s::uuid",
                            (start_ts, cid_exp, user_e),
                        )
            finally:
                conn.close()

            # Complete Day 1 only, leave Days 2..4 unlogged -> window expired yesterday
            for mt in ("breakfast", "lunch", "dinner"):
                self._insert_direct_meal_for_day(user_e, meal_date=expired_start, meal_type=mt, ts=start_ts + timedelta(hours=2))
            reconcile_nutrition_diary_challenges(user_id=user_e, target_date=expired_start)

            prog_exp = client.get(f"/api/challenges-v2/official/{cid_exp}/progress").json()
            self.assertEqual(prog_exp["status"], "EXPIRED")
            self.assertEqual(prog_exp["enrollment_status"], "FAILED")
            self.assertEqual(prog_exp["current_streak"], 0)
            self.assertEqual([d["status"] for d in prog_exp["days"]], ["COMPLETED", "MISSED", "MISSED", "MISSED"])

            enr_exp = [e for e in client.get("/api/challenges-v2/official/enrollments").json() if e["challenge_id"] == cid_exp][0]
            self.assertEqual(enr_exp["status"], "EXPIRED")

            # 2. Non-nutrition OFFICIAL challenge: TOTAL_DAYS + AT_LEAST + SUM + MAX + overview + protected streak
            self._as_admin()
            generic_payload = {
                "template_id": None,
                "title": f"Generic Fitness {uuid.uuid4().hex[:6]}",
                "description": "Generic SUM/MAX/AT_LEAST test",
                "duration_days": 5,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "Asia/Kolkata",
                "activity_reversal_policy": "RETAIN",
                "rules": {
                    "schema_version": 1,
                    "minimum_completed_days": 2,
                    "daily_completion_required": True,
                    "completion_rule": {
                        "op": "PERIOD_COUNT",
                        "period": "DAY",
                        "minimum": 2,
                        "condition": {
                            "op": "AT_LEAST",
                            "minimum": 1,
                            "rules": [
                                {"op": "ACTIVITY", "activity_code": "STEPS_SUM", "period": "DAY"},
                                {"op": "ACTIVITY", "activity_code": "PEAK_HR_MAX", "period": "DAY"},
                            ],
                        },
                    },
                },
                "activities": [
                    {
                        "activity_code": "STEPS_SUM",
                        "activity_name": "Steps",
                        "source_type": "STEP_COUNT",
                        "source_filter": {"source": "HEALTH_CONNECT"},
                        "target_value": 5000,
                        "target_unit": "steps",
                        "aggregation": "SUM",
                        "is_required": True,
                        "is_active": True,
                        "sort_order": 0,
                    },
                    {
                        "activity_code": "PEAK_HR_MAX",
                        "activity_name": "Meal Bonus",
                        "source_type": "NUTRITION_DIARY",
                        "source_filter": {},
                        "target_value": 30,
                        "target_unit": "min",
                        "aggregation": "MAX",
                        "is_required": False,
                        "is_active": True,
                        "sort_order": 1,
                    },
                ],
            }
            rg = client.post("/api/challenges-v2/admin/instances", json=generic_payload)
            self.assertEqual(rg.status_code, 201, rg.text)
            cid_gen = rg.json()["challenge_id"]
            self.created_challenges.append(cid_gen)
            self.assertEqual(client.post(f"/api/challenges-v2/admin/instances/{cid_gen}/publish").status_code, 200)

            self._as_user(self.user_a)
            self.assertEqual(client.post(f"/api/challenges-v2/official/{cid_gen}/join").status_code, 200)
            ov = client.get(f"/api/challenges-v2/official/{cid_gen}/overview")
            self.assertEqual(ov.status_code, 200)
            self.assertTrue(ov.json()["is_joined"])

            def verify_steps_1(_cur, uid, ref_id):
                return {
                    "user_id": uid,
                    "source_reference_id": ref_id,
                    "source_type": "STEP_COUNT",
                    "status": "COMPLETED",
                    "event_at": datetime.now(IST),
                    "completed_value": 3000,
                    "metadata": {"source": "HEALTH_CONNECT"},
                }

            def verify_steps_2(_cur, uid, ref_id):
                return {
                    "user_id": uid,
                    "source_reference_id": ref_id,
                    "source_type": "STEP_COUNT",
                    "status": "COMPLETED",
                    "event_at": datetime.now(IST),
                    "completed_value": 2500,
                    "metadata": {"source": "HEALTH_CONNECT"},
                }

            record_verified_official_activity(challenge_id=cid_gen, user_id=self.user_a, activity_code="STEPS_SUM", source_reference_id="v1", verify_source=verify_steps_1)
            record_verified_official_activity(challenge_id=cid_gen, user_id=self.user_a, activity_code="STEPS_SUM", source_reference_id="v2", verify_source=verify_steps_2)

            p_gen = client.get(f"/api/challenges-v2/official/{cid_gen}/progress").json()
            self.assertEqual(p_gen["days"][0]["activities"][0]["achieved_value"], 5500)
            self.assertEqual(p_gen["days"][0]["activities"][0]["status"], "COMPLETED")

            # Verify generic ANY/AT_LEAST + freeze protected streak calculation
            rule_any = evaluate_completion_rule(
                {"op": "ANY", "rules": [{"op": "ACTIVITY", "activity_code": "A", "period": "DAY"}, {"op": "ACTIVITY", "activity_code": "B", "period": "DAY"}]},
                {"DAY": {today_ist.isoformat(): {"A": False, "B": True}}, "WEEK": {}, "CHALLENGE": {}},
                as_of_day=today_ist,
            )
            self.assertTrue(rule_any["is_completed"])

            prot = calculate_protected_streak(
                { (today_ist - timedelta(days=2)).isoformat(): True, (today_ist - timedelta(days=1)).isoformat(): False, today_ist.isoformat(): True },
                { (today_ist - timedelta(days=1)).isoformat() },
                period="DAY",
                start_day=today_ist - timedelta(days=2),
                as_of_day=today_ist,
                last_day=today_ist,
            )
            self.assertEqual(prot["current_streak"], 2)
            self.assertEqual(prot["protected_periods"], 1)

            # 3. SOCIAL Buddy challenge regression check (direct DB buddy + template)
            tmpl_id = str(uuid.uuid4())
            buddy_row_id = str(uuid.uuid4())
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute("INSERT INTO public.challenge_templates (id, title) VALUES (%s::uuid, 'Social Regress')", (tmpl_id,))
                        cur.execute("INSERT INTO public.buddies (id, user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, %s::uuid, 'ACCEPTED')", (buddy_row_id, self.user_a, self.user_b))
                social_cid = None
                r_send = client.post("/api/challenges-v2/send", json={"template_id": tmpl_id, "friend_ids": [self.user_b]})
                self.assertEqual(r_send.status_code, 201, r_send.text)
                social_cid = r_send.json()["id"]
                self.assertEqual(client.get(f"/api/challenges-v2/{social_cid}").status_code, 200)
                self.assertEqual(client.put(f"/api/challenges-v2/{social_cid}/progress", json={"progress": 0.5}).status_code, 200)
                self.assertEqual(client.put(f"/api/challenges-v2/{social_cid}/finish").status_code, 200)
            finally:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute("DELETE FROM public.ap_challenge_items WHERE challenge_id IN (SELECT id FROM public.challenges WHERE template_id = %s::uuid)", (tmpl_id,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id IN (SELECT id FROM public.challenges WHERE template_id = %s::uuid)", (tmpl_id,))
                        cur.execute("DELETE FROM public.challenges WHERE template_id = %s::uuid", (tmpl_id,))
                        cur.execute("DELETE FROM public.buddies WHERE id = %s::uuid", (buddy_row_id,))
                        cur.execute("DELETE FROM public.challenge_templates WHERE id = %s::uuid", (tmpl_id,))
                conn.close()


if __name__ == "__main__":
    unittest.main()
