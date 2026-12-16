-- Phase 1: canonical AI inference + user event foundation
-- Apply to the same PostgreSQL database used by the current backend.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS public.ai_inferences (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    session_id uuid NOT NULL,
    parent_inference_id uuid NULL REFERENCES public.ai_inferences(id) ON DELETE SET NULL,
    original_inference_id uuid NULL REFERENCES public.ai_inferences(id) ON DELETE SET NULL,
    rerun_number integer NOT NULL DEFAULT 0 CHECK (rerun_number >= 0),
    inference_type text NOT NULL,
    model text NOT NULL,
    prompt_version text NOT NULL,
    status text NOT NULL,
    request_data jsonb NOT NULL DEFAULT '{}'::jsonb,
    response_data jsonb NOT NULL DEFAULT '{}'::jsonb,
    image_url text NULL,
    latency_ms integer NULL CHECK (latency_ms IS NULL OR latency_ms >= 0),
    error_code text NULL,
    error_message text NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_ai_inferences_user_created
    ON public.ai_inferences (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_inferences_session_created
    ON public.ai_inferences (session_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_inferences_original
    ON public.ai_inferences (original_inference_id, rerun_number);

CREATE TABLE IF NOT EXISTS public.user_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    session_id uuid NULL,
    inference_id uuid NULL REFERENCES public.ai_inferences(id) ON DELETE SET NULL,
    event_type text NOT NULL,
    entity_type text NULL,
    entity_id text NULL,
    event_data jsonb NOT NULL DEFAULT '{}'::jsonb,
    source text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_events_user_created
    ON public.user_events (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_events_type_created
    ON public.user_events (event_type, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_events_session_created
    ON public.user_events (session_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_events_inference
    ON public.user_events (inference_id);

COMMENT ON TABLE public.ai_inferences IS
    'Immutable provenance and lineage for AI inference requests/results.';

COMMENT ON TABLE public.user_events IS
    'Canonical AI-relevant user/domain events. Not intended for raw UI analytics.';
