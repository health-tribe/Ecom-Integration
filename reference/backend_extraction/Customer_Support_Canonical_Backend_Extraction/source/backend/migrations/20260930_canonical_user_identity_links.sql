-- Canonical application identity mapping.
-- Authentication UUIDs remain unchanged.
-- Multiple auth/application UUIDs may resolve to one canonical HealthTribe user.

CREATE TABLE IF NOT EXISTS public.user_identity_links (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    auth_user_id uuid NOT NULL,
    canonical_user_id uuid NOT NULL,

    identity_type text NOT NULL
        CHECK (identity_type IN ('email', 'mobile', 'canonical', 'other')),

    normalized_identifier text NULL,

    is_verified boolean NOT NULL DEFAULT false,
    is_active boolean NOT NULL DEFAULT true,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT user_identity_links_auth_user_unique
        UNIQUE (auth_user_id),

    CONSTRAINT user_identity_links_canonical_fk
        FOREIGN KEY (canonical_user_id)
        REFERENCES public.profiles(id)
        ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS
    idx_user_identity_links_canonical_user_id
ON public.user_identity_links(canonical_user_id);

CREATE UNIQUE INDEX IF NOT EXISTS
    uq_user_identity_links_verified_identifier
ON public.user_identity_links(identity_type, normalized_identifier)
WHERE normalized_identifier IS NOT NULL
  AND is_verified = true
  AND is_active = true;

COMMENT ON TABLE public.user_identity_links IS
'Maps authentication/application UUID aliases to one canonical HealthTribe application user. Auth UUIDs are preserved.';

COMMENT ON COLUMN public.user_identity_links.auth_user_id IS
'UUID presented by an authentication identity or historical application identity.';

COMMENT ON COLUMN public.user_identity_links.canonical_user_id IS
'Canonical HealthTribe profile UUID used for application ownership.';


-- ------------------------------------------------------------
-- Existing confirmed identity mappings
-- ------------------------------------------------------------

-- Neelima canonical/email identity
INSERT INTO public.user_identity_links (
    auth_user_id,
    canonical_user_id,
    identity_type,
    is_verified
)
VALUES (
    'cd6f9939-f50b-4da4-89b8-72a1a0d8d2d5',
    'cd6f9939-f50b-4da4-89b8-72a1a0d8d2d5',
    'email',
    true
)
ON CONFLICT (auth_user_id)
DO UPDATE SET
    canonical_user_id = EXCLUDED.canonical_user_id,
    identity_type = EXCLUDED.identity_type,
    is_verified = EXCLUDED.is_verified,
    is_active = true,
    updated_at = now();

-- Neelima mobile identity
INSERT INTO public.user_identity_links (
    auth_user_id,
    canonical_user_id,
    identity_type,
    is_verified
)
VALUES (
    '9c93502e-9f10-4ef0-8c9e-7c698dd835c2',
    'cd6f9939-f50b-4da4-89b8-72a1a0d8d2d5',
    'mobile',
    true
)
ON CONFLICT (auth_user_id)
DO UPDATE SET
    canonical_user_id = EXCLUDED.canonical_user_id,
    identity_type = EXCLUDED.identity_type,
    is_verified = EXCLUDED.is_verified,
    is_active = true,
    updated_at = now();


-- Madhuri canonical/email identity
INSERT INTO public.user_identity_links (
    auth_user_id,
    canonical_user_id,
    identity_type,
    is_verified
)
VALUES (
    'beb01fe9-25e1-4e73-b93c-5218a679da28',
    'beb01fe9-25e1-4e73-b93c-5218a679da28',
    'email',
    true
)
ON CONFLICT (auth_user_id)
DO UPDATE SET
    canonical_user_id = EXCLUDED.canonical_user_id,
    identity_type = EXCLUDED.identity_type,
    is_verified = EXCLUDED.is_verified,
    is_active = true,
    updated_at = now();

-- Madhuri mobile identity
INSERT INTO public.user_identity_links (
    auth_user_id,
    canonical_user_id,
    identity_type,
    is_verified
)
VALUES (
    'ccf5f8c9-b2d5-4158-b0ff-a7bf3cb57119',
    'beb01fe9-25e1-4e73-b93c-5218a679da28',
    'mobile',
    true
)
ON CONFLICT (auth_user_id)
DO UPDATE SET
    canonical_user_id = EXCLUDED.canonical_user_id,
    identity_type = EXCLUDED.identity_type,
    is_verified = EXCLUDED.is_verified,
    is_active = true,
    updated_at = now();


-- Pinky currently has one confirmed mobile identity.
INSERT INTO public.user_identity_links (
    auth_user_id,
    canonical_user_id,
    identity_type,
    is_verified
)
VALUES (
    'fd71da81-94c8-4f88-8c43-c07e65531f8a',
    'fd71da81-94c8-4f88-8c43-c07e65531f8a',
    'mobile',
    true
)
ON CONFLICT (auth_user_id)
DO UPDATE SET
    canonical_user_id = EXCLUDED.canonical_user_id,
    identity_type = EXCLUDED.identity_type,
    is_verified = EXCLUDED.is_verified,
    is_active = true,
    updated_at = now();
