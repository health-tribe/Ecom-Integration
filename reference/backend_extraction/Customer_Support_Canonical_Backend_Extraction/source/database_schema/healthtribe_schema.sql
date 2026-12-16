--
-- PostgreSQL database dump
--

\restrict j07Jz2fk69kDGe2fc0ENBZaI4gEjE4K3frBiBauhDkSZpCFxEVquEV89BLqLqMu

-- Dumped from database version 17.11
-- Dumped by pg_dump version 17.11

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: auth; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA auth;


--
-- Name: extensions; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA extensions;


--
-- Name: pgcrypto; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;


--
-- Name: EXTENSION pgcrypto; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION pgcrypto IS 'cryptographic functions';


--
-- Name: uuid-ossp; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;


--
-- Name: EXTENSION "uuid-ossp"; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION "uuid-ossp" IS 'generate universally unique identifiers (UUIDs)';


--
-- Name: aal_level; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.aal_level AS ENUM (
    'aal1',
    'aal2',
    'aal3'
);


--
-- Name: code_challenge_method; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.code_challenge_method AS ENUM (
    's256',
    'plain'
);


--
-- Name: factor_status; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.factor_status AS ENUM (
    'unverified',
    'verified'
);


--
-- Name: factor_type; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.factor_type AS ENUM (
    'totp',
    'webauthn',
    'phone'
);


--
-- Name: oauth_authorization_status; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.oauth_authorization_status AS ENUM (
    'pending',
    'approved',
    'denied',
    'expired'
);


--
-- Name: oauth_client_type; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.oauth_client_type AS ENUM (
    'public',
    'confidential'
);


--
-- Name: oauth_registration_type; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.oauth_registration_type AS ENUM (
    'dynamic',
    'manual'
);


--
-- Name: oauth_response_type; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.oauth_response_type AS ENUM (
    'code'
);


--
-- Name: one_time_token_type; Type: TYPE; Schema: auth; Owner: -
--

CREATE TYPE auth.one_time_token_type AS ENUM (
    'confirmation_token',
    'reauthentication_token',
    'recovery_token',
    'email_change_token_new',
    'email_change_token_current',
    'phone_change_token'
);


--
-- Name: account_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.account_status AS ENUM (
    'active',
    'deactivated',
    'deletion_pending',
    'deletion_processing',
    'deleted',
    'erasure_complete'
);


--
-- Name: app_role; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.app_role AS ENUM (
    'admin',
    'user',
    'expert'
);


--
-- Name: deletion_request_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.deletion_request_status AS ENUM (
    'pending',
    'cancelled',
    'processing',
    'completed',
    'failed'
);


--
-- Name: erasure_task_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.erasure_task_status AS ENUM (
    'pending',
    'processing',
    'completed',
    'failed',
    'skipped'
);


--
-- Name: filter_tag_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.filter_tag_type AS ENUM (
    'SLEEP',
    'GUIDED',
    'RELAX',
    'MEDITATION',
    'FOCUS'
);


--
-- Name: follow_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.follow_status AS ENUM (
    'PENDING',
    'ACCEPTED',
    'BLOCKED'
);


--
-- Name: intensity_level_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.intensity_level_type AS ENUM (
    'LOW',
    'MEDIUM',
    'HIGH'
);


--
-- Name: issue_category_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.issue_category_type AS ENUM (
    'BUG',
    'UI_ISSUE',
    'CRASH',
    'PERFORMANCE',
    'FEATURE_REQUEST',
    'OTHER'
);


--
-- Name: issue_priority_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.issue_priority_type AS ENUM (
    'LOW',
    'MEDIUM',
    'HIGH',
    'C       
     RITICAL'
);


--
-- Name: issue_status_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.issue_status_type AS ENUM (
    'OPEN',
    'IN_PROGRESS',
    'FIXED       
     ',
    'NOT_FIXED',
    'CLOSED',
    'DUPLICATE'
);


--
-- Name: item_tag_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.item_tag_type AS ENUM (
    'WORKOUTS',
    'REHAB',
    'TOP_RATED'
);


--
-- Name: level_type_enum; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.level_type_enum AS ENUM (
    'BEGINNER',
    'INTERMEDIATE',
    'ADVANCED'
);


--
-- Name: muscle_group_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.muscle_group_type AS ENUM (
    'LEGS',
    'CHEST',
    'SHOULDER',
    'TRICEPS',
    'BACK',
    'BICEPS',
    'REST'
);


--
-- Name: split_type_enum; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.split_type_enum AS ENUM (
    'THREE_DAY_SPLIT',
    'FULL_BODY',
    'PUSH_PULL_LEGS',
    'CUSTOM'
);


--
-- Name: video_mute_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.video_mute_type AS ENUM (
    'MUTE',
    'UNMUTE'
);


--
-- Name: workout_type_tab; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.workout_type_tab AS ENUM (
    'GYM_WORKOUT',
    'WITH_WEIGHT',
    'WORKOUT',
    'FREE_WORKOUT'
);


--
-- Name: email(); Type: FUNCTION; Schema: auth; Owner: -
--

CREATE FUNCTION auth.email() RETURNS text
    LANGUAGE sql STABLE
    AS $$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.email', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'email')
  )::text
$$;


--
-- Name: FUNCTION email(); Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON FUNCTION auth.email() IS 'Deprecated. Use auth.jwt() -> ''email'' instead.';


--
-- Name: jwt(); Type: FUNCTION; Schema: auth; Owner: -
--

CREATE FUNCTION auth.jwt() RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
  select 
    coalesce(
        nullif(current_setting('request.jwt.claim', true), ''),
        nullif(current_setting('request.jwt.claims', true), '')
    )::jsonb
$$;


--
-- Name: role(); Type: FUNCTION; Schema: auth; Owner: -
--

CREATE FUNCTION auth.role() RETURNS text
    LANGUAGE sql STABLE
    AS $$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role')
  )::text
$$;


--
-- Name: FUNCTION role(); Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON FUNCTION auth.role() IS 'Deprecated. Use auth.jwt() -> ''role'' instead.';


--
-- Name: uid(); Type: FUNCTION; Schema: auth; Owner: -
--

CREATE FUNCTION auth.uid() RETURNS uuid
    LANGUAGE sql STABLE
    AS $$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;


--
-- Name: FUNCTION uid(); Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON FUNCTION auth.uid() IS 'Deprecated. Use auth.jwt() -> ''sub'' instead.';


