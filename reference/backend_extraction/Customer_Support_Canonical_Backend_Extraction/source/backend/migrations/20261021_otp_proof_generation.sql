-- UAT candidate: requires 20261020 migration; never execute on production before acceptance.
BEGIN;
CREATE TABLE public.otp_auth_login_sends (
  id uuid PRIMARY KEY,
  mobile_digest char(64) NOT NULL,
  purpose text NOT NULL DEFAULT 'mobile_login'
    CHECK (purpose IN ('mobile_login','mobile_link','password_recovery','account_deactivation','account_deletion')),
  state text NOT NULL
    CHECK (state IN ('sending','sent','verifying','verified','failed','uncertain','expired')),
  code_digest char(64),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL,
  CHECK (expires_at > created_at),
  CHECK (state NOT IN ('verifying','verified') OR code_digest IS NOT NULL)
);
CREATE UNIQUE INDEX otp_auth_one_active_generation
  ON public.otp_auth_login_sends(mobile_digest)
  WHERE state IN ('sending','sent','verifying');
CREATE UNIQUE INDEX otp_auth_verified_code_once
  ON public.otp_auth_login_sends(mobile_digest, code_digest)
  WHERE state='verified' AND code_digest IS NOT NULL;
CREATE INDEX otp_auth_login_sends_expiry ON public.otp_auth_login_sends(expires_at);
ALTER TABLE public.otp_auth_verified_attempts
  ADD COLUMN send_id uuid UNIQUE REFERENCES public.otp_auth_login_sends(id),
  ADD COLUMN code_digest char(64);
ALTER TABLE public.otp_auth_verified_attempts
  ADD CONSTRAINT verified_attempt_send_required
  CHECK (send_id IS NOT NULL AND code_digest IS NOT NULL);
CREATE UNIQUE INDEX otp_auth_one_code_per_phone
  ON public.otp_auth_verified_attempts(mobile_digest,code_digest);

-- An accepted code cannot become reusable by changing its state or digest.
-- Keeping verified rows until the approved retention window preserves the replay marker.
CREATE FUNCTION public.otp_auth_guard_verified_send() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  IF OLD.state = 'verified' AND (
       NEW.state IS DISTINCT FROM 'verified'
       OR NEW.mobile_digest IS DISTINCT FROM OLD.mobile_digest
       OR NEW.code_digest IS DISTINCT FROM OLD.code_digest
       OR NEW.purpose IS DISTINCT FROM OLD.purpose
       OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
     ) THEN
     RAISE EXCEPTION 'verified OTP generation is immutable' USING ERRCODE='23514';
  END IF;
  IF NEW.state = 'verified' AND OLD.state <> 'verifying' THEN
     RAISE EXCEPTION 'invalid OTP state transition' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER otp_auth_guard_verified_send_trigger
BEFORE UPDATE ON public.otp_auth_login_sends
FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_verified_send();

-- Deny deletion of accepted proofs: otherwise a replay fingerprint could be
-- removed while the sender still considers the same OTP valid. An approved
-- retention/archival design must precede any pruning of these rows.
CREATE FUNCTION public.otp_auth_guard_verified_delete() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  IF OLD.state = 'verified' THEN
    RAISE EXCEPTION 'verified OTP generation cannot be deleted'
      USING ERRCODE='23514';
  END IF;
  RETURN OLD;
END;
$$;
CREATE TRIGGER otp_auth_guard_verified_send_delete_trigger
BEFORE DELETE ON public.otp_auth_login_sends
FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_verified_delete();

-- Once an owner-bound proof has been used, neither its binding nor its
-- consumption marker may be replaced to manufacture another eligible proof.
CREATE FUNCTION public.otp_auth_guard_consumed_attempt() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.consumed_at IS NOT NULL THEN
      RAISE EXCEPTION 'consumed OTP proof cannot be deleted'
        USING ERRCODE='23514';
    END IF;
    RETURN OLD;
  END IF;
  IF OLD.consumed_at IS NOT NULL AND
     (NEW.consumed_at IS DISTINCT FROM OLD.consumed_at
      OR NEW.mobile_digest IS DISTINCT FROM OLD.mobile_digest
      OR NEW.code_digest IS DISTINCT FROM OLD.code_digest
      OR NEW.send_id IS DISTINCT FROM OLD.send_id
      OR NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id
      OR NEW.cognito_sub IS DISTINCT FROM OLD.cognito_sub
      OR NEW.purpose IS DISTINCT FROM OLD.purpose
      OR NEW.expires_at IS DISTINCT FROM OLD.expires_at) THEN
    RAISE EXCEPTION 'consumed OTP proof is immutable'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER otp_auth_guard_consumed_attempt_trigger
BEFORE UPDATE OR DELETE ON public.otp_auth_verified_attempts
FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_consumed_attempt();
COMMIT;
