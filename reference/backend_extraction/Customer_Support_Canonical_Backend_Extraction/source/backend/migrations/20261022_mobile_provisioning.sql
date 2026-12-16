-- UAT candidate only. No existing identity is migrated or overwritten.
BEGIN;
CREATE TABLE public.otp_mobile_provisioning (
  id uuid PRIMARY KEY,
  mobile_digest char(64) NOT NULL UNIQUE,
  canonical_user_id uuid NOT NULL UNIQUE REFERENCES public.profiles(id),
  username text NOT NULL UNIQUE,
  cognito_sub text UNIQUE,
  state text NOT NULL CHECK (state IN ('reserved','creating','complete','uncertain','failed')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  lease_expires_at timestamptz,
  retry_count integer NOT NULL DEFAULT 0 CHECK (retry_count BETWEEN 0 AND 10),
  last_error_code text,
  CHECK (state <> 'complete' OR cognito_sub IS NOT NULL)
);
CREATE INDEX otp_mobile_provisioning_lease_idx ON public.otp_mobile_provisioning(lease_expires_at)
  WHERE state IN ('creating','uncertain');
-- Guard the durable binding. A completed reservation cannot be recycled for a
-- different principal, owner, phone or operation; an ambiguous `creating`
-- operation must remain locked for reconciliation (no automatic re-create).
CREATE FUNCTION public.otp_mobile_provisioning_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.mobile_digest IS DISTINCT FROM OLD.mobile_digest
     OR NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id
     OR NEW.username IS DISTINCT FROM OLD.username
     OR (OLD.cognito_sub IS NOT NULL
         AND NEW.cognito_sub IS DISTINCT FROM OLD.cognito_sub) THEN
    RAISE EXCEPTION 'mobile provisioning reservation binding is immutable'
      USING ERRCODE='23514';
  END IF;
  IF OLD.state = 'complete' AND
      (NEW.state IS DISTINCT FROM OLD.state
       OR NEW.cognito_sub IS DISTINCT FROM OLD.cognito_sub) THEN
    RAISE EXCEPTION 'completed mobile provisioning cannot be reopened'
      USING ERRCODE='23514';
  END IF;
  IF NEW.state IS DISTINCT FROM OLD.state AND NOT (
       (OLD.state = 'reserved' AND NEW.state IN ('creating','failed'))
       OR (OLD.state = 'creating' AND NEW.state IN ('complete','uncertain','failed'))
       OR (OLD.state = 'uncertain' AND NEW.state IN ('complete','failed'))
       OR (OLD.state = 'failed' AND NEW.state = 'complete')
  ) THEN
    RAISE EXCEPTION 'invalid mobile provisioning transition'
      USING ERRCODE='23514';
  END IF;
  -- Accept completion only if the existing canonical mapping points to the
  -- exact returned Cognito sub. No mapping is ever inserted or reassigned here.
  IF NEW.state = 'complete' AND OLD.state IS DISTINCT FROM 'complete'
     AND NOT EXISTS (
       SELECT 1 FROM public.auth_identities ai
       WHERE ai.provider='cognito'
         AND ai.user_id=NEW.canonical_user_id
         AND ai.provider_user_id=NEW.cognito_sub
     ) THEN
    RAISE EXCEPTION 'provisioning completion requires matching Cognito identity'
      USING ERRCODE='23514';
  END IF;
  NEW.updated_at = clock_timestamp();
  RETURN NEW;
END;
$$;
CREATE TRIGGER otp_mobile_provisioning_guard_trigger
BEFORE UPDATE ON public.otp_mobile_provisioning
FOR EACH ROW EXECUTE FUNCTION public.otp_mobile_provisioning_guard();

-- Unknown Cognito outcome is NEVER permission to call create again without reconciling
-- the exact operation/username/sub and verifying that principal is not claimed elsewhere.
COMMIT;
