"""Isolated Phase 3 tests: Stories, Videos, Vision Board, and Snapshots media."""
from __future__ import annotations

import os
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient

import integrations.storage as storage
from auth_deps import get_current_user, get_current_user_optional
from main import app
from repositories.profiles import _get_connection
from routers.admin import require_admin_role
from routers.sessions import _session_row_to_model


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
MP4_BYTES = b"\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom"
AVI_BYTES = b"RIFF\x24\x00\x00\x00AVI LIST"


class Phase3MediaModulesTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.created_users: list[str] = []
        self.created_stories: list[str] = []
        self.created_snapshots: list[str] = []
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_stories:
                    cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (self.created_stories,))
                if self.created_snapshots:
                    cur.execute("DELETE FROM public.snapshots WHERE id = ANY(%s::uuid[])", (self.created_snapshots,))
                if self.created_users:
                    cur.execute("DELETE FROM public.stories WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.snapshots WHERE author_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_posts WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_configs WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.board_profiles WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_blocks WHERE blocker_user_id = ANY(%s::uuid[]) OR blocked_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.created_users, self.created_users))
                    cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.created_users,))
                    cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.created_users,))
        finally:
            conn.close()
        self.tmp_dir.cleanup()

    def _create_user(self, label: str, *, avatar_url: str | None = None, is_private: bool = False) -> str:
        uid = str(uuid.uuid4())
        self.created_users.append(uid)
        email = f"p3m-{uid[:8]}@example.test"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s)", (uid, email))
                cur.execute(
                    "INSERT INTO public.profiles (id, email, full_name, avatar_url, is_private, is_hidden_from_search, is_deactivated, is_deleted) VALUES (%s::uuid, %s, %s, %s, %s, false, false, false)",
                    (uid, email, f"P3M {label}", avatar_url, is_private),
                )
                cur.execute("INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active')", (uid,))
                cur.execute("INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)", (uid, uid))
        finally:
            conn.close()
        return uid

    def test_01_stories_portable_keys_video_range_and_author_avatar(self) -> None:
        owner = self._create_user("st_own", avatar_url=f"profile-images/{uuid.uuid4()}/bad.jpg")
        # Give owner valid portable avatar
        valid_av = f"profile-images/{owner}/{uuid.uuid4().hex}.jpg"
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute("UPDATE public.profiles SET avatar_url = %s WHERE id = %s::uuid", (valid_av, owner))
        finally:
            conn.close()

        other = self._create_user("st_oth")
        app.dependency_overrides[get_current_user] = lambda: owner

        with TestClient(app) as client:
            # Spoofed video MIME rejected
            bad_vid = client.post("/api/stories/upload", files={"file": ("bad.mp4", b"not-mp4", "video/mp4")})
            self.assertEqual(bad_vid.status_code, 400)

            # Valid MP4 upload -> portable key on story creation -> Range 206 playback
            up_vid = client.post("/api/stories/upload", files={"file": ("clip.mp4", MP4_BYTES, "video/mp4")})
            self.assertEqual(up_vid.status_code, 201, up_vid.text)
            vid_url = up_vid.json()["url"]

            # Cross-owner story media rejected (422)
            bad_create = client.post(
                "/api/stories/",
                json={"caption": "x", "audience": "discover", "image_urls": [f"story-assets/{other}/2026/01/01/x.jpg"]},
            )
            self.assertEqual(bad_create.status_code, 422)

            created = client.post(
                "/api/stories/",
                json={"caption": "vid", "audience": "discover", "image_urls": [vid_url]},
            )
            self.assertEqual(created.status_code, 201, created.text)
            story = created.json()
            self.created_stories.append(story["id"])
            self.assertTrue(story["authorAvatar"].endswith(f"/api/v1/media/{valid_av}"))
            self.assertEqual(story["imageUrls"], [vid_url])

            # DB stores portable story-assets/... key
            obj_path = storage.extract_object_path(vid_url, "story-assets")
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT image_urls FROM public.stories WHERE id = %s::uuid", (story["id"],))
                    self.assertEqual(cur.fetchone()[0], [f"story-assets/{obj_path}"])
            finally:
                conn.close()

            # Follow redirect to /local-media/ with Range header -> 206 Partial Content
            r_redir = client.get(f"/api/stories/assets/file/{obj_path}", follow_redirects=False)
            self.assertEqual(r_redir.status_code, 302)
            signed_loc = r_redir.headers["location"].split("http://127.0.0.1:8000", 1)[1]
            r_range = client.get(signed_loc, headers={"Range": "bytes=0-7"})
            self.assertEqual(r_range.status_code, 206)
            self.assertEqual(r_range.content, MP4_BYTES[:8])

    def test_02_videos_admin_signature_and_sessions_normalization(self) -> None:
        admin = self._create_user("vid_adm")
        app.dependency_overrides[require_admin_role] = lambda: admin

        with TestClient(app) as client:
            bad = client.post("/api/admin/upload", files={"file": ("bad.avi", b"not-avi", "video/x-msvideo")})
            self.assertEqual(bad.status_code, 400)

            ok = client.post("/api/admin/upload", files={"file": ("clip.avi", AVI_BYTES, "video/x-msvideo")})
            self.assertEqual(ok.status_code, 200, ok.text)
            self.assertIn("/api/v1/media/admin-uploads/", ok.json()["url"])

        from enums import FilterTag
        with patch.dict(os.environ, {"PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in"}, clear=False):
            m = _session_row_to_model({
                "id": str(uuid.uuid4()),
                "title": "Breath",
                "audio_url": "admin-uploads/audio/a.mp3",
                "video_url": "http://127.0.0.1:8000/api/v1/media/admin-uploads/video/v.mp4",
                "image_url": "https://cdn.example.com/external.png",
                "filter_tag": next(iter(FilterTag)).value,
                "level_type": "CLASSICAL",
            })
            self.assertEqual(m.audio_url, "https://api.healthtribe.co.in/api/v1/media/admin-uploads/audio/a.mp3")
            self.assertEqual(m.video_url, "https://api.healthtribe.co.in/api/v1/media/admin-uploads/video/v.mp4")
            self.assertEqual(m.image_url, "https://cdn.example.com/external.png")

    def test_03_board_ownership_portable_keys_cleanup_and_privacy(self) -> None:
        owner = self._create_user("bd_own", is_private=True)
        stranger = self._create_user("bd_str")
        app.dependency_overrides[get_current_user] = lambda: owner

        with TestClient(app) as client:
            # Spoofed MIME rejected
            bad_bg = client.post("/api/v1/board/config/background", files={"file": ("b.jpg", b"nope", "image/jpeg")})
            self.assertEqual(bad_bg.status_code, 400)

            # Upload background 1 -> portable key in DB -> replace with background 2 cleans 1
            bg1 = client.post("/api/v1/board/config/background", files={"file": ("b1.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(bg1.status_code, 200, bg1.text)
            bg1_path = storage.extract_object_path(bg1.json()["url"], "board-assets")
            self.assertTrue(storage.local_object_path("board-assets", bg1_path).is_file())

            bg2 = client.post("/api/v1/board/config/background", files={"file": ("b2.png", PNG_BYTES, "image/png")})
            self.assertEqual(bg2.status_code, 200, bg2.text)
            bg2_path = storage.extract_object_path(bg2.json()["url"], "board-assets")
            self.assertFalse(storage.local_object_path("board-assets", bg1_path).exists())
            self.assertTrue(storage.local_object_path("board-assets", bg2_path).is_file())

            # PUT /config rejects cross-owner background (422)
            bad_put = client.put("/api/v1/board/config", json={"header_bg_image_url": f"board-assets/backgrounds/{stranger}/x.jpg"})
            self.assertEqual(bad_put.status_code, 422)

            # Upload board post + delete cleans object
            p_res = client.post("/api/v1/board/posts/upload", files={"file": ("p.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(p_res.status_code, 201, p_res.text)
            post_id = p_res.json()["id"]
            post_path = storage.extract_object_path(p_res.json()["image_url"], "board-assets")
            self.assertTrue(storage.local_object_path("board-assets", post_path).is_file())

            del_res = client.delete(f"/api/v1/board/posts/{post_id}")
            self.assertEqual(del_res.status_code, 200)
            self.assertFalse(storage.local_object_path("board-assets", post_path).exists())

        # Private board asset denied for non-connected stranger
        app.dependency_overrides[get_current_user] = lambda: stranger
        with TestClient(app) as client:
            r_priv = client.get(f"/api/v1/board/assets/file/{bg2_path}", follow_redirects=False)
            self.assertEqual(r_priv.status_code, 404)

    def test_04_snapshots_portable_keys_cleanup_and_mocked_s3(self) -> None:
        owner = self._create_user("sn_own")
        other = self._create_user("sn_oth")
        app.dependency_overrides[get_current_user] = lambda: owner

        with TestClient(app) as client:
            up = client.post("/api/snapshots/upload-url")
            self.assertEqual(up.status_code, 200, up.text)
            pub_url = up.json()["public_url"]
            obj_path = storage.extract_object_path(pub_url, "snapshots")
            target = storage.local_object_path("snapshots", obj_path)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(JPEG_BYTES)

            # Cross-owner rejected (422)
            bad = client.post("/api/snapshots/", json={"image_url": f"snapshots/{other}/x.jpg", "caption": "no", "target": "PERSONAL"})
            self.assertEqual(bad.status_code, 422)

            created = client.post("/api/snapshots/", json={"image_url": pub_url, "caption": "ok", "target": "PERSONAL"})
            self.assertEqual(created.status_code, 201, created.text)
            snap_id = created.json()["id"]
            self.created_snapshots.append(snap_id)
            self.assertEqual(created.json()["image_url"], pub_url)

            # DB stores portable snapshots/... key
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT image_url FROM public.snapshots WHERE id = %s::uuid", (snap_id,))
                    self.assertEqual(cur.fetchone()[0], f"snapshots/{obj_path}")
            finally:
                conn.close()

            # Mocked S3 serving on /api/snapshots/file/...
            fake_s3 = MagicMock()
            fake_s3.generate_presigned_url.return_value = "https://s3.ap-south-1.amazonaws.com/p-prod/snap-signed"
            with patch.dict(
                os.environ,
                {
                    "APP_ENV": "production",
                    "LOCAL_STORAGE_ENABLED": "false",
                    "MEDIA_S3_BUCKET": "m-prod",
                    "PRIVATE_S3_BUCKET": "p-prod",
                    "PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in",
                },
                clear=False,
            ), patch.object(storage, "_s3", fake_s3):
                r_s3 = client.get(f"/api/snapshots/file/{obj_path}", follow_redirects=False)
                self.assertEqual(r_s3.status_code, 307)
                self.assertEqual(r_s3.headers["location"], "https://s3.ap-south-1.amazonaws.com/p-prod/snap-signed")

            # Delete cleans up local object
            d = client.delete(f"/api/snapshots/{snap_id}")
            self.assertEqual(d.status_code, 200)
            self.assertFalse(target.exists())


if __name__ == "__main__":
    unittest.main()
