# DEVELOPER QUICK START

## 1. Local Verification Prerequisites
- **Flutter:** `/Users/nirmalapanchole/development/flutter/bin/flutter`
- **Node/Vite (Web Admin):** `canonical_repositories/admin` (`npm ci`)
- **Python 3.12 (Canonical Backend & Stage 3):** `/Users/nirmalapanchole/health-tribe-stage3-backend/.venv/bin/python` (FastAPI `0.168.1`, psycopg2 `2.9.13`, pydantic `2.14.4`, pytest `9.2.0`)
- **Python 3.9 (Customer Support & QA Server):** `shopify/.venv/bin/python`
- **PostgreSQL 17.11:** Running locally (`postgresql@17`) on `localhost:5432`

## 2. Reproduce All Stage 5 Automated Verifications
```bash
# A. Consolidated Flutter App (requires FLAVOR=dev + API_BASE_URL for offline QA catalog boundary)
cd canonical_repositories/app
flutter analyze --no-pub lib/ test/stage4a_*.dart
flutter test --no-pub -j 1 \
  --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8799 \
  test/stage4a_*.dart test/stage4a_wallet_rewards_membership_test.dart \
  test/features/rewards/wallet_conversion_test.dart test/rewards_challenges_mapping_test.dart \
  test/notification_session_security_stage1_test.dart test/widget_repair_stage1_test.dart \
  test/phase7_security_lifecycle_test.dart test/phase4_readiness_splash_test.dart \
  test/challenge_widget_service_test.dart test/meal_logging_widget_and_reminder_test.dart \
  test/running_stage1a_final_hardening_test.dart test/klik_stage1b_*.dart \
  test/customer_support_*.dart test/discover_product_journey_test.dart \
  test/discover_product_live_http_integration_test.dart test/challenges_p*.dart \
  test/challenge_hub_unified_layout_test.dart test/issue_reporting_settings_test.dart test/commerce_flow_test.dart

# B. Packages
(cd packages/healthtribe_care_intelligence && flutter test --no-pub)
(cd packages/healthtribe_engagement && flutter test --no-pub)

# C. Web Admin Portal
cd ../../canonical_repositories/admin && npx tsc --noEmit && npm test -- --run && npm run build

# D. Canonical Backend (disposable PG17 DB + PYTHONPATH including shopify/)
cd ../backend
PYTHONPATH=.:../../shopify DATABASE_URL=postgresql://$USER@localhost:5432/healthtribe_test DIRECT_URL=postgresql://$USER@localhost:5432/healthtribe_test \
  /Users/nirmalapanchole/health-tribe-stage3-backend/.venv/bin/pytest -q \
  tests/test_stage3_dynamic_configuration.py tests/test_auth_dependency_security_behavior.py \
  tests/test_auth_canonical_response_contract.py tests/test_aws_native_import_boundaries.py \
  tests/test_cognito_canonical_lookup.py ../../canonical_integration_kit/patches/wallet_currency_contract_test.py

# E. Customer Support & Isolated Unified E2E (ports 8799 / 4177)
cd ../..
PYTHONPATH=. ./shopify/.venv/bin/pytest -q customer_support/tests qa_tools/tests/test_hardening_boundaries.py qa_tools/tests/test_interactive_qa_auth_and_journeys.py qa_tools/tests/test_unified_qa_extensions.py
PYTHONPATH=. ./shopify/.venv/bin/python qa_tools/run_unified_e2e_acceptance.py
```
