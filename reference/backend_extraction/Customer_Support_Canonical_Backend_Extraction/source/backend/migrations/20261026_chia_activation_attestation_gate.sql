-- CHIA atomic activation attestation gate. DB migration REVIEW BEFORE APPLYING.
-- Installing this migration intentionally blocks ALL CHIA activations unless a
-- trusted, independently authenticated replacement-login attestation exists.
-- No attestation issuer is provided in this package.
BEGIN;

CREATE TABLE IF NOT EXISTS public.chia_replacement_login_attestations (
  rotation_id uuid PRIMARY KEY REFERENCES public.cognito_identity_rotations(id),
  canonical_user_id uuid NOT NULL,
  old_cognito_sub text NOT NULL,
  new_cognito_sub text NOT NULL,
  cognito_pool_id text NOT NULL,
  cognito_client_id text NOT NULL,
  verified_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  CHECK (length(new_cognito_sub) > 0),
  CHECK (length(old_cognito_sub) > 0),
  CHECK (new_cognito_sub <> old_cognito_sub),
  CHECK (expires_at > verified_at),
  CHECK (expires_at <= verified_at + interval '2 minutes')
);

REVOKE ALL ON TABLE public.chia_replacement_login_attestations FROM PUBLIC;
-- Deliberately do not grant INSERT to the API, Lambda provisioning role,
-- healthtribe_identity_executor or an externally authenticated DB login.
-- A *separate* attestor writer role + verified transaction are required later.
GRANT SELECT, UPDATE ON public.chia_replacement_login_attestations TO "Health_tribe_00";

CREATE OR REPLACE FUNCTION public.chia_require_login_attestation_on_activation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $gate$
DECLARE
  v_consumed integer;
BEGIN
  IF NOT (OLD.state = 'created' AND NEW.state = 'activating') THEN
    RAISE EXCEPTION 'unexpected CHIA activation gate transition' USING ERRCODE='23514';
  END IF;
  IF NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id
     OR NEW.old_cognito_sub IS DISTINCT FROM OLD.old_cognito_sub
     OR NEW.new_cognito_sub IS DISTINCT FROM OLD.new_cognito_sub THEN
    RAISE EXCEPTION 'rotation identity changed during activation' USING ERRCODE='23514';
  END IF;
  UPDATE public.chia_replacement_login_attestations a
  SET consumed_at = clock_timestamp()
  WHERE a.rotation_id = OLD.id
    AND a.canonical_user_id = OLD.canonical_user_id
    AND a.old_cognito_sub = OLD.old_cognito_sub
    AND a.new_cognito_sub = OLD.new_cognito_sub
    AND a.cognito_pool_id = 'ap-south-1_GS58zvUjh'
    AND a.cognito_client_id = '53oiehd1bqdnk2esug9o6h2n0a'
    AND a.verified_at <= clock_timestamp()
    AND a.expires_at > clock_timestamp()
    AND a.consumed_at IS NULL;
  GET DIAGNOSTICS v_consumed = ROW_COUNT;
  IF v_consumed <> 1 THEN
    RAISE EXCEPTION 'verified replacement login attestation required' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$gate$;

ALTER FUNCTION public.chia_require_login_attestation_on_activation() OWNER TO "Health_tribe_00";
REVOKE ALL ON FUNCTION public.chia_require_login_attestation_on_activation() FROM PUBLIC;

DROP TRIGGER IF EXISTS chia_rotation_login_attestation_guard ON public.cognito_identity_rotations;
CREATE TRIGGER chia_rotation_login_attestation_guard
BEFORE UPDATE OF state ON public.cognito_identity_rotations
FOR EACH ROW
WHEN (OLD.state = 'created' AND NEW.state = 'activating')
EXECUTE FUNCTION public.chia_require_login_attestation_on_activation();

COMMIT;
