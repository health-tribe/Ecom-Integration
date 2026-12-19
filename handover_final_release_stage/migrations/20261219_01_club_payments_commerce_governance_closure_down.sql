-- 20261219_01_club_payments_commerce_governance_closure_down.sql
-- Safe rollback for non-production / scratch test databases.

BEGIN;

DROP INDEX IF EXISTS public.uq_rec_taxonomy_single_published;
DROP TABLE IF EXISTS public.recommendation_taxonomy_snapshots;

DROP TABLE IF EXISTS public.club_user_guide_state;
DROP TABLE IF EXISTS public.club_feature_discovery_guides;

ALTER TABLE public.club_redemption_offers
    DROP COLUMN IF EXISTS eligible_brands_json,
    DROP COLUMN IF EXISTS eligible_categories_json;

DROP INDEX IF EXISTS public.idx_club_coin_reservations_expiry;
DROP INDEX IF EXISTS public.idx_club_coin_reservations_checkout_order;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'club_coin_reservations'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%status%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.club_coin_reservations DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.club_coin_reservations
        ADD CONSTRAINT club_coin_reservations_status_check
        CHECK (status IN ('HELD', 'CONFIRMED', 'RELEASED', 'REVERSED'));
END $$;

ALTER TABLE public.club_coin_reservations
    DROP COLUMN IF EXISTS partial_reversals_json,
    DROP COLUMN IF EXISTS refunded_coins,
    DROP COLUMN IF EXISTS refunded_paise,
    DROP COLUMN IF EXISTS reversed_at,
    DROP COLUMN IF EXISTS confirmed_at,
    DROP COLUMN IF EXISTS expires_at,
    DROP COLUMN IF EXISTS seller_id,
    DROP COLUMN IF EXISTS listing_id,
    DROP COLUMN IF EXISTS order_id,
    DROP COLUMN IF EXISTS checkout_id;

DROP TABLE IF EXISTS public.club_payment_webhook_events;
DROP TABLE IF EXISTS public.club_membership_payment_intents;

ALTER TABLE public.club_membership_tiers
    DROP COLUMN IF EXISTS downgrade_rules_json,
    DROP COLUMN IF EXISTS plan_options_json;

COMMIT;
