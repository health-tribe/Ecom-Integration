"""Focused tests for UCGE Phase 3 — Gold, Silver & Universal Wallet Engine."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import unittest
from unittest.mock import MagicMock, patch
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role
from routers.wallet import get_current_user
from services.wallet_service import (
    InsufficientWalletBalanceError,
    adjust_wallet,
    credit_wallet,
    debit_wallet,
    get_active_currency_config,
    get_wallet_balance,
    initialize_wallet,
    normalize_to_silver,
    reconcile_wallet,
    reverse_transaction,
    split_silver_balance,
)


class TestUCGEPhase3CurrencyUnit(unittest.TestCase):
    def test_denomination_conversion_and_validation(self):
        spg = int(get_active_currency_config()["silver_per_gold"])
        self.assertEqual(normalize_to_silver(gold=1, silver=25), spg + 25)
        self.assertEqual(normalize_to_silver(gold=2, silver=0), 2 * spg)
        self.assertEqual(split_silver_balance(2 * spg + 50), {"total_silver": 2 * spg + 50, "gold": 2, "silver": 50})
        self.assertEqual(split_silver_balance(spg - 1), {"total_silver": spg - 1, "gold": 0, "silver": spg - 1})

        with self.assertRaises(TypeError):
            normalize_to_silver(gold=1.5, silver=0)  # type: ignore[arg-type]
        with self.assertRaises(TypeError):
            normalize_to_silver(gold=True, silver=0)  # type: ignore[arg-type]
        with self.assertRaises(ValueError):
            normalize_to_silver(gold=-1, silver=10)
        with self.assertRaises(ValueError):
            normalize_to_silver(gold=0, silver=0)


class TestUCGEPhase3WalletIntegration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.alias_id = str(uuid.uuid4())
        cls.other_user_id = str(uuid.uuid4())
        cls.created_users = [cls.admin_id, cls.user_id, cls.alias_id, cls.other_user_id]

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "W Admin"),
                        (cls.user_id, "W User"),
                        (cls.alias_id, "W Alias"),
                        (cls.other_user_id, "W Other"),
                    ):
                        cur.execute(
                            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE) ON CONFLICT (id) DO NOTHING",
                            (uid, f"{uid}@test.local"),
                        )
                        cur.execute(
                            "INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s) ON CONFLICT (id) DO NOTHING",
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
                    cur.execute("DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_coin_wallets WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = %s::uuid OR auth_user_id = ANY(%s::uuid[])", (cls.user_id, cls.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_user(self, uid: str):
        app.dependency_overrides[get_current_user] = lambda: uid

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def test_01_init_credit_debit_idempotency_and_insufficient_balance(self):
        w0 = initialize_wallet(self.alias_id)
        self.assertEqual(w0["user_id"], self.user_id)
        self.assertEqual(w0["balance_silver"], 0)

        # Credit 1 Gold + 50 Silver = 150 Silver
        c1 = credit_wallet(
            user_id=self.alias_id,
            gold_amount=1,
            silver_amount=50,
            source_type="CHALLENGE_REWARD",
            source_reference="ch:1",
            idempotency_key="k-earn-1",
            description="Challenge milestone",
        )
        spg = int(get_active_currency_config()["silver_per_gold"])
        expected_c1 = spg + 50
        self.assertFalse(c1["duplicate"])
        self.assertEqual(c1["wallet"]["balance_silver"], expected_c1)
        self.assertEqual((c1["wallet"]["gold"], c1["wallet"]["silver"]), (1, 50))
        self.assertEqual(c1["transaction"]["balance_before_silver"], 0)
        self.assertEqual(c1["transaction"]["balance_after_silver"], expected_c1)

        # Duplicate idempotency key does not double-credit
        c1_dup = credit_wallet(
            user_id=self.user_id,
            gold_amount=1,
            silver_amount=50,
            source_type="CHALLENGE_REWARD",
            idempotency_key="k-earn-1",
        )
        self.assertTrue(c1_dup["duplicate"])
        self.assertEqual(c1_dup["wallet"]["balance_silver"], expected_c1)

        # Debit 75 Silver -> expected_c1 - 75 Silver remaining
        d1 = debit_wallet(
            user_id=self.user_id,
            silver_amount=75,
            source_type="STREAK_FREEZE",
            idempotency_key="k-spend-1",
            description="Streak freeze",
        )
        rem_after_d1 = expected_c1 - 75
        self.assertEqual(d1["wallet"]["balance_silver"], rem_after_d1)
        self.assertEqual(d1["transaction"]["amount_silver"], -75)

        # Insufficient balance rejected
        with self.assertRaises(InsufficientWalletBalanceError):
            debit_wallet(
                user_id=self.user_id,
                silver_amount=rem_after_d1 + 25,
                source_type="PRODUCT_REDEMPTION",
                idempotency_key="k-spend-fail",
            )
        self.assertEqual(get_wallet_balance(self.user_id)["balance_silver"], rem_after_d1)

        # Admin adjustment (+25 Silver -> spg Silver = 1 Gold)
        adj = adjust_wallet(
            user_id=self.user_id,
            delta_silver=25,
            idempotency_key="k-adj-1",
            reason="Support goodwill",
            admin_user_id=self.admin_id,
        )
        self.assertEqual((adj["wallet"]["gold"], adj["wallet"]["silver"]), (1, 0))

    def test_02_reversal_outstanding_recovery_and_auto_offset(self):
        spg = int(get_active_currency_config()["silver_per_gold"])
        u = self.other_user_id
        # Earn 2 Gold, spend (2*spg - 50) Silver (leaving 50 Silver)
        e = credit_wallet(
            user_id=u,
            gold_amount=2,
            source_type="CHALLENGE_REWARD",
            idempotency_key="rev-earn-1",
            description="2 Gold earned",
        )
        spend_amt = 2 * spg - 50
        debit_wallet(
            user_id=u,
            silver_amount=spend_amt,
            source_type="PRODUCT_REDEMPTION",
            idempotency_key="rev-spend-1",
        )
        # Reverse the 2*spg Silver earn -> recovers 50 now, spend_amt outstanding
        rev = reverse_transaction(
            user_id=u,
            original_transaction_id=e["transaction"]["id"],
            idempotency_key="rev-op-1",
            reason="Activity revoked",
        )
        self.assertEqual(rev["status"], "PARTIAL_RECOVERY")
        self.assertEqual(rev["recovered_silver"], 50)
        self.assertEqual(rev["outstanding_added_silver"], spend_amt)
        self.assertEqual(rev["wallet"]["balance_silver"], 0)
        self.assertEqual(rev["wallet"]["outstanding_recovery_silver"], spend_amt)

        # Next earn of 2 Gold automatically offsets spend_amt via REVERSAL_RECOVERY -> net +50 Silver
        e2 = credit_wallet(
            user_id=u,
            gold_amount=2,
            source_type="CHALLENGE_REWARD",
            idempotency_key="rev-earn-2",
        )
        self.assertIsNotNone(e2["recovery_transaction"])
        self.assertEqual(e2["recovery_transaction"]["transaction_type"], "REVERSAL_RECOVERY")
        self.assertEqual(e2["recovery_transaction"]["amount_silver"], -spend_amt)
        self.assertEqual(e2["wallet"]["balance_silver"], 50)
        self.assertEqual(e2["wallet"]["outstanding_recovery_silver"], 0)

        rec = reconcile_wallet(u)
        self.assertTrue(rec["is_balanced"])
        self.assertEqual(rec["discrepancy_silver"], 0)

    def test_03_concurrent_debits_prevent_negative_balance(self):
        # Set up exactly 100 Silver for a fresh user check via unique idempotency
        u = self.other_user_id
        # other_user_id currently has 50 Silver; credit 50 more -> 100 Silver
        credit_wallet(user_id=u, silver_amount=50, source_type="REFERRAL", idempotency_key="conc-topup")

        def try_spend(idx: int):
            try:
                debit_wallet(
                    user_id=u,
                    silver_amount=60,
                    source_type="PRODUCT_REDEMPTION",
                    idempotency_key=f"conc-spend-{idx}",
                )
                return "OK"
            except InsufficientWalletBalanceError:
                return "INSUFFICIENT"

        with ThreadPoolExecutor(max_workers=4) as pool:
            outcomes = list(pool.map(try_spend, range(4)))

        self.assertEqual(outcomes.count("OK"), 1)
        self.assertEqual(outcomes.count("INSUFFICIENT"), 3)
        self.assertEqual(get_wallet_balance(u)["balance_silver"], 40)
        self.assertTrue(reconcile_wallet(u)["is_balanced"])

    def test_04_user_and_admin_apis_and_authorization(self):
        spg = int(get_active_currency_config()["silver_per_gold"])
        self._as_user(self.user_id)
        bal = self.client.get("/api/wallet/balance")
        self.assertEqual(bal.status_code, 200, bal.text)
        self.assertEqual(bal.json()["balance_silver"], spg)

        txs = self.client.get("/api/wallet/transactions?limit=2&offset=0")
        self.assertEqual(txs.status_code, 200)
        self.assertGreaterEqual(txs.json()["total"], 3)
        self.assertEqual(len(txs.json()["items"]), 2)
        tx_id = txs.json()["items"][0]["id"]

        tx_detail = self.client.get(f"/api/wallet/transactions/{tx_id}")
        self.assertEqual(tx_detail.status_code, 200)

        # Other user cannot read user_id's transaction
        self._as_user(self.other_user_id)
        self.assertEqual(self.client.get(f"/api/wallet/transactions/{tx_id}").status_code, 404)

        # Admin inspection + reconciliation
        self._as_admin()
        a_bal = self.client.get(f"/api/wallet/admin/users/{self.user_id}")
        self.assertEqual(a_bal.status_code, 200)
        self.assertEqual(a_bal.json()["balance_silver"], spg)

        a_txs = self.client.get(f"/api/wallet/admin/users/{self.user_id}/transactions")
        self.assertEqual(a_txs.status_code, 200)

        a_rec = self.client.get(f"/api/wallet/admin/users/{self.user_id}/reconcile")
        self.assertEqual(a_rec.status_code, 200)
        self.assertTrue(a_rec.json()["is_balanced"])
        self.assertIsNone(a_rec.json()["denomination_reconciliation"])

        # No public credit or debit routes exist
        self.assertEqual(self.client.post("/api/wallet/credit", json={}).status_code, 404)
        self.assertEqual(self.client.post("/api/wallet/debit", json={}).status_code, 404)


class TestWalletDenominationReconciliation(unittest.TestCase):
    def test_matching_combined_total_can_have_a_gold_discrepancy(self):
        user_id = str(uuid.uuid4())
        conn = MagicMock()
        cur = conn.cursor.return_value.__enter__.return_value
        wallet = {
            "balance": 500,
            "outstanding_recovery_balance": 0,
            "wallet_storage_version": "DENOMINATION_SPLIT",
            "gold_balance": 4,
            "silver_balance": 100,
        }
        cur.fetchone.side_effect = [
            wallet,
            {"ledger_sum": 500, "tx_count": 3},
            wallet,
        ]
        cur.fetchall.return_value = [
            {"coin_denomination": "GOLD", "ledger_sum": 3, "tx_count": 1},
            {"coin_denomination": "SILVER", "ledger_sum": 100, "tx_count": 2},
        ]

        with (
            patch("services.wallet_service._get_connection", return_value=conn),
            patch("services.wallet_service.resolve_canonical_user_id", return_value=user_id),
            patch("services.wallet_service.get_silver_per_gold", return_value=100),
        ):
            result = reconcile_wallet(user_id)

        self.assertTrue(result["is_balanced"])
        self.assertEqual(result["denomination_reconciliation"], {
            "user_id": user_id,
            "wallet_exists": True,
            "wallet_storage_version": "DENOMINATION_SPLIT",
            "gold_balance": 4,
            "gold_ledger_sum": 3,
            "gold_discrepancy": 1,
            "gold_transaction_count": 1,
            "silver_balance": 100,
            "silver_ledger_sum": 100,
            "silver_discrepancy": 0,
            "silver_transaction_count": 2,
            "is_balanced": False,
        })
        conn.set_session.assert_called_once_with(
            isolation_level="REPEATABLE READ", readonly=True
        )
