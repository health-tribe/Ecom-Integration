"""Reusable regression tests for T01/T02/T03 defect fixes and currency conversion execute API."""

from __future__ import annotations

import os
import unittest
import uuid

os.environ["LOCAL_AUTH_ENABLED"] = "true"

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from services.local_auth import issue_local_tokens
from services.wallet_service import (
    credit_wallet,
    get_active_currency_config,
    get_wallet_balance,
    reconcile_wallet,
)


def _auth_header(uid: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {issue_local_tokens(uid)['access_token']}"}


class TestT01T03DefectRegressions(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.client = TestClient(app)
        cls.admin_id = str(uuid.uuid4())
        cls.user1_id = str(uuid.uuid4())
        cls.user2_id = str(uuid.uuid4())
        cls.user_ids = [cls.admin_id, cls.user1_id, cls.user2_id]
        cls.challenge_ids: list[str] = []
        cls.tribe_ids: list[str] = []
        cls.test_policy_ver = None

        with _get_connection() as conn:
            with conn.cursor() as cur:
                for uid in cls.user_ids:
                    email = f"reg-{uid[:8]}@test.local"
                    cur.execute(
                        "INSERT INTO auth.users (id, email, created_at, updated_at) VALUES (%s::uuid, %s, NOW(), NOW())",
                        (uid, email),
                    )
                    cur.execute(
                        "INSERT INTO public.profiles (id, email, username, created_at) VALUES (%s::uuid, %s, %s, NOW())",
                        (uid, email, f"reg_{uid[:8]}"),
                    )
                    cur.execute(
                        """
                        INSERT INTO public.user_identity_links (
                            auth_user_id, canonical_user_id, identity_type, is_verified, is_active
                        ) VALUES (%s::uuid, %s::uuid, 'canonical', TRUE, TRUE)
                        ON CONFLICT DO NOTHING
                        """,
                        (uid, uid),
                    )
                cur.execute(
                    "INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin') ON CONFLICT DO NOTHING",
                    (cls.admin_id,),
                )
            conn.commit()

    @classmethod
    def tearDownClass(cls) -> None:
        with _get_connection() as conn:
            with conn.cursor() as cur:
                # Restore original conversion policy without deleting historical rows
                if cls.test_policy_ver is not None:
                    cur.execute("UPDATE public.coin_conversion_policies SET is_active = FALSE WHERE version_number = %s", (cls.test_policy_ver,))
                    cur.execute("UPDATE public.coin_conversion_policies SET is_active = TRUE WHERE version_number = %s", (cls.orig_policy_ver,))

                for tid in cls.tribe_ids:
                    cur.execute("DELETE FROM public.tribe_members WHERE tribe_id = %s::uuid", (tid,))
                    cur.execute("DELETE FROM public.tribes WHERE id = %s::uuid", (tid,))
                if cls.challenge_ids:
                    cur.execute(
                        "UPDATE public.challenge_reward_claims SET coin_transaction_id = NULL, xp_transaction_id = NULL WHERE challenge_id = ANY(%s::uuid[])",
                        (cls.challenge_ids,),
                    )
                cur.execute(
                    "DELETE FROM public.coin_transactions WHERE user_id = ANY(%s::uuid[]) AND transaction_type NOT IN ('CONVERSION_DEBIT', 'CONVERSION_CREDIT')",
                    (cls.user_ids,),
                )
                cur.execute(
                    "DELETE FROM public.user_coin_wallets w WHERE w.user_id = ANY(%s::uuid[]) AND NOT EXISTS (SELECT 1 FROM public.coin_transactions t WHERE t.user_id = w.user_id)",
                    (cls.user_ids,),
                )
                cur.execute("DELETE FROM public.xp_transactions WHERE user_id = ANY(%s::uuid[])", (cls.user_ids,))
                cur.execute("DELETE FROM public.user_xp_accounts WHERE user_id = ANY(%s::uuid[])", (cls.user_ids,))
                if cls.challenge_ids:
                    cur.execute("DELETE FROM public.admin_challenge_audit_log WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (cls.challenge_ids,))
                    cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (cls.challenge_ids,))
                cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (cls.user_ids,))
                cur.execute(
                    "DELETE FROM public.user_identity_links u WHERE u.canonical_user_id = ANY(%s::uuid[]) AND NOT EXISTS (SELECT 1 FROM public.coin_transactions t WHERE t.user_id = u.canonical_user_id)",
                    (cls.user_ids,),
                )
                cur.execute(
                    "DELETE FROM public.profiles p WHERE p.id = ANY(%s::uuid[]) AND NOT EXISTS (SELECT 1 FROM public.coin_transactions t WHERE t.user_id = p.id)",
                    (cls.user_ids,),
                )
                cur.execute(
                    "DELETE FROM auth.users a WHERE a.id = ANY(%s::uuid[]) AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = a.id)",
                    (cls.user_ids,),
                )
            conn.commit()

    def test_01_timezone_validate_draft_list_reward_fk_and_saved_validate(self) -> None:
        # T01-D02: validate and create both reject unknown IANA timezone
        bad_tz = {
            "title": "Bad TZ",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Unavailable",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [
                {
                    "activity_code": "STEPS_V1",
                    "activity_name": "Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 1000,
                    "target_unit": "steps",
                    "aggregation": "MAX",
                }
            ],
        }
        v_bad = self.client.post("/api/challenges-v2/admin/instances/validate", json=bad_tz, headers=_auth_header(self.admin_id))
        self.assertEqual(v_bad.status_code, 200)
        self.assertFalse(v_bad.json()["valid"])
        c_bad = self.client.post("/api/challenges-v2/admin/instances", json=bad_tz, headers=_auth_header(self.admin_id))
        self.assertEqual(c_bad.status_code, 422)

        # Create draft with activity-linked reward
        orig_title = f"Orig Draft {uuid.uuid4().hex[:6]}"
        draft_payload = {
            "title": orig_title,
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [
                {
                    "activity_code": "STEPS_V1",
                    "activity_name": "Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 1000,
                    "target_unit": "steps",
                    "aggregation": "MAX",
                }
            ],
            "rewards": [
                {
                    "reward_code": "ACT_WIN",
                    "reward_name": "Activity Win",
                    "trigger_type": "ACTIVITY_COMPLETION",
                    "activity_code": "STEPS_V1",
                    "silver_amount": 25,
                }
            ],
        }
        cr = self.client.post("/api/challenges-v2/admin/instances", json=draft_payload, headers=_auth_header(self.admin_id))
        self.assertEqual(cr.status_code, 201, cr.text)
        cid = cr.json()["challenge_id"]
        self.challenge_ids.append(cid)

        # T02-D02: Replace activities + linked rewards atomically on draft PUT
        cfg = self.client.get(f"/api/challenges-v2/admin/instances/{cid}", headers=_auth_header(self.admin_id)).json()
        new_title = f"Updated Draft {uuid.uuid4().hex[:6]}"
        upd_payload = {
            **draft_payload,
            "title": new_title,
            "expected_version_lock": cfg["version_lock"],
            "activities": [
                {
                    "activity_code": "STEPS_V2",
                    "activity_name": "Steps V2",
                    "source_type": "STEP_COUNT",
                    "target_value": 2000,
                    "target_unit": "steps",
                    "aggregation": "MAX",
                }
            ],
            "rewards": [
                {
                    "reward_code": "ACT_WIN_V2",
                    "reward_name": "Activity Win V2",
                    "trigger_type": "ACTIVITY_COMPLETION",
                    "activity_code": "STEPS_V2",
                    "silver_amount": 40,
                }
            ],
        }
        put_res = self.client.put(f"/api/challenges-v2/admin/instances/{cid}", json=upd_payload, headers=_auth_header(self.admin_id))
        self.assertEqual(put_res.status_code, 200, put_res.text)

        # Search applies to the displayed draft title before pagination.
        for summary_only in (True, False):
            for title, expected in ((new_title.lower(), [cid]), (orig_title, [])):
                result = self.client.get(
                    "/api/challenges-v2/admin/instances",
                    params={"summary_only": summary_only, "q": title, "limit": 1},
                    headers=_auth_header(self.admin_id),
                )
                self.assertEqual(result.status_code, 200, result.text)
                self.assertEqual([str(item["id"]) for item in result.json()], expected)
                if expected:
                    self.assertEqual(result.json()[0]["title"], new_title)

        # T02-D03: Saved validation resolves activity_id -> activity_code
        val_saved = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/validate", headers=_auth_header(self.admin_id))
        self.assertEqual(val_saved.status_code, 200, val_saved.text)
        self.assertTrue(val_saved.json()["valid"], val_saved.json())

    def test_02_existing_enrollment_idempotency_after_v2_eligibility_change(self) -> None:
        # T02-D04: Open v1 -> user1 joins -> v2 allowlist excludes user1 -> user1 retry join still returns active enrollment
        v1_payload = {
            "title": f"Elig V1 {uuid.uuid4().hex[:6]}",
            "duration_days": 3,
            "completion_mode": "TOTAL_DAYS",
            "timezone": "Asia/Kolkata",
            "rules": {"schema_version": 1, "minimum_completed_days": 1},
            "activities": [
                {
                    "activity_code": "STEPS_E1",
                    "activity_name": "Steps",
                    "source_type": "STEP_COUNT",
                    "target_value": 1000,
                    "target_unit": "steps",
                    "aggregation": "MAX",
                }
            ],
        }
        cr = self.client.post("/api/challenges-v2/admin/instances", json=v1_payload, headers=_auth_header(self.admin_id))
        self.assertEqual(cr.status_code, 201, cr.text)
        cid = cr.json()["challenge_id"]
        self.challenge_ids.append(cid)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=_auth_header(self.admin_id)).status_code, 200)

        j1 = self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=_auth_header(self.user1_id))
        self.assertEqual(j1.status_code, 200, j1.text)
        eid = j1.json()["enrollment_id"]

        # Create & publish v2 restricting eligibility to user2 only
        v2_res = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/versions", json={}, headers=_auth_header(self.admin_id))
        self.assertEqual(v2_res.status_code, 201, v2_res.text)
        cfg2 = self.client.get(f"/api/challenges-v2/admin/instances/{cid}", headers=_auth_header(self.admin_id)).json()
        v2_upd = {
            **v1_payload,
            "expected_version_lock": cfg2["version_lock"],
            "rules": {"schema_version": 1, "minimum_completed_days": 1, "eligibility": {"allowed_user_ids": [self.user2_id]}},
        }
        self.assertEqual(self.client.put(f"/api/challenges-v2/admin/instances/{cid}", json=v2_upd, headers=_auth_header(self.admin_id)).status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish", headers=_auth_header(self.admin_id)).status_code, 200)

        # Retry join by user1 returns existing active enrollment instead of 403
        j1_retry = self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=_auth_header(self.user1_id))
        self.assertEqual(j1_retry.status_code, 200, j1_retry.text)
        self.assertTrue(j1_retry.json()["already_joined"])
        self.assertEqual(j1_retry.json()["enrollment_id"], eid)

        # Unenrolled ineligible user1-like check? Wait: user2 is eligible and can join v2
        j2 = self.client.post(f"/api/challenges-v2/official/{cid}/join", headers=_auth_header(self.user2_id))
        self.assertEqual(j2.status_code, 200, j2.text)

        path = f"/api/challenges-v2/official/{cid}/join"
        headers = _auth_header(self.user1_id)
        with _get_connection() as conn, conn.cursor() as cur:
            cur.execute("UPDATE public.challenges SET enrollment_end_at = NOW() - INTERVAL '1 hour' WHERE id = %s", (cid,))
        retry = self.client.post(path, headers=headers)
        self.assertEqual(retry.status_code, 200, retry.text)
        self.assertEqual(retry.json()["enrollment_id"], eid)
        self.assertEqual(self.client.post(path, headers=_auth_header(self.admin_id)).status_code, 404)

        for status in ("COMPLETED", "FAILED", "ABORTED"):
            with _get_connection() as conn, conn.cursor() as cur:
                cur.execute("UPDATE public.challenge_participants SET status = %s WHERE id = %s", (status, eid))
            retry = self.client.post(path, headers=headers)
            self.assertEqual(retry.status_code, 409, retry.text)
            self.assertIn(status, retry.text)

    def test_admin_currency_ratio_is_read_only(self) -> None:
        path = "/api/wallet/admin/currency"
        headers = _auth_header(self.admin_id)
        before = self.client.get(path, headers=headers)
        self.assertEqual(before.status_code, 200, before.text)
        self.assertEqual(before.json()["policy_silver_per_gold"], 1000)
        for ratio in (500, 1000):
            response = self.client.put(
                path,
                json={"silver_per_gold": ratio, "paise_per_gold": 100, "reason": "Test locked ratio"},
                headers=headers,
            )
            self.assertEqual(response.status_code, 422, response.text)
        self.assertEqual(self.client.get(path, headers=headers).json()["effective"], before.json()["effective"])

    def test_03_currency_conversion_execute_and_tribe_403_auth(self) -> None:
        # 1) T03-D03 verification: non-owner tribe delete & role update return 403
        tr = self.client.post(
            "/api/tribes/",
            json={"name": f"Reg Tribe {uuid.uuid4().hex[:6]}", "privacy": "PUBLIC"},
            headers=_auth_header(self.user1_id),
        )
        self.assertEqual(tr.status_code, 201, tr.text)
        tid = tr.json()["id"]
        self.tribe_ids.append(tid)
        self.assertEqual(self.client.post(f"/api/tribes/{tid}/join", headers=_auth_header(self.user2_id)).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/tribes/{tid}", headers=_auth_header(self.user2_id)).status_code, 403)
        self.assertEqual(
            self.client.patch(f"/api/tribes/{tid}/members/{self.user2_id}/role", json={"role": "ADMIN"}, headers=_auth_header(self.user2_id)).status_code,
            403,
        )

        # 2) Currency conversion preview + execute + idempotency + stale version rejection
        cfg = get_active_currency_config()
        spg = int(cfg["silver_per_gold"])
        cc_ver = int(cfg["version_number"])
        with _get_connection() as conn, conn.cursor() as cur:
            cur.execute("SELECT version_number FROM public.coin_conversion_policies WHERE is_active")
            type(self).orig_policy_ver = int(cur.fetchone()[0])
        pol_res = self.client.put(
            "/api/wallet/admin/conversion-policy",
            json={
                "is_conversion_enabled": True,
                "is_user_initiated_enabled": True,
                "allow_silver_to_gold": True,
                "min_source_silver_amount": spg,
                "max_daily_silver_amount": 10 * spg,
                "reason": "Regression test conversion execute",
            },
            headers=_auth_header(self.admin_id),
        )
        self.assertEqual(pol_res.status_code, 200, pol_res.text)
        pol_body = pol_res.json()
        pol_ver = int((pol_body.get("policy") or pol_body.get("active") or pol_body)["version_number"])
        type(self).test_policy_ver = pol_ver
        credit_wallet(
            user_id=self.user1_id,
            silver_amount=2 * spg,
            source_type="REG_TEST",
            idempotency_key=f"conv-seed-{uuid.uuid4()}",
        )
        with _get_connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    UPDATE public.user_coin_wallets
                    SET wallet_storage_version = 'DENOMINATION_SPLIT',
                        wallet_migrated_at = NOW(),
                        gold_balance = 0,
                        silver_balance = balance,
                        lifetime_gold_earned = 0,
                        lifetime_silver_earned = balance,
                        lifetime_gold_spent = 0,
                        lifetime_silver_spent = 0,
                        lifetime_gold_reversed = 0,
                        lifetime_silver_reversed = 0,
                        outstanding_gold_recovery = 0,
                        outstanding_silver_recovery = 0
                    WHERE user_id = %s::uuid
                    """,
                    (self.user1_id,),
                )
            conn.commit()

        prev = self.client.post(
            "/api/wallet/conversion/preview",
            json={"source_amount": spg},
            headers=_auth_header(self.user1_id),
        )
        self.assertEqual(prev.status_code, 200, prev.text)
        self.assertTrue(prev.json()["is_eligible"], prev.json())

        # Stale currency version rejected
        stale = self.client.post(
            "/api/wallet/conversion/execute",
            json={
                "source_amount": spg,
                "expected_account": self.user1_id,
                "expected_currency_config_version": cc_ver + 99,
                "expected_conversion_policy_version": pol_ver,
                "idempotency_key": str(uuid.uuid4()),
            },
            headers=_auth_header(self.user1_id),
        )
        self.assertIn(stale.status_code, (400, 409, 422))

        idem = str(uuid.uuid4())
        ex1 = self.client.post(
            "/api/wallet/conversion/execute",
            json={
                "source_amount": spg,
                "expected_account": self.user1_id,
                "expected_currency_config_version": cc_ver,
                "expected_conversion_policy_version": pol_ver,
                "idempotency_key": idem,
            },
            headers=_auth_header(self.user1_id),
        )
        self.assertEqual(ex1.status_code, 200, ex1.text)
        ex2 = self.client.post(
            "/api/wallet/conversion/execute",
            json={
                "source_amount": spg,
                "expected_account": self.user1_id,
                "expected_currency_config_version": cc_ver,
                "expected_conversion_policy_version": pol_ver,
                "idempotency_key": idem,
            },
            headers=_auth_header(self.user1_id),
        )
        self.assertEqual(ex2.status_code, 200, ex2.text)
        self.assertTrue(reconcile_wallet(self.user1_id)["is_balanced"])
        self.assertGreaterEqual(get_wallet_balance(self.user1_id)["balance_silver"], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
