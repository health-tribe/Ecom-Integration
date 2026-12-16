BEGIN;

-- =========================================================
-- 1. NEW TABLE: challenge_categories
-- =========================================================

CREATE TABLE public.challenge_categories (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE
        CHECK (code ~ '^[A-Z][A-Z0-9_]*$'),
    name text NOT NULL UNIQUE,
    description text,
    icon_url text,
    is_active boolean NOT NULL DEFAULT true,
    sort_order integer NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now()
);


-- =========================================================
-- 2. EXISTING TABLE: challenge_templates
-- =========================================================

ALTER TABLE public.challenge_templates
    ADD COLUMN category_id uuid
        REFERENCES public.challenge_categories(id),

    ADD COLUMN challenge_code text UNIQUE,

    ADD COLUMN duration_days integer
        CHECK (duration_days BETWEEN 1 AND 365),

    ADD COLUMN completion_mode text NOT NULL DEFAULT 'STREAK'
        CHECK (completion_mode IN ('STREAK', 'TOTAL_DAYS')),

    ADD COLUMN rules jsonb NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(rules) = 'object'),

    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();


-- =========================================================
-- 3. EXISTING TABLE: challenges
-- =========================================================

ALTER TABLE public.challenges
    ADD COLUMN challenge_kind text NOT NULL DEFAULT 'SOCIAL'
        CHECK (challenge_kind IN ('SOCIAL', 'OFFICIAL')),

    ADD COLUMN enrollment_start_at timestamptz,
    ADD COLUMN enrollment_end_at timestamptz,
    ADD COLUMN start_at timestamptz,
    ADD COLUMN end_at timestamptz,
    ADD COLUMN published_at timestamptz,

    ADD COLUMN timezone text NOT NULL DEFAULT 'Asia/Kolkata',
    ADD COLUMN is_reward_enabled boolean NOT NULL DEFAULT false,

    ADD COLUMN duration_days integer
        CHECK (duration_days BETWEEN 1 AND 365),

    ADD COLUMN completion_mode text
        CHECK (completion_mode IN ('STREAK', 'TOTAL_DAYS')),

    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),

    ADD CONSTRAINT challenge_window_check CHECK (
        (start_at IS NULL OR end_at IS NULL OR start_at < end_at)
        AND
        (
            enrollment_start_at IS NULL
            OR enrollment_end_at IS NULL
            OR enrollment_start_at < enrollment_end_at
        )
        AND
        (
            enrollment_end_at IS NULL
            OR end_at IS NULL
            OR enrollment_end_at <= end_at
        )
    ),

    ADD CONSTRAINT social_not_rewarded_check CHECK (
        challenge_kind <> 'SOCIAL'
        OR (published_at IS NULL AND NOT is_reward_enabled)
    ),

    ADD CONSTRAINT official_publication_state_check CHECK (
        challenge_kind <> 'OFFICIAL'
        OR (published_at IS NULL AND NOT is_reward_enabled)
        OR (published_at IS NOT NULL AND is_reward_enabled)
    );


-- =========================================================
-- 4. EXISTING TABLE: challenge_participants
-- =========================================================

ALTER TABLE public.challenge_participants
    ADD COLUMN started_at timestamptz,
    ADD COLUMN ends_at timestamptz,
    ADD COLUMN last_activity_date date,
    ADD COLUMN completed_at timestamptz,

    ADD COLUMN current_streak integer NOT NULL DEFAULT 0
        CHECK (current_streak >= 0),

    ADD COLUMN longest_streak integer NOT NULL DEFAULT 0
        CHECK (longest_streak >= 0),

    ADD CONSTRAINT participant_challenge_pair
        UNIQUE (id, challenge_id);


-- =========================================================
-- 5. NEW TABLE: challenge_activities
-- Template row: challenge_id NULL
-- Published campaign row: challenge_id populated
-- =========================================================

