-- =============================================================================
-- Health Tribe TREK Full-Stack Implementation — Additive Migration (UP)
-- Migration: 20261218_03_trek_full_stack.sql
-- Reuses canonical auth/user identity, Run GPS distance/validation parity,
-- media storage buckets, Buddy/Social relationship tables, and Admin RBAC.
-- Strictly preserves running_sessions & wallet/UCGE ledger boundaries.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Curated & Approved Community Trek Catalogue
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.treks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    slug text NOT NULL UNIQUE CHECK (btrim(slug) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    aliases jsonb NOT NULL DEFAULT '[]'::jsonb,
    state text NOT NULL CHECK (btrim(state) <> ''),
    district text NOT NULL CHECK (btrim(district) <> ''),
    nearest_town text NOT NULL CHECK (btrim(nearest_town) <> ''),
    discovery_latitude double precision NOT NULL CHECK (discovery_latitude >= -90 AND discovery_latitude <= 90),
    discovery_longitude double precision NOT NULL CHECK (discovery_longitude >= -180 AND discovery_longitude <= 180),
    trailhead_latitude double precision NULL CHECK (trailhead_latitude IS NULL OR (trailhead_latitude >= -90 AND trailhead_latitude <= 90)),
    trailhead_longitude double precision NULL CHECK (trailhead_longitude IS NULL OR (trailhead_longitude >= -180 AND trailhead_longitude <= 180)),
    coordinate_accuracy text NOT NULL DEFAULT 'APPROXIMATE_DISCOVERY' CHECK (
        coordinate_accuracy IN ('VERIFIED_TRAILHEAD', 'APPROXIMATE_DISCOVERY')
    ),
    distance_km_min double precision NULL CHECK (distance_km_min IS NULL OR distance_km_min >= 0),
    distance_km_max double precision NULL CHECK (distance_km_max IS NULL OR distance_km_max >= 0),
    elevation_m integer NULL CHECK (elevation_m IS NULL OR elevation_m >= -500),
    difficulty text NOT NULL DEFAULT 'MODERATE' CHECK (
        difficulty IN ('EASY', 'MODERATE', 'HARD', 'EXPERT')
    ),
    typical_duration_hours_min double precision NULL CHECK (typical_duration_hours_min IS NULL OR typical_duration_hours_min >= 0),
    typical_duration_hours_max double precision NULL CHECK (typical_duration_hours_max IS NULL OR typical_duration_hours_max >= 0),
    seasonality text NOT NULL DEFAULT '',
    permit_required boolean NOT NULL DEFAULT false,
    permit_summary text NOT NULL DEFAULT '',
    access_restrictions text NOT NULL DEFAULT '',
    availability_status text NOT NULL DEFAULT 'OPEN' CHECK (
        availability_status IN ('OPEN', 'PERMIT_REQUIRED', 'SEASONAL_RESTRICTED', 'CLOSED', 'RESTRICTED', 'UNAVAILABLE')
    ),
    publication_status text NOT NULL DEFAULT 'DRAFT' CHECK (
        publication_status IN ('DRAFT', 'IN_REVIEW', 'APPROVED', 'PUBLISHED', 'UNPUBLISHED', 'ARCHIVED')
    ),
    source_type text NOT NULL DEFAULT 'CURATED' CHECK (
        source_type IN ('CURATED', 'COMMUNITY_APPROVED')
    ),
    source_references jsonb NOT NULL DEFAULT '[]'::jsonb,
    image_urls jsonb NOT NULL DEFAULT '[]'::jsonb,
    search_tags jsonb NOT NULL DEFAULT '[]'::jsonb,
    gpx_available boolean NOT NULL DEFAULT false,
    gpx_reference text NULL,
    version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
    attribution_user_id uuid NULL,
    verified_at timestamptz NULL,
    created_by uuid NULL,
    updated_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_treks_state_pub_avail
    ON public.treks (state, publication_status, availability_status);

CREATE INDEX IF NOT EXISTS idx_treks_difficulty
    ON public.treks (difficulty);

-- ---------------------------------------------------------------------------
-- 2. Saved Treks & Recently Viewed Discovery State
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_user_saved_treks (
    user_id uuid NOT NULL,
    trek_id uuid NOT NULL REFERENCES public.treks(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, trek_id)
);

CREATE TABLE IF NOT EXISTS public.trek_recently_viewed (
    user_id uuid NOT NULL,
    trek_id uuid NOT NULL REFERENCES public.treks(id) ON DELETE CASCADE,
    viewed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, trek_id)
);

CREATE INDEX IF NOT EXISTS idx_trek_recently_viewed_user
    ON public.trek_recently_viewed (user_id, viewed_at DESC);

