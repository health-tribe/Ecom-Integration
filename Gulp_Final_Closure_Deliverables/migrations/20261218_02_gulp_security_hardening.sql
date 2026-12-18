-- Gulp Security, Widget Evidence Binding & Authoritative Clinician Restriction Hardening
-- Safe additive columns with full reversible _down.sql script.

ALTER TABLE public.gulp_hydration_profiles
    ADD COLUMN IF NOT EXISTS clinician_limit_authoritative boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS clinician_limit_set_by uuid NULL,
    ADD COLUMN IF NOT EXISTS clinician_limit_updated_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS widget_verified_device_id text NULL,
    ADD COLUMN IF NOT EXISTS widget_evidence_meta jsonb NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.gulp_task_qualifications
    ADD COLUMN IF NOT EXISTS is_simulated boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS simulated_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS last_revalidated_at timestamptz NULL;
