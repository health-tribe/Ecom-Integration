"""Isolated tests for Phase 1 Media Storage Foundation & Profile Avatar Lifecycle."""
from __future__ import annotations

import concurrent.futures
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
from services import discovery_engine as engine_svc


JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"


class ProfileAvatarMediaTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.tmp_root = Path(self.tmp_dir.name)
        self.created_users: list[str] = []
        self.created_filters: list[str] = []
        self.created_stories: list[str] = []
        self.storage_patch = patch.object(storage, "LOCAL_STORAGE_ROOT", self.tmp_root)
        self.storage_patch.start()

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        self.storage_patch.stop()
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                if self.created_filters:
                    cur.execute(
                        "DELETE FROM public.discovery_filter_items WHERE filter_id = ANY(%s::uuid[])",
                        (self.created_filters,),
                    )
                    cur.execute(
                        "DELETE FROM public.discovery_filters WHERE id = ANY(%s::uuid[])",
                        (self.created_filters,),
                    )
                if self.created_stories:
                    cur.execute(
                        "DELETE FROM public.stories WHERE id = ANY(%s::uuid[])",
                        (self.created_stories,),
                    )
                if self.created_users:
                    cur.execute(
                        "DELETE FROM public.buddies WHERE user_id = ANY(%s::uuid[]) OR buddy_id = ANY(%s::uuid[])",
                        (self.created_users, self.created_users),
                    )
                    cur.execute(
                        "DELETE FROM public.user_relationships WHERE follower_id = ANY(%s::uuid[]) OR following_id = ANY(%s::uuid[])",
                        (self.created_users, self.created_users),
                    )
                    cur.execute(
                        "DELETE FROM public.user_onboarding WHERE user_id = ANY(%s::uuid[])",
                        (self.created_users,),
                    )
                    cur.execute(
                        "DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])",
                        (self.created_users,),
                    )
                    cur.execute(
                        "DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])",
                        (self.created_users, self.created_users),
                    )
                    cur.execute(
                        "DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])",
                        (self.created_users,),
                    )
                    cur.execute(
                        "DELETE FROM auth.users WHERE id = ANY(%s::uuid[])",
                        (self.created_users,),
                    )
        finally:
            conn.close()
        self.tmp_dir.cleanup()

    def _create_user(
        self,
        label: str,
        *,
        avatar_url: str | None = None,
        is_private: bool = False,
        fitness_goal: str = "endurance",
        alias_uuid: str | None = None,
    ) -> str:
        uid = str(uuid.uuid4())
        self.created_users.append(uid)
        if alias_uuid:
            self.created_users.append(alias_uuid)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                email = f"avatar-{uid[:8]}@example.test"
                cur.execute(
                    "INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s) ON CONFLICT (id) DO NOTHING",
                    (uid, email),
                )
                cur.execute(
                    """
                    INSERT INTO public.profiles
                        (id, email, full_name, avatar_url, fitness_goal, is_private, is_hidden_from_search, is_deactivated, is_deleted)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s, false, false, false)
                    """,
                    (uid, email, f"Avatar {label}", avatar_url, fitness_goal, is_private),
                )
                cur.execute(
                    "INSERT INTO public.account_lifecycle (user_id, status) VALUES (%s::uuid, 'active') ON CONFLICT (user_id) DO NOTHING",
                    (uid,),
                )
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'canonical', true, true)",
                    (uid, uid),
                )
                if alias_uuid:
                    cur.execute(
                        "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'mobile', true, true)",
                        (alias_uuid, uid),
                    )
        finally:
            conn.close()
        return uid

    def _create_story(self, user_id: str) -> str:
        import json

        sid = str(uuid.uuid4())
        self.created_stories.append(sid)
        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.stories (id, user_id, caption, audience, image_urls)
                    VALUES (%s::uuid, %s::uuid, 'hello', 'discover', %s::jsonb)
                    """,
                    (sid, user_id, json.dumps([f"http://127.0.0.1:8000/api/stories/assets/file/{user_id}/s.jpg"])),
                )
        finally:
            conn.close()
        return sid

    def _create_profile_filter(
        self,
        *,
        mode: str,
        rules_json: dict,
        include_ids: list[str] | None = None,
        admin_id: str,
    ) -> str:
        fid = str(uuid.uuid4())
        self.created_filters.append(fid)
        import json

        conn = _get_connection()
        try:
            with conn, conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO public.discovery_filters
                        (id, name, content_type, selection_mode, rules_json, sort_config, display_order, is_active)
                    VALUES (%s::uuid, %s, 'PROFILE', %s, %s::jsonb, '{}'::jsonb, 999, true)
                    """,
                    (fid, f"Test Filter {fid[:8]}", mode, json.dumps(rules_json)),
                )
                for idx, pid in enumerate(include_ids or []):
                    cur.execute(
                        """
                        INSERT INTO public.discovery_filter_items
                            (filter_id, entity_type, entity_id, profile_id, item_action, pin_order, added_by)
                        VALUES (%s::uuid, 'PROFILE', %s::uuid, %s::uuid, 'PIN', %s, %s::uuid)
                        """,
                        (fid, pid, pid, idx, admin_id),
                    )
        finally:
            conn.close()
        return fid

    # 1. Storage Config & Fail-Closed Production
    def test_01_storage_validation_fail_closed_in_staging_and_prod(self) -> None:
        with patch.dict(os.environ, {"APP_ENV": "production", "LOCAL_STORAGE_ENABLED": "true"}, clear=False):
            with self.assertRaises(RuntimeError):
                storage.local_storage_enabled()
            with self.assertRaises(RuntimeError):
                storage.validate_storage_configuration()

        with patch.dict(
            os.environ,
            {"APP_ENV": "production", "LOCAL_STORAGE_ENABLED": "false", "MEDIA_S3_BUCKET": "", "PRIVATE_S3_BUCKET": "priv"},
            clear=False,
        ):
            with patch.object(storage, "MEDIA_S3_BUCKET", ""):
                with self.assertRaises(RuntimeError):
                    storage.validate_storage_configuration()

        with patch.dict(
            os.environ,
            {
                "APP_ENV": "staging",
                "LOCAL_STORAGE_ENABLED": "false",
                "MEDIA_S3_BUCKET": "m-stg",
                "PRIVATE_S3_BUCKET": "p-stg",
                "PUBLIC_API_BASE_URL": "http://127.0.0.1:8000",
            },
            clear=False,
        ):
            with self.assertRaises(RuntimeError):
                storage.validate_storage_configuration()

        with patch.dict(
            os.environ,
            {
                "APP_ENV": "staging",
                "LOCAL_STORAGE_ENABLED": "false",
                "MEDIA_S3_BUCKET": "m-stg",
                "PRIVATE_S3_BUCKET": "p-stg",
                "PUBLIC_API_BASE_URL": "https://api-staging.healthtribe.co.in",
            },
            clear=False,
        ):
            self.assertFalse(storage.local_storage_enabled())
            storage.validate_storage_configuration()

    # 2. Reader Backward Compatibility (Portable Keys + Legacy URLs + Strict Rejection)
    def test_02_reader_supports_portable_keys_and_legacy_urls_with_strict_validation(self) -> None:
        uid = str(uuid.uuid4())
        alias = str(uuid.uuid4())
        other = str(uuid.uuid4())
        owners = {uid, alias}

        with patch.dict(
            os.environ,
            {
                "APP_ENV": "production",
                "LOCAL_STORAGE_ENABLED": "false",
                "MEDIA_S3_BUCKET": "m-prod",
                "PRIVATE_S3_BUCKET": "p-prod",
                "PUBLIC_API_BASE_URL": "https://api.healthtribe.co.in",
                "SUPABASE_URL": "https://proj.supabase.co",
            },
            clear=False,
        ):
            expected = f"https://api.healthtribe.co.in/api/v1/media/profile-images/{alias}/abc123.jpg"
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(f"profile-images/{alias}/abc123.jpg", expected_owner_ids=owners),
                expected,
            )
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(f"{alias}/abc123.jpg", expected_owner_ids=owners),
                expected,
            )
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(
                    f"https://proj.supabase.co/storage/v1/object/public/profile-images/{alias}/abc123.jpg",
                    expected_owner_ids=owners,
                ),
                expected,
            )
            self.assertEqual(
                engine_svc.resolve_safe_profile_avatar_url(expected, expected_owner_ids=owners),
                expected,
            )
            self.assertEqual(
                engine_svc.normalize_profile_avatar_storage_key(expected, expected_owner_ids=owners),
                f"profile-images/{alias}/abc123.jpg",
            )

            for bad in (
                f"board-assets/backgrounds/{uid}/bg.jpg",
                f"http://127.0.0.1:8000/api/v1/media/profile-images/{uid}/abc123.jpg",
                f"https://api.healthtribe.co.in/api/v1/board/assets/file/backgrounds/{uid}/bg.jpg",
                f"profile-images/{other}/abc123.jpg",
                "arbitrary-prefix/folder/abc123.jpg",
            ):
                self.assertIsNone(engine_svc.resolve_safe_profile_avatar_url(bad, expected_owner_ids=owners))
            self.assertIsNone(engine_svc.resolve_safe_profile_avatar_url("arbitrary-prefix/folder/abc123.jpg"))

    # 3. Upload, Replacement, Deletion, Signature Check, Uncertain Commit, Concurrency
    def test_03_upload_replace_delete_signature_and_failure_recovery(self) -> None:
        uid = self._create_user("up1")
        app.dependency_overrides[get_current_user] = lambda: uid
        app.dependency_overrides[get_current_user_optional] = lambda: uid

        with TestClient(app) as client:
            # Spoofed MIME rejected
            bad_sig = client.post(
                "/api/user/profile/image",
                files={"file": ("evil.jpg", b"not-a-jpeg-file", "image/jpeg")},
            )
            self.assertEqual(bad_sig.status_code, 400)

            # Upload via /api/user/profile/image stores portable key, returns full URL
            r1 = client.post(
                "/api/user/profile/image",
                files={"file": ("pic.jpg", JPEG_BYTES, "image/jpeg")},
            )
            self.assertEqual(r1.status_code, 200, r1.text)
            url1 = r1.json()["avatar_url"]
            self.assertIn(f"/api/v1/media/profile-images/{uid}/", url1)
            key1 = storage.extract_object_path(url1, "profile-images")
            self.assertIsNotNone(key1)
            self.assertTrue(storage.local_object_path("profile-images", key1).is_file())

            # Served with Cache-Control
            media_resp = client.get(f"/api/v1/media/profile-images/{key1}")
            self.assertEqual(media_resp.status_code, 200)
            self.assertEqual(media_resp.headers.get("cache-control"), "public, max-age=300")

            # DB stores portable relative key
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    cur.execute("SELECT avatar_url FROM public.profiles WHERE id = %s::uuid", (uid,))
                    stored = cur.fetchone()[0]
                    self.assertEqual(stored, f"profile-images/{key1}")
            finally:
                conn.close()

            # Failed DB update before commit cleans up newly uploaded object and preserves key1
            fake_conn = MagicMock()
            fake_cur = MagicMock()
            fake_cur.fetchone.side_effect = RuntimeError("db write failed")
            fake_conn.cursor.return_value.__enter__.return_value = fake_cur
            with patch("routers.users._get_connection", return_value=fake_conn):
                r_fail = client.post(
                    "/api/users/profile/image",
                    files={"file": ("pic2.png", PNG_BYTES, "image/png")},
                )
            self.assertEqual(r_fail.status_code, 500)
            self.assertTrue(storage.local_object_path("profile-images", key1).is_file())
            self.assertEqual(len(list((self.tmp_root / "profile-images" / uid).iterdir())), 1)

            # Uncertain commit outcome: commit() raises -> neither old nor new object deleted
            uncertain_conn = MagicMock()
            uncertain_cur = MagicMock()
            uncertain_cur.fetchone.return_value = (f"profile-images/{key1}",)
            uncertain_conn.cursor.return_value.__enter__.return_value = uncertain_cur
            uncertain_conn.commit.side_effect = RuntimeError("connection lost on commit")
            with patch("routers.users._get_connection", return_value=uncertain_conn):
                r_uncertain = client.post(
                    "/api/users/profile/image",
                    files={"file": ("pic2.png", PNG_BYTES, "image/png")},
                )
            self.assertEqual(r_uncertain.status_code, 500)
            self.assertTrue(storage.local_object_path("profile-images", key1).is_file())
            self.assertEqual(len(list((self.tmp_root / "profile-images" / uid).iterdir())), 2)

            # Successful replacement via /api/users/profile/image deletes old key1 post-commit
            r2 = client.post(
                "/api/users/profile/image",
                files={"file": ("pic2.png", PNG_BYTES, "image/png")},
            )
            self.assertEqual(r2.status_code, 200, r2.text)
            url2 = r2.json()["avatar_url"]
            key2 = storage.extract_object_path(url2, "profile-images")
            self.assertNotEqual(key1, key2)
            self.assertFalse(storage.local_object_path("profile-images", key1).exists())
            self.assertTrue(storage.local_object_path("profile-images", key2).is_file())

            # Delete clears DB and removes file
            d1 = client.delete("/api/users/profile/image")
            self.assertEqual(d1.status_code, 200)
            self.assertFalse(storage.local_object_path("profile-images", key2).exists())
            self.assertIsNone(client.get(f"/api/users/{uid}").json()["avatar_url"])

    def test_04_concurrent_avatar_uploads_preserve_referenced_object(self) -> None:
        uid = self._create_user("conc1")
        app.dependency_overrides[get_current_user] = lambda: uid

        with TestClient(app) as client:
            def _upload(idx: int):
                data = JPEG_BYTES if idx % 2 == 0 else PNG_BYTES
                mime = "image/jpeg" if idx % 2 == 0 else "image/png"
                ext = "jpg" if idx % 2 == 0 else "png"
                return client.post(
                    "/api/user/profile/image",
                    files={"file": (f"c{idx}.{ext}", data, mime)},
                )

            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                responses = list(pool.map(_upload, range(4)))

            for resp in responses:
                self.assertEqual(resp.status_code, 200, resp.text)

            prof = client.get("/api/users/profile").json()
            final_key = storage.extract_object_path(prof["avatar_url"], "profile-images")
            self.assertIsNotNone(final_key)
            self.assertTrue(storage.local_object_path("profile-images", final_key).is_file())

    # 4. Discovery & Profile Parity (MANUAL, AUTOMATIC, HYBRID, Private, Alias, Stories)
    def test_05_discovery_and_profile_parity_across_modes_privacy_and_aliases(self) -> None:
        viewer = self._create_user("viewer", fitness_goal="weight_gain")
        u_photo = self._create_user("photo", fitness_goal="endurance")
        u_no_photo = self._create_user("nophoto", fitness_goal="endurance")
        u_board = self._create_user(
            "board",
            fitness_goal="endurance",
            avatar_url=f"http://127.0.0.1:8000/api/v1/board/assets/file/backgrounds/{uuid.uuid4()}/bg.jpg",
        )
        u_private = self._create_user("priv", fitness_goal="endurance", is_private=True)
        alias = str(uuid.uuid4())
        u_alias = self._create_user(
            "alias",
            fitness_goal="endurance",
            avatar_url=f"profile-images/{alias}/legacy-alias.jpg",
            alias_uuid=alias,
        )
        self._create_story(u_photo)

        # Upload real avatar for u_photo & u_private
        app.dependency_overrides[get_current_user] = lambda: u_photo
        with TestClient(app) as client:
            up_photo = client.post("/api/user/profile/image", files={"file": ("p.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(up_photo.status_code, 200)
            photo_url = up_photo.json()["avatar_url"]

        app.dependency_overrides[get_current_user] = lambda: u_private
        with TestClient(app) as client:
            up_priv = client.post("/api/user/profile/image", files={"file": ("pr.png", PNG_BYTES, "image/png")})
            self.assertEqual(up_priv.status_code, 200)
            priv_url = up_priv.json()["avatar_url"]

        # Create MANUAL, AUTOMATIC, and HYBRID filters
        f_manual = self._create_profile_filter(
            mode="MANUAL",
            rules_json={},
            include_ids=[u_photo, u_no_photo, u_board, u_private, u_alias],
            admin_id=viewer,
        )
        f_auto = self._create_profile_filter(
            mode="AUTOMATIC",
            rules_json={"field": "fitness_goal", "op": "eq", "value": "endurance"},
            admin_id=viewer,
        )
        f_hybrid = self._create_profile_filter(
            mode="HYBRID",
            rules_json={"field": "fitness_goal", "op": "eq", "value": "endurance"},
            include_ids=[u_photo],
            admin_id=viewer,
        )

        app.dependency_overrides[get_current_user] = lambda: viewer
        app.dependency_overrides[get_current_user_optional] = lambda: viewer
        with TestClient(app) as client:
            expected_alias_url = f"http://127.0.0.1:8000/api/v1/media/profile-images/{alias}/legacy-alias.jpg"

            # Profile API parity
            self.assertEqual(client.get(f"/api/users/{u_photo}").json()["avatar_url"], photo_url)
            self.assertIsNone(client.get(f"/api/users/{u_no_photo}").json()["avatar_url"])
            self.assertIsNone(client.get(f"/api/users/{u_board}").json()["avatar_url"])
            self.assertEqual(client.get(f"/api/users/{u_alias}").json()["avatar_url"], expected_alias_url)

            # Discovery parity across MANUAL, AUTOMATIC, HYBRID (stranger cannot see u_private)
            for fid in (f_manual, f_auto, f_hybrid):
                items = client.get(f"/api/discovery/filters/{fid}/content?limit=50").json()["items"]
                by_id = {c["id"]: c for c in items}
                self.assertEqual(by_id[u_photo]["avatar_url"], photo_url)
                self.assertTrue(by_id[u_photo]["has_active_story"])
                self.assertIsNotNone(by_id[u_photo]["latest_story_id"])
                self.assertIsNone(by_id[u_no_photo]["avatar_url"])
                self.assertFalse(by_id[u_no_photo]["has_active_story"])
                self.assertIsNone(by_id[u_board]["avatar_url"])
                self.assertEqual(by_id[u_alias]["avatar_url"], expected_alias_url)
                self.assertNotIn(u_private, by_id)

            # Accept buddy -> u_private becomes visible in Discovery with avatar_url
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute(
                        "INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')",
                        (viewer, u_private),
                    )
            finally:
                conn.close()

            items_after = client.get(f"/api/discovery/filters/{f_manual}/content?limit=50").json()["items"]
            by_id_after = {c["id"]: c for c in items_after}
            self.assertEqual(by_id_after[u_private]["avatar_url"], priv_url)

            # Social list parity (followers/following)
            conn = _get_connection()
            try:
                with conn, conn.cursor() as cur:
                    cur.execute(
                        "INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED'), (%s::uuid, %s::uuid, 'ACCEPTED')",
                        (viewer, u_photo, viewer, u_board),
                    )
            finally:
                conn.close()
            following_items = {
                item["id"]: item
                for item in client.get(f"/api/users/{viewer}/following").json()["following"]
            }
            self.assertEqual(following_items[u_photo]["avatar_url"], photo_url)
            self.assertIsNone(following_items[u_board]["avatar_url"])

    # 5. Mocked S3 Upload, Redirect Serving, & Delete
    def test_06_mocked_s3_upload_presigned_redirect_and_delete(self) -> None:
        uid = self._create_user("s3u")
        app.dependency_overrides[get_current_user] = lambda: uid

        fake_s3 = MagicMock()
        fake_s3.generate_presigned_url.return_value = "https://s3.ap-south-1.amazonaws.com/m-prod/signed"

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
        ), patch.object(storage, "_s3", fake_s3), TestClient(app) as client:
            up = client.post("/api/user/profile/image", files={"file": ("a.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(up.status_code, 200, up.text)
            avatar_url = up.json()["avatar_url"]
            self.assertTrue(avatar_url.startswith(f"https://api.healthtribe.co.in/api/v1/media/profile-images/{uid}/"))
            fake_s3.put_object.assert_called_once()
            self.assertEqual(fake_s3.put_object.call_args.kwargs["Bucket"], "m-prod")

            obj_path = storage.extract_object_path(avatar_url, "profile-images")
            serve = client.get(f"/api/v1/media/profile-images/{obj_path}", follow_redirects=False)
            self.assertEqual(serve.status_code, 307)
            self.assertEqual(serve.headers["location"], "https://s3.ap-south-1.amazonaws.com/m-prod/signed")
            self.assertEqual(serve.headers["cache-control"], "public, max-age=300")
            fake_s3.head_object.assert_called_once()

            dele = client.delete("/api/user/profile/image")
            self.assertEqual(dele.status_code, 200)
            self.assertGreaterEqual(fake_s3.delete_object.call_count, 1)

    def test_07_concurrent_upload_and_delete_preserve_consistency(self) -> None:
        uid = self._create_user("conc_ud")
        app.dependency_overrides[get_current_user] = lambda: uid

        with TestClient(app) as client:
            seed = client.post("/api/user/profile/image", files={"file": ("s.jpg", JPEG_BYTES, "image/jpeg")})
            self.assertEqual(seed.status_code, 200)

            def _op(kind: str):
                if kind == "upload":
                    return client.post("/api/user/profile/image", files={"file": ("n.png", PNG_BYTES, "image/png")})
                return client.delete("/api/user/profile/image")

            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
                resps = list(pool.map(_op, ["upload", "delete"]))

            for resp in resps:
                self.assertEqual(resp.status_code, 200, resp.text)

            prof = client.get("/api/users/profile").json()
            if prof["avatar_url"] is None:
                # Delete won: no referenced object, directory has 0 files
                user_dir = self.tmp_root / "profile-images" / uid
                remaining = list(user_dir.iterdir()) if user_dir.exists() else []
                self.assertEqual(remaining, [])
            else:
                # Upload won: referenced object MUST exist on disk
                final_key = storage.extract_object_path(prof["avatar_url"], "profile-images")
                self.assertIsNotNone(final_key)
                self.assertTrue(storage.local_object_path("profile-images", final_key).is_file())

    def test_08_startup_lifespan_validates_storage_config(self) -> None:
        with patch.dict(os.environ, {"APP_ENV": "production", "LOCAL_STORAGE_ENABLED": "true"}, clear=False):
            with self.assertRaises(RuntimeError):
                with TestClient(app):
                    pass


if __name__ == "__main__":
    unittest.main()
