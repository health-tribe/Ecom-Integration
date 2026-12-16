"""Optional real-PostgreSQL tests for the Story media hardening migration.

Run with HT_TEST_POSTGRES_DSN pointing at an ephemeral local database only.
The suite never falls back to application or staging credentials.
"""

import os
from urllib.parse import urlparse, unquote
from pathlib import Path
from uuid import uuid4

import pytest

DSN = os.getenv("HT_TEST_POSTGRES_DSN")
MIGRATION = Path(__file__).resolve().parents[1] / "migrations/20261019_01_story_media_intents_staging.sql"


@pytest.fixture(scope="module")
def _postgres_schema():
    if not DSN:
        pytest.skip("HT_TEST_POSTGRES_DSN is required for PostgreSQL migration behavior tests")
    import psycopg2

    # Require an explicitly named, disposable database. Never borrow app/staging DSNs.
    db_name = unquote(urlparse(DSN).path.lstrip('/')) if '://' in DSN else ''
    if not db_name.startswith('ht_story_media_test_'):
        pytest.fail('Refusing PostgreSQL test DSN: expected disposable db ht_story_media_test_*')
    connection = psycopg2.connect(DSN, connect_timeout=5)
    actual_db = connection.get_dsn_parameters().get('dbname', '')
    if actual_db != db_name:
        connection.close()
        pytest.fail('Connected PostgreSQL database does not match disposable test DSN')
    connection.autocommit = True
    with connection.cursor() as cursor:
        cursor.execute("SELECT count(*) FROM pg_tables WHERE schemaname='public'")
        if cursor.fetchone()[0] != 0:
            connection.close()
            pytest.fail('Disposable PostgreSQL database must have an empty public schema')
        cursor.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto")
        cursor.execute("CREATE TABLE public.profiles (id UUID PRIMARY KEY)")
        cursor.execute("CREATE TABLE public.stories (id UUID PRIMARY KEY)")
        cursor.execute("""
            CREATE TABLE public.moderation_media_upload_intents (
                id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
                uploader_user_id UUID NOT NULL REFERENCES public.profiles(id),
                request_id UUID, bucket_name TEXT NOT NULL, object_key TEXT NOT NULL,
                purpose TEXT NOT NULL, status TEXT NOT NULL, content_type TEXT NOT NULL,
                expected_byte_size BIGINT, issued_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                expires_at TIMESTAMPTZ NOT NULL, uploaded_at TIMESTAMPTZ,
                attached_at TIMESTAMPTZ, revoked_at TIMESTAMPTZ,
                attached_target_type TEXT, attached_target_id UUID,
                CHECK (status IN ('ISSUED', 'UPLOADED', 'ATTACHED', 'EXPIRED', 'REVOKED'))
            )
        """)
        cursor.execute("CREATE UNIQUE INDEX intent_object_unique ON public.moderation_media_upload_intents (bucket_name, object_key)")
        cursor.execute("CREATE UNIQUE INDEX intent_request_unique ON public.moderation_media_upload_intents (uploader_user_id, request_id)")
        cursor.execute(MIGRATION.read_text())
    try:
        yield connection
    finally:
        connection.close()


@pytest.fixture()
def postgres(_postgres_schema):
    connection = _postgres_schema
    with connection.cursor() as cursor:
        cursor.execute('TRUNCATE public.moderation_legacy_media_attachments, public.moderation_media_upload_intents, public.stories, public.profiles CASCADE')
    yield connection


def test_attached_media_identity_is_immutable(postgres):
    owner, target = uuid4(), uuid4()
    with postgres.cursor() as cursor:
        cursor.execute("INSERT INTO public.profiles (id) VALUES (%s)", (str(owner),))
        cursor.execute("""
            INSERT INTO public.moderation_media_upload_intents
                (uploader_user_id, bucket_name, object_key, purpose, status, content_type,
                 expires_at, attached_at, attached_target_type, attached_target_id)
            VALUES (%s, 'story-assets', 'owner/media.jpg', 'STORY', 'ATTACHED', 'image/jpeg',
                    now() + interval '5 minutes', now(), 'STORY', %s)
        """, (str(owner), str(target)))
        with pytest.raises(Exception, match="attached media identity is immutable"):
            cursor.execute("UPDATE public.moderation_media_upload_intents SET object_key = 'other.jpg'")


