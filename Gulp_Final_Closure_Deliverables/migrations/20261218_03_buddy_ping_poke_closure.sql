-- Buddy, Ping & Poke Full-Stack Closure (Additive Migration)
-- Reuses canonical public.profiles, public.buddies, public.ap_notifications,
-- public.user_blocks (created if staged moderation v5 not yet applied), and
-- Stage 3 Maker-Checker governance (`stage3_config_audit_log`).

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 0. Ensure moderation block/mute tables exist cleanly if v5 not applied
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_blocks (
    blocker_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    blocked_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT user_blocks_no_self CHECK (blocker_user_id <> blocked_user_id),
    PRIMARY KEY (blocker_user_id, blocked_user_id)
);

CREATE TABLE IF NOT EXISTS public.user_mutes (
    muter_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    muted_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT user_mutes_no_self CHECK (muter_user_id <> muted_user_id),
    PRIMARY KEY (muter_user_id, muted_user_id)
);

-- ---------------------------------------------------------------------------
-- 1. Extend existing public.buddies without breaking /api/challenges-v2/buddy
-- ---------------------------------------------------------------------------
ALTER TABLE public.buddies
    ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now(),
    ADD COLUMN IF NOT EXISTS responded_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS responded_by uuid NULL,
    ADD COLUMN IF NOT EXISTS expires_at timestamptz NULL,
    ADD COLUMN IF NOT EXISTS request_note text NULL,
    ADD COLUMN IF NOT EXISTS idempotency_key text NULL;

ALTER TABLE public.buddies DROP CONSTRAINT IF EXISTS buddies_status_check;
ALTER TABLE public.buddies
    ADD CONSTRAINT buddies_status_check CHECK (
        status IN ('PENDING', 'ACCEPTED', 'DECLINED', 'REMOVED', 'CANCELLED', 'EXPIRED', 'BLOCKED')
    );

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'buddies_no_self' AND conrelid = 'public.buddies'::regclass
    ) THEN
        ALTER TABLE public.buddies
            ADD CONSTRAINT buddies_no_self CHECK (user_id <> buddy_id);
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_buddies_active_unordered_pair
    ON public.buddies (LEAST(user_id, buddy_id), GREATEST(user_id, buddy_id))
    WHERE status IN ('PENDING', 'ACCEPTED');

CREATE UNIQUE INDEX IF NOT EXISTS uq_buddies_idempotency
    ON public.buddies (user_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_buddies_expires_at
    ON public.buddies (expires_at)
    WHERE status = 'PENDING' AND expires_at IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2. Granular Per-Buddy Consent Preferences (Fail-closed by default)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buddy_consent_preferences (
    owner_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    buddy_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    allow_activity_invitations boolean NOT NULL DEFAULT true,
    allow_habit_nudges boolean NOT NULL DEFAULT false,
    shared_habit_scopes jsonb NOT NULL DEFAULT '[]'::jsonb,
    allow_memory_tagging boolean NOT NULL DEFAULT false,
    allow_challenge_visibility boolean NOT NULL DEFAULT false,
    mute_pokes_until timestamptz NULL,
    muted_pokes_permanently boolean NOT NULL DEFAULT false,
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT buddy_consent_no_self CHECK (owner_user_id <> buddy_user_id),
    PRIMARY KEY (owner_user_id, buddy_user_id)
);

CREATE INDEX IF NOT EXISTS idx_buddy_consent_buddy
    ON public.buddy_consent_preferences (buddy_user_id, owner_user_id);

CREATE TABLE IF NOT EXISTS public.buddy_habit_sharing_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    requester_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    target_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    requested_habits jsonb NOT NULL DEFAULT '[]'::jsonb,
    status text NOT NULL DEFAULT 'PENDING' CHECK (
        status IN ('PENDING', 'ACCEPTED', 'DECLINED', 'CANCELLED', 'EXPIRED')
    ),
    responded_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT sharing_request_no_self CHECK (requester_user_id <> target_user_id)
);

