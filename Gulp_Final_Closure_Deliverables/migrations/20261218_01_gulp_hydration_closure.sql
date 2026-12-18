-- Gulp Hydration Full-Stack Closure (Additive Migration)
-- Creates versioned campaign policies (Maker-Checker), hydration user profiles,
-- idempotent water intake logs (manual & external read-only source provenance),
-- 48-hour task qualification state machine, and settlement audit ledger.
-- Reuses existing wallet ledger (`user_coin_wallets` / `coin_transactions`),
-- `user_vitals` / UCGE adapter, and `stage3_config_audit_log`.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Versioned Gulp Reward & Notification Campaign Configuration (Maker-Checker)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gulp_reward_campaigns (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_code text NOT NULL DEFAULT 'gulp_hydration_v1' CHECK (btrim(campaign_code) <> ''),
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
    feature_enabled boolean NOT NULL DEFAULT true,
    rewards_payout_enabled boolean NOT NULL DEFAULT false,
    curtain_enabled boolean NOT NULL DEFAULT true,
    widget_enabled boolean NOT NULL DEFAULT true,
    engagement_enabled boolean NOT NULL DEFAULT true,
    rollout_percent integer NOT NULL DEFAULT 100 CHECK (rollout_percent >= 0 AND rollout_percent <= 100),
    campaign_cap_silver integer NOT NULL DEFAULT 8000 CHECK (campaign_cap_silver >= 0),
    currency_invariant jsonb NOT NULL DEFAULT '{"gold": 1, "silver": 1000, "inr": 1, "label": "1 Gold = 1,000 Silver = INR 1", "locked": true}'::jsonb,
    tasks_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    notification_config jsonb NOT NULL DEFAULT '{}'::jsonb,
    eligibility_rules jsonb NOT NULL DEFAULT '{}'::jsonb,
    version_lock integer NOT NULL DEFAULT 1 CHECK (version_lock >= 1),
    change_reason text NULL,
    created_by uuid NULL,
    reviewed_by uuid NULL,
    published_by uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz NULL,
    CONSTRAINT uq_gulp_campaign_version UNIQUE (campaign_code, version_number)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_gulp_campaign_one_published
    ON public.gulp_reward_campaigns (campaign_code)
    WHERE status = 'PUBLISHED';

CREATE INDEX IF NOT EXISTS idx_gulp_campaign_lookup
    ON public.gulp_reward_campaigns (campaign_code, status, version_number DESC);

-- Seed baseline v1 PUBLISHED policy (payouts remain gated OFF until explicit governance enablement;
-- `alerts` notification-permission incentive defaults OFF pending Apple/Google compliance approval).
INSERT INTO public.gulp_reward_campaigns (
    campaign_code,
    version_number,
    status,
    feature_enabled,
    rewards_payout_enabled,
    curtain_enabled,
    widget_enabled,
    engagement_enabled,
    rollout_percent,
    campaign_cap_silver,
    tasks_config,
    notification_config,
    eligibility_rules,
    change_reason,
    published_at
)
SELECT
    'gulp_hydration_v1',
    1,
    'PUBLISHED',
    true,
    false,
    true,
    true,
    true,
    100,
    8000,
    '{
        "daily_goal": {
            "title": "Daily hydration goal",
            "enabled": true,
            "denomination": "GOLD",
            "display_amount": 2,
            "silver_amount": 2000,
            "active_hours": 48,
            "max_awards_per_user": 1,
            "platforms": ["ios", "android"],
            "membership_tiers": [],
            "requires_permission_compliance_review": false
        },
        "reminders": {
            "title": "Reminder schedule",
            "enabled": true,
            "denomination": "GOLD",
            "display_amount": 2,
            "silver_amount": 2000,
            "active_hours": 48,
            "max_awards_per_user": 1,
            "platforms": ["ios", "android"],
            "membership_tiers": [],
            "requires_permission_compliance_review": false
        },
        "widget": {
            "title": "Home screen widget",
            "enabled": true,
            "denomination": "GOLD",
            "display_amount": 2,
            "silver_amount": 2000,
            "active_hours": 48,
            "max_awards_per_user": 1,
            "platforms": ["ios", "android"],
            "membership_tiers": [],
            "requires_permission_compliance_review": false
        },
        "alerts": {
            "title": "Push notifications",
            "enabled": false,
            "denomination": "GOLD",
            "display_amount": 2,
            "silver_amount": 2000,
            "active_hours": 48,
            "max_awards_per_user": 1,
            "platforms": ["ios", "android"],
            "membership_tiers": [],
            "requires_permission_compliance_review": true,
            "compliance_note": "Disabled by default pending Apple App Store & Google Play permission-incentive review. Compliant alternative: reward sustained hydration logging consistency rather than OS push permission grant."
        }
    }'::jsonb,
    '{
        "allowed_intervals": [0, 30, 60, 90, 120],
        "default_interval_minutes": 60,
        "allowed_window_start": "06:00",
        "allowed_window_end": "23:00",
        "default_window_start": "08:00",
        "default_window_end": "21:00",
        "priority": "NORMAL",
        "daily_cap": 16,
        "min_gap_minutes": 30,
        "title_template": "Time for a sip?",
        "body_template": "Open Gulp to log water or dismiss.",
        "cta_label": "Log water",
        "cta_destination": "healthtribe://hydration",
        "respect_user_override": true
    }'::jsonb,
    '{
        "valid_from": null,
        "valid_until": null,
        "membership_required": false,
        "allowed_platforms": ["ios", "android"],
        "min_app_version": "1.0.0"
    }'::jsonb,
    'Baseline Gulp campaign v1 seeded with payout feature-gate OFF',
    now()
