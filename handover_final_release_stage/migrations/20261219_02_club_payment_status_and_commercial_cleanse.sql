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

-- Provenance-safe strip of unapproved seeded defaults (49900 / 129900 / 99900) ONLY when
-- updated_by IS NULL AND no approved snapshot authorized that tier/price.
-- Never mutates historical/published club_ecosystem_snapshots rows, never crashes on scalar JSON elements,
-- and never erases legitimately admin-configured or Maker-Checker approved commercial plans.
UPDATE public.club_membership_tiers t
   SET price_paise = CASE WHEN t.price_paise IN (49900, 129900, 99900) THEN 0 ELSE t.price_paise END,
       plan_options_json = CASE
           WHEN jsonb_typeof(t.plan_options_json) = 'array' THEN COALESCE((
               SELECT jsonb_agg(opt)
                 FROM jsonb_array_elements(t.plan_options_json) opt
                WHERE jsonb_typeof(opt) = 'object'
                  AND UPPER(COALESCE(opt->>'status', '')) = 'APPROVED'
                  AND LOWER(COALESCE(opt->>'is_published', '')) = 'true'
                  AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (opt->>'price_paise')::bigint > 0
           ), '[]'::jsonb)
           ELSE '[]'::jsonb
       END,
       updated_at = now()
 WHERE t.updated_by IS NULL
   AND NOT EXISTS (
       SELECT 1
         FROM public.club_ecosystem_snapshots s,
              jsonb_array_elements(
                  CASE
                      WHEN jsonb_typeof(s.payload_json->'tiers') = 'array' THEN s.payload_json->'tiers'
                      ELSE '[]'::jsonb
                  END
              ) elem
        WHERE s.approved_by IS NOT NULL
          AND jsonb_typeof(elem) = 'object'
          AND LOWER(COALESCE(elem->>'tier_code', '')) = LOWER(t.tier_code)
          AND (
              (COALESCE(elem->>'price_paise', '') ~ '^[0-9]{1,12}$' AND (elem->>'price_paise')::bigint > 0)
              OR (
                  jsonb_typeof(elem->'plan_options_json') = 'array'
                  AND EXISTS (
                      SELECT 1
                        FROM jsonb_array_elements(elem->'plan_options_json') po
                       WHERE jsonb_typeof(po) = 'object'
                         AND UPPER(COALESCE(po->>'status', '')) = 'APPROVED'
                         AND LOWER(COALESCE(po->>'is_published', '')) = 'true'
                         AND COALESCE(po->>'price_paise', '') ~ '^[0-9]{1,12}$'
                         AND (po->>'price_paise')::bigint > 0
                  )
              )
          )
   )
   AND (
       t.price_paise IN (49900, 129900, 99900)
       OR (
           jsonb_typeof(t.plan_options_json) = 'array'
           AND EXISTS (
               SELECT 1
                 FROM jsonb_array_elements(t.plan_options_json) opt
                WHERE jsonb_typeof(opt) = 'object'
                  AND COALESCE(opt->>'price_paise', '') ~ '^[0-9]{1,12}$'
                  AND (opt->>'price_paise')::bigint IN (49900, 129900, 99900)
                  AND UPPER(COALESCE(opt->>'status', '')) <> 'APPROVED'
           )
       )
   );

COMMIT;