--
-- Name: auto_enable_rls(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.auto_enable_rls() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    AS $$
DECLARE
  obj record;
BEGIN
  FOR obj IN SELECT * FROM pg_event_trigger_ddl_commands() WHERE command_tag = 'CREATE TABLE' LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY;', obj.object_identity);
  END LOOP;
END;
$$;


--
-- Name: chia_activate_cognito_rotation(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_activate_cognito_rotation(p_rotation_id uuid, p_new_sub text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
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
$$;


--
-- Name: chia_active_cognito_username(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_active_cognito_username(p_canonical_user_id uuid, p_cognito_sub text) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
    SELECT r.new_cognito_username
    FROM public.cognito_identity_rotations AS r
    WHERE r.canonical_user_id = p_canonical_user_id
      AND r.new_cognito_sub = p_cognito_sub
      AND r.state = 'active'
    ORDER BY r.activated_at DESC
    LIMIT 1;
$$;


--
-- Name: chia_authorize_pending_challenge(uuid, uuid, uuid, uuid, character); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_authorize_pending_challenge(p_rotation uuid, p_owner uuid, p_attempt uuid, p_challenge uuid, p_digest character) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $_$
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
   AND c.pool_id='ap-south-1_2VgUbt450'
   AND c.client_id='7edqre6h7kr3p8g2kubtgg3t0e'
   AND c.cognito_username=r.new_cognito_username AND c.cognito_sub=r.new_cognito_sub
   AND c.expires_at>clock_timestamp()
   AND NOT p.is_deleted AND NOT p.is_deactivated
   AND NOT EXISTS(SELECT 1 FROM public.account_lifecycle l
     WHERE l.user_id=r.canonical_user_id AND l.status NOT IN ('active','deletion_pending'))
 ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS v_count=ROW_COUNT;
 RETURN v_count=1;
END; $_$;


--
-- Name: chia_consume_pending_challenge_grant(uuid, character, text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_consume_pending_challenge_grant(p_challenge uuid, p_digest character, p_pool text, p_client text, p_username text, p_sub text, p_nonce text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE v_count integer;
BEGIN
 IF p_pool IS DISTINCT FROM 'ap-south-1_2VgUbt450'
   OR p_client IS DISTINCT FROM '7edqre6h7kr3p8g2kubtgg3t0e'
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
END; $$;


--
-- Name: chia_lookup_verified_rotation(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_lookup_verified_rotation(p_verified_attempt_id uuid) RETURNS uuid
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    v_rotation_id uuid;
BEGIN
    IF current_user <> 'Health_tribe_00' THEN
        RAISE EXCEPTION 'identity lookup owner not configured'
            USING ERRCODE = '42501';
    END IF;

    IF p_verified_attempt_id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT r.id
      INTO v_rotation_id
      FROM public.cognito_identity_rotations AS r
     WHERE r.verified_attempt_id = p_verified_attempt_id
       AND r.state IN (
           'reserved',
           'creating',
           'created',
           'uncertain',
           'activating',
           'active'
       );

    RETURN v_rotation_id;
END;
$$;


--
-- Name: chia_manual_cognito_username(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_manual_cognito_username(p_owner uuid, p_sub text) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
    SELECT m.cognito_username
    FROM public.chia_manual_identity_usernames m
    JOIN public.auth_identities a
      ON a.user_id = m.canonical_user_id
     AND a.provider = 'cognito'
     AND a.provider_user_id = m.cognito_sub
    WHERE m.canonical_user_id = p_owner
      AND m.cognito_sub = p_sub
$$;


--
-- Name: chia_reject_rotation_login_grant(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_reject_rotation_login_grant() RETURNS trigger
    LANGUAGE plpgsql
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


--
-- Name: chia_require_login_attestation_on_activation(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_require_login_attestation_on_activation() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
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
    AND a.cognito_pool_id = 'ap-south-1_2VgUbt450'
    AND a.cognito_client_id = '7edqre6h7kr3p8g2kubtgg3t0e'
    AND a.verified_at <= clock_timestamp()
    AND a.expires_at > clock_timestamp()
    AND a.consumed_at IS NULL;
  GET DIAGNOSTICS v_consumed = ROW_COUNT;
  IF v_consumed <> 1 THEN
    RAISE EXCEPTION 'verified replacement login attestation required' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: chia_reserve_cognito_rotation(uuid, character, text, text, text, uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_reserve_cognito_rotation(p_owner uuid, p_mobile_digest character, p_old_sub text, p_old_username text, p_new_username text, p_send_id uuid, p_attempt_id uuid) RETURNS uuid
    LANGUAGE plpgsql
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


--
-- Name: chia_reserve_verified_rotation(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_reserve_verified_rotation(p_verified_attempt_id uuid) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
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


--
-- Name: chia_rotation_binding_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_rotation_binding_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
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


--
-- Name: chia_rotation_insert_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_rotation_insert_guard() RETURNS trigger
    LANGUAGE plpgsql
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


--
-- Name: chia_rotation_proof_valid(uuid, character); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_rotation_proof_valid(p_send_id uuid, p_mobile_digest character) RETURNS boolean
    LANGUAGE sql STABLE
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


--
-- Name: chia_transition_cognito_rotation(uuid, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_transition_cognito_rotation(p_rotation_id uuid, p_expected text, p_next text, p_sub text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE v_count integer;
BEGIN
    IF current_user <> 'Health_tribe_00' THEN
        RAISE EXCEPTION 'identity owner not configured' USING ERRCODE='42501';
    END IF;
    IF NOT ((p_expected='reserved' AND p_next='creating' AND p_sub IS NULL)
        OR (p_expected='creating' AND p_next='uncertain' AND p_sub IS NULL)
        OR (p_expected='creating' AND p_next='created' AND nullif(p_sub,'') IS NOT NULL)
        OR (p_expected='uncertain' AND p_next='created' AND nullif(p_sub,'') IS NOT NULL)) THEN
        RAISE EXCEPTION 'unsupported transition' USING ERRCODE='42501';
    END IF;
    UPDATE public.cognito_identity_rotations
       SET state=p_next,
           new_cognito_sub=CASE WHEN p_sub IS NULL THEN new_cognito_sub ELSE p_sub END
     WHERE id=p_rotation_id AND state=p_expected
       AND (p_sub IS NULL OR new_cognito_sub IS NULL OR new_cognito_sub=p_sub);
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'rotation transition conflict' USING ERRCODE='23514';
    END IF;
END;
$$;


--
-- Name: chia_write_pending_login_attestation(uuid, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chia_write_pending_login_attestation(p_rotation_id uuid, p_new_sub text, p_pool text, p_client text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE r public.cognito_identity_rotations%ROWTYPE; v_count integer;
BEGIN
 IF p_pool IS DISTINCT FROM 'ap-south-1_2VgUbt450'
  OR p_client IS DISTINCT FROM '7edqre6h7kr3p8g2kubtgg3t0e' THEN RETURN false; END IF;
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
END; $$;


--
-- Name: consume_apple_review_grant(uuid, character, text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.consume_apple_review_grant(p_challenge_id uuid, p_digest character, p_pool text, p_client text, p_username text, p_sub text, p_nonce text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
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


--
-- Name: consume_otp_auth_grant(uuid, character, text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.consume_otp_auth_grant(p_challenge_id uuid, p_digest character, p_pool_id text, p_client_id text, p_username text, p_sub text, p_nonce text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE v_id uuid;
BEGIN
    UPDATE public.otp_auth_grants AS g SET consumed_at = clock_timestamp()
    FROM public.otp_auth_challenges AS c
    WHERE g.challenge_id = p_challenge_id
      AND c.id = g.challenge_id
      AND g.consumed_at IS NULL
      AND g.expires_at > clock_timestamp()
      AND c.expires_at > clock_timestamp()
      AND c.nonce_digest = encode(public.digest(p_nonce, 'sha256'), 'hex')
      AND EXISTS (SELECT 1 FROM public.otp_auth_verified_attempts a
                  WHERE a.id = g.verified_attempt_id
                    AND a.canonical_user_id = g.canonical_user_id
                    AND a.cognito_sub = g.cognito_sub
                    AND a.purpose = 'mobile_login'
                    AND a.consumed_at IS NOT NULL
                    AND a.expires_at > clock_timestamp())
      AND EXISTS (
        SELECT 1 FROM public.otp_auth_login_sends s
        JOIN public.otp_auth_verified_attempts a
          ON a.send_id = s.id
        WHERE a.id = g.verified_attempt_id
          AND s.mobile_digest = a.mobile_digest
          AND s.code_digest = a.code_digest
          AND s.purpose = 'mobile_login'
          AND s.state = 'verified'
          AND s.expires_at > clock_timestamp()
      )
      AND g.purpose = 'mobile_login'
      AND g.secret_digest = p_digest
      AND g.pool_id = p_pool_id AND c.pool_id = p_pool_id
      AND g.client_id = p_client_id AND c.client_id = p_client_id
      AND g.cognito_sub = p_sub AND c.cognito_sub = p_sub
      AND c.cognito_username = p_username
      AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = g.canonical_user_id
            AND NOT p.is_deleted AND NOT p.is_deactivated
      )
      AND NOT EXISTS (
          SELECT 1 FROM public.account_lifecycle l
          WHERE l.user_id = g.canonical_user_id
            AND l.status NOT IN ('active','deletion_pending')
      )
      AND EXISTS (
        SELECT 1 FROM public.auth_identities AS ai
        WHERE ai.provider = 'cognito'
          AND ai.provider_user_id = p_sub
          AND ai.user_id = g.canonical_user_id
      )
    RETURNING g.id INTO v_id;
    RETURN v_id IS NOT NULL;
END;
$$;


--
-- Name: create_invitation(text, text, public.app_role, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.create_invitation(p_email text, p_mobile_no text, p_role public.app_role, p_invited_by uuid) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT has_role(p_invited_by, 'admin'::app_role) THEN
    RAISE EXCEPTION 'Only admins can send invitations';
  END IF;

  INSERT INTO invitations (email, mobile_no, role, invited_by)
  VALUES (p_email, p_mobile_no, p_role, p_invited_by)
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;


--
-- Name: get_user_profile_summary(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_user_profile_summary(target_user_id uuid, viewer_id uuid DEFAULT NULL::uuid) RETURNS json
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  result JSON;
  v_status public.follow_status;
  v_is_following BOOLEAN := false;
BEGIN
  -- Determine current relationship between viewer and target
  IF viewer_id IS NOT NULL THEN
    SELECT status INTO v_status 
    FROM public.user_relationships 
    WHERE follower_id = viewer_id AND following_id = target_user_id;
    
    IF v_status = 'ACCEPTED' THEN
      v_is_following := true;
    END IF;
  END IF;

  -- Build unified JSON response object using all existing profile columns
  SELECT json_build_object(
    'profile', (
      SELECT row_to_json(p) FROM (
        SELECT *
        FROM public.profiles
        WHERE id = target_user_id
      ) p
    ),
    'followers_count', (
      SELECT COUNT(*)::INT 
      FROM public.user_relationships 
      WHERE following_id = target_user_id AND status = 'ACCEPTED'
    ),
    'following_count', (
      SELECT COUNT(*)::INT 
      FROM public.user_relationships 
      WHERE follower_id = target_user_id AND status = 'ACCEPTED'
    ),
    'is_following', v_is_following,
    'status', COALESCE(v_status::TEXT, 'NONE')
  ) INTO result;

  RETURN result;
END;
$$;


--
-- Name: handle_new_follow_notification(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_follow_notification() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE
    actor_name text;
BEGIN
    IF current_setting(
        'healthtribe.social_relationship_reconciliation',
        true
    ) = 'on' THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.status IS NOT DISTINCT FROM NEW.status THEN
            RETURN NEW;
        END IF;
    END IF;

    IF TG_OP = 'INSERT' AND NEW.status = 'PENDING' THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.follower_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.following_id,
            'FOLLOW_REQUEST',
            COALESCE(actor_name, 'Someone') || ' requested to follow you',
            'Tap to review and accept the request.',
            NOW()
        );

    ELSIF TG_OP = 'INSERT' AND NEW.status = 'ACCEPTED' THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.follower_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.following_id,
            'FOLLOW',
            COALESCE(actor_name, 'Someone') || ' started following you',
            'Tap to view their profile or follow back.',
            NOW()
        );

    ELSIF TG_OP = 'UPDATE'
      AND OLD.status = 'PENDING'
      AND NEW.status = 'ACCEPTED'
    THEN
        SELECT COALESCE(full_name, username, 'Someone')
        INTO actor_name
        FROM public.profiles
        WHERE id = NEW.following_id;

        INSERT INTO public.notifications (
            user_id, type, title, body, created_at
        )
        VALUES (
            NEW.follower_id,
            'FOLLOW_ACCEPT',
            'Follow Request Accepted',
            COALESCE(actor_name, 'Someone') ||
                ' accepted your follow request.',
            NOW()
        );
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
BEGIN
  INSERT INTO public.profiles (id, email, full_name)
  VALUES (NEW.id, NEW.email, NEW.raw_user_meta_data->>'full_name');
  INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'user');
  RETURN NEW;
END;
$$;


--
-- Name: has_role(uuid, public.app_role); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.has_role(_user_id uuid, _role public.app_role) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role
  )
$$;


--
-- Name: ht_auth_canonical_uid(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ht_auth_canonical_uid() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
          SELECT COALESCE(
            (SELECT l.canonical_user_id
             FROM public.user_identity_links AS l
             WHERE l.auth_user_id = auth.uid()
               AND l.is_active IS TRUE
               AND l.is_verified IS TRUE
             LIMIT 1),
            auth.uid()
          )
        $$;


--
-- Name: ht_moderation_audit_immutable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ht_moderation_audit_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN RAISE EXCEPTION 'moderation audit entries are immutable'; END $$;


--
-- Name: ht_moderation_media_intent_transition(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ht_moderation_media_intent_transition() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.status IN ('ATTACHED', 'EXPIRED', 'REVOKED') AND NEW.status <> OLD.status THEN
            RAISE EXCEPTION 'terminal upload intent status cannot transition';
        END IF;
        IF OLD.status = 'ISSUED' AND NEW.status NOT IN ('ISSUED', 'UPLOADED', 'EXPIRED', 'REVOKED') THEN
            RAISE EXCEPTION 'invalid upload intent transition from ISSUED';
        END IF;
        IF OLD.status = 'UPLOADED' AND NEW.status NOT IN ('UPLOADED', 'ATTACHED', 'EXPIRED', 'REVOKED') THEN
            RAISE EXCEPTION 'invalid upload intent transition from UPLOADED';
        END IF;
        IF OLD.status = 'ATTACHED' AND (
            NEW.uploader_user_id IS DISTINCT FROM OLD.uploader_user_id OR
            NEW.bucket_name IS DISTINCT FROM OLD.bucket_name OR
            NEW.object_key IS DISTINCT FROM OLD.object_key OR
            NEW.purpose IS DISTINCT FROM OLD.purpose OR
            NEW.attached_target_type IS DISTINCT FROM OLD.attached_target_type OR
            NEW.attached_target_id IS DISTINCT FROM OLD.attached_target_id OR
            NEW.attached_at IS DISTINCT FROM OLD.attached_at
        ) THEN
            RAISE EXCEPTION 'attached media identity is immutable';
        END IF;
    END IF;
    IF OLD.status <> 'ATTACHED' AND NEW.status = 'ATTACHED' AND NEW.expires_at <= now() THEN
        RAISE EXCEPTION 'expired upload intent cannot be attached';
    END IF;
    RETURN NEW;
END;
$$;


--
-- Name: log_document_sharing_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.log_document_sharing_change() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  expert_name text;
  doc_title text;
BEGIN
  SELECT full_name INTO expert_name FROM profiles WHERE id = NEW.expert_id;
  SELECT title INTO doc_title FROM user_documents WHERE id = NEW.document_id;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO sharing_audit_log (user_id, expert_id, action, detail)
    VALUES (NEW.shared_by_user_id, NEW.expert_id, 'document_shared', COALESCE(doc_title, 'document') || ' shared with ' || COALESCE(expert_name, 'expert'));

    INSERT INTO notifications (user_id, type, title, body)
    VALUES (NEW.shared_by_user_id, 'sharing', '?? Document Shared', 'Your document "' || COALESCE(doc_title, 'document') || '" is now shared with ' || COALESCE(expert_name, 'your expert') || '.');
  ELSIF TG_OP = 'UPDATE' AND NEW.revoked_at IS NOT NULL AND OLD.revoked_at IS NULL THEN
    INSERT INTO sharing_audit_log (user_id, expert_id, action, detail)
    VALUES (NEW.shared_by_user_id, NEW.expert_id, 'document_revoked', COALESCE(doc_title, 'document') || ' revoked from ' || COALESCE(expert_name, 'expert'));

    INSERT INTO notifications (user_id, type, title, body)
    VALUES (NEW.shared_by_user_id, 'sharing', '?? Document Revoked', 'Your document "' || COALESCE(doc_title, 'document') || '" is no longer shared with ' || COALESCE(expert_name, 'your expert') || '.');
  END IF;

  RETURN NEW;
END;
$$;


--
-- Name: log_vital_sharing_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.log_vital_sharing_change() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  expert_name text;
BEGIN
  SELECT full_name INTO expert_name FROM profiles WHERE id = NEW.expert_id;

  INSERT INTO sharing_audit_log (user_id, expert_id, action, detail)
  VALUES (
    NEW.user_id,
    NEW.expert_id,
    CASE WHEN NEW.is_shared THEN 'vital_shared' ELSE 'vital_revoked' END,
    NEW.metric_type || ' ' || CASE WHEN NEW.is_shared THEN 'shared with' ELSE 'revoked from' END || ' ' || COALESCE(expert_name, 'expert')
  );

  INSERT INTO notifications (user_id, type, title, body)
  VALUES (
    NEW.user_id,
    'sharing',
    CASE WHEN NEW.is_shared THEN '?? Data Shared' ELSE '?? Data Revoked' END,
    'Your ' || replace(NEW.metric_type, '_', ' ') || ' data is now ' || CASE WHEN NEW.is_shared THEN 'shared with' ELSE 'no longer shared with' END || ' ' || COALESCE(expert_name, 'your expert') || '.'
  );

  RETURN NEW;
END;
$$;


--
-- Name: notify_appointment_booked(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notify_appointment_booked() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
BEGIN
  -- Notify the user
  INSERT INTO public.notifications (user_id, type, title, body)
  VALUES (
    NEW.user_id,
    'booking',
    '?? Appointment Booked',
    'Your appointment has been scheduled for ' || to_char(NEW.scheduled_at, 'Mon DD, YYYY at HH12:MI AM') || '.'
  );
  RETURN NEW;
END;
$$;


--
-- Name: notify_payment_success(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notify_payment_success() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  prog_title text;
BEGIN
  IF OLD.is_paid = false AND NEW.is_paid = true THEN
    SELECT title INTO prog_title FROM public.programs WHERE id = NEW.program_id;
    INSERT INTO public.notifications (user_id, type, title, body)
    VALUES (
      NEW.user_id,
      'payment',
      '? Payment Confirmed',
      'You are now enrolled in "' || COALESCE(prog_title, 'the program') || '". Welcome aboard!'
    );
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: notify_session_completed(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notify_session_completed() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
  session_title text;
BEGIN
  IF (OLD.status IS DISTINCT FROM 'completed') AND NEW.status = 'completed' THEN
    SELECT title INTO session_title FROM public.program_sessions WHERE id = NEW.session_id;
    INSERT INTO public.notifications (user_id, type, title, body)
    VALUES (
      NEW.user_id,
      'milestone',
      '?? Session Complete!',
      'You completed "' || COALESCE(session_title, 'a session') || '". Great progress!'
    );
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: otp_auth_guard_consumed_attempt(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.otp_auth_guard_consumed_attempt() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: otp_auth_guard_verified_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.otp_auth_guard_verified_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF OLD.state = 'verified' THEN
    RAISE EXCEPTION 'verified OTP generation cannot be deleted'
      USING ERRCODE='23514';
  END IF;
  RETURN OLD;
END;
$$;


--
-- Name: otp_auth_guard_verified_send(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.otp_auth_guard_verified_send() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: otp_mobile_provisioning_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.otp_mobile_provisioning_guard() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: set_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;


--
-- Name: sync_challenge_participation_counters(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sync_challenge_participation_counters() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_join_delta INTEGER := 0;
    v_quit_delta INTEGER := 0;
BEGIN

    IF TG_OP = 'INSERT' THEN

        INSERT INTO public.challenge_counter AS cc (
            challenge_id,
            current_joined_count,
            total_joined_count,
            total_quit_count
        )
        VALUES (
            NEW.challenge_id,
            CASE WHEN NEW.status IN ('ACTIVE', 'COMPLETED')
                 THEN 1 ELSE 0 END,
            1,
            CASE WHEN NEW.status = 'ABORTED'
                 THEN 1 ELSE 0 END
        )
        ON CONFLICT (challenge_id)
        DO UPDATE SET
            current_joined_count =
                cc.current_joined_count + EXCLUDED.current_joined_count,
            total_joined_count =
                cc.total_joined_count + EXCLUDED.total_joined_count,
            total_quit_count =
                cc.total_quit_count + EXCLUDED.total_quit_count,
            updated_at = NOW();

        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' THEN

        IF NEW.challenge_id IS DISTINCT FROM OLD.challenge_id THEN
            RAISE EXCEPTION 'Cannot change participant challenge';
        END IF;

        v_join_delta =
            CASE WHEN NEW.status IN ('ACTIVE', 'COMPLETED')
                 THEN 1 ELSE 0 END
            -
            CASE WHEN OLD.status IN ('ACTIVE', 'COMPLETED')
                 THEN 1 ELSE 0 END;

        v_quit_delta =
            CASE WHEN OLD.status <> 'ABORTED'
                       AND NEW.status = 'ABORTED'
                 THEN 1 ELSE 0 END;

        IF v_join_delta <> 0 OR v_quit_delta <> 0 THEN
            UPDATE public.challenge_counter
            SET current_joined_count =
                    current_joined_count + v_join_delta,
                total_quit_count =
                    total_quit_count + v_quit_delta,
                updated_at = NOW()
            WHERE challenge_id = NEW.challenge_id;

            IF NOT FOUND THEN
                RAISE EXCEPTION 'Missing counter for challenge %',
                    NEW.challenge_id;
            END IF;
        END IF;

        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF OLD.status IN ('ACTIVE', 'COMPLETED') THEN
            UPDATE public.challenge_counter
            SET current_joined_count = current_joined_count - 1,
                updated_at = NOW()
            WHERE challenge_id = OLD.challenge_id;

            IF NOT FOUND THEN
                RAISE EXCEPTION 'Missing counter for challenge %',
                    OLD.challenge_id;
            END IF;
        END IF;

        RETURN OLD;
    END IF;

    RETURN NULL;
END;
$$;


--
-- Name: sync_challenge_streak_recovery_counters(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sync_challenge_streak_recovery_counters() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN

    INSERT INTO public.challenge_counter (
        challenge_id,
        total_freeze_recoveries,
        total_coin_recoveries,
        total_recovery_coins_spent
    )
    VALUES (
        NEW.challenge_id,

        CASE
            WHEN NEW.recovery_method = 'FREEZE'
            THEN 1 ELSE 0
        END,

        CASE
            WHEN NEW.recovery_method = 'COINS'
            THEN 1 ELSE 0
        END,

        CASE
            WHEN NEW.recovery_method = 'COINS'
            THEN NEW.coins_spent ELSE 0
        END
    )

    ON CONFLICT (challenge_id)
    DO UPDATE SET

        total_freeze_recoveries =
            challenge_counter.total_freeze_recoveries
            + EXCLUDED.total_freeze_recoveries,

        total_coin_recoveries =
            challenge_counter.total_coin_recoveries
            + EXCLUDED.total_coin_recoveries,

        total_recovery_coins_spent =
            challenge_counter.total_recovery_coins_spent
            + EXCLUDED.total_recovery_coins_spent,

        updated_at = NOW();

    RETURN NEW;

END;
$$;


--
-- Name: update_updated_at_column(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.update_updated_at_column() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: audit_log_entries; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.audit_log_entries (
    instance_id uuid,
    id uuid NOT NULL,
    payload json,
    created_at timestamp with time zone,
    ip_address character varying(64) DEFAULT ''::character varying NOT NULL
);


--
-- Name: TABLE audit_log_entries; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.audit_log_entries IS 'Auth: Audit trail for user actions.';


--
-- Name: custom_oauth_providers; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.custom_oauth_providers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    provider_type text NOT NULL,
    identifier text NOT NULL,
    name text NOT NULL,
    client_id text NOT NULL,
    client_secret text NOT NULL,
    acceptable_client_ids text[] DEFAULT '{}'::text[] NOT NULL,
    scopes text[] DEFAULT '{}'::text[] NOT NULL,
    pkce_enabled boolean DEFAULT true NOT NULL,
    attribute_mapping jsonb DEFAULT '{}'::jsonb NOT NULL,
    authorization_params jsonb DEFAULT '{}'::jsonb NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    email_optional boolean DEFAULT false NOT NULL,
    issuer text,
    discovery_url text,
    skip_nonce_check boolean DEFAULT false NOT NULL,
    cached_discovery jsonb,
    discovery_cached_at timestamp with time zone,
    authorization_url text,
    token_url text,
    userinfo_url text,
    jwks_uri text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    custom_claims_allowlist text[] DEFAULT '{}'::text[] NOT NULL,
    CONSTRAINT custom_oauth_providers_authorization_url_https CHECK (((authorization_url IS NULL) OR (authorization_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_authorization_url_length CHECK (((authorization_url IS NULL) OR (char_length(authorization_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_client_id_length CHECK (((char_length(client_id) >= 1) AND (char_length(client_id) <= 512))),
    CONSTRAINT custom_oauth_providers_discovery_url_length CHECK (((discovery_url IS NULL) OR (char_length(discovery_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_identifier_format CHECK ((identifier ~ '^[a-z0-9][a-z0-9:-]{0,48}[a-z0-9]$'::text)),
    CONSTRAINT custom_oauth_providers_issuer_length CHECK (((issuer IS NULL) OR ((char_length(issuer) >= 1) AND (char_length(issuer) <= 2048)))),
    CONSTRAINT custom_oauth_providers_jwks_uri_https CHECK (((jwks_uri IS NULL) OR (jwks_uri ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_jwks_uri_length CHECK (((jwks_uri IS NULL) OR (char_length(jwks_uri) <= 2048))),
    CONSTRAINT custom_oauth_providers_name_length CHECK (((char_length(name) >= 1) AND (char_length(name) <= 100))),
    CONSTRAINT custom_oauth_providers_oauth2_requires_endpoints CHECK (((provider_type <> 'oauth2'::text) OR ((authorization_url IS NOT NULL) AND (token_url IS NOT NULL) AND (userinfo_url IS NOT NULL)))),
    CONSTRAINT custom_oauth_providers_oidc_discovery_url_https CHECK (((provider_type <> 'oidc'::text) OR (discovery_url IS NULL) OR (discovery_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_oidc_issuer_https CHECK (((provider_type <> 'oidc'::text) OR (issuer IS NULL) OR (issuer ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_oidc_requires_issuer CHECK (((provider_type <> 'oidc'::text) OR (issuer IS NOT NULL))),
    CONSTRAINT custom_oauth_providers_provider_type_check CHECK ((provider_type = ANY (ARRAY['oauth2'::text, 'oidc'::text]))),
    CONSTRAINT custom_oauth_providers_token_url_https CHECK (((token_url IS NULL) OR (token_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_token_url_length CHECK (((token_url IS NULL) OR (char_length(token_url) <= 2048))),
    CONSTRAINT custom_oauth_providers_userinfo_url_https CHECK (((userinfo_url IS NULL) OR (userinfo_url ~~ 'https://%'::text))),
    CONSTRAINT custom_oauth_providers_userinfo_url_length CHECK (((userinfo_url IS NULL) OR (char_length(userinfo_url) <= 2048)))
);


--
-- Name: flow_state; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.flow_state (
    id uuid NOT NULL,
    user_id uuid,
    auth_code text,
    code_challenge_method auth.code_challenge_method,
    code_challenge text,
    provider_type text NOT NULL,
    provider_access_token text,
    provider_refresh_token text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    authentication_method text NOT NULL,
    auth_code_issued_at timestamp with time zone,
    invite_token text,
    referrer text,
    oauth_client_state_id uuid,
    linking_target_id uuid,
    email_optional boolean DEFAULT false NOT NULL
);


--
-- Name: TABLE flow_state; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.flow_state IS 'Stores metadata for all OAuth/SSO login flows';


--
-- Name: identities; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.identities (
    provider_id text NOT NULL,
    user_id uuid NOT NULL,
    identity_data jsonb NOT NULL,
    provider text NOT NULL,
    last_sign_in_at timestamp with time zone,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    email text GENERATED ALWAYS AS (lower((identity_data ->> 'email'::text))) STORED,
    id uuid DEFAULT gen_random_uuid() NOT NULL
);


--
-- Name: TABLE identities; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.identities IS 'Auth: Stores identities associated to a user.';


--
-- Name: COLUMN identities.email; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.identities.email IS 'Auth: Email is a generated column that references the optional email property in the identity_data';


--
-- Name: instances; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.instances (
    id uuid NOT NULL,
    uuid uuid,
    raw_base_config text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone
);


--
-- Name: TABLE instances; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.instances IS 'Auth: Manages users across multiple sites.';


--
-- Name: mfa_amr_claims; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.mfa_amr_claims (
    session_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL,
    updated_at timestamp with time zone NOT NULL,
    authentication_method text NOT NULL,
    id uuid NOT NULL
);


--
-- Name: TABLE mfa_amr_claims; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.mfa_amr_claims IS 'auth: stores authenticator method reference claims for multi factor authentication';


--
-- Name: mfa_challenges; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.mfa_challenges (
    id uuid NOT NULL,
    factor_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL,
    verified_at timestamp with time zone,
    ip_address inet NOT NULL,
    otp_code text,
    web_authn_session_data jsonb
);


--
-- Name: TABLE mfa_challenges; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.mfa_challenges IS 'auth: stores metadata about challenge requests made';


--
-- Name: mfa_factors; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.mfa_factors (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    friendly_name text,
    factor_type auth.factor_type NOT NULL,
    status auth.factor_status NOT NULL,
    created_at timestamp with time zone NOT NULL,
    updated_at timestamp with time zone NOT NULL,
    secret text,
    phone text,
    last_challenged_at timestamp with time zone,
    web_authn_credential jsonb,
    web_authn_aaguid uuid,
    last_webauthn_challenge_data jsonb
);


--
-- Name: TABLE mfa_factors; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.mfa_factors IS 'auth: stores metadata about factors';


--
-- Name: COLUMN mfa_factors.last_webauthn_challenge_data; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.mfa_factors.last_webauthn_challenge_data IS 'Stores the latest WebAuthn challenge data including attestation/assertion for customer verification';


--
-- Name: oauth_authorizations; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.oauth_authorizations (
    id uuid NOT NULL,
    authorization_id text NOT NULL,
    client_id uuid NOT NULL,
    user_id uuid,
    redirect_uri text NOT NULL,
    scope text NOT NULL,
    state text,
    resource text,
    code_challenge text,
    code_challenge_method auth.code_challenge_method,
    response_type auth.oauth_response_type DEFAULT 'code'::auth.oauth_response_type NOT NULL,
    status auth.oauth_authorization_status DEFAULT 'pending'::auth.oauth_authorization_status NOT NULL,
    authorization_code text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone DEFAULT (now() + '00:03:00'::interval) NOT NULL,
    approved_at timestamp with time zone,
    nonce text,
    CONSTRAINT oauth_authorizations_authorization_code_length CHECK ((char_length(authorization_code) <= 255)),
    CONSTRAINT oauth_authorizations_code_challenge_length CHECK ((char_length(code_challenge) <= 128)),
    CONSTRAINT oauth_authorizations_expires_at_future CHECK ((expires_at > created_at)),
    CONSTRAINT oauth_authorizations_nonce_length CHECK ((char_length(nonce) <= 255)),
    CONSTRAINT oauth_authorizations_redirect_uri_length CHECK ((char_length(redirect_uri) <= 2048)),
    CONSTRAINT oauth_authorizations_resource_length CHECK ((char_length(resource) <= 2048)),
    CONSTRAINT oauth_authorizations_scope_length CHECK ((char_length(scope) <= 4096)),
    CONSTRAINT oauth_authorizations_state_length CHECK ((char_length(state) <= 4096))
);


--
-- Name: oauth_client_states; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.oauth_client_states (
    id uuid NOT NULL,
    provider_type text NOT NULL,
    code_verifier text,
    created_at timestamp with time zone NOT NULL
);


--
-- Name: TABLE oauth_client_states; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.oauth_client_states IS 'Stores OAuth states for third-party provider authentication flows where Supabase acts as the OAuth client.';


--
-- Name: oauth_clients; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.oauth_clients (
    id uuid NOT NULL,
    client_secret_hash text,
    registration_type auth.oauth_registration_type NOT NULL,
    redirect_uris text NOT NULL,
    grant_types text NOT NULL,
    client_name text,
    client_uri text,
    logo_uri text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    client_type auth.oauth_client_type DEFAULT 'confidential'::auth.oauth_client_type NOT NULL,
    token_endpoint_auth_method text NOT NULL,
    CONSTRAINT oauth_clients_client_name_length CHECK ((char_length(client_name) <= 1024)),
    CONSTRAINT oauth_clients_client_uri_length CHECK ((char_length(client_uri) <= 2048)),
    CONSTRAINT oauth_clients_logo_uri_length CHECK ((char_length(logo_uri) <= 2048)),
    CONSTRAINT oauth_clients_token_endpoint_auth_method_check CHECK ((token_endpoint_auth_method = ANY (ARRAY['client_secret_basic'::text, 'client_secret_post'::text, 'none'::text])))
);


--
-- Name: oauth_consents; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.oauth_consents (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    client_id uuid NOT NULL,
    scopes text NOT NULL,
    granted_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_at timestamp with time zone,
    CONSTRAINT oauth_consents_revoked_after_granted CHECK (((revoked_at IS NULL) OR (revoked_at >= granted_at))),
    CONSTRAINT oauth_consents_scopes_length CHECK ((char_length(scopes) <= 2048)),
    CONSTRAINT oauth_consents_scopes_not_empty CHECK ((char_length(TRIM(BOTH FROM scopes)) > 0))
);


--
-- Name: one_time_tokens; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.one_time_tokens (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    token_type auth.one_time_token_type NOT NULL,
    token_hash text NOT NULL,
    relates_to text NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    updated_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT one_time_tokens_token_hash_check CHECK ((char_length(token_hash) > 0))
);


--
-- Name: refresh_tokens; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.refresh_tokens (
    instance_id uuid,
    id bigint NOT NULL,
    token character varying(255),
    user_id character varying(255),
    revoked boolean,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    parent character varying(255),
    session_id uuid
);


--
-- Name: TABLE refresh_tokens; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.refresh_tokens IS 'Auth: Store of tokens used to refresh JWT tokens once they expire.';


--
-- Name: refresh_tokens_id_seq; Type: SEQUENCE; Schema: auth; Owner: -
--

CREATE SEQUENCE auth.refresh_tokens_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: refresh_tokens_id_seq; Type: SEQUENCE OWNED BY; Schema: auth; Owner: -
--

ALTER SEQUENCE auth.refresh_tokens_id_seq OWNED BY auth.refresh_tokens.id;


--
-- Name: saml_providers; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.saml_providers (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    entity_id text NOT NULL,
    metadata_xml text NOT NULL,
    metadata_url text,
    attribute_mapping jsonb,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    name_id_format text,
    CONSTRAINT "entity_id not empty" CHECK ((char_length(entity_id) > 0)),
    CONSTRAINT "metadata_url not empty" CHECK (((metadata_url = NULL::text) OR (char_length(metadata_url) > 0))),
    CONSTRAINT "metadata_xml not empty" CHECK ((char_length(metadata_xml) > 0))
);


--
-- Name: TABLE saml_providers; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.saml_providers IS 'Auth: Manages SAML Identity Provider connections.';


--
-- Name: saml_relay_states; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.saml_relay_states (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    request_id text NOT NULL,
    for_email text,
    redirect_to text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    flow_state_id uuid,
    CONSTRAINT "request_id not empty" CHECK ((char_length(request_id) > 0))
);


--
-- Name: TABLE saml_relay_states; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.saml_relay_states IS 'Auth: Contains SAML Relay State information for each Service Provider initiated login.';


--
-- Name: schema_migrations; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.schema_migrations (
    version character varying(255) NOT NULL
);


--
-- Name: TABLE schema_migrations; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.schema_migrations IS 'Auth: Manages updates to the auth system.';


--
-- Name: sessions; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.sessions (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    factor_id uuid,
    aal auth.aal_level,
    not_after timestamp with time zone,
    refreshed_at timestamp without time zone,
    user_agent text,
    ip inet,
    tag text,
    oauth_client_id uuid,
    refresh_token_hmac_key text,
    refresh_token_counter bigint,
    scopes text,
    CONSTRAINT sessions_scopes_length CHECK ((char_length(scopes) <= 4096))
);


--
-- Name: TABLE sessions; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.sessions IS 'Auth: Stores session data associated to a user.';


--
-- Name: COLUMN sessions.not_after; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.sessions.not_after IS 'Auth: Not after is a nullable column that contains a timestamp after which the session should be regarded as expired.';


--
-- Name: COLUMN sessions.refresh_token_hmac_key; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.sessions.refresh_token_hmac_key IS 'Holds a HMAC-SHA256 key used to sign refresh tokens for this session.';


--
-- Name: COLUMN sessions.refresh_token_counter; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.sessions.refresh_token_counter IS 'Holds the ID (counter) of the last issued refresh token.';


--
-- Name: sso_domains; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.sso_domains (
    id uuid NOT NULL,
    sso_provider_id uuid NOT NULL,
    domain text NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    CONSTRAINT "domain not empty" CHECK ((char_length(domain) > 0))
);


--
-- Name: TABLE sso_domains; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.sso_domains IS 'Auth: Manages SSO email address domain mapping to an SSO Identity Provider.';


--
-- Name: sso_providers; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.sso_providers (
    id uuid NOT NULL,
    resource_id text,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    disabled boolean,
    CONSTRAINT "resource_id not empty" CHECK (((resource_id = NULL::text) OR (char_length(resource_id) > 0)))
);


--
-- Name: TABLE sso_providers; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.sso_providers IS 'Auth: Manages SSO identity provider information; see saml_providers for SAML.';


--
-- Name: COLUMN sso_providers.resource_id; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.sso_providers.resource_id IS 'Auth: Uniquely identifies a SSO provider according to a user-chosen resource ID (case insensitive), useful in infrastructure as code.';


--
-- Name: users; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.users (
    instance_id uuid,
    id uuid NOT NULL,
    aud character varying(255),
    role character varying(255),
    email character varying(255),
    encrypted_password character varying(255),
    email_confirmed_at timestamp with time zone,
    invited_at timestamp with time zone,
    confirmation_token character varying(255),
    confirmation_sent_at timestamp with time zone,
    recovery_token character varying(255),
    recovery_sent_at timestamp with time zone,
    email_change_token_new character varying(255),
    email_change character varying(255),
    email_change_sent_at timestamp with time zone,
    last_sign_in_at timestamp with time zone,
    raw_app_meta_data jsonb,
    raw_user_meta_data jsonb,
    is_super_admin boolean,
    created_at timestamp with time zone,
    updated_at timestamp with time zone,
    phone text DEFAULT NULL::character varying,
    phone_confirmed_at timestamp with time zone,
    phone_change text DEFAULT ''::character varying,
    phone_change_token character varying(255) DEFAULT ''::character varying,
    phone_change_sent_at timestamp with time zone,
    confirmed_at timestamp with time zone GENERATED ALWAYS AS (LEAST(email_confirmed_at, phone_confirmed_at)) STORED,
    email_change_token_current character varying(255) DEFAULT ''::character varying,
    email_change_confirm_status smallint DEFAULT 0,
    banned_until timestamp with time zone,
    reauthentication_token character varying(255) DEFAULT ''::character varying,
    reauthentication_sent_at timestamp with time zone,
    is_sso_user boolean DEFAULT false NOT NULL,
    deleted_at timestamp with time zone,
    is_anonymous boolean DEFAULT false NOT NULL,
    CONSTRAINT users_email_change_confirm_status_check CHECK (((email_change_confirm_status >= 0) AND (email_change_confirm_status <= 2)))
);


--
-- Name: TABLE users; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON TABLE auth.users IS 'Auth: Stores user login data within a secure schema.';


--
-- Name: COLUMN users.is_sso_user; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON COLUMN auth.users.is_sso_user IS 'Auth: Set this column to true when the account comes from SSO. These accounts can have duplicate emails.';


--
-- Name: webauthn_challenges; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.webauthn_challenges (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid,
    challenge_type text NOT NULL,
    session_data jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT webauthn_challenges_challenge_type_check CHECK ((challenge_type = ANY (ARRAY['signup'::text, 'registration'::text, 'authentication'::text])))
);


--
-- Name: webauthn_credentials; Type: TABLE; Schema: auth; Owner: -
--

CREATE TABLE auth.webauthn_credentials (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    credential_id bytea NOT NULL,
    public_key bytea NOT NULL,
    attestation_type text DEFAULT ''::text NOT NULL,
    aaguid uuid,
    sign_count bigint DEFAULT 0 NOT NULL,
    transports jsonb DEFAULT '[]'::jsonb NOT NULL,
    backup_eligible boolean DEFAULT false NOT NULL,
    backed_up boolean DEFAULT false NOT NULL,
    friendly_name text DEFAULT ''::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    last_used_at timestamp with time zone
);


--
-- Name: account_deletion_requests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.account_deletion_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    status public.deletion_request_status DEFAULT 'pending'::public.deletion_request_status NOT NULL,
    requested_at timestamp with time zone DEFAULT now() NOT NULL,
    scheduled_at timestamp with time zone NOT NULL,
    cancelled_at timestamp with time zone,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    reason text,
    request_source text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_deletion_completed_after_started CHECK (((completed_at IS NULL) OR (started_at IS NULL) OR (completed_at >= started_at))),
    CONSTRAINT chk_deletion_scheduled_after_requested CHECK ((scheduled_at >= requested_at)),
    CONSTRAINT chk_deletion_started_after_requested CHECK (((started_at IS NULL) OR (started_at >= requested_at)))
);


--
-- Name: account_erasure_ledger; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.account_erasure_ledger (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    deletion_request_id uuid NOT NULL,
    effective_deleted_at timestamp with time zone NOT NULL,
    erasure_completed_at timestamp with time zone,
    erasure_version integer DEFAULT 1 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: account_erasure_tasks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.account_erasure_tasks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    deletion_request_id uuid NOT NULL,
    user_id uuid NOT NULL,
    domain text NOT NULL,
    status public.erasure_task_status DEFAULT 'pending'::public.erasure_task_status NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    last_error text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_erasure_attempt_count CHECK ((attempt_count >= 0))
);


--
-- Name: account_lifecycle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.account_lifecycle (
    user_id uuid NOT NULL,
    status public.account_status DEFAULT 'active'::public.account_status NOT NULL,
    deactivated_at timestamp with time zone,
    deletion_requested_at timestamp with time zone,
    deletion_scheduled_at timestamp with time zone,
    deletion_cancelled_at timestamp with time zone,
    deletion_started_at timestamp with time zone,
    deleted_at timestamp with time zone,
    erasure_due_at timestamp with time zone,
    erasure_completed_at timestamp with time zone,
    deletion_reason text,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: account_retention_holds; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.account_retention_holds (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    data_category text NOT NULL,
    legal_basis text NOT NULL,
    reason text NOT NULL,
    retain_until timestamp with time zone,
    case_reference text,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_retention_hold_until CHECK (((retain_until IS NULL) OR (retain_until >= created_at)))
);


--
-- Name: ai_chat_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_chat_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role text NOT NULL,
    content text,
    image_url text,
    image_analysis jsonb,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_chat_messages_role_check CHECK ((role = ANY (ARRAY['user'::text, 'assistant'::text])))
);


--
-- Name: ai_conversations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text,
    context_type text DEFAULT 'nutrition'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_conversations_context_type_check CHECK ((context_type = ANY (ARRAY['nutrition'::text, 'health'::text, 'general'::text])))
);


--
-- Name: ai_inferences; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_inferences (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid NOT NULL,
    parent_inference_id uuid,
    original_inference_id uuid,
    rerun_number integer DEFAULT 0 NOT NULL,
    inference_type text NOT NULL,
    model text NOT NULL,
    prompt_version text NOT NULL,
    status text NOT NULL,
    request_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    response_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    image_url text,
    latency_ms integer,
    error_code text,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ai_inferences_latency_ms_check CHECK (((latency_ms IS NULL) OR (latency_ms >= 0))),
    CONSTRAINT ai_inferences_rerun_number_check CHECK ((rerun_number >= 0))
);


--
-- Name: TABLE ai_inferences; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ai_inferences IS 'Immutable provenance and lineage for AI inference requests/results.';


--
-- Name: ap_challenge_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ap_challenge_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    challenge_id uuid,
    inviter_name text,
    group_name text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_challenge_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text])))
);


--
-- Name: ap_invite_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ap_invite_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    from_user_id uuid,
    user_name text,
    user_bio text,
    avatar_uri text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_invite_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text])))
);


--
-- Name: ap_notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ap_notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    notification_type text NOT NULL,
    title text NOT NULL,
    body text,
    read boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    actor_id uuid,
    action_status text
);


--
-- Name: ap_push_tokens; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ap_push_tokens (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    token text NOT NULL,
    platform text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_push_tokens_platform_check CHECK ((platform = ANY (ARRAY['ios'::text, 'android'::text, 'web'::text])))
);


--
-- Name: ap_request_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ap_request_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid,
    user_id uuid NOT NULL,
    request_type text NOT NULL,
    title text NOT NULL,
    body text,
    actor_avatar_uri text,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ap_request_items_request_type_check CHECK ((request_type = ANY (ARRAY['FRIEND_REQUEST'::text, 'ACTIVITY_INVITE'::text, 'CHALLENGE_JOIN'::text]))),
    CONSTRAINT ap_request_items_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text])))
);


--
-- Name: apple_review_cognito_grants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.apple_review_cognito_grants (
    challenge_id uuid NOT NULL,
    attempt_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest character(64) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone
);


--
-- Name: apple_review_login_attempts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.apple_review_login_attempts (
    id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    mobile_digest character(64) NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    failures integer DEFAULT 0 NOT NULL,
    verified_at timestamp with time zone,
    consumed_at timestamp with time zone,
    CONSTRAINT apple_review_login_attempts_failures_check CHECK (((failures >= 0) AND (failures <= 5)))
);


--
-- Name: appointment_remarks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.appointment_remarks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appointment_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    remarks text,
    prescriptions jsonb DEFAULT '[]'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    sections jsonb DEFAULT '{}'::jsonb,
    shared_with_user boolean DEFAULT true,
    attachment_url text,
    attachment_name text,
    attachment_mime text
);


--
-- Name: appointments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.appointments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    scheduled_at timestamp with time zone NOT NULL,
    duration_minutes integer DEFAULT 30 NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    notes text,
    cancel_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    meeting_link text,
    CONSTRAINT appointments_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'confirmed'::text, 'completed'::text, 'cancelled'::text, 'rejected'::text])))
);


--
-- Name: auth_identities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.auth_identities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    provider text NOT NULL,
    provider_user_id text NOT NULL,
    user_id uuid NOT NULL,
    email text,
    mobile_no text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: board_configs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.board_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    theme text DEFAULT 'blue'::text NOT NULL,
    header_bg_image_url text,
    card_shape text DEFAULT 'rounded'::text NOT NULL,
    profile_shape text DEFAULT 'circle'::text NOT NULL,
    name_font text DEFAULT 'sans'::text NOT NULL,
    name_effect text DEFAULT 'none'::text NOT NULL,
    floating_effect text DEFAULT 'none'::text NOT NULL,
    effect_color text DEFAULT '#FFFFFF'::text NOT NULL,
    interactive_fx text DEFAULT 'none'::text NOT NULL,
    active_badge text DEFAULT 'none'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT board_configs_active_badge_check CHECK ((active_badge = ANY (ARRAY['star'::text, 'fire'::text, 'trophy'::text, 'crown'::text, 'none'::text]))),
    CONSTRAINT board_configs_card_shape_check CHECK ((card_shape = ANY (ARRAY['waves'::text, 'fluid'::text, 'rounded'::text, 'sharp'::text, 'circle'::text, 'hexagon'::text]))),
    CONSTRAINT board_configs_floating_effect_check CHECK ((floating_effect = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_interactive_fx_check CHECK ((interactive_fx = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_name_effect_check CHECK ((name_effect = ANY (ARRAY['none'::text, 'glow'::text, 'shadow'::text, 'neon'::text, 'gradient'::text, 'sparkle'::text, 'float'::text, 'pulse'::text, 'bounce'::text]))),
    CONSTRAINT board_configs_name_font_check CHECK ((name_font = ANY (ARRAY['sans'::text, 'serif'::text, 'mono'::text, 'display'::text, 'handwriting'::text]))),
    CONSTRAINT board_configs_profile_shape_check CHECK ((profile_shape = ANY (ARRAY['waves'::text, 'fluid'::text, 'rounded'::text, 'sharp'::text, 'circle'::text, 'hexagon'::text]))),
    CONSTRAINT board_configs_theme_check CHECK ((theme = ANY (ARRAY['blue'::text, 'purple'::text, 'rose'::text, 'green'::text, 'orange'::text, 'dark'::text])))
);


--
-- Name: board_posts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.board_posts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text DEFAULT ''::text NOT NULL,
    caption text DEFAULT ''::text NOT NULL,
    image_url text NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    likes_count integer DEFAULT 0 NOT NULL,
    comments_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: board_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.board_profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    profile_name text DEFAULT 'User'::text NOT NULL,
    user_year integer DEFAULT EXTRACT(year FROM now()) NOT NULL,
    progress_tracker integer DEFAULT 0 NOT NULL,
    achievement_badge text DEFAULT 'none'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT board_profiles_achievement_badge_check CHECK ((achievement_badge = ANY (ARRAY['runner'::text, 'challenger'::text, 'discipliner'::text, 'legend'::text, 'none'::text]))),
    CONSTRAINT board_profiles_progress_tracker_check CHECK (((progress_tracker >= 0) AND (progress_tracker <= 100)))
);


--
-- Name: buddies; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.buddies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    buddy_id uuid NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT buddies_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'ACCEPTED'::text, 'DECLINED'::text, 'REMOVED'::text])))
);


--
-- Name: bug_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bug_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title character varying(255) NOT NULL,
    description text NOT NULL,
    category public.issue_category_type DEFAULT 'BUG'::public.issue_category_type,
    priority public.issue_priority_type DEFAULT 'MEDIUM'::public.issue_priority_type,
    status public.issue_status_type DEFAULT 'OPEN'::public.issue_status_type,
    screenshots jsonb DEFAULT '[]'::jsonb,
    device_info jsonb DEFAULT '{}'::jsonb,
    admin_notes text,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: certificates; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.certificates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    certificate_number text DEFAULT ('CERT-'::text || substr((gen_random_uuid())::text, 1, 8)) NOT NULL,
    issued_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: challenge_activities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    config_version_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    activity_code text NOT NULL,
    activity_name text NOT NULL,
    description text,
    source_type text NOT NULL,
    source_filter jsonb DEFAULT '{}'::jsonb NOT NULL,
    target_value numeric(14,2) DEFAULT 1 NOT NULL,
    target_unit text DEFAULT 'count'::text NOT NULL,
    aggregation text DEFAULT 'COUNT'::text NOT NULL,
    is_required boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_activities_aggregation_check CHECK ((aggregation = ANY (ARRAY['COUNT'::text, 'SUM'::text, 'MAX'::text]))),
    CONSTRAINT challenge_activities_source_filter_check CHECK ((jsonb_typeof(source_filter) = 'object'::text)),
    CONSTRAINT challenge_activities_source_type_check CHECK ((source_type = ANY (ARRAY['WORKOUT_SESSION'::text, 'NUTRITION_DIARY'::text, 'STORY'::text, 'USER_VITAL'::text, 'STEP_COUNT'::text, 'MANUAL'::text, 'EXTERNAL'::text]))),
    CONSTRAINT challenge_activities_target_value_check CHECK ((target_value > (0)::numeric))
);


--
-- Name: challenge_activity_logs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_activity_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    activity_id uuid NOT NULL,
    activity_date date NOT NULL,
    event_at timestamp with time zone NOT NULL,
    source_type text NOT NULL,
    source_reference_id text NOT NULL,
    completed_value numeric(14,2) NOT NULL,
    status text DEFAULT 'COMPLETED'::text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_activity_logs_completed_value_check CHECK ((completed_value > (0)::numeric)),
    CONSTRAINT challenge_activity_logs_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT challenge_activity_logs_status_check CHECK ((status = ANY (ARRAY['COMPLETED'::text, 'REVOKED'::text])))
);


--
-- Name: challenge_categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    icon_url text,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_challenge_category_code CHECK ((code ~ '^[A-Z][A-Z0-9_]*$'::text))
);


--
-- Name: challenge_config_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_config_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    challenge_id uuid NOT NULL,
    version_number integer NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    duration_days integer NOT NULL,
    completion_mode text DEFAULT 'STREAK'::text NOT NULL,
    rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    published_at timestamp with time zone,
    activity_reversal_policy text DEFAULT 'RETAIN'::text NOT NULL,
    CONSTRAINT chk_activity_reversal_policy CHECK ((activity_reversal_policy = ANY (ARRAY['RETAIN'::text, 'REVERSE'::text]))),
    CONSTRAINT chk_config_completion_mode CHECK ((completion_mode = ANY (ARRAY['STREAK'::text, 'TOTAL_DAYS'::text]))),
    CONSTRAINT chk_config_duration CHECK (((duration_days >= 1) AND (duration_days <= 365))),
    CONSTRAINT chk_config_publication CHECK ((((status = 'DRAFT'::text) AND (published_at IS NULL)) OR ((status = 'PUBLISHED'::text) AND (published_at IS NOT NULL)))),
    CONSTRAINT chk_config_rules CHECK ((jsonb_typeof(rules) = 'object'::text)),
    CONSTRAINT chk_config_status CHECK ((status = ANY (ARRAY['DRAFT'::text, 'PUBLISHED'::text]))),
    CONSTRAINT chk_config_version_number CHECK ((version_number > 0))
);


--
-- Name: challenge_counter; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_counter (
    challenge_id uuid NOT NULL,
    current_joined_count bigint DEFAULT 0 NOT NULL,
    total_joined_count bigint DEFAULT 0 NOT NULL,
    total_quit_count bigint DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    total_freeze_recoveries bigint DEFAULT 0 NOT NULL,
    total_coin_recoveries bigint DEFAULT 0 NOT NULL,
    total_recovery_coins_spent bigint DEFAULT 0 NOT NULL,
    CONSTRAINT challenge_participation_counters_current_joined_count_check CHECK ((current_joined_count >= 0)),
    CONSTRAINT challenge_participation_counters_total_joined_count_check CHECK ((total_joined_count >= 0)),
    CONSTRAINT challenge_participation_counters_total_quit_count_check CHECK ((total_quit_count >= 0))
);


--
-- Name: challenge_daily_progress; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_daily_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    activity_date date NOT NULL,
    completed_activities integer DEFAULT 0 NOT NULL,
    required_activities integer NOT NULL,
    is_completed boolean DEFAULT false NOT NULL,
    current_streak integer DEFAULT 0 NOT NULL,
    longest_streak integer DEFAULT 0 NOT NULL,
    completed_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_daily_progress_check CHECK ((longest_streak >= current_streak)),
    CONSTRAINT challenge_daily_progress_completed_activities_check CHECK ((completed_activities >= 0)),
    CONSTRAINT challenge_daily_progress_current_streak_check CHECK ((current_streak >= 0)),
    CONSTRAINT challenge_daily_progress_required_activities_check CHECK ((required_activities > 0)),
    CONSTRAINT chk_daily_progress_completed_at CHECK (((is_completed AND (completed_at IS NOT NULL)) OR ((NOT is_completed) AND (completed_at IS NULL)))),
    CONSTRAINT chk_daily_progress_completion CHECK ((is_completed = (completed_activities >= required_activities)))
);


--
-- Name: challenge_participants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    challenge_id uuid NOT NULL,
    user_id uuid NOT NULL,
    progress double precision DEFAULT 0,
    steps_logged integer DEFAULT 0,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    joined_at timestamp with time zone DEFAULT now(),
    config_version_id uuid,
    cycle_started_at timestamp with time zone,
    cycle_ends_at timestamp with time zone,
    timezone text,
    strk_frz_count integer DEFAULT 0 NOT NULL,
    free_frz_count integer DEFAULT 0 NOT NULL,
    CONSTRAINT challenge_participants_progress_check CHECK (((progress >= (0)::double precision) AND (progress <= (1)::double precision))),
    CONSTRAINT challenge_participants_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'COMPLETED'::text, 'ABORTED'::text]))),
    CONSTRAINT chk_free_frz_count_nonnegative CHECK ((free_frz_count >= 0)),
    CONSTRAINT chk_participant_cycle CHECK ((((cycle_started_at IS NULL) AND (cycle_ends_at IS NULL)) OR ((cycle_started_at IS NOT NULL) AND (cycle_ends_at IS NOT NULL) AND (cycle_ends_at > cycle_started_at)))),
    CONSTRAINT chk_participant_timezone CHECK (((timezone IS NULL) OR (btrim(timezone) <> ''::text))),
    CONSTRAINT chk_strk_frz_count_nonnegative CHECK ((strk_frz_count >= 0))
);


--
-- Name: challenge_reward_claims; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_reward_claims (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    user_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    config_version_id uuid NOT NULL,
    reward_id uuid NOT NULL,
    claim_key text NOT NULL,
    coins_awarded bigint NOT NULL,
    reversal_status text DEFAULT 'NONE'::text NOT NULL,
    reversed_coins bigint DEFAULT 0 NOT NULL,
    reversal_requested_at timestamp with time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    awarded_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_reward_claims_coins_awarded_check CHECK ((coins_awarded > 0)),
    CONSTRAINT challenge_reward_claims_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT challenge_reward_claims_reversal_status_check CHECK ((reversal_status = ANY (ARRAY['NONE'::text, 'PENDING'::text, 'PARTIAL'::text, 'COMPLETED'::text]))),
    CONSTRAINT challenge_reward_claims_reversed_coins_check CHECK ((reversed_coins >= 0)),
    CONSTRAINT chk_claim_reversal_amount CHECK ((reversed_coins <= coins_awarded)),
    CONSTRAINT chk_claim_reversal_state CHECK ((((reversal_status = 'NONE'::text) AND (reversal_requested_at IS NULL) AND (reversed_coins = 0)) OR ((reversal_status = 'PENDING'::text) AND (reversal_requested_at IS NOT NULL) AND (reversed_coins = 0)) OR ((reversal_status = 'PARTIAL'::text) AND (reversal_requested_at IS NOT NULL) AND (reversed_coins > 0) AND (reversed_coins < coins_awarded)) OR ((reversal_status = 'COMPLETED'::text) AND (reversal_requested_at IS NOT NULL) AND (reversed_coins = coins_awarded))))
);


--
-- Name: challenge_rewards; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_rewards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    config_version_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    activity_id uuid,
    reward_code text NOT NULL,
    reward_name text NOT NULL,
    trigger_type text NOT NULL,
    trigger_value integer DEFAULT 0 NOT NULL,
    coins bigint NOT NULL,
    max_claims_per_day integer,
    max_claims_per_cycle integer,
    conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_rewards_coins_check CHECK ((coins > 0)),
    CONSTRAINT challenge_rewards_conditions_check CHECK ((jsonb_typeof(conditions) = 'object'::text)),
    CONSTRAINT challenge_rewards_max_claims_per_cycle_check CHECK (((max_claims_per_cycle IS NULL) OR (max_claims_per_cycle > 0))),
    CONSTRAINT challenge_rewards_max_claims_per_day_check CHECK (((max_claims_per_day IS NULL) OR (max_claims_per_day > 0))),
    CONSTRAINT challenge_rewards_trigger_type_check CHECK ((trigger_type = ANY (ARRAY['DAILY_COMPLETION'::text, 'CONSECUTIVE_DAYS'::text, 'TOTAL_COMPLETED_DAYS'::text, 'ACTIVITY_COMPLETION'::text]))),
    CONSTRAINT challenge_rewards_trigger_value_check CHECK ((trigger_value >= 0)),
    CONSTRAINT chk_reward_activity_required CHECK (((trigger_type <> 'ACTIVITY_COMPLETION'::text) OR (activity_id IS NOT NULL))),
    CONSTRAINT chk_reward_trigger_value CHECK ((((trigger_type = ANY (ARRAY['CONSECUTIVE_DAYS'::text, 'TOTAL_COMPLETED_DAYS'::text])) AND (trigger_value > 0)) OR ((trigger_type = ANY (ARRAY['DAILY_COMPLETION'::text, 'ACTIVITY_COMPLETION'::text])) AND (trigger_value >= 0))))
);


--
-- Name: challenge_streak_recoveries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_streak_recoveries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    participant_id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    period text NOT NULL,
    missed_period_start date NOT NULL,
    recovery_method text NOT NULL,
    coins_spent bigint DEFAULT 0 NOT NULL,
    coin_transaction_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_streak_recoveries_coins_spent_check CHECK ((coins_spent >= 0)),
    CONSTRAINT challenge_streak_recoveries_period_check CHECK ((period = ANY (ARRAY['DAY'::text, 'WEEK'::text]))),
    CONSTRAINT challenge_streak_recoveries_recovery_method_check CHECK ((recovery_method = ANY (ARRAY['FREEZE'::text, 'COINS'::text]))),
    CONSTRAINT chk_recovery_payment CHECK ((((recovery_method = 'FREEZE'::text) AND (coins_spent = 0) AND (coin_transaction_id IS NULL)) OR ((recovery_method = 'COINS'::text) AND (((coins_spent = 0) AND (coin_transaction_id IS NULL)) OR ((coins_spent > 0) AND (coin_transaction_id IS NOT NULL))))))
);


--
-- Name: challenge_templates; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenge_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text DEFAULT ''::text,
    duration text DEFAULT '7d'::text,
    time_estimate text DEFAULT '30 min'::text,
    intensity text DEFAULT 'MEDIUM'::text,
    icon_url text,
    is_active boolean DEFAULT true,
    sort_order integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now(),
    category_id uuid,
    challenge_code text,
    duration_days integer,
    completion_mode text DEFAULT 'STREAK'::text NOT NULL,
    rules jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT challenge_templates_intensity_check CHECK ((intensity = ANY (ARRAY['LOW'::text, 'MEDIUM'::text, 'HIGH'::text]))),
    CONSTRAINT chk_template_completion_mode CHECK ((completion_mode = ANY (ARRAY['STREAK'::text, 'TOTAL_DAYS'::text]))),
    CONSTRAINT chk_template_duration CHECK (((duration_days IS NULL) OR ((duration_days >= 1) AND (duration_days <= 365)))),
    CONSTRAINT chk_template_rules CHECK ((jsonb_typeof(rules) = 'object'::text))
);


--
-- Name: challenges; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.challenges (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    template_id uuid,
    title text NOT NULL,
    status text DEFAULT 'ONGOING'::text NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    finished_at timestamp with time zone,
    challenge_kind text DEFAULT 'SOCIAL'::text NOT NULL,
    enrollment_start_at timestamp with time zone,
    enrollment_end_at timestamp with time zone,
    start_at timestamp with time zone,
    end_at timestamp with time zone,
    published_at timestamp with time zone,
    timezone text DEFAULT 'Asia/Kolkata'::text NOT NULL,
    is_reward_enabled boolean DEFAULT false NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    withdrawn_at timestamp with time zone,
    withdrawn_by uuid,
    description text,
    card_image_key text,
    progress_prompt_text text,
    CONSTRAINT challenges_status_check CHECK ((status = ANY (ARRAY['ONGOING'::text, 'FINISHED'::text, 'ABORTED'::text]))),
    CONSTRAINT chk_challenge_kind CHECK ((challenge_kind = ANY (ARRAY['SOCIAL'::text, 'OFFICIAL'::text]))),
    CONSTRAINT chk_challenge_timezone CHECK ((btrim(timezone) <> ''::text)),
    CONSTRAINT chk_challenge_windows CHECK ((((start_at IS NULL) OR (end_at IS NULL) OR (start_at < end_at)) AND ((enrollment_start_at IS NULL) OR (enrollment_end_at IS NULL) OR (enrollment_start_at < enrollment_end_at)) AND ((enrollment_end_at IS NULL) OR (end_at IS NULL) OR (enrollment_end_at <= end_at))))
);


--
-- Name: chat_history; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chat_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    messages jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: chia_manual_identity_usernames; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chia_manual_identity_usernames (
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    cognito_username text NOT NULL,
    previous_cognito_sub text,
    activated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT chia_manual_identity_usernames_check CHECK ((cognito_sub <> previous_cognito_sub))
);


--
-- Name: chia_pending_challenge_grants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chia_pending_challenge_grants (
    challenge_id uuid NOT NULL,
    rotation_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    answer_digest character(64) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    attested_at timestamp with time zone,
    CONSTRAINT chia_pending_challenge_grants_expires_at_check CHECK ((expires_at > '-infinity'::timestamp with time zone))
);


--
-- Name: chia_replacement_login_attestations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chia_replacement_login_attestations (
    rotation_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    old_cognito_sub text NOT NULL,
    new_cognito_sub text NOT NULL,
    cognito_pool_id text NOT NULL,
    cognito_client_id text NOT NULL,
    verified_at timestamp with time zone NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT chia_replacement_login_attestations_check CHECK ((new_cognito_sub <> old_cognito_sub)),
    CONSTRAINT chia_replacement_login_attestations_check1 CHECK ((expires_at > verified_at)),
    CONSTRAINT chia_replacement_login_attestations_check2 CHECK ((expires_at <= (verified_at + '00:02:00'::interval))),
    CONSTRAINT chia_replacement_login_attestations_new_cognito_sub_check CHECK ((length(new_cognito_sub) > 0)),
    CONSTRAINT chia_replacement_login_attestations_old_cognito_sub_check CHECK ((length(old_cognito_sub) > 0))
);


--
-- Name: cognito_identity_rotations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cognito_identity_rotations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    canonical_user_id uuid NOT NULL,
    mobile_digest character(64) NOT NULL,
    old_cognito_sub text NOT NULL,
    old_cognito_username text NOT NULL,
    new_cognito_sub text,
    new_cognito_username text NOT NULL,
    verified_send_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    state text DEFAULT 'reserved'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    activated_at timestamp with time zone,
    last_error_code text,
    CONSTRAINT cognito_identity_rotations_check CHECK (((state <> 'active'::text) OR ((new_cognito_sub IS NOT NULL) AND (verified_send_id IS NOT NULL) AND (activated_at IS NOT NULL)))),
    CONSTRAINT cognito_identity_rotations_state_check CHECK ((state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'active'::text, 'uncertain'::text, 'failed'::text])))
);


--
-- Name: coin_transactions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.coin_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    transaction_type text NOT NULL,
    amount bigint NOT NULL,
    reward_claim_id uuid,
    related_transaction_id uuid,
    source_type text NOT NULL,
    source_reference text,
    idempotency_key text NOT NULL,
    description text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_coin_idempotency_key CHECK ((length(TRIM(BOTH FROM idempotency_key)) > 0)),
    CONSTRAINT coin_transactions_check CHECK ((((transaction_type = 'EARN'::text) AND (amount > 0)) OR ((transaction_type = ANY (ARRAY['SPEND'::text, 'REVERSAL'::text, 'REVERSAL_RECOVERY'::text])) AND (amount < 0)) OR ((transaction_type = 'ADJUSTMENT'::text) AND (amount <> 0)))),
    CONSTRAINT coin_transactions_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text)),
    CONSTRAINT coin_transactions_transaction_type_check CHECK ((transaction_type = ANY (ARRAY['EARN'::text, 'SPEND'::text, 'REVERSAL'::text, 'REVERSAL_RECOVERY'::text, 'ADJUSTMENT'::text])))
);


--
-- Name: consultation_requests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.consultation_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid,
    full_name text NOT NULL,
    email text NOT NULL,
    phone text,
    message text,
    status text DEFAULT 'new'::text NOT NULL,
    user_id uuid,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: discount_codes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discount_codes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    discount_type text DEFAULT 'percent'::text NOT NULL,
    discount_value numeric DEFAULT 0 NOT NULL,
    scope text DEFAULT 'global'::text NOT NULL,
    program_id uuid,
    user_id uuid,
    max_uses integer,
    used_count integer DEFAULT 0 NOT NULL,
    valid_from timestamp with time zone,
    valid_until timestamp with time zone,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: discovery_filter_audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discovery_filter_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    filter_id uuid NOT NULL,
    actor_user_id uuid,
    action text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_audit_action CHECK ((action = ANY (ARRAY['CREATE'::text, 'UPDATE'::text, 'ACTIVATE'::text, 'DEACTIVATE'::text, 'REORDER'::text, 'SOFT_DELETE'::text, 'ITEM_ADD'::text, 'ITEM_UPDATE'::text, 'ITEM_REMOVE'::text, 'SEED'::text]))),
    CONSTRAINT chk_discovery_audit_new_no_pii CHECK (((new_values IS NULL) OR (NOT (new_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_discovery_audit_new_object CHECK (((new_values IS NULL) OR (jsonb_typeof(new_values) = 'object'::text))),
    CONSTRAINT chk_discovery_audit_old_no_pii CHECK (((old_values IS NULL) OR (NOT (old_values ?| ARRAY['email'::text, 'mobile_no'::text, 'phone'::text, 'full_name'::text, 'ip_address'::text, 'user_agent'::text])))),
    CONSTRAINT chk_discovery_audit_old_object CHECK (((old_values IS NULL) OR (jsonb_typeof(old_values) = 'object'::text)))
);


--
-- Name: discovery_filter_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discovery_filter_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    filter_id uuid NOT NULL,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    profile_id uuid,
    story_id uuid,
    challenge_id uuid,
    item_action text NOT NULL,
    pin_order integer,
    added_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_filter_items_action CHECK ((item_action = ANY (ARRAY['INCLUDE'::text, 'EXCLUDE'::text, 'PIN'::text]))),
    CONSTRAINT chk_discovery_filter_items_entity_type CHECK ((entity_type = ANY (ARRAY['PROFILE'::text, 'STORY'::text, 'CHALLENGE'::text]))),
    CONSTRAINT chk_discovery_filter_items_pin_order CHECK ((((item_action = 'PIN'::text) AND (pin_order IS NOT NULL) AND (pin_order >= 0)) OR ((item_action <> 'PIN'::text) AND (pin_order IS NULL)))),
    CONSTRAINT chk_discovery_filter_items_typed_fk CHECK ((((entity_type = 'PROFILE'::text) AND (profile_id IS NOT NULL) AND (profile_id = entity_id) AND (story_id IS NULL) AND (challenge_id IS NULL)) OR ((entity_type = 'STORY'::text) AND (story_id IS NOT NULL) AND (story_id = entity_id) AND (profile_id IS NULL) AND (challenge_id IS NULL)) OR ((entity_type = 'CHALLENGE'::text) AND (challenge_id IS NOT NULL) AND (challenge_id = entity_id) AND (profile_id IS NULL) AND (story_id IS NULL))))
);


--
-- Name: discovery_filters; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discovery_filters (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    seed_key text,
    name text NOT NULL,
    description text,
    content_type text NOT NULL,
    selection_mode text NOT NULL,
    rules_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    sort_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT false NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_discovery_filters_content_type CHECK ((content_type = ANY (ARRAY['PROFILE'::text, 'STORY'::text, 'CHALLENGE'::text]))),
    CONSTRAINT chk_discovery_filters_deleted_inactive CHECK (((deleted_at IS NULL) OR (is_active = false))),
    CONSTRAINT chk_discovery_filters_display_order_nonneg CHECK ((display_order >= 0)),
    CONSTRAINT chk_discovery_filters_manual_empty_rules CHECK (((selection_mode <> 'MANUAL'::text) OR (rules_json = '{}'::jsonb))),
    CONSTRAINT chk_discovery_filters_name_nonblank CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 80))),
    CONSTRAINT chk_discovery_filters_rules_object CHECK ((jsonb_typeof(rules_json) = 'object'::text)),
    CONSTRAINT chk_discovery_filters_seed_key_format CHECK (((seed_key IS NULL) OR (seed_key ~ '^[a-z0-9_]{2,50}$'::text))),
    CONSTRAINT chk_discovery_filters_selection_mode CHECK ((selection_mode = ANY (ARRAY['MANUAL'::text, 'AUTOMATIC'::text, 'HYBRID'::text]))),
    CONSTRAINT chk_discovery_filters_sort_object CHECK ((jsonb_typeof(sort_config) = 'object'::text)),
    CONSTRAINT chk_discovery_filters_version_pos CHECK ((version >= 1))
);


--
-- Name: disease_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.disease_profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    time_range text DEFAULT '30d'::text NOT NULL,
    diagnosed_conditions jsonb DEFAULT '[]'::jsonb NOT NULL,
    nutrition_deficiencies jsonb DEFAULT '[]'::jsonb NOT NULL,
    risk_factors jsonb DEFAULT '[]'::jsonb NOT NULL,
    summary text,
    reports_analyzed integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    processed_insight_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    processed_vital_hash text
);


--
-- Name: document_sharing; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_sharing (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    shared_by_user_id uuid NOT NULL,
    shared_at timestamp with time zone DEFAULT now() NOT NULL,
    revoked_at timestamp with time zone
);


--
-- Name: error_pages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.error_pages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title character varying(255),
    message text NOT NULL,
    image_url text NOT NULL,
    action_label character varying(80) DEFAULT 'Retry'::character varying,
    is_active boolean DEFAULT true,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: event_rsvps; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.event_rsvps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_slug text NOT NULL,
    name text NOT NULL,
    mobile text NOT NULL,
    flat_no text NOT NULL,
    members jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    user_agent text,
    ip_address text
);


--
-- Name: expert_availability; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.expert_availability (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    expert_id uuid NOT NULL,
    day_of_week smallint,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    is_recurring boolean DEFAULT true NOT NULL,
    specific_date date,
    is_blocked boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT expert_availability_day_of_week_check CHECK (((day_of_week >= 0) AND (day_of_week <= 6)))
);


--
-- Name: expert_categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.expert_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    icon text DEFAULT 'user'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: expert_data_permissions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.expert_data_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    expert_id uuid NOT NULL,
    data_field text NOT NULL,
    can_view boolean DEFAULT false NOT NULL
);


