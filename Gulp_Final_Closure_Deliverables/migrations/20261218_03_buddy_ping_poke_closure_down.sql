-- Reversible Down Migration for Buddy, Ping & Poke Closure

DROP TABLE IF EXISTS public.buddy_ping_poke_policies CASCADE;
DROP TABLE IF EXISTS public.buddy_social_audit_events CASCADE;
DROP TABLE IF EXISTS public.buddy_moderation_reports CASCADE;
DROP TABLE IF EXISTS public.poke_nudges CASCADE;
DROP TABLE IF EXISTS public.ping_invitations CASCADE;
DROP TABLE IF EXISTS public.buddy_habit_sharing_requests CASCADE;
DROP TABLE IF EXISTS public.buddy_consent_preferences CASCADE;

DROP INDEX IF EXISTS public.idx_buddies_expires_at;
DROP INDEX IF EXISTS public.uq_buddies_idempotency;
DROP INDEX IF EXISTS public.uq_buddies_active_unordered_pair;

ALTER TABLE public.buddies DROP CONSTRAINT IF EXISTS buddies_no_self;
ALTER TABLE public.buddies DROP CONSTRAINT IF EXISTS buddies_status_check;
ALTER TABLE public.buddies
    ADD CONSTRAINT buddies_status_check CHECK (
        status IN ('PENDING', 'ACCEPTED', 'DECLINED', 'REMOVED')
    );

ALTER TABLE public.buddies
    DROP COLUMN IF EXISTS idempotency_key,
    DROP COLUMN IF EXISTS request_note,
    DROP COLUMN IF EXISTS expires_at,
    DROP COLUMN IF EXISTS responded_by,
    DROP COLUMN IF EXISTS responded_at,
    DROP COLUMN IF EXISTS updated_at;
