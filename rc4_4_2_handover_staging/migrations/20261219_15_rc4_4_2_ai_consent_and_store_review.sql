-- Migration 20261219_15: AI processing purpose consents (nutrition vs health/lab separation)
-- and Google Play reviewer credential tracking tables + grant redemption (additive, idempotent).

BEGIN;

DO $$
DECLARE
    v_constraint text;
BEGIN
    FOR v_constraint IN
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'public.user_purpose_consents'::regclass
          AND contype = 'c'
          AND pg_get_constraintdef(oid) LIKE '%purpose_key%'
    LOOP
        EXECUTE format('ALTER TABLE public.user_purpose_consents DROP CONSTRAINT %I', v_constraint);
    END LOOP;
END $$;

ALTER TABLE public.user_purpose_consents
    ADD CONSTRAINT user_purpose_consents_purpose_key_check
    CHECK (purpose_key IN (
        'ai_nutrition_processing',
        'ai_health_lab_processing',
        'health_insights',
        'shopping_assistant',
        'commercial_recommendations',
        'promotional_notifications',
        'analytics_telemetry',
        'social_memory_tagging',
        'location_privacy_zones'
    ));

-- Dedicated Google Play reviewer OTP-independent attempt ledger (isolated from MSG91 proof ledger)
CREATE TABLE IF NOT EXISTS public.google_review_login_attempts (
    id uuid PRIMARY KEY,
    canonical_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    cognito_sub text NOT NULL,
    mobile_digest char(64) NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    failures integer NOT NULL DEFAULT 0 CHECK (failures BETWEEN 0 AND 5),
    verified_at timestamptz,
    consumed_at timestamptz
);

CREATE INDEX IF NOT EXISTS google_review_attempts_by_owner
    ON public.google_review_login_attempts (canonical_user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.google_review_cognito_grants (
    challenge_id uuid PRIMARY KEY REFERENCES public.otp_auth_challenges(id) ON DELETE CASCADE,
    attempt_id uuid NOT NULL UNIQUE REFERENCES public.google_review_login_attempts(id) ON DELETE CASCADE,
    canonical_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest char(64) NOT NULL,
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz
);

CREATE OR REPLACE FUNCTION public.consume_google_review_grant(
    p_challenge_id uuid,
    p_digest char(64),
    p_pool text,
    p_client text,
    p_username text,
    p_sub text,
    p_nonce text
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_id uuid;
BEGIN
    UPDATE public.google_review_cognito_grants g
    SET consumed_at = clock_timestamp()
    FROM public.otp_auth_challenges c, public.google_review_login_attempts a
    WHERE g.challenge_id = p_challenge_id
      AND c.id = g.challenge_id
      AND a.id = g.attempt_id
      AND a.failures < 5
      AND g.consumed_at IS NULL
      AND g.expires_at > clock_timestamp()
      AND c.expires_at > clock_timestamp()
      AND a.expires_at > clock_timestamp()
      AND a.verified_at IS NOT NULL
      AND a.consumed_at IS NOT NULL
      AND a.canonical_user_id = g.canonical_user_id
      AND a.cognito_sub = g.cognito_sub
      AND c.nonce_digest = encode(public.digest(p_nonce, 'sha256'), 'hex')
      AND g.secret_digest = p_digest
      AND g.pool_id = p_pool AND c.pool_id = p_pool
      AND g.client_id = p_client AND c.client_id = p_client
      AND g.cognito_sub = p_sub AND c.cognito_sub = p_sub
      AND c.cognito_username = p_username
      AND EXISTS (
          SELECT 1 FROM public.auth_identities ai
          WHERE ai.provider = 'cognito'
            AND ai.user_id = g.canonical_user_id
            AND ai.provider_user_id = p_sub
      )
      AND EXISTS (
          SELECT 1 FROM public.profiles pr
          WHERE pr.id = g.canonical_user_id
            AND NOT pr.is_deleted
            AND NOT pr.is_deactivated
      )
      AND NOT EXISTS (
          SELECT 1 FROM public.account_lifecycle al
          WHERE al.user_id = g.canonical_user_id
            AND al.status NOT IN ('active', 'deletion_pending')
      )
    RETURNING g.challenge_id INTO v_id;

    RETURN v_id IS NOT NULL;
END;
$$;

REVOKE ALL ON public.google_review_login_attempts FROM PUBLIC;
REVOKE ALL ON public.google_review_cognito_grants FROM PUBLIC;
REVOKE ALL ON FUNCTION public.consume_google_review_grant(uuid, character, text, text, text, text, text) FROM PUBLIC;

COMMIT;