--
-- Name: expert_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.expert_profiles (
    id uuid NOT NULL,
    category_id uuid NOT NULL,
    bio text,
    certifications jsonb DEFAULT '[]'::jsonb,
    specializations jsonb DEFAULT '[]'::jsonb,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    medical_titles jsonb DEFAULT '[]'::jsonb,
    registration_number text
);


--
-- Name: food_items_cache; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.food_items_cache (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    calories double precision DEFAULT 0,
    protein double precision DEFAULT 0,
    carbs double precision DEFAULT 0,
    fat double precision DEFAULT 0,
    fiber double precision DEFAULT 0,
    icon text,
    serving_description text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: food_recommendations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.food_recommendations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    insight_id uuid,
    category text DEFAULT 'recommended'::text NOT NULL,
    food_name text NOT NULL,
    reason text,
    severity text DEFAULT 'info'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    emoji text DEFAULT '???'::text,
    image_url text
);


--
-- Name: health_comments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.health_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid,
    author_id uuid NOT NULL,
    content text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    vital_id uuid
);


--
-- Name: health_insights; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.health_insights (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    document_id uuid,
    summary text,
    other_findings jsonb DEFAULT '[]'::jsonb,
    report_date date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    label text
);


--
-- Name: ht_moderation_schema_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ht_moderation_schema_versions (
    version text NOT NULL,
    checksum_hint text NOT NULL,
    applied_at timestamp with time zone DEFAULT transaction_timestamp() NOT NULL,
    applied_by name DEFAULT CURRENT_USER NOT NULL
);


--
-- Name: invitations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.invitations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    email text NOT NULL,
    mobile_no text,
    role public.app_role DEFAULT 'user'::public.app_role NOT NULL,
    invited_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT valid_role CHECK ((role = ANY (ARRAY['user'::public.app_role, 'admin'::public.app_role])))
);


--
-- Name: job_applications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.job_applications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    job_posting_id uuid NOT NULL,
    applicant_name text NOT NULL,
    email text NOT NULL,
    contact_number text,
    address text,
    education jsonb DEFAULT '[]'::jsonb,
    job_location text,
    experience text,
    skills text,
    projects text,
    certifications text,
    cv_url text,
    why_apply text,
    status text DEFAULT 'submitted'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT job_applications_status_check CHECK ((status = ANY (ARRAY['submitted'::text, 'reviewed'::text, 'shortlisted'::text, 'rejected'::text])))
);


--
-- Name: job_postings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.job_postings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    job_description text,
    requirements text,
    job_location text,
    experience text,
    skills text,
    is_published boolean DEFAULT false NOT NULL,
    enabled_fields jsonb DEFAULT '["applicant_name", "email", "contact_number", "address", "education", "job_description", "requirements", "experience", "skills", "projects", "certifications", "cv", "why_apply"]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    number_of_openings integer DEFAULT 1,
    opening_type text DEFAULT 'full_time'::text NOT NULL,
    intern_type text,
    intern_duration text,
    social_links jsonb DEFAULT '[]'::jsonb
);


--
-- Name: lead_activities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.lead_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lead_id uuid NOT NULL,
    action text NOT NULL,
    detail text,
    performed_by uuid,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: lead_notes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.lead_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lead_id uuid NOT NULL,
    author_id uuid NOT NULL,
    content text NOT NULL,
    note_type text DEFAULT 'general'::text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: leads; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.leads (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    full_name text,
    email text,
    phone text,
    source text DEFAULT 'website'::text,
    program_id uuid,
    user_id uuid,
    survey_responses jsonb DEFAULT '[]'::jsonb,
    survey_completed boolean DEFAULT false,
    stage text DEFAULT 'new_lead'::text NOT NULL,
    assigned_to uuid,
    interview_scheduled_at timestamp with time zone,
    key_findings text,
    conversation_summary text,
    is_probable_lead boolean,
    lost_reason text,
    what_would_convert text,
    phone_verified boolean DEFAULT false
);


--
-- Name: mandatory_data_flags; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mandatory_data_flags (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id uuid NOT NULL,
    data_field text NOT NULL,
    is_required boolean DEFAULT true NOT NULL
);


--
-- Name: masterclasses; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.masterclasses (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    thumbnail_url text,
    is_published boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: mm_player_themes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mm_player_themes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    theme_name character varying(100) NOT NULL,
    bg_color character varying(50) NOT NULL,
    accent_color character varying(50) NOT NULL,
    is_dark_mode boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: mm_sessions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mm_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title character varying(255) NOT NULL,
    description text,
    audio_url character varying(1024) NOT NULL,
    image_url character varying(1024),
    duration_seconds integer NOT NULL,
    author character varying(255),
    rating real DEFAULT 0.0,
    rating_count integer DEFAULT 0,
    filter_tag public.filter_tag_type NOT NULL,
    level_type public.level_type_enum NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    video_url character varying,
    video_mute public.video_mute_type DEFAULT 'MUTE'::public.video_mute_type,
    blur_cutain boolean DEFAULT false NOT NULL
);


--
-- Name: mm_user_history; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mm_user_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid NOT NULL,
    progress_seconds integer DEFAULT 0,
    completed boolean DEFAULT false,
    last_played_at timestamp with time zone DEFAULT now()
);


--
-- Name: moderation_actions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_actions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    subject_user_id uuid NOT NULL,
    actor_user_id uuid,
    action_type text NOT NULL,
    reason_code text,
    client_request_id uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_actions_action_type_check CHECK ((action_type = ANY (ARRAY['REPORT_RECEIVED'::text, 'CONTENT_HIDDEN'::text, 'CONTENT_RESTORED'::text, 'CASE_ESCALATED'::text, 'CASE_ASSIGNED'::text, 'CASE_DECIDED'::text, 'WARNING_SENT'::text, 'STRIKE_ISSUED'::text, 'STRIKE_OVERTURNED'::text, 'RESTRICTION_APPLIED'::text, 'RESTRICTION_REVOKED'::text, 'USER_BLOCKED'::text, 'USER_UNBLOCKED'::text, 'USER_MUTED'::text, 'USER_UNMUTED'::text, 'APPEAL_DECIDED'::text, 'EVIDENCE_RETAINED'::text, 'OTHER'::text]))),
    CONSTRAINT moderation_actions_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text))
);


--
-- Name: moderation_appeal_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_appeal_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appeal_id uuid NOT NULL,
    author_user_id uuid NOT NULL,
    author_role text NOT NULL,
    message text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_appeal_messages_author_role_check CHECK ((author_role = ANY (ARRAY['APPELLANT'::text, 'MODERATOR'::text, 'ADMIN'::text]))),
    CONSTRAINT moderation_appeal_messages_message_check CHECK (((length(btrim(message)) >= 1) AND (length(btrim(message)) <= 4000)))
);


--
-- Name: moderation_appeals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_appeals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    appellant_user_id uuid NOT NULL,
    case_id uuid,
    strike_id uuid,
    restriction_id uuid,
    action_id uuid,
    appeal_reason text NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    reviewer_user_id uuid,
    decision_notes text,
    decided_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_appeals_appeal_reason_check CHECK (((length(btrim(appeal_reason)) >= 5) AND (length(btrim(appeal_reason)) <= 4000))),
    CONSTRAINT moderation_appeals_check CHECK ((num_nonnulls(case_id, strike_id, restriction_id, action_id) = 1)),
    CONSTRAINT moderation_appeals_check1 CHECK (((status <> ALL (ARRAY['APPROVED'::text, 'REJECTED'::text])) OR ((decided_at IS NOT NULL) AND (reviewer_user_id IS NOT NULL)))),
    CONSTRAINT moderation_appeals_decision_notes_check CHECK (((decision_notes IS NULL) OR (length(decision_notes) <= 4000))),
    CONSTRAINT moderation_appeals_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text, 'APPROVED'::text, 'REJECTED'::text, 'WITHDRAWN'::text])))
);


--
-- Name: moderation_audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    actor_user_id uuid,
    subject_user_id uuid,
    entity_type text NOT NULL,
    entity_id uuid,
    event_type text NOT NULL,
    old_values jsonb,
    new_values jsonb,
    context jsonb DEFAULT '{}'::jsonb NOT NULL,
    request_id uuid,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_audit_log_context_check CHECK ((jsonb_typeof(context) = 'object'::text)),
    CONSTRAINT moderation_audit_log_entity_type_check CHECK (((length(btrim(entity_type)) >= 2) AND (length(btrim(entity_type)) <= 80))),
    CONSTRAINT moderation_audit_log_event_type_check CHECK (((length(btrim(event_type)) >= 2) AND (length(btrim(event_type)) <= 120))),
    CONSTRAINT moderation_audit_log_new_values_check CHECK (((new_values IS NULL) OR (jsonb_typeof(new_values) = 'object'::text))),
    CONSTRAINT moderation_audit_log_old_values_check CHECK (((old_values IS NULL) OR (jsonb_typeof(old_values) = 'object'::text)))
);


--
-- Name: moderation_cases; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_cases (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    subject_user_id uuid NOT NULL,
    status text DEFAULT 'OPEN'::text NOT NULL,
    priority text DEFAULT 'NORMAL'::text NOT NULL,
    opened_reason text NOT NULL,
    review_due_at timestamp with time zone,
    assigned_to uuid,
    decision text,
    decision_reason text,
    decided_by uuid,
    decided_at timestamp with time zone,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_cases_check CHECK ((((decision IS NULL) AND (decided_at IS NULL)) OR ((decision IS NOT NULL) AND (decided_at IS NOT NULL)))),
    CONSTRAINT moderation_cases_check1 CHECK (((status <> ALL (ARRAY['RESOLVED'::text, 'CLOSED'::text])) OR (resolved_at IS NOT NULL))),
    CONSTRAINT moderation_cases_check2 CHECK (((decision IS NULL) OR (decided_by IS NOT NULL))),
    CONSTRAINT moderation_cases_check3 CHECK (((review_due_at IS NULL) OR (review_due_at >= created_at))),
    CONSTRAINT moderation_cases_decision_check CHECK ((decision = ANY (ARRAY['CONFIRMED'::text, 'DISMISSED'::text, 'PARTIALLY_CONFIRMED'::text, 'NO_ACTION'::text]))),
    CONSTRAINT moderation_cases_opened_reason_check CHECK (((length(btrim(opened_reason)) >= 2) AND (length(btrim(opened_reason)) <= 120))),
    CONSTRAINT moderation_cases_priority_check CHECK ((priority = ANY (ARRAY['NORMAL'::text, 'HIGH'::text, 'CRITICAL'::text]))),
    CONSTRAINT moderation_cases_status_check CHECK ((status = ANY (ARRAY['OPEN'::text, 'PRIORITY'::text, 'CRITICAL'::text, 'UNDER_REVIEW'::text, 'RESOLVED'::text, 'CLOSED'::text]))),
    CONSTRAINT moderation_cases_target_type_check CHECK ((target_type = ANY (ARRAY['USER'::text, 'STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text])))
);


--
-- Name: moderation_categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_categories (
    code text NOT NULL,
    display_name text NOT NULL,
    severity text NOT NULL,
    requires_priority_review boolean DEFAULT false NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    public_reporting_enabled boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_categories_code_check CHECK ((code ~ '^[A-Z][A-Z0-9_]{1,63}$'::text)),
    CONSTRAINT moderation_categories_display_name_check CHECK (((length(btrim(display_name)) >= 2) AND (length(btrim(display_name)) <= 120))),
    CONSTRAINT moderation_categories_severity_check CHECK ((severity = ANY (ARRAY['MINOR'::text, 'STANDARD'::text, 'HIGH'::text, 'CRITICAL'::text])))
);


--
-- Name: moderation_content_state; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_content_state (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    state text DEFAULT 'VISIBLE'::text NOT NULL,
    reason_code text,
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    changed_by_user_id uuid,
    version bigint DEFAULT 1 NOT NULL,
    CONSTRAINT moderation_content_state_check CHECK (((state = ANY (ARRAY['VISIBLE'::text, 'RESTORED'::text])) OR (reason_code IS NOT NULL))),
    CONSTRAINT moderation_content_state_state_check CHECK ((state = ANY (ARRAY['VISIBLE'::text, 'SOFT_HIDDEN'::text, 'BLOCKED'::text, 'RESTORED'::text]))),
    CONSTRAINT moderation_content_state_target_type_check CHECK ((target_type = ANY (ARRAY['STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text]))),
    CONSTRAINT moderation_content_state_version_check CHECK ((version > 0))
);


--
-- Name: moderation_evidence; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_evidence (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid NOT NULL,
    report_id uuid,
    submitted_by uuid,
    evidence_kind text NOT NULL,
    storage_key text,
    sha256_hex text,
    content_type text,
    byte_size bigint,
    description text,
    retention_until timestamp with time zone,
    legal_hold boolean DEFAULT false NOT NULL,
    redacted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_evidence_byte_size_check CHECK (((byte_size IS NULL) OR (byte_size >= 0))),
    CONSTRAINT moderation_evidence_content_type_check CHECK (((content_type IS NULL) OR (length(content_type) <= 128))),
    CONSTRAINT moderation_evidence_description_check CHECK (((description IS NULL) OR (length(description) <= 2000))),
    CONSTRAINT moderation_evidence_evidence_kind_check CHECK ((evidence_kind = ANY (ARRAY['CONTENT_SNAPSHOT'::text, 'SCREENSHOT'::text, 'MEDIA'::text, 'TEXT'::text, 'METADATA'::text, 'EXTERNAL_REFERENCE'::text]))),
    CONSTRAINT moderation_evidence_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_evidence_storage_key_check CHECK (((storage_key IS NULL) OR ((length(storage_key) >= 1) AND (length(storage_key) <= 1024) AND (storage_key !~ '^https?://'::text))))
);


--
-- Name: moderation_legacy_media_attachments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_legacy_media_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    content_type text DEFAULT 'STORY'::text NOT NULL,
    story_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    bucket_name text NOT NULL,
    object_key text NOT NULL,
    source_reference_fingerprint text NOT NULL,
    object_verified_at timestamp with time zone,
    owner_verified_at timestamp with time zone,
    verification_note text,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by text NOT NULL,
    retention_policy_code text,
    retention_until timestamp with time zone,
    deletion_requested_at timestamp with time zone,
    deletion_reason text,
    purged_at timestamp with time zone,
    CONSTRAINT moderation_legacy_media_attachment_object_check CHECK (((length(TRIM(BOTH FROM bucket_name)) > 0) AND (length(TRIM(BOTH FROM object_key)) > 0))),
    CONSTRAINT moderation_legacy_media_attachment_provenance_check CHECK ((length(TRIM(BOTH FROM source_reference_fingerprint)) = 64)),
    CONSTRAINT moderation_legacy_media_attachment_retention_check CHECK ((((deletion_requested_at IS NULL) AND (deletion_reason IS NULL) AND (purged_at IS NULL) AND (retention_policy_code IS NULL) AND (retention_until IS NULL)) OR ((deletion_requested_at IS NOT NULL) AND (length(TRIM(BOTH FROM deletion_reason)) > 0) AND ((purged_at IS NULL) OR ((retention_policy_code IS NOT NULL) AND (retention_until IS NOT NULL) AND (purged_at >= retention_until)))))),
    CONSTRAINT moderation_legacy_media_attachments_content_type_check CHECK ((content_type = 'STORY'::text))
);


--
-- Name: TABLE moderation_legacy_media_attachments; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.moderation_legacy_media_attachments IS 'Verified historical Story-media evidence. Never synthesize upload intents; retain independently of Story deletion.';


--
-- Name: moderation_media_upload_intents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_media_upload_intents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    uploader_user_id uuid NOT NULL,
    bucket_name text NOT NULL,
    object_key text NOT NULL,
    purpose text NOT NULL,
    destination_type text,
    destination_id uuid,
    status text DEFAULT 'ISSUED'::text NOT NULL,
    content_type text,
    expected_byte_size bigint,
    sha256_hex text,
    issued_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    uploaded_at timestamp with time zone,
    attached_at timestamp with time zone,
    attached_target_type text,
    attached_target_id uuid,
    revoked_at timestamp with time zone,
    request_id uuid,
    CONSTRAINT moderation_media_upload_intents_bucket_name_check CHECK (((length(btrim(bucket_name)) >= 3) AND (length(btrim(bucket_name)) <= 255))),
    CONSTRAINT moderation_media_upload_intents_check CHECK ((expires_at > issued_at)),
    CONSTRAINT moderation_media_upload_intents_check1 CHECK (((destination_type = 'TRIBE'::text) OR (destination_id IS NULL))),
    CONSTRAINT moderation_media_upload_intents_check2 CHECK (((destination_type <> 'TRIBE'::text) OR (destination_id IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_check3 CHECK (((status <> 'ATTACHED'::text) OR ((attached_at IS NOT NULL) AND (attached_target_type IS NOT NULL) AND (attached_target_id IS NOT NULL)))),
    CONSTRAINT moderation_media_upload_intents_check4 CHECK (((status <> 'UPLOADED'::text) OR (uploaded_at IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_check5 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT moderation_media_upload_intents_content_type_check CHECK (((content_type IS NULL) OR (length(content_type) <= 128))),
    CONSTRAINT moderation_media_upload_intents_destination_type_check CHECK ((destination_type = ANY (ARRAY['PERSONAL'::text, 'COMMUNITY'::text, 'TRIBE'::text, 'PROFILE'::text]))),
    CONSTRAINT moderation_media_upload_intents_expected_byte_size_check CHECK (((expected_byte_size IS NULL) OR ((expected_byte_size >= 0) AND (expected_byte_size <= 104857600)))),
    CONSTRAINT moderation_media_upload_intents_object_key_check CHECK (((length(btrim(object_key)) >= 1) AND (length(btrim(object_key)) <= 1024) AND (object_key !~ '^https?://'::text))),
    CONSTRAINT moderation_media_upload_intents_purpose_check CHECK ((purpose = ANY (ARRAY['STORY'::text, 'BOARD_POST'::text, 'SNAPSHOT'::text, 'TRIBE_POST'::text, 'PROFILE'::text, 'OTHER'::text]))),
    CONSTRAINT moderation_media_upload_intents_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_media_upload_intents_status_check CHECK ((status = ANY (ARRAY['ISSUED'::text, 'UPLOADED'::text, 'ATTACHED'::text, 'EXPIRED'::text, 'REVOKED'::text])))
);


--
-- Name: moderation_outbox; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_outbox (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_type text NOT NULL,
    aggregate_type text NOT NULL,
    aggregate_id uuid NOT NULL,
    idempotency_key text NOT NULL,
    payload jsonb NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    available_at timestamp with time zone DEFAULT now() NOT NULL,
    locked_until timestamp with time zone,
    last_error_code text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    delivered_at timestamp with time zone,
    CONSTRAINT moderation_outbox_aggregate_type_check CHECK (((length(btrim(aggregate_type)) >= 2) AND (length(btrim(aggregate_type)) <= 80))),
    CONSTRAINT moderation_outbox_attempt_count_check CHECK ((attempt_count >= 0)),
    CONSTRAINT moderation_outbox_event_type_check CHECK (((length(btrim(event_type)) >= 2) AND (length(btrim(event_type)) <= 120))),
    CONSTRAINT moderation_outbox_idempotency_key_check CHECK (((length(btrim(idempotency_key)) >= 4) AND (length(btrim(idempotency_key)) <= 200))),
    CONSTRAINT moderation_outbox_payload_check CHECK ((jsonb_typeof(payload) = 'object'::text)),
    CONSTRAINT moderation_outbox_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'PROCESSING'::text, 'DELIVERED'::text, 'FAILED'::text, 'DEAD_LETTER'::text])))
);


--
-- Name: moderation_policy_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_policy_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    policy_kind text NOT NULL,
    version text NOT NULL,
    effective_at timestamp with time zone NOT NULL,
    retired_at timestamp with time zone,
    document_url text,
    sha256_hex text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_policy_versions_check CHECK (((retired_at IS NULL) OR (retired_at > effective_at))),
    CONSTRAINT moderation_policy_versions_document_url_check CHECK (((document_url IS NULL) OR (length(document_url) <= 2048))),
    CONSTRAINT moderation_policy_versions_policy_kind_check CHECK ((policy_kind = ANY (ARRAY['TERMS_OF_SERVICE'::text, 'COMMUNITY_GUIDELINES'::text, 'MODERATION_POLICY'::text]))),
    CONSTRAINT moderation_policy_versions_sha256_hex_check CHECK (((sha256_hex IS NULL) OR (sha256_hex ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT moderation_policy_versions_version_check CHECK (((length(btrim(version)) >= 1) AND (length(btrim(version)) <= 64)))
);


--
-- Name: moderation_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    case_id uuid,
    reporter_user_id uuid NOT NULL,
    subject_user_id uuid NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    category_code text NOT NULL,
    severity_snapshot text NOT NULL,
    details text,
    status text DEFAULT 'OPEN'::text NOT NULL,
    submitted_at timestamp with time zone DEFAULT now() NOT NULL,
    resolved_at timestamp with time zone,
    reviewed_by uuid,
    client_request_id uuid,
    CONSTRAINT moderation_reports_check CHECK ((reporter_user_id <> subject_user_id)),
    CONSTRAINT moderation_reports_check1 CHECK (((case_id IS NOT NULL) OR (status = 'OPEN'::text))),
    CONSTRAINT moderation_reports_check2 CHECK (((status <> ALL (ARRAY['CONFIRMED'::text, 'DISMISSED'::text, 'WITHDRAWN'::text])) OR (resolved_at IS NOT NULL))),
    CONSTRAINT moderation_reports_details_check CHECK (((details IS NULL) OR (length(details) <= 4000))),
    CONSTRAINT moderation_reports_severity_snapshot_check CHECK ((severity_snapshot = ANY (ARRAY['MINOR'::text, 'STANDARD'::text, 'HIGH'::text, 'CRITICAL'::text]))),
    CONSTRAINT moderation_reports_status_check CHECK ((status = ANY (ARRAY['OPEN'::text, 'UNDER_REVIEW'::text, 'CONFIRMED'::text, 'DISMISSED'::text, 'WITHDRAWN'::text]))),
    CONSTRAINT moderation_reports_target_type_check CHECK ((target_type = ANY (ARRAY['USER'::text, 'STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text])))
);


--
-- Name: moderation_restrictions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_restrictions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    case_id uuid,
    strike_id uuid,
    restriction_type text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    source_rule text NOT NULL,
    reason_code text NOT NULL,
    starts_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    revoked_at timestamp with time zone,
    revoked_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_restrictions_check CHECK (((expires_at IS NULL) OR (expires_at > starts_at))),
    CONSTRAINT moderation_restrictions_check1 CHECK (((restriction_type = ANY (ARRAY['PROVISIONAL_SOCIAL_SUSPENSION'::text, 'SOCIAL_DISABLED'::text])) OR (expires_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check2 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check3 CHECK (((status <> 'COMPLETED'::text) OR (expires_at IS NOT NULL))),
    CONSTRAINT moderation_restrictions_check4 CHECK (((restriction_type <> 'SOCIAL_DISABLED'::text) OR (expires_at IS NULL))),
    CONSTRAINT moderation_restrictions_reason_code_check CHECK (((length(btrim(reason_code)) >= 2) AND (length(btrim(reason_code)) <= 120))),
    CONSTRAINT moderation_restrictions_restriction_type_check CHECK ((restriction_type = ANY (ARRAY['POSTING_FREEZE'::text, 'POSTING_RESTRICTED'::text, 'PROVISIONAL_SOCIAL_SUSPENSION'::text, 'SOCIAL_DISABLED'::text, 'COMMENT_RESTRICTED'::text, 'MESSAGING_RESTRICTED'::text]))),
    CONSTRAINT moderation_restrictions_source_rule_check CHECK ((source_rule = ANY (ARRAY['RULE_B'::text, 'CRITICAL_BYPASS'::text, 'STRIKE_7'::text, 'STRIKE_8'::text, 'STRIKE_9'::text, 'STRIKE_10_PLUS'::text, 'POST_PROBATION'::text, 'MANUAL'::text, 'APPEAL_REVIEW'::text]))),
    CONSTRAINT moderation_restrictions_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'REVOKED'::text, 'COMPLETED'::text])))
);


--
-- Name: moderation_rule_firings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_rule_firings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rule_code text NOT NULL,
    subject_user_id uuid NOT NULL,
    target_type text,
    target_id uuid,
    window_start timestamp with time zone,
    window_end timestamp with time zone,
    case_id uuid,
    restriction_id uuid,
    decision_key text NOT NULL,
    fired_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_rule_firings_check CHECK (((window_end IS NULL) OR ((window_start IS NOT NULL) AND (window_end > window_start)))),
    CONSTRAINT moderation_rule_firings_check1 CHECK (((target_type IS NULL) = (target_id IS NULL))),
    CONSTRAINT moderation_rule_firings_decision_key_check CHECK (((length(btrim(decision_key)) >= 8) AND (length(btrim(decision_key)) <= 200))),
    CONSTRAINT moderation_rule_firings_rule_code_check CHECK ((rule_code = ANY (ARRAY['CONTENT_SPIKE'::text, 'USER_SPREE'::text, 'CRITICAL_BYPASS'::text, 'STRIKE_ESCALATION'::text, 'PROBATION_VIOLATION'::text])))
);


--
-- Name: moderation_strike_batches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_strike_batches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    batch_type text NOT NULL,
    warning_notification_id uuid,
    warning_delivered_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_strike_batches_batch_type_check CHECK ((batch_type = ANY (ARRAY['PRE_FIRST_WARNING'::text, 'INDIVIDUAL'::text]))),
    CONSTRAINT moderation_strike_batches_check CHECK (((batch_type = 'PRE_FIRST_WARNING'::text) OR (warning_notification_id IS NULL)))
);


--
-- Name: moderation_strike_content; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_strike_content (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    strike_id uuid NOT NULL,
    target_type text NOT NULL,
    target_id uuid NOT NULL,
    content_published_at timestamp with time zone,
    linked_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_strike_content_target_type_check CHECK ((target_type = ANY (ARRAY['STORY'::text, 'TRIBE_POST'::text, 'BOARD_POST'::text, 'STORY_COMMENT'::text, 'TRIBE_COMMENT'::text, 'BOARD_COMMENT'::text, 'THOUGHT'::text, 'SNAPSHOT'::text, 'SNAPSHOT_COMMENT'::text, 'REVIEW'::text, 'USER_PROFILE'::text, 'OTHER_CONTENT'::text])))
);


--
-- Name: moderation_strikes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_strikes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    batch_id uuid NOT NULL,
    case_id uuid NOT NULL,
    reason_code text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    issued_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone DEFAULT (now() + '365 days'::interval) NOT NULL,
    overturned_at timestamp with time zone,
    overturned_by uuid,
    CONSTRAINT moderation_strikes_check CHECK ((expires_at > issued_at)),
    CONSTRAINT moderation_strikes_check1 CHECK (((status <> 'OVERTURNED'::text) OR ((overturned_at IS NOT NULL) AND (overturned_by IS NOT NULL)))),
    CONSTRAINT moderation_strikes_reason_code_check CHECK (((length(btrim(reason_code)) >= 2) AND (length(btrim(reason_code)) <= 120))),
    CONSTRAINT moderation_strikes_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'OVERTURNED'::text, 'VOIDED'::text])))
);


--
-- Name: moderation_target_types; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_target_types (
    code text NOT NULL,
    is_user_generated boolean DEFAULT true NOT NULL,
    is_enabled boolean DEFAULT false NOT NULL,
    reportable boolean DEFAULT false NOT NULL,
    posting_restriction_applies boolean DEFAULT false NOT NULL,
    note text,
    CONSTRAINT moderation_target_types_code_check CHECK ((code ~ '^[A-Z][A-Z0-9_]{1,63}$'::text))
);


--
-- Name: moderation_user_state; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_user_state (
    user_id uuid NOT NULL,
    first_warning_delivered_at timestamp with time zone,
    last_30_day_restriction_ended_at timestamp with time zone,
    probation_expires_at timestamp with time zone,
    last_review_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT moderation_user_state_check CHECK (((probation_expires_at IS NULL) OR (last_30_day_restriction_ended_at IS NOT NULL))),
    CONSTRAINT moderation_user_state_check1 CHECK (((probation_expires_at IS NULL) OR (probation_expires_at > last_30_day_restriction_ended_at)))
);


--
-- Name: modules; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.modules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    masterclass_id uuid NOT NULL,
    title text NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    content jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    is_bonus boolean DEFAULT false NOT NULL
);


--
-- Name: msg91_webhook_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.msg91_webhook_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    uuid text,
    crqid text,
    requested_at text,
    request_id text,
    tel_num text,
    country_name text,
    status text,
    event_name text,
    event text,
    sender_id text,
    delivery_time text,
    credit numeric,
    sms_length integer,
    pause_reason text,
    voice_retry_count integer,
    otp_retry integer,
    verified boolean,
    otp_ver_count integer,
    failure_reason text,
    user_ip text,
    flow_id text,
    dlt_te_id text,
    campaign_name text,
    telecom_circle text,
    circle_description text,
    ts text,
    raw_payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    type text NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    read boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: nutrition_diary; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.nutrition_diary (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    date date DEFAULT CURRENT_DATE NOT NULL,
    meal_type text NOT NULL,
    name text NOT NULL,
    calories double precision DEFAULT 0,
    protein double precision DEFAULT 0,
    carbs double precision DEFAULT 0,
    fat double precision DEFAULT 0,
    fiber double precision DEFAULT 0,
    icon text,
    source text DEFAULT 'manual'::text,
    image_url text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT nutrition_diary_meal_type_check CHECK ((meal_type = ANY (ARRAY['breakfast'::text, 'lunch'::text, 'dinner'::text, 'snacks'::text])))
);


--
-- Name: nutrition_goals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.nutrition_goals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    daily_calories double precision DEFAULT 2500,
    daily_protein double precision,
    daily_carbs double precision,
    daily_fat double precision,
    daily_fiber double precision,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: otp_auth_challenges; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.otp_auth_challenges (
    id uuid NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    cognito_username text NOT NULL,
    cognito_sub text NOT NULL,
    nonce_digest character(64) NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT otp_auth_challenges_check CHECK ((expires_at > created_at))
);


--
-- Name: otp_auth_grants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.otp_auth_grants (
    id uuid NOT NULL,
    challenge_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    verified_attempt_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    pool_id text NOT NULL,
    client_id text NOT NULL,
    secret_digest character(64) NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT otp_auth_grants_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_grants_purpose_check CHECK ((purpose = 'mobile_login'::text))
);


--
-- Name: otp_auth_login_sends; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.otp_auth_login_sends (
    id uuid NOT NULL,
    mobile_digest character(64) NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    state text NOT NULL,
    code_digest character(64),
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    CONSTRAINT otp_auth_login_sends_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_login_sends_check1 CHECK (((state <> ALL (ARRAY['verifying'::text, 'verified'::text])) OR (code_digest IS NOT NULL))),
    CONSTRAINT otp_auth_login_sends_purpose_check CHECK ((purpose = ANY (ARRAY['mobile_login'::text, 'mobile_link'::text, 'password_recovery'::text, 'account_deactivation'::text, 'account_deletion'::text]))),
    CONSTRAINT otp_auth_login_sends_state_check CHECK ((state = ANY (ARRAY['sending'::text, 'sent'::text, 'verifying'::text, 'verified'::text, 'failed'::text, 'uncertain'::text, 'expired'::text])))
);


--
-- Name: otp_auth_verified_attempts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.otp_auth_verified_attempts (
    id uuid NOT NULL,
    mobile_digest character(64) NOT NULL,
    canonical_user_id uuid NOT NULL,
    cognito_sub text NOT NULL,
    purpose text DEFAULT 'mobile_login'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    consumed_at timestamp with time zone,
    send_id uuid,
    code_digest character(64),
    CONSTRAINT otp_auth_verified_attempts_check CHECK ((expires_at > created_at)),
    CONSTRAINT otp_auth_verified_attempts_purpose_check CHECK ((purpose = 'mobile_login'::text)),
    CONSTRAINT verified_attempt_send_required CHECK (((send_id IS NOT NULL) AND (code_digest IS NOT NULL)))
);


--
-- Name: otp_mobile_provisioning; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.otp_mobile_provisioning (
    id uuid NOT NULL,
    mobile_digest character(64) NOT NULL,
    canonical_user_id uuid NOT NULL,
    username text NOT NULL,
    cognito_sub text,
    state text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    lease_expires_at timestamp with time zone,
    retry_count integer DEFAULT 0 NOT NULL,
    last_error_code text,
    CONSTRAINT otp_mobile_provisioning_check CHECK (((state <> 'complete'::text) OR (cognito_sub IS NOT NULL))),
    CONSTRAINT otp_mobile_provisioning_retry_count_check CHECK (((retry_count >= 0) AND (retry_count <= 10))),
    CONSTRAINT otp_mobile_provisioning_state_check CHECK ((state = ANY (ARRAY['reserved'::text, 'creating'::text, 'complete'::text, 'uncertain'::text, 'failed'::text])))
);


--
-- Name: password_reset_otps; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.password_reset_otps (
    user_id uuid NOT NULL,
    otp_hash text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: pb_dialogs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pb_dialogs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plot_id integer,
    npc_id uuid,
    category character varying(100),
    messages jsonb DEFAULT '[]'::jsonb,
    options jsonb DEFAULT '[]'::jsonb,
    resolved boolean DEFAULT false,
    has_selected_category boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: pb_game_state; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pb_game_state (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    zen numeric DEFAULT 50,
    influence integer DEFAULT 0,
    score integer DEFAULT 0,
    day_count integer DEFAULT 1,
    is_on_break boolean DEFAULT false,
    active_tool character varying(50) DEFAULT 'observe'::character varying,
    game_state character varying(50) DEFAULT 'playing'::character varying,
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: pb_grid_plots; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pb_grid_plots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plot_id integer NOT NULL,
    type character varying(50) NOT NULL,
    subtype character varying(50) NOT NULL,
    has_event boolean DEFAULT false,
    is_working boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: pb_grid_plots_plot_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.pb_grid_plots_plot_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: pb_grid_plots_plot_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.pb_grid_plots_plot_id_seq OWNED BY public.pb_grid_plots.plot_id;


--
-- Name: pb_npc_types; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pb_npc_types (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name character varying(100) NOT NULL,
    trait character varying(255) NOT NULL,
    color character varying(20) NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: pb_scenarios; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pb_scenarios (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title character varying(255) NOT NULL,
    description text,
    category character varying(100) NOT NULL,
    npc_id uuid,
    script jsonb DEFAULT '[]'::jsonb,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: platform_settings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.platform_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    key text NOT NULL,
    value text,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    email text,
    full_name text,
    avatar_url text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    mobile_no text,
    metadata jsonb DEFAULT '{}'::jsonb,
    weight_kg numeric,
    height_cm numeric,
    fitness_goal text,
    date_of_birth date,
    gender text,
    followers_count integer DEFAULT 0 NOT NULL,
    following_count integer DEFAULT 0 NOT NULL,
    username text,
    location text,
    is_private boolean DEFAULT false NOT NULL,
    is_hidden_from_search boolean DEFAULT false NOT NULL,
    is_deactivated boolean DEFAULT false NOT NULL,
    deactivated_at timestamp with time zone,
    is_deleted boolean DEFAULT false NOT NULL,
    deletion_requested_at timestamp with time zone,
    purge_scheduled_at timestamp with time zone,
    CONSTRAINT profiles_fitness_goal_check CHECK (((fitness_goal IS NULL) OR (fitness_goal = ANY (ARRAY['weight_loss'::text, 'muscle_gain'::text, 'maintenance'::text, 'endurance'::text, 'weight_gain'::text, 'improve_nutrition'::text, 'other'::text])) OR (("left"(fitness_goal, 6) = 'other:'::text) AND ((char_length(btrim(SUBSTRING(fitness_goal FROM 7))) >= 1) AND (char_length(btrim(SUBSTRING(fitness_goal FROM 7))) <= 500))))),
    CONSTRAINT profiles_gender_check CHECK (((gender IS NULL) OR (gender = ANY (ARRAY['male'::text, 'female'::text, 'other'::text]))))
);


--
-- Name: program_enrollments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_enrollments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    user_id uuid NOT NULL,
    is_paid boolean DEFAULT false,
    payment_method text DEFAULT 'admin_granted'::text,
    enrolled_at timestamp with time zone DEFAULT now(),
    discount_code_id uuid,
    access_until timestamp with time zone
);


--
-- Name: program_expert_mappings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_expert_mappings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    milestone_id uuid,
    expert_id uuid NOT NULL,
    mapped_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    phase_id uuid
);


--
-- Name: program_expert_requests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_expert_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    milestone_id uuid,
    user_id uuid NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: program_milestones; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_milestones (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    phase_id uuid NOT NULL,
    program_id uuid NOT NULL,
    title text NOT NULL,
    description text,
    session_type text DEFAULT 'one_on_one'::text NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: program_phases; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_phases (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    title text NOT NULL,
    description text,
    week_number integer DEFAULT 1 NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    week_end integer DEFAULT 1 NOT NULL,
    schedule_days jsonb DEFAULT '[]'::jsonb,
    schedule_dates jsonb DEFAULT '[]'::jsonb
);


--
-- Name: program_pricing_tiers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_pricing_tiers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    program_id uuid NOT NULL,
    label text NOT NULL,
    duration_months integer DEFAULT 3 NOT NULL,
    price numeric DEFAULT 0 NOT NULL,
    is_popular boolean DEFAULT false NOT NULL,
    order_index integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: program_session_participants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_session_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    user_id uuid NOT NULL,
    status text DEFAULT 'enrolled'::text NOT NULL,
    completed_at timestamp with time zone,
    marked_by uuid,
    completion_requested boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: program_sessions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.program_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    milestone_id uuid,
    program_id uuid,
    title text NOT NULL,
    session_type text DEFAULT 'one_on_one'::text NOT NULL,
    expert_id uuid,
    scheduled_at timestamp with time zone,
    max_participants integer DEFAULT 1,
    is_open_to_all boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    phase_id uuid
);


--
-- Name: programs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.programs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    image_url text,
    highlights jsonb DEFAULT '[]'::jsonb,
    features jsonb DEFAULT '[]'::jsonb,
    is_published boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    price numeric,
    gst_percent numeric DEFAULT 0,
    pain_points jsonb DEFAULT '[]'::jsonb,
    why_it_works jsonb DEFAULT '[]'::jsonb,
    faqs jsonb DEFAULT '[]'::jsonb,
    subtitle text,
    badge_text text
);


--
-- Name: registration_campaigns; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.registration_campaigns (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    masterclass_id uuid NOT NULL,
    slug text NOT NULL,
    title text NOT NULL,
    description text,
    price numeric(10,2),
    discount_percent numeric(5,2) DEFAULT 0,
    discounted_price numeric(10,2),
    payment_link text,
    start_date date,
    end_date date,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: reminder_preferences; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.reminder_preferences (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    daily_reminder_enabled boolean DEFAULT false NOT NULL,
    daily_reminder_time time without time zone DEFAULT '09:00:00'::time without time zone NOT NULL,
    timezone text DEFAULT 'UTC'::text NOT NULL,
    inactivity_nudge_enabled boolean DEFAULT true NOT NULL,
    inactivity_nudge_days integer DEFAULT 3 NOT NULL,
    deadline_reminder_enabled boolean DEFAULT true NOT NULL,
    milestone_reminder_enabled boolean DEFAULT true NOT NULL,
    push_token text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: reviews; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.reviews (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid,
    reviewer_name text NOT NULL,
    review_text text NOT NULL,
    rating integer DEFAULT 5 NOT NULL,
    is_verified boolean DEFAULT false NOT NULL,
    is_approved boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT reviews_rating_check CHECK (((rating >= 1) AND (rating <= 5)))
);


--
-- Name: sd_pathways; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sd_pathways (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    l0_id character varying(100) NOT NULL,
    l0_label character varying(255) NOT NULL,
    l1_id character varying(100) NOT NULL,
    l1_label character varying(255) NOT NULL,
    thought_id character varying(100) NOT NULL,
    text text NOT NULL,
    ground text NOT NULL,
    reframe text NOT NULL,
    release text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: series_activities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.series_activities (
    id text NOT NULL,
    day_id text NOT NULL,
    name text NOT NULL,
    duration_minutes integer,
    exercise_id text,
    exercise_name text,
    exercise_thumbnail_url text,
    sets integer,
    reps integer,
    muscle_group text,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone
);


--
-- Name: series_days; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.series_days (
    id text NOT NULL,
    week_id text NOT NULL,
    day_number integer NOT NULL,
    total_duration_minutes integer,
    is_unlocked_by_default boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone
);


--
-- Name: series_programs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.series_programs (
    id text NOT NULL,
    title text NOT NULL,
    difficulty text,
    total_weeks integer,
    description text,
    icon_url text,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    metadata jsonb,
    created_at timestamp with time zone,
    updated_at timestamp with time zone
);


--
-- Name: series_weeks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.series_weeks (
    id text NOT NULL,
    program_id text NOT NULL,
    week_number integer NOT NULL,
    difficulty text,
    days_count integer,
    duration_range text,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone,
    updated_at timestamp with time zone
);


--
-- Name: sharing_audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sharing_audit_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    action text NOT NULL,
    detail text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: snapshots; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.snapshots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    author_id uuid NOT NULL,
    image_url text NOT NULL,
    caption text DEFAULT ''::text,
    target text NOT NULL,
    target_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT snapshots_target_check CHECK ((target = ANY (ARRAY['TRIBE'::text, 'COMMUNITY'::text, 'PERSONAL'::text])))
);


--
-- Name: stories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    caption text DEFAULT ''::text NOT NULL,
    audience text NOT NULL,
    image_urls jsonb DEFAULT '[]'::jsonb NOT NULL,
    location text,
    likes_count integer DEFAULT 0 NOT NULL,
    fire_count integer DEFAULT 0 NOT NULL,
    comments_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    deleted_at timestamp with time zone,
    comments_disabled boolean DEFAULT false NOT NULL,
    hide_likes boolean DEFAULT false NOT NULL,
    CONSTRAINT stories_audience_check CHECK ((audience = ANY (ARRAY['friends'::text, 'discover'::text, 'challenges'::text]))),
    CONSTRAINT stories_comments_count_check CHECK ((comments_count >= 0)),
    CONSTRAINT stories_fire_count_check CHECK ((fire_count >= 0)),
    CONSTRAINT stories_likes_count_check CHECK ((likes_count >= 0))
);


--
-- Name: story_comments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.story_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    text text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT story_comments_text_check CHECK ((length(TRIM(BOTH FROM text)) > 0))
);


--
-- Name: story_fires; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.story_fires (
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: story_likes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.story_likes (
    story_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: tf_browse_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_browse_items (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    title character varying(255) NOT NULL,
    description text,
    duration_mins integer NOT NULL,
    intensity_level public.intensity_level_type NOT NULL,
    tag public.item_tag_type NOT NULL,
    workout_type public.workout_type_tab,
    hero_image_url character varying(1024),
    is_featured boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    plan_id uuid
);


--
-- Name: tf_day_exercises; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_day_exercises (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    day_id uuid NOT NULL,
    exercise_id uuid NOT NULL,
    sort_order integer DEFAULT 0,
    reps_override integer,
    sets_override integer
);


--
-- Name: tf_exercises; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_exercises (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    name character varying(255) NOT NULL,
    description text,
    reps integer DEFAULT 12 NOT NULL,
    sets integer DEFAULT 3 NOT NULL,
    thumbnail_uri character varying(1024),
    muscle_group public.muscle_group_type,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: tf_user_favorites; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_user_favorites (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    user_id uuid NOT NULL,
    item_id uuid NOT NULL,
    item_type character varying(20) NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: tf_workout_days; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_workout_days (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    plan_id uuid NOT NULL,
    day_number integer NOT NULL,
    label character varying(100) NOT NULL,
    muscle_group public.muscle_group_type,
    is_rest_day boolean DEFAULT false
);


--
-- Name: tf_workout_plans; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tf_workout_plans (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    title character varying(255) NOT NULL,
    split_type public.split_type_enum NOT NULL,
    hero_image_uri character varying(1024),
    created_at timestamp with time zone DEFAULT now(),
    user_id uuid
);


--
-- Name: thought_assets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.thought_assets (
    asset_code text NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    sequence_number integer NOT NULL,
    asset_url text NOT NULL,
    asset_format text NOT NULL,
    description text,
    linked_thought_id text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_assets_code_check CHECK ((asset_code ~ '^[A-Z]{2,8}[0-9]{3}$'::text)),
    CONSTRAINT thought_assets_format_check CHECK ((asset_format = ANY (ARRAY['svg'::text, 'lottie'::text])))
);


--
-- Name: thought_categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.thought_categories (
    category_id text NOT NULL,
    category_name text NOT NULL,
    slug text NOT NULL,
    sort_order integer,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_categories_category_id_check CHECK ((category_id ~ '^[A-Z]{1,4}$'::text))
);


--
-- Name: thought_signals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.thought_signals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    signal_name text NOT NULL,
    slug text NOT NULL,
    theme_color text,
    image_url text,
    image_format text,
    sort_order integer,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thought_signals_image_format_check CHECK (((image_format IS NULL) OR (image_format = ANY (ARRAY['svg'::text, 'lottie'::text])))),
    CONSTRAINT thought_signals_signal_id_check CHECK ((signal_id ~ '^[A-Z]{1,4}$'::text))
);


--
-- Name: thoughts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.thoughts (
    thought_external_id text NOT NULL,
    category_id text NOT NULL,
    signal_id text NOT NULL,
    thought_title text NOT NULL,
    ground text NOT NULL,
    reframe text NOT NULL,
    release text NOT NULL,
    take_action text NOT NULL,
    take_action_shape text NOT NULL,
    take_action_light_color text NOT NULL,
    take_action_dark_color text NOT NULL,
    asset_code text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT thoughts_dark_color_check CHECK ((take_action_dark_color ~ '^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$'::text)),
    CONSTRAINT thoughts_light_color_check CHECK ((take_action_light_color ~ '^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$'::text)),
    CONSTRAINT thoughts_take_action_shape_check CHECK ((take_action_shape = ANY (ARRAY['workspace_rectangle'::text, 'relationship_ellipse'::text])))
);


--
-- Name: tribe_access_policy; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_access_policy (
    tribe_id uuid NOT NULL,
    discovery_visibility text DEFAULT 'LISTED'::text NOT NULL,
    content_visibility text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    join_policy text DEFAULT 'FOLLOW_TRIBE_PRIVACY'::text NOT NULL,
    posting_policy text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    comment_policy text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    media_visibility text DEFAULT 'MEMBERS_ONLY'::text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_access_policy_check CHECK (((content_visibility <> 'PUBLIC'::text) OR (media_visibility = 'PUBLIC'::text))),
    CONSTRAINT tribe_access_policy_check1 CHECK (((content_visibility <> 'MEMBERS_ONLY'::text) OR (media_visibility = 'MEMBERS_ONLY'::text))),
    CONSTRAINT tribe_access_policy_check2 CHECK (((status <> 'ARCHIVED'::text) OR (join_policy <> 'OPEN'::text))),
    CONSTRAINT tribe_access_policy_comment_policy_check CHECK ((comment_policy = ANY (ARRAY['MEMBERS_ONLY'::text, 'ADMINS_ONLY'::text, 'DISABLED'::text]))),
    CONSTRAINT tribe_access_policy_content_visibility_check CHECK ((content_visibility = ANY (ARRAY['PUBLIC'::text, 'MEMBERS_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_discovery_visibility_check CHECK ((discovery_visibility = ANY (ARRAY['LISTED'::text, 'UNLISTED'::text, 'HIDDEN'::text]))),
    CONSTRAINT tribe_access_policy_join_policy_check CHECK ((join_policy = ANY (ARRAY['FOLLOW_TRIBE_PRIVACY'::text, 'OPEN'::text, 'APPROVAL'::text, 'INVITE_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_media_visibility_check CHECK ((media_visibility = ANY (ARRAY['PUBLIC'::text, 'MEMBERS_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_posting_policy_check CHECK ((posting_policy = ANY (ARRAY['MEMBERS_ONLY'::text, 'ADMINS_ONLY'::text, 'OWNER_ONLY'::text]))),
    CONSTRAINT tribe_access_policy_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'FROZEN'::text, 'SUSPENDED'::text, 'ARCHIVED'::text])))
);


--
-- Name: tribe_archetypes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_archetypes (
    archetype_key text NOT NULL,
    tribe_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT valid_archetype_key CHECK ((archetype_key = ANY (ARRAY['metabolic_rebuilder'::text, 'super_movers'::text, 'yoga_harmonizer'::text, 'recomp_rebel'::text, 'mystic_hybrids'::text])))
);


--
-- Name: tribe_member_moderation; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_member_moderation (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    action text NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    effective_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    revoked_at timestamp with time zone,
    reason text NOT NULL,
    actor_user_id uuid NOT NULL,
    moderation_case_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_member_moderation_action_check CHECK ((action = ANY (ARRAY['MUTE_POSTING'::text, 'MUTE_COMMENTING'::text, 'REMOVE'::text, 'BAN'::text]))),
    CONSTRAINT tribe_member_moderation_check CHECK (((expires_at IS NULL) OR (expires_at > effective_at))),
    CONSTRAINT tribe_member_moderation_check1 CHECK (((status <> 'REVOKED'::text) OR (revoked_at IS NOT NULL))),
    CONSTRAINT tribe_member_moderation_reason_check CHECK (((length(btrim(reason)) >= 3) AND (length(btrim(reason)) <= 2000))),
    CONSTRAINT tribe_member_moderation_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'REVOKED'::text, 'EXPIRED'::text])))
);


--
-- Name: tribe_members; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role text DEFAULT 'MEMBER'::text NOT NULL,
    status text DEFAULT 'JOINED'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_members_role_check CHECK ((role = ANY (ARRAY['OWNER'::text, 'ADMIN'::text, 'MEMBER'::text]))),
    CONSTRAINT tribe_members_status_check CHECK ((status = ANY (ARRAY['JOINED'::text, 'REQUESTED'::text, 'INVITED'::text])))
);


--
-- Name: tribe_membership_audit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_membership_audit (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    actor_user_id uuid,
    event_type text NOT NULL,
    previous_status text,
    new_status text,
    reason text,
    event_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT tribe_membership_audit_event_type_check CHECK ((event_type = ANY (ARRAY['REQUESTED'::text, 'INVITED'::text, 'APPROVED'::text, 'REJECTED'::text, 'JOINED'::text, 'LEFT'::text, 'REMOVED'::text, 'BANNED'::text, 'UNBANNED'::text, 'ROLE_CHANGED'::text])))
);


--
-- Name: tribe_posts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribe_posts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tribe_id uuid NOT NULL,
    user_id uuid NOT NULL,
    content text NOT NULL,
    media_url text,
    media_type text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: tribes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tribes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    description text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    guidelines jsonb DEFAULT '[]'::jsonb,
    cover_image text,
    avatar_image text,
    privacy text DEFAULT 'PUBLIC'::text NOT NULL,
    member_count integer DEFAULT 1 NOT NULL,
    location text,
    goals jsonb DEFAULT '[]'::jsonb,
    CONSTRAINT tribes_privacy_check CHECK ((privacy = ANY (ARRAY['PUBLIC'::text, 'PRIVATE'::text, 'INVITE_ONLY'::text])))
);


--
-- Name: user_activity_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_activity_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid,
    module_id uuid,
    activity_type text DEFAULT 'page_view'::text NOT NULL,
    page_path text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: user_blocks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_blocks (
    blocker_user_id uuid NOT NULL,
    blocked_user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_blocks_check CHECK ((blocker_user_id <> blocked_user_id))
);


--
-- Name: user_coin_wallets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_coin_wallets (
    user_id uuid NOT NULL,
    balance bigint DEFAULT 0 NOT NULL,
    lifetime_earned bigint DEFAULT 0 NOT NULL,
    lifetime_spent bigint DEFAULT 0 NOT NULL,
    lifetime_reversed bigint DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_coin_wallets_balance_check CHECK ((balance >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_earned_check CHECK ((lifetime_earned >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_reversed_check CHECK ((lifetime_reversed >= 0)),
    CONSTRAINT user_coin_wallets_lifetime_spent_check CHECK ((lifetime_spent >= 0))
);


--
-- Name: user_daily_steps; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_daily_steps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    activity_date date NOT NULL,
    step_count integer NOT NULL,
    source character varying(64) NOT NULL,
    timezone character varying(100) NOT NULL,
    recorded_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_user_daily_steps_nonnegative CHECK ((step_count >= 0)),
    CONSTRAINT chk_user_daily_steps_source CHECK (((source)::text = ANY ((ARRAY['HEALTH_CONNECT'::character varying, 'APPLE_HEALTHKIT'::character varying])::text[]))),
    CONSTRAINT chk_user_daily_steps_timezone CHECK ((btrim((timezone)::text) <> ''::text))
);


--
-- Name: TABLE user_daily_steps; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.user_daily_steps IS 'Authoritative cumulative daily step snapshots per user and calendar date (not incremental deltas).';


--
-- Name: user_documents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    file_url text NOT NULL,
    file_type text DEFAULT 'pdf'::text NOT NULL,
    title text DEFAULT 'Untitled'::text NOT NULL,
    uploaded_at timestamp with time zone DEFAULT now() NOT NULL,
    is_encrypted boolean DEFAULT false NOT NULL,
    is_parsed boolean DEFAULT false NOT NULL,
    category text DEFAULT 'other_reports'::text NOT NULL,
    document_date date
);


--
-- Name: user_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    session_id uuid,
    inference_id uuid,
    event_type text NOT NULL,
    entity_type text,
    entity_id text,
    event_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    source text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE user_events; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.user_events IS 'Canonical AI-relevant user/domain events. Not intended for raw UI analytics.';


--
-- Name: user_follows; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_follows (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    follower_id uuid NOT NULL,
    following_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: user_identity_links; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_identity_links (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    auth_user_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,
    identity_type text NOT NULL,
    normalized_identifier text,
    is_verified boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_identity_links_identity_type_check CHECK ((identity_type = ANY (ARRAY['email'::text, 'mobile'::text, 'canonical'::text, 'other'::text])))
);


--
-- Name: TABLE user_identity_links; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.user_identity_links IS 'Maps authentication/application UUID aliases to one canonical HealthTribe application user. Auth UUIDs are preserved.';


--
-- Name: COLUMN user_identity_links.auth_user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.user_identity_links.auth_user_id IS 'UUID presented by an authentication identity or historical application identity.';


--
-- Name: COLUMN user_identity_links.canonical_user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.user_identity_links.canonical_user_id IS 'Canonical HealthTribe profile UUID used for application ownership.';


--
-- Name: user_masterclass_access; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_masterclass_access (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    granted_at timestamp with time zone DEFAULT now() NOT NULL,
    granted_by uuid
);


--
-- Name: user_mutes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_mutes (
    muter_user_id uuid NOT NULL,
    muted_user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_mutes_check CHECK ((muter_user_id <> muted_user_id))
);


--
-- Name: user_onboarding; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_onboarding (
    user_id uuid NOT NULL,
    age_cat text,
    busy_lvl text,
    work_pat text,
    sit_hrs numeric(4,2),
    slp_hrs numeric(4,2),
    stress_lvl text,
    routine_obs text[],
    hlth_goals text[],
    join_goals text[],
    tgt_wt numeric(6,2),
    pri_goal text,
    success_ind text[],
    acc_pref text[],
    hlth_issues text[],
    prev_pri text[],
    ex_limits text[],
    doc_limits text,
    med_notes text,
    wo_freq text,
    wo_pref text[],
    train_exp text,
    wo_days integer,
    wo_mins integer,
    equip text[],
    wo_locs text[],
    wo_time text,
    food_pref text,
    food_alg text[],
    food_intol text[],
    meal_pat text,
    eatout_freq text,
    food_obs text[],
    hlth_data boolean,
    cgm_data boolean,
    wearables text[],
    ver integer DEFAULT 1 NOT NULL,
    skipped text[] DEFAULT ARRAY[]::text[] NOT NULL,
    done_at timestamp with time zone,
    c_at timestamp with time zone DEFAULT now() NOT NULL,
    u_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT uo_sit_hrs_chk CHECK (((sit_hrs >= (0)::numeric) AND (sit_hrs <= (24)::numeric))),
    CONSTRAINT uo_slp_hrs_chk CHECK (((slp_hrs >= (0)::numeric) AND (slp_hrs <= (24)::numeric))),
    CONSTRAINT uo_tgt_wt_chk CHECK (((tgt_wt > (0)::numeric) AND (tgt_wt < (1000)::numeric))),
    CONSTRAINT uo_ver_chk CHECK ((ver >= 1)),
    CONSTRAINT uo_wo_days_chk CHECK (((wo_days >= 0) AND (wo_days <= 7))),
    CONSTRAINT uo_wo_mins_chk CHECK (((wo_mins >= 1) AND (wo_mins <= 1440)))
);


--
-- Name: user_policy_acceptances; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_policy_acceptances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    accepted_at timestamp with time zone DEFAULT now() NOT NULL,
    source text NOT NULL,
    client_platform text,
    CONSTRAINT user_policy_acceptances_client_platform_check CHECK ((client_platform = ANY (ARRAY['IOS'::text, 'ANDROID'::text, 'WEB'::text, 'OTHER'::text]))),
    CONSTRAINT user_policy_acceptances_source_check CHECK ((source = ANY (ARRAY['SIGNUP'::text, 'LOGIN'::text, 'POSTING'::text, 'SETTINGS'::text, 'ADMIN_IMPORT'::text])))
);


--
-- Name: user_progress; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    module_id uuid NOT NULL,
    masterclass_id uuid NOT NULL,
    completed_at timestamp with time zone DEFAULT now()
);


--
-- Name: user_relationships; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_relationships (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    follower_id uuid NOT NULL,
    following_id uuid NOT NULL,
    status public.follow_status DEFAULT 'ACCEPTED'::public.follow_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_relationships_no_self_follow CHECK ((follower_id <> following_id))
);


--
-- Name: user_roles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    role public.app_role DEFAULT 'user'::public.app_role NOT NULL
);


--
-- Name: user_tribe_matches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_tribe_matches (
    user_id uuid NOT NULL,
    archetype_key text NOT NULL,
    match_percentage numeric(5,2) NOT NULL,
    match_rank integer NOT NULL,
    algorithm_version text NOT NULL,
    onboarding_updated_at timestamp with time zone NOT NULL,
    calculated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_tribe_matches_match_percentage_check CHECK (((match_percentage >= (0)::numeric) AND (match_percentage <= (100)::numeric))),
    CONSTRAINT user_tribe_matches_match_rank_check CHECK (((match_rank >= 1) AND (match_rank <= 5)))
);


--
-- Name: user_vitals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_vitals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    metric_type text NOT NULL,
    value numeric NOT NULL,
    unit text DEFAULT ''::text NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    source text DEFAULT 'manual'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: vital_sharing; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.vital_sharing (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    expert_id uuid NOT NULL,
    metric_type text NOT NULL,
    is_shared boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: wellness_submissions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.wellness_submissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_slug text NOT NULL,
    name text,
    email text,
    mobile text,
    age integer,
    stage text,
    vitals jsonb DEFAULT '{}'::jsonb NOT NULL,
    extracted jsonb DEFAULT '{}'::jsonb NOT NULL,
    analysis jsonb,
    image_paths text[] DEFAULT ARRAY[]::text[],
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    user_agent text,
    ip_address text
);


--
-- Name: workout_session_progress; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.workout_session_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    exercise_id uuid,
    step_index integer NOT NULL,
    reps_completed integer,
    sets_completed integer,
    weight_kg numeric,
    duration_seconds integer,
    calories numeric,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: workout_sessions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.workout_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    plan_id uuid,
    day_id uuid,
    status text NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    paused_at timestamp with time zone,
    resumed_at timestamp with time zone,
    completed_at timestamp with time zone,
    total_paused_seconds integer DEFAULT 0 NOT NULL,
    duration_seconds integer,
    calories_burned numeric,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT workout_sessions_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'PAUSED'::text, 'COMPLETED'::text, 'ABORTED'::text])))
);


