-- REVIEW ONLY: deploy only with the trigger gate installed and integrated tested.
-- The DB login executing this function MUST be isolated from ordinary API roles.
-- NOTE: granting EXECUTE on this function is security-sensitive. Token signature
-- verification occurs in isolated Python. DB alone cannot prove that verification.
BEGIN;
CREATE OR REPLACE FUNCTION public.chia_write_pending_login_attestation(
  p_rotation_id uuid, p_new_sub text, p_pool text, p_client text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.cognito_identity_rotations%ROWTYPE;
BEGIN
  IF current_user <> 'Health_tribe_00' THEN
    RAISE EXCEPTION 'incorrect attestor owner' USING ERRCODE='42501';
  END IF;
  IF p_pool <> 'ap-south-1_GS58zvUjh'
     OR p_client <> '53oiehd1bqdnk2esug9o6h2n0a' THEN
    RAISE EXCEPTION 'incorrect pool or client' USING ERRCODE='23514';
  END IF;
  SELECT * INTO r FROM public.cognito_identity_rotations
    WHERE id=p_rotation_id FOR UPDATE;
  IF NOT FOUND OR r.state <> 'created' OR r.new_cognito_sub IS DISTINCT FROM p_new_sub
     OR r.old_cognito_sub = p_new_sub THEN
    RAISE EXCEPTION 'rotation not ready' USING ERRCODE='23514';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.auth_identities ai
    JOIN public.user_identity_links l ON l.auth_user_id = ai.user_id AND l.is_active
    WHERE ai.provider = 'cognito' AND ai.provider_user_id = r.old_cognito_sub
      AND l.canonical_user_id = r.canonical_user_id
  ) THEN
    RAISE EXCEPTION 'old mapping mismatch' USING ERRCODE='23514';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.otp_auth_verified_attempts a
    WHERE a.id = r.verified_attempt_id
      AND a.canonical_user_id = r.canonical_user_id
      AND a.cognito_sub = r.old_cognito_sub
      AND a.mobile_digest = r.mobile_digest
      AND a.consumed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'consumed original verification missing' USING ERRCODE='23514';
  END IF;
  INSERT INTO public.chia_replacement_login_attestations(
    rotation_id, canonical_user_id, old_cognito_sub, new_cognito_sub,
    cognito_pool_id, cognito_client_id, verified_at, expires_at)
  VALUES (
    r.id, r.canonical_user_id, r.old_cognito_sub, p_new_sub,
    p_pool, p_client, clock_timestamp(), clock_timestamp() + interval '2 minutes')
  ON CONFLICT (rotation_id) DO NOTHING;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attestation already exists' USING ERRCODE='23505';
  END IF;
  RETURN true;
END;
$fn$;
ALTER FUNCTION public.chia_write_pending_login_attestation(uuid,text,text,text)
OWNER TO "Health_tribe_00";
REVOKE ALL ON FUNCTION public.chia_write_pending_login_attestation(uuid,text,text,text) FROM PUBLIC;
-- Intentionally NO GRANT here: create and test restricted attestor role separately.
COMMIT;
