-- 20261219_05_rc4_recovery_and_provenance_immutability.sql
-- RC4-01 Additive Closure:
--   1) Create public.club_commercial_recovery_manifests binding recovery apply to an explicitly
--      approved, non-empty allowlist & deterministic SHA-256 manifest digest, recording
--      before/after state for audited rollback and concurrency safety.
--   2) Strengthen club_ecosystem_snapshots immutability trigger so APPROVED/SCHEDULED/PUBLISHED/SUPERSEDED
--      rows cannot change payload_json, payload_sha256, approved_by, approved_at, version_number,
--      cannot revert backward to DRAFT/PENDING/REJECTED, and cannot be deleted outside test cleanup.
--   3) Revoke mutating privileges from PUBLIC/anon/authenticated on sensitive audit & manifest tables.

BEGIN;

CREATE TABLE IF NOT EXISTS public.club_commercial_recovery_manifests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recovery_run_key TEXT NOT NULL UNIQUE,
    manifest_sha256 TEXT NOT NULL CHECK (char_length(btrim(manifest_sha256)) = 64),
    allowlist_tiers_json JSONB NOT NULL CHECK (
        jsonb_typeof(allowlist_tiers_json) = 'array'
        AND jsonb_array_length(allowlist_tiers_json) > 0
    ),
    approved_by UUID NOT NULL,
    approved_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    approval_reason TEXT NOT NULL CHECK (char_length(btrim(approval_reason)) >= 8),
    exact_provenance_exception BOOLEAN NOT NULL DEFAULT false,
    exception_reason TEXT,
    status TEXT NOT NULL DEFAULT 'APPROVED' CHECK (status IN ('APPROVED', 'APPLIED', 'ROLLED_BACK')),
    applied_count INTEGER NOT NULL DEFAULT 0,
    before_state_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    after_state_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    applied_at TIMESTAMPTZ,
    rolled_back_at TIMESTAMPTZ,
    rolled_back_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_club_recovery_exception_reason CHECK (
        NOT exact_provenance_exception
        OR char_length(btrim(COALESCE(exception_reason, ''))) >= 10
    )
);

CREATE OR REPLACE FUNCTION public.fn_club_recovery_manifests_guard()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF current_database() LIKE '%_test'
           AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
            RETURN OLD;
        END IF;
        RAISE EXCEPTION 'club_commercial_recovery_manifests rows cannot be deleted';
    END IF;

    IF OLD.status = 'ROLLED_BACK' THEN
        RAISE EXCEPTION 'ROLLED_BACK recovery manifest "%" is immutable', OLD.recovery_run_key;
    END IF;

    IF OLD.status = 'APPLIED' THEN
        IF NEW.status NOT IN ('APPLIED', 'ROLLED_BACK') THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" cannot transition to %', OLD.recovery_run_key, NEW.status;
        END IF;
        IF NEW.manifest_sha256 IS DISTINCT FROM OLD.manifest_sha256
           OR NEW.allowlist_tiers_json IS DISTINCT FROM OLD.allowlist_tiers_json
           OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
           OR NEW.before_state_json IS DISTINCT FROM OLD.before_state_json THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" core provenance is immutable', OLD.recovery_run_key;
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_club_recovery_manifests_guard ON public.club_commercial_recovery_manifests;
CREATE TRIGGER trg_club_recovery_manifests_guard
    BEFORE UPDATE OR DELETE ON public.club_commercial_recovery_manifests
    FOR EACH ROW EXECUTE FUNCTION public.fn_club_recovery_manifests_guard();

