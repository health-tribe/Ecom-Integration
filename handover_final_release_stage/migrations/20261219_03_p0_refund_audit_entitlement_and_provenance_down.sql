-- 20261219_03_p0_refund_audit_entitlement_and_provenance_down.sql
-- ISOLATED SCRATCH / TEST DATABASE ROLLBACK ONLY.
-- NEVER run destructive rollback scripts against production/live databases.

BEGIN;

ALTER TABLE public.club_user_memberships
    DROP COLUMN IF EXISTS last_reconstructed_at,
    DROP COLUMN IF EXISTS entitlement_source_intent_id;

ALTER TABLE public.club_membership_payment_intents
    DROP COLUMN IF EXISTS entitlement_reconciled_at,
    DROP COLUMN IF EXISTS conflicting_payment_id,
    DROP COLUMN IF EXISTS gateway_status,
    DROP COLUMN IF EXISTS refunded_paise;

ALTER TABLE public.club_membership_tiers
    DROP COLUMN IF EXISTS commercial_provenance,
    DROP COLUMN IF EXISTS commercial_approval_details_json,
    DROP COLUMN IF EXISTS commercial_approved_event_id,
    DROP COLUMN IF EXISTS commercial_approved_snapshot_version,
    DROP COLUMN IF EXISTS commercial_approved_at,
    DROP COLUMN IF EXISTS commercial_approved_by,
    DROP COLUMN IF EXISTS commercial_approved;

DROP TABLE IF EXISTS public.commerce_late_capture_refunds;

COMMIT;
