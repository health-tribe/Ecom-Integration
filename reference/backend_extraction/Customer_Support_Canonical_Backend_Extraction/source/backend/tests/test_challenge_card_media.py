"""Offline tests for Discover challenge card media delivery and routes."""
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient
from PIL import Image

import integrations.storage as storage
import routers.challenges as challenge_routes
from main import app
from routers.challenges import get_current_user, require_admin_role


def _make_png() -> bytes:
    buf = BytesIO()
    Image.new("RGB", (32, 32), "green").save(buf, format="PNG")
    return buf.getvalue()


class ChallengeCardMediaTests(unittest.TestCase):
    def test_local_public_media_serves_directly_without_redirect(self):
        with TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            sample = tmp_root / "admin-uploads" / "challenges" / "cid" / "card" / "img.png"
            sample.parent.mkdir(parents=True, exist_ok=True)
            png_bytes = _make_png()
            sample.write_bytes(png_bytes)

            with (
                patch.object(storage, "LOCAL_STORAGE_ROOT", tmp_root),
                patch("routers.workouts.local_storage_enabled", return_value=True),
                patch("routers.workouts.local_object_path", side_effect=storage.local_object_path),
                TestClient(app) as client,
            ):
                resp = client.get(
                    "/api/v1/media/admin-uploads/challenges/cid/card/img.png",
                    follow_redirects=False,
                )

            self.assertEqual(resp.status_code, 200)
            self.assertEqual(resp.content, png_bytes)
            self.assertTrue(resp.headers["content-type"].startswith("image/png"))

    def test_overview_uses_public_media_api_url(self):
        cid = "11111111-1111-4111-8111-111111111111"
        app.dependency_overrides[get_current_user] = lambda: "user-1"
        try:
            with (
                patch.object(
                    challenge_routes,
                    "get_official_challenge_overview",
                    return_value={
                        "title": "Test",
                        "description": "Desc",
                        "card_image_key": f"admin-uploads/challenges/{cid}/card/pic.png",
                        "progress_prompt_text": None,
                        "duration_days": 7,
                        "joined_count": 5,
                    },
                ),
                patch.dict("os.environ", {"PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in"}),
                TestClient(app) as client,
            ):
                resp = client.get(f"/api/challenges-v2/official/{cid}/overview")

            self.assertEqual(resp.status_code, 200)
            body = resp.json()
            expected_url = (
                f"https://api.healthtribe.co.in/api/v1/media/admin-uploads/challenges/{cid}/card/pic.png"
            )
            self.assertEqual(body["card_image_url"], expected_url)
            self.assertEqual(body["image_url"], expected_url)
            self.assertFalse(body["is_svg"])
        finally:
            app.dependency_overrides.pop(get_current_user, None)

    def test_overview_returns_svg_flag_and_image_url_for_svg_card(self):
        cid = "33333333-3333-4333-8333-333333333333"
        app.dependency_overrides[get_current_user] = lambda: "user-1"
        try:
            with (
                patch.object(
                    challenge_routes,
                    "get_official_challenge_overview",
                    return_value={
                        "title": "test date 25",
                        "description": "tesing for the logic work",
                        "card_image_key": f"admin-uploads/challenges/{cid}/card/meal.svg",
                        "progress_prompt_text": "snap progrss",
                        "duration_days": 8,
                        "joined_count": 0,
                    },
                ),
                patch.dict("os.environ", {"PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in"}),
                TestClient(app) as client,
            ):
                resp = client.get(f"/api/challenges-v2/official/{cid}/overview")

            self.assertEqual(resp.status_code, 200)
            body = resp.json()
            expected_url = (
                f"https://api.healthtribe.co.in/api/v1/media/admin-uploads/challenges/{cid}/card/meal.svg"
            )
            self.assertEqual(body["card_image_url"], expected_url)
            self.assertEqual(body["image_url"], expected_url)
            self.assertTrue(body["is_svg"])
        finally:
            app.dependency_overrides.pop(get_current_user, None)

    def test_available_and_overview_return_matching_image_fields(self):
        cid = "44444444-4444-4444-8444-444444444444"
        image_key = f"admin-uploads/challenges/{cid}/card/mascot.svg"
        app.dependency_overrides[get_current_user] = lambda: "user-1"
        try:
            with (
                patch.object(
                    challenge_routes,
                    "list_available_official_challenges",
                    return_value=[
                        {
                            "id": cid,
                            "title": "test date 25",
                            "description": "Desc",
                            "duration_days": 8,
                            "card_image_key": image_key,
                        }
                    ],
                ),
                patch.object(
                    challenge_routes,
                    "get_official_challenge_overview",
                    return_value={
                        "title": "test date 25",
                        "description": "Desc",
                        "card_image_key": image_key,
                        "progress_prompt_text": "snap progrss",
                        "duration_days": 8,
                        "joined_count": 0,
                    },
                ),
                patch.dict("os.environ", {"PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in"}),
                TestClient(app) as client,
            ):
                avail = client.get("/api/challenges-v2/official/available")
                overview = client.get(f"/api/challenges-v2/official/{cid}/overview")

            self.assertEqual(avail.status_code, 200)
            self.assertEqual(overview.status_code, 200)
            avail_item = avail.json()[0]
            overview_body = overview.json()
            self.assertEqual(avail_item["duration_days"], 8)
            for field in ("card_image_url", "image_url", "is_svg"):
                self.assertEqual(overview_body[field], avail_item[field])
        finally:
            app.dependency_overrides.pop(get_current_user, None)

    def test_update_card_image_endpoint_uploads_and_cleans_old_image(self):
        cid = "22222222-2222-4222-8222-222222222222"
        app.dependency_overrides[require_admin_role] = lambda: "admin-1"
        try:
            with (
                patch.object(
                    challenge_routes,
                    "put_object_bytes",
                    side_effect=lambda bucket, path, *_a, **_kw: f"{bucket}/{path}",
                ),
                patch.object(
                    challenge_routes,
                    "set_official_draft_card_image",
                    return_value=f"admin-uploads/challenges/{cid}/card/old.png",
                ),
                patch.object(challenge_routes, "delete_object") as mock_delete,
                patch.dict("os.environ", {"PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in"}),
                TestClient(app) as client,
            ):
                resp = client.put(
                    f"/api/challenges-v2/admin/instances/{cid}/card-image",
                    files={"image": ("card.png", _make_png(), "image/png")},
                )

            self.assertEqual(resp.status_code, 200)
            body = resp.json()
            self.assertEqual(body["challenge_id"], cid)
            self.assertTrue(body["card_image_key"].startswith(f"admin-uploads/challenges/{cid}/card/"))
            self.assertTrue(
                body["card_image_url"].startswith(
                    f"https://api.healthtribe.co.in/api/v1/media/admin-uploads/challenges/{cid}/card/"
                )
            )
            self.assertFalse(body["is_svg"])
            mock_delete.assert_called_once_with(
                "admin-uploads",
                f"challenges/{cid}/card/old.png",
                private=False,
            )
        finally:
            app.dependency_overrides.pop(require_admin_role, None)


if __name__ == "__main__":
    unittest.main()
