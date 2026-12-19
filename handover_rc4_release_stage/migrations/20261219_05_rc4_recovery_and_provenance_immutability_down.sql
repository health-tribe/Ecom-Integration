-- 20261219_05_rc4_recovery_and_provenance_immutability_down.sql
-- Guarded rollback restoring 20261219_04 trigger behavior on club_ecosystem_snapshots and dropping 05 manifest table.

BEGIN;

DROP TRIGGER IF EXISTS trg_club_snapshots_immutable_payload ON public.club_ecosystem_snapshots;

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

CREATE TRIGGER trg_club_snapshots_immutable_payload
    BEFORE UPDATE ON public.club_ecosystem_snapshots
    FOR EACH ROW EXECUTE FUNCTION public.fn_club_snapshots_immutable_payload();

DROP TRIGGER IF EXISTS trg_club_recovery_manifests_guard ON public.club_commercial_recovery_manifests;
DROP FUNCTION IF EXISTS public.fn_club_recovery_manifests_guard();
DROP TABLE IF EXISTS public.club_commercial_recovery_manifests;

COMMIT;
