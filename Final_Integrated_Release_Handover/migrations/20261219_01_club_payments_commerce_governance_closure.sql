-- 20261219_01_club_payments_commerce_governance_closure.sql
-- Additive idempotent schema closure for:
-- 1) Server-verified Razorpay Club membership purchase intents & idempotent webhooks
-- 2) Authoritative Commerce checkout/order linkage, expiry & partial refund reversals on coin reservations
-- 3) Backend-configurable Feature Discovery Guide & persisted user state
-- 4) Draft-isolated, Stage 3 Maker-Checker versioned Recommendation Taxonomy snapshots

BEGIN;

-- 1. Membership tier plan variants & downgrade rules + extended audit event types
ALTER TABLE public.club_membership_tiers
    ADD COLUMN IF NOT EXISTS plan_options_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS downgrade_rules_json JSONB NOT NULL DEFAULT '{}'::jsonb;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'club_membership_events'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%event_type%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.club_membership_events DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.club_membership_events
        ADD CONSTRAINT club_membership_events_event_type_check
        CHECK (event_type IN (
            'ACTIVATED', 'UPGRADED', 'DOWNGRADED', 'RENEWED', 'GRACE_ENTERED',
            'CANCELLED', 'EXPIRED', 'REVOKED', 'PAYMENT_INTENT_CREATED',
            'PAYMENT_VERIFIED', 'PAYMENT_FAILED', 'PAYMENT_EXPIRED',
            'PAYMENT_REFUNDED', 'INVITATION_REDEEMED'
        ));
END $$;

-- 2. Authoritative Membership Payment Intents & Webhook Deduplication
CREATE TABLE IF NOT EXISTS public.club_membership_payment_intents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    tier_code TEXT NOT NULL REFERENCES public.club_membership_tiers(tier_code) ON DELETE RESTRICT,
    plan_code TEXT NOT NULL DEFAULT 'monthly',
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
    duration_days INTEGER NOT NULL DEFAULT 30 CHECK (duration_days >= 1),
    grace_period_days INTEGER NOT NULL DEFAULT 7 CHECK (grace_period_days >= 0),
    auto_renew BOOLEAN NOT NULL DEFAULT false,
    status TEXT NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'FAILED', 'CAPTURED', 'EXPIRED', 'CANCELLED', 'REFUNDED')),
    provider TEXT NOT NULL DEFAULT 'razorpay',
    razorpay_order_id TEXT UNIQUE NOT NULL,
    razorpay_payment_id TEXT UNIQUE,
    razorpay_signature TEXT,
    signature_verified BOOLEAN NOT NULL DEFAULT false,
    published_version_pinned INTEGER NOT NULL DEFAULT 1,
    idempotency_key TEXT UNIQUE NOT NULL,
    failure_reason TEXT,
    metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    expires_at TIMESTAMPTZ NOT NULL,
    verified_at TIMESTAMPTZ,
    refunded_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_club_membership_intents_user_status
    ON public.club_membership_payment_intents (user_id, status, created_at DESC);

CREATE TABLE IF NOT EXISTS public.club_payment_webhook_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id TEXT UNIQUE NOT NULL,
    event_type TEXT NOT NULL,
    intent_id UUID REFERENCES public.club_membership_payment_intents(id) ON DELETE SET NULL,
    razorpay_order_id TEXT,
    razorpay_payment_id TEXT,
    processing_status TEXT NOT NULL CHECK (processing_status IN ('PROCESSED', 'IGNORED', 'FAILED')),
    payload_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3. Authoritative Commerce linkage, configurable TTL, and partial refund reversal on Coin Reservations