CREATE INDEX IF NOT EXISTS idx_buddy_sharing_requests_target
    ON public.buddy_habit_sharing_requests (target_user_id, status, created_at DESC);

-- ---------------------------------------------------------------------------
-- 3. Unified Ping & Trek Activity Invitations Engine
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ping_invitations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sender_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    recipient_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    category_code text NOT NULL CHECK (btrim(category_code) <> ''),
    title text NOT NULL CHECK (btrim(title) <> ''),
    contextual_note text NULL,
    location_hint text NULL,
    schedule_mode text NOT NULL DEFAULT 'flexible' CHECK (
        schedule_mode IN ('now', 'scheduled', 'flexible')
    ),
    proposed_at timestamptz NULL,
    reschedule_proposed_at timestamptz NULL,
    reschedule_note text NULL,
    trek_catalogue_id text NULL,
    trek_session_or_plan_id text NULL,
    status text NOT NULL DEFAULT 'SENT' CHECK (
        status IN (
            'DRAFT',
            'SENT',
            'ACCEPTED',
            'DECLINED',
            'RESCHEDULE_REQUESTED',
            'CANCELLED',
            'EXPIRED',
            'COMPLETED'
        )
    ),
    idempotency_key text NULL,
    expires_at timestamptz NULL,
    responded_at timestamptz NULL,
    accepted_at timestamptz NULL,
    completed_at timestamptz NULL,
    cancelled_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ping_invitations_no_self CHECK (sender_user_id <> recipient_user_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ping_invitations_idempotency
    ON public.ping_invitations (sender_user_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_ping_invitations_recipient
    ON public.ping_invitations (recipient_user_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ping_invitations_sender
    ON public.ping_invitations (sender_user_id, status, created_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Poke — Consent-Based Habit Accountability Nudges
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.poke_nudges (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sender_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    recipient_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    habit_code text NOT NULL CHECK (
        habit_code IN (
            'steps',
            'hydration',
            'meal_tracking',
            'exercise',
            'meditation',
            'yoga',
            'challenge'
        )
    ),
    template_code text NOT NULL CHECK (btrim(template_code) <> ''),
    character_asset text NOT NULL DEFAULT 'assets/images/buddy_hero_character.png',
    short_note text NULL,
    habit_status_snapshot text NOT NULL CHECK (
        habit_status_snapshot IN (
            'on_track',
            'may_need_nudge',
            'data_unavailable',
            'sync_pending',
            'private',
            'not_participating'
        )
    ),
    status text NOT NULL DEFAULT 'SENT' CHECK (
        status IN ('SENT', 'ACKNOWLEDGED', 'SNOOZED', 'MUTED')
    ),
    acknowledgment_type text NULL CHECK (
        acknowledgment_type IS NULL OR
        acknowledgment_type IN ('thanks', 'not_today', 'opened_tracker', 'muted')
    ),
    idempotency_key text NULL,
    snooze_until timestamptz NULL,
    acknowledged_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT poke_nudges_no_self CHECK (sender_user_id <> recipient_user_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_poke_nudges_idempotency
    ON public.poke_nudges (sender_user_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_poke_nudges_recipient
    ON public.poke_nudges (recipient_user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_poke_nudges_sender_cooldown
    ON public.poke_nudges (sender_user_id, recipient_user_id, habit_code, created_at DESC);

-- ---------------------------------------------------------------------------
-- 5. Moderation Reports & Social Audit Trail
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buddy_moderation_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    reported_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    context_type text NOT NULL CHECK (
        context_type IN ('buddy_request', 'ping', 'poke', 'search', 'profile')
    ),
    context_id text NULL,
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    status text NOT NULL DEFAULT 'OPEN' CHECK (
        status IN ('OPEN', 'UNDER_REVIEW', 'RESOLVED', 'DISMISSED')
    ),
    resolution_note text NULL,
    reviewed_by uuid NULL,
    reviewed_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT buddy_report_no_self CHECK (reporter_user_id <> reported_user_id)
);

CREATE TABLE IF NOT EXISTS public.buddy_social_audit_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id uuid NOT NULL,
    target_user_id uuid NULL,
    event_type text NOT NULL CHECK (btrim(event_type) <> ''),
    entity_type text NOT NULL CHECK (btrim(entity_type) <> ''),
    entity_id text NULL,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_buddy_social_audit_created
    ON public.buddy_social_audit_events (created_at DESC, event_type);

-- ---------------------------------------------------------------------------
-- 6. Versioned Stage 3 Maker-Checker Policies for Buddy, Ping & Poke
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buddy_ping_poke_policies (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_code text NOT NULL DEFAULT 'buddy_ping_poke_v1' CHECK (btrim(policy_code) <> ''),
    version_number integer NOT NULL CHECK (version_number >= 1),
    status text NOT NULL DEFAULT 'DRAFT' CHECK (
        status IN (
            'DRAFT',
            'IN_REVIEW',
            'APPROVED',
            'PUBLISHED',
            'SUPERSEDED',
            'ROLLED_BACK',
            'ARCHIVED'
        )
    ),
    buddy_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    ping_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    poke_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    notification_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    feature_flags jsonb NOT NULL DEFAULT '{}'::jsonb,
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    change_reason text NULL,
    created_by uuid NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_buddy_pp_policy_version UNIQUE (policy_code, version_number)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_buddy_pp_one_published
    ON public.buddy_ping_poke_policies (policy_code)
    WHERE status = 'PUBLISHED';

INSERT INTO public.buddy_ping_poke_policies (
    policy_code,
    version_number,
    status,
    buddy_config,
    ping_config,
    poke_config,
    notification_config,
    feature_flags,
    change_reason,
    published_at
)
SELECT
    'buddy_ping_poke_v1',
    1,
    'PUBLISHED',
    '{
        "buddy_enabled": true,
        "search_enabled": true,
        "max_pending_outgoing": 20,
        "max_requests_per_day": 15,
        "request_expiry_hours": 168,
        "search_rate_limit_per_minute": 30,
        "abuse_auto_flag_reports": 3
    }'::jsonb,
    '{
        "ping_enabled": true,
        "invitation_expiry_hours": 48,
        "max_pings_sent_per_day": 12,
        "max_pings_to_same_buddy_per_day": 4,
        "schedule_options": ["now", "scheduled", "flexible"],
        "response_options": ["accept", "decline", "reschedule"],
        "categories": [
            {"code": "walk", "title": "Let''s go for a walk", "description": "Easy walk together", "character_asset": "assets/images/Walking 10k.svg", "deep_link": "healthtribe://running"},
            {"code": "run", "title": "Let''s go for a run", "description": "Side-by-side outdoor run", "character_asset": "assets/images/run_your_way_mascot.png", "deep_link": "healthtribe://running"},
            {"code": "trek", "title": "Let''s go for a trek", "description": "Plan a trail outing", "character_asset": "assets/images/buddy_hero_character.png", "deep_link": "healthtribe://trek"},
            {"code": "yoga", "title": "Let''s do yoga", "description": "Mindful movement session", "character_asset": "assets/images/yogaharmonizer_group_icon.svg", "deep_link": "healthtribe://wellness"},
            {"code": "workout", "title": "Let''s work out", "description": "Quick strength or cardio plan", "character_asset": "assets/images/Workout_Character.svg", "deep_link": "healthtribe://workout"},
            {"code": "coffee", "title": "Go for coffee", "description": "Low-key social meetup", "character_asset": "assets/images/Relation_Character.svg", "deep_link": "healthtribe://ping"},
            {"code": "hangout", "title": "Let''s go out together", "description": "Spend time outdoors or offline", "character_asset": "assets/images/buddy_hero_character.png", "deep_link": "healthtribe://ping"},
            {"code": "catch_up", "title": "Let''s catch up", "description": "Quick friendly check-in", "character_asset": "assets/images/Relation_Character.svg", "deep_link": "healthtribe://ping"}
        ]
    }'::jsonb,
    '{
        "poke_enabled": true,
        "require_mutual_habit_consent": true,
        "max_pokes_sent_per_day": 6,
        "max_pokes_received_per_day": 6,
        "per_buddy_cooldown_minutes": 240,
        "data_freshness_max_hours": 18,
        "default_snooze_hours": 24,
        "habits": [
            {"code": "steps", "label": "Walking & steps", "min_daily_steps_threshold": 4000, "deep_link": "healthtribe://challenges", "character_asset": "assets/images/Walking 10k.svg"},
            {"code": "hydration", "label": "Hydration habit", "min_daily_ml_ratio": 0.45, "deep_link": "healthtribe://gulp", "character_asset": "assets/images/gulp/gulp_droplet_icon.svg"},
            {"code": "meal_tracking", "label": "Meal tracking", "min_daily_meals": 1, "deep_link": "healthtribe://nutrition", "character_asset": "assets/images/Lunch.svg"},
            {"code": "exercise", "label": "Exercise & workouts", "max_inactive_days": 2, "deep_link": "healthtribe://workout", "character_asset": "assets/images/Workout_Character.svg"},
            {"code": "meditation", "label": "Meditation & mindfulness", "max_inactive_days": 2, "deep_link": "healthtribe://wellness", "character_asset": "assets/images/Mindfull _Character.svg"},
            {"code": "yoga", "label": "Yoga", "max_inactive_days": 2, "deep_link": "healthtribe://wellness", "character_asset": "assets/images/yogaharmonizer_group_icon.svg"},
            {"code": "challenge", "label": "Challenge check-in", "max_inactive_days": 1, "deep_link": "healthtribe://challenges", "character_asset": "assets/images/New_Buddy.svg"}
        ],
        "templates": [
            {"code": "you_got_this", "label": "You''ve got this!", "message": "Just a cheerful little wave from your Health Tribe buddy — you''ve got this!", "character_asset": "assets/images/buddy_hero_character.png"},
            {"code": "lets_get_moving", "label": "Let''s get moving", "message": "Small steps count today — want to take a few minutes for your habit?", "character_asset": "assets/images/Walking 10k.svg"},
            {"code": "hydration_cheer", "label": "Sip check", "message": "Quick gentle cheer for your daily habit consistency!", "character_asset": "assets/images/gulp/gulp_droplet_icon.svg"}
        ]
    }'::jsonb,
    '{
        "os_notifications_enabled": false,
        "privacy_preserving_lockscreen": true,
        "quiet_hours_start": "22:00",
        "quiet_hours_end": "07:00",
        "ping_priority": "high",
        "poke_priority": "default",
        "dedupe_window_seconds": 300,
        "global_daily_social_push_cap": 10,
        "templates": {
            "buddy_request": {"title": "New buddy request", "body": "Someone in Health Tribe would like to connect."},
            "buddy_accepted": {"title": "Buddy connected", "body": "Your buddy request was accepted."},
            "ping_received": {"title": "New activity Ping", "body": "A buddy sent you an activity invitation."},
            "ping_response": {"title": "Ping update", "body": "Your buddy responded to your invitation."},
            "poke_received": {"title": "Friendly Buddy Poke", "body": "A buddy sent you an encouraging nudge."}
        }
    }'::jsonb,
    '{
        "buddy_enabled": true,
        "ping_enabled": true,
        "poke_enabled": true,
        "trek_ping_contract_enabled": true,
        "rewards_enabled": false
    }'::jsonb,
    'Seeded v1 baseline Buddy, Ping & Poke configuration (zero social rewards; OS push gated pending approval)',
    now()
WHERE NOT EXISTS (
    SELECT 1 FROM public.buddy_ping_poke_policies WHERE policy_code = 'buddy_ping_poke_v1'
);
