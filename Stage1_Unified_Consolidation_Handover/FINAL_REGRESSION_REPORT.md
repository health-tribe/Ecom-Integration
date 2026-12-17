# STAGE 1 FINAL REGRESSION REPORT

All tests below were executed **after all Dart/Swift/TS source changes** on **`integrate/healthtribe-unified-stage1` (`a8ec92d`, iOS Podfile.lock/pbxproj lockfile committed at `874f2e8`)** and **`integrate/healthtribe-admin-stage1` (`6e75ea3`)**, using isolated in-memory SQLite/Hive/SharedPreferences/Temp fixtures (zero mutations to pre-existing interactive founder QA files). `flutter analyze lib/` = `0` issues and `codesign --verify --deep --strict` verified cleanly after `874f2e8`.

## 1. Passing Verification Suites (Post-Final-Edit)

| Component / Suite | Repository & Path | Result | Notes |
|---|---|---|---|
| **Flutter Static Analysis (`lib/`)** | `canonical_repositories/app` (`flutter analyze lib/`) | **0 issues** | Verified after Checkpoints A, B, C, D, E |
| **Consolidated Flutter Regression Run (26 files)** | `canonical_repositories/app` (`flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765 ...`) | **195 / 195 passed** | Customer Care (`3`), Discover Journey (`1`), Run/GPS (`10` incl. `running_performance_and_lifecycle_test` & `running_stage1a_final_hardening_test`), KliK/YAP (`5`), Widgets (`4`), Security/Routing/OTP/Blockers (`3`) |
| **Care Intelligence Package** | `canonical_repositories/app/packages/healthtribe_care_intelligence` (`flutter test`) | **62 / 62 passed** | Standalone run (`5s`); earlier run under simultaneous Xcode compilation saw 1 CPU-load P95 latency variance (`60.51ms` vs `<50ms` budget), clean when run normally |
| **Engagement Engine Package** | `canonical_repositories/app/packages/healthtribe_engagement` (`flutter test`) | **80 / 80 passed** | Standalone `flutter test` (`7s`) |
| **Customer Support & QA Python Backend** | `~/health-tribe-integrations` (`./shopify/.venv/bin/python -m pytest -q customer_support/tests qa_tools/`) | **207 / 207 passed** | Executed cleanly in `40.87s` |
| **Actual Web Admin Host (`learn-hub`)** | `canonical_repositories/admin` (`npm test`) | **78 / 78 passed (11 files)** | Includes `support-admin-host.test.tsx`, `ucge-admin.test.tsx`, `seller-admin.test.tsx`, `seller-portal.test.tsx`, `discovery-phase-*.test.tsx` |
| **Actual Web Admin Build** | `canonical_repositories/admin` (`npm run build` + `npx tsc --noEmit`) | **Built in 11.42s** | PWA 167 entries; `tsc --noEmit` reported `0` errors |
| **Standalone Support Admin Plugin** | `~/health-tribe-integrations/web_admin_customer_support` (`npm test`) | **10 / 10 passed** | Synchronized identically with vendored `packages/customer-support-web-admin/` |
| **Signed Unified iOS QA Build** | `canonical_repositories/app` (`flutter build ios --debug --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765`) | **Succeeded (`61.5s`) + `CODESIGN_STRICT_OK`** | `com.healthtribe.app`, Team `U3DL6N6NNL`, `Apple Development: Nirmala Panchole (95NB52V7GK)` |

---

## 2. Pre-Existing Baseline Failures Tracked Separately (Never Masked or Altered)

1. **`test/running_group2_group3_ui_test.dart` (`Group 3` preview renders):** 6/7 functional UI/logic tests pass; 1 `generate privacy-safe preview renders for implemented UI` test fails golden comparison (`02_countdown.png` 0.78%, `04_paused_offline.png` 1.83%, `09_sync_pending_rejected.png` 1.14% macOS/Windows Skia pixel variance). Preserved unmodified without altering golden masters.
2. **`test/running_meal_widget_w2_test.dart` (`DESIGN_PREVIEW_ONLY` preview test):** 8/8 domain logic tests pass; 1 `Flutter Design Previews (DESIGN_PREVIEW_ONLY) generate 14 widget state previews` test fails with `0.94%–3.29%` macOS-vs-Windows Skia font-rasterization pixel diffs. Preserved unmodified without overwriting golden masters.
3. **Other Known Pre-Existing Upstream Failures (Unrelated to Stage 1 Consolidation):** `running_step3b3_3b5_test.dart` (3 legacy macOS/Windows golden pixel diffs), `bottomnavigation_test.dart` (2 pre-existing `DiscoverPage` timer failures), and legacy unrelated suites (`challenges_integration_regression_test.dart`, `discover_challenges_cache_test.dart`). Left untouched in pre-existing register.

---

## 3. Pre-Existing Interactive Founder QA State Checksums (Verified Unchanged)
- `Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json`: `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439`
- `Health-Tribe-App-device-qa/qa_server/qa_health_state.json`: `49bd7c2c0f815493bb08690c55ec9ad27b2071f2f73d913e203785c47ce964f4`
- `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db`: `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da`
- `Health-Tribe-App-device-qa/qa_server/qa_forme_demo.json`: `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f`
