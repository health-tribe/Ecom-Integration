"""Isolated tests for profile block authorization; no live database."""

import asyncio
import unittest
from unittest.mock import patch

from fastapi import HTTPException

from tests.test_relationship_status_endpoint import (
    RelationshipEndpointTests,
    VIEWER,
    TARGET,
    module,
)


class ProfileBlockReadGuardTests(unittest.TestCase):
    """Reuse the existing isolated profile fixture without inheriting tests."""

    def setUp(self):
        RelationshipEndpointTests.setUp(self)

    def call_profile(self):
        return RelationshipEndpointTests.call_profile(self)

    def test_blocked_viewer_denied_before_profile_or_cache(self):
        with patch(
            "repositories.moderation.check_block_exists",
            return_value=True,
        ) as block_check:
            with self.assertRaises(HTTPException) as raised:
                self.call_profile()

        self.assertEqual(raised.exception.status_code, 403)
        block_check.assert_called_once_with(VIEWER, TARGET)
        module._fetch_profile_from_db.assert_not_called()
        self.cached.assert_not_awaited()
        self.graph_table.assert_not_called()

    def test_block_lookup_failure_fails_closed(self):
        with patch(
            "repositories.moderation.check_block_exists",
            side_effect=RuntimeError("simulated database outage"),
        ):
            with self.assertRaises(HTTPException) as raised:
                self.call_profile()

        self.assertEqual(raised.exception.status_code, 503)
        module._fetch_profile_from_db.assert_not_called()
        self.cached.assert_not_awaited()

    def test_cached_follow_cannot_bypass_block(self):
        self.cached.return_value = "ACCEPTED"

        with patch(
            "repositories.moderation.check_block_exists",
            return_value=True,
        ):
            with self.assertRaises(HTTPException) as raised:
                self.call_profile()

        self.assertEqual(raised.exception.status_code, 403)
        self.cached.assert_not_awaited()

    def test_unblocked_viewer_receives_profile(self):
        result = self.call_profile()

        self.assertEqual(result["id"], TARGET)
        self.assertEqual(result["follow_status"], "NONE")
        module._fetch_profile_from_db.assert_called_once()

    def test_self_profile_skips_block_check(self):
        with patch(
            "repositories.moderation.check_block_exists",
        ) as block_check:
            result = asyncio.run(
                module.get_user_profile_by_id(
                    TARGET,
                    self.request,
                    {"id": TARGET},
                )
            )

        self.assertEqual(result["id"], TARGET)
        block_check.assert_not_called()


if __name__ == "__main__":
    unittest.main()
