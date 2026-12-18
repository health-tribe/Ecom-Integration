-- Rollback for 20261218_06_phase6_recommendation_intelligence.sql

DROP TABLE IF EXISTS public.recommendation_user_suppression_state;
DROP TABLE IF EXISTS public.recommendation_events;
DROP TABLE IF EXISTS public.recommendation_items;
DROP TABLE IF EXISTS public.recommendation_decisions;

DELETE FROM public.stage3_config_policies WHERE namespace = 'recommendation';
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
            'running_ucge'
        )
    );

ALTER TABLE public.nutrition_personalization_preferences
    DROP COLUMN IF EXISTS signals_reset_at,
    DROP COLUMN IF EXISTS consent_updated_at,
    DROP COLUMN IF EXISTS dismissed_categories,
    DROP COLUMN IF EXISTS personalization_consent_granted,
    DROP COLUMN IF EXISTS commercial_recommendations_enabled;

DROP INDEX IF EXISTS uq_nutrition_grocery_lists_user_submission;
ALTER TABLE public.nutrition_grocery_lists
    DROP COLUMN IF EXISTS is_cancelled,
    DROP COLUMN IF EXISTS recalculated_from_plan_version,
    DROP COLUMN IF EXISTS request_fingerprint,
    DROP COLUMN IF EXISTS submission_id,
    DROP COLUMN IF EXISTS version;

ALTER TABLE public.nutrition_saved_meals
    DROP COLUMN IF EXISTS last_mutation_fingerprint,
    DROP COLUMN IF EXISTS last_mutation_id,
    DROP COLUMN IF EXISTS version;
