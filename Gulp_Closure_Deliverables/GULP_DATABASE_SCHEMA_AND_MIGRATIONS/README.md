# GULP HYDRATION DATABASE SCHEMA & MIGRATIONS

## Files Included
1. `20261218_01_gulp_hydration_closure.sql` — Additive migration creating the 5 canonical Gulp tables (`gulp_reward_campaigns`, `gulp_hydration_profiles`, `gulp_water_logs`, `gulp_task_qualifications`, `gulp_reward_settlements`), constraints/indexes, and initial `v1` campaign seed (`gulp_hydration_v1`, `PUBLISHED`, `rewards_payout_enabled = false`, `campaign_cap_silver = 8000`, `alerts` disabled pending compliance).
2. `20261218_01_gulp_hydration_closure_down.sql` — Clean rollback dropping only the 5 `public.gulp_*` tables (`gulp_reward_settlements`, `gulp_task_qualifications`, `gulp_water_logs`, `gulp_hydration_profiles`, `gulp_reward_campaigns`) while leaving `user_coin_wallets`, `coin_transactions`, `user_vitals`, `auth.users`, and `stage3_*` tables untouched.

## Verification Status (PG17)
- Applied cleanly to local canonical DB `healthtribe_canonical_final_test` (`exit code 0`).
- Reversibility (`_down.sql` -> `_up.sql`) verified in isolated scratch database `healthtribe_gulp_mig_test` cloned schema-only from `healthtribe_canonical_final_test` (`exit code 0`, seeded `gulp_hydration_v1` row & 5 tables verified, scratch DB dropped afterward).
