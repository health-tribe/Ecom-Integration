-- Stage 3: Reverse Migration (DOWN)
-- Cleanly removes ONLY tables, triggers, indexes, and additive columns actually owned by Stage 3.

DO $$
DECLARE
    rec record;
BEGIN
    IF to_regclass('public.stage3_migration_owned_columns') IS NOT NULL THEN
        FOR rec IN
            SELECT table_name, column_name
            FROM public.stage3_migration_owned_columns
            WHERE owned_by_migration = '20261217_01_stage3_dynamic_configuration'
        LOOP
            IF rec.column_name LIKE '__index__:%' THEN
                EXECUTE format(
                    'DROP INDEX IF EXISTS public.%I',
                    substring(rec.column_name from 11)
                );
            ELSIF to_regclass('public.' || rec.table_name) IS NOT NULL THEN
                EXECUTE format(
                    'ALTER TABLE public.%I DROP COLUMN IF EXISTS %I',
                    rec.table_name,
                    rec.column_name
                );
            END IF;
        END LOOP;
    END IF;
END $$;

DROP TABLE IF EXISTS public.nutrition_personalization_preferences;
DROP TABLE IF EXISTS public.nutrition_saved_meals;
DROP TABLE IF EXISTS public.stage3_ai_prompt_test_cases;
DROP TRIGGER IF EXISTS trg_stage3_ai_prompt_immutability ON public.stage3_ai_prompt_versions;
DROP FUNCTION IF EXISTS public.stage3_enforce_published_ai_prompt_immutability();
DROP TABLE IF EXISTS public.stage3_ai_prompt_versions;
DROP TRIGGER IF EXISTS trg_stage3_widget_epoch ON public.stage3_widget_configs;
DROP TRIGGER IF EXISTS trg_stage3_widget_immutability ON public.stage3_widget_configs;
DROP FUNCTION IF EXISTS public.stage3_enforce_published_widget_immutability();
DROP TABLE IF EXISTS public.stage3_widget_configs;
DROP TABLE IF EXISTS public.stage3_notification_delivery_events;
DROP TRIGGER IF EXISTS trg_stage3_campaign_immutability ON public.stage3_notification_campaigns;
DROP FUNCTION IF EXISTS public.stage3_enforce_published_campaign_immutability();
DROP TABLE IF EXISTS public.stage3_notification_campaigns;
DROP TABLE IF EXISTS public.stage3_config_audit_log;
DROP TRIGGER IF EXISTS trg_stage3_policy_epoch ON public.stage3_config_policies;
DROP TRIGGER IF EXISTS trg_stage3_policy_immutability ON public.stage3_config_policies;
DROP FUNCTION IF EXISTS public.stage3_enforce_published_policy_immutability();
DROP TABLE IF EXISTS public.stage3_config_policies;
DROP TABLE IF EXISTS public.stage3_admin_role_assignments;
DROP TABLE IF EXISTS public.stage3_migration_owned_columns;
DROP FUNCTION IF EXISTS public.stage3_bump_runtime_epoch();
DROP TABLE IF EXISTS public.stage3_runtime_epoch;