--
-- Name: refresh_tokens id; Type: DEFAULT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.refresh_tokens ALTER COLUMN id SET DEFAULT nextval('auth.refresh_tokens_id_seq'::regclass);


--
-- Name: pb_grid_plots plot_id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_grid_plots ALTER COLUMN plot_id SET DEFAULT nextval('public.pb_grid_plots_plot_id_seq'::regclass);


--
-- Name: mfa_amr_claims amr_id_pk; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_amr_claims
    ADD CONSTRAINT amr_id_pk PRIMARY KEY (id);


--
-- Name: audit_log_entries audit_log_entries_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.audit_log_entries
    ADD CONSTRAINT audit_log_entries_pkey PRIMARY KEY (id);


--
-- Name: custom_oauth_providers custom_oauth_providers_identifier_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.custom_oauth_providers
    ADD CONSTRAINT custom_oauth_providers_identifier_key UNIQUE (identifier);


--
-- Name: custom_oauth_providers custom_oauth_providers_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.custom_oauth_providers
    ADD CONSTRAINT custom_oauth_providers_pkey PRIMARY KEY (id);


--
-- Name: flow_state flow_state_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.flow_state
    ADD CONSTRAINT flow_state_pkey PRIMARY KEY (id);


--
-- Name: identities identities_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.identities
    ADD CONSTRAINT identities_pkey PRIMARY KEY (id);


--
-- Name: identities identities_provider_id_provider_unique; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.identities
    ADD CONSTRAINT identities_provider_id_provider_unique UNIQUE (provider_id, provider);


--
-- Name: instances instances_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.instances
    ADD CONSTRAINT instances_pkey PRIMARY KEY (id);


--
-- Name: mfa_amr_claims mfa_amr_claims_session_id_authentication_method_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_amr_claims
    ADD CONSTRAINT mfa_amr_claims_session_id_authentication_method_pkey UNIQUE (session_id, authentication_method);


--
-- Name: mfa_challenges mfa_challenges_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_challenges
    ADD CONSTRAINT mfa_challenges_pkey PRIMARY KEY (id);


--
-- Name: mfa_factors mfa_factors_last_challenged_at_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_factors
    ADD CONSTRAINT mfa_factors_last_challenged_at_key UNIQUE (last_challenged_at);


--
-- Name: mfa_factors mfa_factors_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_factors
    ADD CONSTRAINT mfa_factors_pkey PRIMARY KEY (id);


--
-- Name: oauth_authorizations oauth_authorizations_authorization_code_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_authorizations
    ADD CONSTRAINT oauth_authorizations_authorization_code_key UNIQUE (authorization_code);


--
-- Name: oauth_authorizations oauth_authorizations_authorization_id_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_authorizations
    ADD CONSTRAINT oauth_authorizations_authorization_id_key UNIQUE (authorization_id);


--
-- Name: oauth_authorizations oauth_authorizations_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_authorizations
    ADD CONSTRAINT oauth_authorizations_pkey PRIMARY KEY (id);


--
-- Name: oauth_client_states oauth_client_states_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_client_states
    ADD CONSTRAINT oauth_client_states_pkey PRIMARY KEY (id);


--
-- Name: oauth_clients oauth_clients_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_clients
    ADD CONSTRAINT oauth_clients_pkey PRIMARY KEY (id);


--
-- Name: oauth_consents oauth_consents_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_consents
    ADD CONSTRAINT oauth_consents_pkey PRIMARY KEY (id);


--
-- Name: oauth_consents oauth_consents_user_client_unique; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_consents
    ADD CONSTRAINT oauth_consents_user_client_unique UNIQUE (user_id, client_id);


--
-- Name: one_time_tokens one_time_tokens_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.one_time_tokens
    ADD CONSTRAINT one_time_tokens_pkey PRIMARY KEY (id);


--
-- Name: refresh_tokens refresh_tokens_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.refresh_tokens
    ADD CONSTRAINT refresh_tokens_pkey PRIMARY KEY (id);


--
-- Name: refresh_tokens refresh_tokens_token_unique; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.refresh_tokens
    ADD CONSTRAINT refresh_tokens_token_unique UNIQUE (token);


--
-- Name: saml_providers saml_providers_entity_id_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_providers
    ADD CONSTRAINT saml_providers_entity_id_key UNIQUE (entity_id);


--
-- Name: saml_providers saml_providers_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_providers
    ADD CONSTRAINT saml_providers_pkey PRIMARY KEY (id);


--
-- Name: saml_relay_states saml_relay_states_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_relay_states
    ADD CONSTRAINT saml_relay_states_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: sessions sessions_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sessions
    ADD CONSTRAINT sessions_pkey PRIMARY KEY (id);


--
-- Name: sso_domains sso_domains_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sso_domains
    ADD CONSTRAINT sso_domains_pkey PRIMARY KEY (id);


--
-- Name: sso_providers sso_providers_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sso_providers
    ADD CONSTRAINT sso_providers_pkey PRIMARY KEY (id);


--
-- Name: users users_phone_key; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.users
    ADD CONSTRAINT users_phone_key UNIQUE (phone);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: webauthn_challenges webauthn_challenges_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.webauthn_challenges
    ADD CONSTRAINT webauthn_challenges_pkey PRIMARY KEY (id);


--
-- Name: webauthn_credentials webauthn_credentials_pkey; Type: CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.webauthn_credentials
    ADD CONSTRAINT webauthn_credentials_pkey PRIMARY KEY (id);


--
-- Name: account_deletion_requests account_deletion_requests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_deletion_requests
    ADD CONSTRAINT account_deletion_requests_pkey PRIMARY KEY (id);


--
-- Name: account_erasure_ledger account_erasure_ledger_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_ledger
    ADD CONSTRAINT account_erasure_ledger_pkey PRIMARY KEY (id);


--
-- Name: account_erasure_tasks account_erasure_tasks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_tasks
    ADD CONSTRAINT account_erasure_tasks_pkey PRIMARY KEY (id);


--
-- Name: account_lifecycle account_lifecycle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_lifecycle
    ADD CONSTRAINT account_lifecycle_pkey PRIMARY KEY (user_id);


--
-- Name: account_retention_holds account_retention_holds_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_retention_holds
    ADD CONSTRAINT account_retention_holds_pkey PRIMARY KEY (id);


--
-- Name: ai_chat_messages ai_chat_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_chat_messages
    ADD CONSTRAINT ai_chat_messages_pkey PRIMARY KEY (id);


--
-- Name: ai_conversations ai_conversations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_pkey PRIMARY KEY (id);


--
-- Name: ai_inferences ai_inferences_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_inferences
    ADD CONSTRAINT ai_inferences_pkey PRIMARY KEY (id);


--
-- Name: ap_challenge_items ap_challenge_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_challenge_items
    ADD CONSTRAINT ap_challenge_items_pkey PRIMARY KEY (id);


--
-- Name: ap_invite_items ap_invite_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_invite_items
    ADD CONSTRAINT ap_invite_items_pkey PRIMARY KEY (id);


--
-- Name: ap_notifications ap_notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_notifications
    ADD CONSTRAINT ap_notifications_pkey PRIMARY KEY (id);


--
-- Name: ap_push_tokens ap_push_tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_push_tokens
    ADD CONSTRAINT ap_push_tokens_pkey PRIMARY KEY (id);


--
-- Name: ap_push_tokens ap_push_tokens_user_id_token_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_push_tokens
    ADD CONSTRAINT ap_push_tokens_user_id_token_key UNIQUE (user_id, token);


--
-- Name: ap_request_items ap_request_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_request_items
    ADD CONSTRAINT ap_request_items_pkey PRIMARY KEY (id);


--
-- Name: apple_review_cognito_grants apple_review_cognito_grants_attempt_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_cognito_grants
    ADD CONSTRAINT apple_review_cognito_grants_attempt_id_key UNIQUE (attempt_id);


--
-- Name: apple_review_cognito_grants apple_review_cognito_grants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_cognito_grants
    ADD CONSTRAINT apple_review_cognito_grants_pkey PRIMARY KEY (challenge_id);


--
-- Name: apple_review_login_attempts apple_review_login_attempts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_login_attempts
    ADD CONSTRAINT apple_review_login_attempts_pkey PRIMARY KEY (id);


--
-- Name: appointment_remarks appointment_remarks_appointment_expert_unique; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointment_remarks
    ADD CONSTRAINT appointment_remarks_appointment_expert_unique UNIQUE (appointment_id, expert_id);


--
-- Name: appointment_remarks appointment_remarks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointment_remarks
    ADD CONSTRAINT appointment_remarks_pkey PRIMARY KEY (id);


--
-- Name: appointments appointments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointments
    ADD CONSTRAINT appointments_pkey PRIMARY KEY (id);


--
-- Name: auth_identities auth_identities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auth_identities
    ADD CONSTRAINT auth_identities_pkey PRIMARY KEY (id);


--
-- Name: auth_identities auth_identities_provider_subject_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auth_identities
    ADD CONSTRAINT auth_identities_provider_subject_key UNIQUE (provider, provider_user_id);


--
-- Name: auth_identities auth_identities_provider_user_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auth_identities
    ADD CONSTRAINT auth_identities_provider_user_key UNIQUE (provider, user_id);


--
-- Name: board_configs board_configs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_configs
    ADD CONSTRAINT board_configs_pkey PRIMARY KEY (id);


--
-- Name: board_configs board_configs_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_configs
    ADD CONSTRAINT board_configs_user_id_key UNIQUE (user_id);


--
-- Name: board_posts board_posts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_posts
    ADD CONSTRAINT board_posts_pkey PRIMARY KEY (id);


--
-- Name: board_profiles board_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_profiles
    ADD CONSTRAINT board_profiles_pkey PRIMARY KEY (id);


--
-- Name: board_profiles board_profiles_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_profiles
    ADD CONSTRAINT board_profiles_user_id_key UNIQUE (user_id);


--
-- Name: buddies buddies_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.buddies
    ADD CONSTRAINT buddies_pkey PRIMARY KEY (id);


--
-- Name: buddies buddies_user_id_buddy_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.buddies
    ADD CONSTRAINT buddies_user_id_buddy_id_key UNIQUE (user_id, buddy_id);


--
-- Name: bug_reports bug_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bug_reports
    ADD CONSTRAINT bug_reports_pkey PRIMARY KEY (id);


--
-- Name: certificates certificates_certificate_number_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.certificates
    ADD CONSTRAINT certificates_certificate_number_key UNIQUE (certificate_number);


--
-- Name: certificates certificates_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.certificates
    ADD CONSTRAINT certificates_pkey PRIMARY KEY (id);


--
-- Name: certificates certificates_user_id_masterclass_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.certificates
    ADD CONSTRAINT certificates_user_id_masterclass_id_key UNIQUE (user_id, masterclass_id);


--
-- Name: challenge_activities challenge_activities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activities
    ADD CONSTRAINT challenge_activities_pkey PRIMARY KEY (id);


--
-- Name: challenge_activity_logs challenge_activity_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activity_logs
    ADD CONSTRAINT challenge_activity_logs_pkey PRIMARY KEY (id);


--
-- Name: challenge_categories challenge_categories_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_categories
    ADD CONSTRAINT challenge_categories_code_key UNIQUE (code);


--
-- Name: challenge_categories challenge_categories_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_categories
    ADD CONSTRAINT challenge_categories_name_key UNIQUE (name);


--
-- Name: challenge_categories challenge_categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_categories
    ADD CONSTRAINT challenge_categories_pkey PRIMARY KEY (id);


--
-- Name: challenge_config_versions challenge_config_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_config_versions
    ADD CONSTRAINT challenge_config_versions_pkey PRIMARY KEY (id);


--
-- Name: challenge_daily_progress challenge_daily_progress_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_daily_progress
    ADD CONSTRAINT challenge_daily_progress_pkey PRIMARY KEY (id);


--
-- Name: challenge_participants challenge_participants_challenge_id_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT challenge_participants_challenge_id_user_id_key UNIQUE (challenge_id, user_id);


--
-- Name: challenge_participants challenge_participants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT challenge_participants_pkey PRIMARY KEY (id);


--
-- Name: challenge_counter challenge_participation_counters_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_counter
    ADD CONSTRAINT challenge_participation_counters_pkey PRIMARY KEY (challenge_id);


--
-- Name: challenge_reward_claims challenge_reward_claims_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_reward_claims
    ADD CONSTRAINT challenge_reward_claims_pkey PRIMARY KEY (id);


--
-- Name: challenge_rewards challenge_rewards_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_rewards
    ADD CONSTRAINT challenge_rewards_pkey PRIMARY KEY (id);


--
-- Name: challenge_streak_recoveries challenge_streak_recoveries_coin_transaction_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_streak_recoveries
    ADD CONSTRAINT challenge_streak_recoveries_coin_transaction_id_key UNIQUE (coin_transaction_id);


--
-- Name: challenge_streak_recoveries challenge_streak_recoveries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_streak_recoveries
    ADD CONSTRAINT challenge_streak_recoveries_pkey PRIMARY KEY (id);


--
-- Name: challenge_templates challenge_templates_challenge_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_templates
    ADD CONSTRAINT challenge_templates_challenge_code_key UNIQUE (challenge_code);


--
-- Name: challenge_templates challenge_templates_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_templates
    ADD CONSTRAINT challenge_templates_pkey PRIMARY KEY (id);


--
-- Name: challenges challenges_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenges
    ADD CONSTRAINT challenges_pkey PRIMARY KEY (id);


--
-- Name: chat_history chat_history_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chat_history
    ADD CONSTRAINT chat_history_pkey PRIMARY KEY (id);


--
-- Name: chia_manual_identity_usernames chia_manual_identity_usernames_cognito_sub_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_manual_identity_usernames
    ADD CONSTRAINT chia_manual_identity_usernames_cognito_sub_key UNIQUE (cognito_sub);


--
-- Name: chia_manual_identity_usernames chia_manual_identity_usernames_cognito_username_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_manual_identity_usernames
    ADD CONSTRAINT chia_manual_identity_usernames_cognito_username_key UNIQUE (cognito_username);


--
-- Name: chia_manual_identity_usernames chia_manual_identity_usernames_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_manual_identity_usernames
    ADD CONSTRAINT chia_manual_identity_usernames_pkey PRIMARY KEY (canonical_user_id);


--
-- Name: chia_pending_challenge_grants chia_pending_challenge_grants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_pending_challenge_grants
    ADD CONSTRAINT chia_pending_challenge_grants_pkey PRIMARY KEY (challenge_id);


--
-- Name: chia_pending_challenge_grants chia_pending_challenge_grants_verified_attempt_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_pending_challenge_grants
    ADD CONSTRAINT chia_pending_challenge_grants_verified_attempt_id_key UNIQUE (verified_attempt_id);


--
-- Name: chia_replacement_login_attestations chia_replacement_login_attestations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_replacement_login_attestations
    ADD CONSTRAINT chia_replacement_login_attestations_pkey PRIMARY KEY (rotation_id);


--
-- Name: cognito_identity_rotations cognito_identity_rotations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cognito_identity_rotations
    ADD CONSTRAINT cognito_identity_rotations_pkey PRIMARY KEY (id);


--
-- Name: cognito_identity_rotations cognito_identity_rotations_verified_attempt_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cognito_identity_rotations
    ADD CONSTRAINT cognito_identity_rotations_verified_attempt_id_key UNIQUE (verified_attempt_id);


--
-- Name: coin_transactions coin_transactions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.coin_transactions
    ADD CONSTRAINT coin_transactions_pkey PRIMARY KEY (id);


--
-- Name: consultation_requests consultation_requests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consultation_requests
    ADD CONSTRAINT consultation_requests_pkey PRIMARY KEY (id);


--
-- Name: discount_codes discount_codes_code_unique; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discount_codes
    ADD CONSTRAINT discount_codes_code_unique UNIQUE (code);


--
-- Name: discount_codes discount_codes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discount_codes
    ADD CONSTRAINT discount_codes_pkey PRIMARY KEY (id);


--
-- Name: discovery_filter_audit_log discovery_filter_audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_audit_log
    ADD CONSTRAINT discovery_filter_audit_log_pkey PRIMARY KEY (id);


--
-- Name: discovery_filter_items discovery_filter_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT discovery_filter_items_pkey PRIMARY KEY (id);


--
-- Name: discovery_filters discovery_filters_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filters
    ADD CONSTRAINT discovery_filters_pkey PRIMARY KEY (id);


--
-- Name: disease_profiles disease_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disease_profiles
    ADD CONSTRAINT disease_profiles_pkey PRIMARY KEY (id);


--
-- Name: document_sharing document_sharing_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_sharing
    ADD CONSTRAINT document_sharing_pkey PRIMARY KEY (id);


--
-- Name: error_pages error_pages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.error_pages
    ADD CONSTRAINT error_pages_pkey PRIMARY KEY (id);


--
-- Name: event_rsvps event_rsvps_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.event_rsvps
    ADD CONSTRAINT event_rsvps_pkey PRIMARY KEY (id);


--
-- Name: expert_availability expert_availability_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_availability
    ADD CONSTRAINT expert_availability_pkey PRIMARY KEY (id);


