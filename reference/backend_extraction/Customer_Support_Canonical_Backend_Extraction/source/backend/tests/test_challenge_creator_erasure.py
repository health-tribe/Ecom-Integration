"""PostgreSQL integration tests for challenge creator account erasure (Official & Social)."""
from __future__ import annotations

import unittest
from unittest.mock import patch
import uuid

from fastapi.testclient import TestClient
from psycopg2.extras import RealDictCursor

from main import app
from migrations.runners import apply_discovery_migration
from repositories.profiles import _get_connection
from routers.challenges import get_current_user
import services.account_erasure_service as account_erasure_svc


class ChallengeCreatorErasureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        apply_discovery_migration.migrate()

    def setUp(self) -> None:
        self.created_users: list[str] = []
        self.created_challenges: list[str] = []

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_challenges:
                    cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.created_challenges,))
                    cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.created_challenges,))
                if self.created_users:
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()

    def _create_user(self, label: str) -> str:
        uid = str(uuid.uuid4())
        email = f"ch-erase-{label}-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute("INSERT INTO public.profiles (id, email, full_name) VALUES (%s::uuid, %s, %s)", (uid, email, f"Challenge {label}"))
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
        finally:
            conn.close()
        self.created_users.append(uid)
        return uid

    def test_official_challenge_creator_erasure_preserves_challenge_and_participants(self) -> None:
        creator = self._create_user("off_creator")
        participant = self._create_user("off_participant")
        cid = str(uuid.uuid4())
        cvid = str(uuid.uuid4())
        aid = str(uuid.uuid4())
        pid = str(uuid.uuid4())
        self.created_challenges.append(cid)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.challenges (id, title, status, created_by, challenge_kind, published_at)
                    VALUES (%s::uuid, 'Erasure Safe Official', 'ONGOING', %s::uuid, 'OFFICIAL', NOW())
                    """,
                    (cid, creator),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_config_versions
                        (id, challenge_id, version_number, status, duration_days, completion_mode, rules, created_by, published_at)
                    VALUES (%s::uuid, %s::uuid, 1, 'PUBLISHED', 7, 'STREAK', '{"schema_version":1}'::jsonb, %s::uuid, NOW())
                    """,
                    (cvid, cid, creator),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_activities
                        (id, challenge_id, config_version_id, activity_code, activity_name, source_type, target_value)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, 'STEP_10K', '10K Steps', 'STEP_COUNT', 10000)
                    """,
                    (aid, cid, cvid),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_participants
                        (id, challenge_id, config_version_id, user_id, status)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'ACTIVE')
                    """,
                    (pid, cid, cvid, participant),
                )

            with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
                for domain in ("social_graph", "fitness", "auth", "shared", "profile"):
                    account_erasure_svc.execute_erasure_domain(creator, domain)

            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT COUNT(*) AS cnt FROM public.profiles WHERE id = %s::uuid", (creator,))
                self.assertEqual(cur.fetchone()["cnt"], 0)
                cur.execute("SELECT id::text, created_by, status FROM public.challenges WHERE id = %s::uuid", (cid,))
                ch = cur.fetchone()
                self.assertIsNotNone(ch)
                self.assertIsNone(ch["created_by"])
                self.assertEqual(ch["status"], "ONGOING")
                cur.execute("SELECT created_by FROM public.challenge_config_versions WHERE id = %s::uuid", (cvid,))
                self.assertIsNone(cur.fetchone()["created_by"])
                cur.execute("SELECT user_id::text, status FROM public.challenge_participants WHERE id = %s::uuid", (pid,))
                p_row = cur.fetchone()
                self.assertEqual(p_row["user_id"], participant)
                self.assertEqual(p_row["status"], "ACTIVE")
        finally:
            conn.close()

    def test_social_challenge_creator_erasure_and_ownership_lockout(self) -> None:
        creator = self._create_user("soc_creator")
        buddy = self._create_user("soc_buddy")
        cid = str(uuid.uuid4())
        self.created_challenges.append(cid)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.challenges (id, title, status, created_by, challenge_kind)
                    VALUES (%s::uuid, 'Erasure Safe Social', 'ONGOING', %s::uuid, 'SOCIAL')
                    """,
                    (cid, creator),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_participants (challenge_id, user_id, status)
                    VALUES (%s::uuid, %s::uuid, 'ACTIVE'), (%s::uuid, %s::uuid, 'ACTIVE')
                    """,
                    (cid, creator, cid, buddy),
                )

            with patch.object(account_erasure_svc, "_delete_cognito_identity_for_user"):
                for domain in ("social_graph", "auth", "shared", "profile"):
                    account_erasure_svc.execute_erasure_domain(creator, domain)

            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT COUNT(*) AS cnt FROM public.profiles WHERE id = %s::uuid", (creator,))
                self.assertEqual(cur.fetchone()["cnt"], 0)
                cur.execute("SELECT created_by FROM public.challenges WHERE id = %s::uuid", (cid,))
                self.assertIsNone(cur.fetchone()["created_by"])
                cur.execute("SELECT user_id::text FROM public.challenge_participants WHERE challenge_id = %s::uuid", (cid,))
                self.assertEqual([r["user_id"] for r in cur.fetchall()], [buddy])

            app.dependency_overrides[get_current_user] = lambda: buddy
            with TestClient(app) as client:
                # Non-creator buddy cannot finish a social challenge with NULL created_by
                r_finish = client.put(f"/api/challenges-v2/{cid}/finish")
                self.assertEqual(r_finish.status_code, 403)
                # Remaining participant can still view and abort cleanly
                self.assertEqual(client.get(f"/api/challenges-v2/{cid}").status_code, 200)
                self.assertEqual(client.put(f"/api/challenges-v2/{cid}/abort").status_code, 200)
        finally:
            conn.close()


if __name__ == "__main__":
    unittest.main()
