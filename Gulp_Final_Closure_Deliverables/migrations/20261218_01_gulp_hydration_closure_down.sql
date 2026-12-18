-- Rollback script for Gulp Hydration Full-Stack Closure
-- Safe reversible rollback for newly created Gulp tables only.
-- Preserves existing user_coin_wallets, coin_transactions, user_vitals, and stage3_* tables.

DROP TABLE IF EXISTS public.gulp_reward_settlements CASCADE;
DROP TABLE IF EXISTS public.gulp_task_qualifications CASCADE;
DROP TABLE IF EXISTS public.gulp_water_logs CASCADE;
DROP TABLE IF EXISTS public.gulp_hydration_profiles CASCADE;
DROP TABLE IF EXISTS public.gulp_reward_campaigns CASCADE;
