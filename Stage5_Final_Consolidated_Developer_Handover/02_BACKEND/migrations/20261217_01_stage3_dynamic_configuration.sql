-- Stage 3: Unified Dynamic Configuration, Notification/Engagement, Widget, KliK AI,
-- Running Ops, RBAC, and Stage 1B Saved Meals / Personalization Tables (Hardened Closure)
-- All migrations are additive and reversible via *_down.sql.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 0. Multi-worker cache epoch & additive-column ownership tracker
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_runtime_epoch (
    id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    epoch bigint NOT NULL DEFAULT 1,
    updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.stage3_runtime_epoch (id, epoch)
VALUES (1, 1)
ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.stage3_bump_runtime_epoch()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.stage3_runtime_epoch (id, epoch, updated_at)
    VALUES (1, 2, now())
    ON CONFLICT (id) DO UPDATE
        SET epoch = public.stage3_runtime_epoch.epoch + 1,
            updated_at = now();
    RETURN NULL;
END;
$$;

CREATE TABLE IF NOT EXISTS public.stage3_migration_owned_columns (
    table_name text NOT NULL,
    column_name text NOT NULL,
    owned_by_migration text NOT NULL DEFAULT '20261217_01_stage3_dynamic_configuration',
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (table_name, column_name)
);

-- ---------------------------------------------------------------------------
-- 1. Granular Admin RBAC Assignments (extends canonical public.user_roles)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_admin_role_assignments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    role_code text NOT NULL CHECK (
        role_code IN (
            'super_admin',
            'config_admin',
            'engagement_admin',
            'ai_ops_admin',
            'clinical_reviewer',
            'running_ops_admin',
            'read_only_analyst'
        )
    ),
    is_active boolean NOT NULL DEFAULT true,
    assigned_by uuid NULL,
    assigned_at timestamptz NOT NULL DEFAULT now(),
    revoked_by uuid NULL,
    revoked_at timestamptz NULL,
    reason text NULL,
    UNIQUE (user_id, role_code)
);

CREATE INDEX IF NOT EXISTS idx_stage3_admin_roles_user
    ON public.stage3_admin_role_assignments (user_id)
    WHERE is_active = true;

-- ---------------------------------------------------------------------------
-- 2. Unified Versioned Dynamic Configuration Store + Immutable Audit History
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_config_policies (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    namespace text NOT NULL CHECK (
        namespace IN (
            'platform',
            'notification',
            'engagement',
            'widget',
            'klik_ai',
            'personalization',
            'running_ucge'
        )
    ),
    policy_key text NOT NULL CHECK (btrim(policy_key) <> ''),
    scope_type text NOT NULL CHECK (scope_type IN ('GLOBAL', 'MODULE', 'COHORT', 'USER')),
    scope_ref text NOT NULL DEFAULT 'default' CHECK (btrim(scope_ref) <> ''),
    version_number integer NOT NULL CHECK (version_number >= 1),
    status text NOT NULL DEFAULT 'DRAFT' CHECK (
        status IN (
            'DRAFT',
            'IN_REVIEW',
            'APPROVED',
            'SCHEDULED',
            'PUBLISHED',
            'SUPERSEDED',
            'ROLLED_BACK',
            'ARCHIVED'
        )
    ),
    schema_version integer NOT NULL DEFAULT 1 CHECK (schema_version >= 1),
    payload jsonb NOT NULL DEFAULT '{}'::jsonb,
    effective_from timestamptz NULL,
    effective_until timestamptz NULL,
    priority integer NOT NULL DEFAULT 100 CHECK (priority >= 1 AND priority <= 1000),
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    kill_switch_enabled boolean NOT NULL DEFAULT false,
    change_reason text NULL,
    created_by uuid NOT NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_stage3_policy_version UNIQUE (
        namespace, policy_key, scope_type, scope_ref, version_number
    ),
    CONSTRAINT chk_stage3_policy_effective_window CHECK (
        effective_until IS NULL
        OR effective_from IS NULL
        OR effective_until > effective_from
    )
);

-- At most one active PUBLISHED version AND one future SCHEDULED replacement per key+scope
CREATE UNIQUE INDEX IF NOT EXISTS idx_stage3_policy_single_published
    ON public.stage3_config_policies (namespace, policy_key, scope_type, scope_ref)
    WHERE status = 'PUBLISHED';

