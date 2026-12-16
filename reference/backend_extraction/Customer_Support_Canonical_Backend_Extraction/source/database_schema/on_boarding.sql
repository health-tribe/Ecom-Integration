BEGIN;

SET LOCAL lock_timeout = '5s';

CREATE TABLE public.user_onboarding (
    user_id uuid PRIMARY KEY
        REFERENCES public.profiles(id) ON DELETE CASCADE,

    -- Demographics
    age_cat text,

    -- Lifestyle
    busy_lvl text,
    work_pat text,
    sit_hrs numeric(4,2),
    slp_hrs numeric(4,2),
    stress_lvl text,
    routine_obs text[],

    -- Goals
    hlth_goals text[],
    join_goals text[],
    tgt_wt numeric(6,2),
    pri_goal text,
    success_ind text[],
    acc_pref text[],

    -- Health
    hlth_issues text[],
    prev_pri text[],
    ex_limits text[],
    doc_limits text,
    med_notes text,

    -- Fitness
    wo_freq text,
    wo_pref text[],
    train_exp text,
    wo_days integer,
    wo_mins integer,
    equip text[],
    wo_locs text[],
    wo_time text,

    -- Nutrition
    food_pref text,
    food_alg text[],
    food_intol text[],
    meal_pat text,
    eatout_freq text,
    food_obs text[],

    -- Integrations
    hlth_data boolean,
    cgm_data boolean,
    wearables text[],

    -- Tracking
    ver integer NOT NULL DEFAULT 1,
    skipped text[] NOT NULL DEFAULT ARRAY[]::text[],
    done_at timestamptz,
    c_at timestamptz NOT NULL DEFAULT now(),
    u_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT uo_sit_hrs_chk
        CHECK (sit_hrs BETWEEN 0 AND 24),

    CONSTRAINT uo_slp_hrs_chk
        CHECK (slp_hrs BETWEEN 0 AND 24),

    CONSTRAINT uo_tgt_wt_chk
        CHECK (tgt_wt > 0 AND tgt_wt < 1000),

    CONSTRAINT uo_wo_days_chk
        CHECK (wo_days BETWEEN 0 AND 7),

    CONSTRAINT uo_wo_mins_chk
        CHECK (wo_mins BETWEEN 1 AND 1440),

    CONSTRAINT uo_ver_chk
        CHECK (ver >= 1)
);

-- Preserve existing goals and allow the three additional goals.
ALTER TABLE public.profiles
    DROP CONSTRAINT profiles_fitness_goal_check;

ALTER TABLE public.profiles
    ADD CONSTRAINT profiles_fitness_goal_check
    CHECK (
        fitness_goal IN (
            'weight_loss',
            'muscle_gain',
            'maintenance',
            'endurance',
            'weight_gain',
            'improve_nutrition',
            'other'
        )
    );

COMMIT;