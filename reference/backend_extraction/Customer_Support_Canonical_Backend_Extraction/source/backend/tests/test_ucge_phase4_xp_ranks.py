"""Focused tests for UCGE Phase 4 — Universal XP & Rank Progression Engine."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import unittest
import uuid

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role
from routers.xp import get_current_user
from services.xp_service import credit_xp, get_xp_summary, reverse_xp


class TestUCGEPhase4XPRanks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user_id = str(uuid.uuid4())
        cls.alias_id = str(uuid.uuid4())
        cls.other_id = str(uuid.uuid4())
        cls.created_users = [cls.admin_id, cls.user_id, cls.alias_id, cls.other_id]
        cls.created_rank_ids: list[str] = []

        conn = _get_connection()
        try:
            with conn:
                with conn.cursor() as cur:
                    for uid, label in (
                        (cls.admin_id, "XP Admin"),
                        (cls.user_id, "XP User"),
                        (cls.alias_id, "XP Alias"),
                        (cls.other_id, "XP Other"),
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
                    cur.execute("DELETE FROM public.user_rank_history WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.xp_transactions WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = ANY(%s::uuid[])", (cls.created_users,))
                    if cls.created_rank_ids:
                        cur.execute("DELETE FROM public.rank_definitions WHERE id = ANY(%s::uuid[])", (cls.created_rank_ids,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = %s::uuid OR auth_user_id = ANY(%s::uuid[])", (cls.user_id, cls.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (cls.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (cls.created_users,))
        finally:
            conn.close()

    def _as_user(self, uid: str):
        app.dependency_overrides[get_current_user] = lambda: uid

    def _as_admin(self):
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id

    def test_01_xp_accumulation_idempotency_multi_promotion_and_max_rank(self):
        # Initial rank via alias -> Green Horn (0 XP)
        s0 = get_xp_summary(self.alias_id)
        self.assertEqual(s0["user_id"], self.user_id)
        self.assertEqual(s0["current_rank"]["rank_code"], "GREEN_HORN")
        self.assertEqual(s0["next_rank"]["rank_code"], "GLADIATOR")
        self.assertEqual(s0["remaining_xp_to_next"], 500)

        # Single credit of 1600 XP via alias -> crosses GLADIATOR (500) and EPIC (1500)
        c1 = credit_xp(
            user_id=self.alias_id,
            xp_amount=1600,
            source_type="CHALLENGE_COMPLETION",
            source_reference="ch:1",
            idempotency_key="xp-1",
            description="Completed 30-day challenge",
        )
        self.assertFalse(c1["duplicate"])
        self.assertEqual([p["rank_code"] for p in c1["promotions"]], ["GLADIATOR", "EPIC"])
        self.assertEqual(c1["summary"]["current_rank"]["rank_code"], "EPIC")
        self.assertEqual(c1["summary"]["next_rank"]["rank_code"], "MYTHIC")
        self.assertEqual(c1["summary"]["remaining_xp_to_next"], 1900)

        # Duplicate idempotency key -> no extra XP or promotions
        c1_dup = credit_xp(
            user_id=self.user_id,
            xp_amount=1600,
            source_type="CHALLENGE_COMPLETION",
            idempotency_key="xp-1",
        )
        self.assertTrue(c1_dup["duplicate"])
        self.assertEqual(c1_dup["summary"]["total_xp"], 1600)

        # Jump to max rank (GOD_LIKE at 20,000+)
        c_max = credit_xp(
            user_id=self.user_id,
            xp_amount=20000,
            source_type="MILESTONE",
            idempotency_key="xp-max",
        )
        self.assertEqual(c_max["summary"]["current_rank"]["rank_code"], "GOD_LIKE")
        self.assertTrue(c_max["summary"]["is_max_rank"])
        self.assertIsNone(c_max["summary"]["next_rank"])
        self.assertEqual(c_max["summary"]["remaining_xp_to_next"], 0)
        self.assertEqual(c_max["summary"]["progress_percentage"], 100.0)

    def test_02_concurrent_xp_credits_and_audited_reversal_downgrade(self):
        u = self.other_id

        def worker_credit(i: int):
            return credit_xp(
                user_id=u,
                xp_amount=200,
                source_type="DAILY_ACTIVITY",
                idempotency_key=f"conc-xp-{i}",
            )

        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(worker_credit, range(4)))

        # 4 * 200 = 800 XP -> promoted to GLADIATOR (500)
        s = get_xp_summary(u)
        self.assertEqual(s["total_xp"], 800)
        self.assertEqual(s["lifetime_xp"], 800)
        self.assertEqual(s["current_rank"]["rank_code"], "GLADIATOR")

        # Audited reversal of two 200-XP transactions -> 400 XP -> CORRECTION_DOWNGRADE to GREEN_HORN
        self._as_user(u)
        txs = self.client.get("/api/xp/transactions").json()["items"]
        r1 = reverse_xp(user_id=u, original_transaction_id=txs[0]["id"], idempotency_key="rev-xp-1", reason="Invalid log 1")
        r2 = reverse_xp(user_id=u, original_transaction_id=txs[1]["id"], idempotency_key="rev-xp-2", reason="Invalid log 2")
        self.assertEqual(r2["summary"]["total_xp"], 400)
        self.assertEqual(r2["summary"]["current_rank"]["rank_code"], "GREEN_HORN")
        self.assertEqual(r2["rank_changes"][0]["event_type"], "CORRECTION_DOWNGRADE")

    def test_03_rank_admin_crud_validation_and_user_apis(self):
        self._as_admin()
        # Overlapping threshold (level 8 with min_xp=100 < GOD_LIKE 20000) -> 422
        bad_rank = {
            "rank_code": "OVERLAP_RANK",
            "rank_name": "Overlap",
            "rank_level": 8,
            "display_order": 8,
            "min_xp": 100,
        }
        self.assertEqual(self.client.post("/api/xp/admin/ranks", json=bad_rank).status_code, 422)

        # Valid 8th rank -> 201
        good_rank = {
            "rank_code": "TRANSCENDENT",
            "rank_name": "Transcendent",
            "rank_level": 8,
            "display_order": 8,
            "min_xp": 30000,
            "description": "Beyond God Like",
        }
        rr = self.client.post("/api/xp/admin/ranks", json=good_rank)
        self.assertEqual(rr.status_code, 201, rr.text)
        self.created_rank_ids.append(rr.json()["id"])

        # User endpoints
        self._as_user(self.user_id)
        self.assertEqual(self.client.get("/api/xp/summary").status_code, 200)
        self.assertEqual(self.client.get("/api/xp/rank").json()["next_rank"]["rank_code"], "TRANSCENDENT")
        self.assertGreaterEqual(len(self.client.get("/api/xp/ranks").json()["ranks"]), 8)
        self.assertGreaterEqual(self.client.get("/api/xp/rank/history").json()["total"], 3)

        # Admin inspection endpoints
        self._as_admin()
        self.assertEqual(self.client.get(f"/api/xp/admin/users/{self.user_id}/summary").status_code, 200)
        self.assertEqual(self.client.get(f"/api/xp/admin/users/{self.user_id}/transactions").status_code, 200)
        self.assertEqual(self.client.get(f"/api/xp/admin/users/{self.user_id}/rank-history").status_code, 200)

        # No unrestricted public XP credit endpoint exists
        self.assertEqual(self.client.post("/api/xp/credit", json={}).status_code, 404)
