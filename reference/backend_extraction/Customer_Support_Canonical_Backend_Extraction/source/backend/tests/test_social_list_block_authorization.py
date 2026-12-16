"""Followers/Following Block authorization tests. No live database."""

import asyncio
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from fastapi import HTTPException

# Establish the existing isolated test environment.
from tests.test_social_canonical_response_boundary import module

VIEWER = "11111111-1111-4111-8111-111111111111"
OWNER = "22222222-2222-4222-8222-222222222222"
CANDIDATE = "33333333-3333-4333-8333-333333333333"


class FakeQuery:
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


class SocialListBlockAuthorizationTests(unittest.TestCase):

    def setUp(self):
        self.request = SimpleNamespace(
            app=SimpleNamespace(
                state=SimpleNamespace(ht_cache=object())
            )
        )

    def common_patches(self):
        return [
            patch.object(
                module, "_canonical_social_user_id",
                side_effect=lambda uid: str(uid),
            ),
            patch.object(
                module, "_linked_social_user_ids",
                side_effect=lambda uid: [str(uid)],
            ),
        ]

    def test_followers_blocked_owner_denied(self):
        with self.common_patches()[0], self.common_patches()[1], \
             patch(
                 "repositories.moderation.check_block_exists",
                 return_value=True,
             ) as blocked, \
             patch.object(module, "read_graph_set",
                          new_callable=AsyncMock) as cache_read:

            with self.assertRaises(HTTPException) as caught:
                asyncio.run(
                    module.get_followers(
                        self.request, OWNER, {"id": VIEWER}
                    )
                )

            self.assertEqual(caught.exception.status_code, 403)
            blocked.assert_called_once_with(VIEWER, OWNER)
            cache_read.assert_not_awaited()

    def test_following_blocked_owner_denied(self):
        with self.common_patches()[0], self.common_patches()[1], \
             patch(
                 "repositories.moderation.check_block_exists",
                 return_value=True,
             ), \
             patch.object(module, "read_graph_set",
                          new_callable=AsyncMock) as cache_read:

            with self.assertRaises(HTTPException) as caught:
                asyncio.run(
                    module.get_following(
                        self.request, OWNER, {"id": VIEWER}
                    )
                )

            self.assertEqual(caught.exception.status_code, 403)
            cache_read.assert_not_awaited()

    def test_followers_stale_cache_excludes_blocked_candidate(self):
        with self.common_patches()[0], self.common_patches()[1], \
             patch(
                 "repositories.moderation.check_block_exists",
                 return_value=False,
             ), \
             patch(
                 "repositories.moderation.get_blocked_candidate_ids",
                 return_value={CANDIDATE},
             ) as filter_blocks, \
             patch.object(module, "social_graph_cache_enabled",
                          return_value=True), \
             patch.object(
                 module, "read_graph_set",
                 new_callable=AsyncMock,
                 return_value=[CANDIDATE],
             ), \
             patch.object(
                 module, "resolve_many_to_canonical_strict",
                 return_value={CANDIDATE: CANDIDATE},
             ), \
             patch.object(module, "profile_table") as profiles:

            result = asyncio.run(
                module.get_followers(
                    self.request, OWNER, {"id": VIEWER}
                )
            )

            self.assertEqual(result["followers"], [])
            self.assertEqual(result["count"], 0)
            filter_blocks.assert_called_once_with(
                VIEWER, [CANDIDATE]
            )
            profiles.assert_not_called()

    def test_following_stale_cache_excludes_blocked_candidate(self):
        relationship = FakeQuery([{
            "follower_id": OWNER,
            "following_id": CANDIDATE,
            "status": "ACCEPTED",
        }])
        legacy = FakeQuery([])

        def table_for(name):
            return {
                "user_relationships": relationship,
                "user_follows": legacy,
            }[name]

        with self.common_patches()[0], self.common_patches()[1], \
             patch(
                 "repositories.moderation.check_block_exists",
                 return_value=False,
             ), \
             patch(
                 "repositories.moderation.get_blocked_candidate_ids",
                 return_value={CANDIDATE},
             ) as filter_blocks, \
             patch.object(module, "social_graph_cache_enabled",
                          return_value=True), \
             patch.object(
                 module, "read_graph_set",
                 new_callable=AsyncMock,
                 return_value=[CANDIDATE],
             ), \
             patch.object(
                 module, "resolve_many_to_canonical_strict",
                 return_value={CANDIDATE: CANDIDATE},
             ), \
             patch.object(
                 module, "social_graph_table",
                 side_effect=table_for,
             ), \
             patch.object(module, "profile_table") as profiles:

            result = asyncio.run(
                module.get_following(
                    self.request, OWNER, {"id": VIEWER}
                )
            )

            self.assertEqual(result["following"], [])
            self.assertEqual(result["count"], 0)
            filter_blocks.assert_called_once_with(
                VIEWER, [CANDIDATE]
            )
            profiles.assert_not_called()

    def test_followers_block_lookup_failure_fails_closed(self):
        with self.common_patches()[0], self.common_patches()[1], \
             patch(
                 "repositories.moderation.check_block_exists",
                 side_effect=RuntimeError("simulated outage"),
             ), \
             patch.object(module, "read_graph_set",
                          new_callable=AsyncMock) as cache_read:

            with self.assertRaises(HTTPException) as caught:
                asyncio.run(
                    module.get_followers(
                        self.request, OWNER, {"id": VIEWER}
                    )
                )

            self.assertEqual(caught.exception.status_code, 503)
            cache_read.assert_not_awaited()


if __name__ == "__main__":
    unittest.main()
