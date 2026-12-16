"""Database-backed social list authorization tests; no live database."""

import asyncio
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from fastapi import HTTPException
from tests.test_social_canonical_response_boundary import module

VIEWER = "11111111-1111-4111-8111-111111111111"
OWNER = "22222222-2222-4222-8222-222222222222"
CANDIDATE = "33333333-3333-4333-8333-333333333333"
ALIAS = "44444444-4444-4444-8444-444444444444"


class Query:
    def __init__(self, rows):
        self.rows = rows

    def select(self, *args, **kwargs):
        return self

    def in_(self, *args, **kwargs):
        return self

    def eq(self, *args, **kwargs):
        return self

    def execute(self):
        return SimpleNamespace(data=self.rows)


class SocialListDatabaseTests(unittest.TestCase):
    def setUp(self):
        self.request = SimpleNamespace(
            app=SimpleNamespace(state=SimpleNamespace(ht_cache=None))
        )
        self.patches = [
            patch.object(
                module, "_canonical_social_user_id",
                side_effect=lambda uid: (
                    CANDIDATE if str(uid) == ALIAS else str(uid)
                ),
            ),
            patch.object(
                module, "_linked_social_user_ids",
                side_effect=lambda uid: [str(uid)],
            ),
            patch.object(
                module, "social_graph_cache_enabled",
                return_value=False,
            ),
            patch(
                "repositories.moderation.check_block_exists",
                return_value=False,
            ),
        ]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def test_followers_db_result_filters_blocked_candidate(self):
        relationship = Query([{"follower_id": CANDIDATE}])
        legacy = Query([])

        def graph_table(name):
            return relationship if name == "user_relationships" else legacy

        with patch.object(module, "social_graph_table", side_effect=graph_table), \
             patch(
                 "repositories.moderation.get_blocked_candidate_ids",
                 return_value={CANDIDATE},
             ) as blocked, \
             patch.object(module, "profile_table") as profiles:

            result = asyncio.run(
                module.get_followers(
                    self.request, OWNER, {"id": VIEWER}
                )
            )

        self.assertEqual(result["followers"], [])
        blocked.assert_called_once_with(VIEWER, [CANDIDATE])
        profiles.assert_not_called()

    def test_following_db_result_filters_blocked_candidate(self):
        relationship = Query([{
            "follower_id": OWNER,
            "following_id": CANDIDATE,
            "status": "ACCEPTED",
        }])
        legacy = Query([])

        def graph_table(name):
            return relationship if name == "user_relationships" else legacy

        with patch.object(module, "social_graph_table", side_effect=graph_table), \
             patch(
                 "repositories.moderation.get_blocked_candidate_ids",
                 return_value={CANDIDATE},
             ) as blocked, \
             patch.object(module, "profile_table") as profiles:

            result = asyncio.run(
                module.get_following(
                    self.request, OWNER, {"id": VIEWER}
                )
            )

        self.assertEqual(result["following"], [])
        blocked.assert_called_once_with(VIEWER, [CANDIDATE])
        profiles.assert_not_called()

    def test_block_filter_failure_returns_503(self):
        relationship = Query([{"follower_id": CANDIDATE}])
        legacy = Query([])

        with patch.object(
            module, "social_graph_table",
            side_effect=lambda name: (
                relationship if name == "user_relationships" else legacy
            ),
        ), patch(
            "repositories.moderation.get_blocked_candidate_ids",
            side_effect=RuntimeError("simulated database outage"),
        ):
            with self.assertRaises(HTTPException) as caught:
                asyncio.run(
                    module.get_followers(
                        self.request, OWNER, {"id": VIEWER}
                    )
                )

        self.assertEqual(caught.exception.status_code, 503)

    def test_blocked_alias_is_not_reported_pending(self):
        relationship = Query([{
            "follower_id": OWNER,
            "following_id": ALIAS,
            "status": "BLOCKED",
        }])
        legacy = Query([])

        with patch.object(
            module, "social_graph_table",
            side_effect=lambda name: (
                relationship if name == "user_relationships" else legacy
            ),
        ), patch(
            "repositories.moderation.get_blocked_candidate_ids",
            return_value=set(),
        ), patch.object(module, "profile_table") as profiles:

            result = asyncio.run(
                module.get_following(
                    self.request, OWNER, {"id": VIEWER}
                )
            )

        self.assertEqual(result["following"], [])
        profiles.assert_not_called()


if __name__ == "__main__":
    unittest.main()