def test_lifecycle_allows_forward_transition_and_rejects_expired_attachment(postgres):
    owner, target = uuid4(), uuid4()
    with postgres.cursor() as cursor:
        cursor.execute("INSERT INTO public.profiles (id) VALUES (%s)", (str(owner),))
        cursor.execute("""
            INSERT INTO public.moderation_media_upload_intents
                (uploader_user_id, bucket_name, object_key, purpose, status, content_type, expires_at)
            VALUES (%s, 'story-assets', 'owner/live.jpg', 'STORY', 'ISSUED', 'image/jpeg', now() + interval '5 minutes')
        """, (str(owner),))
        cursor.execute("UPDATE public.moderation_media_upload_intents SET status = 'UPLOADED', uploaded_at = now()")
        cursor.execute("""
            UPDATE public.moderation_media_upload_intents
            SET status = 'ATTACHED', attached_at = now(), attached_target_type = 'STORY', attached_target_id = %s
        """, (str(target),))
        cursor.execute("UPDATE public.moderation_media_upload_intents SET expires_at = now() - interval '1 second'")

        cursor.execute("""
            INSERT INTO public.moderation_media_upload_intents
                (uploader_user_id, bucket_name, object_key, purpose, status, content_type, expires_at)
            VALUES (%s, 'story-assets', 'owner/expired.jpg', 'STORY', 'UPLOADED', 'image/jpeg', now() - interval '1 second')
        """, (str(owner),))
        with pytest.raises(Exception, match="expired upload intent cannot be attached"):
            cursor.execute("""
                UPDATE public.moderation_media_upload_intents
                SET status = 'ATTACHED', attached_at = now(), attached_target_type = 'STORY', attached_target_id = %s
                WHERE object_key = 'owner/expired.jpg'
            """, (str(target),))


def test_object_identity_is_unique_and_attachment_update_rolls_back(postgres):
    owner, target = uuid4(), uuid4()
    with postgres.cursor() as cursor:
        cursor.execute("INSERT INTO public.profiles (id) VALUES (%s)", (str(owner),))
        cursor.execute("""
            INSERT INTO public.moderation_media_upload_intents
                (uploader_user_id, bucket_name, object_key, purpose, status, content_type, expires_at)
            VALUES (%s, 'story-assets', 'owner/unique.jpg', 'STORY', 'UPLOADED', 'image/jpeg', now() + interval '5 minutes')
        """, (str(owner),))
        with pytest.raises(Exception):
            cursor.execute("""
                INSERT INTO public.moderation_media_upload_intents
                    (uploader_user_id, bucket_name, object_key, purpose, status, content_type, expires_at)
                VALUES (%s, 'story-assets', 'owner/unique.jpg', 'STORY', 'ISSUED', 'image/jpeg', now() + interval '5 minutes')
            """, (str(owner),))

    postgres.autocommit = False
    try:
        with postgres.cursor() as cursor:
            cursor.execute("""
                UPDATE public.moderation_media_upload_intents
                SET status = 'ATTACHED', attached_at = now(), attached_target_type = 'STORY', attached_target_id = %s
                WHERE object_key = 'owner/unique.jpg'
            """, (str(target),))
        postgres.rollback()
    finally:
        postgres.autocommit = True
    with postgres.cursor() as cursor:
        cursor.execute("SELECT status, attached_target_id FROM public.moderation_media_upload_intents WHERE object_key = 'owner/unique.jpg'")
        assert cursor.fetchone() == ('UPLOADED', None)


def test_legacy_evidence_survives_story_deletion_and_requires_retention_process(postgres):
    owner, story = uuid4(), uuid4()
    with postgres.cursor() as cursor:
        cursor.execute("INSERT INTO public.profiles (id) VALUES (%s)", (str(owner),))
        cursor.execute("INSERT INTO public.stories (id) VALUES (%s)", (str(story),))
        cursor.execute("""
            INSERT INTO public.moderation_legacy_media_attachments
                (story_id, owner_user_id, bucket_name, object_key, source_reference_fingerprint, recorded_by)
            VALUES (%s, %s, 'story-assets', 'legacy.jpg', repeat('a', 64), 'approved-test-actor')
        """, (str(story), str(owner)))
        cursor.execute("DELETE FROM public.stories WHERE id = %s", (str(story),))
        cursor.execute("SELECT count(*) FROM public.moderation_legacy_media_attachments")
        assert cursor.fetchone()[0] == 1
        with pytest.raises(Exception):
            cursor.execute("UPDATE public.moderation_legacy_media_attachments SET purged_at = now()")
