# Release Readiness Checklist

| # | Release Gate | Status | Evidence |
|---|---|---|---|
| 1 | Shopify Connector Preservation (`281/281` SHA-256 + `364/364` tests) | **PASS** | `PRE_FINAL_MANIFEST.json`, `./shopify/.venv/bin/python shopify/run_regression.py` (`364 passed in 11.02s`) |
| 2 | Customer Support Backend (`163` HTTP ops, `50` tables, `152/152` tests) | **PASS** | `./shopify/.venv/bin/python customer_support/run_support_regression.py` (`152 passed` across `31` modules) |
| 3 | Static Analysis (`Pyrefly` + `Flutter analyze` + `TypeScript`) | **PASS** | Pyrefly `0 errors` (`1` pre-existing warning); Flutter `0 errors` (`1` pre-existing info); `tsc --noEmit` `0 errors` |
| 4 | Standalone Engagement Package (`healthtribe_engagement`) | **PASS** | `flutter test -r compact` -> `80/80 passed`; `EngagementCoordinator.isMasterEnabled == false` |
| 5 | Flutter Customer Care + Engagement Integrated Suites | **PASS** | `46/46 passed` (`engagement_integration`, `customer_support_care_test`, `customer_support_host_integration_test`, `shared_support_engagement_reconciliation_test`, `phase7_security_lifecycle_test`) |
| 6 | Flutter Customer Care Live FastAPI Local Backend E2E | **PASS** | `10/10 passed` (`CARE-E2E-01`..`CARE-E2E-10`, including `/customer/contact-references` & live `suppression-summary`) |
| 7 | Modular Web Admin UI (`web_admin_customer_support/`) | **PASS** | Vitest `5/5`, Vite build `exit 0`, Headless Chrome `9` screenshots (`0` page errors, `0` HTTP errors) |
| 8 | Canonical Backend Migrations & Wallet Currency Patch | **READY FOR TECH TEAM** | `0001_create_support_schema_up.sql` / `down.sql`, `wallet_service_default_1000_silver_per_gold.patch` (`wallet_currency_contract_test.py` OK) |
| 9 | Canonical Production Cutover (PG 17, Cognito, S3, OneSignal/MSG91) | **REQUIRES TECH TEAM** | Fail-closed adapters wired & guarded; requires canonical environment secrets & DBA rollout |
| 10 | Reference DB Preservation & Production App Untouched | **PASS** | `support_reference.db` SHA-256 unchanged; `/Users/nirmalapanchole/Documents/Health-Tribe-App` untouched |
