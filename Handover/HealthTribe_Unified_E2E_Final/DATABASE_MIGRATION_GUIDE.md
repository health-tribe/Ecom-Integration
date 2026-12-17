# Database Migration & Schema Verification Guide

## 1. PostgreSQL 17 Verification (Customer Support Schema)

- **Migration Artifacts**:
  - `migrations/0001_create_support_schema_up.sql`
  - `migrations/0001_drop_support_schema_down.sql`
- **Verified Live Output**:
  - Tested on local PostgreSQL 17 inside disposable database `healthtribe_qa_e2e_verify` with `psql -v ON_ERROR_STOP=1`:
  - Created isolated schema `support.*` containing **52 tables**, **76+ indexes**, and **29 immutability / draft-locking triggers**.
- **Scope Honesty Note**:
  - `0001_create_support_schema_up.sql` has been executed and verified against local PostgreSQL 17.
  - The local interactive runtime QA server (`run_qa_backend.py`) runs against SQLite (`qa_device_uat.db`) + JSON state (`qa_commerce_state.json`, `qa_health_state.json`) for zero-setup iPhone + Web Admin UAT, with canonical PG adapter assembly documented in `canonical_integration_kit/adapters/canonical_support_router_mount_and_adapters.py`.
  - Shopify schema proposal (`shopify/final_docs/POSTGRESQL_SCHEMA_PROPOSAL.sql`) and club challenge SQL (`Health-Tribe-App-integration/docs/migrations/club_challenges_migration.sql`) are present in the repository and not auto-applied to staging/production.

## 2. Applying to Disposable Local PostgreSQL 17 QA DB

```bash
createdb healthtribe_qa_e2e
psql -d healthtribe_qa_e2e -v ON_ERROR_STOP=1 -f migrations/0001_create_support_schema_up.sql
psql -d healthtribe_qa_e2e -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema='support';"
# Expected: 52
```

## 3. Clean Rollback

```bash
psql -d healthtribe_qa_e2e -v ON_ERROR_STOP=1 -f migrations/0001_drop_support_schema_down.sql
dropdb healthtribe_qa_e2e
```