--
-- Name: expert_categories expert_categories_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_categories
    ADD CONSTRAINT expert_categories_name_key UNIQUE (name);


--
-- Name: expert_categories expert_categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_categories
    ADD CONSTRAINT expert_categories_pkey PRIMARY KEY (id);


--
-- Name: expert_data_permissions expert_data_permissions_expert_id_data_field_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_data_permissions
    ADD CONSTRAINT expert_data_permissions_expert_id_data_field_key UNIQUE (expert_id, data_field);


--
-- Name: expert_data_permissions expert_data_permissions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_data_permissions
    ADD CONSTRAINT expert_data_permissions_pkey PRIMARY KEY (id);


--
-- Name: expert_profiles expert_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_profiles
    ADD CONSTRAINT expert_profiles_pkey PRIMARY KEY (id);


--
-- Name: food_items_cache food_items_cache_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.food_items_cache
    ADD CONSTRAINT food_items_cache_name_key UNIQUE (name);


--
-- Name: food_items_cache food_items_cache_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.food_items_cache
    ADD CONSTRAINT food_items_cache_pkey PRIMARY KEY (id);


--
-- Name: food_recommendations food_recommendations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.food_recommendations
    ADD CONSTRAINT food_recommendations_pkey PRIMARY KEY (id);


--
-- Name: health_comments health_comments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.health_comments
    ADD CONSTRAINT health_comments_pkey PRIMARY KEY (id);


--
-- Name: health_insights health_insights_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.health_insights
    ADD CONSTRAINT health_insights_pkey PRIMARY KEY (id);


--
-- Name: ht_moderation_schema_versions ht_moderation_schema_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ht_moderation_schema_versions
    ADD CONSTRAINT ht_moderation_schema_versions_pkey PRIMARY KEY (version);


--
-- Name: invitations invitations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invitations
    ADD CONSTRAINT invitations_pkey PRIMARY KEY (id);


--
-- Name: job_applications job_applications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.job_applications
    ADD CONSTRAINT job_applications_pkey PRIMARY KEY (id);


--
-- Name: job_postings job_postings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.job_postings
    ADD CONSTRAINT job_postings_pkey PRIMARY KEY (id);


--
-- Name: lead_activities lead_activities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lead_activities
    ADD CONSTRAINT lead_activities_pkey PRIMARY KEY (id);


--
-- Name: lead_notes lead_notes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lead_notes
    ADD CONSTRAINT lead_notes_pkey PRIMARY KEY (id);


--
-- Name: leads leads_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.leads
    ADD CONSTRAINT leads_pkey PRIMARY KEY (id);


--
-- Name: mandatory_data_flags mandatory_data_flags_category_id_data_field_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mandatory_data_flags
    ADD CONSTRAINT mandatory_data_flags_category_id_data_field_key UNIQUE (category_id, data_field);


--
-- Name: mandatory_data_flags mandatory_data_flags_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mandatory_data_flags
    ADD CONSTRAINT mandatory_data_flags_pkey PRIMARY KEY (id);


--
-- Name: masterclasses masterclasses_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.masterclasses
    ADD CONSTRAINT masterclasses_pkey PRIMARY KEY (id);


--
-- Name: mm_player_themes mm_player_themes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_player_themes
    ADD CONSTRAINT mm_player_themes_pkey PRIMARY KEY (id);


--
-- Name: mm_player_themes mm_player_themes_theme_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_player_themes
    ADD CONSTRAINT mm_player_themes_theme_name_key UNIQUE (theme_name);


--
-- Name: mm_sessions mm_sessions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_sessions
    ADD CONSTRAINT mm_sessions_pkey PRIMARY KEY (id);


--
-- Name: mm_user_history mm_user_history_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_user_history
    ADD CONSTRAINT mm_user_history_pkey PRIMARY KEY (id);


--
-- Name: mm_user_history mm_user_history_user_id_session_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_user_history
    ADD CONSTRAINT mm_user_history_user_id_session_id_key UNIQUE (user_id, session_id);


--
-- Name: moderation_actions moderation_actions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_actions
    ADD CONSTRAINT moderation_actions_pkey PRIMARY KEY (id);


--
-- Name: moderation_appeal_messages moderation_appeal_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeal_messages
    ADD CONSTRAINT moderation_appeal_messages_pkey PRIMARY KEY (id);


--
-- Name: moderation_appeals moderation_appeals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_pkey PRIMARY KEY (id);


--
-- Name: moderation_audit_log moderation_audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_audit_log
    ADD CONSTRAINT moderation_audit_log_pkey PRIMARY KEY (id);


--
-- Name: moderation_cases moderation_cases_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_cases
    ADD CONSTRAINT moderation_cases_pkey PRIMARY KEY (id);


--
-- Name: moderation_categories moderation_categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_categories
    ADD CONSTRAINT moderation_categories_pkey PRIMARY KEY (code);


--
-- Name: moderation_content_state moderation_content_state_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_content_state
    ADD CONSTRAINT moderation_content_state_pkey PRIMARY KEY (id);


--
-- Name: moderation_content_state moderation_content_state_target_type_target_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_content_state
    ADD CONSTRAINT moderation_content_state_target_type_target_id_key UNIQUE (target_type, target_id);


--
-- Name: moderation_evidence moderation_evidence_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_evidence
    ADD CONSTRAINT moderation_evidence_pkey PRIMARY KEY (id);


--
-- Name: moderation_legacy_media_attachments moderation_legacy_media_attachments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_legacy_media_attachments
    ADD CONSTRAINT moderation_legacy_media_attachments_pkey PRIMARY KEY (id);


--
-- Name: moderation_media_upload_intents moderation_media_upload_intents_bucket_name_object_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_media_upload_intents
    ADD CONSTRAINT moderation_media_upload_intents_bucket_name_object_key_key UNIQUE (bucket_name, object_key);


--
-- Name: moderation_media_upload_intents moderation_media_upload_intents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_media_upload_intents
    ADD CONSTRAINT moderation_media_upload_intents_pkey PRIMARY KEY (id);


--
-- Name: moderation_media_upload_intents moderation_media_upload_intents_uploader_user_id_request_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_media_upload_intents
    ADD CONSTRAINT moderation_media_upload_intents_uploader_user_id_request_id_key UNIQUE (uploader_user_id, request_id);


--
-- Name: moderation_outbox moderation_outbox_idempotency_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_outbox
    ADD CONSTRAINT moderation_outbox_idempotency_key_key UNIQUE (idempotency_key);


--
-- Name: moderation_outbox moderation_outbox_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_outbox
    ADD CONSTRAINT moderation_outbox_pkey PRIMARY KEY (id);


--
-- Name: moderation_policy_versions moderation_policy_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_policy_versions
    ADD CONSTRAINT moderation_policy_versions_pkey PRIMARY KEY (id);


--
-- Name: moderation_policy_versions moderation_policy_versions_policy_kind_version_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_policy_versions
    ADD CONSTRAINT moderation_policy_versions_policy_kind_version_key UNIQUE (policy_kind, version);


--
-- Name: moderation_reports moderation_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_pkey PRIMARY KEY (id);


--
-- Name: moderation_restrictions moderation_restrictions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_restrictions
    ADD CONSTRAINT moderation_restrictions_pkey PRIMARY KEY (id);


--
-- Name: moderation_rule_firings moderation_rule_firings_decision_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_rule_firings
    ADD CONSTRAINT moderation_rule_firings_decision_key_key UNIQUE (decision_key);


--
-- Name: moderation_rule_firings moderation_rule_firings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_rule_firings
    ADD CONSTRAINT moderation_rule_firings_pkey PRIMARY KEY (id);


--
-- Name: moderation_strike_batches moderation_strike_batches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strike_batches
    ADD CONSTRAINT moderation_strike_batches_pkey PRIMARY KEY (id);


--
-- Name: moderation_strike_content moderation_strike_content_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strike_content
    ADD CONSTRAINT moderation_strike_content_pkey PRIMARY KEY (id);


--
-- Name: moderation_strike_content moderation_strike_content_target_type_target_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strike_content
    ADD CONSTRAINT moderation_strike_content_target_type_target_id_key UNIQUE (target_type, target_id);


--
-- Name: moderation_strikes moderation_strikes_batch_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_batch_id_key UNIQUE (batch_id);


--
-- Name: moderation_strikes moderation_strikes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_pkey PRIMARY KEY (id);


--
-- Name: moderation_target_types moderation_target_types_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_target_types
    ADD CONSTRAINT moderation_target_types_pkey PRIMARY KEY (code);


--
-- Name: moderation_user_state moderation_user_state_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_user_state
    ADD CONSTRAINT moderation_user_state_pkey PRIMARY KEY (user_id);


--
-- Name: modules modules_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.modules
    ADD CONSTRAINT modules_pkey PRIMARY KEY (id);


--
-- Name: msg91_webhook_events msg91_webhook_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.msg91_webhook_events
    ADD CONSTRAINT msg91_webhook_events_pkey PRIMARY KEY (id);


--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);


--
-- Name: nutrition_diary nutrition_diary_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.nutrition_diary
    ADD CONSTRAINT nutrition_diary_pkey PRIMARY KEY (id);


--
-- Name: nutrition_goals nutrition_goals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.nutrition_goals
    ADD CONSTRAINT nutrition_goals_pkey PRIMARY KEY (id);


--
-- Name: nutrition_goals nutrition_goals_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.nutrition_goals
    ADD CONSTRAINT nutrition_goals_user_id_key UNIQUE (user_id);


--
-- Name: otp_auth_challenges otp_auth_challenges_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_challenges
    ADD CONSTRAINT otp_auth_challenges_pkey PRIMARY KEY (id);


--
-- Name: otp_auth_grants otp_auth_grants_challenge_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_grants
    ADD CONSTRAINT otp_auth_grants_challenge_id_key UNIQUE (challenge_id);


--
-- Name: otp_auth_grants otp_auth_grants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_grants
    ADD CONSTRAINT otp_auth_grants_pkey PRIMARY KEY (id);


--
-- Name: otp_auth_grants otp_auth_grants_verified_attempt_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_grants
    ADD CONSTRAINT otp_auth_grants_verified_attempt_id_key UNIQUE (verified_attempt_id);


--
-- Name: otp_auth_login_sends otp_auth_login_sends_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_login_sends
    ADD CONSTRAINT otp_auth_login_sends_pkey PRIMARY KEY (id);


--
-- Name: otp_auth_verified_attempts otp_auth_verified_attempts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_verified_attempts
    ADD CONSTRAINT otp_auth_verified_attempts_pkey PRIMARY KEY (id);


--
-- Name: otp_auth_verified_attempts otp_auth_verified_attempts_send_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_verified_attempts
    ADD CONSTRAINT otp_auth_verified_attempts_send_id_key UNIQUE (send_id);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_canonical_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_canonical_user_id_key UNIQUE (canonical_user_id);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_cognito_sub_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_cognito_sub_key UNIQUE (cognito_sub);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_mobile_digest_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_mobile_digest_key UNIQUE (mobile_digest);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_pkey PRIMARY KEY (id);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_username_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_username_key UNIQUE (username);


--
-- Name: password_reset_otps password_reset_otps_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.password_reset_otps
    ADD CONSTRAINT password_reset_otps_pkey PRIMARY KEY (user_id);


--
-- Name: pb_dialogs pb_dialogs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_dialogs
    ADD CONSTRAINT pb_dialogs_pkey PRIMARY KEY (id);


--
-- Name: pb_game_state pb_game_state_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_game_state
    ADD CONSTRAINT pb_game_state_pkey PRIMARY KEY (id);


--
-- Name: pb_game_state pb_game_state_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_game_state
    ADD CONSTRAINT pb_game_state_user_id_key UNIQUE (user_id);


--
-- Name: pb_grid_plots pb_grid_plots_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_grid_plots
    ADD CONSTRAINT pb_grid_plots_pkey PRIMARY KEY (id);


--
-- Name: pb_npc_types pb_npc_types_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_npc_types
    ADD CONSTRAINT pb_npc_types_pkey PRIMARY KEY (id);


--
-- Name: pb_scenarios pb_scenarios_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_scenarios
    ADD CONSTRAINT pb_scenarios_pkey PRIMARY KEY (id);


--
-- Name: platform_settings platform_settings_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.platform_settings
    ADD CONSTRAINT platform_settings_key_key UNIQUE (key);


--
-- Name: platform_settings platform_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.platform_settings
    ADD CONSTRAINT platform_settings_pkey PRIMARY KEY (id);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: program_enrollments program_enrollments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_enrollments
    ADD CONSTRAINT program_enrollments_pkey PRIMARY KEY (id);


--
-- Name: program_enrollments program_enrollments_program_id_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_enrollments
    ADD CONSTRAINT program_enrollments_program_id_user_id_key UNIQUE (program_id, user_id);


--
-- Name: program_expert_mappings program_expert_mappings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_mappings
    ADD CONSTRAINT program_expert_mappings_pkey PRIMARY KEY (id);


--
-- Name: program_expert_requests program_expert_requests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_requests
    ADD CONSTRAINT program_expert_requests_pkey PRIMARY KEY (id);


--
-- Name: program_milestones program_milestones_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_milestones
    ADD CONSTRAINT program_milestones_pkey PRIMARY KEY (id);


--
-- Name: program_phases program_phases_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_phases
    ADD CONSTRAINT program_phases_pkey PRIMARY KEY (id);


--
-- Name: program_pricing_tiers program_pricing_tiers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_pricing_tiers
    ADD CONSTRAINT program_pricing_tiers_pkey PRIMARY KEY (id);


--
-- Name: program_session_participants program_session_participants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_session_participants
    ADD CONSTRAINT program_session_participants_pkey PRIMARY KEY (id);


--
-- Name: program_session_participants program_session_participants_session_id_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_session_participants
    ADD CONSTRAINT program_session_participants_session_id_user_id_key UNIQUE (session_id, user_id);


--
-- Name: program_sessions program_sessions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_sessions
    ADD CONSTRAINT program_sessions_pkey PRIMARY KEY (id);


--
-- Name: programs programs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.programs
    ADD CONSTRAINT programs_pkey PRIMARY KEY (id);


--
-- Name: registration_campaigns registration_campaigns_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.registration_campaigns
    ADD CONSTRAINT registration_campaigns_pkey PRIMARY KEY (id);


--
-- Name: registration_campaigns registration_campaigns_slug_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.registration_campaigns
    ADD CONSTRAINT registration_campaigns_slug_key UNIQUE (slug);


--
-- Name: reminder_preferences reminder_preferences_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reminder_preferences
    ADD CONSTRAINT reminder_preferences_pkey PRIMARY KEY (id);


--
-- Name: reminder_preferences reminder_preferences_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reminder_preferences
    ADD CONSTRAINT reminder_preferences_user_id_key UNIQUE (user_id);


--
-- Name: reviews reviews_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reviews
    ADD CONSTRAINT reviews_pkey PRIMARY KEY (id);


--
-- Name: sd_pathways sd_pathways_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sd_pathways
    ADD CONSTRAINT sd_pathways_pkey PRIMARY KEY (id);


--
-- Name: sd_pathways sd_pathways_thought_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sd_pathways
    ADD CONSTRAINT sd_pathways_thought_id_key UNIQUE (thought_id);


--
-- Name: series_activities series_activities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_activities
    ADD CONSTRAINT series_activities_pkey PRIMARY KEY (id);


--
-- Name: series_days series_days_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_days
    ADD CONSTRAINT series_days_pkey PRIMARY KEY (id);


--
-- Name: series_programs series_programs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_programs
    ADD CONSTRAINT series_programs_pkey PRIMARY KEY (id);


--
-- Name: series_weeks series_weeks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_weeks
    ADD CONSTRAINT series_weeks_pkey PRIMARY KEY (id);


--
-- Name: sharing_audit_log sharing_audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sharing_audit_log
    ADD CONSTRAINT sharing_audit_log_pkey PRIMARY KEY (id);


--
-- Name: snapshots snapshots_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.snapshots
    ADD CONSTRAINT snapshots_pkey PRIMARY KEY (id);


--
-- Name: stories stories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stories
    ADD CONSTRAINT stories_pkey PRIMARY KEY (id);


--
-- Name: story_comments story_comments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_comments
    ADD CONSTRAINT story_comments_pkey PRIMARY KEY (id);


--
-- Name: story_fires story_fires_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_fires
    ADD CONSTRAINT story_fires_pkey PRIMARY KEY (story_id, user_id);


--
-- Name: story_likes story_likes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_likes
    ADD CONSTRAINT story_likes_pkey PRIMARY KEY (story_id, user_id);


--
-- Name: tf_browse_items tf_browse_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_browse_items
    ADD CONSTRAINT tf_browse_items_pkey PRIMARY KEY (id);


--
-- Name: tf_day_exercises tf_day_exercises_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_day_exercises
    ADD CONSTRAINT tf_day_exercises_pkey PRIMARY KEY (id);


--
-- Name: tf_exercises tf_exercises_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_exercises
    ADD CONSTRAINT tf_exercises_pkey PRIMARY KEY (id);


--
-- Name: tf_user_favorites tf_user_favorites_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_user_favorites
    ADD CONSTRAINT tf_user_favorites_pkey PRIMARY KEY (id);


--
-- Name: tf_user_favorites tf_user_favorites_user_id_item_id_item_type_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_user_favorites
    ADD CONSTRAINT tf_user_favorites_user_id_item_id_item_type_key UNIQUE (user_id, item_id, item_type);


--
-- Name: tf_workout_days tf_workout_days_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_workout_days
    ADD CONSTRAINT tf_workout_days_pkey PRIMARY KEY (id);


--
-- Name: tf_workout_plans tf_workout_plans_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_workout_plans
    ADD CONSTRAINT tf_workout_plans_pkey PRIMARY KEY (id);


--
-- Name: thought_assets thought_assets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_assets
    ADD CONSTRAINT thought_assets_pkey PRIMARY KEY (asset_code);


--
-- Name: thought_categories thought_categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_categories
    ADD CONSTRAINT thought_categories_pkey PRIMARY KEY (category_id);


--
-- Name: thought_signals thought_signals_category_id_signal_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_signals
    ADD CONSTRAINT thought_signals_category_id_signal_id_key UNIQUE (category_id, signal_id);


--
-- Name: thought_signals thought_signals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_signals
    ADD CONSTRAINT thought_signals_pkey PRIMARY KEY (id);


--
-- Name: thoughts thoughts_asset_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thoughts
    ADD CONSTRAINT thoughts_asset_code_key UNIQUE (asset_code);


--
-- Name: thoughts thoughts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thoughts
    ADD CONSTRAINT thoughts_pkey PRIMARY KEY (thought_external_id);


--
-- Name: tribe_access_policy tribe_access_policy_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_access_policy
    ADD CONSTRAINT tribe_access_policy_pkey PRIMARY KEY (tribe_id);


--
-- Name: tribe_archetypes tribe_archetypes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_archetypes
    ADD CONSTRAINT tribe_archetypes_pkey PRIMARY KEY (archetype_key);


--
-- Name: tribe_archetypes tribe_archetypes_tribe_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_archetypes
    ADD CONSTRAINT tribe_archetypes_tribe_id_key UNIQUE (tribe_id);


--
-- Name: tribe_member_moderation tribe_member_moderation_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_member_moderation
    ADD CONSTRAINT tribe_member_moderation_pkey PRIMARY KEY (id);


--
-- Name: tribe_members tribe_members_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_members
    ADD CONSTRAINT tribe_members_pkey PRIMARY KEY (id);


--
-- Name: tribe_members tribe_members_tribe_id_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_members
    ADD CONSTRAINT tribe_members_tribe_id_user_id_key UNIQUE (tribe_id, user_id);


--
-- Name: tribe_membership_audit tribe_membership_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_membership_audit
    ADD CONSTRAINT tribe_membership_audit_pkey PRIMARY KEY (id);


--
-- Name: tribe_posts tribe_posts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_posts
    ADD CONSTRAINT tribe_posts_pkey PRIMARY KEY (id);


--
-- Name: tribes tribes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribes
    ADD CONSTRAINT tribes_pkey PRIMARY KEY (id);


--
-- Name: account_erasure_ledger uq_account_erasure_ledger_request; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_ledger
    ADD CONSTRAINT uq_account_erasure_ledger_request UNIQUE (deletion_request_id);


--
-- Name: account_erasure_tasks uq_account_erasure_task; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_tasks
    ADD CONSTRAINT uq_account_erasure_task UNIQUE (deletion_request_id, domain);


--
-- Name: challenge_activity_logs uq_activity_source_event; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activity_logs
    ADD CONSTRAINT uq_activity_source_event UNIQUE (participant_id, activity_id, source_type, source_reference_id);


--
-- Name: challenge_activities uq_activity_version_campaign; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activities
    ADD CONSTRAINT uq_activity_version_campaign UNIQUE (id, config_version_id, challenge_id);


--
-- Name: challenge_activities uq_activity_version_code; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activities
    ADD CONSTRAINT uq_activity_version_code UNIQUE (config_version_id, activity_code);


--
-- Name: challenge_activities uq_activity_version_source; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activities
    ADD CONSTRAINT uq_activity_version_source UNIQUE (id, config_version_id, challenge_id, source_type);


--
-- Name: challenge_config_versions uq_challenge_version; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_config_versions
    ADD CONSTRAINT uq_challenge_version UNIQUE (challenge_id, version_number);


--
-- Name: challenge_reward_claims uq_claim_idempotency; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_reward_claims
    ADD CONSTRAINT uq_claim_idempotency UNIQUE (participant_id, reward_id, claim_key);


--
-- Name: challenge_reward_claims uq_claim_user_pair; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_reward_claims
    ADD CONSTRAINT uq_claim_user_pair UNIQUE (id, user_id);


--
-- Name: coin_transactions uq_coin_transaction_idempotency; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.coin_transactions
    ADD CONSTRAINT uq_coin_transaction_idempotency UNIQUE (user_id, idempotency_key);


--
-- Name: coin_transactions uq_coin_transaction_user; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.coin_transactions
    ADD CONSTRAINT uq_coin_transaction_user UNIQUE (id, user_id);


--
-- Name: challenge_config_versions uq_config_version_campaign; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_config_versions
    ADD CONSTRAINT uq_config_version_campaign UNIQUE (id, challenge_id);


--
-- Name: discovery_filter_items uq_discovery_filter_items_filter_entity; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT uq_discovery_filter_items_filter_entity UNIQUE (filter_id, entity_type, entity_id);


--
-- Name: discovery_filters uq_discovery_filters_id_type; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filters
    ADD CONSTRAINT uq_discovery_filters_id_type UNIQUE (id, content_type);


--
-- Name: challenge_participants uq_participant_challenge_pair; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT uq_participant_challenge_pair UNIQUE (id, challenge_id);


--
-- Name: challenge_daily_progress uq_participant_daily_progress; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_daily_progress
    ADD CONSTRAINT uq_participant_daily_progress UNIQUE (participant_id, challenge_id, config_version_id, activity_date);


--
-- Name: challenge_streak_recoveries uq_participant_period_recovery; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_streak_recoveries
    ADD CONSTRAINT uq_participant_period_recovery UNIQUE (participant_id, period, missed_period_start);


--
-- Name: challenge_participants uq_participant_user_version_campaign; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT uq_participant_user_version_campaign UNIQUE (id, user_id, config_version_id, challenge_id);


--
-- Name: challenge_participants uq_participant_version_campaign; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT uq_participant_version_campaign UNIQUE (id, config_version_id, challenge_id);


--
-- Name: challenge_rewards uq_reward_version_campaign; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_rewards
    ADD CONSTRAINT uq_reward_version_campaign UNIQUE (id, config_version_id, challenge_id);


--
-- Name: challenge_rewards uq_reward_version_code; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_rewards
    ADD CONSTRAINT uq_reward_version_code UNIQUE (config_version_id, reward_code);


--
-- Name: user_daily_steps uq_user_daily_steps_user_date; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_daily_steps
    ADD CONSTRAINT uq_user_daily_steps_user_date UNIQUE (user_id, activity_date);


--
-- Name: user_activity_log user_activity_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_activity_log
    ADD CONSTRAINT user_activity_log_pkey PRIMARY KEY (id);


--
-- Name: user_blocks user_blocks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_blocks
    ADD CONSTRAINT user_blocks_pkey PRIMARY KEY (blocker_user_id, blocked_user_id);


--
-- Name: user_coin_wallets user_coin_wallets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_coin_wallets
    ADD CONSTRAINT user_coin_wallets_pkey PRIMARY KEY (user_id);


--
-- Name: user_daily_steps user_daily_steps_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_daily_steps
    ADD CONSTRAINT user_daily_steps_pkey PRIMARY KEY (id);


--
-- Name: user_documents user_documents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_pkey PRIMARY KEY (id);


--
-- Name: user_events user_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_events
    ADD CONSTRAINT user_events_pkey PRIMARY KEY (id);


--
-- Name: user_follows user_follows_follower_id_following_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_follows
    ADD CONSTRAINT user_follows_follower_id_following_id_key UNIQUE (follower_id, following_id);


--
-- Name: user_follows user_follows_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_follows
    ADD CONSTRAINT user_follows_pkey PRIMARY KEY (id);


--
-- Name: user_identity_links user_identity_links_auth_user_unique; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_identity_links
    ADD CONSTRAINT user_identity_links_auth_user_unique UNIQUE (auth_user_id);


--
-- Name: user_identity_links user_identity_links_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_identity_links
    ADD CONSTRAINT user_identity_links_pkey PRIMARY KEY (id);


--
-- Name: user_masterclass_access user_masterclass_access_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_masterclass_access
    ADD CONSTRAINT user_masterclass_access_pkey PRIMARY KEY (id);


--
-- Name: user_masterclass_access user_masterclass_access_user_id_masterclass_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_masterclass_access
    ADD CONSTRAINT user_masterclass_access_user_id_masterclass_id_key UNIQUE (user_id, masterclass_id);


--
-- Name: user_mutes user_mutes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_mutes
    ADD CONSTRAINT user_mutes_pkey PRIMARY KEY (muter_user_id, muted_user_id);


--
-- Name: user_onboarding user_onboarding_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_onboarding
    ADD CONSTRAINT user_onboarding_pkey PRIMARY KEY (user_id);


--
-- Name: user_policy_acceptances user_policy_acceptances_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_policy_acceptances
    ADD CONSTRAINT user_policy_acceptances_pkey PRIMARY KEY (id);


--
-- Name: user_policy_acceptances user_policy_acceptances_user_id_policy_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_policy_acceptances
    ADD CONSTRAINT user_policy_acceptances_user_id_policy_id_key UNIQUE (user_id, policy_id);


--
-- Name: user_progress user_progress_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_progress
    ADD CONSTRAINT user_progress_pkey PRIMARY KEY (id);


--
-- Name: user_progress user_progress_user_id_module_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_progress
    ADD CONSTRAINT user_progress_user_id_module_id_key UNIQUE (user_id, module_id);


--
-- Name: user_relationships user_relationships_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_relationships
    ADD CONSTRAINT user_relationships_pkey PRIMARY KEY (id);


--
-- Name: user_relationships user_relationships_unique_pair; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_relationships
    ADD CONSTRAINT user_relationships_unique_pair UNIQUE (follower_id, following_id);


--
-- Name: user_roles user_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_pkey PRIMARY KEY (id);


--
-- Name: user_roles user_roles_user_id_role_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_user_id_role_key UNIQUE (user_id, role);


--
-- Name: user_tribe_matches user_tribe_matches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_tribe_matches
    ADD CONSTRAINT user_tribe_matches_pkey PRIMARY KEY (user_id, archetype_key);


--
-- Name: user_vitals user_vitals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_vitals
    ADD CONSTRAINT user_vitals_pkey PRIMARY KEY (id);


--
-- Name: vital_sharing vital_sharing_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vital_sharing
    ADD CONSTRAINT vital_sharing_pkey PRIMARY KEY (id);


--
-- Name: vital_sharing vital_sharing_user_id_expert_id_metric_type_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vital_sharing
    ADD CONSTRAINT vital_sharing_user_id_expert_id_metric_type_key UNIQUE (user_id, expert_id, metric_type);


--
-- Name: wellness_submissions wellness_submissions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wellness_submissions
    ADD CONSTRAINT wellness_submissions_pkey PRIMARY KEY (id);


--
-- Name: workout_session_progress workout_session_progress_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_session_progress
    ADD CONSTRAINT workout_session_progress_pkey PRIMARY KEY (id);


--
-- Name: workout_sessions workout_sessions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_sessions
    ADD CONSTRAINT workout_sessions_pkey PRIMARY KEY (id);


--
-- Name: audit_logs_instance_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX audit_logs_instance_id_idx ON auth.audit_log_entries USING btree (instance_id);


--
-- Name: confirmation_token_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX confirmation_token_idx ON auth.users USING btree (confirmation_token) WHERE ((confirmation_token)::text !~ '^[0-9 ]*$'::text);


--
-- Name: custom_oauth_providers_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX custom_oauth_providers_created_at_idx ON auth.custom_oauth_providers USING btree (created_at);


--
-- Name: custom_oauth_providers_enabled_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX custom_oauth_providers_enabled_idx ON auth.custom_oauth_providers USING btree (enabled);


--
-- Name: custom_oauth_providers_identifier_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX custom_oauth_providers_identifier_idx ON auth.custom_oauth_providers USING btree (identifier);


--
-- Name: custom_oauth_providers_provider_type_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX custom_oauth_providers_provider_type_idx ON auth.custom_oauth_providers USING btree (provider_type);


--
-- Name: email_change_token_current_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX email_change_token_current_idx ON auth.users USING btree (email_change_token_current) WHERE ((email_change_token_current)::text !~ '^[0-9 ]*$'::text);


--
-- Name: email_change_token_new_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX email_change_token_new_idx ON auth.users USING btree (email_change_token_new) WHERE ((email_change_token_new)::text !~ '^[0-9 ]*$'::text);


--
-- Name: factor_id_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX factor_id_created_at_idx ON auth.mfa_factors USING btree (user_id, created_at);


--
-- Name: flow_state_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX flow_state_created_at_idx ON auth.flow_state USING btree (created_at DESC);


--
-- Name: identities_email_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX identities_email_idx ON auth.identities USING btree (email text_pattern_ops);


--
-- Name: INDEX identities_email_idx; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON INDEX auth.identities_email_idx IS 'Auth: Ensures indexed queries on the email column';


--
-- Name: identities_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX identities_user_id_idx ON auth.identities USING btree (user_id);


--
-- Name: idx_auth_code; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX idx_auth_code ON auth.flow_state USING btree (auth_code);


--
-- Name: idx_oauth_client_states_created_at; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX idx_oauth_client_states_created_at ON auth.oauth_client_states USING btree (created_at);


--
-- Name: idx_user_id_auth_method; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX idx_user_id_auth_method ON auth.flow_state USING btree (user_id, authentication_method);


--
-- Name: mfa_challenge_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX mfa_challenge_created_at_idx ON auth.mfa_challenges USING btree (created_at DESC);


--
-- Name: mfa_factors_user_friendly_name_unique; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX mfa_factors_user_friendly_name_unique ON auth.mfa_factors USING btree (friendly_name, user_id) WHERE (TRIM(BOTH FROM friendly_name) <> ''::text);


--
-- Name: mfa_factors_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX mfa_factors_user_id_idx ON auth.mfa_factors USING btree (user_id);


--
-- Name: oauth_auth_pending_exp_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX oauth_auth_pending_exp_idx ON auth.oauth_authorizations USING btree (expires_at) WHERE (status = 'pending'::auth.oauth_authorization_status);


--
-- Name: oauth_clients_deleted_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX oauth_clients_deleted_at_idx ON auth.oauth_clients USING btree (deleted_at);


--
-- Name: oauth_consents_active_client_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX oauth_consents_active_client_idx ON auth.oauth_consents USING btree (client_id) WHERE (revoked_at IS NULL);


--
-- Name: oauth_consents_active_user_client_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX oauth_consents_active_user_client_idx ON auth.oauth_consents USING btree (user_id, client_id) WHERE (revoked_at IS NULL);


--
-- Name: oauth_consents_user_order_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX oauth_consents_user_order_idx ON auth.oauth_consents USING btree (user_id, granted_at DESC);


--
-- Name: one_time_tokens_relates_to_hash_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX one_time_tokens_relates_to_hash_idx ON auth.one_time_tokens USING hash (relates_to);


--
-- Name: one_time_tokens_token_hash_hash_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX one_time_tokens_token_hash_hash_idx ON auth.one_time_tokens USING hash (token_hash);


--
-- Name: one_time_tokens_user_id_token_type_key; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX one_time_tokens_user_id_token_type_key ON auth.one_time_tokens USING btree (user_id, token_type);


--
-- Name: reauthentication_token_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX reauthentication_token_idx ON auth.users USING btree (reauthentication_token) WHERE ((reauthentication_token)::text !~ '^[0-9 ]*$'::text);


--
-- Name: recovery_token_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX recovery_token_idx ON auth.users USING btree (recovery_token) WHERE ((recovery_token)::text !~ '^[0-9 ]*$'::text);


--
-- Name: refresh_tokens_instance_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX refresh_tokens_instance_id_idx ON auth.refresh_tokens USING btree (instance_id);


--
-- Name: refresh_tokens_instance_id_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX refresh_tokens_instance_id_user_id_idx ON auth.refresh_tokens USING btree (instance_id, user_id);


--
-- Name: refresh_tokens_parent_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX refresh_tokens_parent_idx ON auth.refresh_tokens USING btree (parent);


--
-- Name: refresh_tokens_session_id_revoked_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX refresh_tokens_session_id_revoked_idx ON auth.refresh_tokens USING btree (session_id, revoked);


--
-- Name: refresh_tokens_updated_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX refresh_tokens_updated_at_idx ON auth.refresh_tokens USING btree (updated_at DESC);


--
-- Name: saml_providers_sso_provider_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX saml_providers_sso_provider_id_idx ON auth.saml_providers USING btree (sso_provider_id);


--
-- Name: saml_relay_states_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX saml_relay_states_created_at_idx ON auth.saml_relay_states USING btree (created_at DESC);


--
-- Name: saml_relay_states_for_email_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX saml_relay_states_for_email_idx ON auth.saml_relay_states USING btree (for_email);


--
-- Name: saml_relay_states_sso_provider_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX saml_relay_states_sso_provider_id_idx ON auth.saml_relay_states USING btree (sso_provider_id);


--
-- Name: sessions_not_after_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX sessions_not_after_idx ON auth.sessions USING btree (not_after DESC);


--
-- Name: sessions_oauth_client_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX sessions_oauth_client_id_idx ON auth.sessions USING btree (oauth_client_id);


--
-- Name: sessions_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX sessions_user_id_idx ON auth.sessions USING btree (user_id);


--
-- Name: sso_domains_domain_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX sso_domains_domain_idx ON auth.sso_domains USING btree (lower(domain));


--
-- Name: sso_domains_sso_provider_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX sso_domains_sso_provider_id_idx ON auth.sso_domains USING btree (sso_provider_id);


--
-- Name: sso_providers_resource_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX sso_providers_resource_id_idx ON auth.sso_providers USING btree (lower(resource_id));


--
-- Name: sso_providers_resource_id_pattern_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX sso_providers_resource_id_pattern_idx ON auth.sso_providers USING btree (resource_id text_pattern_ops);


--
-- Name: unique_phone_factor_per_user; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX unique_phone_factor_per_user ON auth.mfa_factors USING btree (user_id, phone);


--
-- Name: user_id_created_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX user_id_created_at_idx ON auth.sessions USING btree (user_id, created_at);


--
-- Name: users_email_partial_key; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX users_email_partial_key ON auth.users USING btree (email) WHERE (is_sso_user = false);


--
-- Name: INDEX users_email_partial_key; Type: COMMENT; Schema: auth; Owner: -
--

COMMENT ON INDEX auth.users_email_partial_key IS 'Auth: A partial unique index that applies only when is_sso_user is false';


--
-- Name: users_instance_id_email_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX users_instance_id_email_idx ON auth.users USING btree (instance_id, lower((email)::text));


--
-- Name: users_instance_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX users_instance_id_idx ON auth.users USING btree (instance_id);


--
-- Name: users_is_anonymous_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX users_is_anonymous_idx ON auth.users USING btree (is_anonymous);


--
-- Name: webauthn_challenges_expires_at_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX webauthn_challenges_expires_at_idx ON auth.webauthn_challenges USING btree (expires_at);


--
-- Name: webauthn_challenges_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX webauthn_challenges_user_id_idx ON auth.webauthn_challenges USING btree (user_id);


--
-- Name: webauthn_credentials_credential_id_key; Type: INDEX; Schema: auth; Owner: -
--

CREATE UNIQUE INDEX webauthn_credentials_credential_id_key ON auth.webauthn_credentials USING btree (credential_id);


--
-- Name: webauthn_credentials_user_id_idx; Type: INDEX; Schema: auth; Owner: -
--

CREATE INDEX webauthn_credentials_user_id_idx ON auth.webauthn_credentials USING btree (user_id);


--
-- Name: apple_review_attempts_by_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX apple_review_attempts_by_owner ON public.apple_review_login_attempts USING btree (canonical_user_id, created_at DESC);


--
-- Name: cognito_rotation_one_pending_mobile; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX cognito_rotation_one_pending_mobile ON public.cognito_identity_rotations USING btree (mobile_digest) WHERE (state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'uncertain'::text]));


--
-- Name: cognito_rotation_one_pending_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX cognito_rotation_one_pending_owner ON public.cognito_identity_rotations USING btree (canonical_user_id) WHERE (state = ANY (ARRAY['reserved'::text, 'creating'::text, 'created'::text, 'activating'::text, 'uncertain'::text]));


--
-- Name: cognito_rotation_unique_new_sub; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX cognito_rotation_unique_new_sub ON public.cognito_identity_rotations USING btree (new_cognito_sub) WHERE (new_cognito_sub IS NOT NULL);


--
-- Name: cognito_rotation_unique_new_username; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX cognito_rotation_unique_new_username ON public.cognito_identity_rotations USING btree (new_cognito_username);


--
-- Name: cognito_rotation_unique_verified_send; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX cognito_rotation_unique_verified_send ON public.cognito_identity_rotations USING btree (verified_send_id) WHERE (verified_send_id IS NOT NULL);


--
-- Name: idx_account_deletion_requests_status_scheduled; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_deletion_requests_status_scheduled ON public.account_deletion_requests USING btree (status, scheduled_at);


--
-- Name: idx_account_deletion_requests_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_deletion_requests_user_id ON public.account_deletion_requests USING btree (user_id);


--
-- Name: idx_account_erasure_ledger_deleted_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_erasure_ledger_deleted_at ON public.account_erasure_ledger USING btree (effective_deleted_at);


--
-- Name: idx_account_erasure_ledger_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_erasure_ledger_user ON public.account_erasure_ledger USING btree (user_id);


--
-- Name: idx_account_erasure_tasks_request; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_erasure_tasks_request ON public.account_erasure_tasks USING btree (deletion_request_id);


--
-- Name: idx_account_erasure_tasks_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_erasure_tasks_status ON public.account_erasure_tasks USING btree (status);


--
-- Name: idx_account_erasure_tasks_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_erasure_tasks_user ON public.account_erasure_tasks USING btree (user_id);


--
-- Name: idx_account_retention_holds_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_retention_holds_active ON public.account_retention_holds USING btree (user_id, active);


--
-- Name: idx_account_retention_holds_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_account_retention_holds_user ON public.account_retention_holds USING btree (user_id);


--
-- Name: idx_activity_log_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_activity_log_created_at ON public.user_activity_log USING btree (created_at);


