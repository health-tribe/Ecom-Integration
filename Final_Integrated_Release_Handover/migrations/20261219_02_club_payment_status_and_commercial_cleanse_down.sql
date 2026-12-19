-- 20261219_02_club_payment_status_and_commercial_cleanse_down.sql
-- Safe rollback of extended payment statuses (never re-seeds unapproved pricing defaults).

BEGIN;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    UPDATE public.club_membership_payment_intents
       SET status = CASE WHEN status = 'PENDING_CAPTURE' THEN 'PENDING' WHEN status = 'PARTIALLY_REFUNDED' THEN 'CAPTURED' ELSE status END;

    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'club_membership_payment_intents'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%status%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.club_membership_payment_intents DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.club_membership_payment_intents
        ADD CONSTRAINT club_membership_payment_intents_status_check
        CHECK (status IN ('PENDING', 'FAILED', 'CAPTURED', 'EXPIRED', 'CANCELLED', 'REFUNDED'));
END $$;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'club_membership_events'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%event_type%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.club_membership_events DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.club_membership_events
        ADD CONSTRAINT club_membership_events_event_type_check
        CHECK (event_type IN (
            'ACTIVATED', 'UPGRADED', 'DOWNGRADED', 'RENEWED', 'GRACE_ENTERED',
            'CANCELLED', 'EXPIRED', 'REVOKED', 'PAYMENT_INTENT_CREATED',
            'PAYMENT_VERIFIED', 'PAYMENT_FAILED', 'PAYMENT_EXPIRED',
            'PAYMENT_REFUNDED', 'INVITATION_REDEEMED'
        ));
END $$;

COMMIT;