CREATE TABLE public.challenge_activities (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    template_id uuid NOT NULL
        REFERENCES public.challenge_templates(id),

    challenge_id uuid
        REFERENCES public.challenges(id),

    activity_code text NOT NULL,
    activity_name text NOT NULL,
    description text,

    source_type text NOT NULL
        CHECK (
            source_type IN (
                'NUTRITION_DIARY',
                'STORY',
                'USER_VITAL',
                'MANUAL',
                'EXTERNAL'
            )
        ),

    source_filter jsonb NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(source_filter) = 'object'),

    target_value numeric(14, 2) NOT NULL DEFAULT 1
        CHECK (target_value > 0),

    target_unit text NOT NULL DEFAULT 'count',

    aggregation text NOT NULL DEFAULT 'COUNT'
        CHECK (aggregation IN ('COUNT', 'SUM', 'MAX')),

    is_required boolean NOT NULL DEFAULT true,
    is_active boolean NOT NULL DEFAULT true,
    sort_order integer NOT NULL DEFAULT 0,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    UNIQUE (id, challenge_id)
);

CREATE UNIQUE INDEX uq_challenge_activity_template_code
    ON public.challenge_activities(template_id, activity_code)
    WHERE challenge_id IS NULL;

CREATE UNIQUE INDEX uq_challenge_activity_campaign_code
    ON public.challenge_activities(challenge_id, activity_code)
    WHERE challenge_id IS NOT NULL;


-- =========================================================
-- 6. NEW TABLE: challenge_rewards
-- =========================================================

CREATE TABLE public.challenge_rewards (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    template_id uuid NOT NULL
        REFERENCES public.challenge_templates(id),

    challenge_id uuid
        REFERENCES public.challenges(id),

    activity_id uuid
        REFERENCES public.challenge_activities(id),

    reward_code text NOT NULL,
    reward_name text NOT NULL,

    trigger_type text NOT NULL
        CHECK (
            trigger_type IN (
                'DAILY_COMPLETION',
                'CONSECUTIVE_DAYS',
                'TOTAL_COMPLETED_DAYS',
                'ACTIVITY_COMPLETION'
            )
        ),

    trigger_value integer NOT NULL DEFAULT 0
        CHECK (trigger_value >= 0),

    coins bigint NOT NULL
        CHECK (coins > 0),

    is_active boolean NOT NULL DEFAULT true,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    UNIQUE (id, challenge_id),

    CHECK (
        trigger_type NOT IN (
            'CONSECUTIVE_DAYS',
            'TOTAL_COMPLETED_DAYS'
        )
        OR trigger_value > 0
    ),

    CHECK (
        trigger_type <> 'ACTIVITY_COMPLETION'
        OR activity_id IS NOT NULL
    )
);

CREATE UNIQUE INDEX uq_challenge_reward_template_code
    ON public.challenge_rewards(template_id, reward_code)
    WHERE challenge_id IS NULL;

CREATE UNIQUE INDEX uq_challenge_reward_campaign_code
    ON public.challenge_rewards(challenge_id, reward_code)
    WHERE challenge_id IS NOT NULL;


-- =========================================================
-- 7. NEW TABLE: challenge_activity_logs
-- =========================================================

CREATE TABLE public.challenge_activity_logs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    challenge_id uuid NOT NULL,
    participant_id uuid NOT NULL,
    activity_id uuid NOT NULL,

    activity_date date NOT NULL,
    event_at timestamptz NOT NULL,

    completed_value numeric(14, 2) NOT NULL
        CHECK (completed_value > 0),

    source_type text NOT NULL,
    source_reference_id text NOT NULL,

    status text NOT NULL DEFAULT 'COMPLETED'
        CHECK (status IN ('COMPLETED', 'REVOKED')),

    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    FOREIGN KEY (participant_id, challenge_id)
        REFERENCES public.challenge_participants(id, challenge_id),

    FOREIGN KEY (activity_id, challenge_id)
        REFERENCES public.challenge_activities(id, challenge_id),

    UNIQUE (
        participant_id,
        activity_id,
        source_type,
        source_reference_id
    )
);

CREATE INDEX idx_challenge_logs_day
    ON public.challenge_activity_logs(
        participant_id,
        activity_date,
        activity_id,
        status
    );


-- =========================================================
-- 8. NEW TABLE: challenge_daily_progress
-- =========================================================

CREATE TABLE public.challenge_daily_progress (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    challenge_id uuid NOT NULL,
    participant_id uuid NOT NULL,
    activity_date date NOT NULL,

    completed_activities integer NOT NULL
        CHECK (completed_activities >= 0),

    required_activities integer NOT NULL
        CHECK (required_activities > 0),

    is_completed boolean NOT NULL,

    current_streak integer NOT NULL
        CHECK (current_streak >= 0),

    longest_streak integer NOT NULL
        CHECK (longest_streak >= 0),

    completed_at timestamptz,
    updated_at timestamptz NOT NULL DEFAULT now(),

    FOREIGN KEY (participant_id, challenge_id)
        REFERENCES public.challenge_participants(id, challenge_id),

    UNIQUE (participant_id, activity_date)
);


