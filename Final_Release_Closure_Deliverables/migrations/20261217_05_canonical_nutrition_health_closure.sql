-- Canonical Backend Final Closure: Additive Nutrition, Meal Plans, Grocery Lists,
-- Health Sync Hub Provenance, and Running Metadata Migration.
-- Safe, additive, idempotent, and reversible via 20261217_05_canonical_nutrition_health_closure_down.sql.

-- 1. Nutrition Diary idempotency & quantity metadata
ALTER TABLE public.nutrition_diary
    ADD COLUMN IF NOT EXISTS client_entry_id text,
    ADD COLUMN IF NOT EXISTS quantity numeric,
    ADD COLUMN IF NOT EXISTS unit text,
    ADD COLUMN IF NOT EXISTS serving_description text;

CREATE UNIQUE INDEX IF NOT EXISTS uq_nutrition_diary_user_client_entry
    ON public.nutrition_diary (user_id, client_entry_id)
    WHERE client_entry_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_nutrition_diary_user_date_meal
    ON public.nutrition_diary (user_id, date DESC, meal_type);

-- 2. 7-Day Meal Plans (strictly separated from nutrition_diary & challenges)
CREATE TABLE IF NOT EXISTS public.nutrition_meal_plans (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    plan_id text NOT NULL CHECK (btrim(plan_id) <> ''),
    version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
    title text,
    target_daily_calories integer CHECK (
        target_daily_calories IS NULL
        OR (target_daily_calories >= 800 AND target_daily_calories <= 5000)
    ),
    days_json jsonb NOT NULL DEFAULT '[]'::jsonb,
    is_confirmed boolean NOT NULL DEFAULT false,
    is_cancelled boolean NOT NULL DEFAULT false,
    is_limited_by_constraints boolean NOT NULL DEFAULT false,
    constraint_notice text,
    sync_state text NOT NULL DEFAULT 'synced',
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_nutrition_meal_plans_user_plan UNIQUE (user_id, plan_id)
);

CREATE INDEX IF NOT EXISTS idx_nutrition_meal_plans_user_updated
    ON public.nutrition_meal_plans (user_id, is_cancelled, updated_at DESC);

ALTER TABLE public.nutrition_meal_plans ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nutrition_meal_plans FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.nutrition_meal_plans FROM %I', api_role);
    END LOOP;
END $$;

-- 3. Consolidated Grocery Lists bound strictly to (user_id, plan_id, plan_version)
CREATE TABLE IF NOT EXISTS public.nutrition_grocery_lists (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    plan_id text NOT NULL CHECK (btrim(plan_id) <> ''),
    plan_version integer NOT NULL DEFAULT 1 CHECK (plan_version >= 1),
    categories_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    sync_state text NOT NULL DEFAULT 'synced',
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_nutrition_grocery_lists_user_plan_ver UNIQUE (user_id, plan_id, plan_version)
);

CREATE INDEX IF NOT EXISTS idx_nutrition_grocery_lists_user_plan
    ON public.nutrition_grocery_lists (user_id, plan_id, plan_version DESC);

ALTER TABLE public.nutrition_grocery_lists ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nutrition_grocery_lists FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.nutrition_grocery_lists FROM %I', api_role);
    END LOOP;
END $$;

-- 4. Health Vitals Source Provenance, Recording Method & Sleep Stage Columns
ALTER TABLE public.user_vitals
    ADD COLUMN IF NOT EXISTS day_key date,
    ADD COLUMN IF NOT EXISTS source_name text,
    ADD COLUMN IF NOT EXISTS source_id text,
    ADD COLUMN IF NOT EXISTS device_model text,
    ADD COLUMN IF NOT EXISTS recording_method text NOT NULL DEFAULT 'unknown',
    ADD COLUMN IF NOT EXISTS is_manual boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS is_multi_source boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS verified_value double precision,
    ADD COLUMN IF NOT EXISTS manual_value double precision DEFAULT 0,
    ADD COLUMN IF NOT EXISTS unknown_aggregate_value double precision DEFAULT 0,
    ADD COLUMN IF NOT EXISTS source_apps jsonb NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS contributions_by_metric jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS raw_contributions_by_metric jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS sleep_stages jsonb,
    ADD COLUMN IF NOT EXISTS sleep_session_count integer,
    ADD COLUMN IF NOT EXISTS timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

UPDATE public.user_vitals
SET is_manual = true,
    recording_method = CASE WHEN recording_method = 'unknown' THEN 'manual' ELSE recording_method END
WHERE LOWER(source) IN ('manual', 'fitness_manual')
  AND is_manual = false;

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_vitals_user_metric_day_source
    ON public.user_vitals (user_id, metric_type, day_key, source)
    WHERE day_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_user_vitals_user_day_metric
    ON public.user_vitals (user_id, day_key, metric_type)
    WHERE day_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_user_vitals_user_source_recorded
    ON public.user_vitals (user_id, source, recorded_at DESC);

-- 5. Health Sync Hub Normalized Daily Snapshots
CREATE TABLE IF NOT EXISTS public.health_sync_snapshots (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    day_key date NOT NULL,
    provider text NOT NULL DEFAULT 'apple_health',
    timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    summary_json jsonb NOT NULL DEFAULT '{}'::jsonb,
    is_multi_source boolean NOT NULL DEFAULT false,
    source_apps jsonb NOT NULL DEFAULT '[]'::jsonb,
    contributions_by_metric jsonb NOT NULL DEFAULT '{}'::jsonb,
    raw_contributions_by_metric jsonb NOT NULL DEFAULT '{}'::jsonb,
    last_synced_at timestamptz NOT NULL DEFAULT now(),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_health_sync_snapshots_user_day UNIQUE (user_id, day_key)
);

CREATE INDEX IF NOT EXISTS idx_health_sync_snapshots_user_day
    ON public.health_sync_snapshots (user_id, day_key DESC);

ALTER TABLE public.health_sync_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.health_sync_snapshots FROM PUBLIC;
DO $$
DECLARE api_role text;
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    LOOP
        EXECUTE format('REVOKE ALL ON public.health_sync_snapshots FROM %I', api_role);
    END LOOP;
END $$;

-- 6. Ensure running_sessions metadata column exists for invalidation audit compatibility
ALTER TABLE public.running_sessions
    ADD COLUMN IF NOT EXISTS metadata jsonb NOT NULL DEFAULT '{}'::jsonb;

-- 7. Ensure auth.users columns required by local_auth & mobile OTP verification exist idempotently
DO $$
BEGIN
    IF to_regclass('auth.users') IS NOT NULL THEN
        ALTER TABLE auth.users
            ADD COLUMN IF NOT EXISTS aud text,
            ADD COLUMN IF NOT EXISTS role text,
            ADD COLUMN IF NOT EXISTS encrypted_password text,
            ADD COLUMN IF NOT EXISTS email_confirmed_at timestamptz,
            ADD COLUMN IF NOT EXISTS raw_app_meta_data jsonb DEFAULT '{}'::jsonb,
            ADD COLUMN IF NOT EXISTS updated_at timestamptz DEFAULT now();
    END IF;
END $$;