ALTER TABLE public.club_coin_reservations
    ADD COLUMN IF NOT EXISTS checkout_id UUID REFERENCES public.commerce_checkouts(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS order_id UUID REFERENCES public.commerce_orders(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS listing_id UUID,
    ADD COLUMN IF NOT EXISTS seller_id UUID,
    ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '15 minutes'),
    ADD COLUMN IF NOT EXISTS confirmed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS reversed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS refunded_paise BIGINT NOT NULL DEFAULT 0 CHECK (refunded_paise >= 0),
    ADD COLUMN IF NOT EXISTS refunded_coins INTEGER NOT NULL DEFAULT 0 CHECK (refunded_coins >= 0),
    ADD COLUMN IF NOT EXISTS partial_reversals_json JSONB NOT NULL DEFAULT '[]'::jsonb;

DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT c.conname INTO con_name
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'club_coin_reservations'
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) LIKE '%status%';
    IF con_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.club_coin_reservations DROP CONSTRAINT %I', con_name);
    END IF;
    ALTER TABLE public.club_coin_reservations
        ADD CONSTRAINT club_coin_reservations_status_check
        CHECK (status IN ('HELD', 'CONFIRMED', 'PARTIALLY_REVERSED', 'RELEASED', 'REVERSED', 'EXPIRED'));
END $$;

CREATE INDEX IF NOT EXISTS idx_club_coin_reservations_checkout_order
    ON public.club_coin_reservations (checkout_id, order_id, status);

CREATE INDEX IF NOT EXISTS idx_club_coin_reservations_expiry
    ON public.club_coin_reservations (status, expires_at)
    WHERE status = 'HELD';

ALTER TABLE public.club_redemption_offers
    ADD COLUMN IF NOT EXISTS eligible_categories_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS eligible_brands_json JSONB NOT NULL DEFAULT '[]'::jsonb;

-- 4. Backend-Configurable Feature Discovery Guide & Persisted User State
CREATE TABLE IF NOT EXISTS public.club_feature_discovery_guides (
    guide_key TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    sequence_steps_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    eligibility_rules_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_skippable BOOLEAN NOT NULL DEFAULT true,
    is_replayable BOOLEAN NOT NULL DEFAULT true,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('DRAFT', 'ACTIVE', 'RETIRED')),
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.club_feature_discovery_guides (
    guide_key, title, description, sequence_steps_json, eligibility_rules_json, is_skippable, is_replayable, status
) VALUES
(
    'klik_wheel_discovery',
    'KliK Feature Wheel Discovery',
    'Guided walkthrough of KliK wheel actions in exact approved order.',
    '[
      {"step_key": "run", "title": "Track your run", "subtitle": "Start a GPS run or view your insights.", "cta_label": "Open Run", "cta_route": "healthtribe://running", "order": 1},
      {"step_key": "poke", "title": "Send a friendly poke", "subtitle": "Nudge a buddy to stay consistent today.", "cta_label": "Open Poke", "cta_route": "healthtribe://poke", "order": 2},
      {"step_key": "gulp", "title": "Log daily hydration", "subtitle": "Track water glasses and set gentle reminders.", "cta_label": "Open Gulp", "cta_route": "healthtribe://gulp", "order": 3},
      {"step_key": "ping", "title": "Invite or ping a buddy", "subtitle": "Plan an activity or walk together.", "cta_label": "Open Ping", "cta_route": "healthtribe://ping", "order": 4},
      {"step_key": "trek", "title": "Explore local treks", "subtitle": "Discover trails and log outdoor climbs.", "cta_label": "Open Trek", "cta_route": "healthtribe://trek", "order": 5}
    ]'::jsonb,
    '{"min_app_build": 1, "platforms": ["ios", "android"], "require_authenticated": true}'::jsonb,
    true,
    true,
    'ACTIVE'
),
(
    'fitness_hike_discovery',
    'Fitness & Hike Experience Guide',
    'Introductory guide for Fitness Activity metrics and Hike discovery.',
    '[
      {"step_key": "fitness_dot", "title": "Fitness overview", "subtitle": "Tap the Fitness indicator to inspect steps, runs, treks, and connected sources.", "cta_label": "Open Fitness", "cta_route": "healthtribe://health-dashboard", "order": 1},
      {"step_key": "hike_character", "title": "Ready for the trail", "subtitle": "Pick a curated trail or record your own outdoor hike.", "cta_label": "Explore Treks", "cta_route": "healthtribe://trek", "order": 2}
    ]'::jsonb,
    '{"min_app_build": 1, "platforms": ["ios", "android"], "require_authenticated": true}'::jsonb,
    true,
    true,
    'ACTIVE'
)
ON CONFLICT (guide_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.club_user_guide_state (
    user_id UUID NOT NULL,
    guide_key TEXT NOT NULL REFERENCES public.club_feature_discovery_guides(guide_key) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'NOT_STARTED'
        CHECK (status IN ('NOT_STARTED', 'IN_PROGRESS', 'SKIPPED', 'COMPLETED')),
    last_step_key TEXT,
    replayed_count INTEGER NOT NULL DEFAULT 0 CHECK (replayed_count >= 0),
    completed_at TIMESTAMPTZ,
    skipped_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, guide_key)
);

