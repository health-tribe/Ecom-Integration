-- UAT ONLY: reviewed identity and Lambda PostgreSQL role.
-- Lambda PostgreSQL role verified: healthtribe_otp_lambda_uat.
-- Apply only to verified UAT database htpostgres17 on health-tribe-db.

-- Apply only after confirming the production API and Lambda DB roles.
-- Separate evidence from MSG91/mobile_login proofs. No modification to otp_auth_* tables.
BEGIN;
CREATE TABLE IF NOT EXISTS public.apple_review_login_attempts (
 id uuid PRIMARY KEY,
 canonical_user_id uuid NOT NULL REFERENCES public.profiles(id),
 cognito_sub text NOT NULL,
 mobile_digest char(64) NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 failures integer NOT NULL DEFAULT 0 CHECK (failures BETWEEN 0 AND 5),
 verified_at timestamptz,
 consumed_at timestamptz
);
CREATE INDEX IF NOT EXISTS apple_review_attempts_by_owner ON public.apple_review_login_attempts(canonical_user_id, created_at DESC);
CREATE TABLE IF NOT EXISTS public.apple_review_cognito_grants (
 challenge_id uuid PRIMARY KEY REFERENCES public.otp_auth_challenges(id),
 attempt_id uuid NOT NULL UNIQUE REFERENCES public.apple_review_login_attempts(id),
 canonical_user_id uuid NOT NULL REFERENCES public.profiles(id),
 cognito_sub text NOT NULL,
 pool_id text NOT NULL,
 client_id text NOT NULL,
 secret_digest char(64) NOT NULL,
 expires_at timestamptz NOT NULL,
 consumed_at timestamptz
);
CREATE OR REPLACE FUNCTION public.consume_apple_review_grant(
 p_challenge_id uuid, p_digest char(64), p_pool text,
 p_client text, p_username text, p_sub text, p_nonce text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
 UPDATE public.apple_review_cognito_grants g SET consumed_at=clock_timestamp()
 FROM public.otp_auth_challenges c, public.apple_review_login_attempts a
 WHERE g.challenge_id=p_challenge_id AND c.id=g.challenge_id AND a.id=g.attempt_id
   AND g.canonical_user_id='175801de-8ee1-4dd6-bc1b-be1298fc2ec4'::uuid
   AND a.canonical_user_id='175801de-8ee1-4dd6-bc1b-be1298fc2ec4'::uuid
   AND g.cognito_sub='e1a3ddca-1061-70d1-7611-7eeef859f6a4'
   AND p_sub='e1a3ddca-1061-70d1-7611-7eeef859f6a4'
   AND p_pool='ap-south-1_2VgUbt450'
   AND p_client='7edqre6h7kr3p8g2kubtgg3t0e'
   AND p_username='healthtribe-uat-apple-review'
   AND a.failures < 5
   AND g.consumed_at IS NULL AND g.expires_at>clock_timestamp()
   AND c.expires_at>clock_timestamp() AND a.expires_at>clock_timestamp()
   AND a.verified_at IS NOT NULL AND a.consumed_at IS NOT NULL
   AND a.canonical_user_id=g.canonical_user_id AND a.cognito_sub=g.cognito_sub
   AND c.nonce_digest=encode(public.digest(p_nonce,'sha256'),'hex')
   AND g.secret_digest=p_digest
   AND g.pool_id=p_pool AND c.pool_id=p_pool
   AND g.client_id=p_client AND c.client_id=p_client
   AND g.cognito_sub=p_sub AND c.cognito_sub=p_sub
   AND c.cognito_username=p_username
   AND EXISTS (SELECT 1 FROM public.auth_identities ai WHERE ai.provider='cognito'
      AND ai.user_id=g.canonical_user_id AND ai.provider_user_id=p_sub)
   AND EXISTS (SELECT 1 FROM public.profiles pr WHERE pr.id=g.canonical_user_id
      AND NOT pr.is_deleted AND NOT pr.is_deactivated)
   AND NOT EXISTS (SELECT 1 FROM public.account_lifecycle al WHERE al.user_id=g.canonical_user_id
      AND al.status NOT IN ('active','deletion_pending'))
 RETURNING g.challenge_id INTO v_id;
 RETURN v_id IS NOT NULL;
END; $$;
REVOKE ALL ON public.apple_review_login_attempts FROM PUBLIC;
REVOKE ALL ON public.apple_review_cognito_grants FROM PUBLIC;
REVOKE ALL ON FUNCTION public.consume_apple_review_grant(uuid,character,text,text,text,text,text) FROM PUBLIC;

-- Explicit least-privilege production grants.
-- The migration must be executed as Health_tribe_01.
DO $$
BEGIN
 IF current_user <> 'Health_tribe_01' THEN
   RAISE EXCEPTION 'Wrong migration database role';
 END IF;
END $$;

REVOKE ALL ON FUNCTION public.consume_apple_review_grant(
 uuid, character, text, text, text, text, text
) FROM PUBLIC;

GRANT SELECT, INSERT, UPDATE
ON public.apple_review_login_attempts
TO "Health_tribe_01";

GRANT SELECT, INSERT
ON public.apple_review_cognito_grants
TO "Health_tribe_01";

GRANT EXECUTE
ON FUNCTION public.consume_apple_review_grant(
 uuid, character, text, text, text, text, text
)
TO healthtribe_otp_lambda_uat;

-- No direct identity-table access granted to the Lambda.
-- No modification to ordinary MSG91 or CHIA grant functions.

COMMIT;
