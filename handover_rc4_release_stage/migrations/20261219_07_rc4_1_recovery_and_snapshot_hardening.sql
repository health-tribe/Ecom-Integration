-- 20261219_07_rc4_1_recovery_and_snapshot_hardening.sql
-- RC4.1 Final Safety Patch (coordinating with canonical 05 & reserved OMS slot 06):
--   1) Make applied recovery manifest provenance (including after_state_json, applied_count,
--      applied_at, exception flags/reasons, allowlist, manifest_sha256) strictly immutable.
--   2) Extend club_ecosystem_snapshots immutability trigger to include 'ROLLED_BACK', enforce
--      forward-only status transitions (rejecting 'IN_REVIEW' regressions and mutations out of
--      'ROLLED_BACK'/'SUPERSEDED'), and block DELETE outside *_test cleanup.
--   3) Ensure role-level revocations remain enforced across public/anon/authenticated.

BEGIN;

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

    IF OLD.id IS DISTINCT FROM NEW.id
       OR OLD.recovery_run_key IS DISTINCT FROM NEW.recovery_run_key
       OR OLD.manifest_sha256 IS DISTINCT FROM NEW.manifest_sha256
       OR OLD.allowlist_tiers_json IS DISTINCT FROM NEW.allowlist_tiers_json
       OR OLD.approved_by IS DISTINCT FROM NEW.approved_by
       OR OLD.approved_at IS DISTINCT FROM NEW.approved_at
       OR OLD.approval_reason IS DISTINCT FROM NEW.approval_reason
       OR OLD.exact_provenance_exception IS DISTINCT FROM NEW.exact_provenance_exception
       OR OLD.exception_reason IS DISTINCT FROM NEW.exception_reason
       OR OLD.created_at IS DISTINCT FROM NEW.created_at THEN
        RAISE EXCEPTION 'Recovery manifest "%" approved identity/exception metadata is immutable', OLD.recovery_run_key;
    END IF;

    IF OLD.status = 'APPROVED' THEN
        IF NEW.status NOT IN ('APPROVED', 'APPLIED') THEN
            RAISE EXCEPTION 'APPROVED recovery manifest "%" cannot transition to %', OLD.recovery_run_key, NEW.status;
        END IF;
        IF NEW.status = 'APPLIED' AND NEW.applied_at IS NULL THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" requires non-null applied_at', OLD.recovery_run_key;
        END IF;
        RETURN NEW;
    END IF;

    IF OLD.status = 'APPLIED' THEN
        IF NEW.status = 'APPLIED' THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" evidence is immutable', OLD.recovery_run_key;
        END IF;
        IF NEW.status <> 'ROLLED_BACK' THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" cannot transition to %', OLD.recovery_run_key, NEW.status;
        END IF;
        IF NEW.applied_count IS DISTINCT FROM OLD.applied_count
           OR NEW.before_state_json IS DISTINCT FROM OLD.before_state_json
           OR NEW.after_state_json IS DISTINCT FROM OLD.after_state_json
           OR NEW.applied_at IS DISTINCT FROM OLD.applied_at THEN
            RAISE EXCEPTION 'APPLIED recovery manifest "%" before/after provenance is immutable', OLD.recovery_run_key;
        END IF;
        IF NEW.rolled_back_at IS NULL OR NEW.rolled_back_by IS NULL THEN
            RAISE EXCEPTION 'ROLLED_BACK recovery manifest "%" requires rolled_back_at and rolled_back_by', OLD.recovery_run_key;
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_club_recovery_manifests_guard ON public.club_commercial_recovery_manifests;
CREATE TRIGGER trg_club_recovery_manifests_guard
    BEFORE UPDATE OR DELETE ON public.club_commercial_recovery_manifests
    FOR EACH ROW EXECUTE FUNCTION public.fn_club_recovery_manifests_guard();

CREATE OR REPLACE FUNCTION public.fn_club_snapshots_immutable_payload()
RETURNS TRIGGER AS $$
DECLARE
    v_locked_statuses CONSTANT TEXT[] := ARRAY['APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK'];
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
            RAISE EXCEPTION 'Approved/published/rolled-back club_ecosystem_snapshots payload_json is immutable (version %)', OLD.version_number;
        END IF;
        IF NEW.payload_sha256 IS DISTINCT FROM OLD.payload_sha256 THEN
            IF current_database() LIKE '%_test'
               AND COALESCE(current_setting('ht.allow_test_cleanup', true), '') = 'true' THEN
                NULL;
            ELSE
                RAISE EXCEPTION 'Approved/published/rolled-back club_ecosystem_snapshots payload_sha256 is immutable (version %)', OLD.version_number;
            END IF;
        END IF;
        IF NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
           OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
            RAISE EXCEPTION 'Approved/published/rolled-back club_ecosystem_snapshots approval metadata is immutable (version %)', OLD.version_number;
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status THEN
            IF NEW.status IN ('DRAFT', 'IN_REVIEW', 'PENDING_APPROVAL', 'PENDING', 'REJECTED') THEN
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
            ELSIF OLD.status = 'ROLLED_BACK' THEN
                RAISE EXCEPTION 'Invalid status transition from ROLLED_BACK to % on version %', NEW.status, OLD.version_number;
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