--
-- Name: idx_activity_log_masterclass; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_activity_log_masterclass ON public.user_activity_log USING btree (masterclass_id) WHERE (masterclass_id IS NOT NULL);


--
-- Name: idx_activity_log_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_activity_log_user ON public.user_activity_log USING btree (user_id, created_at);


--
-- Name: idx_ai_chat_messages_convo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_chat_messages_convo ON public.ai_chat_messages USING btree (conversation_id, created_at);


--
-- Name: idx_ai_chat_messages_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_chat_messages_created_at ON public.ai_chat_messages USING btree (created_at);


--
-- Name: idx_ai_chat_messages_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_chat_messages_user_id ON public.ai_chat_messages USING btree (user_id);


--
-- Name: idx_ai_conversations_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_conversations_created_at ON public.ai_conversations USING btree (created_at);


--
-- Name: idx_ai_conversations_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_conversations_user ON public.ai_conversations USING btree (user_id);


--
-- Name: idx_ai_conversations_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_conversations_user_id ON public.ai_conversations USING btree (user_id);


--
-- Name: idx_ai_inferences_original; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_inferences_original ON public.ai_inferences USING btree (original_inference_id, rerun_number);


--
-- Name: idx_ai_inferences_session_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_inferences_session_created ON public.ai_inferences USING btree (session_id, created_at DESC);


--
-- Name: idx_ai_inferences_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_inferences_user_created ON public.ai_inferences USING btree (user_id, created_at DESC);


--
-- Name: idx_ap_challenge_items_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_challenge_items_created_at ON public.ap_challenge_items USING btree (created_at);


--
-- Name: idx_ap_challenge_items_notification; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_challenge_items_notification ON public.ap_challenge_items USING btree (notification_id);


--
-- Name: idx_ap_challenge_items_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_challenge_items_status ON public.ap_challenge_items USING btree (status);


--
-- Name: idx_ap_challenge_items_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_challenge_items_user ON public.ap_challenge_items USING btree (user_id);


--
-- Name: idx_ap_challenge_items_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_challenge_items_user_id ON public.ap_challenge_items USING btree (user_id);


--
-- Name: idx_ap_invite_items_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_invite_items_created_at ON public.ap_invite_items USING btree (created_at);


--
-- Name: idx_ap_invite_items_notification; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_invite_items_notification ON public.ap_invite_items USING btree (notification_id);


--
-- Name: idx_ap_invite_items_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_invite_items_status ON public.ap_invite_items USING btree (status);


--
-- Name: idx_ap_invite_items_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_invite_items_user ON public.ap_invite_items USING btree (user_id);


--
-- Name: idx_ap_invite_items_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_invite_items_user_id ON public.ap_invite_items USING btree (user_id);


--
-- Name: idx_ap_notifications_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_notifications_created_at ON public.ap_notifications USING btree (created_at);


--
-- Name: idx_ap_notifications_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_notifications_user ON public.ap_notifications USING btree (user_id);


--
-- Name: idx_ap_notifications_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_notifications_user_id ON public.ap_notifications USING btree (user_id);


--
-- Name: idx_ap_push_tokens_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_push_tokens_created_at ON public.ap_push_tokens USING btree (created_at);


--
-- Name: idx_ap_push_tokens_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_push_tokens_user ON public.ap_push_tokens USING btree (user_id);


--
-- Name: idx_ap_push_tokens_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_push_tokens_user_id ON public.ap_push_tokens USING btree (user_id);


--
-- Name: idx_ap_request_items_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_request_items_created_at ON public.ap_request_items USING btree (created_at);


--
-- Name: idx_ap_request_items_notification; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_request_items_notification ON public.ap_request_items USING btree (notification_id);


--
-- Name: idx_ap_request_items_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_request_items_status ON public.ap_request_items USING btree (status);


--
-- Name: idx_ap_request_items_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_request_items_user ON public.ap_request_items USING btree (user_id);


--
-- Name: idx_ap_request_items_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ap_request_items_user_id ON public.ap_request_items USING btree (user_id);


--
-- Name: idx_appointment_remarks_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointment_remarks_created_at ON public.appointment_remarks USING btree (created_at);


--
-- Name: idx_appointments_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointments_created_at ON public.appointments USING btree (created_at);


--
-- Name: idx_appointments_expert; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointments_expert ON public.appointments USING btree (expert_id, created_at DESC);


--
-- Name: idx_appointments_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointments_status ON public.appointments USING btree (status);


--
-- Name: idx_appointments_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointments_user ON public.appointments USING btree (user_id, created_at DESC);


--
-- Name: idx_appointments_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_appointments_user_id ON public.appointments USING btree (user_id);


--
-- Name: idx_auth_identities_email; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_auth_identities_email ON public.auth_identities USING btree (email) WHERE (email IS NOT NULL);


--
-- Name: idx_auth_identities_mobile; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_auth_identities_mobile ON public.auth_identities USING btree (mobile_no) WHERE (mobile_no IS NOT NULL);


--
-- Name: idx_auth_identities_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_auth_identities_user_id ON public.auth_identities USING btree (user_id);


--
-- Name: idx_board_configs_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_configs_created_at ON public.board_configs USING btree (created_at);


--
-- Name: idx_board_configs_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_configs_user_id ON public.board_configs USING btree (user_id);


--
-- Name: idx_board_posts_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_posts_created_at ON public.board_posts USING btree (created_at);


--
-- Name: idx_board_posts_order; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_posts_order ON public.board_posts USING btree (user_id, display_order);


--
-- Name: idx_board_posts_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_posts_user ON public.board_posts USING btree (user_id, created_at DESC);


--
-- Name: idx_board_posts_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_posts_user_id ON public.board_posts USING btree (user_id);


--
-- Name: idx_board_profiles_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_profiles_created_at ON public.board_profiles USING btree (created_at);


--
-- Name: idx_board_profiles_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_profiles_user ON public.board_profiles USING btree (user_id);


--
-- Name: idx_board_profiles_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_board_profiles_user_id ON public.board_profiles USING btree (user_id);


--
-- Name: idx_buddies_buddy; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_buddies_buddy ON public.buddies USING btree (buddy_id);


--
-- Name: idx_buddies_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_buddies_created_at ON public.buddies USING btree (created_at);


--
-- Name: idx_buddies_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_buddies_status ON public.buddies USING btree (status);


--
-- Name: idx_buddies_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_buddies_user ON public.buddies USING btree (user_id);


--
-- Name: idx_buddies_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_buddies_user_id ON public.buddies USING btree (user_id);


--
-- Name: idx_bug_reports_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_created ON public.bug_reports USING btree (created_at DESC);


--
-- Name: idx_bug_reports_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_created_at ON public.bug_reports USING btree (created_at);


--
-- Name: idx_bug_reports_priority; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_priority ON public.bug_reports USING btree (priority);


--
-- Name: idx_bug_reports_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_status ON public.bug_reports USING btree (status);


--
-- Name: idx_bug_reports_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_user ON public.bug_reports USING btree (user_id);


--
-- Name: idx_bug_reports_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bug_reports_user_id ON public.bug_reports USING btree (user_id);


--
-- Name: idx_certificates_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_certificates_user_id ON public.certificates USING btree (user_id);


--
-- Name: idx_challenge_logs_activity; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_logs_activity ON public.challenge_activity_logs USING btree (activity_id, event_at DESC);


--
-- Name: idx_challenge_logs_daily; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_logs_daily ON public.challenge_activity_logs USING btree (participant_id, activity_date, status);


--
-- Name: idx_challenge_participants_challenge; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_participants_challenge ON public.challenge_participants USING btree (challenge_id);


--
-- Name: idx_challenge_participants_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_participants_status ON public.challenge_participants USING btree (status);


--
-- Name: idx_challenge_participants_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_participants_user ON public.challenge_participants USING btree (user_id);


--
-- Name: idx_challenge_participants_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_participants_user_id ON public.challenge_participants USING btree (user_id);


--
-- Name: idx_challenge_templates_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenge_templates_created_at ON public.challenge_templates USING btree (created_at);


--
-- Name: idx_challenges_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenges_created_at ON public.challenges USING btree (created_at);


--
-- Name: idx_challenges_created_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenges_created_by ON public.challenges USING btree (created_by);


--
-- Name: idx_challenges_official_discoverable; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenges_official_discoverable ON public.challenges USING btree (published_at DESC, id DESC) WHERE ((challenge_kind = 'OFFICIAL'::text) AND (status = 'ONGOING'::text) AND (published_at IS NOT NULL) AND (withdrawn_at IS NULL));


--
-- Name: idx_challenges_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_challenges_status ON public.challenges USING btree (status);


--
-- Name: idx_chat_history_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_chat_history_created_at ON public.chat_history USING btree (created_at);


--
-- Name: idx_chat_history_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_chat_history_user_id ON public.chat_history USING btree (user_id);


--
-- Name: idx_coin_transactions_claim; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_coin_transactions_claim ON public.coin_transactions USING btree (reward_claim_id);


--
-- Name: idx_coin_transactions_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_coin_transactions_user ON public.coin_transactions USING btree (user_id, created_at DESC);


--
-- Name: idx_config_versions_campaign; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_config_versions_campaign ON public.challenge_config_versions USING btree (challenge_id);


--
-- Name: idx_config_versions_challenge_ver_desc; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_config_versions_challenge_ver_desc ON public.challenge_config_versions USING btree (challenge_id, version_number DESC) INCLUDE (status, published_at, duration_days, completion_mode);


--
-- Name: idx_consultation_requests_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_consultation_requests_created_at ON public.consultation_requests USING btree (created_at);


--
-- Name: idx_consultation_requests_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_consultation_requests_status ON public.consultation_requests USING btree (status);


--
-- Name: idx_consultation_requests_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_consultation_requests_user_id ON public.consultation_requests USING btree (user_id);


--
-- Name: idx_daily_progress_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_daily_progress_date ON public.challenge_daily_progress USING btree (activity_date, is_completed);


--
-- Name: idx_deletion_scheduler; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_deletion_scheduler ON public.account_deletion_requests USING btree (scheduled_at) WHERE (status = 'pending'::public.deletion_request_status);


--
-- Name: idx_discount_codes_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discount_codes_created_at ON public.discount_codes USING btree (created_at);


--
-- Name: idx_discount_codes_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discount_codes_user_id ON public.discount_codes USING btree (user_id);


--
-- Name: idx_discovery_audit_actor; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_audit_actor ON public.discovery_filter_audit_log USING btree (actor_user_id) WHERE (actor_user_id IS NOT NULL);


--
-- Name: idx_discovery_audit_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_audit_created ON public.discovery_filter_audit_log USING btree (created_at DESC, id DESC);


--
-- Name: idx_discovery_audit_filter_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_audit_filter_created ON public.discovery_filter_audit_log USING btree (filter_id, created_at DESC, id DESC);


--
-- Name: idx_discovery_filter_items_added_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filter_items_added_by ON public.discovery_filter_items USING btree (added_by) WHERE (added_by IS NOT NULL);


--
-- Name: idx_discovery_filter_items_challenge_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filter_items_challenge_id ON public.discovery_filter_items USING btree (challenge_id) WHERE (challenge_id IS NOT NULL);


--
-- Name: idx_discovery_filter_items_lookup; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filter_items_lookup ON public.discovery_filter_items USING btree (filter_id, item_action, pin_order, entity_id);


--
-- Name: idx_discovery_filter_items_profile_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filter_items_profile_id ON public.discovery_filter_items USING btree (profile_id) WHERE (profile_id IS NOT NULL);


--
-- Name: idx_discovery_filter_items_story_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filter_items_story_id ON public.discovery_filter_items USING btree (story_id) WHERE (story_id IS NOT NULL);


--
-- Name: idx_discovery_filters_admin_list; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filters_admin_list ON public.discovery_filters USING btree (display_order, id) WHERE (deleted_at IS NULL);


--
-- Name: idx_discovery_filters_created_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filters_created_by ON public.discovery_filters USING btree (created_by) WHERE (created_by IS NOT NULL);


--
-- Name: idx_discovery_filters_deleted_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filters_deleted_by ON public.discovery_filters USING btree (deleted_by) WHERE (deleted_by IS NOT NULL);


--
-- Name: idx_discovery_filters_updated_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filters_updated_by ON public.discovery_filters USING btree (updated_by) WHERE (updated_by IS NOT NULL);


--
-- Name: idx_discovery_filters_visible_tabs; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_discovery_filters_visible_tabs ON public.discovery_filters USING btree (display_order, id) WHERE ((deleted_at IS NULL) AND (is_active = true));


--
-- Name: idx_disease_profiles_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_disease_profiles_created_at ON public.disease_profiles USING btree (created_at);


--
-- Name: idx_disease_profiles_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_disease_profiles_user_id ON public.disease_profiles USING btree (user_id);


--
-- Name: idx_document_sharing_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_document_sharing_user ON public.document_sharing USING btree (shared_by_user_id);


--
-- Name: idx_erasure_worker; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_erasure_worker ON public.account_erasure_tasks USING btree (created_at) WHERE (status = ANY (ARRAY['pending'::public.erasure_task_status, 'failed'::public.erasure_task_status]));


--
-- Name: idx_error_pages_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_error_pages_active ON public.error_pages USING btree (is_active);


--
-- Name: idx_error_pages_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_error_pages_created ON public.error_pages USING btree (created_at DESC);


--
-- Name: idx_event_rsvps_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_event_rsvps_created ON public.event_rsvps USING btree (created_at DESC);


--
-- Name: idx_event_rsvps_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_event_rsvps_created_at ON public.event_rsvps USING btree (created_at);


--
-- Name: idx_event_rsvps_slug; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_event_rsvps_slug ON public.event_rsvps USING btree (event_slug);


--
-- Name: idx_event_rsvps_slug_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_event_rsvps_slug_created ON public.event_rsvps USING btree (event_slug, created_at DESC);


--
-- Name: idx_expert_availability_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_expert_availability_created_at ON public.expert_availability USING btree (created_at);


--
-- Name: idx_expert_categories_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_expert_categories_created_at ON public.expert_categories USING btree (created_at);


--
-- Name: idx_expert_data_permissions_expert; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_expert_data_permissions_expert ON public.expert_data_permissions USING btree (expert_id);


--
-- Name: idx_expert_profiles_category; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_expert_profiles_category ON public.expert_profiles USING btree (category_id);


--
-- Name: idx_expert_profiles_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_expert_profiles_created_at ON public.expert_profiles USING btree (created_at);


--
-- Name: idx_food_items_cache_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_food_items_cache_created_at ON public.food_items_cache USING btree (created_at);


--
-- Name: idx_food_recommendations_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_food_recommendations_created_at ON public.food_recommendations USING btree (created_at);


--
-- Name: idx_food_recommendations_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_food_recommendations_user_id ON public.food_recommendations USING btree (user_id);


--
-- Name: idx_health_comments_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_health_comments_created_at ON public.health_comments USING btree (created_at);


--
-- Name: idx_health_comments_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_health_comments_user_id ON public.health_comments USING btree (user_id);


--
-- Name: idx_health_comments_vital_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_health_comments_vital_id ON public.health_comments USING btree (vital_id) WHERE (vital_id IS NOT NULL);


--
-- Name: idx_health_insights_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_health_insights_created_at ON public.health_insights USING btree (created_at);


--
-- Name: idx_health_insights_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_health_insights_user_id ON public.health_insights USING btree (user_id);


--
-- Name: idx_invitations_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_invitations_created_at ON public.invitations USING btree (created_at);


--
-- Name: idx_job_applications_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_job_applications_created_at ON public.job_applications USING btree (created_at);


--
-- Name: idx_job_applications_posting; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_job_applications_posting ON public.job_applications USING btree (job_posting_id);


--
-- Name: idx_job_applications_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_job_applications_status ON public.job_applications USING btree (status);


--
-- Name: idx_job_postings_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_job_postings_created_at ON public.job_postings USING btree (created_at);


--
-- Name: idx_lead_activities_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_lead_activities_created_at ON public.lead_activities USING btree (created_at);


--
-- Name: idx_lead_notes_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_lead_notes_created_at ON public.lead_notes USING btree (created_at);


--
-- Name: idx_leads_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_leads_created_at ON public.leads USING btree (created_at);


--
-- Name: idx_leads_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_leads_user_id ON public.leads USING btree (user_id);


--
-- Name: idx_mandatory_data_flags_category; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mandatory_data_flags_category ON public.mandatory_data_flags USING btree (category_id);


--
-- Name: idx_masterclasses_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_masterclasses_created_at ON public.masterclasses USING btree (created_at);


--
-- Name: idx_mm_player_themes_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mm_player_themes_created_at ON public.mm_player_themes USING btree (created_at);


--
-- Name: idx_mm_sessions_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mm_sessions_created_at ON public.mm_sessions USING btree (created_at);


--
-- Name: idx_mm_user_history_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mm_user_history_user ON public.mm_user_history USING btree (user_id, last_played_at DESC);


--
-- Name: idx_mm_user_history_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mm_user_history_user_id ON public.mm_user_history USING btree (user_id);


--
-- Name: idx_modules_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_modules_created_at ON public.modules USING btree (created_at);


--
-- Name: idx_notifications_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_created_at ON public.notifications USING btree (created_at);


--
-- Name: idx_notifications_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_user_created ON public.notifications USING btree (user_id, created_at DESC);


--
-- Name: idx_notifications_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_user_id ON public.notifications USING btree (user_id);


--
-- Name: idx_nutrition_diary_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_nutrition_diary_created_at ON public.nutrition_diary USING btree (created_at);


--
-- Name: idx_nutrition_diary_user_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_nutrition_diary_user_date ON public.nutrition_diary USING btree (user_id, date);


--
-- Name: idx_nutrition_diary_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_nutrition_diary_user_id ON public.nutrition_diary USING btree (user_id);


--
-- Name: idx_nutrition_goals_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_nutrition_goals_created_at ON public.nutrition_goals USING btree (created_at);


--
-- Name: idx_nutrition_goals_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_nutrition_goals_user_id ON public.nutrition_goals USING btree (user_id);


--
-- Name: idx_participant_config_version; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_participant_config_version ON public.challenge_participants USING btree (config_version_id);


--
-- Name: idx_password_reset_otps_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_password_reset_otps_created_at ON public.password_reset_otps USING btree (created_at);


--
-- Name: idx_password_reset_otps_expires; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_password_reset_otps_expires ON public.password_reset_otps USING btree (expires_at);


--
-- Name: idx_password_reset_otps_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_password_reset_otps_user_id ON public.password_reset_otps USING btree (user_id);


--
-- Name: idx_pb_dialogs_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_dialogs_created_at ON public.pb_dialogs USING btree (created_at);


--
-- Name: idx_pb_dialogs_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_dialogs_user ON public.pb_dialogs USING btree (user_id);


--
-- Name: idx_pb_dialogs_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_dialogs_user_id ON public.pb_dialogs USING btree (user_id);


--
-- Name: idx_pb_game_state_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_game_state_user_id ON public.pb_game_state USING btree (user_id);


--
-- Name: idx_pb_grid_plots_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_grid_plots_created_at ON public.pb_grid_plots USING btree (created_at);


--
-- Name: idx_pb_grid_plots_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_grid_plots_user_id ON public.pb_grid_plots USING btree (user_id);


--
-- Name: idx_pb_grid_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_grid_user ON public.pb_grid_plots USING btree (user_id);


--
-- Name: idx_pb_npc_types_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_npc_types_created_at ON public.pb_npc_types USING btree (created_at);


--
-- Name: idx_pb_scenarios_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_pb_scenarios_created_at ON public.pb_scenarios USING btree (created_at);


--
-- Name: idx_profiles_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_profiles_created_at ON public.profiles USING btree (created_at);


--
-- Name: idx_profiles_email; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_profiles_email ON public.profiles USING btree (email);


--
-- Name: idx_profiles_mobile_no_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_profiles_mobile_no_unique ON public.profiles USING btree (mobile_no) WHERE ((mobile_no IS NOT NULL) AND (mobile_no <> ''::text));


--
-- Name: idx_program_enrollments_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_enrollments_user ON public.program_enrollments USING btree (user_id);


--
-- Name: idx_program_enrollments_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_enrollments_user_id ON public.program_enrollments USING btree (user_id);


--
-- Name: idx_program_enrollments_user_program; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_program_enrollments_user_program ON public.program_enrollments USING btree (program_id, user_id);


--
-- Name: idx_program_expert_mappings_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_expert_mappings_created_at ON public.program_expert_mappings USING btree (created_at);


--
-- Name: idx_program_expert_requests_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_expert_requests_created_at ON public.program_expert_requests USING btree (created_at);


--
-- Name: idx_program_expert_requests_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_expert_requests_status ON public.program_expert_requests USING btree (status);


--
-- Name: idx_program_expert_requests_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_expert_requests_user_id ON public.program_expert_requests USING btree (user_id);


--
-- Name: idx_program_milestones_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_milestones_created_at ON public.program_milestones USING btree (created_at);


--
-- Name: idx_program_phases_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_phases_created_at ON public.program_phases USING btree (created_at);


--
-- Name: idx_program_pricing_tiers_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_pricing_tiers_created_at ON public.program_pricing_tiers USING btree (created_at);


--
-- Name: idx_program_session_participants_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_session_participants_created_at ON public.program_session_participants USING btree (created_at);


--
-- Name: idx_program_session_participants_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_session_participants_status ON public.program_session_participants USING btree (status);


--
-- Name: idx_program_session_participants_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_session_participants_user_id ON public.program_session_participants USING btree (user_id);


--
-- Name: idx_program_sessions_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_program_sessions_created_at ON public.program_sessions USING btree (created_at);


--
-- Name: idx_programs_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_programs_created_at ON public.programs USING btree (created_at);


--
-- Name: idx_registration_campaigns_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_registration_campaigns_created_at ON public.registration_campaigns USING btree (created_at);


--
-- Name: idx_reminder_preferences_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reminder_preferences_created_at ON public.reminder_preferences USING btree (created_at);


--
-- Name: idx_reminder_preferences_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reminder_preferences_user_id ON public.reminder_preferences USING btree (user_id);


--
-- Name: idx_reviews_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reviews_created_at ON public.reviews USING btree (created_at);


--
-- Name: idx_reviews_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reviews_user_id ON public.reviews USING btree (user_id);


--
-- Name: idx_reward_claim_pending_reversal; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reward_claim_pending_reversal ON public.challenge_reward_claims USING btree (user_id, awarded_at) WHERE (reversal_status = ANY (ARRAY['PENDING'::text, 'PARTIAL'::text]));


--
-- Name: idx_reward_claim_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reward_claim_user ON public.challenge_reward_claims USING btree (user_id, awarded_at DESC);


--
-- Name: idx_sd_pathways_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sd_pathways_created_at ON public.sd_pathways USING btree (created_at);


--
-- Name: idx_sd_pathways_l0; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sd_pathways_l0 ON public.sd_pathways USING btree (l0_id);


--
-- Name: idx_sd_pathways_l1; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sd_pathways_l1 ON public.sd_pathways USING btree (l1_id);


--
-- Name: idx_series_activities_day; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_series_activities_day ON public.series_activities USING btree (day_id);


--
-- Name: idx_series_days_week; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_series_days_week ON public.series_days USING btree (week_id);


--
-- Name: idx_series_programs_active_sort; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_series_programs_active_sort ON public.series_programs USING btree (is_active, sort_order);


--
-- Name: idx_series_weeks_program; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_series_weeks_program ON public.series_weeks USING btree (program_id);


--
-- Name: idx_sharing_audit_log_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sharing_audit_log_created_at ON public.sharing_audit_log USING btree (created_at);


--
-- Name: idx_sharing_audit_log_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sharing_audit_log_user_id ON public.sharing_audit_log USING btree (user_id);


--
-- Name: idx_snapshots_author; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_author ON public.snapshots USING btree (author_id);


--
-- Name: idx_snapshots_author_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_author_created ON public.snapshots USING btree (author_id, created_at DESC);


--
-- Name: idx_snapshots_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_created ON public.snapshots USING btree (created_at DESC);


--
-- Name: idx_snapshots_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_created_at ON public.snapshots USING btree (created_at);


--
-- Name: idx_snapshots_target; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_target ON public.snapshots USING btree (target, target_id);


--
-- Name: idx_snapshots_target_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_target_created ON public.snapshots USING btree (target, created_at DESC);


--
-- Name: idx_snapshots_target_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_snapshots_target_id ON public.snapshots USING btree (target, target_id, created_at DESC);


--
-- Name: idx_stories_audience_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_audience_created ON public.stories USING btree (audience, created_at DESC) WHERE (deleted_at IS NULL);


--
-- Name: idx_stories_comments_disabled; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_comments_disabled ON public.stories USING btree (id) WHERE (comments_disabled = true);


--
-- Name: idx_stories_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_created_at ON public.stories USING btree (created_at);


--
-- Name: idx_stories_discovery_active_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_discovery_active_created ON public.stories USING btree (created_at DESC, id DESC) INCLUDE (audience, expires_at, likes_count, fire_count, comments_count) WHERE ((deleted_at IS NULL) AND (audience = ANY (ARRAY['discover'::text, 'challenges'::text])));


--
-- Name: idx_stories_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_user_created ON public.stories USING btree (user_id, created_at DESC) WHERE (deleted_at IS NULL);


--
-- Name: idx_stories_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_user_id ON public.stories USING btree (user_id);


--
-- Name: idx_stories_user_latest_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stories_user_latest_active ON public.stories USING btree (user_id, created_at DESC, id DESC) INCLUDE (expires_at, audience) WHERE (deleted_at IS NULL);


--
-- Name: idx_story_comments_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_comments_created_at ON public.story_comments USING btree (created_at);


--
-- Name: idx_story_comments_created_story; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_comments_created_story ON public.story_comments USING btree (created_at DESC, story_id);


--
-- Name: idx_story_comments_story_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_comments_story_created ON public.story_comments USING btree (story_id, created_at);


--
-- Name: idx_story_comments_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_comments_user_id ON public.story_comments USING btree (user_id);


--
-- Name: idx_story_fires_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_fires_created_at ON public.story_fires USING btree (created_at);


--
-- Name: idx_story_fires_created_story; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_fires_created_story ON public.story_fires USING btree (created_at DESC, story_id);


--
-- Name: idx_story_fires_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_fires_user ON public.story_fires USING btree (user_id);


--
-- Name: idx_story_fires_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_fires_user_id ON public.story_fires USING btree (user_id);


--
-- Name: idx_story_likes_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_likes_created_at ON public.story_likes USING btree (created_at);


--
-- Name: idx_story_likes_created_story; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_likes_created_story ON public.story_likes USING btree (created_at DESC, story_id);


--
-- Name: idx_story_likes_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_likes_user ON public.story_likes USING btree (user_id);


--
-- Name: idx_story_likes_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_story_likes_user_id ON public.story_likes USING btree (user_id);


--
-- Name: idx_streak_recoveries_challenge; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_streak_recoveries_challenge ON public.challenge_streak_recoveries USING btree (challenge_id);


--
-- Name: idx_tf_browse_items_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_browse_items_created_at ON public.tf_browse_items USING btree (created_at);


--
-- Name: idx_tf_day_exercises_day_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_day_exercises_day_id ON public.tf_day_exercises USING btree (day_id);


--
-- Name: idx_tf_exercises_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_exercises_created_at ON public.tf_exercises USING btree (created_at);


--
-- Name: idx_tf_user_favorites_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_user_favorites_created_at ON public.tf_user_favorites USING btree (created_at);


--
-- Name: idx_tf_user_favorites_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_user_favorites_user_id ON public.tf_user_favorites USING btree (user_id);


--
-- Name: idx_tf_workout_days_plan_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_workout_days_plan_id ON public.tf_workout_days USING btree (plan_id);


--
-- Name: idx_tf_workout_plans_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_workout_plans_created_at ON public.tf_workout_plans USING btree (created_at);


--
-- Name: idx_tf_workout_plans_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tf_workout_plans_user_id ON public.tf_workout_plans USING btree (user_id);


--
-- Name: idx_thought_assets_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thought_assets_created_at ON public.thought_assets USING btree (created_at);


--
-- Name: idx_thought_assets_linked; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thought_assets_linked ON public.thought_assets USING btree (linked_thought_id);


--
-- Name: idx_thought_categories_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thought_categories_created_at ON public.thought_categories USING btree (created_at);


--
-- Name: idx_thought_signals_category; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thought_signals_category ON public.thought_signals USING btree (category_id);


--
-- Name: idx_thought_signals_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thought_signals_created_at ON public.thought_signals USING btree (created_at);


--
-- Name: idx_thoughts_asset_code; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thoughts_asset_code ON public.thoughts USING btree (asset_code);


--
-- Name: idx_thoughts_category_signal; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thoughts_category_signal ON public.thoughts USING btree (category_id, signal_id) WHERE is_active;


--
-- Name: idx_thoughts_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_thoughts_created_at ON public.thoughts USING btree (created_at);


--
-- Name: idx_tribe_members_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_created_at ON public.tribe_members USING btree (created_at);


--
-- Name: idx_tribe_members_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_status ON public.tribe_members USING btree (status);


--
-- Name: idx_tribe_members_tribe; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_tribe ON public.tribe_members USING btree (tribe_id);


--
-- Name: idx_tribe_members_tribe_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_tribe_id ON public.tribe_members USING btree (tribe_id);


--
-- Name: idx_tribe_members_tribe_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_tribe_user ON public.tribe_members USING btree (tribe_id, user_id);


--
-- Name: idx_tribe_members_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_user ON public.tribe_members USING btree (user_id);


--
-- Name: idx_tribe_members_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_members_user_id ON public.tribe_members USING btree (user_id);


--
-- Name: idx_tribe_posts_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_posts_created_at ON public.tribe_posts USING btree (created_at);


--
-- Name: idx_tribe_posts_tribe_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_posts_tribe_id ON public.tribe_posts USING btree (tribe_id);


--
-- Name: idx_tribe_posts_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribe_posts_user_id ON public.tribe_posts USING btree (user_id);


--
-- Name: idx_tribes_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribes_created_at ON public.tribes USING btree (created_at DESC);


--
-- Name: idx_tribes_privacy; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tribes_privacy ON public.tribes USING btree (privacy);


--
-- Name: idx_user_activity_log_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_activity_log_created_at ON public.user_activity_log USING btree (created_at);


--
-- Name: idx_user_activity_log_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_activity_log_user ON public.user_activity_log USING btree (user_id, created_at DESC);


--
-- Name: idx_user_activity_log_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_activity_log_user_id ON public.user_activity_log USING btree (user_id);


--
-- Name: idx_user_daily_steps_activity_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_daily_steps_activity_date ON public.user_daily_steps USING btree (activity_date);


--
-- Name: idx_user_daily_steps_user_recorded_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_daily_steps_user_recorded_at ON public.user_daily_steps USING btree (user_id, recorded_at DESC);


--
-- Name: idx_user_documents_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_documents_user ON public.user_documents USING btree (user_id);


--
-- Name: idx_user_documents_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_documents_user_id ON public.user_documents USING btree (user_id);


--
-- Name: idx_user_events_inference; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_events_inference ON public.user_events USING btree (inference_id);


--
-- Name: idx_user_events_session_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_events_session_created ON public.user_events USING btree (session_id, created_at DESC);


--
-- Name: idx_user_events_type_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_events_type_created ON public.user_events USING btree (event_type, created_at DESC);


--
-- Name: idx_user_events_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_events_user_created ON public.user_events USING btree (user_id, created_at DESC);


--
-- Name: idx_user_follows_follower; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_follows_follower ON public.user_follows USING btree (follower_id);


--
-- Name: idx_user_follows_following; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_follows_following ON public.user_follows USING btree (following_id);


--
-- Name: idx_user_follows_pair; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_follows_pair ON public.user_follows USING btree (follower_id, following_id);


--
-- Name: idx_user_identity_links_canonical_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_identity_links_canonical_user_id ON public.user_identity_links USING btree (canonical_user_id);


--
-- Name: idx_user_masterclass_access_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_masterclass_access_user ON public.user_masterclass_access USING btree (user_id);


--
-- Name: idx_user_masterclass_access_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_masterclass_access_user_id ON public.user_masterclass_access USING btree (user_id);


--
-- Name: idx_user_progress_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_progress_user ON public.user_progress USING btree (user_id);


--
-- Name: idx_user_progress_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_progress_user_id ON public.user_progress USING btree (user_id);


--
-- Name: idx_user_relationships_follower; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_relationships_follower ON public.user_relationships USING btree (follower_id, status);


--
-- Name: idx_user_relationships_follower_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_relationships_follower_status ON public.user_relationships USING btree (follower_id, status);


--
-- Name: idx_user_relationships_following; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_relationships_following ON public.user_relationships USING btree (following_id, status);


--
-- Name: idx_user_relationships_following_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_relationships_following_status ON public.user_relationships USING btree (following_id, status);


--
-- Name: idx_user_roles_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_roles_user_id ON public.user_roles USING btree (user_id);


--
-- Name: idx_user_tribe_matches_rank; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_tribe_matches_rank ON public.user_tribe_matches USING btree (user_id, match_rank);


--
-- Name: idx_user_vitals_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_vitals_created_at ON public.user_vitals USING btree (created_at);


--
-- Name: idx_user_vitals_recorded_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_vitals_recorded_at ON public.user_vitals USING btree (recorded_at);


--
-- Name: idx_user_vitals_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_vitals_user ON public.user_vitals USING btree (user_id);


--
-- Name: idx_user_vitals_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_user_vitals_user_id ON public.user_vitals USING btree (user_id);


--
-- Name: idx_vital_sharing_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_vital_sharing_created_at ON public.vital_sharing USING btree (created_at);


--
-- Name: idx_vital_sharing_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_vital_sharing_user ON public.vital_sharing USING btree (user_id);


--
-- Name: idx_vital_sharing_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_vital_sharing_user_id ON public.vital_sharing USING btree (user_id);


--
-- Name: idx_wellness_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wellness_created ON public.wellness_submissions USING btree (created_at DESC);


--
-- Name: idx_wellness_event; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wellness_event ON public.wellness_submissions USING btree (event_slug);


--
-- Name: idx_wellness_event_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wellness_event_created ON public.wellness_submissions USING btree (event_slug, created_at DESC);


--
-- Name: idx_wellness_submissions_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wellness_submissions_created_at ON public.wellness_submissions USING btree (created_at);


--
-- Name: idx_workout_session_progress_recorded_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_workout_session_progress_recorded_at ON public.workout_session_progress USING btree (recorded_at);


--
-- Name: idx_workout_sessions_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_workout_sessions_created_at ON public.workout_sessions USING btree (created_at);


--
-- Name: idx_workout_sessions_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_workout_sessions_status ON public.workout_sessions USING btree (status);


--
-- Name: idx_workout_sessions_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_workout_sessions_user_id ON public.workout_sessions USING btree (user_id);


--
-- Name: idx_ws_user_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ws_user_status ON public.workout_sessions USING btree (user_id, status);


--
-- Name: idx_wsp_session; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wsp_session ON public.workout_session_progress USING btree (session_id);


--
-- Name: ix_blocks_target; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_blocks_target ON public.user_blocks USING btree (blocked_user_id, blocker_user_id);


--
-- Name: ix_mcs_hidden; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mcs_hidden ON public.moderation_content_state USING btree (target_type, state, changed_at DESC) WHERE (state = ANY (ARRAY['SOFT_HIDDEN'::text, 'BLOCKED'::text]));


--
-- Name: ix_mcs_owner_state; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mcs_owner_state ON public.moderation_content_state USING btree (owner_user_id, state);


--
-- Name: ix_mod_actions_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_actions_case ON public.moderation_actions USING btree (case_id, occurred_at DESC);


--
-- Name: ix_mod_actions_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_actions_subject ON public.moderation_actions USING btree (subject_user_id, occurred_at DESC);


--
-- Name: ix_mod_appeal_messages; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_appeal_messages ON public.moderation_appeal_messages USING btree (appeal_id, created_at);


--
-- Name: ix_mod_appeals_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_appeals_queue ON public.moderation_appeals USING btree (status, created_at);


--
-- Name: ix_mod_appeals_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_appeals_user ON public.moderation_appeals USING btree (appellant_user_id, created_at DESC);


--
-- Name: ix_mod_audit_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_audit_case ON public.moderation_audit_log USING btree (case_id, occurred_at DESC);


--
-- Name: ix_mod_audit_entity; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_audit_entity ON public.moderation_audit_log USING btree (entity_type, entity_id, occurred_at DESC);


--
-- Name: ix_mod_audit_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_audit_subject ON public.moderation_audit_log USING btree (subject_user_id, occurred_at DESC);


--
-- Name: ix_mod_batches_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_batches_user ON public.moderation_strike_batches USING btree (user_id, created_at DESC);


--
-- Name: ix_mod_cases_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_cases_queue ON public.moderation_cases USING btree (status, priority, review_due_at, created_at);


--
-- Name: ix_mod_cases_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_cases_subject ON public.moderation_cases USING btree (subject_user_id, created_at DESC);


--
-- Name: ix_mod_evidence_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_evidence_case ON public.moderation_evidence USING btree (case_id, created_at DESC);


--
-- Name: ix_mod_evidence_retention; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_evidence_retention ON public.moderation_evidence USING btree (retention_until) WHERE (legal_hold = false);


--
-- Name: ix_mod_media_intent_cleanup; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_media_intent_cleanup ON public.moderation_media_upload_intents USING btree (status, expires_at) WHERE (status = ANY (ARRAY['ISSUED'::text, 'UPLOADED'::text]));


--
-- Name: ix_mod_media_intent_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_media_intent_user ON public.moderation_media_upload_intents USING btree (uploader_user_id, issued_at DESC);


--
-- Name: ix_mod_outbox_lease; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_outbox_lease ON public.moderation_outbox USING btree (locked_until) WHERE (status = 'PROCESSING'::text);


--
-- Name: ix_mod_outbox_ready; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_outbox_ready ON public.moderation_outbox USING btree (status, available_at) WHERE (status = ANY (ARRAY['PENDING'::text, 'FAILED'::text]));


--
-- Name: ix_mod_reports_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_reports_case ON public.moderation_reports USING btree (case_id);


--
-- Name: ix_mod_reports_target; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_reports_target ON public.moderation_reports USING btree (target_type, target_id, submitted_at DESC);


--
-- Name: ix_mod_reports_window; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_reports_window ON public.moderation_reports USING btree (subject_user_id, submitted_at DESC, target_type, target_id);


--
-- Name: ix_mod_restrictions_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_restrictions_active ON public.moderation_restrictions USING btree (user_id, starts_at, expires_at) WHERE (status = 'ACTIVE'::text);


--
-- Name: ix_mod_restrictions_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_restrictions_case ON public.moderation_restrictions USING btree (case_id);


--
-- Name: ix_mod_rule_firings_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_rule_firings_subject ON public.moderation_rule_firings USING btree (subject_user_id, fired_at DESC);


--
-- Name: ix_mod_strike_content_strike; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_strike_content_strike ON public.moderation_strike_content USING btree (strike_id);


--
-- Name: ix_mod_strikes_case; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_strikes_case ON public.moderation_strikes USING btree (case_id);


--
-- Name: ix_mod_strikes_user_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mod_strikes_user_active ON public.moderation_strikes USING btree (user_id, expires_at DESC) WHERE (status = 'ACTIVE'::text);


--
-- Name: ix_mpv_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mpv_active ON public.moderation_policy_versions USING btree (policy_kind, effective_at DESC);


--
-- Name: ix_mutes_target; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mutes_target ON public.user_mutes USING btree (muted_user_id, muter_user_id);


--
-- Name: ix_policy_acceptance_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_policy_acceptance_user ON public.user_policy_acceptances USING btree (user_id, accepted_at DESC);


