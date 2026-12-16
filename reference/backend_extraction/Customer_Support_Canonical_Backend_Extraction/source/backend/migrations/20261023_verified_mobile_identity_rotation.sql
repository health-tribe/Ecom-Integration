-- CHIA UAT: verified-mobile Cognito identity rotation
-- Additive migration. Existing identities and OTP proofs remain unchanged.
-- Do not apply to production before UAT acceptance.

BEGIN;

CREATE TABLE IF NOT EXISTS public.cognito_identity_rotations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    canonical_user_id uuid NOT NULL
        REFERENCES public.profiles(id),

    mobile_digest char(64) NOT NULL,

    old_cognito_sub text NOT NULL,
    old_cognito_username text NOT NULL,

    new_cognito_sub text,
    new_cognito_username text NOT NULL,

    verified_send_id uuid NOT NULL
        REFERENCES public.otp_auth_login_sends(id),

    verified_attempt_id uuid NOT NULL UNIQUE
        REFERENCES public.otp_auth_verified_attempts(id),

    state text NOT NULL DEFAULT 'reserved'
        CHECK (state IN (
            'reserved',
            'creating',
            'created',
            'activating',
            'active',
            'uncertain',
            'failed'
        )),

    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    activated_at timestamptz,

    last_error_code text,

    CHECK (
        state NOT IN ('active')
        OR (
            new_cognito_sub IS NOT NULL
            AND verified_send_id IS NOT NULL
            AND activated_at IS NOT NULL
        )
    )
);

-- Only one unfinished rotation per canonical user.
CREATE UNIQUE INDEX IF NOT EXISTS
    cognito_rotation_one_pending_owner
ON public.cognito_identity_rotations(canonical_user_id)
WHERE state IN (
    'reserved','creating','created','activating','uncertain'
);

-- Prevent concurrent migration of the same verified mobile.
CREATE UNIQUE INDEX IF NOT EXISTS
    cognito_rotation_one_pending_mobile
ON public.cognito_identity_rotations(mobile_digest)
WHERE state IN (
    'reserved','creating','created','activating','uncertain'
);

-- One verified OTP generation cannot authorize multiple rotations.
CREATE UNIQUE INDEX IF NOT EXISTS
    cognito_rotation_unique_verified_send
ON public.cognito_identity_rotations(verified_send_id)
WHERE verified_send_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS
    cognito_rotation_unique_new_username
ON public.cognito_identity_rotations(new_cognito_username);

CREATE UNIQUE INDEX IF NOT EXISTS
    cognito_rotation_unique_new_sub
ON public.cognito_identity_rotations(new_cognito_sub)
WHERE new_cognito_sub IS NOT NULL;

-- Transaction continues with verification safeguards.

-- Additional controls must be defined before the migration is applied.
-- This draft does not yet authorize activation or subject replacement.
-- TODO: Integrate these constraints into the main BEGIN/COMMIT
-- transaction before deployment.

-- Verified mobile ownership must be checked using the actual
-- provider-verified OTP generation and canonical owner.
-- Historical verification alone must not authorize rotation.

CREATE OR REPLACE FUNCTION public.chia_rotation_proof_valid(
    p_send_id uuid,
    p_mobile_digest char(64)
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.otp_auth_login_sends s
        WHERE s.id = p_send_id
          AND s.mobile_digest = p_mobile_digest
          AND s.purpose = 'mobile_login'
          AND s.state = 'verified'
          AND s.expires_at > clock_timestamp()
    );
$$;


