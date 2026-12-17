# Relevant Paths — Integrated Health Tribe Workspace

## Active Integrated & Standalone Workspaces
- **Flutter Integrated Host:** `Health-Tribe-App-integration/`
  - App-root Shared ML & ML flags: `Health-Tribe-App-integration/lib/core/providers/app_providers.dart`
  - Auth lifecycle session clearing: `Health-Tribe-App-integration/lib/features/auth/domain/auth_controller.dart`
  - Care providers & coordinator: `Health-Tribe-App-integration/lib/features/customer_support/providers/customer_support_providers.dart`
  - Care controller, retry/idempotency & UI hooks: `Health-Tribe-App-integration/lib/features/customer_support/presentation/{care_controller.dart,customer_care_page.dart,support_navigation.dart}`
  - Care repositories & strict `ml_kit_candidates` transport: `Health-Tribe-App-integration/lib/features/customer_support/data/{care_repository.dart,api_care_repository.dart,demo_care_repository.dart}`
  - Host ML integration tests: `Health-Tribe-App-integration/test/customer_support_care_ml_integration_test.dart`
  - Live FastAPI E2E test: `Health-Tribe-App-integration/test/customer_support_local_backend_e2e_test.dart`
  - Native config: `Health-Tribe-App-integration/pubspec.yaml`, `android/app/{build.gradle.kts,proguard-rules.pro}`, `ios/{Podfile,Podfile.lock}`
  - Vendored host package copy: `Health-Tribe-App-integration/packages/healthtribe_care_intelligence/`
- **Standalone Care Intelligence Package:** `healthtribe_care_intelligence/`
  - Proposed backend safety patch & executable pytest: `healthtribe_care_intelligence/integration/proposed_backend_patches/{01_backend_safety_taxonomy.patch,test_backend_safety_regression.py}`
  - Reconciled proposed host patches: `healthtribe_care_intelligence/integration/proposed_host_patches/`
- **Standalone Unmodified Reference Packages:**
  - `customer_support/` (`177/177` regression, `176/176` SHA-256 preserved)
  - `shopify/` (`364/364` regression, `270/270` SHA-256 preserved)
  - `healthtribe_engagement/` (`80/80` regression)
  - `web_admin_customer_support/` (`6/6` Vitest + Vite build)
  - `canonical_integration_kit/` (PG 17 migrations & canonical backend adapters)
  - `qa_tools/` (`local_support_ref_server.py`)
- **Pre-Integration Backups:**
  - `backups/pre_final_ml_integration/Health-Tribe-App-integration_pre_ml_integration.tar.gz`
  - `backups/pre_final_ml_integration/healthtribe_care_intelligence_v1.2_backup.zip`
