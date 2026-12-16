"""Real AWS S3 API integration tests against healthtribe_test using disposable UUID prefixes.

Run explicitly with HT_RUN_REAL_S3_TESTS=1, AWS_PROFILE=healthtribe-python, LOCAL_STORAGE_ENABLED=false.
"""
from __future__ import annotations

import json
import os
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import MagicMock, patch
from urllib.parse import urlparse

from fastapi.testclient import TestClient

import integrations.storage as storage
from auth_deps import get_current_user, get_current_user_optional
from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role
from services.account_erasure_service import execute_erasure_domain, process_pending_media_erasures


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
MP4_BYTES = b"\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom"
PDF_BYTES = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n"


@unittest.skipUnless(
    os.getenv("HT_RUN_REAL_S3_TESTS") == "1",
    "Set HT_RUN_REAL_S3_TESTS=1 to run real AWS S3 staging integration tests",
)
class Phase7RealS3ApiTests(unittest.TestCase):
    def setUp(self) -> None:
        self.assertFalse(storage.local_storage_enabled(), "LOCAL_STORAGE_ENABLED must be false")
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()
        self.s3_cleanup: list[tuple[str, str, bool]] = []
        self.created_users: list[str] = []
        self.created_tribes: list[str] = []
        self.created_plans: list[str] = []
        self.created_appointments: list[str] = []
        self.created_wellness: list[str] = []

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        for bucket, path, is_priv in self.s3_cleanup:
            try:
                storage.delete_object(bucket, path, private=is_priv)
            except Exception:
                pass

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_wellness:
                    cur.execute("DELETE FROM public.wellness_submissions WHERE id = ANY(%s::uuid[])", (self.created_wellness,))
                if self.created_appointments:
                    cur.execute("DELETE FROM public.appointment_remarks WHERE appointment_id = ANY(%s::uuid[])", (self.created_appointments,))
                    cur.execute("DELETE FROM public.appointments WHERE id = ANY(%s::uuid[])", (self.created_appointments,))
                if self.created_plans:
                    cur.execute("DELETE FROM public.tf_workout_days WHERE plan_id = ANY(%s::uuid[])", (self.created_plans,))
                    cur.execute("DELETE FROM public.tf_workout_plans WHERE id = ANY(%s::uuid[])", (self.created_plans,))
                if self.created_tribes:
                    cur.execute("DELETE FROM public.tribe_members WHERE tribe_id = ANY(%s::uuid[])", (self.created_tribes,))
                    cur.execute("DELETE FROM public.tribes WHERE id = ANY(%s::uuid[])", (self.created_tribes,))
                if self.created_users:
                    cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.media_erasure_outbox WHERE canonical_user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_events WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.ai_inferences WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.nutrition_diary WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_documents WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_configs WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_profiles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.snapshots WHERE author_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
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
        email = f"p7s3-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, is_private, is_hidden_from_search, is_deactivated, is_deleted) VALUES (%s::uuid, %s, %s, false, false, false, false)",
                    (uid, email, f"P7S3 {label}"),
                )
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (uid, uid))
                if role == "expert":
                    cur.execute("INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'expert')", (uid,))
                    cur.execute("SELECT id FROM public.expert_categories LIMIT 1")
                    cat_row = cur.fetchone()
                    cat_id = cat_row[0] if cat_row else str(uuid.uuid4())
                    if not cat_row:
                        cur.execute("INSERT INTO public.expert_categories (id, name) VALUES (%s::uuid, 'Nutrition')", (cat_id,))
                    cur.execute("INSERT INTO public.expert_profiles (id, category_id, bio, is_active) VALUES (%s::uuid, %s::uuid, 'S3 Expert', true)", (uid, cat_id))
        finally:
            conn.close()
        return uid

    def test_01_profile_stories_board_snapshots_real_s3(self) -> None:
        owner = self._create_user("psb_own")
        other = self._create_user("psb_oth")
        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: owner
        app.dependency_overrides[get_current_user_optional] = lambda: owner

        # 1. Profile avatar upload -> replace -> retrieval -> delete
        up1 = client.post("/api/users/profile/image", files={"file": ("av1.jpg", JPEG_BYTES, "image/jpeg")})
        self.assertEqual(up1.status_code, 200, up1.text)
        av1_url = up1.json()["avatar_url"]
        av1_path = storage.extract_object_path(av1_url, "profile-images")
        self.assertTrue(av1_path and av1_path.startswith(f"{owner}/"))
        self.s3_cleanup.append(("profile-images", av1_path, False))

        av_get = client.get(urlparse(av1_url).path, follow_redirects=False)
        self.assertEqual(av_get.status_code, 307)
        self.assertIn("healthtribe-media-staging-497119757289", av_get.headers["location"])

        up2 = client.post("/api/users/profile/image", files={"file": ("av2.png", PNG_BYTES, "image/png")})
        self.assertEqual(up2.status_code, 200, up2.text)
        av2_path = storage.extract_object_path(up2.json()["avatar_url"], "profile-images")
        self.s3_cleanup.append(("profile-images", av2_path, False))
        self.assertEqual(client.delete("/api/users/profile/image").status_code, 200)

        # 2. Stories video upload + publish + signed URL redirect
        st_up = client.post("/api/stories/upload", files={"file": ("clip.mp4", MP4_BYTES, "video/mp4")})
        self.assertEqual(st_up.status_code, 201, st_up.text)
        st_url = st_up.json()["url"]
        st_path = storage.extract_object_path(st_url, "story-assets")
        self.s3_cleanup.append(("story-assets", st_path, True))
        st_pub = client.post("/api/stories/", json={"image_urls": [st_url], "caption": "S3 Video", "audience": "discover"})
        self.assertEqual(st_pub.status_code, 201, st_pub.text)

        st_get = client.get(urlparse(st_url).path, follow_redirects=False)
        self.assertIn(st_get.status_code, (302, 307))
        signed_video_url = st_get.headers["location"]
        self.assertIn("healthtribe-private-staging-497119757289", signed_video_url)

        import urllib.request
        req = urllib.request.Request(signed_video_url, headers={"Range": "bytes=0-7"})
        with urllib.request.urlopen(req, timeout=10) as resp:
            self.assertEqual(resp.status, 206)
            self.assertEqual(resp.read(), MP4_BYTES[:8])

        # 3. Board background upload + config + private guard
        bg_up = client.post("/api/v1/board/config/background", files={"file": ("bg.jpg", JPEG_BYTES, "image/jpeg")})
        self.assertEqual(bg_up.status_code, 200, bg_up.text)
        bg_url = bg_up.json()["url"]
        bg_path = storage.extract_object_path(bg_url, "board-assets")
        self.s3_cleanup.append(("board-assets", bg_path, True))
        self.assertEqual(client.put("/api/v1/board/config", json={"header_bg_image_url": bg_url}).status_code, 200)
        self.assertEqual(client.get(urlparse(bg_url).path, follow_redirects=False).status_code, 307)

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET is_private = true WHERE id = %s::uuid", (owner,))
        finally:
            conn.close()
        app.dependency_overrides[get_current_user] = lambda: other
        self.assertIn(client.get(urlparse(bg_url).path, follow_redirects=False).status_code, (403, 404))

        # 4. Snapshots upload-url + private put + read
        app.dependency_overrides[get_current_user] = lambda: owner
        sn_up = client.post("/api/snapshots/upload-url")
        self.assertEqual(sn_up.status_code, 200, sn_up.text)
        sn_path = sn_up.json()["path"]
        self.assertIn("healthtribe-private-staging-497119757289", sn_up.json()["signed_url"])
        storage.put_object_bytes("snapshots", sn_path, JPEG_BYTES, "image/jpeg", private=True)
        self.s3_cleanup.append(("snapshots", sn_path, True))
        self.assertEqual(client.get(f"/api/snapshots/file/{sn_path}", follow_redirects=False).status_code, 307)

        # Ensure zero local storage writes occurred
        self.assertEqual(list(self.tmp_root.rglob("*")), [])

    def test_02_nutrition_docs_prescriptions_wellness_real_s3(self) -> None:
        user = self._create_user("health_u")
        expert = self._create_user("health_exp", role="expert")
        other = self._create_user("health_oth")
        client = TestClient(app)

        # 1. Nutrition scan + diary + safe delete
        fake_gemini = MagicMock()
        fake_gemini.models.generate_content.return_value = MagicMock(
            text=json.dumps({"items": [{"name": "Apple", "calories": 95}], "total": {"calories": 95}})
        )
        app.dependency_overrides[get_current_user] = lambda: user
        with patch("routers.nutrition._require_gemini", return_value=fake_gemini):
            scan = client.post("/api/nutrition/scan-food", files={"image": ("apple.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(scan.status_code, 200, scan.text)
        nut_url = scan.json()["image_url"]
        nut_path = storage.extract_object_path(nut_url, "nutrition-images")
        self.s3_cleanup.append(("nutrition-images", nut_path, True))
        self.assertEqual(client.get(urlparse(nut_url).path, follow_redirects=False).status_code, 307)
        app.dependency_overrides[get_current_user] = lambda: other
        self.assertEqual(client.get(urlparse(nut_url).path, follow_redirects=False).status_code, 403)

        # 2. Health documents upload + create + download-url + stream + delete
        app.dependency_overrides[get_current_user] = lambda: user
        doc_up = client.post("/api/health/documents/upload", files={"file": ("lab.pdf", PDF_BYTES, "application/pdf")})
        self.assertEqual(doc_up.status_code, 201, doc_up.text)
        doc_path = doc_up.json()["path"]
        self.s3_cleanup.append(("documents", doc_path, True))
        doc_cr = client.post("/api/health/documents", json={"title": "S3 Lab", "file_url": doc_up.json()["file_url"], "file_type": "pdf"})
        self.assertEqual(doc_cr.status_code, 201, doc_cr.text)
        dl = client.get(f"/api/health/documents/download-url/{doc_path}")
        self.assertEqual(dl.status_code, 200)
        self.assertIn("healthtribe-private-staging-497119757289", dl.json()["url"])
        self.assertEqual(client.get(urlparse(doc_up.json()["file_url"]).path).status_code, 200)
        self.assertEqual(client.delete(f"/api/health/documents/{doc_cr.json()['id']}").status_code, 200)

        # 3. Prescription attachment upload + remark + patient read
        appt_id = str(uuid.uuid4())
        self.created_appointments.append(appt_id)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO public.appointments (id, user_id, expert_id, status, scheduled_at) VALUES (%s::uuid, %s::uuid, %s::uuid, 'confirmed', NOW())",
                    (appt_id, user, expert),
                )
        finally:
            conn.close()
        app.dependency_overrides[get_current_user] = lambda: expert
        rx_up = client.post(
            f"/api/experts/expert/remarks/attachment?appointment_id={appt_id}",
            files={"file": ("rx.pdf", PDF_BYTES, "application/pdf")},
        )
        self.assertEqual(rx_up.status_code, 201, rx_up.text)
        rx_path = rx_up.json()["object_path"]
        self.s3_cleanup.append(("prescription-attachments", rx_path, True))
        self.assertEqual(
            client.post("/api/experts/expert/remarks", json={"appointment_id": appt_id, "sections": {"n": "ok"}, "attachment_url": rx_up.json()["url"]}).status_code,
            201,
        )
        app.dependency_overrides[get_current_user] = lambda: user
        self.assertEqual(client.get(urlparse(rx_up.json()["url"]).path).status_code, 200)

        # 4. Wellness submit + admin delete
        fake_w = MagicMock()
        fake_w.text = json.dumps({"summary": "Good", "recommendations": ["Sleep"]})
        with patch("routers.wellness._require_gemini", return_value=None), patch("routers.wellness._gemini_generate", return_value=fake_w):
            w_path = f"2026/12/03/{uuid.uuid4().hex}.png"
            storage.put_object_bytes("wellness-uploads", w_path, PNG_BYTES, "image/png", private=True)
            self.s3_cleanup.append(("wellness-uploads", w_path, True))
            w_sub = client.post("/api/events/wellness/submit", json={"event_slug": "celebrate-you", "name": "S3", "image_paths": [w_path]})
            self.assertEqual(w_sub.status_code, 201, w_sub.text)
            w_id = w_sub.json()["id"]
            self.created_wellness.append(w_id)
        app.dependency_overrides[require_admin_role] = lambda: user
        self.assertEqual(client.delete(f"/api/events/wellness/admin/{w_id}").status_code, 200)

        self.assertEqual(list(self.tmp_root.rglob("*")), [])

    def test_03_workouts_tribes_admin_and_erasure_retry_real_s3(self) -> None:
        owner = self._create_user("cat_own")
        client = TestClient(app)
        app.dependency_overrides[get_current_user] = lambda: owner
        app.dependency_overrides[require_admin_role] = lambda: owner

        # 1. Workouts plan image + create
        wo_up = client.post("/api/v1/plans/image", files={"file": ("plan.jpg", JPEG_BYTES, "image/jpeg")})
        self.assertEqual(wo_up.status_code, 201, wo_up.text)
        wo_path = wo_up.json()["path"]
        self.s3_cleanup.append(("media", wo_path, False))
        wo_cr = client.post("/api/v1/plans", json={"id": str(uuid.uuid4()), "title": "S3 Plan", "splitType": "CUSTOM", "heroImageUri": wo_up.json()["url"], "days": []})
        self.assertEqual(wo_cr.status_code, 200, wo_cr.text)
        self.created_plans.append(wo_cr.json()["id"])

        # 2. Tribes image + PATCH
        tid = str(uuid.uuid4())
        self.created_tribes.append(tid)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO public.tribes (id, name, description, privacy, created_by) VALUES (%s::uuid, 'S3 Tribe', 'desc', 'PUBLIC', %s::uuid)", (tid, owner))
                cur.execute("INSERT INTO public.tribe_members (tribe_id, user_id, role, status) VALUES (%s::uuid, %s::uuid, 'OWNER', 'JOINED')", (tid, owner))
        finally:
            conn.close()
        tr_up = client.post(f"/api/tribes/{tid}/image", data={"kind": "cover"}, files={"file": ("tr.png", PNG_BYTES, "image/png")})
        self.assertEqual(tr_up.status_code, 200, tr_up.text)
        self.s3_cleanup.append(("media", tr_up.json()["path"], False))
        self.assertEqual(client.patch(f"/api/tribes/{tid}", json={"coverImage": tr_up.json()["url"]}).status_code, 200)

        # 3. Admin upload + delete
        adm_up = client.post("/api/admin/upload?folder=p7-test", files={"file": ("adm.png", PNG_BYTES, "image/png")})
        self.assertEqual(adm_up.status_code, 200, adm_up.text)
        adm_url = adm_up.json()["url"]
        adm_path = storage.extract_object_path(adm_url, "admin-uploads")
        self.s3_cleanup.append(("admin-uploads", adm_path, False))
        self.assertEqual(client.delete(f"/api/admin/media?url={adm_url}").status_code, 200)

        # 4. Real S3 erasure + retry on transient failure
        av_up = client.post("/api/users/profile/image", files={"file": ("erase.jpg", JPEG_BYTES, "image/jpeg")})
        self.assertEqual(av_up.status_code, 200, av_up.text)
        av_path = storage.extract_object_path(av_up.json()["avatar_url"], "profile-images")
        self.s3_cleanup.append(("profile-images", av_path, False))

        execute_erasure_domain(owner, "fitness")
        execute_erasure_domain(owner, "social_graph")
        execute_erasure_domain(owner, "auth")
        with patch("services.account_erasure_service.delete_object", side_effect=RuntimeError("simulated")):
            er = execute_erasure_domain(owner, "profile")
            self.assertEqual(er["media_cleanup"]["failed"], 1)
        retry = process_pending_media_erasures(canonical_user_id=owner)
        self.assertGreaterEqual(retry["deleted"], 1)

        self.assertEqual(list(self.tmp_root.rglob("*")), [])


if __name__ == "__main__":
    unittest.main()
