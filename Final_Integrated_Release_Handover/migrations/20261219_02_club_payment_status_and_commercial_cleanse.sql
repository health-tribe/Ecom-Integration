-- 20261219_02_club_payment_status_and_commercial_cleanse.sql
-- 1) Remove unapproved default commercial pricing (49900 / 129900 / 99900) so paid plans
--    remain unavailable until explicitly approved & published by Admin Maker-Checker.
-- 2) Extend payment intent/event status constraints for PENDING_CAPTURE & PARTIALLY_REFUNDED.

BEGIN;

DO $$
DECLARE
    con_name TEXT;
BEGIN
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
        CHECK (status IN ('PENDING', 'PENDING_CAPTURE', 'FAILED', 'CAPTURED', 'EXPIRED', 'CANCELLED', 'PARTIALLY_REFUNDED', 'REFUNDED'));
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
            'PAYMENT_PENDING_CAPTURE', 'PAYMENT_VERIFIED', 'PAYMENT_FAILED',
            'PAYMENT_EXPIRED', 'PAYMENT_PARTIAL_REFUND', 'PAYMENT_REFUNDED',
            'INVITATION_REDEEMED'
        ));
END $$;

-- Reset any unapproved seeded pricing on Premium / Black back to 0 / [] so unapproved plans cannot be purchased.
UPDATE public.club_membership_tiers
   SET price_paise = 0,
       plan_options_json = '[]'::jsonb,
       updated_at = now()
 WHERE (tier_code = 'premium' AND price_paise = 49900)
    OR (tier_code = 'black' AND price_paise = 99900);

UPDATE public.club_ecosystem_snapshots
   SET payload_json = jsonb_set(
       payload_json,
       '{tiers}',
       COALESCE((
           SELECT jsonb_agg(
               CASE
                   WHEN (elem->>'tier_code' = 'premium' AND COALESCE((elem->>'price_paise')::bigint, 0) = 49900)
                     OR (elem->>'tier_code' = 'black' AND COALESCE((elem->>'price_paise')::bigint, 0) = 99900)
                   THEN jsonb_set(jsonb_set(elem, '{price_paise}', '0'::jsonb), '{plan_options_json}', '[]'::jsonb)
                   ELSE elem
               END
           )
           FROM jsonb_array_elements(COALESCE(payload_json->'tiers', '[]'::jsonb)) elem
       ), '[]'::jsonb)
   )
 WHERE status IN ('PUBLISHED', 'DRAFT', 'IN_REVIEW', 'APPROVED', 'SCHEDULED')
   AND EXISTS (
       SELECT 1
       FROM jsonb_array_elements(COALESCE(payload_json->'tiers', '[]'::jsonb)) elem
       WHERE (elem->>'tier_code' = 'premium' AND COALESCE((elem->>'price_paise')::bigint, 0) = 49900)
          OR (elem->>'tier_code' = 'black' AND COALESCE((elem->>'price_paise')::bigint, 0) = 99900)
   );

COMMIT;
