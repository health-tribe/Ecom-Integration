-- ENVIRONMENT: PRODUCTION; REVIEW-ONLY; DO NOT APPLY UNTIL LIVE POSTGRES INTEGRATION/GRANTS VALIDATED.
-- REVIEW / UAT ONLY. Do not apply to production without real Postgres integration tests.
-- Requires previously deployed rotation tables, challenge tables and attestation gate.
-- Must be installed with the DB owner, never with the API login.
BEGIN;
CREATE TABLE IF NOT EXISTS public.chia_pending_challenge_grants (
 challenge_id uuid PRIMARY KEY REFERENCES public.otp_auth_challenges(id),
 rotation_id uuid NOT NULL REFERENCES public.cognito_identity_rotations(id),
 verified_attempt_id uuid NOT NULL UNIQUE REFERENCES public.otp_auth_verified_attempts(id),
 answer_digest char(64) NOT NULL,
 expires_at timestamptz NOT NULL,
 consumed_at timestamptz,
 attested_at timestamptz,
 CHECK (expires_at > '-infinity'::timestamptz)
);
ALTER TABLE public.chia_pending_challenge_grants
  ADD COLUMN IF NOT EXISTS attested_at timestamptz;
REVOKE ALL ON public.chia_pending_challenge_grants FROM PUBLIC;

