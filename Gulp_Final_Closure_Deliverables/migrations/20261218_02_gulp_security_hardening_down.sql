-- Rollback for 20261218_02_gulp_security_hardening.sql

ALTER TABLE public.gulp_task_qualifications
    DROP COLUMN IF EXISTS last_revalidated_at,
    DROP COLUMN IF EXISTS simulated_at,
    DROP COLUMN IF EXISTS is_simulated;

ALTER TABLE public.gulp_hydration_profiles
    DROP COLUMN IF EXISTS widget_evidence_meta,
    DROP COLUMN IF EXISTS widget_verified_device_id,
    DROP COLUMN IF EXISTS clinician_limit_updated_at,
    DROP COLUMN IF EXISTS clinician_limit_set_by,
    DROP COLUMN IF EXISTS clinician_limit_authoritative;