-- =========================================================
-- 9. NEW TABLE: user_coin_wallets
-- =========================================================

CREATE TABLE public.user_coin_wallets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL UNIQUE,

    balance bigint NOT NULL DEFAULT 0,

    total_earned bigint NOT NULL DEFAULT 0
        CHECK (total_earned >= 0),

    total_spent bigint NOT NULL DEFAULT 0
        CHECK (total_spent >= 0),

    total_reversed bigint NOT NULL DEFAULT 0
        CHECK (total_reversed >= 0),

    adjustment_net bigint NOT NULL DEFAULT 0,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    UNIQUE (id, user_id),

    CHECK (
        balance =
        total_earned
        - total_spent
        - total_reversed
        + adjustment_net
    )
);


-- =========================================================
-- 10. NEW TABLE: coin_transactions
-- =========================================================

CREATE TABLE public.coin_transactions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    wallet_id uuid NOT NULL,
    user_id uuid NOT NULL,

    challenge_id uuid
        REFERENCES public.challenges(id),

    transaction_type text NOT NULL
        CHECK (
            transaction_type IN (
                'CREDIT',
                'DEBIT',
                'REVERSAL',
                'ADJUSTMENT'
            )
        ),

    source_type text NOT NULL,
    source_reference_id text NOT NULL,

    delta bigint NOT NULL
        CHECK (delta <> 0),

    balance_after bigint NOT NULL,

    idempotency_key text NOT NULL UNIQUE,

    reversed_transaction_id uuid UNIQUE
        REFERENCES public.coin_transactions(id),

    description text,
    created_at timestamptz NOT NULL DEFAULT now(),

    FOREIGN KEY (wallet_id, user_id)
        REFERENCES public.user_coin_wallets(id, user_id),

    CHECK (
        (
            transaction_type = 'CREDIT'
            AND delta > 0
            AND reversed_transaction_id IS NULL
        )
        OR
        (
            transaction_type = 'DEBIT'
            AND delta < 0
            AND reversed_transaction_id IS NULL
        )
        OR
        (
            transaction_type = 'REVERSAL'
            AND delta < 0
            AND reversed_transaction_id IS NOT NULL
        )
        OR
        (
            transaction_type = 'ADJUSTMENT'
            AND reversed_transaction_id IS NULL
        )
    )
);

CREATE INDEX idx_coin_tx_user_created
    ON public.coin_transactions(user_id, created_at DESC, id DESC);


-- =========================================================
-- 11. NEW TABLE: challenge_reward_claims
-- =========================================================

CREATE TABLE public.challenge_reward_claims (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    challenge_id uuid NOT NULL,
    participant_id uuid NOT NULL,
    reward_id uuid NOT NULL,

    claim_key text NOT NULL,
    earning_date date NOT NULL,

    coins_awarded bigint NOT NULL
        CHECK (coins_awarded > 0),

    status text NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'ACTIVE', 'REVERSED')),

    cycle integer NOT NULL DEFAULT 0
        CHECK (cycle >= 0),

    credit_transaction_id uuid
        REFERENCES public.coin_transactions(id),

    reversal_transaction_id uuid
        REFERENCES public.coin_transactions(id),

    earned_at timestamptz,
    updated_at timestamptz NOT NULL DEFAULT now(),

    FOREIGN KEY (participant_id, challenge_id)
        REFERENCES public.challenge_participants(id, challenge_id),

    FOREIGN KEY (reward_id, challenge_id)
        REFERENCES public.challenge_rewards(id, challenge_id),

    UNIQUE (participant_id, reward_id, claim_key)
);


-- =========================================================
-- 12. NEW TABLE: challenge_recalc_queue
-- =========================================================

CREATE TABLE public.challenge_recalc_queue (
    participant_id uuid PRIMARY KEY
        REFERENCES public.challenge_participants(id),

    requested_at timestamptz NOT NULL DEFAULT now(),
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    attempts integer NOT NULL DEFAULT 0,
    last_error text
);

COMMIT;