CREATE UNIQUE INDEX IF NOT EXISTS idx_stage3_policy_single_scheduled
    ON public.stage3_config_policies (namespace, policy_key, scope_type, scope_ref)
    WHERE status = 'SCHEDULED';

CREATE INDEX IF NOT EXISTS idx_stage3_policy_lookup
    ON public.stage3_config_policies (namespace, policy_key, status, effective_from, effective_until);

CREATE OR REPLACE FUNCTION public.stage3_enforce_published_policy_immutability()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('PUBLISHED', 'SCHEDULED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED') THEN
        IF NEW.payload IS DISTINCT FROM OLD.payload
           OR NEW.namespace IS DISTINCT FROM OLD.namespace
           OR NEW.policy_key IS DISTINCT FROM OLD.policy_key
           OR NEW.scope_type IS DISTINCT FROM OLD.scope_type
           OR NEW.scope_ref IS DISTINCT FROM OLD.scope_ref
           OR NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.schema_version IS DISTINCT FROM OLD.schema_version
           OR NEW.effective_from IS DISTINCT FROM OLD.effective_from
           OR NEW.effective_until IS DISTINCT FROM OLD.effective_until
           OR NEW.priority IS DISTINCT FROM OLD.priority
           OR NEW.created_by IS DISTINCT FROM OLD.created_by
        THEN
            RAISE EXCEPTION 'Published, scheduled, or archived configuration versions are immutable; create a new draft version or toggle kill_switch_enabled.';
        END IF;
        IF OLD.status IN ('SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED')
           AND NEW.status IS DISTINCT FROM OLD.status
        THEN
            RAISE EXCEPTION 'Terminal historical configuration versions cannot transition status (% -> %).', OLD.status, NEW.status;
        END IF;
        IF OLD.status = 'PUBLISHED' AND NEW.status NOT IN ('PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK') THEN
            RAISE EXCEPTION 'Invalid transition from PUBLISHED to %.', NEW.status;
        END IF;
        IF OLD.status = 'SCHEDULED' AND NEW.status NOT IN ('SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK') THEN
            RAISE EXCEPTION 'Invalid transition from SCHEDULED to %.', NEW.status;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stage3_policy_immutability ON public.stage3_config_policies;
CREATE TRIGGER trg_stage3_policy_immutability
    BEFORE UPDATE ON public.stage3_config_policies
    FOR EACH ROW
    EXECUTE FUNCTION public.stage3_enforce_published_policy_immutability();

DROP TRIGGER IF EXISTS trg_stage3_policy_epoch ON public.stage3_config_policies;
CREATE TRIGGER trg_stage3_policy_epoch
    AFTER INSERT OR UPDATE OR DELETE ON public.stage3_config_policies
    FOR EACH STATEMENT
    EXECUTE FUNCTION public.stage3_bump_runtime_epoch();