-- Invoke ONLY from a separate, authenticated, non-API attestor database login.
-- Caller must already have verified the second MSG91 OTP. SQL rechecks its
-- persisted verification and consumes no attempt that has been used elsewhere.
CREATE OR REPLACE FUNCTION public.chia_authorize_pending_challenge(
 p_rotation uuid, p_owner uuid, p_attempt uuid, p_challenge uuid, p_digest char(64)
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $fn$
DECLARE v_count integer;
BEGIN
 IF p_digest IS NULL OR p_digest !~ '^[0-9a-f]{64}$' THEN RETURN false; END IF;
 INSERT INTO public.chia_pending_challenge_grants
   (challenge_id,rotation_id,verified_attempt_id,answer_digest,expires_at)
 SELECT c.id,r.id,a.id,p_digest,
        LEAST(c.expires_at,a.expires_at,s.expires_at,clock_timestamp()+interval '90 seconds')
 FROM public.cognito_identity_rotations r
 JOIN public.otp_auth_verified_attempts a ON a.id=p_attempt
 JOIN public.otp_auth_login_sends s ON s.id=a.send_id
 JOIN public.otp_auth_challenges c ON c.id=p_challenge
 JOIN public.profiles p ON p.id=r.canonical_user_id
 WHERE r.id=p_rotation AND r.state='created' AND r.canonical_user_id=p_owner
   AND r.new_cognito_sub IS NOT NULL AND r.new_cognito_sub<>r.old_cognito_sub
   AND a.id<>r.verified_attempt_id AND a.canonical_user_id=r.canonical_user_id
   AND a.cognito_sub=r.old_cognito_sub AND a.mobile_digest=r.mobile_digest
   AND a.purpose='mobile_login' AND a.consumed_at IS NOT NULL
   AND a.expires_at>clock_timestamp() AND s.expires_at>clock_timestamp()
   AND s.state='verified' AND s.purpose='mobile_login'
   AND s.mobile_digest=a.mobile_digest AND s.code_digest=a.code_digest
   AND c.pool_id='ap-south-1_GS58zvUjh'
   AND c.client_id='53oiehd1bqdnk2esug9o6h2n0a'
   AND c.cognito_username=r.new_cognito_username AND c.cognito_sub=r.new_cognito_sub
   AND c.expires_at>clock_timestamp()
   AND NOT p.is_deleted AND NOT p.is_deactivated
   AND NOT EXISTS(SELECT 1 FROM public.account_lifecycle l
     WHERE l.user_id=r.canonical_user_id AND l.status NOT IN ('active','deletion_pending'))
 ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS v_count=ROW_COUNT;
 RETURN v_count=1;
END; $fn$;
ALTER FUNCTION public.chia_authorize_pending_challenge(uuid,uuid,uuid,uuid,character) OWNER TO "Health_tribe_00";
REVOKE ALL ON FUNCTION public.chia_authorize_pending_challenge(uuid,uuid,uuid,uuid,character) FROM PUBLIC;

-- This function is called only from production VerifyAuthChallengeResponse Lambda.
CREATE OR REPLACE FUNCTION public.chia_consume_pending_challenge_grant(
 p_challenge uuid,p_digest char(64),p_pool text,p_client text,
 p_username text,p_sub text,p_nonce text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $fn$
DECLARE v_count integer;
BEGIN
 IF p_pool IS DISTINCT FROM 'ap-south-1_GS58zvUjh'
   OR p_client IS DISTINCT FROM '53oiehd1bqdnk2esug9o6h2n0a'
   OR p_nonce IS NULL OR length(p_nonce)<32 THEN RETURN false; END IF;
 UPDATE public.chia_pending_challenge_grants g SET consumed_at=clock_timestamp()
 FROM public.otp_auth_challenges c, public.cognito_identity_rotations r,
      public.otp_auth_verified_attempts a, public.otp_auth_login_sends s
 WHERE g.challenge_id=p_challenge AND c.id=g.challenge_id
  AND r.id=g.rotation_id AND a.id=g.verified_attempt_id AND s.id=a.send_id
  AND r.state='created' AND r.canonical_user_id=a.canonical_user_id
  AND r.new_cognito_sub=p_sub AND r.new_cognito_username=p_username
  AND a.id<>r.verified_attempt_id AND a.cognito_sub=r.old_cognito_sub
  AND a.mobile_digest=r.mobile_digest AND a.purpose='mobile_login'
  AND a.consumed_at IS NOT NULL AND a.expires_at>clock_timestamp()
  AND s.purpose='mobile_login' AND s.state='verified'
  AND s.mobile_digest=a.mobile_digest AND s.code_digest=a.code_digest
  AND s.expires_at>clock_timestamp()
  AND g.consumed_at IS NULL AND g.expires_at>clock_timestamp()
  AND c.expires_at>clock_timestamp() AND c.pool_id=p_pool AND c.client_id=p_client
  AND c.cognito_username=p_username AND c.cognito_sub=p_sub
  AND c.nonce_digest=encode(public.digest(p_nonce,'sha256'),'hex')
  AND g.answer_digest=p_digest;
 GET DIAGNOSTICS v_count=ROW_COUNT;
 RETURN v_count=1;
END; $fn$;
ALTER FUNCTION public.chia_consume_pending_challenge_grant(uuid,character,text,text,text,text,text) OWNER TO "Health_tribe_00";
REVOKE ALL ON FUNCTION public.chia_consume_pending_challenge_grant(uuid,character,text,text,text,text,text) FROM PUBLIC;

-- A valid JWT is checked in isolated Python before this function is invoked.
-- DB additionally REQUIRES a redeemed, fresh second OTP grant and consumes its
-- attestation opportunity under the rotation row lock.
CREATE OR REPLACE FUNCTION public.chia_write_pending_login_attestation(
 p_rotation_id uuid,p_new_sub text,p_pool text,p_client text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $fn$
DECLARE r public.cognito_identity_rotations%ROWTYPE; v_count integer;
BEGIN
 IF p_pool IS DISTINCT FROM 'ap-south-1_GS58zvUjh'
  OR p_client IS DISTINCT FROM '53oiehd1bqdnk2esug9o6h2n0a' THEN RETURN false; END IF;
 SELECT * INTO r FROM public.cognito_identity_rotations
  WHERE id=p_rotation_id FOR UPDATE;
 IF NOT FOUND OR r.state<>'created' OR r.new_cognito_sub IS DISTINCT FROM p_new_sub
   OR r.old_cognito_sub=p_new_sub THEN RETURN false; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.auth_identities ai
   JOIN public.user_identity_links l ON l.auth_user_id=ai.user_id AND l.is_active
   WHERE ai.provider='cognito' AND ai.provider_user_id=r.old_cognito_sub
   AND l.canonical_user_id=r.canonical_user_id) THEN RETURN false; END IF;
 UPDATE public.chia_pending_challenge_grants g SET attested_at=clock_timestamp()
 FROM public.otp_auth_challenges c, public.otp_auth_verified_attempts a,
      public.otp_auth_login_sends s
 WHERE g.rotation_id=r.id AND c.id=g.challenge_id
  AND a.id=g.verified_attempt_id AND s.id=a.send_id
  AND a.id<>r.verified_attempt_id AND a.canonical_user_id=r.canonical_user_id
  AND a.cognito_sub=r.old_cognito_sub AND a.mobile_digest=r.mobile_digest
  AND a.consumed_at IS NOT NULL AND a.expires_at>clock_timestamp()
  AND s.state='verified' AND s.purpose='mobile_login' AND s.expires_at>clock_timestamp()
  AND s.code_digest=a.code_digest AND s.mobile_digest=a.mobile_digest
  AND c.cognito_sub=r.new_cognito_sub AND c.cognito_username=r.new_cognito_username
  AND c.pool_id=p_pool AND c.client_id=p_client AND c.expires_at>clock_timestamp()
  AND g.consumed_at IS NOT NULL AND g.consumed_at<=clock_timestamp()
  AND g.expires_at>clock_timestamp() AND g.attested_at IS NULL;
 GET DIAGNOSTICS v_count=ROW_COUNT;
 IF v_count<>1 THEN RETURN false; END IF;
 INSERT INTO public.chia_replacement_login_attestations
 (rotation_id,canonical_user_id,old_cognito_sub,new_cognito_sub,
  cognito_pool_id,cognito_client_id,verified_at,expires_at)
 VALUES(r.id,r.canonical_user_id,r.old_cognito_sub,r.new_cognito_sub,
        p_pool,p_client,clock_timestamp(),clock_timestamp()+interval '2 minutes');
 RETURN true;
END; $fn$;
ALTER FUNCTION public.chia_write_pending_login_attestation(uuid,text,text,text) OWNER TO "Health_tribe_00";
REVOKE ALL ON FUNCTION public.chia_write_pending_login_attestation(uuid,text,text,text) FROM PUBLIC;
-- NO GRANTS by default. Role-specific grants require review and isolated secrets.
COMMIT;
