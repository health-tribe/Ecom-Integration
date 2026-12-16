-- Staging-only P0 Story media hardening.
-- The existing AWS staging moderation_media_upload_intents contract owns its
-- columns, checks, and unique keys; this migration never recreates them.

DO $$
DECLARE
    required_columns TEXT[] := ARRAY[
        'id', 'uploader_user_id', 'request_id', 'bucket_name', 'object_key',
        'purpose', 'status', 'content_type', 'expected_byte_size', 'issued_at',
        'expires_at', 'uploaded_at', 'attached_at', 'revoked_at',
        'attached_target_type', 'attached_target_id'
    ];
BEGIN
    IF to_regclass('public.moderation_media_upload_intents') IS NULL THEN
        RAISE EXCEPTION 'moderation_media_upload_intents must exist before Story media hardening';
    END IF;
    IF EXISTS (
        SELECT 1 FROM unnest(required_columns) AS required(column_name)
        WHERE NOT EXISTS (
            SELECT 1 FROM information_schema.columns c
            WHERE c.table_schema = 'public'
              AND c.table_name = 'moderation_media_upload_intents'
              AND c.column_name = required.column_name
        )
    ) THEN
        RAISE EXCEPTION 'moderation_media_upload_intents does not match the verified staging contract';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_index i
        WHERE i.indrelid = 'public.moderation_media_upload_intents'::regclass
          AND i.indisunique
          AND pg_get_indexdef(i.indexrelid) LIKE '%(bucket_name, object_key)%'
    ) THEN
        RAISE EXCEPTION 'missing unique media-object identity constraint';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_index i
        WHERE i.indrelid = 'public.moderation_media_upload_intents'::regclass
          AND i.indisunique
          AND pg_get_indexdef(i.indexrelid) LIKE '%(uploader_user_id, request_id)%'
    ) THEN
        RAISE EXCEPTION 'missing unique uploader request-id constraint';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.ht_moderation_media_intent_transition()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.status IN ('ATTACHED', 'EXPIRED', 'REVOKED') AND NEW.status <> OLD.status THEN
            RAISE EXCEPTION 'terminal upload intent status cannot transition';
        END IF;
        IF OLD.status = 'ISSUED' AND NEW.status NOT IN ('ISSUED', 'UPLOADED', 'EXPIRED', 'REVOKED') THEN
            RAISE EXCEPTION 'invalid upload intent transition from ISSUED';
        END IF;
        IF OLD.status = 'UPLOADED' AND NEW.status NOT IN ('UPLOADED', 'ATTACHED', 'EXPIRED', 'REVOKED') THEN
            RAISE EXCEPTION 'invalid upload intent transition from UPLOADED';
        END IF;
        IF OLD.status = 'ATTACHED' AND (
            NEW.uploader_user_id IS DISTINCT FROM OLD.uploader_user_id OR
            NEW.bucket_name IS DISTINCT FROM OLD.bucket_name OR
            NEW.object_key IS DISTINCT FROM OLD.object_key OR
            NEW.purpose IS DISTINCT FROM OLD.purpose OR
            NEW.attached_target_type IS DISTINCT FROM OLD.attached_target_type OR
            NEW.attached_target_id IS DISTINCT FROM OLD.attached_target_id OR
            NEW.attached_at IS DISTINCT FROM OLD.attached_at
        ) THEN
            RAISE EXCEPTION 'attached media identity is immutable';
        END IF;
    END IF;
    IF OLD.status <> 'ATTACHED' AND NEW.status = 'ATTACHED' AND NEW.expires_at <= now() THEN
        RAISE EXCEPTION 'expired upload intent cannot be attached';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ht_story_media_intent_transition
    ON public.moderation_media_upload_intents;
CREATE TRIGGER trg_ht_story_media_intent_transition
    BEFORE UPDATE ON public.moderation_media_upload_intents
    FOR EACH ROW EXECUTE FUNCTION public.ht_moderation_media_intent_transition();

-- Historical Story media is independent moderation evidence. There is no FK
-- with ON DELETE CASCADE: deleting a Story must never delete this record.
CREATE TABLE IF NOT EXISTS public.moderation_legacy_media_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    content_type TEXT NOT NULL DEFAULT 'STORY' CHECK (content_type = 'STORY'),
    story_id UUID NOT NULL,
    owner_user_id UUID NOT NULL REFERENCES public.profiles(id),
    bucket_name TEXT NOT NULL,
    object_key TEXT NOT NULL,
    source_reference_fingerprint TEXT NOT NULL,
    object_verified_at TIMESTAMPTZ,
    owner_verified_at TIMESTAMPTZ,
    verification_note TEXT,
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    recorded_by TEXT NOT NULL,
    retention_policy_code TEXT,
    retention_until TIMESTAMPTZ,
    deletion_requested_at TIMESTAMPTZ,
    deletion_reason TEXT,
    purged_at TIMESTAMPTZ,
    CONSTRAINT moderation_legacy_media_attachment_object_check
        CHECK (length(trim(bucket_name)) > 0 AND length(trim(object_key)) > 0),
    CONSTRAINT moderation_legacy_media_attachment_provenance_check
        CHECK (length(trim(source_reference_fingerprint)) = 64),
    CONSTRAINT moderation_legacy_media_attachment_retention_check
        CHECK (
            (deletion_requested_at IS NULL AND deletion_reason IS NULL AND purged_at IS NULL
             AND retention_policy_code IS NULL AND retention_until IS NULL)
            OR
            (deletion_requested_at IS NOT NULL AND length(trim(deletion_reason)) > 0 AND (
                purged_at IS NULL
                OR (retention_policy_code IS NOT NULL AND retention_until IS NOT NULL
                    AND purged_at >= retention_until)
             ))
        )
);

CREATE UNIQUE INDEX IF NOT EXISTS moderation_legacy_media_story_object_unique
    ON public.moderation_legacy_media_attachments (story_id, bucket_name, object_key);
CREATE UNIQUE INDEX IF NOT EXISTS moderation_legacy_media_object_unique
    ON public.moderation_legacy_media_attachments (bucket_name, object_key);
CREATE INDEX IF NOT EXISTS moderation_legacy_media_story_idx
    ON public.moderation_legacy_media_attachments (story_id);

COMMENT ON TABLE public.moderation_legacy_media_attachments IS
    'Verified historical Story-media evidence. Never synthesize upload intents; retain independently of Story deletion.';