-- Preserve ownership and historical Cognito identity across all transitions.
CREATE FUNCTION public.chia_rotation_binding_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
AS $$
BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id
       OR NEW.mobile_digest IS DISTINCT FROM OLD.mobile_digest
       OR NEW.old_cognito_sub IS DISTINCT FROM OLD.old_cognito_sub
       OR NEW.old_cognito_username IS DISTINCT FROM OLD.old_cognito_username
       OR NEW.new_cognito_username IS DISTINCT FROM OLD.new_cognito_username
       OR NEW.verified_send_id IS DISTINCT FROM OLD.verified_send_id
       OR (
           OLD.new_cognito_sub IS NOT NULL
           AND NEW.new_cognito_sub IS DISTINCT FROM OLD.new_cognito_sub
       )
    THEN
        RAISE EXCEPTION 'Cognito rotation binding is immutable'
            USING ERRCODE = '23514';
    END IF;

    IF OLD.state = 'active'
       AND NEW IS DISTINCT FROM OLD
    THEN
        RAISE EXCEPTION 'Activated Cognito rotation is immutable'
            USING ERRCODE = '23514';
    END IF;

    -- Activation is disabled until a privileged, audited
    -- database execution path is implemented.
    IF NEW.state IN ('activating', 'active')
       AND OLD.state IS DISTINCT FROM NEW.state
    THEN
        RAISE EXCEPTION 'Cognito rotation activation disabled'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.state IS DISTINCT FROM OLD.state AND NOT (
        (OLD.state = 'reserved' AND NEW.state IN ('creating','failed'))
        OR (OLD.state = 'creating' AND NEW.state IN ('created','uncertain','failed'))
        OR (OLD.state = 'uncertain' AND NEW.state IN ('created','failed'))
        OR (OLD.state = 'created' AND NEW.state IN ('activating','failed'))
        OR (OLD.state = 'activating' AND NEW.state IN ('active','uncertain'))
    ) THEN
        RAISE EXCEPTION 'invalid Cognito rotation state transition'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.state IN ('created','activating','active')
       AND NEW.new_cognito_sub IS NULL
    THEN
        RAISE EXCEPTION 'rotation requires confirmed Cognito subject'
            USING ERRCODE = '23514';
    END IF;

    NEW.updated_at = clock_timestamp();
    RETURN NEW;
END;
$$;

CREATE TRIGGER chia_rotation_binding_guard_trigger
BEFORE UPDATE ON public.cognito_identity_rotations
FOR EACH ROW
EXECUTE FUNCTION public.chia_rotation_binding_guard();


-- A rotation reservation must reference a fresh, verified login OTP.
-- Canonical ownership must also be validated by the application.
CREATE FUNCTION public.chia_rotation_insert_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM public.otp_auth_login_sends s
        WHERE s.id = NEW.verified_send_id
          AND s.mobile_digest = NEW.mobile_digest
          AND s.purpose = 'mobile_login'
          AND s.state = 'verified'
          AND s.expires_at > clock_timestamp()
    ) THEN
        RAISE EXCEPTION 'rotation requires fresh verified OTP'
            USING ERRCODE = '23514';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.otp_auth_verified_attempts a
        JOIN public.otp_auth_login_sends s
          ON s.id = a.send_id
        WHERE a.id = NEW.verified_attempt_id
          AND a.send_id = NEW.verified_send_id
          AND a.mobile_digest = NEW.mobile_digest
          AND s.mobile_digest = NEW.mobile_digest
          AND a.canonical_user_id = NEW.canonical_user_id
          AND a.cognito_sub = NEW.old_cognito_sub
          AND a.purpose = 'mobile_login'
          AND s.purpose = 'mobile_login'
          AND s.state = 'verified'
          AND a.consumed_at IS NULL
          AND a.expires_at > clock_timestamp()
          AND s.expires_at > clock_timestamp()
    ) THEN
        RAISE EXCEPTION 'rotation OTP proof binding mismatch'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.state <> 'reserved'
       OR NEW.new_cognito_sub IS NOT NULL
       OR NEW.activated_at IS NOT NULL
    THEN
        RAISE EXCEPTION 'invalid initial rotation state'
            USING ERRCODE = '23514';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.auth_identities ai
        WHERE ai.provider = 'cognito'
          AND ai.user_id = NEW.canonical_user_id
          AND ai.provider_user_id = NEW.old_cognito_sub
    ) THEN
        RAISE EXCEPTION 'legacy Cognito identity mismatch'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER chia_rotation_insert_guard_trigger
BEFORE INSERT ON public.cognito_identity_rotations
FOR EACH ROW
EXECUTE FUNCTION public.chia_rotation_insert_guard();


