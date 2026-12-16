-- P0 candidate: additive state only. DO NOT APPLY before schema/config review.
-- No historical identities, profiles, passwords, or aliases are rewritten.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE TABLE IF NOT EXISTS public.otp_auth_challenges (
    id uuid PRIMARY KEY,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    cognito_username text NOT NULL,
    cognito_sub text NOT NULL,
    nonce_digest char(64) NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    CHECK (expires_at > created_at)
);
CREATE INDEX IF NOT EXISTS otp_auth_challenges_expiry_idx
    ON public.otp_auth_challenges (expires_at);

-- An attempt may be recorded only after an independently verified OTP response.
-- Its consume operation is atomic. A separate send/verify integration MUST create
-- these rows; never mint attempts from caller-supplied `verified=true`.
CREATE TABLE IF NOT EXISTS public.otp_auth_verified_attempts (
    id uuid PRIMARY KEY,
    mobile_digest char(64) NOT NULL,
    canonical_user_id uuid NOT NULL REFERENCES public.profiles(id),
    cognito_sub text NOT NULL,
    purpose text NOT NULL DEFAULT 'mobile_login' CHECK (purpose = 'mobile_login'),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz,
    CHECK (expires_at > created_at)
);

CREATE INDEX IF NOT EXISTS otp_auth_verified_attempts_expiry_idx
    ON public.otp_auth_verified_attempts(expires_at);

CREATE TABLE IF NOT EXISTS public.otp_auth_grants (
    id uuid PRIMARY KEY,
    challenge_id uuid NOT NULL UNIQUE REFERENCES public.otp_auth_challenges(id),
    canonical_user_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL UNIQUE REFERENCES public.otp_auth_verified_attempts(id),
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest char(64) NOT NULL,
    purpose text NOT NULL DEFAULT 'mobile_login' CHECK (purpose = 'mobile_login'),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz,
    CHECK (expires_at > created_at)
);
CREATE INDEX IF NOT EXISTS otp_auth_grants_expiry_idx
    ON public.otp_auth_grants (expires_at);

-- One-time consume is transactional. Cognito-sub binding is rechecked at redemption.
-- Binding requires an authoritative verified send and same-owner mapped Cognito subject.
-- Revalidate the mobile ownership/proof provenance in the application before issuing a grant.
CREATE OR REPLACE FUNCTION public.consume_otp_auth_grant(
    p_challenge_id uuid, p_digest char(64), p_pool_id text,
    p_client_id text, p_username text, p_sub text, p_nonce text
) RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE v_id uuid;
BEGIN
    UPDATE public.otp_auth_grants AS g SET consumed_at = clock_timestamp()
    FROM public.otp_auth_challenges AS c
    WHERE g.challenge_id = p_challenge_id
      AND c.id = g.challenge_id
      AND g.consumed_at IS NULL
      AND g.expires_at > clock_timestamp()
      AND c.expires_at > clock_timestamp()
      AND c.nonce_digest = encode(public.digest(p_nonce, 'sha256'), 'hex')
      AND EXISTS (SELECT 1 FROM public.otp_auth_verified_attempts a
                  WHERE a.id = g.verified_attempt_id
                    AND a.canonical_user_id = g.canonical_user_id
                    AND a.cognito_sub = g.cognito_sub
                    AND a.purpose = 'mobile_login'
                    AND a.consumed_at IS NOT NULL
                    AND a.expires_at > clock_timestamp())
      AND EXISTS (
        SELECT 1 FROM public.otp_auth_login_sends s
        JOIN public.otp_auth_verified_attempts a
          ON a.send_id = s.id
        WHERE a.id = g.verified_attempt_id
          AND s.mobile_digest = a.mobile_digest
          AND s.code_digest = a.code_digest
          AND s.purpose = 'mobile_login'
          AND s.state = 'verified'
          AND s.expires_at > clock_timestamp()
      )
      AND g.purpose = 'mobile_login'
      AND g.secret_digest = p_digest
      AND g.pool_id = p_pool_id AND c.pool_id = p_pool_id
      AND g.client_id = p_client_id AND c.client_id = p_client_id
      AND g.cognito_sub = p_sub AND c.cognito_sub = p_sub
      AND c.cognito_username = p_username
      AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = g.canonical_user_id
            AND NOT p.is_deleted AND NOT p.is_deactivated
      )
      AND NOT EXISTS (
          SELECT 1 FROM public.account_lifecycle l
          WHERE l.user_id = g.canonical_user_id
            AND l.status NOT IN ('active','deletion_pending')
      )
      AND EXISTS (
        SELECT 1 FROM public.auth_identities AS ai
        WHERE ai.provider = 'cognito'
          AND ai.provider_user_id = p_sub
          AND ai.user_id = g.canonical_user_id
      )
    RETURNING g.id INTO v_id;
    RETURN v_id IS NOT NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.consume_otp_auth_grant(
    uuid, character, text, text, text, text, text
) FROM PUBLIC;

ALTER FUNCTION public.consume_otp_auth_grant(
    uuid, character, text, text, text, text, text
) SECURITY DEFINER;

ALTER FUNCTION public.consume_otp_auth_grant(
    uuid, character, text, text, text, text, text
)
SET search_path = pg_catalog, pg_temp;

COMMIT;
