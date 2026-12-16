"""Offline regression checks for public profile response privacy."""

import base64
import json
import os
import unittest


def _b64(value):
    return base64.urlsafe_b64encode(
        json.dumps(value).encode()
    ).decode().rstrip("=")


os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault(
    "SUPABASE_KEY",
    ".".join((
        _b64({"alg": "HS256", "typ": "JWT"}),
        _b64({"role": "anon", "iss": "local-test"}),
        "dGVzdA",
    )),
)

from routers import users


class PublicProfilePrivacyTests(unittest.TestCase):

    def test_public_projection_excludes_private_fields(self):
        profile = {
            "id": "test-user",
            "name": "Test",
            "full_name": "Test",
            "avatar_url": None,
            "is_private": False,
            "followers_count": 2,
            "following_count": 1,
            "is_following": True,
            "follow_status": "ACCEPTED",
            "email": "private@example.com",
            "mobile_no": "9999999999",
            "date_of_birth": "1990-01-01",
            "age": 36,
            "gender": "private",
            "weight_kg": 70,
            "height_cm": 170,
            "fitness_goal": "private",
            "created_at": "2026-01-01",
        }

        result = users._public_profile_from_data(profile)

        self.assertEqual(
            set(result),
            users._PUBLIC_PROFILE_FIELDS,
        )
        self.assertEqual(result["follow_status"], "ACCEPTED")
        self.assertEqual(result["followers_count"], 2)
        self.assertTrue(result["is_following"])

        for sensitive in (
            "email", "mobile_no", "date_of_birth",
            "age", "gender", "weight_kg",
            "height_cm", "fitness_goal", "created_at",
        ):
            self.assertNotIn(sensitive, result)

    def test_suggestions_exclude_contact_details(self):
        result = users._suggestion_from_profile({
            "id": "test-user",
            "full_name": "Test",
            "email": "private@example.com",
            "mobile_no": "9999999999",
            "avatar_url": None,
        })

        self.assertEqual(result["name"], "Test")
        self.assertNotIn("email", result)
        self.assertNotIn("mobile_no", result)

    def test_missing_name_does_not_fallback_to_email(self):
        result = users._suggestion_from_profile({
            "id": "test-user",
            "full_name": None,
            "email": "private@example.com",
            "mobile_no": "9999999999",
        })

        self.assertEqual(result["name"], "User")
        self.assertNotIn("private@example.com", str(result))


if __name__ == "__main__":
    unittest.main()


class PublicProfileEndpointTests(unittest.TestCase):
    """Verify the actual endpoint response for different viewer identities."""

    def setUp(self):
        import asyncio
        from types import SimpleNamespace
        from unittest.mock import patch

        self.asyncio = asyncio
        self.patch = patch
        self.owner_id = "11111111-1111-4111-8111-111111111111"
        self.viewer_id = "22222222-2222-4222-8222-222222222222"
        self.request = SimpleNamespace(
            app=SimpleNamespace(
                state=SimpleNamespace(ht_cache=None)
            )
        )
        self.profile = {
            "id": self.owner_id,
            "full_name": "Test User",
            "email": "private@example.com",
            "mobile_no": "9999999999",
            "date_of_birth": "1990-01-01",
            "weight_kg": 70,
            "height_cm": 170,
            "avatar_url": None,
            "is_private": False,
        }

    def _call(self, current_user):
        from types import SimpleNamespace
        from unittest.mock import AsyncMock

        with (
            self.patch.object(
                users,
                "_canonical_social_user_id",
                side_effect=lambda value: str(value),
            ),
            self.patch.object(
                users,
                "_fetch_profile_from_db",
                return_value=SimpleNamespace(data=[self.profile]),
            ),
            self.patch.object(
                users,
                "_compute_user_follow_counts",
                return_value=(2, 3),
            ),
            self.patch.object(
                users,
                "get_cached_relationship_status",
                new_callable=AsyncMock,
                return_value="NONE",
            ),
            self.patch(
                "repositories.moderation.check_block_exists",
                return_value=False,
            ),
        ):
            return self.asyncio.run(
                users.get_user_profile_by_id(
                    self.owner_id,
                    self.request,
                    current_user,
                )
            )

    def test_owner_receives_full_profile(self):
        result = self._call({"id": self.owner_id})
        self.assertEqual(result["email"], "private@example.com")
        self.assertEqual(result["mobile_no"], "9999999999")
        self.assertEqual(result["followers_count"], 2)

    def test_other_viewer_receives_public_fields_only(self):
        result = self._call({"id": self.viewer_id})
        self.assertEqual(result["id"], self.owner_id)
        self.assertEqual(result["followers_count"], 2)
        self.assertEqual(result["follow_status"], "NONE")

        for field in (
            "email", "mobile_no", "date_of_birth",
            "weight_kg", "height_cm",
        ):
            self.assertNotIn(field, result)

    def test_anonymous_viewer_receives_public_fields_only(self):
        result = self._call(None)
        self.assertEqual(result["id"], self.owner_id)
        self.assertFalse(result["is_following"])
        self.assertNotIn("email", result)
        self.assertNotIn("mobile_no", result)