WHERE NOT EXISTS (
    SELECT 1 FROM public.gulp_reward_campaigns WHERE campaign_code = 'gulp_hydration_v1'
);

-- ---------------------------------------------------------------------------
-- 2. Account-Scoped Hydration Profiles, Goal, Reminders, Alerts & Widget State
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gulp_hydration_profiles (
    user_id uuid PRIMARY KEY,
    daily_goal_ml integer NULL CHECK (daily_goal_ml IS NULL OR (daily_goal_ml >= 250 AND daily_goal_ml <= 6000)),
    is_custom_goal boolean NOT NULL DEFAULT false,
    clinician_restricted boolean NOT NULL DEFAULT false,
    clinician_max_ml integer NULL CHECK (clinician_max_ml IS NULL OR (clinician_max_ml >= 250 AND clinician_max_ml <= 6000)),
    curtain_seen_count integer NOT NULL DEFAULT 0 CHECK (curtain_seen_count >= 0),
    curtain_dismissed_at timestamptz NULL,
    reminders_enabled boolean NOT NULL DEFAULT false,
    reminder_interval_minutes integer NOT NULL DEFAULT 0 CHECK (reminder_interval_minutes IN (0, 30, 60, 90, 120)),
    window_start_hhmm text NOT NULL DEFAULT '08:00',
    window_end_hhmm text NOT NULL DEFAULT '21:00',
    alerts_enabled boolean NOT NULL DEFAULT false,
    os_notification_permission text NOT NULL DEFAULT 'not_requested' CHECK (
        os_notification_permission IN ('not_requested', 'granted', 'denied', 'permanently_denied', 'unavailable')
    ),
    widget_disabled_by_user boolean NOT NULL DEFAULT false,
    widget_preferred_size text NOT NULL DEFAULT 'small' CHECK (widget_preferred_size IN ('small', 'medium')),
    widget_verification_status text NOT NULL DEFAULT 'NOT_CONFIGURED' CHECK (
        widget_verification_status IN ('NOT_CONFIGURED', 'PENDING_VERIFICATION', 'VERIFIED', 'NOT_DETECTED', 'UNAVAILABLE', 'DISABLED')
    ),
    widget_verified_platform text NULL,
    widget_last_checked_at timestamptz NULL,
    timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    engagement_opened_at timestamptz NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 3. Idempotent Water Intake Logs (Manual vs External Read-Only Health Sync)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gulp_water_logs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    client_entry_id text NOT NULL CHECK (btrim(client_entry_id) <> ''),
    amount_ml integer NOT NULL CHECK (amount_ml > 0 AND amount_ml <= 4000),
    recorded_at timestamptz NOT NULL,
    local_date_key date NOT NULL,
    timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    source_type text NOT NULL DEFAULT 'manual' CHECK (
        source_type IN ('manual', 'widget', 'offline_sync', 'apple_health', 'healthkit', 'health_connect')
    ),
    source_name text NULL,
    source_record_id text NULL,
    is_read_only boolean NOT NULL DEFAULT false,
    is_deleted boolean NOT NULL DEFAULT false,
    vital_id uuid NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_gulp_water_logs_client_entry UNIQUE (user_id, client_entry_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_gulp_water_logs_external_source
    ON public.gulp_water_logs (user_id, source_type, source_record_id)
    WHERE source_record_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_gulp_water_logs_user_day
    ON public.gulp_water_logs (user_id, local_date_key DESC, recorded_at DESC)
    WHERE is_deleted = false;

-- ---------------------------------------------------------------------------
-- 4. Independent 48-Hour Qualification State Machine & Settlement Ledger
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gulp_task_qualifications (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    task_code text NOT NULL CHECK (task_code IN ('daily_goal', 'reminders', 'widget', 'alerts')),
    campaign_id uuid NOT NULL REFERENCES public.gulp_reward_campaigns(id),
    pinned_policy_version integer NOT NULL CHECK (pinned_policy_version >= 1),
    pinned_denomination text NOT NULL CHECK (pinned_denomination IN ('GOLD', 'SILVER')),
    pinned_display_amount integer NOT NULL CHECK (pinned_display_amount >= 0),
    pinned_reward_silver integer NOT NULL CHECK (pinned_reward_silver >= 0),
    pinned_active_hours integer NOT NULL CHECK (pinned_active_hours >= 0),
    status text NOT NULL DEFAULT 'NOT_CONFIGURED' CHECK (
        status IN (
            'NOT_CONFIGURED',
            'ACTIVE',
            'PENDING_VERIFICATION',
            'EARNED',
            'INTERRUPTED',
            'INELIGIBLE',
            'EXPIRED',
            'CAMPAIGN_DISABLED'
        )
    ),
    activated_at timestamptz NULL,
    qualification_due_at timestamptz NULL,
    last_verified_at timestamptz NULL,
    earned_at timestamptz NULL,
    interrupted_at timestamptz NULL,
    interruption_reason text NULL,
    settlement_status text NOT NULL DEFAULT 'NONE' CHECK (
        settlement_status IN ('NONE', 'SIMULATED_ONLY', 'PENDING_GOVERNANCE', 'PENDING_RETRY', 'CREDITED', 'FAILED')
    ),
    settlement_idempotency_key text NULL,
    wallet_transaction_id uuid NULL,
    settlement_error text NULL,
    award_count integer NOT NULL DEFAULT 0 CHECK (award_count >= 0),
    config_fingerprint text NULL,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_gulp_task_user UNIQUE (user_id, task_code)
);

CREATE INDEX IF NOT EXISTS idx_gulp_task_status
    ON public.gulp_task_qualifications (status, qualification_due_at)
    WHERE status IN ('ACTIVE', 'PENDING_VERIFICATION');

CREATE TABLE IF NOT EXISTS public.gulp_reward_settlements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    qualification_id uuid NOT NULL REFERENCES public.gulp_task_qualifications(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    task_code text NOT NULL,
    idempotency_key text NOT NULL UNIQUE,
    silver_amount integer NOT NULL CHECK (silver_amount >= 0),
    denomination text NOT NULL CHECK (denomination IN ('GOLD', 'SILVER')),
    display_amount integer NOT NULL CHECK (display_amount >= 0),
    policy_version integer NOT NULL CHECK (policy_version >= 1),
    mode text NOT NULL CHECK (mode IN ('LIVE_LEDGER', 'SIMULATED_QA', 'DEFERRED_GOVERNANCE')),
    status text NOT NULL CHECK (status IN ('CREDITED', 'SIMULATED', 'FAILED', 'RETRY_PENDING')),
    wallet_transaction_id uuid NULL,
    error_message text NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_gulp_settlements_user
    ON public.gulp_reward_settlements (user_id, created_at DESC);