--
-- Name: ix_tribe_access_discover; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_tribe_access_discover ON public.tribe_access_policy USING btree (discovery_visibility, status);


--
-- Name: ix_tribe_member_sanctions; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_tribe_member_sanctions ON public.tribe_member_moderation USING btree (tribe_id, user_id, status, expires_at);


--
-- Name: ix_tribe_membership_audit; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_tribe_membership_audit ON public.tribe_membership_audit USING btree (tribe_id, user_id, event_at DESC);


--
-- Name: moderation_legacy_media_object_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX moderation_legacy_media_object_unique ON public.moderation_legacy_media_attachments USING btree (bucket_name, object_key);


--
-- Name: moderation_legacy_media_story_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX moderation_legacy_media_story_idx ON public.moderation_legacy_media_attachments USING btree (story_id);


--
-- Name: moderation_legacy_media_story_object_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX moderation_legacy_media_story_object_unique ON public.moderation_legacy_media_attachments USING btree (story_id, bucket_name, object_key);


--
-- Name: otp_auth_challenges_expiry_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX otp_auth_challenges_expiry_idx ON public.otp_auth_challenges USING btree (expires_at);


--
-- Name: otp_auth_grants_expiry_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX otp_auth_grants_expiry_idx ON public.otp_auth_grants USING btree (expires_at);


--
-- Name: otp_auth_login_sends_expiry; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX otp_auth_login_sends_expiry ON public.otp_auth_login_sends USING btree (expires_at);


--
-- Name: otp_auth_one_active_generation; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX otp_auth_one_active_generation ON public.otp_auth_login_sends USING btree (mobile_digest) WHERE (state = ANY (ARRAY['sending'::text, 'sent'::text, 'verifying'::text]));


--
-- Name: otp_auth_one_code_per_phone; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX otp_auth_one_code_per_phone ON public.otp_auth_verified_attempts USING btree (mobile_digest, code_digest);


--
-- Name: otp_auth_verified_attempts_expiry_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX otp_auth_verified_attempts_expiry_idx ON public.otp_auth_verified_attempts USING btree (expires_at);


--
-- Name: otp_auth_verified_code_once; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX otp_auth_verified_code_once ON public.otp_auth_login_sends USING btree (mobile_digest, code_digest) WHERE ((state = 'verified'::text) AND (code_digest IS NOT NULL));


--
-- Name: otp_mobile_provisioning_lease_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX otp_mobile_provisioning_lease_idx ON public.otp_mobile_provisioning USING btree (lease_expires_at) WHERE (state = ANY (ARRAY['creating'::text, 'uncertain'::text]));


--
-- Name: uq_account_deletion_requests_active_user; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_account_deletion_requests_active_user ON public.account_deletion_requests USING btree (user_id) WHERE (status = ANY (ARRAY['pending'::public.deletion_request_status, 'processing'::public.deletion_request_status]));


--
-- Name: uq_discovery_filter_items_pin_order; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_discovery_filter_items_pin_order ON public.discovery_filter_items USING btree (filter_id, pin_order) WHERE (item_action = 'PIN'::text);


--
-- Name: uq_discovery_filters_active_name; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_discovery_filters_active_name ON public.discovery_filters USING btree (lower(btrim(name))) WHERE (deleted_at IS NULL);


--
-- Name: uq_discovery_filters_seed_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_discovery_filters_seed_key ON public.discovery_filters USING btree (seed_key) WHERE (seed_key IS NOT NULL);


--
-- Name: uq_user_identity_links_verified_identifier; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_user_identity_links_verified_identifier ON public.user_identity_links USING btree (identity_type, normalized_identifier) WHERE ((normalized_identifier IS NOT NULL) AND (is_verified = true) AND (is_active = true));


--
-- Name: ux_mod_action_idempotency; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_action_idempotency ON public.moderation_actions USING btree (subject_user_id, action_type, client_request_id) WHERE (client_request_id IS NOT NULL);


--
-- Name: ux_mod_one_pending_appeal_restriction; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_one_pending_appeal_restriction ON public.moderation_appeals USING btree (appellant_user_id, restriction_id) WHERE ((restriction_id IS NOT NULL) AND (status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text])));


--
-- Name: ux_mod_one_pending_appeal_strike; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_one_pending_appeal_strike ON public.moderation_appeals USING btree (appellant_user_id, strike_id) WHERE ((strike_id IS NOT NULL) AND (status = ANY (ARRAY['PENDING'::text, 'UNDER_REVIEW'::text])));


--
-- Name: ux_mod_open_case_per_target; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_open_case_per_target ON public.moderation_cases USING btree (target_type, target_id) WHERE (status = ANY (ARRAY['OPEN'::text, 'PRIORITY'::text, 'CRITICAL'::text, 'UNDER_REVIEW'::text]));


--
-- Name: ux_mod_pre_warning_batch; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_pre_warning_batch ON public.moderation_strike_batches USING btree (user_id) WHERE (batch_type = 'PRE_FIRST_WARNING'::text);


--
-- Name: ux_mod_reports_client_request; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_reports_client_request ON public.moderation_reports USING btree (reporter_user_id, client_request_id) WHERE (client_request_id IS NOT NULL);


--
-- Name: ux_mod_reports_reporter_target; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_mod_reports_reporter_target ON public.moderation_reports USING btree (reporter_user_id, target_type, target_id);


--
-- Name: ux_tribe_member_active_action; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_tribe_member_active_action ON public.tribe_member_moderation USING btree (tribe_id, user_id, action) WHERE (status = 'ACTIVE'::text);


--
-- Name: otp_auth_grants chia_reject_rotation_login_grant_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chia_reject_rotation_login_grant_trigger BEFORE INSERT ON public.otp_auth_grants FOR EACH ROW EXECUTE FUNCTION public.chia_reject_rotation_login_grant();


--
-- Name: cognito_identity_rotations chia_rotation_binding_guard_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chia_rotation_binding_guard_trigger BEFORE UPDATE ON public.cognito_identity_rotations FOR EACH ROW EXECUTE FUNCTION public.chia_rotation_binding_guard();


--
-- Name: cognito_identity_rotations chia_rotation_insert_guard_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chia_rotation_insert_guard_trigger BEFORE INSERT ON public.cognito_identity_rotations FOR EACH ROW EXECUTE FUNCTION public.chia_rotation_insert_guard();


--
-- Name: cognito_identity_rotations chia_rotation_login_attestation_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chia_rotation_login_attestation_guard BEFORE UPDATE OF state ON public.cognito_identity_rotations FOR EACH ROW WHEN (((old.state = 'created'::text) AND (new.state = 'activating'::text))) EXECUTE FUNCTION public.chia_require_login_attestation_on_activation();


--
-- Name: user_relationships on_follow_relationship_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER on_follow_relationship_changed AFTER INSERT OR UPDATE OF status ON public.user_relationships FOR EACH ROW EXECUTE FUNCTION public.handle_new_follow_notification();


--
-- Name: otp_auth_verified_attempts otp_auth_guard_consumed_attempt_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER otp_auth_guard_consumed_attempt_trigger BEFORE DELETE OR UPDATE ON public.otp_auth_verified_attempts FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_consumed_attempt();


--
-- Name: otp_auth_login_sends otp_auth_guard_verified_send_delete_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER otp_auth_guard_verified_send_delete_trigger BEFORE DELETE ON public.otp_auth_login_sends FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_verified_delete();


--
-- Name: otp_auth_login_sends otp_auth_guard_verified_send_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER otp_auth_guard_verified_send_trigger BEFORE UPDATE ON public.otp_auth_login_sends FOR EACH ROW EXECUTE FUNCTION public.otp_auth_guard_verified_send();


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_guard_trigger; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER otp_mobile_provisioning_guard_trigger BEFORE UPDATE ON public.otp_mobile_provisioning FOR EACH ROW EXECUTE FUNCTION public.otp_mobile_provisioning_guard();


--
-- Name: appointments trg_appointment_booked; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_appointment_booked AFTER INSERT ON public.appointments FOR EACH ROW EXECUTE FUNCTION public.notify_appointment_booked();


--
-- Name: board_configs trg_board_configs_updated; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_board_configs_updated BEFORE UPDATE ON public.board_configs FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: board_posts trg_board_posts_updated; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_board_posts_updated BEFORE UPDATE ON public.board_posts FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: board_profiles trg_board_profiles_updated; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_board_profiles_updated BEFORE UPDATE ON public.board_profiles FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: challenge_participants trg_challenge_participation_counters; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_challenge_participation_counters AFTER INSERT OR DELETE OR UPDATE OF status, challenge_id ON public.challenge_participants FOR EACH ROW EXECUTE FUNCTION public.sync_challenge_participation_counters();


--
-- Name: challenge_streak_recoveries trg_challenge_streak_recovery_counters; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_challenge_streak_recovery_counters AFTER INSERT ON public.challenge_streak_recoveries FOR EACH ROW EXECUTE FUNCTION public.sync_challenge_streak_recovery_counters();


--
-- Name: document_sharing trg_document_sharing_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_document_sharing_audit AFTER INSERT OR UPDATE ON public.document_sharing FOR EACH ROW EXECUTE FUNCTION public.log_document_sharing_change();


--
-- Name: moderation_media_upload_intents trg_ht_story_media_intent_transition; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_ht_story_media_intent_transition BEFORE UPDATE ON public.moderation_media_upload_intents FOR EACH ROW EXECUTE FUNCTION public.ht_moderation_media_intent_transition();


--
-- Name: moderation_audit_log trg_mod_audit_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_mod_audit_immutable BEFORE DELETE OR UPDATE ON public.moderation_audit_log FOR EACH ROW EXECUTE FUNCTION public.ht_moderation_audit_immutable();


--
-- Name: program_enrollments trg_payment_success; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_payment_success AFTER UPDATE ON public.program_enrollments FOR EACH ROW EXECUTE FUNCTION public.notify_payment_success();


--
-- Name: program_session_participants trg_session_completed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_session_completed AFTER UPDATE ON public.program_session_participants FOR EACH ROW EXECUTE FUNCTION public.notify_session_completed();


--
-- Name: stories trg_stories_updated; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_stories_updated BEFORE UPDATE ON public.stories FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: thought_assets trg_thought_assets_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_thought_assets_updated_at BEFORE UPDATE ON public.thought_assets FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: thought_categories trg_thought_categories_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_thought_categories_updated_at BEFORE UPDATE ON public.thought_categories FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: thought_signals trg_thought_signals_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_thought_signals_updated_at BEFORE UPDATE ON public.thought_signals FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: thoughts trg_thoughts_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_thoughts_updated_at BEFORE UPDATE ON public.thoughts FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: vital_sharing trg_vital_sharing_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_vital_sharing_audit AFTER INSERT OR UPDATE ON public.vital_sharing FOR EACH ROW EXECUTE FUNCTION public.log_vital_sharing_change();


--
-- Name: identities identities_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.identities
    ADD CONSTRAINT identities_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: mfa_amr_claims mfa_amr_claims_session_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_amr_claims
    ADD CONSTRAINT mfa_amr_claims_session_id_fkey FOREIGN KEY (session_id) REFERENCES auth.sessions(id) ON DELETE CASCADE;


--
-- Name: mfa_challenges mfa_challenges_auth_factor_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_challenges
    ADD CONSTRAINT mfa_challenges_auth_factor_id_fkey FOREIGN KEY (factor_id) REFERENCES auth.mfa_factors(id) ON DELETE CASCADE;


--
-- Name: mfa_factors mfa_factors_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.mfa_factors
    ADD CONSTRAINT mfa_factors_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: oauth_authorizations oauth_authorizations_client_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_authorizations
    ADD CONSTRAINT oauth_authorizations_client_id_fkey FOREIGN KEY (client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;


--
-- Name: oauth_authorizations oauth_authorizations_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_authorizations
    ADD CONSTRAINT oauth_authorizations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: oauth_consents oauth_consents_client_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_consents
    ADD CONSTRAINT oauth_consents_client_id_fkey FOREIGN KEY (client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;


--
-- Name: oauth_consents oauth_consents_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.oauth_consents
    ADD CONSTRAINT oauth_consents_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: one_time_tokens one_time_tokens_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.one_time_tokens
    ADD CONSTRAINT one_time_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: refresh_tokens refresh_tokens_session_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.refresh_tokens
    ADD CONSTRAINT refresh_tokens_session_id_fkey FOREIGN KEY (session_id) REFERENCES auth.sessions(id) ON DELETE CASCADE;


--
-- Name: saml_providers saml_providers_sso_provider_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_providers
    ADD CONSTRAINT saml_providers_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;


--
-- Name: saml_relay_states saml_relay_states_flow_state_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_relay_states
    ADD CONSTRAINT saml_relay_states_flow_state_id_fkey FOREIGN KEY (flow_state_id) REFERENCES auth.flow_state(id) ON DELETE CASCADE;


--
-- Name: saml_relay_states saml_relay_states_sso_provider_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.saml_relay_states
    ADD CONSTRAINT saml_relay_states_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;


--
-- Name: sessions sessions_oauth_client_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sessions
    ADD CONSTRAINT sessions_oauth_client_id_fkey FOREIGN KEY (oauth_client_id) REFERENCES auth.oauth_clients(id) ON DELETE CASCADE;


--
-- Name: sessions sessions_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sessions
    ADD CONSTRAINT sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: sso_domains sso_domains_sso_provider_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.sso_domains
    ADD CONSTRAINT sso_domains_sso_provider_id_fkey FOREIGN KEY (sso_provider_id) REFERENCES auth.sso_providers(id) ON DELETE CASCADE;


--
-- Name: webauthn_challenges webauthn_challenges_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.webauthn_challenges
    ADD CONSTRAINT webauthn_challenges_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: webauthn_credentials webauthn_credentials_user_id_fkey; Type: FK CONSTRAINT; Schema: auth; Owner: -
--

ALTER TABLE ONLY auth.webauthn_credentials
    ADD CONSTRAINT webauthn_credentials_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: ai_chat_messages ai_chat_messages_conversation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_chat_messages
    ADD CONSTRAINT ai_chat_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.ai_conversations(id) ON DELETE CASCADE;


--
-- Name: ai_chat_messages ai_chat_messages_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_chat_messages
    ADD CONSTRAINT ai_chat_messages_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: ai_conversations ai_conversations_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: ai_inferences ai_inferences_original_inference_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_inferences
    ADD CONSTRAINT ai_inferences_original_inference_id_fkey FOREIGN KEY (original_inference_id) REFERENCES public.ai_inferences(id) ON DELETE SET NULL;


--
-- Name: ai_inferences ai_inferences_parent_inference_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_inferences
    ADD CONSTRAINT ai_inferences_parent_inference_id_fkey FOREIGN KEY (parent_inference_id) REFERENCES public.ai_inferences(id) ON DELETE SET NULL;


--
-- Name: ap_challenge_items ap_challenge_items_notification_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_challenge_items
    ADD CONSTRAINT ap_challenge_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES public.ap_notifications(id) ON DELETE CASCADE;


--
-- Name: ap_invite_items ap_invite_items_notification_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_invite_items
    ADD CONSTRAINT ap_invite_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES public.ap_notifications(id) ON DELETE CASCADE;


--
-- Name: ap_notifications ap_notifications_actor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_notifications
    ADD CONSTRAINT ap_notifications_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: ap_request_items ap_request_items_notification_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ap_request_items
    ADD CONSTRAINT ap_request_items_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES public.ap_notifications(id) ON DELETE CASCADE;


--
-- Name: apple_review_cognito_grants apple_review_cognito_grants_attempt_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_cognito_grants
    ADD CONSTRAINT apple_review_cognito_grants_attempt_id_fkey FOREIGN KEY (attempt_id) REFERENCES public.apple_review_login_attempts(id);


--
-- Name: apple_review_cognito_grants apple_review_cognito_grants_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_cognito_grants
    ADD CONSTRAINT apple_review_cognito_grants_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: apple_review_cognito_grants apple_review_cognito_grants_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_cognito_grants
    ADD CONSTRAINT apple_review_cognito_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.otp_auth_challenges(id);


--
-- Name: apple_review_login_attempts apple_review_login_attempts_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.apple_review_login_attempts
    ADD CONSTRAINT apple_review_login_attempts_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: appointment_remarks appointment_remarks_appointment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointment_remarks
    ADD CONSTRAINT appointment_remarks_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE CASCADE;


--
-- Name: appointment_remarks appointment_remarks_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointment_remarks
    ADD CONSTRAINT appointment_remarks_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id) ON DELETE CASCADE;


--
-- Name: appointments appointments_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.appointments
    ADD CONSTRAINT appointments_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id) ON DELETE CASCADE;


--
-- Name: auth_identities auth_identities_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auth_identities
    ADD CONSTRAINT auth_identities_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: board_configs board_configs_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_configs
    ADD CONSTRAINT board_configs_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: board_posts board_posts_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_posts
    ADD CONSTRAINT board_posts_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: board_profiles board_profiles_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.board_profiles
    ADD CONSTRAINT board_profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: certificates certificates_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.certificates
    ADD CONSTRAINT certificates_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id) ON DELETE CASCADE;


--
-- Name: challenge_config_versions challenge_config_versions_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_config_versions
    ADD CONSTRAINT challenge_config_versions_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.challenges(id) ON DELETE RESTRICT;


--
-- Name: challenge_participants challenge_participants_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT challenge_participants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.challenges(id) ON DELETE CASCADE;


--
-- Name: challenge_counter challenge_participation_counters_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_counter
    ADD CONSTRAINT challenge_participation_counters_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.challenges(id) ON DELETE CASCADE;


--
-- Name: challenge_streak_recoveries challenge_streak_recoveries_coin_transaction_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_streak_recoveries
    ADD CONSTRAINT challenge_streak_recoveries_coin_transaction_id_fkey FOREIGN KEY (coin_transaction_id) REFERENCES public.coin_transactions(id) ON DELETE RESTRICT;


--
-- Name: challenges challenges_template_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenges
    ADD CONSTRAINT challenges_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.challenge_templates(id);


--
-- Name: chia_manual_identity_usernames chia_manual_identity_usernames_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_manual_identity_usernames
    ADD CONSTRAINT chia_manual_identity_usernames_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: chia_pending_challenge_grants chia_pending_challenge_grants_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_pending_challenge_grants
    ADD CONSTRAINT chia_pending_challenge_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.otp_auth_challenges(id);


--
-- Name: chia_pending_challenge_grants chia_pending_challenge_grants_rotation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_pending_challenge_grants
    ADD CONSTRAINT chia_pending_challenge_grants_rotation_id_fkey FOREIGN KEY (rotation_id) REFERENCES public.cognito_identity_rotations(id);


--
-- Name: chia_pending_challenge_grants chia_pending_challenge_grants_verified_attempt_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_pending_challenge_grants
    ADD CONSTRAINT chia_pending_challenge_grants_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES public.otp_auth_verified_attempts(id);


--
-- Name: chia_replacement_login_attestations chia_replacement_login_attestations_rotation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chia_replacement_login_attestations
    ADD CONSTRAINT chia_replacement_login_attestations_rotation_id_fkey FOREIGN KEY (rotation_id) REFERENCES public.cognito_identity_rotations(id);


--
-- Name: cognito_identity_rotations cognito_identity_rotations_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cognito_identity_rotations
    ADD CONSTRAINT cognito_identity_rotations_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: cognito_identity_rotations cognito_identity_rotations_verified_attempt_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cognito_identity_rotations
    ADD CONSTRAINT cognito_identity_rotations_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES public.otp_auth_verified_attempts(id);


--
-- Name: cognito_identity_rotations cognito_identity_rotations_verified_send_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cognito_identity_rotations
    ADD CONSTRAINT cognito_identity_rotations_verified_send_id_fkey FOREIGN KEY (verified_send_id) REFERENCES public.otp_auth_login_sends(id);


--
-- Name: consultation_requests consultation_requests_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consultation_requests
    ADD CONSTRAINT consultation_requests_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id);


--
-- Name: discount_codes discount_codes_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discount_codes
    ADD CONSTRAINT discount_codes_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: discovery_filter_audit_log discovery_filter_audit_log_actor_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_audit_log
    ADD CONSTRAINT discovery_filter_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovery_filter_audit_log discovery_filter_audit_log_filter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_audit_log
    ADD CONSTRAINT discovery_filter_audit_log_filter_id_fkey FOREIGN KEY (filter_id) REFERENCES public.discovery_filters(id) ON DELETE RESTRICT;


--
-- Name: discovery_filter_items discovery_filter_items_added_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT discovery_filter_items_added_by_fkey FOREIGN KEY (added_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovery_filter_items discovery_filter_items_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT discovery_filter_items_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.challenges(id) ON DELETE CASCADE;


--
-- Name: discovery_filter_items discovery_filter_items_profile_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT discovery_filter_items_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: discovery_filter_items discovery_filter_items_story_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT discovery_filter_items_story_id_fkey FOREIGN KEY (story_id) REFERENCES public.stories(id) ON DELETE CASCADE;


--
-- Name: discovery_filters discovery_filters_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filters
    ADD CONSTRAINT discovery_filters_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovery_filters discovery_filters_deleted_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filters
    ADD CONSTRAINT discovery_filters_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovery_filters discovery_filters_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filters
    ADD CONSTRAINT discovery_filters_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_sharing document_sharing_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_sharing
    ADD CONSTRAINT document_sharing_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;


--
-- Name: expert_availability expert_availability_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_availability
    ADD CONSTRAINT expert_availability_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id) ON DELETE CASCADE;


--
-- Name: expert_data_permissions expert_data_permissions_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_data_permissions
    ADD CONSTRAINT expert_data_permissions_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id) ON DELETE CASCADE;


--
-- Name: expert_profiles expert_profiles_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expert_profiles
    ADD CONSTRAINT expert_profiles_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.expert_categories(id);


--
-- Name: account_erasure_ledger fk_account_erasure_ledger_request; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_ledger
    ADD CONSTRAINT fk_account_erasure_ledger_request FOREIGN KEY (deletion_request_id) REFERENCES public.account_deletion_requests(id);


--
-- Name: account_erasure_tasks fk_account_erasure_tasks_request; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.account_erasure_tasks
    ADD CONSTRAINT fk_account_erasure_tasks_request FOREIGN KEY (deletion_request_id) REFERENCES public.account_deletion_requests(id) ON DELETE CASCADE;


