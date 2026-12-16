"""Isolated Phase 6 tests: Account erasure media lifecycle, outbox retries, holds, orphan scan, and Bug Reports."""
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
from services.account_erasure_service import (
    execute_erasure_domain,
    find_orphaned_media_objects,
    process_pending_media_erasures,
)


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
PDF_BYTES = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n"


class Phase6ErasureLifecycleTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.created_users: list[str] = []
        self.created_bugs: list[str] = []
        self.created_plans: list[str] = []
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_bugs:
                    cur.execute("DELETE FROM public.bug_reports WHERE id = ANY(%s::uuid[])", (self.created_bugs,))
                if self.created_plans:
                    cur.execute("DELETE FROM public.tf_workout_plans WHERE id = ANY(%s::uuid[])", (self.created_plans,))
                if self.created_users:
                    cur.execute("DELETE FROM public.media_erasure_outbox WHERE canonical_user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_configs WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_profiles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_documents WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()
        self.tmp_dir.cleanup()

    def _create_user(self, label: str, *, avatar_url: str | None = None) -> str:
        uid = str(uuid.uuid4())
        self.created_users.append(uid)
        email = f"p6-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, avatar_url, is_private, is_hidden_from_search, is_deactivated, is_deleted) VALUES (%s::uuid, %s, %s, %s, false, false, false, false)",
                    (uid, email, f"P6 {label}", avatar_url),
                )
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (uid, uid))
        finally:
            conn.close()
        return uid

    def _link_alias(self, canonical_uid: str, alias_uid: str) -> None:
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("DELETE FROM public.user_identity_links WHERE auth_user_id = %s::uuid", (alias_uid,))
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'other', true, true)",
                    (alias_uid, canonical_uid),
                )
        finally:
            conn.close()

    def test_01_erasure_across_linked_identities_and_all_media_domains(self) -> None:
        canonical = self._create_user("canon")
        alias = self._create_user("alias")
        other = self._create_user("other")
        self._link_alias(canonical, alias)

        av_path = f"{canonical}/av.jpg"
        nut_path = f"{alias}/2026/12/03/meal.jpg"
        doc_path = f"health-documents/{canonical}/lab.pdf"
        st_path = f"{canonical}/story.jpg"
        bg_path = f"backgrounds/{canonical}/bg.jpg"
        wo_path = f"custom-plans/{canonical}/plan.jpg"
        other_path = f"{other}/keep.jpg"

        storage.put_object_bytes("profile-images", av_path, JPEG_BYTES, "image/jpeg", private=False)
        storage.put_object_bytes("nutrition-images", nut_path, JPEG_BYTES, "image/jpeg", private=True)
        storage.put_object_bytes("documents", doc_path, PDF_BYTES, "application/pdf", private=True)
        storage.put_object_bytes("story-assets", st_path, JPEG_BYTES, "image/jpeg", private=True)
        storage.put_object_bytes("board-assets", bg_path, JPEG_BYTES, "image/jpeg", private=True)
        storage.put_object_bytes("media", wo_path, JPEG_BYTES, "image/jpeg", private=False)
        storage.put_object_bytes("profile-images", other_path, JPEG_BYTES, "image/jpeg", private=False)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (f"profile-images/{av_path}", canonical))
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (f"profile-images/{other_path}", other))
                cur.execute(
                    "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, calories, image_url) VALUES (gen_random_uuid(), %s::uuid, CURRENT_DATE, 'breakfast', 'Oats', 200, %s)",
                    (alias, f"nutrition-images/{nut_path}"),
                )
                cur.execute(
                    "INSERT INTO public.user_documents (id, user_id, title, file_url, file_type) VALUES (gen_random_uuid(), %s::uuid, 'Lab', %s, 'pdf')",
                    (canonical, f"documents/{doc_path}"),
                )
                cur.execute(
                    "INSERT INTO public.stories (id, user_id, caption, audience, image_urls) VALUES (gen_random_uuid(), %s::uuid, 'hi', 'discover', %s::jsonb)",
                    (canonical, json.dumps([f"story-assets/{st_path}"])),
                )
                cur.execute(
                    "INSERT INTO public.board_configs (user_id, header_bg_image_url) VALUES (%s::uuid, %s)",
                    (canonical, f"board-assets/{bg_path}"),
                )
                cur.execute(
                    "INSERT INTO public.tf_workout_plans (id, user_id, title, split_type, hero_image_uri) VALUES (gen_random_uuid(), %s::uuid, 'Plan', 'CUSTOM', %s)",
                    (canonical, f"media/{wo_path}"),
                )
        finally:
            conn.close()

        for domain in ("nutrition", "documents", "stories", "board", "fitness", "auth", "profile"):
            res = execute_erasure_domain(canonical, domain)
            self.assertTrue(res["implemented"])

        for bucket, rel in (
            ("profile-images", av_path),
            ("nutrition-images", nut_path),
            ("documents", doc_path),
            ("story-assets", st_path),
            ("board-assets", bg_path),
            ("media", wo_path),
        ):
            self.assertFalse((self.tmp_root / bucket / rel).exists(), f"{bucket}/{rel} should be deleted")

        # Unrelated user's file must remain untouched
        self.assertTrue((self.tmp_root / "profile-images" / other_path).exists())

        # Repeated erasure / outbox run is idempotent
        repeat = process_pending_media_erasures(canonical_user_id=canonical)
        self.assertEqual(repeat["processed"], 0)

    def test_02_partial_failure_recovery_and_retry(self) -> None:
        user = self._create_user("retry")
        av_path = f"{user}/retry.jpg"
        storage.put_object_bytes("profile-images", av_path, JPEG_BYTES, "image/jpeg", private=False)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (f"profile-images/{av_path}", user))
        finally:
            conn.close()

        execute_erasure_domain(user, "auth")
        with patch("services.account_erasure_service.delete_object", side_effect=RuntimeError("transient s3 error")):
            res = execute_erasure_domain(user, "profile")
            self.assertEqual(res["media_cleanup"]["failed"], 1)
            self.assertTrue((self.tmp_root / "profile-images" / av_path).exists())

        # Retry succeeds once storage recovers
        retry_res = process_pending_media_erasures(canonical_user_id=user)
        self.assertEqual(retry_res["deleted"], 1)
        self.assertFalse((self.tmp_root / "profile-images" / av_path).exists())

    def test_03_shared_reference_and_retention_hold_protection(self) -> None:
        user = self._create_user("hold_u")
        other = self._create_user("hold_other")

        shared_nut = f"{user}/shared.jpg"
        held_doc = f"health-documents/{user}/held.pdf"
        storage.put_object_bytes("nutrition-images", shared_nut, JPEG_BYTES, "image/jpeg", private=True)
        storage.put_object_bytes("documents", held_doc, PDF_BYTES, "application/pdf", private=True)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, calories, image_url) VALUES (gen_random_uuid(), %s::uuid, CURRENT_DATE, 'lunch', 'Meal', 300, %s)",
                    (user, f"nutrition-images/{shared_nut}"),
                )
                # Another user also references the same object
                cur.execute(
                    "INSERT INTO public.nutrition_diary (id, user_id, date, meal_type, name, calories, image_url) VALUES (gen_random_uuid(), %s::uuid, CURRENT_DATE, 'lunch', 'Shared', 300, %s)",
                    (other, f"nutrition-images/{shared_nut}"),
                )
                cur.execute(
                    "INSERT INTO public.user_documents (id, user_id, title, file_url, file_type) VALUES (gen_random_uuid(), %s::uuid, 'Held', %s, 'pdf')",
                    (user, f"documents/{held_doc}"),
                )
        finally:
            conn.close()

        nut_res = execute_erasure_domain(user, "nutrition")
        self.assertEqual(nut_res["media_cleanup"]["skipped_referenced"], 1)
        self.assertTrue((self.tmp_root / "nutrition-images" / shared_nut).exists())

        with patch(
            "services.account_erasure_service._active_retention_holds",
            return_value=[{"data_category": "documents"}],
        ):
            doc_res = execute_erasure_domain(user, "documents")
            self.assertEqual(doc_res["results"][0]["action"], "RETAIN")
            self.assertTrue((self.tmp_root / "documents" / held_doc).exists())

    def test_04_mocked_s3_deletion_and_read_only_orphan_detection(self) -> None:
        user = self._create_user("orphan_u")
        active_path = f"{user}/active.jpg"
        orphan_path = f"{user}/orphan.jpg"
        storage.put_object_bytes("profile-images", active_path, JPEG_BYTES, "image/jpeg", private=False)
        storage.put_object_bytes("profile-images", orphan_path, JPEG_BYTES, "image/jpeg", private=False)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (f"profile-images/{active_path}", user))
        finally:
            conn.close()

        orphans = find_orphaned_media_objects(buckets=(("profile-images", False),))
        orphan_paths = {item["object_path"] for item in orphans}
        self.assertIn(orphan_path, orphan_paths)
        self.assertNotIn(active_path, orphan_paths)
        # Read-only: orphan file is NOT deleted
        self.assertTrue((self.tmp_root / "profile-images" / orphan_path).exists())

        # Mocked S3 erasure delete
        execute_erasure_domain(user, "auth")
        mock_s3 = MagicMock()
        with patch.object(storage, "local_storage_enabled", return_value=False), patch.object(
            storage, "_require_bucket", return_value="ht-media-test"
        ), patch.object(storage, "_get_s3", return_value=mock_s3):
            res = execute_erasure_domain(user, "profile")
            self.assertEqual(res["media_cleanup"]["deleted"], 1)
            self.assertEqual(mock_s3.delete_object.call_count, 1)

    def test_05_bug_reports_end_to_end_after_schema_migration(self) -> None:
        reporter = self._create_user("bug_rep")
        other = self._create_user("bug_other")
        client = TestClient(app)

        app.dependency_overrides[get_current_user] = lambda: reporter
        res = client.post(
            "/api/bug-reports/",
            data={
                "title": "Crash on upload",
                "description": "Detailed crash description here",
                "api_endpoint": "/api/v1/plans",
                "error_message": "Timeout",
                "error_status_code": "504",
            },
            files={"screenshots": ("shot.png", PNG_BYTES, "image/png")},
        )
        self.assertEqual(res.status_code, 201, res.text)
        body = res.json()
        self.created_bugs.append(body["id"])
        shots = json.loads(body["screenshots"]) if isinstance(body["screenshots"], str) else body["screenshots"]
        shot_api_path = urlparse(shots[0]).path

        self.assertEqual(client.get(shot_api_path, follow_redirects=False).status_code, 307)
        app.dependency_overrides[get_current_user] = lambda: other
        self.assertEqual(client.get(shot_api_path, follow_redirects=False).status_code, 403)


if __name__ == "__main__":
    unittest.main()
