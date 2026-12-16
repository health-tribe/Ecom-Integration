# Developer Quick Start Guide

## 1. Prerequisites
- Python `3.9.6` (`./shopify/.venv/bin/python`)
- Flutter SDK (`flutter test`)
- Node `v20.20+` & `npm` `10+` (`web_admin_customer_support/`)
- Google Chrome (for Playwright Web Admin E2E capture)

## 2. Run Customer Support Backend & Shopify Regressions
```bash
./shopify/.venv/bin/python customer_support/run_support_regression.py   # 152/152
./shopify/.venv/bin/python shopify/run_regression.py                    # 364/364
```

## 3. Run Local Integrated Reference Server + Web Admin Dev Preview
```bash
# Terminal 1: Start local reference FastAPI server on disposable DB copy
./qa_tools/reset_qa_db.sh
./qa_tools/start_local_backend.sh
./qa_tools/verify_health.sh

# Terminal 2: Launch modular Web Admin feature in dev preview mode
cd web_admin_customer_support
npm install
npm run dev -- --port 4173
# Open http://127.0.0.1:4173/?api=http://127.0.0.1:8765
```

## 4. Run Full Integrated Customer -> Backend -> Admin + Chrome Verification
```bash
./shopify/.venv/bin/python qa_tools/run_integrated_e2e.py
```

## 5. Run Engagement & Flutter Customer Care Verification
```bash
cd healthtribe_engagement && flutter test -r compact                    # 80/80
cd ../Health-Tribe-App-integration
flutter analyze --no-fatal-infos                                         # 0 errors
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000 -r compact \
  test/engagement_integration/ test/customer_support_care_test.dart \
  test/customer_support_host_integration_test.dart \
  test/shared_support_engagement_reconciliation_test.dart \
  test/phase7_security_lifecycle_test.dart                               # 46/46
```
