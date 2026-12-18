-- Migration: 20261218_04_buddy_social_discovery_links.sql
-- Purpose: Authoritative public handle uniqueness, Buddy shareable invite links,
--          privacy-safe acquisition funnel events, and extended Admin configuration.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Authoritative Unique Public User ID / Handle on public.profiles
-- ---------------------------------------------------------------------------
-- Assign deterministic public handles (`ht_<8-hex>`) to legacy rows missing a username,
-- and disambiguate any pre-existing case-insensitive duplicates safely before indexing.
DO $$
DECLARE
    dup_rec RECORD;
BEGIN
    UPDATE public.profiles
    SET username = 'ht_' || substr(replace(id::text, '-', ''), 1, 8)
    WHERE username IS NULL OR btrim(username) = '';

    UPDATE public.profiles
    SET username = lower(regexp_replace(btrim(username), '[^a-zA-Z0-9_]', '_', 'g'))
    WHERE username IS NOT NULL;

    FOR dup_rec IN
        SELECT id
        FROM (
            SELECT
                id,
                ROW_NUMBER() OVER (PARTITION BY lower(username) ORDER BY created_at ASC, id ASC) AS rn
            FROM public.profiles
            WHERE username IS NOT NULL AND btrim(username) <> ''
        ) ranked
        WHERE ranked.rn > 1
    LOOP
        UPDATE public.profiles
        SET username = 'ht_' || substr(replace(id::text, '-', ''), 1, 8)
        WHERE id = dup_rec.id;
    END LOOP;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_profiles_username_lower
    ON public.profiles (lower(username))
    WHERE username IS NOT NULL AND btrim(username) <> '';

-- ---------------------------------------------------------------------------
-- 2. Shareable Personal Buddy Invitation Links (`https://healthtribe.co.in/invite/buddy/{token}`)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buddy_invite_links (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    inviter_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    opaque_token text NOT NULL CHECK (
        char_length(opaque_token) >= 16
        AND char_length(opaque_token) <= 96
        AND opaque_token ~ '^[A-Za-z0-9_-]+$'
    ),
    token_hash text NOT NULL UNIQUE,
    status text NOT NULL DEFAULT 'ACTIVE' CHECK (
        status IN ('ACTIVE', 'REVOKED', 'EXPIRED')
    ),
    max_uses integer NULL CHECK (max_uses IS NULL OR max_uses >= 1),
    use_count integer NOT NULL DEFAULT 0 CHECK (use_count >= 0),
    expires_at timestamptz NULL,
    revoked_at timestamptz NULL,
    last_used_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_buddy_invite_links_inviter
    ON public.buddy_invite_links (inviter_user_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_buddy_invite_links_expires
    ON public.buddy_invite_links (expires_at)
    WHERE status = 'ACTIVE' AND expires_at IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3. Privacy-Safe Acquisition & Invitation Funnel Analytics
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buddy_invite_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    invite_link_id uuid NULL REFERENCES public.buddy_invite_links(id) ON DELETE SET NULL,
    inviter_user_id uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    actor_user_id uuid NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    event_type text NOT NULL CHECK (
        event_type IN (
            'LINK_GENERATED',
            'LINK_OPENED',
            'DOWNLOAD_CTA_CLICKED',
            'SIGNUP_ATTRIBUTED',
            'BUDDY_REQUEST_CREATED',
            'BUDDY_REQUEST_ACCEPTED'
        )
    ),
    platform text NOT NULL DEFAULT 'web' CHECK (
        platform IN ('ios', 'android', 'web', 'unknown')
    ),
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_buddy_invite_events_type_time
    ON public.buddy_invite_events (event_type, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_buddy_invite_events_link
    ON public.buddy_invite_events (invite_link_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Allow `'invite_link'` in Moderation Report Contexts cleanly
-- ---------------------------------------------------------------------------
ALTER TABLE public.buddy_moderation_reports
    DROP CONSTRAINT IF EXISTS buddy_moderation_reports_context_type_check;
ALTER TABLE public.buddy_moderation_reports
    ADD CONSTRAINT buddy_moderation_reports_context_type_check CHECK (
        context_type IN ('buddy_request', 'ping', 'poke', 'search', 'profile', 'invite_link')
    );

-- ---------------------------------------------------------------------------
-- 5. Extend Published Policy Config Defaults Additively
-- ---------------------------------------------------------------------------
UPDATE public.buddy_ping_poke_policies
SET
    buddy_config = jsonb_strip_nulls(
        coalesce(buddy_config, '{}'::jsonb) ||
        '{
            "invite_links_enabled": true,
            "invite_link_expiry_hours": 168,
            "invite_link_max_uses": 50,
            "daily_invite_link_limit": 20,
            "invitation_message_template": "Join me on Health Tribe! Let''s build healthier habits together. Connect with me as a Buddy.",
            "primary_invite_domain": "https://healthtribe.co.in",
            "ios_download_url": "https://apps.apple.com/in/app/health-tribe",
            "android_download_url": "https://play.google.com/store/apps/details?id=com.healthtribe.app",
            "fallback_download_url": "https://healthtribe.co.in/download",
            "deferred_deep_link_supported": false
        }'::jsonb
    ),
    feature_flags = jsonb_strip_nulls(
        coalesce(feature_flags, '{}'::jsonb) ||
        '{
            "invite_links_enabled": true,
            "discovery_enabled": true,
            "rewards_enabled": false
        }'::jsonb
    ),
    updated_at = now()
WHERE policy_code = 'buddy_ping_poke_v1';
