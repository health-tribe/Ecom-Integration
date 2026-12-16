"""Isolated Phase 5 tests: Workouts, Tribes, Bug Reports, Wellness submit portability, and mocked S3."""
from __future__ import annotations

import json
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import MagicMock, patch
from urllib.parse import urlparse

from fastapi.testclient import TestClient

import integrations.storage as storage
from auth_deps import get_current_user
from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"


class Phase5CatalogMediaTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.created_users: list[str] = []
        self.created_tribes: list[str] = []
        self.created_plans: list[str] = []
        self.created_bugs: list[str] = []
        self.created_wellness: list[str] = []
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_wellness:
                    cur.execute("DELETE FROM public.wellness_submissions WHERE id = ANY(%s::uuid[])", (self.created_wellness,))
                if self.created_bugs:
                    cur.execute("DELETE FROM public.bug_reports WHERE id = ANY(%s::uuid[])", (self.created_bugs,))
                if self.created_plans:
                    cur.execute("DELETE FROM public.tf_workout_days WHERE plan_id = ANY(%s::uuid[])", (self.created_plans,))
                    cur.execute("DELETE FROM public.tf_workout_plans WHERE id = ANY(%s::uuid[])", (self.created_plans,))
                if self.created_tribes:
                    cur.execute("DELETE FROM public.tribe_members WHERE tribe_id = ANY(%s::uuid[])", (self.created_tribes,))
                    cur.execute("DELETE FROM public.tribes WHERE id = ANY(%s::uuid[])", (self.created_tribes,))
                if self.created_users:
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()
        self.tmp_dir.cleanup()

    def _create_user(self, label: str) -> str:
        uid = str(uuid.uuid4())
        self.created_users.append(uid)
        email = f"p5-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, is_private, is_hidden_from_search, is_deactivated, is_deleted) VALUES (%s::uuid, %s, %s, false, false, false, false)",
                    (uid, email, f"P5 {label}"),
                )
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (uid, uid))
        finally:
            conn.close()
        return uid

    def test_01_workouts_signature_portable_key_ownership_and_read_parity(self) -> None:
        owner = self._create_user("wo_owner")
        other = self._create_user("wo_other")
        client = TestClient(app)

        app.dependency_overrides[get_current_user] = lambda: owner
        bad_up = client.post(
            "/api/v1/plans/image",
            files={"file": ("bad.jpg", b"NOTAJPEG", "image/jpeg")},
        )
        self.assertEqual(bad_up.status_code, 400)

        good_up = client.post(
            "/api/v1/plans/image",
            files={"file": ("plan.jpg", JPEG_BYTES, "image/jpeg")},
        )
        self.assertEqual(good_up.status_code, 201, good_up.text)
        plan_url = good_up.json()["url"]
        plan_path = good_up.json()["path"]

        # Other user cannot attach owner's custom-plans image
        app.dependency_overrides[get_current_user] = lambda: other
        stolen = client.post(
            "/api/v1/plans",
            json={"id": str(uuid.uuid4()), "title": "Stolen Plan", "splitType": "CUSTOM", "heroImageUri": plan_url, "days": []},
        )
        self.assertEqual(stolen.status_code, 403, stolen.text)

        # Owner saves plan -> DB stores portable workout-media/... key, API returns full URL
        app.dependency_overrides[get_current_user] = lambda: owner
        created = client.post(
            "/api/v1/plans",
            json={"id": str(uuid.uuid4()), "title": "My Plan", "splitType": "CUSTOM", "heroImageUri": plan_url, "days": []},
        )
        self.assertEqual(created.status_code, 200, created.text)
        plan_id = created.json()["id"]
        self.created_plans.append(plan_id)
        self.assertEqual(created.json()["heroImageUri"], plan_url)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT hero_image_uri FROM public.tf_workout_plans WHERE id = %s::uuid", (plan_id,))
                self.assertEqual(cur.fetchone()[0], f"media/{plan_path}")
        finally:
            conn.close()

        my_plans = client.get("/api/v1/plans")
        self.assertEqual(my_plans.status_code, 200)
        self.assertEqual(my_plans.json()[0]["heroImageUri"], plan_url)

    def test_02_tribes_signature_portable_keys_and_cross_tribe_ownership(self) -> None:
        owner = self._create_user("tr_owner")
        t1, t2 = str(uuid.uuid4()), str(uuid.uuid4())
        self.created_tribes.extend([t1, t2])
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                for tid, name in ((t1, "Tribe One"), (t2, "Tribe Two")):
                    cur.execute(
                        "INSERT INTO public.tribes (id, name, description, privacy, created_by) VALUES (%s::uuid, %s, 'desc', 'PUBLIC', %s::uuid)",
                        (tid, name, owner),
                    )
                    cur.execute(
                        "INSERT INTO public.tribe_members (tribe_id, user_id, role, status) VALUES (%s::uuid, %s::uuid, 'OWNER', 'JOINED')",
                        (tid, owner),
                    )
        finally:
            conn.close()

        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: owner

        bad_up = client.post(
            f"/api/tribes/{t1}/image",
            data={"kind": "cover"},
            files={"file": ("bad.png", b"NOTAPNG", "image/png")},
        )
        self.assertEqual(bad_up.status_code, 400)

        good_up = client.post(
            f"/api/tribes/{t1}/image",
            data={"kind": "cover"},
            files={"file": ("cover.png", PNG_BYTES, "image/png")},
        )
        self.assertEqual(good_up.status_code, 200, good_up.text)
        cover_url = good_up.json()["url"]
        cover_path = good_up.json()["path"]

        # Tribe 2 cannot reference Tribe 1's uploaded cover
        cross = client.patch(f"/api/tribes/{t2}", json={"coverImage": cover_url})
        self.assertEqual(cross.status_code, 403)

        # Tribe 1 update stores portable media/tribes/... key and returns normalized URL
        upd = client.patch(f"/api/tribes/{t1}", json={"coverImage": cover_url})
        self.assertEqual(upd.status_code, 200, upd.text)
        self.assertEqual(upd.json()["coverImage"], cover_url)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT cover_image FROM public.tribes WHERE id = %s::uuid", (t1,))
                self.assertEqual(cur.fetchone()[0], f"media/{cover_path}")
        finally:
            conn.close()

    def test_03_bug_reports_signatures_portable_screenshot_keys_and_traversal(self) -> None:
        reporter = self._create_user("bug_rep")
        other = self._create_user("bug_other")
        client = TestClient(app)

        # Test upload validation directly on _upload_screenshot and endpoint
        app.dependency_overrides[get_current_user] = lambda: reporter
        bad_bug = client.post(
            "/api/bug-reports/",
            data={"title": "Bad shot", "description": "Detailed crash description"},
            files={"screenshots": ("shot.png", b"NOTAPNG", "image/png")},
        )
        self.assertEqual(bad_bug.status_code, 400)

        import asyncio
        import io
        from starlette.datastructures import Headers, UploadFile
        from routers.bug_reports import _upload_screenshot

        upload_file = UploadFile(
            file=io.BytesIO(PNG_BYTES),
            filename="shot.png",
            headers=Headers({"content-type": "image/png"}),
        )
        portable_key = asyncio.run(_upload_screenshot(upload_file))
        self.assertTrue(portable_key.startswith("bug-screenshots/"))
        shot_rel_path = portable_key.split("bug-screenshots/", 1)[1]

        bug_id = str(uuid.uuid4())
        self.created_bugs.append(bug_id)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.bug_reports (id, user_id, title, description, screenshots) VALUES (%s::uuid, %s::uuid, 'Crash', 'Detailed crash description', %s::jsonb)",
                    (bug_id, reporter, json.dumps([portable_key])),
                )
        finally:
            conn.close()

        shot_api_path = f"/api/bug-reports/screenshots/file/{shot_rel_path}"
        self.assertEqual(client.get(shot_api_path, follow_redirects=False).status_code, 307)
        self.assertEqual(client.get("/api/bug-reports/screenshots/file/sub/%2e%2e/secret.png", follow_redirects=False).status_code, 403)

        app.dependency_overrides[get_current_user] = lambda: other
        self.assertEqual(client.get(shot_api_path, follow_redirects=False).status_code, 403)

        # Admin error-page image signature check
        app.dependency_overrides[get_current_user] = lambda: reporter
        with patch("routers.bug_reports._require_admin", return_value=None):
            bad_err = client.post(
                "/api/bug-reports/admin/error-pages/upload-image",
                files={"file": ("err.jpg", b"FAKEJPG", "image/jpeg")},
            )
            self.assertEqual(bad_err.status_code, 400)
            good_err = client.post(
                "/api/bug-reports/admin/error-pages/upload-image",
                files={"file": ("err.jpg", JPEG_BYTES, "image/jpeg")},
            )
            self.assertEqual(good_err.status_code, 200, good_err.text)

    def test_04_wellness_submit_portable_key_persistence_and_path_guard(self) -> None:
        client = TestClient(app)
        fake_gemini = MagicMock()
        fake_gemini.text = json.dumps({"summary": "Great", "recommendations": ["Hydrate"]})

        with patch("routers.wellness._require_gemini", return_value=None), patch(
            "routers.wellness._gemini_generate", return_value=fake_gemini
        ):
            bad_sub = client.post(
                "/api/events/wellness/submit",
                json={"event_slug": "celebrate-you", "name": "Test", "image_paths": ["../etc/passwd"]},
            )
            self.assertEqual(bad_sub.status_code, 400)

            good_sub = client.post(
                "/api/events/wellness/submit",
                json={
                    "event_slug": "celebrate-you",
                    "name": "Test",
                    "image_paths": ["wellness-uploads/2026/12/03/sample.png"],
                },
            )
            self.assertEqual(good_sub.status_code, 201, good_sub.text)
            sub_id = good_sub.json()["id"]
            self.created_wellness.append(sub_id)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT image_paths FROM public.wellness_submissions WHERE id = %s::uuid", (sub_id,))
                self.assertEqual(cur.fetchone()[0], ["2026/12/03/sample.png"])
        finally:
            conn.close()

    def test_05_mocked_s3_public_workout_media_upload_and_presigned_get(self) -> None:
        owner = self._create_user("p5_s3")
        mock_s3 = MagicMock()
        mock_s3.generate_presigned_url.return_value = "https://s3.example.test/signed-public"
        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: owner

        import routers.workouts as workouts_router

        with patch.object(storage, "local_storage_enabled", return_value=False), patch.object(
            workouts_router, "local_storage_enabled", return_value=False
        ), patch.object(storage, "_require_bucket", return_value="ht-media-test"), patch.object(
            storage, "_get_s3", return_value=mock_s3
        ):
            up = client.post(
                "/api/v1/plans/image",
                files={"file": ("s3plan.jpg", JPEG_BYTES, "image/jpeg")},
            )
            self.assertEqual(up.status_code, 201, up.text)
            self.assertEqual(mock_s3.put_object.call_count, 1)

            media_path = urlparse(up.json()["url"]).path
            get_res = client.get(media_path, follow_redirects=False)
            self.assertEqual(get_res.status_code, 307)
            self.assertEqual(get_res.headers.get("location"), "https://s3.example.test/signed-public")


if __name__ == "__main__":
    unittest.main()
