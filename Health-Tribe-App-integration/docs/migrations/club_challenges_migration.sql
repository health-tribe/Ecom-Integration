-- 1. Master catalog for ALL challenges & badges (Profile, Meals, Sync, Streaks, etc.)
create table if not exists public.club_challenges (
  id text primary key,
  title text not null,
  subtitle text not null,
  evaluator_type text not null, -- 'profile_fields' | 'meal_logs_total' | 'health_sync_connected' | 'challenge_joined' | 'daily_meal_streak' | 'rolling_active_days' | 'consecutive_streak'
  target_value int not null check (target_value > 0),
  silver_reward int not null default 0,
  gold_reward int not null default 0,
  grants_badge boolean not null default true,
  badge_label text,
  bonus_perk_label text,
  action_route text not null,   -- e.g., '/profile/edit', '/meals/log', '/settings/health', '/challenges'
  cta_label text not null,      -- e.g., 'Complete', 'Log meal', 'Connect', 'Join', 'Continue'
  prerequisite_challenge_id text references public.club_challenges(id),
  sort_order int not null default 0,
  is_active boolean not null default true
);

-- 2. Per-user verified progress & claim status
create table if not exists public.user_challenge_progress (
  user_id uuid references auth.users(id) on delete cascade not null,
  challenge_id text references public.club_challenges(id) on delete cascade not null,
  current_progress int not null default 0 check (current_progress >= 0),
  is_claimed boolean not null default false,
  claimed_at timestamptz,
  idempotency_key text,
  updated_at timestamptz not null default now(),
  primary key (user_id, challenge_id)
);

-- 3. Immutable coin ledger
create table if not exists public.club_coin_ledger (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references auth.users(id) on delete cascade not null,
  coin_type text not null check (coin_type in ('silver', 'gold')),
  delta int not null,
  source_challenge_id text references public.club_challenges(id),
  description text not null,
  idempotency_key text unique,
  created_at timestamptz not null default now()
);

-- 4. Atomic, idempotent RPC to claim ANY completed challenge/badge
create or replace function public.claim_club_reward(
  p_challenge_id text,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_challenge public.club_challenges%rowtype;
  v_progress public.user_challenge_progress%rowtype;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_challenge
  from public.club_challenges
  where id = p_challenge_id and is_active = true;

  if not found then
    raise exception 'Challenge not found';
  end if;

  select * into v_progress
  from public.user_challenge_progress
  where user_id = v_user_id and challenge_id = p_challenge_id
  for update;

  -- Guardrail 1: Must exist and reach 100% of target_value
  if not found or v_progress.current_progress < v_challenge.target_value then
    raise exception 'Challenge not yet completed (% / %)',
      coalesce(v_progress.current_progress, 0), v_challenge.target_value;
  end if;

  -- Guardrail 2: Idempotent return if already claimed
  if v_progress.is_claimed then
    return jsonb_build_object(
      'status', 'already_claimed',
      'challenge_id', p_challenge_id,
      'silver_credited', 0,
      'gold_credited', 0
    );
  end if;

  -- Mark claimed atomically
  update public.user_challenge_progress
  set is_claimed = true,
      claimed_at = now(),
      idempotency_key = p_idempotency_key,
      updated_at = now()
  where user_id = v_user_id and challenge_id = p_challenge_id;

  -- Credit Silver Coins if applicable
  if v_challenge.silver_reward > 0 then
    insert into public.club_coin_ledger (
      user_id, coin_type, delta, source_challenge_id, description, idempotency_key
    ) values (
      v_user_id, 'silver', v_challenge.silver_reward, p_challenge_id,
      'Completed ' || v_challenge.title, p_idempotency_key || ':silver'
    )
    on conflict (idempotency_key) do nothing;
  end if;

  -- Credit Gold Coins if applicable
  if v_challenge.gold_reward > 0 then
    insert into public.club_coin_ledger (
      user_id, coin_type, delta, source_challenge_id, description, idempotency_key
    ) values (
      v_user_id, 'gold', v_challenge.gold_reward, p_challenge_id,
      'Completed ' || v_challenge.title, p_idempotency_key || ':gold'
    )
    on conflict (idempotency_key) do nothing;
  end if;

  return jsonb_build_object(
    'status', 'claimed',
    'challenge_id', p_challenge_id,
    'silver_credited', v_challenge.silver_reward,
    'gold_credited', v_challenge.gold_reward
  );
end;
$$;
