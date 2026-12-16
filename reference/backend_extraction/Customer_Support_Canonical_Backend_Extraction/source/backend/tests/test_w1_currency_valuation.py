"""Focused tests for W1 — Dynamic Monetary Coin Valuation."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import unittest
import uuid

from fastapi.testclient import TestClient

from main import app
from migrations.runners import apply_w1_currency_valuation_migration
from repositories.profiles import _get_connection
from routers.admin import require_admin_role as wallet_admin_dep
from routers.challenges import get_current_user
from services.wallet_service import credit_wallet, get_wallet_balance, update_currency_config


class TestW1CurrencyMonetaryValuation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        apply_w1_currency_valuation_migration.migrate()
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                for uid, label in ((cls.admin_id, "W1 Admin"), (cls.user_id, "W1 User")):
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
        app.dependency_overrides[get_current_user] = lambda: self.user_id

    def tearDown(self):
        app.dependency_overrides.clear()

    @classmethod
    def tearDownClass(cls):
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.currency_configurations SET is_active = FALSE WHERE version_number > 1")
                cur.execute("UPDATE public.currency_configurations SET is_active = TRUE, status = 'EFFECTIVE', effective_until = NULL WHERE version_number = 1")
                cur.execute("DELETE FROM public.currency_configuration_audit_log WHERE actor_user_id = %s::uuid", (cls.admin_id,))
                cur.execute("DELETE FROM public.currency_configurations WHERE version_number > 1")
                for uid in (cls.admin_id, cls.user_id):
                    cur.execute("DELETE FROM public.coin_transactions WHERE user_id = %s::uuid", (uid,))
                    cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = %s::uuid", (uid,))
                    cur.execute("DELETE FROM public.profiles WHERE id = %s::uuid", (uid,))
                    cur.execute("DELETE FROM auth.users WHERE id = %s::uuid", (uid,))
        finally:
            conn.close()

    def test_01_default_updates_validation_independent_and_balance_preservation(self):
        # RBAC enforced
        app.dependency_overrides.pop(wallet_admin_dep, None)
        self.assertIn(self.client.get("/api/wallet/admin/currency").status_code, (401, 403))
        app.dependency_overrides[wallet_admin_dep] = lambda: self.admin_id

        # Default 1 Gold = INR 1 (paise_per_gold=100)
        cur0 = self.client.get("/api/wallet/admin/currency")
        self.assertEqual(cur0.status_code, 200)
        self.assertEqual(cur0.json()["active"]["paise_per_gold"], 100)
        self.assertEqual(cur0.json()["active"]["inr_per_gold"], "1.00")

        credit_wallet(
            user_id=self.user_id,
            silver_amount=250,
            source_type="ADMIN_GRANT",
            source_reference="w1-seed",
            idempotency_key=f"w1-seed-{uuid.uuid4()}",
            description="Seed 250 Silver",
        )

        # Reject negative, zero, and explicit null
        for bad in (
            {"paise_per_gold": 0, "reason": "zero"},
            {"paise_per_gold": -50, "reason": "neg"},
            {"paise_per_gold": None, "reason": "null"},
            {"silver_per_gold": None, "reason": "null spg"},
            {"reason": "missing both"},
        ):
            self.assertEqual(self.client.put("/api/wallet/admin/currency", json=bad).status_code, 422)

        # Update Gold to Rs 2 (200 paise) independently -> silver_per_gold preserved
        prev_spg = cur0.json()["active"]["silver_per_gold"]
        r2 = self.client.put(
            "/api/wallet/admin/currency",
            json={"paise_per_gold": 200, "reason": "Update Gold to INR 2"},
        )
        self.assertEqual(r2.status_code, 200, r2.text)
        self.assertEqual(r2.json()["config"]["paise_per_gold"], 200)
        self.assertEqual(r2.json()["config"]["inr_per_gold"], "2.00")
        self.assertEqual(r2.json()["config"]["silver_per_gold"], prev_spg)

        # Update silver_per_gold to 1000 independently -> paise_per_gold=200 preserved, paise_per_silver="0.2"
        r1000 = update_currency_config(
            silver_per_gold=1000, actor_user_id=self.admin_id, reason="Set 1000 Silver per Gold",
        )
        self.assertEqual(r1000["config"]["paise_per_gold"], 200)
        self.assertEqual(r1000["config"]["paise_per_silver"], "0.2")

        # Update Gold to Rs 0.50 (50 paise) -> paise_per_silver="0.05", balance unchanged (250)
        r50 = self.client.put(
            "/api/wallet/admin/currency",
            json={"paise_per_gold": 50, "reason": "Update Gold to INR 0.50"},
        )
        self.assertEqual(r50.status_code, 200, r50.text)
        self.assertEqual(r50.json()["config"]["inr_per_gold"], "0.50")
        self.assertEqual(r50.json()["config"]["paise_per_silver"], "0.05")

        bal = self.client.get("/api/wallet/balance").json()
        self.assertEqual(bal["balance_silver"], 250)
        self.assertEqual(bal["paise_per_gold"], 50)
        self.assertEqual(bal["inr_per_gold"], "0.50")
        self.assertEqual(bal["paise_per_silver"], "0.05")

        # Scheduled future activation + preview + audit history
        future = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
        val = self.client.post("/api/wallet/admin/currency/validate", json={"paise_per_gold": 300, "effective_from": future})
        self.assertEqual(val.status_code, 200)
        self.assertTrue(val.json()["valid"])

        prev = self.client.post("/api/wallet/admin/currency/preview", json={"paise_per_gold": 300})
        self.assertEqual(prev.status_code, 200)
        self.assertFalse(prev.json()["balances_mutated"])
        self.assertEqual(prev.json()["proposed_paise_per_gold"], 300)

        sched = self.client.put(
            "/api/wallet/admin/currency",
            json={"paise_per_gold": 300, "reason": "Scheduled valuation", "effective_from": future},
        )
        self.assertEqual(sched.status_code, 200)
        self.assertEqual(sched.json()["config"]["status"], "SCHEDULED")
        self.assertEqual(get_wallet_balance(self.user_id)["paise_per_gold"], 50)

        # Concurrent updates serialize cleanly without error
        def _upd(ppg: int) -> int:
            return TestClient(app).put(
                "/api/wallet/admin/currency",
                json={"paise_per_gold": ppg, "reason": f"Concurrent {ppg}"},
            ).status_code

        with ThreadPoolExecutor(max_workers=2) as pool:
            codes = list(pool.map(_upd, [120, 140]))
        self.assertEqual(codes, [200, 200])
