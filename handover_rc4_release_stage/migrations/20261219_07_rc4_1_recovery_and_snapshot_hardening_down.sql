-- 20261219_07_rc4_1_recovery_and_snapshot_hardening_down.sql
-- Non-destructive trigger definition restore back to 20261219_05 baseline.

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

COMMIT;
