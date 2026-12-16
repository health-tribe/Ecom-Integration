-- Run ONLY after the base rotation migration has been installed.
-- Owner/role separation MUST be executed by a trusted DBA before granting EXECUTE.
-- This file replaces the fail-closed guard and activation routine.
BEGIN;

CREATE OR REPLACE FUNCTION public.chia_rotation_binding_guard()
RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id
       OR NEW.mobile_digest IS DISTINCT FROM OLD.mobile_digest
       OR NEW.old_cognito_sub IS DISTINCT FROM OLD.old_cognito_sub
       OR NEW.old_cognito_username IS DISTINCT FROM OLD.old_cognito_username
       OR NEW.new_cognito_username IS DISTINCT FROM OLD.new_cognito_username
       OR NEW.verified_send_id IS DISTINCT FROM OLD.verified_send_id
       OR NEW.verified_attempt_id IS DISTINCT FROM OLD.verified_attempt_id
       OR (OLD.new_cognito_sub IS NOT NULL AND NEW.new_cognito_sub IS DISTINCT FROM OLD.new_cognito_sub)
    THEN RAISE EXCEPTION 'rotation binding immutable' USING ERRCODE='23514'; END IF;

    IF OLD.state='active' AND NEW IS DISTINCT FROM OLD THEN
        RAISE EXCEPTION 'activated rotation immutable' USING ERRCODE='23514';
    END IF;

    -- Only a SECURITY DEFINER function *owned by a non-login isolation role*
    -- may perform the two activation transitions. Ordinary app sessions cannot
    -- become this current_user; ownership and membership audits are mandatory.
    IF NEW.state IN ('activating','active') AND OLD.state IS DISTINCT FROM NEW.state
       AND current_user <> 'Health_tribe_00'
    THEN RAISE EXCEPTION 'rotation activation not authorized' USING ERRCODE='42501';
    END IF;

    IF NEW.state IS DISTINCT FROM OLD.state AND NOT (
       (OLD.state='reserved' AND NEW.state IN ('creating','failed')) OR
       (OLD.state='creating' AND NEW.state IN ('created','uncertain','failed')) OR
       (OLD.state='uncertain' AND NEW.state IN ('created','failed')) OR
       (OLD.state='created' AND NEW.state IN ('activating','failed')) OR
       (OLD.state='activating' AND NEW.state IN ('active','uncertain'))
    ) THEN RAISE EXCEPTION 'invalid rotation state transition' USING ERRCODE='23514'; END IF;

    IF NEW.state IN ('created','activating','active') AND NEW.new_cognito_sub IS NULL THEN
        RAISE EXCEPTION 'missing replacement subject' USING ERRCODE='23514';
    END IF;
    NEW.updated_at=clock_timestamp();
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.chia_activate_cognito_rotation(p_rotation_id uuid, p_new_sub text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog, public
AS $$
DECLARE
    r public.cognito_identity_rotations%ROWTYPE;
    v_owner uuid;
BEGIN
    -- Prevent accidental deployment where SECURITY DEFINER is still app-owned.
    IF current_user <> 'Health_tribe_00' THEN
        RAISE EXCEPTION 'identity owner role not configured' USING ERRCODE='42501';
    END IF;
    IF p_new_sub IS NULL OR length(p_new_sub)=0 THEN
        RAISE EXCEPTION 'missing subject' USING ERRCODE='23514';
    END IF;

    SELECT * INTO r FROM public.cognito_identity_rotations
    WHERE id=p_rotation_id FOR UPDATE;
    IF NOT FOUND OR r.state <> 'created' OR r.new_cognito_sub IS DISTINCT FROM p_new_sub
    THEN RAISE EXCEPTION 'rotation not ready' USING ERRCODE='23514'; END IF;

    -- OTP proof was reserved atomically; verify the binding still exists.
    IF NOT EXISTS (
        SELECT 1 FROM public.otp_auth_verified_attempts a
        WHERE a.id=r.verified_attempt_id AND a.send_id=r.verified_send_id
          AND a.canonical_user_id=r.canonical_user_id
          AND a.mobile_digest=r.mobile_digest
          AND a.cognito_sub=r.old_cognito_sub
          AND a.consumed_at IS NOT NULL
    ) THEN RAISE EXCEPTION 'rotation proof binding missing' USING ERRCODE='23514'; END IF;

    SELECT user_id INTO v_owner FROM public.auth_identities
    WHERE provider='cognito' AND user_id=r.canonical_user_id
      AND provider_user_id=r.old_cognito_sub FOR UPDATE;
    IF NOT FOUND OR v_owner IS DISTINCT FROM r.canonical_user_id THEN
        RAISE EXCEPTION 'legacy mapping changed' USING ERRCODE='23514'; END IF;

    IF EXISTS(SELECT 1 FROM public.auth_identities WHERE provider='cognito' AND provider_user_id=p_new_sub)
    THEN RAISE EXCEPTION 'replacement subject already mapped' USING ERRCODE='23505'; END IF;

    UPDATE public.cognito_identity_rotations SET state='activating' WHERE id=p_rotation_id;
    UPDATE public.auth_identities SET provider_user_id=p_new_sub, updated_at=clock_timestamp()
    WHERE provider='cognito' AND user_id=r.canonical_user_id AND provider_user_id=r.old_cognito_sub;
    IF NOT FOUND THEN RAISE EXCEPTION 'identity mapping activation failed' USING ERRCODE='23514'; END IF;
    UPDATE public.cognito_identity_rotations SET state='active', activated_at=clock_timestamp()
    WHERE id=p_rotation_id AND state='activating';
    IF NOT FOUND THEN RAISE EXCEPTION 'rotation activation failed' USING ERRCODE='23514'; END IF;
    RETURN r.canonical_user_id;
END;
$$;

REVOKE ALL ON FUNCTION public.chia_activate_cognito_rotation(uuid,text) FROM PUBLIC;
COMMIT;
