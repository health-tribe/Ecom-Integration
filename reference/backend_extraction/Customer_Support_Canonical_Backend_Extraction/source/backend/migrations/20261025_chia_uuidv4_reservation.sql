BEGIN;

-- CHIA: standardize new Cognito rotation usernames to ht-<UUIDv4>.
-- Preserve OTP proof validation and existing reservations.

CREATE OR REPLACE FUNCTION public.chia_reserve_verified_rotation(
    p_verified_attempt_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_proof record;
    v_rotation_id uuid;
    v_new_username text;
BEGIN
    IF current_user <> 'Health_tribe_00' THEN
        RAISE EXCEPTION 'identity owner not configured'
            USING ERRCODE = '42501';
    END IF;

    -- Lock the authoritative verification generation and identity.
    SELECT
        a.id AS attempt_id,
        a.send_id,
        a.mobile_digest,
        a.canonical_user_id,
        a.cognito_sub AS old_sub,
        COALESCE(
            NULLIF(ai.email, ''),
            mp.username,
            a.cognito_sub
        ) AS old_username
    INTO v_proof
    FROM public.otp_auth_verified_attempts a
    JOIN public.otp_auth_login_sends s
      ON s.id = a.send_id
    JOIN public.auth_identities ai
      ON ai.provider = 'cognito'
     AND ai.user_id = a.canonical_user_id
     AND ai.provider_user_id = a.cognito_sub
    JOIN public.profiles p
      ON p.id = a.canonical_user_id
    LEFT JOIN public.otp_mobile_provisioning mp
      ON mp.canonical_user_id = a.canonical_user_id
     AND mp.cognito_sub = a.cognito_sub
    WHERE a.id = p_verified_attempt_id
      AND a.purpose = 'mobile_login'
      AND s.purpose = 'mobile_login'
      AND s.state = 'verified'
      AND s.mobile_digest = a.mobile_digest
      AND a.consumed_at IS NULL
      AND a.expires_at > clock_timestamp()
      AND s.expires_at > clock_timestamp()
      AND p.is_deleted IS FALSE
      AND p.is_deactivated IS FALSE
    FOR UPDATE OF a;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'verified reservation proof unavailable'
            USING ERRCODE = '23514';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.otp_auth_grants
        WHERE verified_attempt_id = v_proof.attempt_id
    ) THEN
        RAISE EXCEPTION 'OTP proof already allocated'
            USING ERRCODE = '23514';
    END IF;

    v_new_username :=
        'ht-' || gen_random_uuid()::text;

    -- Existing function atomically inserts the reservation and consumes
    -- the verified proof. Its insert guard and replay trigger remain active.
    v_rotation_id := public.chia_reserve_cognito_rotation(
        v_proof.canonical_user_id,
        v_proof.mobile_digest,
        v_proof.old_sub,
        v_proof.old_username,
        v_new_username,
        v_proof.send_id,
        v_proof.attempt_id
    );

    RETURN v_rotation_id;
END;
$$;

REVOKE ALL ON FUNCTION public.chia_reserve_verified_rotation(uuid) FROM PUBLIC;
COMMIT;
