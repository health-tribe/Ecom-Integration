-- 20261218_07_unified_social_identity_down.sql
-- Safe additive rollback for 20261218_07_unified_social_identity.sql.

BEGIN;

DROP INDEX IF EXISTS public.idx_story_user_tags_tagged_user_id;
DROP INDEX IF EXISTS public.idx_story_user_tags_story_id;
DROP TABLE IF EXISTS public.story_user_tags;

DROP INDEX IF EXISTS public.idx_profiles_public_discovery_filter;
DROP INDEX IF EXISTS public.idx_profiles_full_name_lower;

ALTER TABLE public.profiles
    DROP CONSTRAINT IF EXISTS chk_profiles_profile_type;

ALTER TABLE public.profiles
    DROP COLUMN IF EXISTS bio,
    DROP COLUMN IF EXISTS verified_badge_label,
    DROP COLUMN IF EXISTS is_verified,
    DROP COLUMN IF EXISTS profile_type;

COMMIT;