--
-- Name: challenge_activities fk_activity_config_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activities
    ADD CONSTRAINT fk_activity_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES public.challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_participants fk_challenge_participants_user_profile; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT fk_challenge_participants_user_profile FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: challenge_reward_claims fk_claim_participant; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_reward_claims
    ADD CONSTRAINT fk_claim_participant FOREIGN KEY (participant_id, user_id, config_version_id, challenge_id) REFERENCES public.challenge_participants(id, user_id, config_version_id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_reward_claims fk_claim_reward; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_reward_claims
    ADD CONSTRAINT fk_claim_reward FOREIGN KEY (reward_id, config_version_id, challenge_id) REFERENCES public.challenge_rewards(id, config_version_id, challenge_id) ON DELETE RESTRICT;


--
-- Name: coin_transactions fk_coin_related_transaction; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.coin_transactions
    ADD CONSTRAINT fk_coin_related_transaction FOREIGN KEY (related_transaction_id, user_id) REFERENCES public.coin_transactions(id, user_id) ON DELETE RESTRICT;


--
-- Name: coin_transactions fk_coin_transaction_claim; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.coin_transactions
    ADD CONSTRAINT fk_coin_transaction_claim FOREIGN KEY (reward_claim_id, user_id) REFERENCES public.challenge_reward_claims(id, user_id) ON DELETE RESTRICT;


--
-- Name: discovery_filter_items fk_discovery_filter_items_filter_type; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_filter_items
    ADD CONSTRAINT fk_discovery_filter_items_filter_type FOREIGN KEY (filter_id, entity_type) REFERENCES public.discovery_filters(id, content_type) ON DELETE CASCADE;


--
-- Name: challenge_activity_logs fk_log_activity_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activity_logs
    ADD CONSTRAINT fk_log_activity_version FOREIGN KEY (activity_id, config_version_id, challenge_id, source_type) REFERENCES public.challenge_activities(id, config_version_id, challenge_id, source_type) ON DELETE RESTRICT;


--
-- Name: challenge_activity_logs fk_log_participant_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_activity_logs
    ADD CONSTRAINT fk_log_participant_version FOREIGN KEY (participant_id, config_version_id, challenge_id) REFERENCES public.challenge_participants(id, config_version_id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_participants fk_participant_config_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_participants
    ADD CONSTRAINT fk_participant_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES public.challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_daily_progress fk_progress_participant_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_daily_progress
    ADD CONSTRAINT fk_progress_participant_version FOREIGN KEY (participant_id, config_version_id, challenge_id) REFERENCES public.challenge_participants(id, config_version_id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_streak_recoveries fk_recovery_participant; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_streak_recoveries
    ADD CONSTRAINT fk_recovery_participant FOREIGN KEY (participant_id, challenge_id) REFERENCES public.challenge_participants(id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_rewards fk_reward_activity; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_rewards
    ADD CONSTRAINT fk_reward_activity FOREIGN KEY (activity_id, config_version_id, challenge_id) REFERENCES public.challenge_activities(id, config_version_id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_rewards fk_reward_config_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_rewards
    ADD CONSTRAINT fk_reward_config_version FOREIGN KEY (config_version_id, challenge_id) REFERENCES public.challenge_config_versions(id, challenge_id) ON DELETE RESTRICT;


--
-- Name: challenge_templates fk_template_category; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.challenge_templates
    ADD CONSTRAINT fk_template_category FOREIGN KEY (category_id) REFERENCES public.challenge_categories(id) ON DELETE RESTRICT;


--
-- Name: food_recommendations food_recommendations_insight_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.food_recommendations
    ADD CONSTRAINT food_recommendations_insight_id_fkey FOREIGN KEY (insight_id) REFERENCES public.health_insights(id) ON DELETE SET NULL;


--
-- Name: health_comments health_comments_vital_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.health_comments
    ADD CONSTRAINT health_comments_vital_id_fkey FOREIGN KEY (vital_id) REFERENCES public.user_vitals(id) ON DELETE SET NULL;


--
-- Name: health_insights health_insights_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.health_insights
    ADD CONSTRAINT health_insights_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;


--
-- Name: job_applications job_applications_job_posting_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.job_applications
    ADD CONSTRAINT job_applications_job_posting_id_fkey FOREIGN KEY (job_posting_id) REFERENCES public.job_postings(id) ON DELETE CASCADE;


--
-- Name: lead_activities lead_activities_lead_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lead_activities
    ADD CONSTRAINT lead_activities_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE;


--
-- Name: lead_notes lead_notes_lead_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lead_notes
    ADD CONSTRAINT lead_notes_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE;


--
-- Name: leads leads_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.leads
    ADD CONSTRAINT leads_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE SET NULL;


--
-- Name: mandatory_data_flags mandatory_data_flags_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mandatory_data_flags
    ADD CONSTRAINT mandatory_data_flags_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.expert_categories(id) ON DELETE CASCADE;


--
-- Name: mm_user_history mm_user_history_session_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mm_user_history
    ADD CONSTRAINT mm_user_history_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.mm_sessions(id) ON DELETE CASCADE;


--
-- Name: moderation_actions moderation_actions_actor_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_actions
    ADD CONSTRAINT moderation_actions_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_actions moderation_actions_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_actions
    ADD CONSTRAINT moderation_actions_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_actions moderation_actions_subject_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_actions
    ADD CONSTRAINT moderation_actions_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeal_messages moderation_appeal_messages_appeal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeal_messages
    ADD CONSTRAINT moderation_appeal_messages_appeal_id_fkey FOREIGN KEY (appeal_id) REFERENCES public.moderation_appeals(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeal_messages moderation_appeal_messages_author_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeal_messages
    ADD CONSTRAINT moderation_appeal_messages_author_user_id_fkey FOREIGN KEY (author_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeals moderation_appeals_action_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_action_id_fkey FOREIGN KEY (action_id) REFERENCES public.moderation_actions(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeals moderation_appeals_appellant_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_appellant_user_id_fkey FOREIGN KEY (appellant_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeals moderation_appeals_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeals moderation_appeals_restriction_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_restriction_id_fkey FOREIGN KEY (restriction_id) REFERENCES public.moderation_restrictions(id) ON DELETE RESTRICT;


--
-- Name: moderation_appeals moderation_appeals_reviewer_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_reviewer_user_id_fkey FOREIGN KEY (reviewer_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_appeals moderation_appeals_strike_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_appeals
    ADD CONSTRAINT moderation_appeals_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES public.moderation_strikes(id) ON DELETE RESTRICT;


--
-- Name: moderation_audit_log moderation_audit_log_actor_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_audit_log
    ADD CONSTRAINT moderation_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_audit_log moderation_audit_log_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_audit_log
    ADD CONSTRAINT moderation_audit_log_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE SET NULL;


--
-- Name: moderation_audit_log moderation_audit_log_subject_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_audit_log
    ADD CONSTRAINT moderation_audit_log_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_cases moderation_cases_assigned_to_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_cases
    ADD CONSTRAINT moderation_cases_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_cases moderation_cases_decided_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_cases
    ADD CONSTRAINT moderation_cases_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_cases moderation_cases_subject_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_cases
    ADD CONSTRAINT moderation_cases_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_content_state moderation_content_state_changed_by_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_content_state
    ADD CONSTRAINT moderation_content_state_changed_by_user_id_fkey FOREIGN KEY (changed_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_content_state moderation_content_state_owner_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_content_state
    ADD CONSTRAINT moderation_content_state_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_evidence moderation_evidence_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_evidence
    ADD CONSTRAINT moderation_evidence_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_evidence moderation_evidence_report_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_evidence
    ADD CONSTRAINT moderation_evidence_report_id_fkey FOREIGN KEY (report_id) REFERENCES public.moderation_reports(id) ON DELETE RESTRICT;


--
-- Name: moderation_evidence moderation_evidence_submitted_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_evidence
    ADD CONSTRAINT moderation_evidence_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_legacy_media_attachments moderation_legacy_media_attachments_owner_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_legacy_media_attachments
    ADD CONSTRAINT moderation_legacy_media_attachments_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES public.profiles(id);


--
-- Name: moderation_media_upload_intents moderation_media_upload_intents_uploader_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_media_upload_intents
    ADD CONSTRAINT moderation_media_upload_intents_uploader_user_id_fkey FOREIGN KEY (uploader_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_reports moderation_reports_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_reports moderation_reports_category_code_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_category_code_fkey FOREIGN KEY (category_code) REFERENCES public.moderation_categories(code) ON DELETE RESTRICT;


--
-- Name: moderation_reports moderation_reports_reporter_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_reporter_user_id_fkey FOREIGN KEY (reporter_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_reports moderation_reports_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_reports moderation_reports_subject_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_reports
    ADD CONSTRAINT moderation_reports_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_restrictions moderation_restrictions_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_restrictions
    ADD CONSTRAINT moderation_restrictions_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_restrictions moderation_restrictions_revoked_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_restrictions
    ADD CONSTRAINT moderation_restrictions_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_restrictions moderation_restrictions_strike_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_restrictions
    ADD CONSTRAINT moderation_restrictions_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES public.moderation_strikes(id) ON DELETE RESTRICT;


--
-- Name: moderation_restrictions moderation_restrictions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_restrictions
    ADD CONSTRAINT moderation_restrictions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_rule_firings moderation_rule_firings_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_rule_firings
    ADD CONSTRAINT moderation_rule_firings_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_rule_firings moderation_rule_firings_restriction_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_rule_firings
    ADD CONSTRAINT moderation_rule_firings_restriction_id_fkey FOREIGN KEY (restriction_id) REFERENCES public.moderation_restrictions(id) ON DELETE RESTRICT;


--
-- Name: moderation_rule_firings moderation_rule_firings_subject_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_rule_firings
    ADD CONSTRAINT moderation_rule_firings_subject_user_id_fkey FOREIGN KEY (subject_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_strike_batches moderation_strike_batches_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strike_batches
    ADD CONSTRAINT moderation_strike_batches_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_strike_content moderation_strike_content_strike_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strike_content
    ADD CONSTRAINT moderation_strike_content_strike_id_fkey FOREIGN KEY (strike_id) REFERENCES public.moderation_strikes(id) ON DELETE RESTRICT;


--
-- Name: moderation_strikes moderation_strikes_batch_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES public.moderation_strike_batches(id) ON DELETE RESTRICT;


--
-- Name: moderation_strikes moderation_strikes_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.moderation_cases(id) ON DELETE RESTRICT;


--
-- Name: moderation_strikes moderation_strikes_overturned_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_overturned_by_fkey FOREIGN KEY (overturned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: moderation_strikes moderation_strikes_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_strikes
    ADD CONSTRAINT moderation_strikes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: moderation_user_state moderation_user_state_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_user_state
    ADD CONSTRAINT moderation_user_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: modules modules_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.modules
    ADD CONSTRAINT modules_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id) ON DELETE CASCADE;


--
-- Name: nutrition_diary nutrition_diary_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.nutrition_diary
    ADD CONSTRAINT nutrition_diary_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: nutrition_goals nutrition_goals_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.nutrition_goals
    ADD CONSTRAINT nutrition_goals_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: otp_auth_grants otp_auth_grants_challenge_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_grants
    ADD CONSTRAINT otp_auth_grants_challenge_id_fkey FOREIGN KEY (challenge_id) REFERENCES public.otp_auth_challenges(id);


--
-- Name: otp_auth_grants otp_auth_grants_verified_attempt_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_grants
    ADD CONSTRAINT otp_auth_grants_verified_attempt_id_fkey FOREIGN KEY (verified_attempt_id) REFERENCES public.otp_auth_verified_attempts(id);


--
-- Name: otp_auth_verified_attempts otp_auth_verified_attempts_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_verified_attempts
    ADD CONSTRAINT otp_auth_verified_attempts_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: otp_auth_verified_attempts otp_auth_verified_attempts_send_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_auth_verified_attempts
    ADD CONSTRAINT otp_auth_verified_attempts_send_id_fkey FOREIGN KEY (send_id) REFERENCES public.otp_auth_login_sends(id);


--
-- Name: otp_mobile_provisioning otp_mobile_provisioning_canonical_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.otp_mobile_provisioning
    ADD CONSTRAINT otp_mobile_provisioning_canonical_user_id_fkey FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id);


--
-- Name: password_reset_otps password_reset_otps_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.password_reset_otps
    ADD CONSTRAINT password_reset_otps_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: pb_dialogs pb_dialogs_npc_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_dialogs
    ADD CONSTRAINT pb_dialogs_npc_id_fkey FOREIGN KEY (npc_id) REFERENCES public.pb_npc_types(id) ON DELETE SET NULL;


--
-- Name: pb_dialogs pb_dialogs_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_dialogs
    ADD CONSTRAINT pb_dialogs_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: pb_game_state pb_game_state_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_game_state
    ADD CONSTRAINT pb_game_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: pb_grid_plots pb_grid_plots_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_grid_plots
    ADD CONSTRAINT pb_grid_plots_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: pb_scenarios pb_scenarios_npc_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pb_scenarios
    ADD CONSTRAINT pb_scenarios_npc_id_fkey FOREIGN KEY (npc_id) REFERENCES public.pb_npc_types(id) ON DELETE SET NULL;


--
-- Name: program_enrollments program_enrollments_discount_code_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_enrollments
    ADD CONSTRAINT program_enrollments_discount_code_id_fkey FOREIGN KEY (discount_code_id) REFERENCES public.discount_codes(id);


--
-- Name: program_enrollments program_enrollments_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_enrollments
    ADD CONSTRAINT program_enrollments_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_expert_mappings program_expert_mappings_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_mappings
    ADD CONSTRAINT program_expert_mappings_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id);


--
-- Name: program_expert_mappings program_expert_mappings_milestone_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_mappings
    ADD CONSTRAINT program_expert_mappings_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES public.program_milestones(id) ON DELETE CASCADE;


--
-- Name: program_expert_mappings program_expert_mappings_phase_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_mappings
    ADD CONSTRAINT program_expert_mappings_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES public.program_phases(id) ON DELETE SET NULL;


--
-- Name: program_expert_mappings program_expert_mappings_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_mappings
    ADD CONSTRAINT program_expert_mappings_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_expert_requests program_expert_requests_milestone_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_requests
    ADD CONSTRAINT program_expert_requests_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES public.program_milestones(id);


--
-- Name: program_expert_requests program_expert_requests_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_expert_requests
    ADD CONSTRAINT program_expert_requests_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_milestones program_milestones_phase_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_milestones
    ADD CONSTRAINT program_milestones_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES public.program_phases(id) ON DELETE CASCADE;


--
-- Name: program_milestones program_milestones_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_milestones
    ADD CONSTRAINT program_milestones_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_phases program_phases_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_phases
    ADD CONSTRAINT program_phases_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_pricing_tiers program_pricing_tiers_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_pricing_tiers
    ADD CONSTRAINT program_pricing_tiers_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: program_session_participants program_session_participants_session_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_session_participants
    ADD CONSTRAINT program_session_participants_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.program_sessions(id) ON DELETE CASCADE;


--
-- Name: program_sessions program_sessions_expert_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_sessions
    ADD CONSTRAINT program_sessions_expert_id_fkey FOREIGN KEY (expert_id) REFERENCES public.expert_profiles(id);


--
-- Name: program_sessions program_sessions_milestone_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_sessions
    ADD CONSTRAINT program_sessions_milestone_id_fkey FOREIGN KEY (milestone_id) REFERENCES public.program_milestones(id) ON DELETE SET NULL;


--
-- Name: program_sessions program_sessions_phase_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_sessions
    ADD CONSTRAINT program_sessions_phase_id_fkey FOREIGN KEY (phase_id) REFERENCES public.program_phases(id) ON DELETE SET NULL;


--
-- Name: program_sessions program_sessions_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.program_sessions
    ADD CONSTRAINT program_sessions_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.programs(id) ON DELETE CASCADE;


--
-- Name: registration_campaigns registration_campaigns_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.registration_campaigns
    ADD CONSTRAINT registration_campaigns_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id) ON DELETE CASCADE;


--
-- Name: series_activities series_activities_day_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_activities
    ADD CONSTRAINT series_activities_day_id_fkey FOREIGN KEY (day_id) REFERENCES public.series_days(id) ON DELETE CASCADE;


--
-- Name: series_days series_days_week_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_days
    ADD CONSTRAINT series_days_week_id_fkey FOREIGN KEY (week_id) REFERENCES public.series_weeks(id) ON DELETE CASCADE;


--
-- Name: series_weeks series_weeks_program_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.series_weeks
    ADD CONSTRAINT series_weeks_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.series_programs(id) ON DELETE CASCADE;


--
-- Name: stories stories_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stories
    ADD CONSTRAINT stories_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: story_comments story_comments_story_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_comments
    ADD CONSTRAINT story_comments_story_id_fkey FOREIGN KEY (story_id) REFERENCES public.stories(id) ON DELETE CASCADE;


--
-- Name: story_comments story_comments_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_comments
    ADD CONSTRAINT story_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: story_fires story_fires_story_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_fires
    ADD CONSTRAINT story_fires_story_id_fkey FOREIGN KEY (story_id) REFERENCES public.stories(id) ON DELETE CASCADE;


--
-- Name: story_fires story_fires_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_fires
    ADD CONSTRAINT story_fires_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: story_likes story_likes_story_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_likes
    ADD CONSTRAINT story_likes_story_id_fkey FOREIGN KEY (story_id) REFERENCES public.stories(id) ON DELETE CASCADE;


--
-- Name: story_likes story_likes_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.story_likes
    ADD CONSTRAINT story_likes_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: tf_browse_items tf_browse_items_plan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_browse_items
    ADD CONSTRAINT tf_browse_items_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.tf_workout_plans(id) ON DELETE SET NULL;


--
-- Name: tf_day_exercises tf_day_exercises_day_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_day_exercises
    ADD CONSTRAINT tf_day_exercises_day_id_fkey FOREIGN KEY (day_id) REFERENCES public.tf_workout_days(id) ON DELETE CASCADE;


--
-- Name: tf_day_exercises tf_day_exercises_exercise_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_day_exercises
    ADD CONSTRAINT tf_day_exercises_exercise_id_fkey FOREIGN KEY (exercise_id) REFERENCES public.tf_exercises(id) ON DELETE CASCADE;


--
-- Name: tf_workout_days tf_workout_days_plan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_workout_days
    ADD CONSTRAINT tf_workout_days_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.tf_workout_plans(id) ON DELETE CASCADE;


--
-- Name: tf_workout_plans tf_workout_plans_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tf_workout_plans
    ADD CONSTRAINT tf_workout_plans_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: thought_assets thought_assets_linked_thought_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_assets
    ADD CONSTRAINT thought_assets_linked_thought_fkey FOREIGN KEY (linked_thought_id) REFERENCES public.thoughts(thought_external_id) ON DELETE SET NULL;


--
-- Name: thought_signals thought_signals_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thought_signals
    ADD CONSTRAINT thought_signals_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.thought_categories(category_id) ON DELETE CASCADE;


--
-- Name: thoughts thoughts_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thoughts
    ADD CONSTRAINT thoughts_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.thought_categories(category_id) ON DELETE CASCADE;


--
-- Name: thoughts thoughts_category_id_signal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.thoughts
    ADD CONSTRAINT thoughts_category_id_signal_id_fkey FOREIGN KEY (category_id, signal_id) REFERENCES public.thought_signals(category_id, signal_id) ON DELETE CASCADE;


--
-- Name: tribe_access_policy tribe_access_policy_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_access_policy
    ADD CONSTRAINT tribe_access_policy_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE CASCADE;


--
-- Name: tribe_access_policy tribe_access_policy_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_access_policy
    ADD CONSTRAINT tribe_access_policy_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: tribe_archetypes tribe_archetypes_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_archetypes
    ADD CONSTRAINT tribe_archetypes_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE RESTRICT;


--
-- Name: tribe_member_moderation tribe_member_moderation_actor_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_member_moderation
    ADD CONSTRAINT tribe_member_moderation_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: tribe_member_moderation tribe_member_moderation_moderation_case_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_member_moderation
    ADD CONSTRAINT tribe_member_moderation_moderation_case_id_fkey FOREIGN KEY (moderation_case_id) REFERENCES public.moderation_cases(id) ON DELETE SET NULL;


--
-- Name: tribe_member_moderation tribe_member_moderation_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_member_moderation
    ADD CONSTRAINT tribe_member_moderation_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE CASCADE;


--
-- Name: tribe_member_moderation tribe_member_moderation_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_member_moderation
    ADD CONSTRAINT tribe_member_moderation_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: tribe_members tribe_members_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_members
    ADD CONSTRAINT tribe_members_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE CASCADE;


--
-- Name: tribe_membership_audit tribe_membership_audit_actor_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_membership_audit
    ADD CONSTRAINT tribe_membership_audit_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: tribe_membership_audit tribe_membership_audit_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_membership_audit
    ADD CONSTRAINT tribe_membership_audit_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE CASCADE;


--
-- Name: tribe_membership_audit tribe_membership_audit_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_membership_audit
    ADD CONSTRAINT tribe_membership_audit_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: tribe_posts tribe_posts_tribe_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tribe_posts
    ADD CONSTRAINT tribe_posts_tribe_id_fkey FOREIGN KEY (tribe_id) REFERENCES public.tribes(id) ON DELETE CASCADE;


--
-- Name: user_activity_log user_activity_log_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_activity_log
    ADD CONSTRAINT user_activity_log_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id);


--
-- Name: user_activity_log user_activity_log_module_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_activity_log
    ADD CONSTRAINT user_activity_log_module_id_fkey FOREIGN KEY (module_id) REFERENCES public.modules(id);


--
-- Name: user_blocks user_blocks_blocked_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_blocks
    ADD CONSTRAINT user_blocks_blocked_user_id_fkey FOREIGN KEY (blocked_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_blocks user_blocks_blocker_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_blocks
    ADD CONSTRAINT user_blocks_blocker_user_id_fkey FOREIGN KEY (blocker_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_daily_steps user_daily_steps_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_daily_steps
    ADD CONSTRAINT user_daily_steps_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_events user_events_inference_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_events
    ADD CONSTRAINT user_events_inference_id_fkey FOREIGN KEY (inference_id) REFERENCES public.ai_inferences(id) ON DELETE SET NULL;


--
-- Name: user_follows user_follows_follower_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_follows
    ADD CONSTRAINT user_follows_follower_id_fkey FOREIGN KEY (follower_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: user_follows user_follows_following_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_follows
    ADD CONSTRAINT user_follows_following_id_fkey FOREIGN KEY (following_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: user_identity_links user_identity_links_canonical_fk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_identity_links
    ADD CONSTRAINT user_identity_links_canonical_fk FOREIGN KEY (canonical_user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: user_masterclass_access user_masterclass_access_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_masterclass_access
    ADD CONSTRAINT user_masterclass_access_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id) ON DELETE CASCADE;


--
-- Name: user_mutes user_mutes_muted_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_mutes
    ADD CONSTRAINT user_mutes_muted_user_id_fkey FOREIGN KEY (muted_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_mutes user_mutes_muter_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_mutes
    ADD CONSTRAINT user_mutes_muter_user_id_fkey FOREIGN KEY (muter_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_onboarding user_onboarding_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_onboarding
    ADD CONSTRAINT user_onboarding_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_policy_acceptances user_policy_acceptances_policy_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_policy_acceptances
    ADD CONSTRAINT user_policy_acceptances_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.moderation_policy_versions(id) ON DELETE RESTRICT;


--
-- Name: user_policy_acceptances user_policy_acceptances_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_policy_acceptances
    ADD CONSTRAINT user_policy_acceptances_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT;


--
-- Name: user_progress user_progress_masterclass_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_progress
    ADD CONSTRAINT user_progress_masterclass_id_fkey FOREIGN KEY (masterclass_id) REFERENCES public.masterclasses(id) ON DELETE CASCADE;


--
-- Name: user_progress user_progress_module_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_progress
    ADD CONSTRAINT user_progress_module_id_fkey FOREIGN KEY (module_id) REFERENCES public.modules(id) ON DELETE CASCADE;


--
-- Name: user_relationships user_relationships_follower_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_relationships
    ADD CONSTRAINT user_relationships_follower_id_fkey FOREIGN KEY (follower_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_relationships user_relationships_following_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_relationships
    ADD CONSTRAINT user_relationships_following_id_fkey FOREIGN KEY (following_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: user_tribe_matches user_tribe_matches_archetype_key_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_tribe_matches
    ADD CONSTRAINT user_tribe_matches_archetype_key_fkey FOREIGN KEY (archetype_key) REFERENCES public.tribe_archetypes(archetype_key) ON DELETE RESTRICT;


--
-- Name: user_tribe_matches user_tribe_matches_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_tribe_matches
    ADD CONSTRAINT user_tribe_matches_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: workout_session_progress workout_session_progress_exercise_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_session_progress
    ADD CONSTRAINT workout_session_progress_exercise_id_fkey FOREIGN KEY (exercise_id) REFERENCES public.tf_exercises(id);


--
-- Name: workout_session_progress workout_session_progress_session_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_session_progress
    ADD CONSTRAINT workout_session_progress_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.workout_sessions(id) ON DELETE CASCADE;


--
-- Name: workout_sessions workout_sessions_day_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_sessions
    ADD CONSTRAINT workout_sessions_day_id_fkey FOREIGN KEY (day_id) REFERENCES public.tf_workout_days(id);


--
-- Name: workout_sessions workout_sessions_plan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_sessions
    ADD CONSTRAINT workout_sessions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.tf_workout_plans(id);


--
-- Name: workout_sessions workout_sessions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workout_sessions
    ADD CONSTRAINT workout_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: audit_log_entries; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.audit_log_entries ENABLE ROW LEVEL SECURITY;

--
-- Name: flow_state; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.flow_state ENABLE ROW LEVEL SECURITY;

--
-- Name: identities; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.identities ENABLE ROW LEVEL SECURITY;

--
-- Name: instances; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.instances ENABLE ROW LEVEL SECURITY;

--
-- Name: mfa_amr_claims; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.mfa_amr_claims ENABLE ROW LEVEL SECURITY;

--
-- Name: mfa_challenges; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.mfa_challenges ENABLE ROW LEVEL SECURITY;

--
-- Name: mfa_factors; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.mfa_factors ENABLE ROW LEVEL SECURITY;

--
-- Name: one_time_tokens; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.one_time_tokens ENABLE ROW LEVEL SECURITY;

--
-- Name: refresh_tokens; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.refresh_tokens ENABLE ROW LEVEL SECURITY;

--
-- Name: saml_providers; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.saml_providers ENABLE ROW LEVEL SECURITY;

--
-- Name: saml_relay_states; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.saml_relay_states ENABLE ROW LEVEL SECURITY;

--
-- Name: schema_migrations; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.schema_migrations ENABLE ROW LEVEL SECURITY;

--
-- Name: sessions; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.sessions ENABLE ROW LEVEL SECURITY;

--
-- Name: sso_domains; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.sso_domains ENABLE ROW LEVEL SECURITY;

--
-- Name: sso_providers; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.sso_providers ENABLE ROW LEVEL SECURITY;

--
-- Name: users; Type: ROW SECURITY; Schema: auth; Owner: -
--

ALTER TABLE auth.users ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_browse_items Admin can manage browse items; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin can manage browse items" ON public.tf_browse_items USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: tf_exercises Admin can manage exercises; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin can manage exercises" ON public.tf_exercises USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: mm_sessions Admin can manage sessions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin can manage sessions" ON public.mm_sessions USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: mm_player_themes Admin can manage themes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin can manage themes" ON public.mm_player_themes USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: bug_reports Admin full access bug reports; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin full access bug reports" ON public.bug_reports USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: event_rsvps Admin manage event rsvps; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin manage event rsvps" ON public.event_rsvps USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: wellness_submissions Admin manage wellness; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin manage wellness" ON public.wellness_submissions USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: event_rsvps Admin read event rsvps; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin read event rsvps" ON public.event_rsvps FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: wellness_submissions Admin read wellness; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admin read wellness" ON public.wellness_submissions FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: masterclasses Admins can delete masterclasses; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can delete masterclasses" ON public.masterclasses FOR DELETE USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: modules Admins can delete modules; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can delete modules" ON public.modules FOR DELETE USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: masterclasses Admins can insert masterclasses; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can insert masterclasses" ON public.masterclasses FOR INSERT WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: modules Admins can insert modules; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can insert modules" ON public.modules FOR INSERT WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: appointments Admins can manage all appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage all appointments" ON public.appointments USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: expert_availability Admins can manage all availability; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage all availability" ON public.expert_availability USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: leads Admins can manage all leads; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage all leads" ON public.leads USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: sharing_audit_log Admins can manage audit log; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage audit log" ON public.sharing_audit_log USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: registration_campaigns Admins can manage campaigns; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage campaigns" ON public.registration_campaigns USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: consultation_requests Admins can manage consultation requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage consultation requests" ON public.consultation_requests USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: discount_codes Admins can manage discount codes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage discount codes" ON public.discount_codes USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_enrollments Admins can manage enrollments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage enrollments" ON public.program_enrollments USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_expert_mappings Admins can manage expert mappings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage expert mappings" ON public.program_expert_mappings USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_expert_requests Admins can manage expert requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage expert requests" ON public.program_expert_requests USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: health_comments Admins can manage health comments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage health comments" ON public.health_comments USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: lead_activities Admins can manage lead activities; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage lead activities" ON public.lead_activities USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: lead_notes Admins can manage lead notes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage lead notes" ON public.lead_notes USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_milestones Admins can manage milestones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage milestones" ON public.program_milestones USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_session_participants Admins can manage participants; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage participants" ON public.program_session_participants USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_phases Admins can manage phases; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage phases" ON public.program_phases USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_pricing_tiers Admins can manage pricing tiers; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage pricing tiers" ON public.program_pricing_tiers USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: programs Admins can manage programs; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage programs" ON public.programs USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: program_sessions Admins can manage sessions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage sessions" ON public.program_sessions USING (public.has_role(auth.uid(), 'admin'::public.app_role)) WITH CHECK (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: platform_settings Admins can manage settings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can manage settings" ON public.platform_settings USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: certificates Admins can read all certificates; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can read all certificates" ON public.certificates FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: user_documents Admins can read all documents; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can read all documents" ON public.user_documents FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: document_sharing Admins can read all sharing; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can read all sharing" ON public.document_sharing FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: vital_sharing Admins can read all vital sharing; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can read all vital sharing" ON public.vital_sharing FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: user_vitals Admins can read all vitals; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can read all vitals" ON public.user_vitals FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: masterclasses Admins can update masterclasses; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can update masterclasses" ON public.masterclasses FOR UPDATE USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: modules Admins can update modules; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins can update modules" ON public.modules FOR UPDATE USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: leads Admins read leads; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Admins read leads" ON public.leads FOR SELECT USING (public.has_role(auth.uid(), 'admin'::public.app_role));


--
-- Name: user_follows Allow all on user_follows; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow all on user_follows" ON public.user_follows USING (true) WITH CHECK (true);


--
-- Name: user_relationships Allow creating user_relationships; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow creating user_relationships" ON public.user_relationships FOR INSERT WITH CHECK (true);


--
-- Name: user_relationships Allow deleting user_relationships; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow deleting user_relationships" ON public.user_relationships FOR DELETE USING (true);


--
-- Name: tribes Allow public read tribes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow public read tribes" ON public.tribes FOR SELECT USING (true);


--
-- Name: user_relationships Allow reading user_relationships; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow reading user_relationships" ON public.user_relationships FOR SELECT USING (true);


--
-- Name: user_relationships Allow updating user_relationships; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Allow updating user_relationships" ON public.user_relationships FOR UPDATE USING (true) WITH CHECK (true);


--
-- Name: consultation_requests Anyone can create consultation requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can create consultation requests" ON public.consultation_requests FOR INSERT WITH CHECK (true);


--
-- Name: registration_campaigns Anyone can read active campaigns; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read active campaigns" ON public.registration_campaigns FOR SELECT USING ((is_active = true));


--
-- Name: program_pricing_tiers Anyone can read pricing tiers; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read pricing tiers" ON public.program_pricing_tiers FOR SELECT USING (true);


--
-- Name: job_postings Anyone can read published jobs; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read published jobs" ON public.job_postings FOR SELECT USING (((is_published = true) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: masterclasses Anyone can read published masterclasses; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read published masterclasses" ON public.masterclasses FOR SELECT USING (((is_published = true) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: programs Anyone can read published programs; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read published programs" ON public.programs FOR SELECT USING (((is_published = true) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: platform_settings Anyone can read settings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can read settings" ON public.platform_settings FOR SELECT USING (true);


--
-- Name: job_applications Anyone can submit applications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Anyone can submit applications" ON public.job_applications FOR INSERT WITH CHECK (true);


--
-- Name: sharing_audit_log Authenticated or service can insert audit log; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Authenticated or service can insert audit log" ON public.sharing_audit_log FOR INSERT WITH CHECK (((auth.uid() IS NOT NULL) OR (auth.role() = 'service_role'::text)));


--
-- Name: discount_codes Authenticated users can read active codes; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Authenticated users can read active codes" ON public.discount_codes FOR SELECT USING (((is_active = true) AND (auth.uid() IS NOT NULL) AND ((user_id IS NULL) OR (user_id = auth.uid()))));


--
-- Name: expert_availability Authenticated users can read availability; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Authenticated users can read availability" ON public.expert_availability FOR SELECT USING ((is_blocked = false));


--
-- Name: notifications Authenticated users or service can insert notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Authenticated users or service can insert notifications" ON public.notifications FOR INSERT WITH CHECK (((public.ht_auth_canonical_uid() = user_id) OR (auth.role() = 'service_role'::text)));


--
-- Name: tf_browse_items Browse items are public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Browse items are public read" ON public.tf_browse_items FOR SELECT USING (true);


--
-- Name: tf_day_exercises Day exercises modify policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Day exercises modify policy" ON public.tf_day_exercises USING ((EXISTS ( SELECT 1
   FROM (public.tf_workout_days d
     JOIN public.tf_workout_plans p ON ((d.plan_id = p.id)))
  WHERE ((d.id = tf_day_exercises.day_id) AND (p.user_id = auth.uid())))));


--
-- Name: tf_day_exercises Day exercises select policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Day exercises select policy" ON public.tf_day_exercises FOR SELECT USING ((EXISTS ( SELECT 1
   FROM (public.tf_workout_days d
     JOIN public.tf_workout_plans p ON ((d.plan_id = p.id)))
  WHERE ((d.id = tf_day_exercises.day_id) AND ((p.user_id IS NULL) OR (p.user_id = auth.uid()))))));


--
-- Name: program_milestones Enrolled users can read milestones; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enrolled users can read milestones" ON public.program_milestones FOR SELECT USING (((EXISTS ( SELECT 1
   FROM public.program_enrollments pe
  WHERE ((pe.program_id = program_milestones.program_id) AND (pe.user_id = auth.uid()) AND (pe.is_paid = true)))) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: program_phases Enrolled users can read phases; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enrolled users can read phases" ON public.program_phases FOR SELECT USING (((EXISTS ( SELECT 1
   FROM public.program_enrollments pe
  WHERE ((pe.program_id = program_phases.program_id) AND (pe.user_id = auth.uid()) AND (pe.is_paid = true)))) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: program_sessions Enrolled users can read sessions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Enrolled users can read sessions" ON public.program_sessions FOR SELECT USING (((is_open_to_all = true) OR (EXISTS ( SELECT 1
   FROM public.program_enrollments pe
  WHERE ((pe.program_id = program_sessions.program_id) AND (pe.user_id = auth.uid()) AND (pe.is_paid = true)))) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: tf_exercises Exercises are public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Exercises are public read" ON public.tf_exercises FOR SELECT USING (true);


--
-- Name: health_comments Experts can add comments for shared users; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can add comments for shared users" ON public.health_comments FOR INSERT WITH CHECK (((auth.uid() = author_id) AND (EXISTS ( SELECT 1
   FROM public.vital_sharing vs
  WHERE ((vs.user_id = health_comments.user_id) AND (vs.expert_id = auth.uid()) AND (vs.is_shared = true))))));


--
-- Name: expert_availability Experts can manage own availability; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can manage own availability" ON public.expert_availability USING ((auth.uid() = expert_id)) WITH CHECK ((auth.uid() = expert_id));


--
-- Name: program_sessions Experts can read assigned sessions; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read assigned sessions" ON public.program_sessions FOR SELECT USING ((auth.uid() = expert_id));


--
-- Name: program_expert_mappings Experts can read own mappings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read own mappings" ON public.program_expert_mappings FOR SELECT USING ((auth.uid() = expert_id));


--
-- Name: program_session_participants Experts can read session participants; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read session participants" ON public.program_session_participants FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.program_sessions ps
  WHERE ((ps.id = program_session_participants.session_id) AND (ps.expert_id = public.ht_auth_canonical_uid())))));


--
-- Name: health_comments Experts can read shared comments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read shared comments" ON public.health_comments FOR SELECT USING (((auth.uid() = expert_id) OR ((expert_id IS NULL) AND (EXISTS ( SELECT 1
   FROM public.vital_sharing vs
  WHERE ((vs.user_id = health_comments.user_id) AND (vs.expert_id = auth.uid()) AND (vs.is_shared = true)))))));


--
-- Name: user_documents Experts can read shared documents; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read shared documents" ON public.user_documents FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.document_sharing ds
  WHERE ((ds.document_id = user_documents.id) AND (ds.expert_id = public.ht_auth_canonical_uid()) AND (ds.revoked_at IS NULL)))));


--
-- Name: user_vitals Experts can read shared vitals; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read shared vitals" ON public.user_vitals FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.vital_sharing vs
  WHERE ((vs.user_id = user_vitals.user_id) AND (vs.expert_id = public.ht_auth_canonical_uid()) AND (vs.metric_type = user_vitals.metric_type) AND (vs.is_shared = true)))));


--
-- Name: appointments Experts can read their appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read their appointments" ON public.appointments FOR SELECT USING ((public.ht_auth_canonical_uid() = expert_id));


--
-- Name: sharing_audit_log Experts can read their audit log; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read their audit log" ON public.sharing_audit_log FOR SELECT USING ((auth.uid() = expert_id));


--
-- Name: document_sharing Experts can read their shares; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read their shares" ON public.document_sharing FOR SELECT USING ((public.ht_auth_canonical_uid() = expert_id));


--
-- Name: vital_sharing Experts can read their vital shares; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can read their vital shares" ON public.vital_sharing FOR SELECT USING ((public.ht_auth_canonical_uid() = expert_id));


--
-- Name: program_session_participants Experts can update session participants; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can update session participants" ON public.program_session_participants FOR UPDATE USING ((EXISTS ( SELECT 1
   FROM public.program_sessions ps
  WHERE ((ps.id = program_session_participants.session_id) AND (ps.expert_id = public.ht_auth_canonical_uid())))));


--
-- Name: appointments Experts can update their appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Experts can update their appointments" ON public.appointments FOR UPDATE USING ((public.ht_auth_canonical_uid() = expert_id));


--
-- Name: thought_assets Public read thought assets; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read thought assets" ON public.thought_assets FOR SELECT USING (true);


--
-- Name: thought_categories Public read thought categories; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read thought categories" ON public.thought_categories FOR SELECT USING (true);


--
-- Name: thought_signals Public read thought signals; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read thought signals" ON public.thought_signals FOR SELECT USING (true);


--
-- Name: thoughts Public read thoughts; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Public read thoughts" ON public.thoughts FOR SELECT USING (true);


--
-- Name: ap_notifications Service or self can insert ap_notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Service or self can insert ap_notifications" ON public.ap_notifications FOR INSERT WITH CHECK (((public.ht_auth_canonical_uid() = user_id) OR (auth.role() = 'service_role'::text)));


--
-- Name: ap_challenge_items Service or self can insert challenges; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Service or self can insert challenges" ON public.ap_challenge_items FOR INSERT WITH CHECK (((public.ht_auth_canonical_uid() = user_id) OR (auth.role() = 'service_role'::text)));


--
-- Name: ap_invite_items Service or self can insert invites; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Service or self can insert invites" ON public.ap_invite_items FOR INSERT WITH CHECK (((auth.uid() = user_id) OR (auth.role() = 'service_role'::text)));


--
-- Name: ap_request_items Service or self can insert requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Service or self can insert requests" ON public.ap_request_items FOR INSERT WITH CHECK (((public.ht_auth_canonical_uid() = user_id) OR (auth.role() = 'service_role'::text)));


--
-- Name: mm_sessions Sessions are public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Sessions are public read" ON public.mm_sessions FOR SELECT USING (true);


--
-- Name: mm_player_themes Themes are public read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Themes are public read" ON public.mm_player_themes FOR SELECT USING (true);


--
-- Name: user_documents Users can CRUD own documents; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can CRUD own documents" ON public.user_documents USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: user_vitals Users can CRUD own vitals; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can CRUD own vitals" ON public.user_vitals USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: appointments Users can create appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can create appointments" ON public.appointments FOR INSERT WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: bug_reports Users can create bug reports; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can create bug reports" ON public.bug_reports FOR INSERT WITH CHECK ((auth.uid() = user_id));


--
-- Name: user_progress Users can delete own progress; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can delete own progress" ON public.user_progress FOR DELETE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: program_enrollments Users can enroll themselves; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can enroll themselves" ON public.program_enrollments FOR INSERT WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: certificates Users can insert own certificates; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can insert own certificates" ON public.certificates FOR INSERT WITH CHECK ((auth.uid() = user_id));


--
-- Name: reminder_preferences Users can insert own preferences; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can insert own preferences" ON public.reminder_preferences FOR INSERT WITH CHECK ((auth.uid() = user_id));


--
-- Name: profiles Users can insert own profile; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can insert own profile" ON public.profiles FOR INSERT WITH CHECK ((public.ht_auth_canonical_uid() = id));


--
-- Name: user_progress Users can insert own progress; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can insert own progress" ON public.user_progress FOR INSERT WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: tf_user_favorites Users can manage own favorites; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own favorites" ON public.tf_user_favorites USING ((auth.uid() = user_id));


--
-- Name: health_comments Users can manage own health comments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own health comments" ON public.health_comments USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));


--
-- Name: mm_user_history Users can manage own mm history; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own mm history" ON public.mm_user_history USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));


--
-- Name: program_session_participants Users can manage own participation; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own participation" ON public.program_session_participants USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_push_tokens Users can manage own push tokens; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own push tokens" ON public.ap_push_tokens USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: program_expert_requests Users can manage own requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own requests" ON public.program_expert_requests USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));


--
-- Name: document_sharing Users can manage own sharing; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own sharing" ON public.document_sharing USING ((public.ht_auth_canonical_uid() = shared_by_user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = shared_by_user_id));


--
-- Name: vital_sharing Users can manage own vital sharing; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can manage own vital sharing" ON public.vital_sharing USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: program_expert_mappings Users can read expert mappings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read expert mappings" ON public.program_expert_mappings FOR SELECT USING (((EXISTS ( SELECT 1
   FROM public.program_enrollments pe
  WHERE ((pe.program_id = program_expert_mappings.program_id) AND (pe.user_id = auth.uid())))) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: ap_notifications Users can read own ap_notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own ap_notifications" ON public.ap_notifications FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: appointments Users can read own appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own appointments" ON public.appointments FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: sharing_audit_log Users can read own audit log; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own audit log" ON public.sharing_audit_log FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: bug_reports Users can read own bug reports; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own bug reports" ON public.bug_reports FOR SELECT USING (((auth.uid() = user_id) OR public.has_role(auth.uid(), 'admin'::public.app_role)));


--
-- Name: certificates Users can read own certificates; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own certificates" ON public.certificates FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: ap_challenge_items Users can read own challenges; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own challenges" ON public.ap_challenge_items FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: consultation_requests Users can read own consultation requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own consultation requests" ON public.consultation_requests FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: program_enrollments Users can read own enrollments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own enrollments" ON public.program_enrollments FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_invite_items Users can read own invites; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own invites" ON public.ap_invite_items FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: notifications Users can read own notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own notifications" ON public.notifications FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: reminder_preferences Users can read own preferences; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own preferences" ON public.reminder_preferences FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: user_progress Users can read own progress; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own progress" ON public.user_progress FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_request_items Users can read own requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own requests" ON public.ap_request_items FOR SELECT USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: user_roles Users can read own role; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can read own role" ON public.user_roles FOR SELECT USING ((auth.uid() = user_id));


--
-- Name: ap_notifications Users can update own ap_notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own ap_notifications" ON public.ap_notifications FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: appointments Users can update own appointments; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own appointments" ON public.appointments FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_challenge_items Users can update own challenges; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own challenges" ON public.ap_challenge_items FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_invite_items Users can update own invites; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own invites" ON public.ap_invite_items FOR UPDATE USING ((auth.uid() = user_id));


--
-- Name: notifications Users can update own notifications; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own notifications" ON public.notifications FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: reminder_preferences Users can update own preferences; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own preferences" ON public.reminder_preferences FOR UPDATE USING ((auth.uid() = user_id));


--
-- Name: user_progress Users can update own progress; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own progress" ON public.user_progress FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: ap_request_items Users can update own requests; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Users can update own requests" ON public.ap_request_items FOR UPDATE USING ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: tf_workout_days Workout days modify policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout days modify policy" ON public.tf_workout_days USING ((EXISTS ( SELECT 1
   FROM public.tf_workout_plans p
  WHERE ((p.id = tf_workout_days.plan_id) AND (p.user_id = auth.uid())))));


--
-- Name: tf_workout_days Workout days select policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout days select policy" ON public.tf_workout_days FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.tf_workout_plans p
  WHERE ((p.id = tf_workout_days.plan_id) AND ((p.user_id IS NULL) OR (p.user_id = auth.uid()))))));


--
-- Name: tf_workout_plans Workout plans delete policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout plans delete policy" ON public.tf_workout_plans FOR DELETE USING ((user_id = auth.uid()));


--
-- Name: tf_workout_plans Workout plans insert policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout plans insert policy" ON public.tf_workout_plans FOR INSERT WITH CHECK ((user_id = auth.uid()));


--
-- Name: tf_workout_plans Workout plans select policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout plans select policy" ON public.tf_workout_plans FOR SELECT USING (((user_id IS NULL) OR (user_id = auth.uid())));


--
-- Name: tf_workout_plans Workout plans update policy; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY "Workout plans update policy" ON public.tf_workout_plans FOR UPDATE USING ((user_id = auth.uid()));


--
-- Name: ai_chat_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_chat_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: ai_conversations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_conversations ENABLE ROW LEVEL SECURITY;

--
-- Name: ap_challenge_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ap_challenge_items ENABLE ROW LEVEL SECURITY;

--
-- Name: ap_invite_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ap_invite_items ENABLE ROW LEVEL SECURITY;

--
-- Name: ap_notifications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ap_notifications ENABLE ROW LEVEL SECURITY;

--
-- Name: ap_push_tokens; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ap_push_tokens ENABLE ROW LEVEL SECURITY;

--
-- Name: ap_request_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ap_request_items ENABLE ROW LEVEL SECURITY;

--
-- Name: appointment_remarks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.appointment_remarks ENABLE ROW LEVEL SECURITY;

--
-- Name: appointments; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;

--
-- Name: board_configs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.board_configs ENABLE ROW LEVEL SECURITY;

--
-- Name: board_posts; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.board_posts ENABLE ROW LEVEL SECURITY;

--
-- Name: board_profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.board_profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: buddies; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.buddies ENABLE ROW LEVEL SECURITY;

--
-- Name: bug_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bug_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: certificates; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.certificates ENABLE ROW LEVEL SECURITY;

--
-- Name: challenge_participants; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.challenge_participants ENABLE ROW LEVEL SECURITY;

--
-- Name: challenge_templates; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.challenge_templates ENABLE ROW LEVEL SECURITY;

--
-- Name: challenges; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.challenges ENABLE ROW LEVEL SECURITY;

--
-- Name: chat_history; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.chat_history ENABLE ROW LEVEL SECURITY;

--
-- Name: consultation_requests; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.consultation_requests ENABLE ROW LEVEL SECURITY;

--
-- Name: discount_codes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.discount_codes ENABLE ROW LEVEL SECURITY;

--
-- Name: disease_profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.disease_profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: document_sharing; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_sharing ENABLE ROW LEVEL SECURITY;

--
-- Name: event_rsvps; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.event_rsvps ENABLE ROW LEVEL SECURITY;

--
-- Name: expert_availability; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.expert_availability ENABLE ROW LEVEL SECURITY;

--
-- Name: expert_categories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.expert_categories ENABLE ROW LEVEL SECURITY;

--
-- Name: expert_data_permissions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.expert_data_permissions ENABLE ROW LEVEL SECURITY;

--
-- Name: expert_profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.expert_profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: food_items_cache; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.food_items_cache ENABLE ROW LEVEL SECURITY;

--
-- Name: food_recommendations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.food_recommendations ENABLE ROW LEVEL SECURITY;

--
-- Name: health_comments; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.health_comments ENABLE ROW LEVEL SECURITY;

--
-- Name: health_insights; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.health_insights ENABLE ROW LEVEL SECURITY;

--
-- Name: ht_moderation_schema_versions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ht_moderation_schema_versions ENABLE ROW LEVEL SECURITY;

--
-- Name: invitations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.invitations ENABLE ROW LEVEL SECURITY;

--
-- Name: job_applications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.job_applications ENABLE ROW LEVEL SECURITY;

--
-- Name: job_postings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.job_postings ENABLE ROW LEVEL SECURITY;

--
-- Name: lead_activities; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.lead_activities ENABLE ROW LEVEL SECURITY;

--
-- Name: lead_notes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.lead_notes ENABLE ROW LEVEL SECURITY;

--
-- Name: leads; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.leads ENABLE ROW LEVEL SECURITY;

--
-- Name: mandatory_data_flags; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mandatory_data_flags ENABLE ROW LEVEL SECURITY;

--
-- Name: masterclasses; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.masterclasses ENABLE ROW LEVEL SECURITY;

--
-- Name: mm_player_themes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mm_player_themes ENABLE ROW LEVEL SECURITY;

--
-- Name: mm_sessions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mm_sessions ENABLE ROW LEVEL SECURITY;

--
-- Name: mm_user_history; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mm_user_history ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_actions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_actions ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_appeal_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_appeal_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_appeals; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_appeals ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_audit_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_cases; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_cases ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_categories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_categories ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_content_state; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_content_state ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_evidence; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_evidence ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_media_upload_intents; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_media_upload_intents ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_outbox; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_outbox ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_policy_versions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_policy_versions ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_restrictions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_restrictions ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_rule_firings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_rule_firings ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_strike_batches; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_strike_batches ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_strike_content; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_strike_content ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_strikes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_strikes ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_target_types; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_target_types ENABLE ROW LEVEL SECURITY;

--
-- Name: moderation_user_state; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.moderation_user_state ENABLE ROW LEVEL SECURITY;

--
-- Name: modules; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.modules ENABLE ROW LEVEL SECURITY;

--
-- Name: notifications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

--
-- Name: nutrition_diary; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.nutrition_diary ENABLE ROW LEVEL SECURITY;

--
-- Name: nutrition_goals; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.nutrition_goals ENABLE ROW LEVEL SECURITY;

--
-- Name: password_reset_otps; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.password_reset_otps ENABLE ROW LEVEL SECURITY;

--
-- Name: pb_dialogs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pb_dialogs ENABLE ROW LEVEL SECURITY;

--
-- Name: pb_game_state; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pb_game_state ENABLE ROW LEVEL SECURITY;

--
-- Name: pb_grid_plots; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pb_grid_plots ENABLE ROW LEVEL SECURITY;

--
-- Name: pb_npc_types; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pb_npc_types ENABLE ROW LEVEL SECURITY;

--
-- Name: pb_scenarios; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pb_scenarios ENABLE ROW LEVEL SECURITY;

--
-- Name: platform_settings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: program_enrollments; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_enrollments ENABLE ROW LEVEL SECURITY;

--
-- Name: program_expert_mappings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_expert_mappings ENABLE ROW LEVEL SECURITY;

--
-- Name: program_expert_requests; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_expert_requests ENABLE ROW LEVEL SECURITY;

--
-- Name: program_milestones; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_milestones ENABLE ROW LEVEL SECURITY;

--
-- Name: program_phases; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_phases ENABLE ROW LEVEL SECURITY;

--
-- Name: program_pricing_tiers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_pricing_tiers ENABLE ROW LEVEL SECURITY;

--
-- Name: program_session_participants; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_session_participants ENABLE ROW LEVEL SECURITY;

--
-- Name: program_sessions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.program_sessions ENABLE ROW LEVEL SECURITY;

--
-- Name: programs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.programs ENABLE ROW LEVEL SECURITY;

--
-- Name: registration_campaigns; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.registration_campaigns ENABLE ROW LEVEL SECURITY;

--
-- Name: reminder_preferences; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.reminder_preferences ENABLE ROW LEVEL SECURITY;

--
-- Name: reviews; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

--
-- Name: sd_pathways; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sd_pathways ENABLE ROW LEVEL SECURITY;

--
-- Name: sharing_audit_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sharing_audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: snapshots; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.snapshots ENABLE ROW LEVEL SECURITY;

--
-- Name: stories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.stories ENABLE ROW LEVEL SECURITY;

--
-- Name: story_comments; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.story_comments ENABLE ROW LEVEL SECURITY;

--
-- Name: story_fires; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.story_fires ENABLE ROW LEVEL SECURITY;

--
-- Name: story_likes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.story_likes ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_browse_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_browse_items ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_day_exercises; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_day_exercises ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_exercises; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_exercises ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_user_favorites; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_user_favorites ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_workout_days; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_workout_days ENABLE ROW LEVEL SECURITY;

--
-- Name: tf_workout_plans; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tf_workout_plans ENABLE ROW LEVEL SECURITY;

--
-- Name: thought_assets; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.thought_assets ENABLE ROW LEVEL SECURITY;

--
-- Name: thought_categories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.thought_categories ENABLE ROW LEVEL SECURITY;

--
-- Name: thought_signals; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.thought_signals ENABLE ROW LEVEL SECURITY;

--
-- Name: thoughts; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.thoughts ENABLE ROW LEVEL SECURITY;

--
-- Name: tribe_access_policy; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribe_access_policy ENABLE ROW LEVEL SECURITY;

--
-- Name: tribe_member_moderation; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribe_member_moderation ENABLE ROW LEVEL SECURITY;

--
-- Name: tribe_members; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribe_members ENABLE ROW LEVEL SECURITY;

--
-- Name: tribe_membership_audit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribe_membership_audit ENABLE ROW LEVEL SECURITY;

--
-- Name: tribe_posts; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribe_posts ENABLE ROW LEVEL SECURITY;

--
-- Name: tribes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tribes ENABLE ROW LEVEL SECURITY;

--
-- Name: user_activity_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_activity_log ENABLE ROW LEVEL SECURITY;

--
-- Name: user_blocks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;

--
-- Name: user_documents; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_documents ENABLE ROW LEVEL SECURITY;

--
-- Name: user_follows; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_follows ENABLE ROW LEVEL SECURITY;

--
-- Name: user_masterclass_access; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_masterclass_access ENABLE ROW LEVEL SECURITY;

--
-- Name: user_mutes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_mutes ENABLE ROW LEVEL SECURITY;

--
-- Name: user_policy_acceptances; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_policy_acceptances ENABLE ROW LEVEL SECURITY;

--
-- Name: user_progress; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_progress ENABLE ROW LEVEL SECURITY;

--
-- Name: user_relationships; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_relationships ENABLE ROW LEVEL SECURITY;

--
-- Name: user_roles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

--
-- Name: user_vitals; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_vitals ENABLE ROW LEVEL SECURITY;

--
-- Name: vital_sharing; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.vital_sharing ENABLE ROW LEVEL SECURITY;

--
-- Name: wellness_submissions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.wellness_submissions ENABLE ROW LEVEL SECURITY;

--
-- Name: workout_session_progress; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.workout_session_progress ENABLE ROW LEVEL SECURITY;

--
-- Name: workout_sessions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.workout_sessions ENABLE ROW LEVEL SECURITY;

--
-- Name: workout_sessions ws_owner; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ws_owner ON public.workout_sessions USING ((public.ht_auth_canonical_uid() = user_id)) WITH CHECK ((public.ht_auth_canonical_uid() = user_id));


--
-- Name: workout_session_progress wsp_owner; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY wsp_owner ON public.workout_session_progress USING ((EXISTS ( SELECT 1
   FROM public.workout_sessions s
  WHERE ((s.id = workout_session_progress.session_id) AND (s.user_id = auth.uid()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.workout_sessions s
  WHERE ((s.id = workout_session_progress.session_id) AND (s.user_id = auth.uid())))));


--
-- PostgreSQL database dump complete
--

\unrestrict j07Jz2fk69kDGe2fc0ENBZaI4gEjE4K3frBiBauhDkSZpCFxEVquEV89BLqLqMu

