-- GUARDED DOWN MIGRATION FOR 20261219_15_rc4_4_2_ai_consent_and_store_review.sql
BEGIN;

DO $$
DECLARE v_cnt bigint;
BEGIN
    IF to_regclass('public.google_review_login_attempts') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.google_review_login_attempts;
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: google_review_login_attempts has % rows', v_cnt;
        END IF;
    END IF;
    IF to_regclass('public.user_purpose_consents') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_cnt FROM public.user_purpose_consents
        WHERE purpose_key IN ('ai_nutrition_processing', 'ai_health_lab_processing');
        IF v_cnt > 0 THEN
            RAISE EXCEPTION 'Rollback blocked: user_purpose_consents has % AI consent rows', v_cnt;
        END IF;
    END IF;
END $$;

DROP FUNCTION IF EXISTS public.consume_google_review_grant(uuid, character, text, text, text, text, text);
DROP TABLE IF EXISTS public.google_review_cognito_grants;
DROP TABLE IF EXISTS public.google_review_login_attempts;

ALTER TABLE public.user_purpose_consents
    DROP CONSTRAINT IF EXISTS user_purpose_consents_purpose_key_check;

ALTER TABLE public.user_purpose_consents
    ADD CONSTRAINT user_purpose_consents_purpose_key_check
    CHECK (purpose_key IN (
        'health_insights',
        'shopping_assistant',
        'commercial_recommendations',
        'promotional_notifications',
        'analytics_telemetry',
        'social_memory_tagging',
        'location_privacy_zones'
    ));

COMMIT;
