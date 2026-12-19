-- 20261219_04_p0_rc3_refund_fencing_and_provenance_hardening.sql
-- Additive hardening closure for RC3 independent review items P0-RC3-01..P0-RC3-05:
--   1) Attempt fencing, lease expiration, provider status fidelity, and provider idempotency keys
--      on commerce_late_capture_refunds (distinguishing PROVIDER_PENDING vs REFUNDED vs FAILED vs MANUAL_REVIEW).
--   2) Immutable append-only audit trail table (commerce_late_capture_refund_events) with UPDATE/DELETE block.
--   3) Commercial plan digest correlation, DB-level approved/published snapshot payload_json immutability,
--      and recovery quarantine/idempotent batch tracking for legacy 02 recovery.

BEGIN;

-- 1. Harden commerce_late_capture_refunds status check & fencing/provider state columns
DO $$
DECLARE
    con_name TEXT;
BEGIN
    ALTER TABLE public.commerce_late_capture_refunds
        DROP CONSTRAINT IF EXISTS commerce_late_capture_refunds_status_check;
    FOR con_name IN
        SELECT c.conname
          FROM pg_constraint c
          JOIN pg_class t ON t.oid = c.conrelid
          JOIN pg_namespace n ON n.oid = t.relnamespace
         WHERE n.nspname = 'public'
           AND t.relname = 'commerce_late_capture_refunds'
           AND c.contype = 'c'
           AND pg_get_constraintdef(c.oid) ~ '\mstatus\M'
    LOOP
        EXECUTE format('ALTER TABLE public.commerce_late_capture_refunds DROP CONSTRAINT IF EXISTS %I', con_name);
    END LOOP;
    ALTER TABLE public.commerce_late_capture_refunds
        ADD CONSTRAINT commerce_late_capture_refunds_status_check
        CHECK (status IN ('PENDING', 'PROCESSING', 'PROVIDER_PENDING', 'REFUNDED', 'FAILED', 'MANUAL_REVIEW'));
END $$;

ALTER TABLE public.commerce_late_capture_refunds
    ADD COLUMN IF NOT EXISTS attempt_token UUID,
    ADD COLUMN IF NOT EXISTS lease_expires_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS provider_status TEXT
        CHECK (provider_status IS NULL OR provider_status IN ('pending', 'processed', 'failed', 'unknown')),
    ADD COLUMN IF NOT EXISTS provider_idempotency_key TEXT,
    ADD COLUMN IF NOT EXISTS ambiguous_reason TEXT;

UPDATE public.commerce_late_capture_refunds
   SET provider_status = 'processed'
 WHERE status = 'REFUNDED' AND provider_status IS NULL;

-- 2. Immutable append-only audit trail for every late-capture refund state transition & admin action
CREATE TABLE IF NOT EXISTS public.commerce_late_capture_refund_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    refund_id UUID NOT NULL REFERENCES public.commerce_late_capture_refunds(id) ON DELETE RESTRICT,
    event_type TEXT NOT NULL,
    attempt_token UUID,
    actor_type TEXT NOT NULL CHECK (actor_type IN ('SYSTEM', 'WEBHOOK', 'ADMIN')),
    actor_user_id UUID,
    approval_actor_id UUID,
    reason TEXT,
    before_status TEXT,
    after_status TEXT,
    before_provider_status TEXT,
    after_provider_status TEXT,
    gateway_refund_id TEXT,
    metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_commerce_lcr_events_refund_created
    ON public.commerce_late_capture_refund_events (refund_id, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS idx_commerce_lcr_events_admin_attempt_token
    ON public.commerce_late_capture_refund_events (refund_id, attempt_token)
    WHERE attempt_token IS NOT NULL AND event_type = 'ADMIN_RETRY_REQUESTED';

CREATE OR REPLACE FUNCTION public.fn_commerce_lcr_events_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE'
       AND current_database() LIKE '%_test'
       AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'commerce_late_capture_refund_events is immutable and append-only';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_commerce_lcr_events_immutable ON public.commerce_late_capture_refund_events;
CREATE TRIGGER trg_commerce_lcr_events_immutable
    BEFORE UPDATE OR DELETE ON public.commerce_late_capture_refund_events
    FOR EACH ROW EXECUTE FUNCTION public.fn_commerce_lcr_events_immutable();

-- 3. Tier commercial plan digest + snapshot payload immutability guard
ALTER TABLE public.club_membership_tiers
    ADD COLUMN IF NOT EXISTS commercial_plan_digest TEXT;

ALTER TABLE public.club_ecosystem_snapshots
    ADD COLUMN IF NOT EXISTS payload_sha256 TEXT;

UPDATE public.club_ecosystem_snapshots
   SET payload_sha256 = encode(sha256(convert_to(payload_json::text, 'UTF8')), 'hex')
 WHERE payload_sha256 IS NULL;

CREATE OR REPLACE FUNCTION public.fn_club_snapshots_immutable_payload()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.status IN ('APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED')
       AND NEW.payload_json IS DISTINCT FROM OLD.payload_json THEN
        RAISE EXCEPTION 'Approved/published club_ecosystem_snapshots payload_json is immutable (version %)', OLD.version_number;
    END IF;
    IF NEW.status IN ('APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED')
       AND (NEW.payload_sha256 IS NULL OR NEW.payload_json IS DISTINCT FROM OLD.payload_json) THEN
        NEW.payload_sha256 := encode(sha256(convert_to(NEW.payload_json::text, 'UTF8')), 'hex');
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_club_snapshots_immutable_payload ON public.club_ecosystem_snapshots;
CREATE TRIGGER trg_club_snapshots_immutable_payload
    BEFORE UPDATE ON public.club_ecosystem_snapshots
    FOR EACH ROW EXECUTE FUNCTION public.fn_club_snapshots_immutable_payload();

-- 4. Recovery quarantine & idempotent batch ledger for legacy 20261219_02 recovery
CREATE TABLE IF NOT EXISTS public.club_commercial_recovery_quarantine (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recovery_run_key TEXT NOT NULL,
    tier_code TEXT NOT NULL,
    disposition TEXT NOT NULL CHECK (
        disposition IN (
            'ELIGIBLE_DRY_RUN',
            'RESTORED',
            'QUARANTINED_AMBIGUOUS',
            'SKIPPED_INTENTIONALLY_FREE_OR_REVOKED',
            'SKIPPED_MODIFIED_AFTER_02',
            'SKIPPED_MISSING_BACKUP'
        )
    ),
    reason TEXT NOT NULL,
    candidate_snapshot_version INTEGER,
    candidate_event_id UUID,
    candidate_plan_digest TEXT,
    current_state_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    proposed_state_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (recovery_run_key, tier_code)
);

COMMIT;
