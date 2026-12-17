# All Relevant Workspace & Handover Paths

## 1. Active Workspace Modules (`/Users/nirmalapanchole/health-tribe-integrations/`)
- **Shopify Connector (Preserved Untouched):** `shopify/` (`run_regression.py`)
- **Customer Support Backend (`customer_support/`):**
  - Core & Phase 1A–4C Domains: `domain/` (`phase4c_models.py`, `phase4c_callbacks.py`, `phase4c/service.py`, `phase4c/callback_service.py`, `automation/worker.py`, `admin_ops/`)
  - API & Persistence: `api/` (`phase4c_schemas.py`, `callback_schemas.py`, `callback_router.py`, `admin_ops_router.py`, `router.py`), `persistence/` (`sqlite_phase4c.py`, `sqlite_callbacks.py`, `sqlite_admin_ops.py`)
  - Regression & Docs: `run_support_regression.py`, `tests/` (`35` allowlisted modules incl. `test_callback_operations_centralized.py`), `SUPPORT_MEMORY.md`, `docs/`
- **Care Intelligence & Shared ML:** `healthtribe_care_intelligence/` (and host mirror `Health-Tribe-App-integration/packages/healthtribe_care_intelligence/`)
- **Engagement Standalone Package:** `healthtribe_engagement/`
- **Integrated Flutter Host App:** `Health-Tribe-App-integration/`
  - Care Feature: `lib/features/customer_support/` (`domain/models/care_models.dart`, `data/{care_repository,api_care_repository,demo_care_repository,host_care_adapters}.dart`, `presentation/{care_controller,customer_care_page,support_navigation}.dart`, `contracts/OPENAPI_IMPLEMENTED.json`)
  - Commerce Discovery Navigation: `lib/features/commerce/` (`data/repositories/{commerce,demo_commerce}_repository.dart`, `presentation/{commerce_routes.dart,screens/shop_screen.dart}`, `providers/commerce_controller.dart`)
  - Challenges Currency: `lib/features/challenges/domain/models/official_challenge_models.dart`
  - Tests: `test/customer_support_{care,care_ml_integration,host_integration,local_backend_e2e}_test.dart`, `test/engagement_integration/`, `test/shared_support_engagement_reconciliation_test.dart`, `test/ucge_dynamic_challenge_test.dart`, `test/running_offline_sync_test.dart`
- **Modular Web Admin Feature:** `web_admin_customer_support/` (`src/contracts/types.ts`, `src/api/supportAdminClient.ts`, `src/screens/CallbacksConsoleScreen.tsx`, `tests/supportAdminPlugin.test.tsx`, `scripts/capture_admin_e2e.mjs`)
- **Canonical Backend Integration Kit:** `canonical_integration_kit/` (`migrations/0001_{create,drop}_support_schema_{up,down}.sql`, `adapters/canonical_support_router_mount_and_adapters.py`, `patches/{wallet_service,flutter_ucge}_default_1000_silver_per_gold.patch`, `patches/wallet_currency_contract_test.py`)
- **Portable QA Tooling:** `qa_tools/` (`local_support_ref_server.py`, `run_integrated_e2e.py`, `reset_qa_db.sh`, `start_local_backend.sh`, `verify_health.sh`)

## 2. Preserved & Backup Locations
- Original Clean Flutter App Repo (Untouched): `/Users/nirmalapanchole/Documents/Health-Tribe-App`
- Golden QA Reference DB (Untouched): `backups/local_reference_support/support_reference.db`
- Pre-Enhancement Backup & Manifest: `backups/pre_final_discovery_cbops_20261216T155031Z/`
- Consolidated Final Bundle (Frozen): `Handover/HealthTribe_Commerce_Support_Engagement_Intelligence_Final/` & `.zip`
