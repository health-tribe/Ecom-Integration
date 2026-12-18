-- 20261218_09_club_ecosystem_admin_config.sql
-- Additive, idempotent schema for Admin-driven Health Tribe Club tiers,
-- qualification rule builder tasks, remote visual assets & themes, and versioned snapshots.
-- Preserves all historical silver_club_memberships, wallets, and coin_transactions.

BEGIN;

CREATE TABLE IF NOT EXISTS public.club_membership_tiers (
    tier_code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    subtitle TEXT NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    tier_type TEXT NOT NULL DEFAULT 'FREE'
        CHECK (tier_type IN ('FREE', 'EARNED', 'PAID', 'INVITATION')),
    display_order INTEGER NOT NULL DEFAULT 1,
    billing_period TEXT NOT NULL DEFAULT 'monthly',
    duration_days INTEGER NOT NULL DEFAULT 30 CHECK (duration_days >= 1),
    price_paise BIGINT NOT NULL DEFAULT 0 CHECK (price_paise >= 0),
    grace_period_days INTEGER NOT NULL DEFAULT 7 CHECK (grace_period_days >= 0),
    auto_renew_allowed BOOLEAN NOT NULL DEFAULT false,
    entitlements_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    upgrade_rules_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    visual_theme_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    effective_from TIMESTAMPTZ,
    effective_until TIMESTAMPTZ,
    status TEXT NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('DRAFT', 'ACTIVE', 'SCHEDULED', 'RETIRED')),
    published_version INTEGER NOT NULL DEFAULT 1,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.club_qualification_tasks (
    task_code TEXT PRIMARY KEY,
    tier_code TEXT NOT NULL REFERENCES public.club_membership_tiers(tier_code) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    rule_combinator TEXT NOT NULL DEFAULT 'ALL'
        CHECK (rule_combinator IN ('ALL', 'ANY')),
    rule_ast_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_mandatory BOOLEAN NOT NULL DEFAULT true,
    is_recurring BOOLEAN NOT NULL DEFAULT false,
    frequency_limit INTEGER NOT NULL DEFAULT 1 CHECK (frequency_limit >= 1),
    reward_denomination TEXT NOT NULL DEFAULT 'SILVER'
        CHECK (reward_denomination IN ('SILVER', 'GOLD')),
    reward_amount INTEGER NOT NULL DEFAULT 0 CHECK (reward_amount >= 0),
    priority INTEGER NOT NULL DEFAULT 1,
    icon_asset_key TEXT,
    cta_destination TEXT,
    challenge_id UUID,
    status TEXT NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('DRAFT', 'ACTIVE', 'RETIRED')),
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.club_visual_assets (
    asset_key TEXT PRIMARY KEY,
    category TEXT NOT NULL DEFAULT 'membership_card'
        CHECK (category IN (
            'membership_card', 'coin', 'badge', 'offer_banner',
            'character', 'task_icon', 'guide'
        )),
    title TEXT NOT NULL,
    storage_key TEXT NOT NULL DEFAULT '',
    url TEXT NOT NULL DEFAULT '',
    fallback_asset TEXT NOT NULL DEFAULT '',
    theme_tokens_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    version INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('DRAFT', 'ACTIVE', 'ARCHIVED')),
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.club_ecosystem_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    version_number INTEGER NOT NULL UNIQUE,
    status TEXT NOT NULL DEFAULT 'PUBLISHED'
        CHECK (status IN ('DRAFT', 'PUBLISHED', 'ROLLED_BACK')),
    payload_json JSONB NOT NULL,
    change_reason TEXT NOT NULL DEFAULT 'Initial canonical seed',
    created_by UUID,
    published_by UUID,
    published_at TIMESTAMPTZ DEFAULT now(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.club_membership_tiers (
    tier_code, name, subtitle, description, tier_type, display_order,
    billing_period, duration_days, price_paise, grace_period_days,
    auto_renew_allowed, entitlements_json, upgrade_rules_json, visual_theme_json, status
) VALUES
(
    'silver',
    'Silver',
    '1 month of AI tracking',
    'Complete 4 activation tasks to unlock your free Silver Club membership and Silver Coin rewards.',
    'FREE',
    1,
    'one_time',
    30,
    0,
    0,
    false,
    '["ai_meal_tracking_1m", "silver_coin_tasks"]'::jsonb,
    '{"requires_all_mandatory_tasks": true, "upgrade_to": "consistent"}'::jsonb,
    '{"card_theme": "brushed_silver", "cta_style": "silver_metallic", "gradient": ["#BBC3C4", "#F3F5F2", "#A6B2B4"]}'::jsonb,
    'ACTIVE'
),
(
    'consistent',
    'Consistent',
    '3 months total AI tracking',
    'Earn up to 3 months total AI tracking by staying active across 8 days in a rolling 28-day window.',
    'EARNED',
    2,
    'earned_90d',
    90,
    0,
    7,
    false,
    '["ai_meal_tracking_3m_total", "silver_coin_tasks"]'::jsonb,
    '{"rolling_window_days": 28, "min_active_days": 8, "upgrade_from": "silver"}'::jsonb,
    '{"card_theme": "champagne_gold_silver", "cta_style": "champagne", "cta_bg": "#FFF6D8", "cta_ink": "#553406", "gradient": ["#FFFFFF", "#B0A178", "#F5EBC9", "#636363"]}'::jsonb,
    'ACTIVE'
),
(
    'premium',
    'Premium',
    'Paid privileges & eligible Gold offers',
    'Paid membership tier governed by published subscription pricing and reward terms.',
    'PAID',
    3,
    'monthly',
    30,
    0,
    7,
    true,
    '["ai_meal_tracking_continuous", "gold_coin_eligible_offers"]'::jsonb,
    '{"requires_billing_release": true}'::jsonb,
    '{"card_theme": "purple_obsidian", "cta_style": "primary_green", "gradient": ["#27222D", "#54445D", "#15151C"]}'::jsonb,
    'ACTIVE'
),
(
    'black',
    'Black',
    'Premium Plus membership',
    'Invitation and exclusive privileges tier governed by published terms and eligibility.',
    'INVITATION',
    4,
    'monthly',
    30,
    0,
    14,
    true,
    '["ai_meal_tracking_continuous", "gold_coin_eligible_offers", "black_priority_perks"]'::jsonb,
    '{"requires_invitation": true, "requires_billing_release": true}'::jsonb,
    '{"card_theme": "black_metallic_gold", "cta_style": "primary_green", "gradient": ["#141815", "#4F4225", "#171A17"]}'::jsonb,
    'ACTIVE'
)
ON CONFLICT (tier_code) DO NOTHING;

INSERT INTO public.club_qualification_tasks (
    task_code, tier_code, title, description, rule_combinator, rule_ast_json,
    is_mandatory, is_recurring, frequency_limit, reward_denomination, reward_amount,
    priority, icon_asset_key, cta_destination, status
) VALUES
(
    'complete_profile',
    'silver',
    'Complete profile',
    'Set your full name on your Health Tribe profile.',
    'ALL',
    '{"source": "profile", "operator": "HAS_VALID_NAME", "threshold": 1}'::jsonb,
    true, false, 1, 'SILVER', 100, 1, 'task_profile_silver', 'healthtribe://profile', 'ACTIVE'
),
(
    'log_first_meal',
    'silver',
    'Log first meal',
    'Record your first meal in KliK Nutrition.',
    'ALL',
    '{"source": "nutrition_diary", "operator": "COUNT_GTE", "threshold": 1}'::jsonb,
    true, false, 1, 'SILVER', 500, 2, 'task_meal_silver', 'healthtribe://nutrition', 'ACTIVE'
),
(
    'connect_health',
    'silver',
    'Connect health app',
    'Sync verified Apple Health or Health Connect steps.',
    'ANY',
    '{"source": "health_sync", "providers": ["APPLE_HEALTHKIT", "HEALTH_CONNECT"], "operator": "COUNT_GTE", "threshold": 1}'::jsonb,
    true, false, 1, 'SILVER', 500, 3, 'task_health_watch_silver', 'healthtribe://health-dashboard', 'ACTIVE'
),
(
    'meal_challenge',
    'silver',
    'Join 7-day challenge',
    'Join an official 7-day meal challenge.',
    'ALL',
    '{"source": "ucge_challenge", "duration_days": 7, "topic": "meal", "operator": "JOINED_OR_COMPLETED"}'::jsonb,
    true, false, 1, 'SILVER', 100, 4, 'task_challenge_trophy_silver', 'healthtribe://challenges', 'ACTIVE'
),
(
    'consistency_starter',
    'consistent',
    '8 active days in 28 days',
    'Log a meal or sync steps on 8 distinct days within any rolling 28-day window.',
    'ANY',
    '{"source": "activity_or_nutrition", "window_days": 28, "operator": "ACTIVE_DAYS_GTE", "threshold": 8}'::jsonb,
    true, false, 1, 'SILVER', 0, 5, 'badge_check_white', 'healthtribe://challenges', 'ACTIVE'
)
ON CONFLICT (task_code) DO NOTHING;

INSERT INTO public.club_visual_assets (
    asset_key, category, title, storage_key, url, fallback_asset, theme_tokens_json, version, status
) VALUES
(
    'task_health_watch_silver',
    'task_icon',
    'Silver 3D Health Watch',
    '',
    '',
    'assets/images/figma/club/silver_watch_3d.png',
    '{"size": 42}'::jsonb,
    1,
    'ACTIVE'
),
(
    'task_challenge_trophy_silver',
    'task_icon',
    'Silver 3D Challenge Trophy',
    '',
    '',
    'assets/images/figma/club/silver_trophy_3d.png',
    '{"size": 42}'::jsonb,
    1,
    'ACTIVE'
),
(
    'consistent_trophy_gold',
    'badge',
    'Consistent Trophy Vector',
    '',
    '',
    'assets/images/figma/club/trophy_gold.svg',
    '{"tint": "#FFF6D8"}'::jsonb,
    1,
    'ACTIVE'
),
(
    'badge_check_white',
    'badge',
    'Verified Task Badge Check',
    '',
    '',
    'assets/images/figma/club/badge_check_white.svg',
    '{}'::jsonb,
    1,
    'ACTIVE'
),
(
    'trek_hike_mascot',
    'character',
    'Trek & Hike Guide Character',
    '',
    '',
    'assets/images/trek_hike_character.svg',
    '{"figma_node": "12905:6029"}'::jsonb,
    1,
    'ACTIVE'
)
ON CONFLICT (asset_key) DO NOTHING;

INSERT INTO public.club_ecosystem_snapshots (
    version_number, status, payload_json, change_reason
)
SELECT
    1,
    'PUBLISHED',
    jsonb_build_object(
        'currency_invariant', jsonb_build_object(
            'gold', 1, 'silver', 1000, 'inr', 1,
            'label', '1 Gold = 1,000 Silver = INR 1', 'locked', true
        ),
        'tiers', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.display_order) FROM public.club_membership_tiers t WHERE t.status = 'ACTIVE'), '[]'::jsonb),
        'tasks', COALESCE((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.priority) FROM public.club_qualification_tasks q WHERE q.status = 'ACTIVE'), '[]'::jsonb),
        'assets', COALESCE((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.asset_key) FROM public.club_visual_assets a WHERE a.status = 'ACTIVE'), '[]'::jsonb)
    ),
    'Initial canonical published seed'
ON CONFLICT (version_number) DO NOTHING;

COMMIT;
