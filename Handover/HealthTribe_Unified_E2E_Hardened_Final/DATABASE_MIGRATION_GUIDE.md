# Database Migration & Runtime Reconciliation Guide

This document explicitly distinguishes the verified schema artifacts from the active local QA runtime and pending canonical production deployment.

## 1. PostgreSQL 17 DDL Schema Verification (`VERIFIED`)

- **Up Migration**: `canonical_integration_kit/migrations/0001_create_support_schema_up.sql` (52 tables under schema `support.*`)
- **Down Migration**: `canonical_integration_kit/migrations/0001_drop_support_schema_down.sql`
- **Status**: Verified against PostgreSQL 17 DDL execution (52 tables, 76 indexes/partial unique constraints, 29 immutability & draft-locking triggers/functions).
- **Reconciliation Note**: Every Support entity table (`support.tickets`, `support.ticket_entity_links`, `support.ticket_messages`, `support.ticket_attachments`, `support.callback_requests`, `support.resolution_actions`, `support.audit_log`, etc.) in `0001_create_support_schema_up.sql` maps 1:1 to `customer_support/persistence/sqlite_*.py`.

## 2. SQLite + JSON Local QA Runtime (`ACTIVE & VERIFIED`)

- **Database**: `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db` (interactive device QA) / isolated `TemporaryDirectory` SQLite DBs during automated tests.
- **Persistence Files**: `qa_commerce_state.json` (or `HT_QA_COMMERCE_STATE_PATH`), `qa_health_state.json` (or `HT_QA_HEALTH_STATE_PATH`), `qa_forme_demo.json` (or `HT_QA_FORME_DEMO_PATH`).
- **Behavior**:
  - `commerce_qa.py` and `discover_health_qa.py` resolve state paths dynamically per server instance and fail visibly (`RuntimeError`) if JSON state is corrupted rather than silently resetting state.
  - `_HookableQaPaymentBridge` persists executed support refunds directly to commerce order `refunded_paise`, `remaining_refundable_paise`, `payment_status`, `refund_status`, and `refunds` ledger, and rehydrates them on server restart.

## 3. Canonical PostgreSQL Application Runtime (`PENDING CANONICAL DEPLOYMENT`)

- The canonical backend Python repositories executing async SQL directly against PostgreSQL 17 `support.*` tables and live `public.*` commerce/wallet tables are **NOT exercised in this standalone local QA runtime**.
- Only the DDL (`0001_create_support_schema_up.sql`), wallet currency patches (`wallet_service_default_1000_silver_per_gold.patch`), and adapter assembly guide (`canonical_integration_kit/adapters/canonical_support_router_mount_and_adapters.py`) are verified here; full runtime verification requires mounting inside the canonical backend repository connected to PG 17 + Cognito + S3.

## 4. Production Integration & Release Gates (`DISABLED BY DEFAULT`)

- Discover Products tab (`discover_products_enabled`): backend feature-flag controlled.
- Care Intelligence ML UI: gated behind `Env.isDev && ENABLE_CARE_INTELLIGENCE` (`false` by default in `app_providers.dart`).
- Engagement Coordinator: master kill switch `isMasterEnabled` defaults to `false`.
- QA server/routes (`run_qa_backend.py`, `local_support_ref_server.py`, `commerce_qa.py`): fail closed if `HT_ENV`, `APP_ENV`, `FLAVOR`, or `ENVIRONMENT` is `prod`, `production`, `staging`, or `stage`.
