"""Unit tests for user enrollment state on official challenge overview."""
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import repositories.challenges as challenge_repo
import routers.challenges as challenge_routes
from main import app
from routers.challenges import get_current_user


class _FakeCursor:
    def __init__(self, row):
        self._row = row
        self.executed = []

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False

    def execute(self, query, params):
        self.executed.append((query, params))

    def fetchone(self):
        return self._row


class _FakeConnection:
    def __init__(self, row):
        self.cursor_obj = _FakeCursor(row)
        self.closed = False

    def cursor(self, cursor_factory=None):
        return self.cursor_obj

    def close(self):
        self.closed = True


class OfficialChallengeOverviewTests(unittest.TestCase):
    def test_overview_route_passes_user_id_and_returns_enrollment_fields(self):
        cid = "11111111-1111-4111-8111-111111111111"
        uid = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        eid = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        app.dependency_overrides[get_current_user] = lambda: uid
        try:
            cases = [
                (None, None, False),
                (eid, "ACTIVE", True),
                (eid, "COMPLETED", False),
                (eid, "ABORTED", False),
            ]
            for enrollment_id, enrollment_status, is_joined in cases:
                with self.subTest(enrollment_status=enrollment_status):
                    with (
                        patch.object(
                            challenge_routes,
                            "get_official_challenge_overview",
                            return_value={
                                "title": "30-Day Meal Challenge",
                                "description": "Log daily meals",
                                "card_image_key": None,
                                "progress_prompt_text": "Log 1 meal",
                                "duration_days": 30,
                                "joined_count": 12,
                                "enrollment_id": enrollment_id,
                                "enrollment_status": enrollment_status,
                                "is_joined": is_joined,
                            },
                        ) as mock_overview,
                        TestClient(app) as client,
                    ):
                        resp = client.get(f"/api/challenges-v2/official/{cid}/overview")

                    self.assertEqual(resp.status_code, 200)
                    mock_overview.assert_called_once_with(cid, uid)
                    body = resp.json()
                    self.assertEqual(body["enrollment_id"], enrollment_id)
                    self.assertEqual(body["enrollment_status"], enrollment_status)
                    self.assertEqual(body["is_joined"], is_joined)
        finally:
            app.dependency_overrides.pop(get_current_user, None)

    def test_repository_overview_queries_participant_status_for_user(self):
        cid = "11111111-1111-4111-8111-111111111111"
        uid = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        fake_row = {
            "title": "30-Day Meal Challenge",
            "description": "Log daily meals",
            "card_image_key": None,
            "progress_prompt_text": "Log 1 meal",
            "duration_days": 30,
            "joined_count": 12,
            "enrollment_id": "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
            "enrollment_status": "ACTIVE",
            "is_joined": True,
        }
        fake_conn = _FakeConnection(fake_row)

        with patch.object(challenge_repo, "_get_connection", return_value=fake_conn):
            result = challenge_repo.get_official_challenge_overview(cid, uid)

        self.assertEqual(result, fake_row)
        self.assertTrue(fake_conn.closed)
        self.assertEqual(len(fake_conn.cursor_obj.executed), 1)
        query, params = fake_conn.cursor_obj.executed[0]
        self.assertIn("LEFT JOIN public.challenge_participants p", query)
        self.assertIn("COALESCE(p.status = 'ACTIVE', FALSE) AS is_joined", query)
        self.assertEqual(params, ([uid], cid, uid))

    def test_repository_overview_returns_none_when_missing(self):
        cid = "11111111-1111-4111-8111-111111111111"
        fake_conn = _FakeConnection(None)

        with patch.object(challenge_repo, "_get_connection", return_value=fake_conn):
            result = challenge_repo.get_official_challenge_overview(cid)

        self.assertIsNone(result)
        self.assertTrue(fake_conn.closed)
        _, params = fake_conn.cursor_obj.executed[0]
        self.assertEqual(params, ([], cid, None))


if __name__ == "__main__":
    unittest.main()
