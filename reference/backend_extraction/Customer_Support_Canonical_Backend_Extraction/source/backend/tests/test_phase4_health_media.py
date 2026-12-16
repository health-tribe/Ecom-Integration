"""Isolated Phase 4 tests: Nutrition, Health Documents, Prescriptions, Wellness, and Phase 3 security guards."""
from __future__ import annotations

import io
import json
import os
import tempfile
import unittest
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import MagicMock, patch
from urllib.parse import urlparse

from fastapi.testclient import TestClient

import integrations.storage as storage
from auth_deps import get_current_user, get_current_user_optional
from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
PDF_BYTES = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n"


class Phase4HealthMediaTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.created_users: list[str] = []
        self.created_wellness: list[str] = []
        self.created_appointments: list[str] = []
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_appointments:
                    cur.execute("DELETE FROM public.appointment_remarks WHERE appointment_id = ANY(%s::uuid[])", (self.created_appointments,))
                    cur.execute("DELETE FROM public.appointments WHERE id = ANY(%s::uuid[])", (self.created_appointments,))
                if self.created_wellness:
                    cur.execute("DELETE FROM public.wellness_submissions WHERE id = ANY(%s::uuid[])", (self.created_wellness,))
                if self.created_users:
                    cur.execute("DELETE FROM public.user_events WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_documents WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.snapshots WHERE author_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.expert_profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()
        self.tmp_dir.cleanup()

    def _create_user(self, label: str, *, role: str = "user") -> str:
        uid = str(uuid.uuid4())
        self.created_users.append(uid)
        email = f"p4-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, is_private, is_hidden_from_search, is_deactivated, is_deleted) VALUES (%s::uuid, %s, %s, false, false, false, false)",
                    (uid, email, f"P4 {label}"),
                )
                if role == "expert":
                    cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'expert')", (uid,))
                    cur.execute("SELECT id FROM public.expert_categories LIMIT 1")
                    cat_row = cur.fetchone()
                    cat_id = cat_row[0] if cat_row else str(uuid.uuid4())
                    if not cat_row:
                        cur.execute("INSERT INTO public.expert_categories (id, name) VALUES (%s::uuid, 'Nutrition')", (cat_id,))
                    cur.execute("INSERT INTO public.expert_profiles (id, category_id, bio, is_active) VALUES (%s::uuid, %s::uuid, 'Test Expert', true)", (uid, cat_id))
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

    def test_01_nutrition_portable_keys_linked_auth_and_safe_delete(self) -> None:
        canonical = self._create_user("nut_canon")
        alias = self._create_user("nut_alias")
        other = self._create_user("nut_other")
        self._link_alias(canonical, alias)

        fake_gemini = MagicMock()
        fake_gemini.models.generate_content.return_value = MagicMock(
            text=json.dumps({
                "items": [{"name": "Oatmeal", "calories": 250, "protein": 8, "carbs": 45, "fat": 4, "fiber": 6}],
                "total": {"calories": 250, "protein": 8, "carbs": 45, "fat": 4, "fiber": 6},
            })
        )

        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: canonical
        with patch("routers.nutrition._require_gemini", return_value=fake_gemini):
            bad_scan = client.post(
                "/api/nutrition/scan-food",
                files={"image": ("bad.jpg", b"not-a-jpeg", "image/jpeg")},
            )
            self.assertEqual(bad_scan.status_code, 400)

            good_scan = client.post(
                "/api/nutrition/scan-food",
                files={"image": ("meal.jpg", JPEG_BYTES, "image/jpeg")},
            )
            self.assertEqual(good_scan.status_code, 200, good_scan.text)

        scan_body = good_scan.json()
        image_url = scan_body["image_url"]
        inference_id = scan_body["inference_id"]
        self.assertIn("/api/nutrition/images/file/", image_url)
        image_path = urlparse(image_url).path
        object_path = image_url.split("/api/nutrition/images/file/", 1)[1]
        stored_file = self.tmp_root / "nutrition-images" / object_path
        self.assertTrue(stored_file.exists())

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT image_url FROM public.ai_inferences WHERE id = %s::uuid", (inference_id,))
                inf_row = cur.fetchone()
                self.assertEqual(inf_row[0], f"nutrition-images/{object_path}")
        finally:
            conn.close()

        # Linked alias can fetch the private nutrition image; unrelated user or traversal gets 403
        app.dependency_overrides[get_current_user] = lambda: alias
        alias_get = client.get(image_path, follow_redirects=False)
        self.assertEqual(alias_get.status_code, 307)

        app.dependency_overrides[get_current_user] = lambda: other
        other_get = client.get(image_path, follow_redirects=False)
        self.assertEqual(other_get.status_code, 403)

        app.dependency_overrides[get_current_user] = lambda: canonical
        trav_get = client.get(f"/api/nutrition/images/file/{canonical}/../{other}/x.jpg", follow_redirects=False)
        self.assertEqual(trav_get.status_code, 403)

        # Other user cannot attach canonical's image_url to their diary
        app.dependency_overrides[get_current_user] = lambda: other
        bad_diary = client.post(
            "/api/nutrition/diary",
            json={
                "meal_type": "breakfast",
                "food_item": {"name": "Stolen", "calories": 100},
                "image_url": image_url,
            },
        )
        self.assertEqual(bad_diary.status_code, 403)

        # Canonical creates two diary entries sharing the scanned image
        app.dependency_overrides[get_current_user] = lambda: canonical
        d1 = client.post(
            "/api/nutrition/diary",
            json={
                "meal_type": "breakfast",
                "food_item": {"name": "Oatmeal", "calories": 250},
                "image_url": image_url,
                "inference_id": inference_id,
            },
        )
        self.assertEqual(d1.status_code, 201, d1.text)
        d1_id = d1.json()["id"]
        self.assertEqual(d1.json()["image_url"], image_url)

        d2 = client.post(
            "/api/nutrition/diary",
            json={
                "meal_type": "snacks",
                "food_item": {"name": "Berries", "calories": 60},
                "image_url": image_url,
            },
        )
        self.assertEqual(d2.status_code, 201, d2.text)
        d2_id = d2.json()["id"]

        # DB stores portable key while GET /diary returns API URL
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT image_url FROM public.nutrition_diary WHERE id = %s::uuid", (d1_id,))
                self.assertEqual(cur.fetchone()[0], f"nutrition-images/{object_path}")
        finally:
            conn.close()

        diary_list = client.get("/api/nutrition/diary")
        self.assertEqual(diary_list.status_code, 200)
        self.assertEqual(diary_list.json()["meals"]["breakfast"][0]["image_url"], image_url)

        # Deleting d1 preserves file (d2 + ai_inferences still reference it)
        del1 = client.delete(f"/api/nutrition/diary/{d1_id}")
        self.assertEqual(del1.status_code, 200)
        self.assertTrue(stored_file.exists())

        # Remove ai_inferences reference, then delete d2 -> file is cleaned up post-commit
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("DELETE FROM public.ai_inferences WHERE id = %s::uuid", (inference_id,))
        finally:
            conn.close()

        del2 = client.delete(f"/api/nutrition/diary/{d2_id}")
        self.assertEqual(del2.status_code, 200)
        self.assertFalse(stored_file.exists())

    def test_02_health_documents_signatures_linked_auth_and_safe_delete(self) -> None:
        canonical = self._create_user("doc_canon")
        alias = self._create_user("doc_alias")
        other = self._create_user("doc_other")
        self._link_alias(canonical, alias)

        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: canonical

        bad_pdf = client.post(
            "/api/health/documents/upload",
            files={"file": ("fake.pdf", b"NOTAPDF", "application/pdf")},
        )
        self.assertEqual(bad_pdf.status_code, 400)

        bad_png = client.post(
            "/api/health/documents/upload",
            files={"file": ("fake.png", b"NOTAPNG", "image/png")},
        )
        self.assertEqual(bad_png.status_code, 400)

        good_pdf = client.post(
            "/api/health/documents/upload",
            files={"file": ("lab.pdf", PDF_BYTES, "application/pdf")},
        )
        self.assertEqual(good_pdf.status_code, 201, good_pdf.text)
        doc_path = good_pdf.json()["path"]
        doc_url = good_pdf.json()["file_url"]
        doc_api_path = urlparse(doc_url).path
        stored_file = self.tmp_root / "documents" / doc_path
        self.assertTrue(stored_file.exists())

        # Other user cannot attach canonical's document
        app.dependency_overrides[get_current_user] = lambda: other
        bad_create = client.post(
            "/api/health/documents",
            json={"title": "Stolen Lab", "file_url": doc_url, "file_type": "pdf"},
        )
        self.assertEqual(bad_create.status_code, 403)

        # Canonical creates two metadata records referencing the same uploaded file
        app.dependency_overrides[get_current_user] = lambda: canonical
        c1 = client.post(
            "/api/health/documents",
            json={"title": "Lab 1", "file_url": doc_url, "file_type": "pdf"},
        )
        self.assertEqual(c1.status_code, 201, c1.text)
        c2 = client.post(
            "/api/health/documents",
            json={"title": "Lab 2", "file_url": doc_url, "file_type": "pdf"},
        )
        self.assertEqual(c2.status_code, 201, c2.text)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT file_url FROM public.user_documents WHERE id = %s::uuid", (c1.json()["id"],))
                self.assertEqual(cur.fetchone()[0], f"documents/{doc_path}")
        finally:
            conn.close()

        # Linked alias can list, get download-url, and stream file with no-store
        app.dependency_overrides[get_current_user] = lambda: alias
        listed = client.get("/api/health/documents")
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(len(listed.json()), 2)
        self.assertEqual(listed.json()[0]["file_url"], doc_url)

        dl = client.get(f"/api/health/documents/download-url/{doc_path}")
        self.assertEqual(dl.status_code, 200)

        stream = client.get(doc_api_path)
        self.assertEqual(stream.status_code, 200)
        self.assertEqual(stream.headers.get("cache-control"), "private, no-store")

        app.dependency_overrides[get_current_user] = lambda: other
        self.assertEqual(client.get(doc_api_path).status_code, 404)

        # Deleting first record keeps file; deleting second record cleans up file
        app.dependency_overrides[get_current_user] = lambda: alias
        self.assertEqual(client.delete(f"/api/health/documents/{c1.json()['id']}").status_code, 200)
        self.assertTrue(stored_file.exists())

        self.assertEqual(client.delete(f"/api/health/documents/{c2.json()['id']}").status_code, 200)
        self.assertFalse(stored_file.exists())

    def test_03_experts_prescription_signatures_linked_auth_and_portable_key(self) -> None:
        expert = self._create_user("exp_doc", role="expert")
        patient = self._create_user("exp_pat")
        patient_alias = self._create_user("exp_pat_alias")
        other = self._create_user("exp_other")
        self._link_alias(patient, patient_alias)

        appt_id = str(uuid.uuid4())
        self.created_appointments.append(appt_id)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.appointments (id, user_id, expert_id, status, scheduled_at) VALUES (%s::uuid, %s::uuid, %s::uuid, 'confirmed', NOW())",
                    (appt_id, patient, expert),
                )
        finally:
            conn.close()

        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: expert

        bad_rx = client.post(
            f"/api/experts/expert/remarks/attachment?appointment_id={appt_id}",
            files={"file": ("rx.pdf", b"FAKEPDF", "application/pdf")},
        )
        self.assertEqual(bad_rx.status_code, 400)

        good_rx = client.post(
            f"/api/experts/expert/remarks/attachment?appointment_id={appt_id}",
            files={"file": ("rx.pdf", PDF_BYTES, "application/pdf")},
        )
        self.assertEqual(good_rx.status_code, 201, good_rx.text)
        rx_url = good_rx.json()["url"]
        rx_api_path = urlparse(rx_url).path
        rx_path = good_rx.json()["object_path"]

        remark = client.post(
            "/api/experts/expert/remarks",
            json={
                "appointment_id": appt_id,
                "sections": {"notes": "Take daily"},
                "attachment_url": rx_url,
                "attachment_name": "rx.pdf",
                "attachment_mime": "application/pdf",
            },
        )
        self.assertEqual(remark.status_code, 201, remark.text)
        self.assertEqual(remark.json()["sections"]["_attachment"]["url"], rx_url)

        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT sections FROM public.appointment_remarks WHERE appointment_id = %s::uuid", (appt_id,))
                sections = cur.fetchone()[0]
                self.assertEqual(sections["_attachment"]["url"], f"prescription-attachments/{rx_path}")
        finally:
            conn.close()

        # Patient alias can read attachment; unrelated user gets 403
        app.dependency_overrides[get_current_user] = lambda: patient_alias
        self.assertEqual(client.get(rx_api_path).status_code, 200)

        app.dependency_overrides[get_current_user] = lambda: other
        self.assertEqual(client.get(rx_api_path).status_code, 403)

    def test_04_wellness_signatures_and_reference_safe_admin_delete(self) -> None:
        admin = self._create_user("well_admin", role="admin")
        client = TestClient(app)
        app.dependency_overrides[require_admin_role] = lambda: admin

        with patch("routers.wellness._require_gemini", return_value=None):
            bad_pdf = client.post(
                "/api/events/wellness/extract",
                files={"image": ("bad.pdf", b"NOPE", "application/pdf")},
            )
            self.assertEqual(bad_pdf.status_code, 400)

            bad_heic = client.post(
                "/api/events/wellness/extract",
                files={"image": ("bad.heic", b"NOPEHEIC1234", "image/heic")},
            )
            self.assertEqual(bad_heic.status_code, 400)

        shared_path = f"wellness/{uuid.uuid4().hex}.png"
        storage.put_object_bytes("wellness-uploads", shared_path, PNG_BYTES, "image/png", private=True)
        stored_file = self.tmp_root / "wellness-uploads" / shared_path
        self.assertTrue(stored_file.exists())

        s1, s2 = str(uuid.uuid4()), str(uuid.uuid4())
        self.created_wellness.extend([s1, s2])
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.wellness_submissions (id, event_slug, name, email, image_paths) VALUES (%s::uuid, 'celebrate-you', 'W1', 'w1@example.test', %s)",
                    (s1, [shared_path]),
                )
                cur.execute(
                    "INSERT INTO public.wellness_submissions (id, event_slug, name, email, image_paths) VALUES (%s::uuid, 'celebrate-you', 'W2', 'w2@example.test', %s)",
                    (s2, [shared_path]),
                )
        finally:
            conn.close()

        # Deleting s1 preserves shared_path because s2 still references it
        self.assertEqual(client.delete(f"/api/events/wellness/admin/{s1}").status_code, 200)
        self.assertTrue(stored_file.exists())

        # Deleting s2 cleans up shared_path post-commit
        self.assertEqual(client.delete(f"/api/events/wellness/admin/{s2}").status_code, 200)
        self.assertFalse(stored_file.exists())

    def test_05_mocked_s3_private_nutrition_and_document_delivery(self) -> None:
        user = self._create_user("s3_user")
        mock_s3 = MagicMock()
        mock_s3.generate_presigned_url.return_value = "https://s3.example.test/signed-private"

        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: user

        with patch.object(storage, "local_storage_enabled", return_value=False), patch.object(
            storage, "_require_bucket", return_value="ht-private-test"
        ), patch.object(storage, "_get_s3", return_value=mock_s3):
            up = client.post(
                "/api/health/documents/upload",
                files={"file": ("s3lab.pdf", PDF_BYTES, "application/pdf")},
            )
            self.assertEqual(up.status_code, 201, up.text)
            doc_path = up.json()["path"]
            self.assertEqual(mock_s3.put_object.call_count, 1)

            dl = client.get(f"/api/health/documents/download-url/{doc_path}")
            self.assertEqual(dl.status_code, 200)
            self.assertEqual(dl.json()["url"], "https://s3.example.test/signed-private")

    def test_06_phase3_moderation_guards_story_expiry_and_presigned_upload(self) -> None:
        owner = self._create_user("p3_guard_own")
        viewer = self._create_user("p3_guard_view")
        client = TestClient(app)

        # 1. Expired story media returns 404
        expired_path = f"stories/{owner}/{uuid.uuid4().hex}.jpg"
        storage.put_object_bytes("stories", expired_path, JPEG_BYTES, "image/jpeg", private=False)
        expired_id = str(uuid.uuid4())
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.stories (id, user_id, caption, audience, image_urls, expires_at) VALUES (%s::uuid, %s::uuid, 'Expired', 'discover', %s::jsonb, %s)",
                    (
                        expired_id,
                        owner,
                        json.dumps([f"stories/{expired_path}"]),
                        datetime.now(timezone.utc) - timedelta(hours=1),
                    ),
                )
        finally:
            conn.close()

        app.dependency_overrides[get_current_user_optional] = lambda: viewer
        self.assertEqual(client.get(f"/api/stories/media/{expired_path}").status_code, 404)

        # 2. HT_MODERATION_SNAPSHOT_MEDIA_GUARD=1 blocks unauthorized snapshot read
        snap_path = f"snapshots/{owner}/{uuid.uuid4().hex}.jpg"
        storage.put_object_bytes("snapshots", snap_path, JPEG_BYTES, "image/jpeg", private=True)
        app.dependency_overrides[get_current_user] = lambda: viewer
        with patch.dict(os.environ, {"HT_MODERATION_SNAPSHOT_MEDIA_GUARD": "1"}):
            res = client.get(f"/api/snapshots/file/{snap_path}", follow_redirects=False)
            self.assertEqual(res.status_code, 404)

        # 3. HT_MODERATION_STORY_MEDIA_WRITE_GUARD=1 rejects unissued/missing upload intent on story publish
        app.dependency_overrides[get_current_user] = lambda: owner
        with patch.dict(os.environ, {"HT_MODERATION_STORY_MEDIA_WRITE_GUARD": "1"}):
            pub = client.post(
                "/api/stories",
                json={"image_urls": [f"/api/stories/media/stories/{owner}/unissued.jpg"], "caption": "test"},
            )
            self.assertIn(pub.status_code, (409, 422))

        # 4. HT_MODERATION_MEDIA_INTENT_GUARD=1 issues tracked intent on snapshot upload-url
        app.dependency_overrides[get_current_user] = lambda: owner
        with patch.dict(os.environ, {"HT_MODERATION_MEDIA_INTENT_GUARD": "1"}):
            up_url = client.post("/api/snapshots/upload-url")
            self.assertEqual(up_url.status_code, 200, up_url.text)
            self.assertIsNotNone(up_url.json().get("intent_id"))


if __name__ == "__main__":
    unittest.main()
