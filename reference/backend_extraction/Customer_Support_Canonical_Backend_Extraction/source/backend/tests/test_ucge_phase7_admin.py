"""Focused tests for UCGE Phase 7 — Complete Universal Admin Configuration & Management APIs."""

from __future__ import annotations

import unittest
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.challenges import get_current_user, require_admin_role
from services.wallet_service import get_active_currency_config, get_wallet_balance, update_currency_config
from services.xp_service import get_xp_summary


class TestUCGEPhase7Admin(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_1 = str(uuid.uuid4())
        cls.user_2 = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in ((cls.admin_id, "P7 Admin"), (cls.user_1, "P7 User1"), (cls.user_2, "P7 User2")):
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
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                    for uid in (cls.admin_id, cls.user_1, cls.user_2):
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                    if cls.created_challenges:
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
                    for uid in (cls.admin_id, cls.user_1, cls.user_2):
                        cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def _base_payload(self, title: str, *, enforce_budget: bool = False, budget_silver: int | None = None):
        return {
            "title": title,
            "description": "Phase 7 admin test challenge",
            "instructions": "Log steps daily to earn rewards.",
            "metadata": {"category": "fitness", "difficulty": "medium"},
            "duration_days": 5,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "RETAIN",
            "max_participants": 2,
            "reward_budget_silver": budget_silver,
            "reward_budget_xp": 500,
            "enforce_reward_budget": enforce_budget,
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 2,
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 2,
                    "condition": {
                        "op": "ACTIVITY",
                        "activity_code": "STEPS",
                        "period": "DAY",
                    },
                },
                "streak_recovery": {
                    "enabled": True,
                    "initial_free_freezes": 1,
                    "recovery_days": 3,
                    "allow_free_freeze": True,
                    "allow_coin_repair": True,
                },
            },
            "activities": [
                {
                    "activity_code": "STEPS",
                    "activity_name": "Daily Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 5000,
                    "target_unit": "steps",
                    "aggregation": "SUM",
                    "is_required": True,
                    "is_active": True,
                }
            ],
            "rewards": [
                {
                    "reward_code": "JOIN_GOLD",
                    "reward_name": "Join Bonus",
                    "trigger_type": "JOIN",
                    "gold_amount": 1,
                    "silver_amount": 0,
                    "xp_amount": 25,
                    "frequency": "ONCE_PER_CYCLE",
                    "stacking_mode": "STACKABLE",
                    "reversal_policy": "RETAIN",
                },
                {
                    "reward_code": "TIER_1",
                    "reward_name": "Tier 1",
                    "trigger_type": "CUSTOM_RULE",
                    "gold_amount": 0,
                    "silver_amount": 50,
                    "xp_amount": 50,
                    "frequency": "ONCE_PER_CYCLE",
                    "stacking_mode": "HIGHEST_ONLY",
                    "reward_group": "TIER",
                    "tier_order": 1,
                    "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 5000},
                },
                {
                    "reward_code": "TIER_2",
                    "reward_name": "Tier 2",
                    "trigger_type": "CUSTOM_RULE",
                    "gold_amount": 1,
                    "silver_amount": 0,
                    "xp_amount": 100,
                    "frequency": "ONCE_PER_CYCLE",
                    "stacking_mode": "HIGHEST_ONLY",
                    "reward_group": "TIER",
                    "tier_order": 2,
                    "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 10000},
                },
            ],
        }

    def test_01_admin_auth_schema_validation_preview_and_version_isolation(self):
        # 1. Admin auth check without override returns 401/403
        app.dependency_overrides.pop(require_admin_role, None)
        unauth = self.client.get("/api/challenges-v2/admin/config-schema")
        self.assertIn(unauth.status_code, (401, 403))
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

        # 2. Config schema endpoint
        spg = int(get_active_currency_config()["silver_per_gold"])
        schema_res = self.client.get("/api/challenges-v2/admin/config-schema")
        self.assertEqual(schema_res.status_code, 200)
        schema_data = schema_res.json()
        self.assertEqual(schema_data["currency"]["silver_per_gold"], spg)
        self.assertFalse(schema_data["completion_rule_operators"]["expression_eval"])

        # 3. Invalid ad-hoc config validation
        bad_payload = self._base_payload("Invalid Config")
        bad_payload["activities"][0]["source_type"] = "EXTERNAL"
        val_bad = self.client.post("/api/challenges-v2/admin/instances/validate", json=bad_payload)
        self.assertEqual(val_bad.status_code, 200)
        self.assertFalse(val_bad.json()["valid"])
        self.assertTrue(len(val_bad.json()["errors"]) >= 1)

        # 4. Create complete draft & duplicate
        good_payload = self._base_payload("Phase 7 Master Challenge")
        c_res = self.client.post("/api/challenges-v2/admin/instances", json=good_payload)
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)

        dup_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/duplicate", json={"title": "Phase 7 Clone"})
        self.assertEqual(dup_res.status_code, 201, dup_res.text)
        dup_id = dup_res.json()["challenge_id"]
        self.created_challenges.append(dup_id)

        # 5. Optimistic concurrency check on draft update
        upd_bad = self.client.put(
            f"/api/challenges-v2/admin/instances/{cid}",
            json={**good_payload, "expected_version_lock": 999},
        )
        self.assertEqual(upd_bad.status_code, 409)

        # 6. Preview isolation (must NOT create wallets, XP, or claims)
        prev_res = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/preview",
            json={
                "days": [
                    {"day_index": 1, "activities": {"STEPS": 6000}},
                    {"day_index": 2, "activities": {"STEPS": 6000}},
                ],
                "streak_recovery_check": {
                    "missed_date": "2026-01-03",
                    "free_freezes": 1,
                    "wallet_silver": 0,
                    "recovery_method": "FREEZE",
                },
            },
        )
        self.assertEqual(prev_res.status_code, 200, prev_res.text)
        prev = prev_res.json()
        self.assertTrue(prev["preview_only"])
        self.assertTrue(prev["completion_evaluation"]["is_completed"])
        self.assertEqual(prev["reward_simulation"]["simulated_silver"], 2 * spg)  # JOIN + TIER_2
        self.assertEqual(prev["reward_simulation"]["simulated_xp"], 125)      # JOIN 25 + TIER_2 100
        self.assertEqual(get_wallet_balance(self.admin_id)["balance_silver"], 0)
        self.assertEqual(get_xp_summary(self.admin_id)["total_xp"], 0)

        # 7. Publish v1, join user_1, then create & publish v2 without breaking v1 pin
        pub1 = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub1.status_code, 200, pub1.text)
        self.active_user = self.user_1
        j1 = self.client.post(f"/api/challenges-v2/official/{cid}/join")
        self.assertEqual(j1.status_code, 200, j1.text)

        v2 = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/versions", json={})
        self.assertEqual(v2.status_code, 201, v2.text)
        self.assertEqual(v2.json()["version_number"], 2)

        v2_upd = self.client.put(
            f"/api/challenges-v2/admin/instances/{cid}",
            json={**good_payload, "title": "Phase 7 Master v2", "rewards": []},
        )
        self.assertEqual(v2_upd.status_code, 200, v2_upd.text)
        original_version = pub1.json()["config_version_id"]
        overview_url = f"/api/challenges-v2/official/{cid}/overview"
        overview = self.client.get(overview_url).json()
        self.assertEqual(overview["config_version_id"], original_version)
        self.assertEqual(overview["title"], good_payload["title"])
        self.assertEqual(overview["experience_hint"], "STEPS")
        rewards_url = f"/api/challenges-v2/official/{cid}/rewards"
        self.assertTrue(self.client.get(rewards_url).json()["is_reward_enabled"])

        pub2 = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub2.status_code, 200, pub2.text)
        self.assertEqual(self.client.get(overview_url).json()["config_version_id"], original_version)
        self.assertTrue(self.client.get(rewards_url).json()["is_reward_enabled"])
        self.active_user = self.user_2
        self.assertEqual(
            self.client.get(overview_url).json()["config_version_id"],
            pub2.json()["config_version_id"],
        )

        vers = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/versions")
        self.assertEqual(vers.status_code, 200)
        v_map = {v["version_number"]: v for v in vers.json()["versions"]}
        self.assertEqual(v_map[1]["participant_count"], 1)
        self.assertEqual(v_map[2]["participant_count"], 0)

        # 8. Archive clone
        arch = self.client.post(
            f"/api/challenges-v2/admin/instances/{dup_id}/archive",
            json={"reason": "Duplicate no longer needed"},
        )
        self.assertEqual(arch.status_code, 200, arch.text)
        self.assertTrue(arch.json()["archived"])

    def test_02_budget_enforcement_participant_actions_audit_and_analytics(self):
        # Budget allows spg + 50 Silver (1 join = spg Silver, 2nd join would exceed budget!)
        spg = int(get_active_currency_config()["silver_per_gold"])
        payload = self._base_payload("Phase 7 Budget Challenge", enforce_budget=True, budget_silver=spg + 50)
        c_res = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)

        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        before_1 = get_wallet_balance(self.user_1)["balance_silver"]
        before_2 = get_wallet_balance(self.user_2)["balance_silver"]

        self.active_user = self.user_1
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
        self.assertEqual(get_wallet_balance(self.user_1)["balance_silver"], before_1 + spg)

        self.active_user = self.user_2
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
        # Budget enforcement prevented user_2 from receiving spg Silver
        self.assertEqual(get_wallet_balance(self.user_2)["balance_silver"], before_2)

        # Participant listing, detail, audited claim reversal, and analytics
        plist = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/participants")
        self.assertEqual(plist.status_code, 200)
        self.assertEqual(plist.json()["total"], 2)
        p1_id = next(p["participant_id"] for p in plist.json()["items"] if p["user_id"] == self.user_1)

        pdet = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/participants/{p1_id}")
        self.assertEqual(pdet.status_code, 200)
        claim_id = pdet.json()["reward_claims"][0]["id"]

        rev = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/participants/{p1_id}/actions",
            json={"action": "REVERSE_REWARD_CLAIM", "reason": "Test audit reversal", "claim_id": claim_id},
        )
        self.assertEqual(rev.status_code, 200, rev.text)
        self.assertEqual(get_wallet_balance(self.user_1)["balance_silver"], before_1)

        audit = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/audit-log")
        self.assertEqual(audit.status_code, 200)
        self.assertTrue(any(a["action"] == "PARTICIPANT_REVERSE_REWARD_CLAIM" for a in audit.json()["items"]))

        analytics = self.client.get(f"/api/challenges-v2/admin/instances/{cid}/analytics")
        self.assertEqual(analytics.status_code, 200, analytics.text)
        adata = analytics.json()
        self.assertEqual(adata["enrollments"]["total"], 2)
        self.assertEqual(adata["rewards"]["reversal_count"], 1)
        self.assertEqual(adata["budget_utilization"]["budget_silver"], spg + 50)


    def test_03_saved_challenge_validate_transform_and_pinned_currency(self):
        from services.wallet_service import update_currency_config

        mixed_payload = {
            "title": "Manual Regression Mixed Challenge",
            "description": "Mixed activities and 4 rewards",
            "instructions": "Complete daily steps, nutrition, vital, or manual check-in.",
            "metadata": {"tag": "regression"},
            "duration_days": 7,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "REVERSE",
            "max_participants": 50,
            "reward_budget_silver": 50000,
            "reward_budget_xp": 10000,
            "enforce_reward_budget": True,
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 3,
                "eligibility": {"min_xp": 0},
                "streak_recovery": {
                    "enabled": True,
                    "initial_free_freezes": 1,
                    "auto_consume_freeze": True,
                    "allow_free_freeze": True,
                    "allow_coin_repair": True,
                    "recovery_days": 3,
                    "repair_cost_gold": 0,
                    "repair_cost_silver": 50,
                    "qualifies_for_milestones": False,
                    "qualifies_for_completion": True,
                },
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 3,
                    "condition": {
                        "op": "AT_LEAST",
                        "minimum": 2,
                        "rules": [
                            {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                            {"op": "ACTIVITY", "activity_code": "MEAL", "period": "DAY"},
                            {
                                "op": "ANY",
                                "rules": [
                                    {"op": "ACTIVITY", "activity_code": "VITAL", "period": "DAY"},
                                    {"op": "ACTIVITY", "activity_code": "CHECKIN", "period": "DAY"},
                                ],
                            },
                        ],
                    },
                },
            },
            "activities": [
                {"activity_code": "STEPS", "activity_name": "Daily Steps", "source_type": "STEP_COUNT", "target_value": 5000, "target_unit": "steps", "aggregation": "SUM", "is_required": False, "is_active": True},
                {"activity_code": "MEAL", "activity_name": "Meal Log", "source_type": "NUTRITION_DIARY", "target_value": 1, "target_unit": "meals", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "VITAL", "activity_name": "Health Vital", "source_type": "USER_VITAL", "target_value": 1, "target_unit": "entries", "aggregation": "COUNT", "is_required": False, "is_active": True},
                {"activity_code": "CHECKIN", "activity_name": "Manual Check-In", "source_type": "MANUAL", "target_value": 1, "target_unit": "checkins", "aggregation": "COUNT", "is_required": False, "is_active": True},
            ],
            "rewards": [
                {"reward_code": "JOIN_BONUS", "reward_name": "Join Bonus", "trigger_type": "JOIN", "gold_amount": 0, "silver_amount": 50, "xp_amount": 25, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "STACKABLE", "reversal_policy": "RETAIN"},
                {"reward_code": "STEP_TIER_1", "reward_name": "Steps 3k", "trigger_type": "CUSTOM_RULE", "gold_amount": 0, "silver_amount": 50, "xp_amount": 20, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "STEPS_TIER", "tier_order": 1, "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 3000}},
                {"reward_code": "STEP_TIER_2", "reward_name": "Steps 10k", "trigger_type": "CUSTOM_RULE", "gold_amount": 1, "silver_amount": 0, "xp_amount": 50, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "STEPS_TIER", "tier_order": 2, "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 10000}},
                {"reward_code": "COMPLETE_WIN", "reward_name": "Completion Prize", "trigger_type": "CHALLENGE_COMPLETION", "gold_amount": 1, "silver_amount": 50, "xp_amount": 100, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "STACKABLE", "reversal_policy": "REVERSE"},
            ],
        }

        orig_cfg = get_active_currency_config()
        spg = int(orig_cfg["silver_per_gold"])
        orig_ver = int(orig_cfg["version_number"])
        expected_max_silver = 2 * spg + 100
        expected_total_silver = 50 * expected_max_silver
        mixed_payload["reward_budget_silver"] = expected_total_silver + 5000

        # 1. Strict extra="forbid" preserved on incoming admin request
        bad_req = {**mixed_payload, "extra_forbidden_field": 123}
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_req).status_code, 422)

        # 2. Create valid mixed-activity challenge
        c_res = self.client.post("/api/challenges-v2/admin/instances", json=mixed_payload)
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)

        # 3. Change active currency ratio, then validate saved challenge by ID -> canonical Silver & pinned ratio preserved!
        update_currency_config(silver_per_gold=spg + 250, actor_user_id=self.admin_id, reason="Test pinned ratio preservation")
        try:
            v_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/validate")
            self.assertEqual(v_res.status_code, 200, v_res.text)
            v_data = v_res.json()
            self.assertTrue(v_data["valid"], v_data)
            self.assertEqual(v_data["errors"], [])
            self.assertEqual(v_data["warnings"], [])
            self.assertEqual(v_data["estimated_max_per_participant"]["max_silver"], expected_max_silver)
            self.assertEqual(
                v_data["estimated_max_per_participant"]["max_denomination"],
                {"total_silver": expected_max_silver, "gold": expected_max_silver // spg, "silver": expected_max_silver % spg},
            )
            self.assertEqual(v_data["estimated_max_per_participant"]["max_xp"], 175)
            self.assertEqual(v_data["estimated_total_issuance"]["total_silver"], expected_total_silver)
            self.assertEqual(v_data["estimated_total_issuance"]["total_xp"], 8750)
            self.assertEqual(
                v_data["estimated_total_issuance"]["total_denomination"],
                {"total_silver": expected_total_silver, "gold": expected_total_silver // spg, "silver": expected_total_silver % spg},
            )

            # 4. Preview & publish compatibility (exact Section 5 mixed scenario verification)
            p_res = self.client.post(
                f"/api/challenges-v2/admin/instances/{cid}/preview",
                json={
                    "days": [
                        {"day_index": 1, "activities": {"STEPS": 5500, "MEAL": 1}},
                        {"day_index": 2, "activities": {"STEPS": 5500, "CHECKIN": 1}},
                        {"day_index": 3, "activities": {"MEAL": 1, "VITAL": 1}},
                    ]
                },
            )
            self.assertEqual(p_res.status_code, 200, p_res.text)
            pdata = p_res.json()
            self.assertTrue(pdata["preview_only"])
            ceval = pdata["completion_evaluation"]
            self.assertTrue(ceval["is_completed"])
            self.assertEqual(ceval["progress_percentage"], 100.0)
            self.assertEqual(ceval["completed_days"], 3)
            self.assertEqual(ceval["longest_streak"], 3)
            rsim = pdata["reward_simulation"]
            self.assertEqual(rsim["simulated_silver"], expected_max_silver)
            self.assertEqual(rsim["simulated_xp"], 175)
            self.assertEqual(
                rsim["simulated_denomination"],
                {"total_silver": expected_max_silver, "gold": expected_max_silver // spg, "silver": expected_max_silver % spg},
            )
            self.assertTrue(any(r["reward_code"] == "COMPLETE_WIN" for r in rsim["eligible_rewards"]))
            self.assertTrue(any(s["selected"] == "STEP_TIER_2" for s in rsim["highest_only_selections"]))
            self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)
        finally:
            conn = _get_connection()
            try:
                with conn:
                    with conn.cursor() as cur:
                        cur.execute("UPDATE public.currency_configurations SET is_active = FALSE, status = 'HISTORICAL' WHERE version_number > %s", (orig_ver,))
                        cur.execute("UPDATE public.currency_configurations SET is_active = TRUE, status = 'EFFECTIVE', effective_until = NULL WHERE version_number = %s", (orig_ver,))
                        cur.execute("DELETE FROM public.currency_configuration_audit_log WHERE actor_user_id = %s::uuid", (self.admin_id,))
            finally:
                conn.close()

    def test_04_preview_all_triggers_edges_and_zero_db_writes(self):
        payload = {
            "title": "All 10 Triggers Preview Challenge",
            "description": "Tests all 10 reward trigger types, weekly completion, caps, and edge validation",
            "duration_days": 14,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "activity_reversal_policy": "RETAIN",
            "rules": {
                "schema_version": 1,
                "minimum_completed_days": 3,
                "streak_recovery": {"enabled": True, "recovery_days": 3},
                "completion_rule": {
                    "op": "PERIOD_COUNT",
                    "period": "DAY",
                    "minimum": 3,
                    "condition": {"op": "ACTIVITY", "activity_code": "STEPS", "period": "DAY"},
                },
            },
            "activities": [
                {
                    "activity_code": "STEPS",
                    "activity_name": "Daily Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 5000,
                    "target_unit": "steps",
                    "aggregation": "SUM",
                    "is_required": True,
                    "is_active": True,
                }
            ],
            "rewards": [
                {"reward_code": "T_JOIN", "reward_name": "Join", "trigger_type": "JOIN", "silver_amount": 10, "xp_amount": 5, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_DAILY", "reward_name": "Daily", "trigger_type": "DAILY_COMPLETION", "silver_amount": 15, "xp_amount": 5, "frequency": "DAILY", "max_claims_per_cycle": 2, "stacking_mode": "STACKABLE"},
                {"reward_code": "T_WEEKLY", "reward_name": "Weekly", "trigger_type": "WEEKLY_COMPLETION", "silver_amount": 20, "xp_amount": 10, "frequency": "WEEKLY", "evaluation_period": "WEEK", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_STREAK2", "reward_name": "Streak 2", "trigger_type": "CONSECUTIVE_DAYS", "trigger_value": 2, "silver_amount": 25, "xp_amount": 15, "frequency": "MILESTONE", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_DAYS3", "reward_name": "Total Days 3", "trigger_type": "TOTAL_COMPLETED_DAYS", "trigger_value": 3, "silver_amount": 30, "xp_amount": 20, "frequency": "MILESTONE", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_ACT_DONE", "reward_name": "Act Done", "trigger_type": "ACTIVITY_COMPLETION", "activity_code": "STEPS", "silver_amount": 5, "xp_amount": 5, "frequency": "DAILY", "max_claims_per_cycle": 2, "stacking_mode": "STACKABLE"},
                {"reward_code": "T_PARTIAL", "reward_name": "Partial 2500", "trigger_type": "PARTIAL_ACTIVITY", "activity_code": "STEPS", "trigger_value": 2500, "silver_amount": 5, "xp_amount": 2, "frequency": "DAILY", "max_claims_per_cycle": 1, "stacking_mode": "STACKABLE"},
                {"reward_code": "T_CUMULATIVE", "reward_name": "Cumulative 12k", "trigger_type": "CUMULATIVE_TARGET", "activity_code": "STEPS", "trigger_value": 12000, "silver_amount": 40, "xp_amount": 20, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_COMPLETE", "reward_name": "Complete", "trigger_type": "CHALLENGE_COMPLETION", "silver_amount": 50, "xp_amount": 25, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "STACKABLE"},
                {"reward_code": "T_CUSTOM_LOW", "reward_name": "Custom Low", "trigger_type": "CUSTOM_RULE", "silver_amount": 10, "xp_amount": 5, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "CUSTOM_G", "tier_order": 1, "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 5000}},
                {"reward_code": "T_CUSTOM_HIGH", "reward_name": "Custom High", "trigger_type": "CUSTOM_RULE", "silver_amount": 60, "xp_amount": 30, "frequency": "ONCE_PER_CYCLE", "stacking_mode": "HIGHEST_ONLY", "reward_group": "CUSTOM_G", "tier_order": 2, "reward_rule": {"op": "THRESHOLD", "activity_code": "STEPS", "period": "CHALLENGE", "target_value": 15000}},
            ],
        }
        c_res = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)

        tables = (
            "user_coin_wallets",
            "coin_transactions",
            "user_xp_accounts",
            "xp_transactions",
            "challenge_reward_claims",
            "challenge_participants",
            "challenge_daily_progress",
            "challenge_activity_logs",
            "admin_challenge_audit_log",
        )

        def _row_counts():
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    counts = {}
                    for tbl in tables:
                        cur.execute(f"SELECT COUNT(*) FROM public.{tbl}")
                        counts[tbl] = int(cur.fetchone()[0])
                    return counts
            finally:
                conn.close()

        before_counts = _row_counts()

        # 1. Empty days preview -> only JOIN triggers, 0% progress
        empty_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/preview", json={"days": []})
        self.assertEqual(empty_res.status_code, 200, empty_res.text)
        empty_data = empty_res.json()
        self.assertFalse(empty_data["completion_evaluation"]["is_completed"])
        self.assertEqual(empty_data["completion_evaluation"]["progress_percentage"], 0.0)
        self.assertEqual(empty_data["reward_simulation"]["simulated_silver"], 10)
        self.assertEqual(empty_data["reward_simulation"]["simulated_xp"], 5)

        # 2. Out-of-order, non-consecutive days spanning 2 ISO weeks (start_day=2026-01-01 Thu):
        # day 1 (Thu 2026-01-01 W01), day 2 (Fri 2026-01-02 W01), day 10 (Sat 2026-01-10 W02)
        prev_res = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/preview",
            json={
                "days": [
                    {"day_index": 10, "activities": {"STEPS": 6000}},
                    {"day_index": 1, "activities": {"STEPS": 5000}},
                    {"day_index": 2, "activities": {"STEPS": 5000}},
                ]
            },
        )
        self.assertEqual(prev_res.status_code, 200, prev_res.text)
        pdata = prev_res.json()
        ceval = pdata["completion_evaluation"]
        self.assertEqual([d["day_index"] for d in ceval["daily_results"]], [1, 2, 10])
        self.assertTrue(ceval["is_completed"])
        self.assertEqual(ceval["completed_days"], 3)
        self.assertEqual(ceval["longest_streak"], 2)

        rsim = pdata["reward_simulation"]
        # T_JOIN: 10s/5xp + T_DAILY(cap 2): 30s/10xp + T_WEEKLY(2 weeks W01&W02): 40s/20xp
        # + T_STREAK2: 25s/15xp + T_DAYS3: 30s/20xp + T_ACT_DONE(cap 2): 10s/10xp
        # + T_PARTIAL(cap 1): 5s/2xp + T_CUMULATIVE: 40s/20xp + T_COMPLETE: 50s/25xp
        # + T_CUSTOM_HIGH(HIGHEST_ONLY): 60s/30xp  => 300s / 157xp
        self.assertEqual(rsim["simulated_silver"], 300)
        self.assertEqual(rsim["simulated_xp"], 157)
        codes = {r["reward_code"] for r in rsim["eligible_rewards"]}
        self.assertTrue({"T_JOIN", "T_DAILY", "T_WEEKLY", "T_STREAK2", "T_DAYS3", "T_ACT_DONE", "T_PARTIAL", "T_CUMULATIVE", "T_COMPLETE", "T_CUSTOM_HIGH"}.issubset(codes))

        # 3. Invalid preview payloads return HTTP 422
        invalid_payloads = [
            {"days": [{"day_index": 1, "activities": {"STEPS": 5000}}, {"day_index": 1, "activities": {"STEPS": 5000}}]},  # duplicate day_index
            {"days": [{"day_index": 0, "activities": {"STEPS": 5000}}]},  # day_index < 1
            {"days": [{"day_index": 15, "activities": {"STEPS": 5000}}]},  # day_index > duration_days
            {"days": [{"day_index": 1, "activities": {"UNKNOWN_CODE": 100}}]},  # unknown activity_code
            {"days": [{"day_index": 1, "activities": {"STEPS": -5}}]},  # negative value
            {"days": [], "streak_recovery_check": {"missed_date": "not-a-date"}},  # invalid date
        ]
        for bad in invalid_payloads:
            bad_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/preview", json=bad)
            self.assertEqual(bad_res.status_code, 422, f"Expected 422 for {bad}, got {bad_res.status_code}: {bad_res.text}")

        # 4. Zero DB writes across preview calls
        self.assertEqual(_row_counts(), before_counts)
