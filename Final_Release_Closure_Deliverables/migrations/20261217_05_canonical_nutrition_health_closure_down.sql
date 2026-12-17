-- Reverse rollback for 20261217_05_canonical_nutrition_health_closure.sql
-- Preserves all pre-existing tables and rows (nutrition_diary, user_vitals, running_sessions).

DROP TABLE IF EXISTS public.health_sync_snapshots CASCADE;
DROP TABLE IF EXISTS public.nutrition_grocery_lists CASCADE;
DROP TABLE IF EXISTS public.nutrition_meal_plans CASCADE;

DROP INDEX IF EXISTS public.uq_user_vitals_user_metric_day_source;
DROP INDEX IF EXISTS public.idx_user_vitals_user_day_metric;
DROP INDEX IF EXISTS public.idx_user_vitals_user_source_recorded;

ALTER TABLE public.user_vitals
    DROP COLUMN IF EXISTS day_key,
    DROP COLUMN IF EXISTS source_name,
    DROP COLUMN IF EXISTS source_id,
    DROP COLUMN IF EXISTS device_model,
    DROP COLUMN IF EXISTS recording_method,
    DROP COLUMN IF EXISTS is_manual,
    DROP COLUMN IF EXISTS is_multi_source,
    DROP COLUMN IF EXISTS verified_value,
    DROP COLUMN IF EXISTS manual_value,
    DROP COLUMN IF EXISTS unknown_aggregate_value,
    DROP COLUMN IF EXISTS source_apps,
    DROP COLUMN IF EXISTS contributions_by_metric,
    DROP COLUMN IF EXISTS raw_contributions_by_metric,
    DROP COLUMN IF EXISTS sleep_stages,
    DROP COLUMN IF EXISTS sleep_session_count,
    DROP COLUMN IF EXISTS timezone,
    DROP COLUMN IF EXISTS updated_at;

DROP INDEX IF EXISTS public.uq_nutrition_diary_user_client_entry;
DROP INDEX IF EXISTS public.idx_nutrition_diary_user_date_meal;

ALTER TABLE public.nutrition_diary
    DROP COLUMN IF EXISTS client_entry_id;