-- Reserve a single verified OTP proof for identity rotation.
-- The same transaction both creates the reservation and consumes the proof.
CREATE FUNCTION public.chia_reserve_cognito_rotation(
    p_owner uuid,
    p_mobile_digest char(64),
    p_old_sub text,
    p_old_username text,
    p_new_username text,
    p_send_id uuid,
    p_attempt_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
AS $$
DECLARE
    v_rotation_id uuid;
BEGIN
    -- Lock proof before checking its state.
    PERFORM 1
    FROM public.otp_auth_verified_attempts
    WHERE id = p_attempt_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'OTP proof not found'
            USING ERRCODE = '23514';
    END IF;

    -- Prevent using a proof already committed to a normal login grant.
    IF EXISTS (
        SELECT 1 FROM public.otp_auth_grants
        WHERE verified_attempt_id = p_attempt_id
    ) THEN
        RAISE EXCEPTION 'OTP proof already allocated to login'
            USING ERRCODE = '23514';
    END IF;

    INSERT INTO public.cognito_identity_rotations (
        canonical_user_id, mobile_digest,
        old_cognito_sub, old_cognito_username,
        new_cognito_username,
        verified_send_id, verified_attempt_id
    )
    VALUES (
        p_owner, p_mobile_digest,
        p_old_sub, p_old_username,
        p_new_username,
        p_send_id, p_attempt_id
    )
    RETURNING id INTO v_rotation_id;

    UPDATE public.otp_auth_verified_attempts
    SET consumed_at = clock_timestamp()
    WHERE id = p_attempt_id
      AND consumed_at IS NULL
      AND expires_at > clock_timestamp();

    IF NOT FOUND THEN
        RAISE EXCEPTION 'OTP proof unavailable for migration'
            USING ERRCODE = '23514';
    END IF;

    RETURN v_rotation_id;
END;
$$;

-- Revoke default public EXECUTE privilege.
REVOKE ALL ON FUNCTION public.chia_reserve_cognito_rotation(
    uuid, character, text, text, text, uuid, uuid
) FROM PUBLIC;


-- Prevent an OTP proof reserved for identity rotation from
-- being allocated to a normal Cognito login grant.
CREATE FUNCTION public.chia_reject_rotation_login_grant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
AS $$
BEGIN
    -- Serialize against the reservation transaction using the
    -- same verified-attempt row lock.
    PERFORM 1
    FROM public.otp_auth_verified_attempts
    WHERE id = NEW.verified_attempt_id
    FOR UPDATE;

    IF EXISTS (
        SELECT 1
        FROM public.cognito_identity_rotations
        WHERE verified_attempt_id = NEW.verified_attempt_id
    ) THEN
        RAISE EXCEPTION 'OTP proof reserved for identity rotation'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER chia_reject_rotation_login_grant_trigger
BEFORE INSERT ON public.otp_auth_grants
FOR EACH ROW
EXECUTE FUNCTION public.chia_reject_rotation_login_grant();


-- Called only after trusted backend validation of the replacement
-- Cognito user's enabled and CONFIRMED status and exact subject.
CREATE FUNCTION public.chia_activate_cognito_rotation(
    p_rotation_id uuid,
    p_new_sub text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
AS $$
DECLARE
    r public.cognito_identity_rotations%ROWTYPE;
    v_owner uuid;
BEGIN
    SELECT * INTO r
    FROM public.cognito_identity_rotations
    WHERE id = p_rotation_id
    FOR UPDATE;

    IF NOT FOUND OR r.state <> 'created'
       OR r.new_cognito_sub IS DISTINCT FROM p_new_sub
       OR p_new_sub IS NULL OR p_new_sub = ''
    THEN
        RAISE EXCEPTION 'rotation not ready for activation'
            USING ERRCODE = '23514';
    END IF;

    -- Lock the existing canonical identity mapping.
    SELECT user_id INTO v_owner
    FROM public.auth_identities
    WHERE provider = 'cognito'
      AND user_id = r.canonical_user_id
      AND provider_user_id = r.old_cognito_sub
    FOR UPDATE;

    IF NOT FOUND OR v_owner IS DISTINCT FROM r.canonical_user_id THEN
        RAISE EXCEPTION 'legacy identity mapping changed'
            USING ERRCODE = '23514';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.auth_identities
        WHERE provider='cognito'
          AND provider_user_id=p_new_sub
    ) THEN
        RAISE EXCEPTION 'replacement subject already mapped'
            USING ERRCODE = '23505';
    END IF;


    UPDATE public.cognito_identity_rotations
       SET state='activating'
     WHERE id=p_rotation_id;

    UPDATE public.auth_identities
       SET provider_user_id=p_new_sub,
           updated_at=clock_timestamp()
     WHERE provider='cognito'
       AND user_id=r.canonical_user_id
       AND provider_user_id=r.old_cognito_sub;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'identity activation failed'
            USING ERRCODE='23514';
    END IF;

    UPDATE public.cognito_identity_rotations
       SET state='active',
           activated_at=clock_timestamp()
     WHERE id=p_rotation_id AND state='activating';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'rotation activation failed'
            USING ERRCODE='23514';
    END IF;


    RETURN r.canonical_user_id;
END;
$$;

REVOKE ALL ON FUNCTION public.chia_activate_cognito_rotation(
    uuid, text
) FROM PUBLIC;

COMMIT;
