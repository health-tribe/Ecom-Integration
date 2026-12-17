# Developer Quick Start Guide

## 1. Prerequisites
- Python `3.9.6` (`./shopify/.venv/bin/python`)
- Flutter SDK (`flutter test`)
- Node `v20.20+` & `npm` `10+` (`web_admin_customer_support/`)
- PostgreSQL `17` (`psql`, `initdb`, `pg_ctl` for local schema validation)
- Google Chrome (for Playwright Web Admin E2E capture)

## 2. Backend & Static Analysis Verification
```bash
./shopify/.venv/bin/python customer_support/run_support_regression.py   # 199/199 across 35 modules
./shopify/.venv/bin/python shopify/run_regression.py                    # 364/364 across 27 modules
./shopify/.venv/bin/python canonical_integration_kit/patches/wallet_currency_contract_test.py
```

## 3. Web Admin Feature & Integrated E2E Verification
```bash
cd web_admin_customer_support
npm run typecheck && npm test && npm run build                        # 8/8 Vitest, 0 tsc errors
cd ..
./shopify/.venv/bin/python qa_tools/run_integrated_e2e.py               # Backend + Vite + Chrome (13 PNGs)
```

## 4. Flutter Care, Care Intelligence & Engagement Suites
```bash
cd healthtribe_care_intelligence && flutter analyze && flutter test -r compact   # 62/62
cd ../healthtribe_engagement && flutter test -r compact                          # 80/80
cd ../Health-Tribe-App-integration
flutter analyze --no-fatal-infos                                                 # 0 errors
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 -r compact \
  test/engagement_integration/ test/customer_support_care_test.dart \
  test/customer_support_care_ml_integration_test.dart \
  test/customer_support_host_integration_test.dart \
  test/shared_support_engagement_reconciliation_test.dart \
  test/phase7_security_lifecycle_test.dart                                       # 58/58
```
