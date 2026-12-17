# DEPLOYMENT & MIGRATION ORDER

1. Take verified RDS snapshot prior to staging/production cutover (`never` run QA scripts on RDS).
2. Run 65-step Windows UAT migration runner (`migrations/uat/run_uat_migrations.py`) + `update_currency_config(silver_per_gold=1000, paise_per_gold=100)`.
3. Apply `02_BACKEND/migrations/20261217_01_stage3_dynamic_configuration.sql`.
4. Ensure Shopify M1–M4 (`20261217_01..04_commerce_integration_*.sql`) and `shopify/connector/` Python path are synchronized cleanly with Windows backend team.
5. Apply `02_BACKEND/migrations/0001_create_support_schema_up.sql` and wire `02_BACKEND/adapters/canonical_support_router_mount_and_adapters.py`.
6. Deploy Backend -> Deploy Web Admin (`vite build`) -> Roll out Flutter signed build keeping `Stage4FeatureGates` & `official_running_rewards_enabled` disabled until UAT sign-off.