CREATE TABLE IF NOT EXISTS public.stage3_config_audit_log (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_id uuid NULL REFERENCES public.stage3_config_policies(id) ON DELETE SET NULL,
    namespace text NOT NULL,
    policy_key text NOT NULL,
    scope_type text NOT NULL DEFAULT 'GLOBAL',
    scope_ref text NOT NULL DEFAULT 'default',
    actor_user_id uuid NOT NULL,
    action text NOT NULL,
    previous_version integer NULL,
    new_version integer NULL,
    reason text NULL,
    diff_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_stage3_config_audit_lookup
    ON public.stage3_config_audit_log (namespace, policy_key, created_at DESC);

-- ---------------------------------------------------------------------------
-- 3. Notification & Engagement Policy Configuration + Recorded Events
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_notification_campaigns (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_key text NOT NULL CHECK (btrim(campaign_key) <> ''),
    version_number integer NOT NULL DEFAULT 1 CHECK (version_number >= 1),
    status text NOT NULL DEFAULT 'DRAFT' CHECK (
        status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED')
    ),
    category text NOT NULL CHECK (
        category IN (
            'ESSENTIAL_TRANSACTIONAL',
            'USER_REMINDER',
            'ENGAGEMENT_NUDGE',
            'MARKETING'
        )
    ),
    purpose text NOT NULL CHECK (btrim(purpose) <> ''),
    is_enabled boolean NOT NULL DEFAULT true,
    trigger_event text NOT NULL CHECK (btrim(trigger_event) <> ''),
    audience_rule jsonb NOT NULL DEFAULT '{}'::jsonb,
    channel text NOT NULL CHECK (
        channel IN ('PUSH', 'IN_APP', 'LOCAL', 'WIDGET_CTA', 'CONTEXT_CARD')
    ),
    priority integer NOT NULL DEFAULT 50 CHECK (priority >= 1 AND priority <= 100),
    title_template text NOT NULL CHECK (btrim(title_template) <> ''),
    body_template text NOT NULL CHECK (btrim(body_template) <> ''),
    allowed_variables jsonb NOT NULL DEFAULT '[]'::jsonb,
    cta_label text NULL,
    cta_destination text NULL,
    cta_params_schema jsonb NOT NULL DEFAULT '{}'::jsonb,
    delivery_time_local text NULL,
    recurrence_rule text NULL,
    quiet_hours_start integer NOT NULL DEFAULT 21 CHECK (quiet_hours_start >= 0 AND quiet_hours_start <= 23),
    quiet_hours_end integer NOT NULL DEFAULT 8 CHECK (quiet_hours_end >= 0 AND quiet_hours_end <= 23),
    daily_cap integer NOT NULL DEFAULT 2 CHECK (daily_cap >= 1 AND daily_cap <= 10),
    min_gap_minutes integer NOT NULL DEFAULT 240 CHECK (min_gap_minutes >= 0 AND min_gap_minutes <= 1440),
    dedupe_policy text NOT NULL DEFAULT 'PER_DAY_KEY',
    suppression_rules jsonb NOT NULL DEFAULT '{}'::jsonb,
    valid_from timestamptz NULL,
    valid_until timestamptz NULL,
    kill_switch_enabled boolean NOT NULL DEFAULT false,
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    change_reason text NULL,
    created_by uuid NOT NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_stage3_notif_campaign_version UNIQUE (campaign_key, version_number),
    CONSTRAINT chk_stage3_notif_valid_window CHECK (
        valid_until IS NULL OR valid_from IS NULL OR valid_until > valid_from
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_stage3_notif_single_published
    ON public.stage3_notification_campaigns (campaign_key)
    WHERE status = 'PUBLISHED';

CREATE OR REPLACE FUNCTION public.stage3_enforce_published_campaign_immutability()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('PUBLISHED', 'SCHEDULED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED') THEN
        IF NEW.campaign_key IS DISTINCT FROM OLD.campaign_key
           OR NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.category IS DISTINCT FROM OLD.category
           OR NEW.purpose IS DISTINCT FROM OLD.purpose
           OR NEW.trigger_event IS DISTINCT FROM OLD.trigger_event
           OR NEW.audience_rule IS DISTINCT FROM OLD.audience_rule
           OR NEW.channel IS DISTINCT FROM OLD.channel
           OR NEW.priority IS DISTINCT FROM OLD.priority
           OR NEW.title_template IS DISTINCT FROM OLD.title_template
           OR NEW.body_template IS DISTINCT FROM OLD.body_template
           OR NEW.cta_destination IS DISTINCT FROM OLD.cta_destination
           OR NEW.valid_from IS DISTINCT FROM OLD.valid_from
           OR NEW.valid_until IS DISTINCT FROM OLD.valid_until
           OR NEW.created_by IS DISTINCT FROM OLD.created_by
        THEN
            RAISE EXCEPTION 'Published/historical notification campaign versions are immutable.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stage3_campaign_immutability ON public.stage3_notification_campaigns;
CREATE TRIGGER trg_stage3_campaign_immutability
    BEFORE UPDATE ON public.stage3_notification_campaigns
    FOR EACH ROW
    EXECUTE FUNCTION public.stage3_enforce_published_campaign_immutability();

CREATE TABLE IF NOT EXISTS public.stage3_notification_delivery_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_id uuid NULL REFERENCES public.stage3_notification_campaigns(id) ON DELETE SET NULL,
    campaign_key text NOT NULL,
    user_id_hash text NULL,
    channel text NOT NULL CHECK (channel IN ('PUSH', 'IN_APP', 'LOCAL', 'WIDGET_CTA', 'CONTEXT_CARD')),
    event_status text NOT NULL CHECK (
        event_status IN ('SCHEDULED', 'SUPPRESSED', 'EXPIRED', 'FAILED', 'DELIVERED')
    ),
    suppression_reason text NULL,
    is_synthetic boolean NOT NULL DEFAULT false,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    recorded_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_stage3_notif_delivery_campaign
    ON public.stage3_notification_delivery_events (campaign_key, event_status, recorded_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Existing Widget Family Configuration (6 existing families only)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_widget_configs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    widget_family text NOT NULL CHECK (
        widget_family IN (
            'steps',
            'nutrition',
            'water',
            'challenge_progress',
            'running',
            'rewards_engagement'
        )
    ),
    version_number integer NOT NULL DEFAULT 1 CHECK (version_number >= 1),
    status text NOT NULL DEFAULT 'DRAFT' CHECK (
        status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED')
    ),
    is_enabled boolean NOT NULL DEFAULT true,
    display_priority integer NOT NULL DEFAULT 50 CHECK (display_priority >= 1 AND display_priority <= 100),
    supported_styles jsonb NOT NULL DEFAULT '["compact", "medium"]'::jsonb,
    content_source text NOT NULL,
    refresh_policy jsonb NOT NULL DEFAULT '{"ios_timeline_hint_minutes": 30, "android_min_period_minutes": 30, "midnight_invalidation": true}'::jsonb,
    time_windows jsonb NOT NULL DEFAULT '[]'::jsonb,
    cta_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    empty_state_copy jsonb NOT NULL DEFAULT '{}'::jsonb,
    privacy_rules jsonb NOT NULL DEFAULT '{"hide_on_lock_screen": false, "exclude_raw_pii": true, "exclude_raw_gps": true}'::jsonb,
    platform_capabilities jsonb NOT NULL DEFAULT '{}'::jsonb,
    kill_switch_enabled boolean NOT NULL DEFAULT false,
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    change_reason text NULL,
    created_by uuid NOT NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_stage3_widget_family_version UNIQUE (widget_family, version_number)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_stage3_widget_single_published
    ON public.stage3_widget_configs (widget_family)
    WHERE status = 'PUBLISHED';

CREATE OR REPLACE FUNCTION public.stage3_enforce_published_widget_immutability()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('PUBLISHED', 'SCHEDULED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED') THEN
        IF NEW.widget_family IS DISTINCT FROM OLD.widget_family
           OR NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.display_priority IS DISTINCT FROM OLD.display_priority
           OR NEW.content_source IS DISTINCT FROM OLD.content_source
           OR NEW.refresh_policy IS DISTINCT FROM OLD.refresh_policy
           OR NEW.cta_config IS DISTINCT FROM OLD.cta_config
           OR NEW.privacy_rules IS DISTINCT FROM OLD.privacy_rules
           OR NEW.created_by IS DISTINCT FROM OLD.created_by
        THEN
            RAISE EXCEPTION 'Published/historical widget configuration versions are immutable.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stage3_widget_immutability ON public.stage3_widget_configs;
CREATE TRIGGER trg_stage3_widget_immutability
    BEFORE UPDATE ON public.stage3_widget_configs
    FOR EACH ROW
    EXECUTE FUNCTION public.stage3_enforce_published_widget_immutability();

DROP TRIGGER IF EXISTS trg_stage3_widget_epoch ON public.stage3_widget_configs;
CREATE TRIGGER trg_stage3_widget_epoch
    AFTER INSERT OR UPDATE OR DELETE ON public.stage3_widget_configs
    FOR EACH STATEMENT
    EXECUTE FUNCTION public.stage3_bump_runtime_epoch();

-- ---------------------------------------------------------------------------
-- 5. KliK & YAP AI Prompt Governance & Synthetic Validation
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stage3_ai_prompt_versions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    task_code text NOT NULL CHECK (btrim(task_code) <> ''),
    brand_experience text NOT NULL CHECK (brand_experience IN ('KLIK', 'YAP', 'SHARED_ML')),
    version_number integer NOT NULL DEFAULT 1 CHECK (version_number >= 1),
    status text NOT NULL DEFAULT 'DRAFT' CHECK (
        status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'SCHEDULED', 'PUBLISHED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED')
    ),
    gemini_model_locked text NOT NULL DEFAULT 'gemini-flash-latest' CHECK (
        gemini_model_locked = 'gemini-flash-latest'
    ),
    system_prompt_template text NOT NULL CHECK (btrim(system_prompt_template) <> ''),
    response_schema_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    allowed_intents jsonb NOT NULL DEFAULT '[]'::jsonb,
    confidence_threshold numeric(4,3) NOT NULL DEFAULT 0.400 CHECK (confidence_threshold >= 0.100 AND confidence_threshold <= 0.990),
    clarification_rules jsonb NOT NULL DEFAULT '{"ask_on_low_confidence": true, "never_invent_data": true}'::jsonb,
    timeout_ms integer NOT NULL DEFAULT 15000 CHECK (timeout_ms >= 1000 AND timeout_ms <= 60000),
    max_retries integer NOT NULL DEFAULT 2 CHECK (max_retries >= 0 AND max_retries <= 5),
    max_context_tokens integer NOT NULL DEFAULT 4096 CHECK (max_context_tokens >= 256 AND max_context_tokens <= 32768),
    max_response_tokens integer NOT NULL DEFAULT 1024 CHECK (max_response_tokens >= 64 AND max_response_tokens <= 8192),
    cost_guardrails jsonb NOT NULL DEFAULT '{"daily_user_cap": 100}'::jsonb,
    kill_switch_enabled boolean NOT NULL DEFAULT false,
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    change_reason text NULL,
    created_by uuid NOT NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_stage3_ai_prompt_task_version UNIQUE (task_code, version_number)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_stage3_ai_prompt_single_published
    ON public.stage3_ai_prompt_versions (task_code)
    WHERE status = 'PUBLISHED';

CREATE OR REPLACE FUNCTION public.stage3_enforce_published_ai_prompt_immutability()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('PUBLISHED', 'SCHEDULED', 'SUPERSEDED', 'ROLLED_BACK', 'ARCHIVED') THEN
        IF NEW.task_code IS DISTINCT FROM OLD.task_code
           OR NEW.brand_experience IS DISTINCT FROM OLD.brand_experience
           OR NEW.version_number IS DISTINCT FROM OLD.version_number
           OR NEW.gemini_model_locked IS DISTINCT FROM OLD.gemini_model_locked
           OR NEW.system_prompt_template IS DISTINCT FROM OLD.system_prompt_template
           OR NEW.response_schema_json IS DISTINCT FROM OLD.response_schema_json
           OR NEW.confidence_threshold IS DISTINCT FROM OLD.confidence_threshold
           OR NEW.clarification_rules IS DISTINCT FROM OLD.clarification_rules
           OR NEW.created_by IS DISTINCT FROM OLD.created_by
        THEN
            RAISE EXCEPTION 'Published/historical AI prompt versions are immutable.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stage3_ai_prompt_immutability ON public.stage3_ai_prompt_versions;
CREATE TRIGGER trg_stage3_ai_prompt_immutability
    BEFORE UPDATE ON public.stage3_ai_prompt_versions
    FOR EACH ROW
    EXECUTE FUNCTION public.stage3_enforce_published_ai_prompt_immutability();

CREATE TABLE IF NOT EXISTS public.stage3_ai_prompt_test_cases (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    prompt_id uuid NOT NULL REFERENCES public.stage3_ai_prompt_versions(id) ON DELETE CASCADE,
    case_name text NOT NULL,
    synthetic_input jsonb NOT NULL DEFAULT '{}'::jsonb,
    expected_schema_keys jsonb NOT NULL DEFAULT '[]'::jsonb,
    last_validation_passed boolean NULL,
    last_validation_errors jsonb NOT NULL DEFAULT '[]'::jsonb,
    last_run_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 6. Stage 1B Saved Meals & Personalization Preferences Tables
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.nutrition_saved_meals (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    submission_id uuid NULL,
    request_fingerprint text NULL,
    name text NOT NULL CHECK (btrim(name) <> ''),
    default_meal_type text NOT NULL CHECK (default_meal_type IN ('breakfast', 'lunch', 'dinner', 'snacks')),
    items jsonb NOT NULL DEFAULT '[]'::jsonb,
    value_source text NOT NULL DEFAULT 'manual',
    image_ref text NULL,
    use_count integer NOT NULL DEFAULT 0 CHECK (use_count >= 0),
    last_used_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz NULL
);

ALTER TABLE public.nutrition_saved_meals
    ADD COLUMN IF NOT EXISTS submission_id uuid NULL,
    ADD COLUMN IF NOT EXISTS request_fingerprint text NULL,
    ADD COLUMN IF NOT EXISTS use_count integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS last_used_at timestamptz NULL;

CREATE INDEX IF NOT EXISTS idx_nutrition_saved_meals_user
    ON public.nutrition_saved_meals (user_id, updated_at DESC)
    WHERE deleted_at IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_nutrition_saved_meals_user_submission
    ON public.nutrition_saved_meals (user_id, submission_id)
    WHERE submission_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.nutrition_personalization_preferences (
    user_id uuid PRIMARY KEY,
    personalization_enabled boolean NOT NULL DEFAULT true,
    dietary_preferences jsonb NOT NULL DEFAULT '{}'::jsonb,
    snoozed_until_by_pattern jsonb NOT NULL DEFAULT '{}'::jsonb,
    suppressed_patterns jsonb NOT NULL DEFAULT '[]'::jsonb,
    timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.nutrition_personalization_preferences
    ADD COLUMN IF NOT EXISTS version_lock integer NOT NULL DEFAULT 1;

-- ---------------------------------------------------------------------------
-- 7. Push Token Physical-Device Uniqueness & Safe Ownership-Tracked Extensions
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    col_rec record;
BEGIN
    IF to_regclass('public.ap_push_tokens') IS NOT NULL THEN
        DELETE FROM public.ap_push_tokens a
        USING public.ap_push_tokens b
        WHERE a.token = b.token
          AND (a.updated_at, a.created_at, a.id::text) < (b.updated_at, b.created_at, b.id::text);

        IF NOT EXISTS (
            SELECT 1 FROM pg_indexes
            WHERE schemaname = 'public' AND indexname = 'uq_stage3_ap_push_tokens_token'
        ) THEN
            CREATE UNIQUE INDEX uq_stage3_ap_push_tokens_token
                ON public.ap_push_tokens (token);
            INSERT INTO public.stage3_migration_owned_columns (table_name, column_name)
            VALUES ('public.ap_push_tokens', '__index__:uq_stage3_ap_push_tokens_token')
            ON CONFLICT DO NOTHING;
        END IF;
    END IF;

    IF to_regclass('public.reminder_preferences') IS NOT NULL THEN
        FOR col_rec IN
            SELECT * FROM (VALUES
                ('meal_reminders_json', 'jsonb NOT NULL DEFAULT ''{}''::jsonb'),
                ('quiet_hours_start', 'integer NOT NULL DEFAULT 21'),
                ('quiet_hours_end', 'integer NOT NULL DEFAULT 8'),
                ('channel_preferences', 'jsonb NOT NULL DEFAULT ''{"push": true, "in_app": true, "local": true, "widget_cta": true}''::jsonb'),
                ('stage3_updated_version', 'integer NOT NULL DEFAULT 1')
            ) AS cols(col_name, col_def)
        LOOP
            IF NOT EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public'
                  AND table_name = 'reminder_preferences'
                  AND column_name = col_rec.col_name
            ) THEN
                EXECUTE format('ALTER TABLE public.reminder_preferences ADD COLUMN %I %s', col_rec.col_name, col_rec.col_def);
                INSERT INTO public.stage3_migration_owned_columns (table_name, column_name)
                VALUES ('reminder_preferences', col_rec.col_name)
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    IF to_regclass('public.challenges') IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public'
              AND table_name = 'challenges'
              AND column_name = 'stage3_widget_style'
        ) THEN
            ALTER TABLE public.challenges
                ADD COLUMN stage3_widget_style jsonb NOT NULL DEFAULT '{}'::jsonb;
            INSERT INTO public.stage3_migration_owned_columns (table_name, column_name)
            VALUES ('challenges', 'stage3_widget_style')
            ON CONFLICT DO NOTHING;
        END IF;
    END IF;
END $$;
