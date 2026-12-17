# DATABASE MIGRATION ORDER & POSTGRESQL 17.11 VERIFICATION

## 1. Execution & Collision Audit
- **Clean Disposable DB (`stage5_audit_clean_*` on PostgreSQL 17.11):**
  - `0001_create_support_schema_up.sql` creates schema `support`, **`52` tables**, **`167` indexes** (incl. partial unique constraints), and `29` immutability/draft-locking triggers cleanly.
  - `0001_drop_support_schema_down.sql` drops `support.*` cleanly (`0` tables remaining), and re-UP restores `52` tables cleanly.
- **Representative Existing Coexistence + Rollback (`stage5_audit_exist_*` on PostgreSQL 17.11):**
  - Seeded baseline representative tables (`profiles`, `user_roles`, `notifications`, `ap_notifications`, `ap_push_tokens`, `running_sessions`, `reminder_preferences` w/ `quiet_hours_start=23`, `challenges`, plus canonical commerce FK parent stubs).
  - Applied **Stage 3 (`20261217_01_stage3_dynamic_configuration.sql`)**, **Shopify M1–M4 (`20261217_01`..`20261217_04_commerce_integration_*.sql`)**, AND **Support 52-table (`0001_create_support_schema_up.sql`)** together:
    - Result: `support=52`, `stage3_*=10`, `commerce_integration_*=26` — **zero table/column/trigger collisions**.
  - Executed reverse rollback (`0001_drop_support_schema_down.sql`, `20261217_01_stage3_dynamic_configuration_down.sql`, Shopify M4->M1 `_rollback.sql`):
    - Result: `support=0`, `stage3_*=0`, `commerce_integration_*=0`, while pre-existing `reminder_preferences.quiet_hours_start=23` and `challenges='Stage5PreExistingChallenge'` survived 100% intact.

## 2. CRITICAL FILENAME ORDERING & PREREQUISITE FINDINGS
1. **Timestamp Prefix Collision:** Both `20261217_01_commerce_integration_m1_core.sql` (Shopify M1) and `20261217_01_stage3_dynamic_configuration.sql` (Stage 3) use `20261217_01_`. Neither collides in schema objects, so DBAs must apply both explicitly rather than assuming unique `YYYYMMDD_NN` filenames.
2. **External `auth.users` DDL:** Older monolithic root SQL (`full_schema_migration.sql`) references external RDS/Supabase GoTrue `auth.users(id)` (`NO_LOCAL_AUTH_USERS_DDL`), so the 65-step UAT runner (`migrations/uat/manifest.json`) explicitly excludes monolithic `full_schema_migration.sql` and legacy *REVIEW* scripts.
3. **Commerce FK Prerequisites for M1–M4:** `20261217_01..04_commerce_integration_*` require prior commerce migrations (`commerce_sellers`, `commerce_skus`, `commerce_seller_listings`, `commerce_orders`, `commerce_shipments`, `commerce_order_refunds`, `commerce_order_returns`).

## 3. Recommended Production / Staging Order
1. Apply approved 65-step Windows UAT commerce/UCGE/discovery bundle (`migrations/uat/run_uat_migrations.py`, steps `1..65`) + `update_currency_config(1000 silver = 1 gold = 100 paise)`.
2. Apply `20261217_01_stage3_dynamic_configuration.sql` (public `stage3_*`, `nutrition_saved_meals`, `nutrition_personalization_preferences`).
3. Apply `20261217_01..04_commerce_integration_*.sql` (Windows Shopify M1–M4).
4. Apply `0001_create_support_schema_up.sql` (isolated `support.*` 52-table schema) when Windows mounts `canonical_support_router_mount_and_adapters.py`.
