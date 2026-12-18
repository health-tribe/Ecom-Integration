-- Rollback for 20261218_04_buddy_social_discovery_links.sql
-- Safe additive rollback; does not delete user profiles or public.buddies rows.

ALTER TABLE public.buddy_moderation_reports
    DROP CONSTRAINT IF EXISTS buddy_moderation_reports_context_type_check;
ALTER TABLE public.buddy_moderation_reports
    ADD CONSTRAINT buddy_moderation_reports_context_type_check CHECK (
        context_type IN ('buddy_request', 'ping', 'poke', 'search', 'profile')
    );

DROP TABLE IF EXISTS public.buddy_invite_events;
DROP TABLE IF EXISTS public.buddy_invite_links;
DROP INDEX IF EXISTS public.uq_profiles_username_lower;
