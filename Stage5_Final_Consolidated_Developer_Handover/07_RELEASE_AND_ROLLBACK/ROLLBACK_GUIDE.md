# STAGE 5 ROLLBACK GUIDE

- **Flutter Git Rollback:** `git -C canonical_repositories/app checkout backup/pre-stage5-app-20261217` (pre-Agent-3/Wallet `4e3db94`) or `aws-production-migration` (`ecca6fa4`).
- **Backend Git Rollback:** `git -C canonical_repositories/backend checkout backup/pre-stage5-backend-20261217` (`e0ccb61`).
- **Admin Git Rollback:** `git -C canonical_repositories/admin checkout backup/pre-stage5-admin-20261217` (`6e75ea3`).
- **SQL Rollback (Disposable / Approved Reversible Window):**
  1. `02_BACKEND/migrations/0001_drop_support_schema_down.sql`
  2. `02_BACKEND/migrations/20261217_01_stage3_dynamic_configuration_down.sql` (uses `stage3_migration_owned_columns` to preserve all pre-existing schema & rows)
  3. Shopify M4->M1 `*_rollback.sql` if required by Windows team.
