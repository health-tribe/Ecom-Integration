-- 20261219_04_p0_rc3_refund_fencing_and_provenance_hardening_down.sql
-- ISOLATED SCRATCH / TEST DATABASE ROLLBACK ONLY.
-- NEVER execute destructive rollback scripts on production databases.

BEGIN;

DROP TABLE IF EXISTS public.club_commercial_recovery_quarantine;

DROP TRIGGER IF EXISTS trg_club_snapshots_immutable_payload ON public.club_ecosystem_snapshots;
DROP FUNCTION IF EXISTS public.fn_club_snapshots_immutable_payload();

ALTER TABLE public.club_ecosystem_snapshots
    DROP COLUMN IF EXISTS payload_sha256;

ALTER TABLE public.club_membership_tiers
    DROP COLUMN IF EXISTS commercial_plan_digest;

DROP TRIGGER IF EXISTS trg_commerce_lcr_events_immutable ON public.commerce_late_capture_refund_events;
DROP FUNCTION IF EXISTS public.fn_commerce_lcr_events_immutable();

DROP TABLE IF EXISTS public.commerce_late_capture_refund_events;

ALTER TABLE public.commerce_late_capture_refunds
    DROP COLUMN IF EXISTS ambiguous_reason,
    DROP COLUMN IF EXISTS provider_idempotency_key,
    DROP COLUMN IF EXISTS provider_status,
    DROP COLUMN IF EXISTS lease_expires_at,
    DROP COLUMN IF EXISTS attempt_token;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'commerce_late_capture_refunds'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%status%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.commerce_late_capture_refunds DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.commerce_late_capture_refunds
        ADD CONSTRAINT commerce_late_capture_refunds_status_check
        CHECK (status IN ('PENDING', 'PROCESSING', 'REFUNDED', 'FAILED', 'MANUAL_REVIEW'));
END $$;

COMMIT;
