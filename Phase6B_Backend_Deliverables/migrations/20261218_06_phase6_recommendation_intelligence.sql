-- Phase 6B: Canonical Backend Personalisation, Saved Nutrition Hardening &
-- Contextual Recommendation Intelligence (Additive, Idempotent, Reversible).
-- Reversible via 20261218_06_phase6_recommendation_intelligence_down.sql.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Saved Nutrition Persistence Hardening (Optimistic Versioning & Idempotency)
-- ---------------------------------------------------------------------------
ALTER TABLE public.nutrition_saved_meals
    ADD COLUMN IF NOT EXISTS version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
    ADD COLUMN IF NOT EXISTS last_mutation_id uuid NULL,
    ADD COLUMN IF NOT EXISTS last_mutation_fingerprint text NULL;

ALTER TABLE public.nutrition_grocery_lists
    ADD COLUMN IF NOT EXISTS version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
    ADD COLUMN IF NOT EXISTS submission_id text NULL,
    ADD COLUMN IF NOT EXISTS request_fingerprint text NULL,
    ADD COLUMN IF NOT EXISTS recalculated_from_plan_version integer NULL,
    ADD COLUMN IF NOT EXISTS is_cancelled boolean NOT NULL DEFAULT false;

CREATE UNIQUE INDEX IF NOT EXISTS uq_nutrition_grocery_lists_user_submission
    ON public.nutrition_grocery_lists (user_id, submission_id)
    WHERE submission_id IS NOT NULL;

ALTER TABLE public.nutrition_personalization_preferences
    ADD COLUMN IF NOT EXISTS commercial_recommendations_enabled boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS personalization_consent_granted boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS dismissed_categories jsonb NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS consent_updated_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS signals_reset_at timestamptz NULL;

-- ---------------------------------------------------------------------------
-- 2. Extend Stage 3 Dynamic Configuration Namespace for 'recommendation'
-- ---------------------------------------------------------------------------
ALTER TABLE public.stage3_config_policies
    DROP CONSTRAINT IF EXISTS stage3_config_policies_namespace_check;

ALTER TABLE public.stage3_config_policies
    ADD CONSTRAINT stage3_config_policies_namespace_check CHECK (
        namespace IN (
            'platform',
            'notification',
            'engagement',
            'widget',
            'klik_ai',
            'personalization',
            'running_ucge',
            'recommendation'
        )
    );

-- ---------------------------------------------------------------------------
-- 3. Phase 6 Recommendation Decisions, Items, Deduplicated Events & Suppression
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.recommendation_decisions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    placement text NOT NULL CHECK (
        placement IN (
            'NUTRITION_INSIGHTS',
            'MEAL_IDEAS',
            'MEAL_PLAN',
            'GROCERY_LIST',
            'YAP_CHAT',
            'POST_RUN',
            'FITNESS_INSIGHTS',
            'DISCOVER'
        )
    ),
    session_id text NULL,
    idempotency_key text NULL,
    configuration_version text NOT NULL,
    policy_expiry timestamptz NOT NULL,
    suppressed boolean NOT NULL DEFAULT false,
    suppression_reasons jsonb NOT NULL DEFAULT '[]'::jsonb,
    degraded boolean NOT NULL DEFAULT false,
    degraded_reason text NULL,
    ai_used boolean NOT NULL DEFAULT false,
    ai_model text NULL,
    observation_states jsonb NOT NULL DEFAULT '{}'::jsonb,
    category_candidates jsonb NOT NULL DEFAULT '[]'::jsonb,
    response_payload jsonb NOT NULL DEFAULT '{}'::jsonb,
    latency_ms integer NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_recommendation_decisions_user_placement_idem
    ON public.recommendation_decisions (user_id, placement, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_recommendation_decisions_user_created
    ON public.recommendation_decisions (user_id, placement, created_at DESC);

ALTER TABLE public.recommendation_decisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.recommendation_decisions FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.recommendation_decisions FROM %I', api_role);
    END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS public.recommendation_items (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    decision_id uuid NOT NULL REFERENCES public.recommendation_decisions(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    placement text NOT NULL,
    category_id uuid NOT NULL,
    product_id uuid NOT NULL,
    sku_id uuid NULL,
    listing_id uuid NULL,
    seller_id uuid NULL,
    brand_id uuid NULL,
    reason_code text NOT NULL,
    approved_reason text NOT NULL,
    is_sponsored boolean NOT NULL DEFAULT false,
    sponsor_campaign_id text NULL,
    confidence numeric(5,4) NOT NULL DEFAULT 0,
    score numeric(5,4) NOT NULL DEFAULT 0,
    rank_position integer NOT NULL DEFAULT 1,
    policy_expiry timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_recommendation_items_decision
    ON public.recommendation_items (decision_id, rank_position);

CREATE INDEX IF NOT EXISTS idx_recommendation_items_user_product
    ON public.recommendation_items (user_id, product_id, created_at DESC);

ALTER TABLE public.recommendation_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.recommendation_items FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.recommendation_items FROM %I', api_role);
    END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS public.recommendation_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    client_event_id uuid NOT NULL,
    decision_id uuid NOT NULL,
    recommendation_id uuid NULL,
    event_type text NOT NULL CHECK (
        event_type IN (
            'IMPRESSION',
            'CATEGORY_CLICK',
            'PRODUCT_CLICK',
            'DISMISSAL',
            'NOT_INTERESTED',
            'ADD_TO_CART_ATTRIBUTION',
            'CONFIRMED_CONVERSION_ATTRIBUTION'
        )
    ),
    placement text NOT NULL,
    category_id uuid NULL,
    product_id uuid NULL,
    sku_id uuid NULL,
    listing_id uuid NULL,
    brand_id uuid NULL,
    campaign_id text NULL,
    session_id text NULL,
    cart_item_id uuid NULL,
    order_id uuid NULL,
    attribution_verified boolean NOT NULL DEFAULT false,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_recommendation_events_user_client_event
    ON public.recommendation_events (user_id, client_event_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_recommendation_events_dedupe_item
    ON public.recommendation_events (
        user_id,
        decision_id,
        COALESCE(recommendation_id, '00000000-0000-0000-0000-000000000000'::uuid),
        event_type
    )
    WHERE event_type IN ('IMPRESSION', 'DISMISSAL', 'NOT_INTERESTED', 'CONFIRMED_CONVERSION_ATTRIBUTION');

CREATE INDEX IF NOT EXISTS idx_recommendation_events_user_recent
    ON public.recommendation_events (user_id, placement, event_type, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_recommendation_events_reporting
    ON public.recommendation_events (created_at DESC, placement, event_type, category_id, product_id, brand_id);

ALTER TABLE public.recommendation_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.recommendation_events FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.recommendation_events FROM %I', api_role);
    END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS public.recommendation_user_suppression_state (
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    scope_type text NOT NULL CHECK (scope_type IN ('CATEGORY', 'PRODUCT', 'PLACEMENT')),
    scope_id text NOT NULL,
    suppression_kind text NOT NULL CHECK (suppression_kind IN ('DISMISSED', 'NOT_INTERESTED', 'COOLDOWN')),
    suppressed_until timestamptz NULL,
    dismiss_count integer NOT NULL DEFAULT 1 CHECK (dismiss_count >= 1),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, scope_type, scope_id)
);

CREATE INDEX IF NOT EXISTS idx_recommendation_suppression_user_until
    ON public.recommendation_user_suppression_state (user_id, suppressed_until);

ALTER TABLE public.recommendation_user_suppression_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.recommendation_user_suppression_state FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.recommendation_user_suppression_state FROM %I', api_role);
    END LOOP;
END $$;