-- 5. Draft-Isolated & Stage 3 Maker-Checker Versioned Recommendation Taxonomy Snapshots
CREATE TABLE IF NOT EXISTS public.recommendation_taxonomy_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    version_number SERIAL UNIQUE,
    status TEXT NOT NULL DEFAULT 'DRAFT'
        CHECK (status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK')),
    linked_policy_id UUID REFERENCES public.stage3_config_policies(id) ON DELETE SET NULL,
    outcomes_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    tags_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    mappings_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    change_reason TEXT NOT NULL DEFAULT '',
    version_lock INTEGER NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    created_by UUID,
    reviewed_by UUID,
    approved_by UUID,
    published_by UUID,
    effective_from TIMESTAMPTZ,
    effective_until TIMESTAMPTZ,
    approved_at TIMESTAMPTZ,
    published_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_rec_taxonomy_single_published
    ON public.recommendation_taxonomy_snapshots ((1))
    WHERE status = 'PUBLISHED';

-- Seed initial authoritative PUBLISHED taxonomy snapshot idempotently if none published yet
INSERT INTO public.recommendation_taxonomy_snapshots (
    status, outcomes_json, tags_json, mappings_json, change_reason, published_at
)
SELECT
    'PUBLISHED',
    COALESCE((
        SELECT jsonb_agg(to_jsonb(o) ORDER BY o.priority_weight DESC, o.outcome_code ASC)
        FROM public.recommendation_outcomes o
        WHERE o.is_active = true
    ), '[]'::jsonb),
    COALESCE((
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.weight DESC, t.tag_code ASC)
        FROM public.recommendation_product_tags t
        WHERE t.is_active = true
    ), '[]'::jsonb),
    COALESCE((
        SELECT jsonb_agg(
            jsonb_build_object(
                'id', m.id::text,
                'target_type', m.target_type,
                'target_id', m.target_id::text,
                'tag_code', m.tag_code,
                'outcome_code', m.outcome_code,
                'polarity', m.polarity,
                'weight', m.weight,
                'verified_attributes_json', m.verified_attributes_json,
                'created_at', m.created_at,
                'updated_at', m.updated_at
            )
            ORDER BY m.updated_at DESC
        )
        FROM public.recommendation_catalog_tag_mappings m
    ), '[]'::jsonb),
    'Initial published taxonomy snapshot baseline',
    now()
WHERE NOT EXISTS (
    SELECT 1 FROM public.recommendation_taxonomy_snapshots WHERE status = 'PUBLISHED'
);

-- NOTE: Unapproved commercial pricing is intentionally NOT seeded in migrations.
-- Paid tier prices and plan variants must be explicitly configured, approved via
-- Stage 3 Maker-Checker, and published by an authorized Admin before paid activation.
UPDATE public.club_ecosystem_snapshots
   SET payload_json = jsonb_set(
       payload_json,
       '{guides}',
       COALESCE((
           SELECT jsonb_agg(to_jsonb(g) ORDER BY g.guide_key ASC)
           FROM public.club_feature_discovery_guides g
           WHERE g.status = 'ACTIVE'
       ), '[]'::jsonb)
   )
 WHERE status = 'PUBLISHED'
   AND NOT (payload_json ? 'guides');

COMMIT;
