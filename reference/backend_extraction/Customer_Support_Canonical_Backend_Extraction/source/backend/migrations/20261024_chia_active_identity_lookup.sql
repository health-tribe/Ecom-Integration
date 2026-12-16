-- CHIA: Post-migration login resolution.
-- Completed migrations remain readable when migration execution is disabled.
-- Deploy to UAT first; production requires separate approval.

BEGIN;

CREATE OR REPLACE FUNCTION public.chia_active_cognito_username(
    p_canonical_user_id uuid,
    p_cognito_sub text
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT r.new_cognito_username
    FROM public.cognito_identity_rotations AS r
    WHERE r.canonical_user_id = p_canonical_user_id
      AND r.new_cognito_sub = p_cognito_sub
      AND r.state = 'active'
    ORDER BY r.activated_at DESC
    LIMIT 1;
$$;

REVOKE ALL ON FUNCTION
    public.chia_active_cognito_username(uuid,text)
FROM PUBLIC;

ALTER FUNCTION
    public.chia_active_cognito_username(uuid,text)
OWNER TO "Health_tribe_00";

GRANT EXECUTE ON FUNCTION
    public.chia_active_cognito_username(uuid,text)
TO healthtribe_api_uat;

COMMIT;
