"""Focused tests for UCGE Dynamic Admin Currency Configuration."""

from __future__ import annotations

import unittest
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role as wallet_admin_dep
from routers.challenges import get_current_user, require_admin_role as challenge_admin_dep
from services.wallet_service import credit_wallet, get_active_currency_config, get_wallet_balance, list_wallet_transactions, update_currency_config
from services.xp_service import credit_xp, get_xp_summary


class TestUCGECurrencyConfig(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.created_challenges: list[str] = []
        cls.created_achs: list[str] = []
        cls.orig_cfg = get_active_currency_config()
        cls.orig_ver = int(cls.orig_cfg["version_number"])
        cls.orig_spg = int(cls.orig_cfg["silver_per_gold"])

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in ((cls.admin_id, "Curr Admin"), (cls.user_id, "Curr User")):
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
        app.dependency_overrides[wallet_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[challenge_admin_dep] = lambda: self.admin_id
        app.dependency_overrides[get_current_user] = lambda: self.user_id

    def tearDown(self):
        app.dependency_overrides.clear()

    @classmethod
    def tearDownClass(cls):
        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    # Restore original active currency config without deleting historical rows
                    cur.execute("UPDATE public.currency_configurations SET is_active = FALSE, status = 'HISTORICAL' WHERE version_number != %s", (cls.orig_ver,))
                    cur.execute("UPDATE public.currency_configurations SET is_active = TRUE, status = 'EFFECTIVE', effective_until = NULL WHERE version_number = %s", (cls.orig_ver,))
                    cur.execute("DELETE FROM public.currency_configuration_audit_log WHERE actor_user_id = %s::uuid", (cls.admin_id,))

                    if cls.created_achs:
                        cur.execute("UPDATE public.user_achievements SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.user_achievements WHERE achievement_id = ANY(%s::uuid[])", (cls.created_achs,))
                        cur.execute("DELETE FROM public.achievement_definitions WHERE id = ANY(%s::uuid[])", (cls.created_achs,))
                    if cls.created_challenges:
                        cur.execute("UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                    for uid in (cls.admin_id, cls.user_id):
                        cur.execute("DELETE FROM public.xp_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_rank_history WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                    if cls.created_challenges:
                        cur.execute("DELETE FROM public.admin_challenge_audit_log WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.created_challenges,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.created_challenges,))

                    for uid in (cls.admin_id, cls.user_id):
                        cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                        cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def test_01_dynamic_currency_config_history_preview_and_protection(self):
        # 1. Admin auth enforcement
        app.dependency_overrides.pop(wallet_admin_dep, None)
        unauth = self.client.get("/api/wallet/admin/currency")
        self.assertIn(unauth.status_code, (401, 403))
        app.dependency_overrides[wallet_admin_dep] = lambda: self.admin_id

        # 2. Active ratio from DB
        spg = self.orig_spg
        new_spg = spg + 250
        cur0 = self.client.get("/api/wallet/admin/currency")
        self.assertEqual(cur0.status_code, 200)
        self.assertEqual(cur0.json()["active"]["silver_per_gold"], spg)

        # 3. Credit 2 Gold + 50 Silver at active ratio & 120 XP
        init_silver = 2 * spg + 50
        credit_wallet(
            user_id=self.user_id,
            gold_amount=2,
            silver_amount=50,
            source_type="ADMIN_GRANT",
            source_reference="curr-test-1",
            idempotency_key=f"curr-tx1-{uuid.uuid4()}",
            description="Initial grant",
        )
        credit_xp(
            user_id=self.user_id,
            xp_amount=120,
            source_type="ADMIN_BONUS",
            source_reference="curr-xp-1",
            idempotency_key=f"curr-xp1-{uuid.uuid4()}",
            description="XP stays independent",
        )

        # 4. Create published challenge & achievement under 100:1
        c_res = self.client.post(
            "/api/challenges-v2/admin/instances",
            json={
                "title": "Currency Pinned Challenge",
                "duration_days": 3,
                "completion_mode": "TOTAL_DAYS",
                "timezone": "UTC",
                "activity_reversal_policy": "RETAIN",
                "rules": {"schema_version": 1, "minimum_completed_days": 1},
                "activities": [
                    {
                        "activity_code": "STEPS",
                        "activity_name": "Steps",
                        "source_type": "STEP_COUNT",
                        "target_value": 1000,
                        "target_unit": "steps",
                        "aggregation": "SUM",
                        "is_required": True,
                        "is_active": True,
                    }
                ],
                "rewards": [
                    {
                        "reward_code": "JOIN_1G",
                        "reward_name": "Join 1G",
                        "trigger_type": "JOIN",
                        "gold_amount": 1,
                        "silver_amount": 0,
                        "xp_amount": 10,
                    }
                ],
            },
        )
        self.assertEqual(c_res.status_code, 201, c_res.text)
        cid = c_res.json()["challenge_id"]
        self.created_challenges.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish").status_code, 200)

        ach_res = self.client.post(
            "/api/achievements/admin",
            json={
                "code": f"CURR_ACH_{uuid.uuid4().hex[:6]}",
                "name": "Pinned Ach",
                "rule_ast": {"op": "XP_MIN", "minimum": 50},
                "gold_amount": 1,
                "silver_amount": 0,
                "xp_amount": 10,
            },
        )
        self.assertEqual(ach_res.status_code, 201, ach_res.text)
        self.created_achs.append(ach_res.json()["id"])
        self.assertEqual(ach_res.json()["coins"], spg)
        self.assertEqual(ach_res.json()["silver_per_gold_snapshot"], spg)

        # 5. Validate & Preview new_spg:1 (must not mutate wallet or active ratio)
        val_res = self.client.post("/api/wallet/admin/currency/validate", json={"silver_per_gold": new_spg})
        self.assertEqual(val_res.status_code, 200)
        self.assertTrue(val_res.json()["valid"])

        prev_res = self.client.post("/api/wallet/admin/currency/preview", json={"silver_per_gold": new_spg})
        self.assertEqual(prev_res.status_code, 200, prev_res.text)
        self.assertTrue(prev_res.json()["preview_only"])
        self.assertFalse(prev_res.json()["balances_mutated"])
        self.assertFalse(prev_res.json()["xp_affected"])
        self.assertIsNone(prev_res.json()["effective_from_utc"])

        dated_preview = self.client.post(
            "/api/wallet/admin/currency/preview",
            json={
                "silver_per_gold": new_spg,
                "effective_from": "2099-06-01T09:30:00+05:30",
            },
        )
        self.assertEqual(dated_preview.status_code, 200, dated_preview.text)
        self.assertEqual(
            dated_preview.json()["effective_from_utc"],
            "2099-06-01T04:00:00+00:00",
        )
        self.assertFalse(dated_preview.json()["balances_mutated"])

        naive_preview = self.client.post(
            "/api/wallet/admin/currency/preview",
            json={
                "silver_per_gold": new_spg,
                "effective_from": "2099-06-01T09:30:00",
            },
        )
        self.assertEqual(naive_preview.status_code, 422, naive_preview.text)
        self.assertEqual(
            naive_preview.json().get("detail") or naive_preview.json()["error"]["message"],
            "effective_from must be timezone-aware",
        )
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], init_silver)
        self.assertEqual(get_wallet_balance(self.user_id)["silver_per_gold"], spg)

        # 6. Exercise an audited deployment cutover through the internal versioning path.
        upd = update_currency_config(
            silver_per_gold=new_spg, actor_user_id=self.admin_id, reason="Rebalance Gold",
        )
        self.assertEqual(upd["config"]["silver_per_gold"], new_spg)
        self.assertEqual(upd["previous_silver_per_gold"], spg)

        conflicting_preview = self.client.post(
            "/api/wallet/admin/currency/preview",
            json={
                "silver_per_gold": new_spg + 100,
                "effective_from": upd["config"]["effective_from"].isoformat(),
            },
        )
        self.assertEqual(conflicting_preview.status_code, 422, conflicting_preview.text)
        self.assertEqual(
            conflicting_preview.json().get("detail") or conflicting_preview.json()["error"]["message"],
            "A currency configuration already exists at this effective_from timestamp",
        )

        # Wallet canonical Silver stays init_silver (no silent revaluation)
        w_after = get_wallet_balance(self.user_id)
        self.assertEqual(w_after["balance_silver"], init_silver)
        self.assertEqual(w_after["gold"], init_silver // new_spg)
        self.assertEqual(w_after["silver"], init_silver % new_spg)
        self.assertEqual(w_after["silver_per_gold"], new_spg)
        self.assertEqual(get_xp_summary(self.user_id)["total_xp"], 120)

        # /api/challenges-v2/admin/config-schema reflects new_spg:1 dynamically
        schema_res = self.client.get("/api/challenges-v2/admin/config-schema")
        self.assertEqual(schema_res.status_code, 200)
        self.assertEqual(schema_res.json()["currency"]["silver_per_gold"], new_spg)
        self.assertFalse(schema_res.json()["currency"]["xp_spendable"])

        # Credit 1 Gold at new_spg:1 -> adds new_spg Silver
        credit_wallet(
            user_id=self.user_id,
            gold_amount=1,
            silver_amount=0,
            source_type="ADMIN_GRANT",
            source_reference="curr-test-2",
            idempotency_key=f"curr-tx2-{uuid.uuid4()}",
            description="New ratio grant",
        )
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], init_silver + new_spg)

        # Historical transaction still shows original spg:1, new shows new_spg:1
        txs = list_wallet_transactions(self.user_id)["items"]
        self.assertEqual(txs[0]["silver_per_gold"], new_spg)
        self.assertEqual(txs[0]["gold"], 1)
        self.assertEqual(txs[1]["silver_per_gold"], spg)
        self.assertEqual(txs[1]["gold"], 2)
        self.assertEqual(txs[1]["silver"], 50)

        # Existing published challenge still awards its pinned spg Silver on join!
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], init_silver + new_spg + spg)

        # Audit log recorded the ratio update
        ov = self.client.get("/api/wallet/admin/currency").json()
        self.assertTrue(any(a["new_silver_per_gold"] == new_spg for a in ov["audit_log"]))
