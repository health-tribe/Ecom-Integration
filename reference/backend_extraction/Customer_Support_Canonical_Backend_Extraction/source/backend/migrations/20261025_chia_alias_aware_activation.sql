-- HealthTribe CHIA: alias-aware subject activation.
-- Execute in a controlled UAT migration session as the trusted migration owner.
-- This does not create, disable or delete any Cognito principal.
BEGIN;

CREATE OR REPLACE FUNCTION public.chia_activate_cognito_rotation(
    p_rotation_id uuid,
    p_new_sub text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    r public.cognito_identity_rotations%ROWTYPE;
    v_identity_user uuid;
    v_count integer;
BEGIN
    IF current_user <> 'Health_tribe_00' THEN
        RAISE EXCEPTION 'identity owner role not configured' USING ERRCODE='42501';
    END IF;
    IF nullif(p_new_sub, '') IS NULL THEN
        RAISE EXCEPTION 'missing subject' USING ERRCODE='23514';
    END IF;

    SELECT * INTO r
    FROM public.cognito_identity_rotations
    WHERE id = p_rotation_id
    FOR UPDATE;
    IF NOT FOUND OR r.state <> 'created'
       OR r.new_cognito_sub IS DISTINCT FROM p_new_sub THEN
        RAISE EXCEPTION 'rotation not ready' USING ERRCODE='23514';
    END IF;

    -- Serialize mapping work by canonical owner, regardless of alias UUID.
    PERFORM 1 FROM public.profiles p
    WHERE p.id = r.canonical_user_id
      AND p.is_deleted = false
      AND p.is_deactivated = false
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'canonical owner inactive or missing' USING ERRCODE='23514';
    END IF;

    PERFORM 1 FROM public.user_identity_links l
    WHERE l.auth_user_id = r.canonical_user_id
      AND l.canonical_user_id = r.canonical_user_id
      AND l.is_active = true
    FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'canonical owner self-link missing' USING ERRCODE='23514';
    END IF;

    -- Fresh, consumed OTP proof must be bound to this exact old subject.
    PERFORM 1 FROM public.otp_auth_verified_attempts a
    WHERE a.id = r.verified_attempt_id
      AND a.send_id = r.verified_send_id
      AND a.canonical_user_id = r.canonical_user_id
      AND a.mobile_digest = r.mobile_digest
      AND a.cognito_sub = r.old_cognito_sub
      AND a.consumed_at IS NOT NULL
    FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'rotation proof binding missing' USING ERRCODE='23514';
    END IF;

    -- Reject duplicate Cognito subjects in the canonical identity family.
    -- This also prevents accidentally consolidating two real accounts.
    SELECT count(*) INTO v_count
    FROM public.auth_identities ai
    JOIN public.user_identity_links l ON l.auth_user_id = ai.user_id
    WHERE ai.provider = 'cognito'
      AND l.canonical_user_id = r.canonical_user_id
      AND l.is_active = true;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'ambiguous canonical Cognito identity' USING ERRCODE='23514';
    END IF;

    -- Lock the exact original identity row and its active canonical link.
    SELECT ai.user_id INTO STRICT v_identity_user
    FROM public.auth_identities ai
    JOIN public.user_identity_links l ON l.auth_user_id = ai.user_id
    JOIN public.profiles p ON p.id = ai.user_id
    WHERE ai.provider = 'cognito'
      AND ai.provider_user_id = r.old_cognito_sub
      AND l.canonical_user_id = r.canonical_user_id
      AND l.is_active = true
      AND p.is_deleted = false
      AND p.is_deactivated = false
    FOR UPDATE OF ai, l;

    IF EXISTS (
        SELECT 1 FROM public.auth_identities ai
        WHERE ai.provider = 'cognito'
          AND ai.provider_user_id = p_new_sub
    ) THEN
        RAISE EXCEPTION 'replacement subject already mapped' USING ERRCODE='23505';
    END IF;

    UPDATE public.cognito_identity_rotations
    SET state = 'activating'
    WHERE id = p_rotation_id AND state = 'created';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'rotation activation conflict' USING ERRCODE='23514';
    END IF;

    UPDATE public.auth_identities
    SET provider_user_id = p_new_sub,
        updated_at = clock_timestamp()
    WHERE provider = 'cognito'
      AND user_id = v_identity_user
      AND provider_user_id = r.old_cognito_sub;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'identity mapping activation failed' USING ERRCODE='23514';
    END IF;

    UPDATE public.cognito_identity_rotations
    SET state = 'active', activated_at = clock_timestamp()
    WHERE id = p_rotation_id AND state = 'activating';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'rotation finalization failed' USING ERRCODE='23514';
    END IF;

    RETURN r.canonical_user_id;
EXCEPTION
    WHEN NO_DATA_FOUND OR TOO_MANY_ROWS THEN
        RAISE EXCEPTION 'legacy subject ownership ambiguous or missing'
            USING ERRCODE='23514';
END;
$function$;

REVOKE ALL ON FUNCTION public.chia_activate_cognito_rotation(uuid,text) FROM PUBLIC;
COMMIT;
