# ROLLBACK INSTRUCTIONS — GULP HYDRATION CLOSURE

> Do **not** run destructive SQL rollback against databases containing user Gulp logs or historical campaign settlements without taking a `pg_dump` backup first.

## 1. Safe Application / Feature Kill Switch (Zero Data Loss — Recommended First Step)
Use Stage 3 / Gulp Admin UI (`Gulp Rewards -> Feature Enabled = false`, `Rewards Payout Enabled = false`) via Maker-Checker publish, OR update `feature_enabled = false` in `public.gulp_reward_campaigns`. This disables Gulp UI/reward processing immediately while preserving all logs and historical records.

## 2. Database Rollback (Only on Staging/Test Reset or After Archiving `public.gulp_*`)
Run `GULP_DATABASE_SCHEMA_AND_MIGRATIONS/20261218_01_gulp_hydration_closure_down.sql`:
```bash
psql -v ON_ERROR_STOP=1 -d <TARGET_DB> \
  -f canonical_repositories/backend/migrations/sql/20261218_01_gulp_hydration_closure_down.sql
```
This drops only `public.gulp_reward_settlements`, `public.gulp_task_qualifications`, `public.gulp_water_logs`, `public.gulp_hydration_profiles`, and `public.gulp_reward_campaigns`, leaving `user_coin_wallets`, `coin_transactions`, `user_vitals`, `auth.users`, and `stage3_*` intact.

## 3. Git Code Rollback (Per Repository)
Clean pre-Gulp tags were created across all canonical repositories before implementation (`backup/pre-gulp-integration-20261218`). To revert code cleanly to the prior release closure checkpoint without rewriting unrelated branches:
- Backend: `git -C canonical_repositories/backend checkout backup/pre-gulp-integration-20261218` (or `git revert 20dc606`)
- Flutter: `git -C canonical_repositories/app checkout backup/pre-gulp-integration-20261218` (or `git revert fb24e34`)
- Admin: `git -C canonical_repositories/admin checkout backup/pre-gulp-integration-20261218` (or `git revert 9effac2`)
