-- 20261218_07_unified_social_identity.sql
-- Additive, idempotent migration for Unified Social Identity & People Discovery.
-- Preserves all existing profiles, handles, buddy edges, follow edges, challenges,
-- stories, and commerce brand records.

BEGIN;

ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS profile_type text NOT NULL DEFAULT 'member',
    ADD COLUMN IF NOT EXISTS is_verified boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS verified_badge_label text,
    ADD COLUMN IF NOT EXISTS bio text;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_profiles_profile_type'
          AND conrelid = 'public.profiles'::regclass
    ) THEN
        ALTER TABLE public.profiles
            ADD CONSTRAINT chk_profiles_profile_type
            CHECK (profile_type IN ('member', 'verified_expert', 'verified_partner', 'brand'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_profiles_full_name_lower
    ON public.profiles (lower(full_name))
    WHERE COALESCE(is_deleted, false) = false
      AND COALESCE(is_deactivated, false) = false;

CREATE INDEX IF NOT EXISTS idx_profiles_public_discovery_filter
    ON public.profiles (is_hidden_from_search, is_private, is_deleted, is_deactivated)
    WHERE COALESCE(is_deleted, false) = false
      AND COALESCE(is_deactivated, false) = false;

-- Backfill verified status on existing expert profiles without altering unrelated users.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.tables
        WHERE table_schema = 'public' AND table_name = 'expert_profiles'
    ) THEN
        UPDATE public.profiles p
        SET profile_type = 'verified_expert',
            is_verified = true,
            verified_badge_label = COALESCE(NULLIF(p.verified_badge_label, ''), 'Verified Expert')
        FROM public.expert_profiles ep
        WHERE ep.id = p.id
          AND (p.is_verified = false OR p.profile_type = 'member');
    END IF;
END $$;

-- Explicit user tagging & mention records for Stories / Run / Trek social posts.
CREATE TABLE IF NOT EXISTS public.story_user_tags (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    story_id uuid NOT NULL REFERENCES public.stories(id) ON DELETE CASCADE,
    owner_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    tagged_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    tag_source text NOT NULL DEFAULT 'post',
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_story_user_tags_source
        CHECK (tag_source IN ('post', 'comment', 'run', 'trek', 'challenge')),
    CONSTRAINT uq_story_user_tags_pair UNIQUE (story_id, tagged_user_id)
);

CREATE INDEX IF NOT EXISTS idx_story_user_tags_story_id
    ON public.story_user_tags (story_id);

CREATE INDEX IF NOT EXISTS idx_story_user_tags_tagged_user_id
    ON public.story_user_tags (tagged_user_id);

COMMIT;