-- Strengthen snapshot immutability: block payload_sha256 tampering, approved_by/at tampering,
-- backward status transitions (APPROVED/PUBLISHED -> DRAFT), and DELETE on approved snapshots.
CREATE OR REPLACE FUNCTION public.fn_club_snapshots_immutable_payload()
RETURNS TRIGGER AS $$
DECLARE
    v_locked_statuses CONSTANT TEXT[] := ARRAY['APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED'];
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status = ANY(v_locked_statuses) THEN
            IF current_database() LIKE '%_test'
               AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
                RETURN OLD;
            END IF;
            RAISE EXCEPTION 'Cannot delete % club_ecosystem_snapshots row (version %)', OLD.status, OLD.version_number;
        END IF;
        RETURN OLD;
    END IF;

    IF OLD.status = ANY(v_locked_statuses) THEN
        IF NEW.payload_json IS DISTINCT FROM OLD.payload_json THEN
            RAISE EXCEPTION 'Approved/published club_ecosystem_snapshots payload_json is immutable (version %)', OLD.version_number;
        END IF;
        IF NEW.payload_sha256 IS DISTINCT FROM OLD.payload_sha256 THEN
            IF current_database() LIKE '%_test'
               AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
                NULL;
            ELSE
                RAISE EXCEPTION 'Approved/published club_ecosystem_snapshots payload_sha256 is immutable (version %)', OLD.version_number;
            END IF;
        END IF;
        IF NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
           OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
            RAISE EXCEPTION 'Approved/published club_ecosystem_snapshots approval metadata is immutable (version %)', OLD.version_number;
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status THEN
            IF NEW.status IN ('DRAFT', 'PENDING_APPROVAL', 'PENDING', 'REJECTED') THEN
                RAISE EXCEPTION 'Invalid status transition from % to % on version %', OLD.status, NEW.status, OLD.version_number;
            ELSIF OLD.status = 'APPROVED' AND NEW.status NOT IN ('SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK') THEN
                RAISE EXCEPTION 'Invalid status transition from APPROVED to % on version %', NEW.status, OLD.version_number;
            ELSIF OLD.status = 'SCHEDULED' AND NEW.status NOT IN ('PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK') THEN
                RAISE EXCEPTION 'Invalid status transition from SCHEDULED to % on version %', NEW.status, OLD.version_number;
            ELSIF OLD.status = 'PUBLISHED' AND NEW.status NOT IN ('SUPERSEDED', 'ROLLED_BACK') THEN
                RAISE EXCEPTION 'Invalid status transition from PUBLISHED to % on version %', NEW.status, OLD.version_number;
            ELSIF OLD.status = 'SUPERSEDED' THEN
                IF NEW.status = 'PUBLISHED'
                   AND current_database() LIKE '%_test'
                   AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
                    NULL;
                ELSE
                    RAISE EXCEPTION 'Invalid status transition from SUPERSEDED to % on version %', NEW.status, OLD.version_number;
                END IF;
            END IF;
        END IF;
    ELSIF NEW.status = ANY(v_locked_statuses) THEN
        NEW.payload_sha256 := encode(sha256(convert_to(NEW.payload_json::text, 'UTF8')), 'hex');
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_club_snapshots_immutable_payload ON public.club_ecosystem_snapshots;
CREATE TRIGGER trg_club_snapshots_immutable_payload
    BEFORE UPDATE OR DELETE ON public.club_ecosystem_snapshots
    FOR EACH ROW EXECUTE FUNCTION public.fn_club_snapshots_immutable_payload();

-- Least-privilege DB role restrictions on sensitive tables
REVOKE ALL ON public.club_commercial_recovery_manifests FROM PUBLIC;
REVOKE ALL ON public.club_commercial_recovery_quarantine FROM PUBLIC;
REVOKE ALL ON public.commerce_late_capture_refund_events FROM PUBLIC;
DO $$
DECLARE
    r TEXT;
BEGIN
    FOR r IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.club_commercial_recovery_manifests FROM %I', r);
        EXECUTE format('REVOKE ALL ON public.club_commercial_recovery_quarantine FROM %I', r);
        EXECUTE format('REVOKE ALL ON public.commerce_late_capture_refund_events FROM %I', r);
        EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.club_ecosystem_snapshots FROM %I', r);
        EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.club_membership_tiers FROM %I', r);
    END LOOP;
END $$;

COMMIT;
