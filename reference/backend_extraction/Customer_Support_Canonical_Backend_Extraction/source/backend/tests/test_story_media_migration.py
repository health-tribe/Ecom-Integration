from pathlib import Path


MIGRATION = (
    Path(__file__).resolve().parents[1]
    / "migrations/20261019_01_story_media_intents_staging.sql"
)


def test_story_media_migration_reuses_verified_intent_schema_without_duplicates():
    sql = MIGRATION.read_text()
    assert "moderation_media_upload_intents must exist before Story media hardening" in sql
    assert "CREATE TABLE IF NOT EXISTS public.moderation_media_upload_intents" not in sql
    assert "ALTER TABLE public.moderation_media_upload_intents" not in sql
    assert "moderation_media_intents_object_unique" not in sql
    assert "missing unique media-object identity constraint" in sql
    assert "INSERT INTO public.moderation_media_upload_intents" not in sql


def test_story_media_migration_enforces_attachment_and_lifecycle_security():
    sql = MIGRATION.read_text()
    assert "REFERENCES public.profiles(id)" in sql
    assert "(bucket_name, object_key)" in sql
    assert "expired upload intent cannot be attached" in sql
    assert "terminal upload intent status cannot transition" in sql
    assert "attached media identity is immutable" in sql
    for column in (
        "uploader_user_id", "bucket_name", "object_key", "purpose",
        "attached_target_type", "attached_target_id", "attached_at",
    ):
        assert f"NEW.{column} IS DISTINCT FROM OLD.{column}" in sql
    assert "moderation_media_upload_intents does not match the verified staging contract" in sql


def test_legacy_provenance_is_separate_from_upload_intents():
    sql = MIGRATION.read_text()
    assert "CREATE TABLE IF NOT EXISTS public.moderation_legacy_media_attachments" in sql
    assert "retain independently of Story deletion" in sql
    assert "source_reference_fingerprint" in sql
    assert "object_verified_at" in sql
    assert "owner_verified_at" in sql
    assert "REFERENCES public.stories" not in sql
    assert "retention_until" in sql
    assert "deletion_requested_at" in sql
    assert "recorded_by TEXT NOT NULL," in sql
    assert "DEFAULT 'legacy-media-dry-run'" not in sql
    assert "OLD.status <> 'ATTACHED' AND NEW.status = 'ATTACHED'" in sql
