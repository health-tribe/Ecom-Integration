"""Authenticated suggestions Block filtering; no live database."""

import unittest
from unittest.mock import patch

from fastapi import HTTPException
from tests.test_social_canonical_response_boundary import module, _Table

VIEWER = "11111111-1111-4111-8111-111111111111"
CANDIDATE = "33333333-3333-4333-8333-333333333333"


class SuggestionsBlockFilterTests(unittest.TestCase):

    def setUp(self):
        self.patches = [
            patch.object(
                module,
                "get_linked_user_ids",
                return_value=[VIEWER],
            ),
            patch.object(
                module,
                "resolve_many_to_canonical_strict",
                side_effect=lambda ids: {str(x): str(x) for x in ids},
            ),
            patch.object(
                module,
                "_canonical_social_user_id",
                side_effect=lambda uid: str(uid),
            ),
            patch.object(
                module,
                "buddy_sharing_table",
                return_value=_Table([]),
            ),
            patch.object(
                module,
                "profile_table",
                return_value=_Table([
                    {
                        "id": CANDIDATE,
                        "full_name": "Synthetic Candidate",
                        "is_deleted": False,
                        "is_deactivated": False,
                        "is_hidden_from_search": False,
                    }
                ]),
            ),
        ]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def test_blocked_candidate_excluded(self):
        with patch(
            "repositories.moderation.get_blocked_candidate_ids",
            return_value={CANDIDATE},
        ) as lookup:
            result = module.get_user_suggestions(
                limit=5, user_id=VIEWER
            )

        self.assertEqual(result["suggestions"], [])
        lookup.assert_called_once_with(VIEWER, [CANDIDATE])

    def test_unblocked_candidate_remains_visible(self):
        with patch(
            "repositories.moderation.get_blocked_candidate_ids",
            return_value=set(),
        ):
            result = module.get_user_suggestions(
                limit=5, user_id=VIEWER
            )

        self.assertEqual(
            [item["id"] for item in result["suggestions"]],
            [CANDIDATE],
        )

    def test_block_lookup_failure_returns_503(self):
        with patch(
            "repositories.moderation.get_blocked_candidate_ids",
            side_effect=RuntimeError("simulated database outage"),
        ):
            with self.assertRaises(HTTPException) as raised:
                module.get_user_suggestions(
                    limit=5, user_id=VIEWER
                )

        self.assertEqual(raised.exception.status_code, 503)


if __name__ == "__main__":
    unittest.main()