-- ---------------------------------------------------------------------------
-- 3. Trek Sessions & GPS Points (Reusing Run Validation & Mutual Exclusion)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    client_session_id uuid NOT NULL,
    trek_id uuid NULL REFERENCES public.treks(id) ON DELETE SET NULL,
    custom_title text NULL,
    personal_notes text NULL,
    activity_source text NOT NULL DEFAULT 'GPS_TREK' CHECK (
        activity_source IN ('GPS_TREK', 'APPLE_HEALTHKIT', 'HEALTH_CONNECT')
    ),
    status text NOT NULL DEFAULT 'ACTIVE' CHECK (
        status IN ('ACTIVE', 'PAUSED', 'COMPLETED', 'ABORTED')
    ),
    validation_status text NOT NULL DEFAULT 'PENDING' CHECK (
        validation_status IN ('PENDING', 'ACCEPTED', 'REJECTED')
    ),
    distance_metres double precision NOT NULL DEFAULT 0 CHECK (distance_metres >= 0),
    elevation_gain_metres double precision NOT NULL DEFAULT 0 CHECK (elevation_gain_metres >= 0),
    elevation_loss_metres double precision NOT NULL DEFAULT 0 CHECK (elevation_loss_metres >= 0),
    duration_seconds integer NOT NULL DEFAULT 0 CHECK (duration_seconds >= 0),
    elapsed_seconds integer NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
    paused_seconds integer NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0),
    started_at timestamptz NOT NULL,
    ended_at timestamptz NULL,
    route_fingerprint text NULL,
    submission_hash text NULL,
    privacy_hide_start_end boolean NOT NULL DEFAULT true,
    visibility text NOT NULL DEFAULT 'PRIVATE' CHECK (
        visibility IN ('PRIVATE', 'FRIENDS', 'TRIBE', 'DISCOVER')
    ),
    shared_story_id uuid NULL,
    rejection_reason text NULL,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_trek_session_user_client UNIQUE (user_id, client_session_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_trek_user_route_fingerprint
    ON public.trek_sessions (user_id, route_fingerprint)
    WHERE status = 'COMPLETED'
      AND validation_status = 'ACCEPTED'
      AND route_fingerprint IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_trek_sessions_user_started
    ON public.trek_sessions (user_id, started_at DESC);

CREATE INDEX IF NOT EXISTS idx_trek_sessions_active
    ON public.trek_sessions (user_id)
    WHERE status IN ('ACTIVE', 'PAUSED');

CREATE TABLE IF NOT EXISTS public.trek_gps_points (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id uuid NOT NULL REFERENCES public.trek_sessions(id) ON DELETE CASCADE,
    sequence_number integer NOT NULL CHECK (sequence_number >= 0),
    segment_index integer NOT NULL DEFAULT 0 CHECK (segment_index >= 0),
    latitude double precision NOT NULL CHECK (latitude >= -90 AND latitude <= 90),
    longitude double precision NOT NULL CHECK (longitude >= -180 AND longitude <= 180),
    accuracy_metres double precision NOT NULL DEFAULT 0 CHECK (accuracy_metres >= 0),
    altitude_metres double precision NULL,
    recorded_at timestamptz NOT NULL,
    is_accepted boolean NOT NULL DEFAULT true,
    rejection_reason text NULL,
    CONSTRAINT uq_trek_gps_point_seq UNIQUE (session_id, sequence_number)
);

CREATE INDEX IF NOT EXISTS idx_trek_gps_points_session
    ON public.trek_gps_points (session_id, sequence_number);

-- ---------------------------------------------------------------------------
-- 4. GPS Pins, Photos & Permission-Based Buddy Tags
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_pins (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id uuid NOT NULL REFERENCES public.trek_sessions(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    client_pin_id uuid NOT NULL,
    title text NULL,
    notes text NULL,
    latitude double precision NOT NULL CHECK (latitude >= -90 AND latitude <= 90),
    longitude double precision NOT NULL CHECK (longitude >= -180 AND longitude <= 180),
    accuracy_metres double precision NULL CHECK (accuracy_metres IS NULL OR accuracy_metres >= 0),
    elevation_metres double precision NULL,
    recorded_at timestamptz NOT NULL,
    privacy text NOT NULL DEFAULT 'PRIVATE' CHECK (
        privacy IN ('PRIVATE', 'BUDDIES', 'PUBLIC_REDACTED')
    ),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_trek_pin_client UNIQUE (session_id, client_pin_id)
);

CREATE INDEX IF NOT EXISTS idx_trek_pins_session
    ON public.trek_pins (session_id, recorded_at ASC);

CREATE TABLE IF NOT EXISTS public.trek_pin_media (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    pin_id uuid NOT NULL REFERENCES public.trek_pins(id) ON DELETE CASCADE,
    session_id uuid NOT NULL REFERENCES public.trek_sessions(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    storage_bucket text NOT NULL DEFAULT 'story-assets',
    object_key text NOT NULL CHECK (btrim(object_key) <> ''),
    mime_type text NOT NULL DEFAULT 'image/jpeg',
    byte_size integer NULL CHECK (byte_size IS NULL OR byte_size >= 0),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_trek_pin_media_pin
    ON public.trek_pin_media (pin_id, created_at ASC);

CREATE TABLE IF NOT EXISTS public.trek_pin_buddies (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    pin_id uuid NOT NULL REFERENCES public.trek_pins(id) ON DELETE CASCADE,
    owner_user_id uuid NOT NULL,
    buddy_user_id uuid NOT NULL,
    consent_status text NOT NULL DEFAULT 'PENDING' CHECK (
        consent_status IN ('PENDING', 'APPROVED', 'DECLINED', 'REMOVED')
    ),
    responded_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_trek_pin_buddy UNIQUE (pin_id, buddy_user_id)
);

-- ---------------------------------------------------------------------------
-- 5. Planned Trek Buddy Invitations (Consuming Agent 3 Accepted Buddies)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_invitations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    trek_id uuid NULL REFERENCES public.treks(id) ON DELETE SET NULL,
    planned_title text NOT NULL CHECK (btrim(planned_title) <> ''),
    inviter_user_id uuid NOT NULL,
    invitee_user_id uuid NOT NULL,
    planned_at timestamptz NULL,
    status text NOT NULL DEFAULT 'PENDING' CHECK (
        status IN ('PENDING', 'ACCEPTED', 'DECLINED', 'CANCELLED')
    ),
    responded_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_trek_invite_no_self CHECK (inviter_user_id <> invitee_user_id)
);

CREATE INDEX IF NOT EXISTS idx_trek_invitations_participants
    ON public.trek_invitations (inviter_user_id, invitee_user_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- 6. Community Trek Route Submissions, Moderation Queue & Content Reports
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_submissions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id uuid NOT NULL REFERENCES public.trek_sessions(id) ON DELETE CASCADE,
    submitter_user_id uuid NOT NULL,
    proposed_name text NOT NULL CHECK (btrim(proposed_name) <> ''),
    state text NOT NULL CHECK (btrim(state) <> ''),
    district text NOT NULL CHECK (btrim(district) <> ''),
    nearest_town text NOT NULL CHECK (btrim(nearest_town) <> ''),
    difficulty text NOT NULL DEFAULT 'MODERATE' CHECK (
        difficulty IN ('EASY', 'MODERATE', 'HARD', 'EXPERT')
    ),
    seasonality text NOT NULL DEFAULT '',
    permit_summary text NOT NULL DEFAULT '',
    privacy_hide_start_end boolean NOT NULL DEFAULT true,
    attribution_consented boolean NOT NULL DEFAULT false,
    duplicate_candidate_trek_id uuid NULL REFERENCES public.treks(id) ON DELETE SET NULL,
    duplicate_score double precision NOT NULL DEFAULT 0,
    status text NOT NULL DEFAULT 'PENDING_REVIEW' CHECK (
        status IN ('PENDING_REVIEW', 'CHANGES_REQUESTED', 'APPROVED', 'REJECTED')
    ),
    reviewer_user_id uuid NULL,
    reviewer_notes text NULL,
    published_trek_id uuid NULL REFERENCES public.treks(id) ON DELETE SET NULL,
    reviewed_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_trek_submission_session UNIQUE (session_id)
);

CREATE TABLE IF NOT EXISTS public.trek_content_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    trek_id uuid NOT NULL REFERENCES public.treks(id) ON DELETE CASCADE,
    reporter_user_id uuid NOT NULL,
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    details text NULL,
    status text NOT NULL DEFAULT 'OPEN' CHECK (
        status IN ('OPEN', 'RESOLVED', 'DISMISSED')
    ),
    resolved_by uuid NULL,
    resolved_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 7. Trek Feature Flags & Immutable Admin Audit Logs
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trek_feature_flags (
    flag_key text PRIMARY KEY,
    enabled boolean NOT NULL,
    description text NOT NULL DEFAULT '',
    updated_by uuid NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.trek_feature_flags (flag_key, enabled, description)
VALUES
    ('trek_enabled', true, 'Enables TREK discovery, recording, pins, and history features'),
    ('trek_community_submissions_enabled', true, 'Allows users to submit recorded treks for Admin moderation'),
    ('trek_offline_packs_advertised', false, 'Must remain false until licensed offline map tiles are approved'),
    ('trek_notifications_enabled', false, 'Keeps new Trek notification campaigns disabled pending founder approval'),
    ('trek_official_rewards_enabled', false, 'Keeps Trek separate from official Run challenge rewards & XP minting')
ON CONFLICT (flag_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.trek_admin_audit_logs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id uuid NOT NULL,
    action text NOT NULL CHECK (btrim(action) <> ''),
    entity_type text NOT NULL CHECK (btrim(entity_type) <> ''),
    entity_id text NOT NULL CHECK (btrim(entity_id) <> ''),
    before_state jsonb NULL,
    after_state jsonb NULL,
    reason text NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_trek_admin_audit_created
    ON public.trek_admin_audit_logs (created_at DESC);
