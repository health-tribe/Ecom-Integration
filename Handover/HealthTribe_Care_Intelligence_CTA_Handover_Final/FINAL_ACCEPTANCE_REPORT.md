# Final Consolidated Acceptance & Ownership Transfer Report

**Bundle:** `HealthTribe_Care_Intelligence_CTA_Handover_Final`  
**Worktree State:** **FROZEN AND READY FOR OWNERSHIP TRANSFER** to the Customer Care & Admin agent.  
**Workstation Toolchain:** Flutter `3.44.6`, Dart `3.12.2`, Xcode `26.6`, CocoaPods `1.17.0`, Python `.venv` (`shopify/.venv/bin/python`).

---

## 1. Combined Regression Verification Matrix (Post-Final-Edit)

| Component / Scope | Command / Environment | Execution Type | Exact Result | Status |
|---|---|---|---|---|
| **Frozen Customer Support Backend** | `./shopify/.venv/bin/python customer_support/run_support_regression.py` | Unmodified reference SQLite/FastAPI suite | **`177 passed`** (`81.21s`) | Passed |
| **Patched Backend ML & Safety Suite** | `./shopify/.venv/bin/pytest -q .../test_backend_ml_corrections.py .../test_backend_safety_regression.py` | Self-contained disposable backend patched with `BACKEND_ML_CORRECTIONS.patch` (includes live `TestClient` HTTP `ML-05`, `ML-06`, `ML-07`) | **`18 passed`** (`8/8` ML-05/06/07 + `10/10` safety) | Passed |
| **Patched Disposable Backend Full Regression** | `/tmp/ht_disposable_backend/customer_support/run_support_regression.py` | All existing 177 tests on patched disposable backend copy | **`177 passed`** (`30.32s`) | Passed |
| **Frozen Shopify Connector** | `./shopify/.venv/bin/python shopify/run_regression.py` | Offline contract & store regression | **`364 passed`** (`8.56s`) | Passed |
| **Frozen Engagement Package** | `(cd healthtribe_engagement && flutter test)` | Pure Dart/Flutter standalone suite | **`80 passed`** | Passed |
| **Care Intelligence Package** | `(cd healthtribe_care_intelligence && flutter analyze && flutter test)` | Standalone Dart/Flutter unit, security, contract, benchmark & accuracy suites | **`0` issues**, **`61 passed`** | Passed |
| **Care Intelligence Example App** | `(cd healthtribe_care_intelligence/example && flutter test)` | Example widget test | **`0` issues**, **`1 passed`** | Passed |
| **Web Admin Plugin** | `(cd web_admin_customer_support && npm run typecheck && npm test && npm run build)` | TypeScript `tsc`, Vitest, Vite bundle | **`6 passed`**, `240.87 kB` bundle (`731ms`) | Passed |
| **Host Flutter Analyzer** | `(cd Health-Tribe-App-integration && flutter analyze --no-fatal-infos)` | Integrated host static analysis | **`0` errors/warnings** (`1` pre-existing `info` at `run_route_preview.dart:215:3`) | Passed |
| **Host Care + ML + CTA + Fallback Subset (`16` targets)** | `flutter test` across `customer_support_care_test`, `customer_support_care_ml_integration_test`, `customer_support_host_integration_test`, `shared_support_engagement_reconciliation_test`, `phase7_security_lifecycle_test`, `engagement_integration/`, Klik, Meal & HealthSync | Mocked `CareTransport` + `ProviderScope` + `CustomerCarePage` widget tree (`8/8` ML+CTA tests) | **`101 passed`** | Passed |
| **Live Local FastAPI Care HTTP E2E** | `qa_tools/local_support_ref_server.py` (`uvicorn` on `127.0.0.1`) + `test/customer_support_local_backend_e2e_test.dart` | **Real loopback HTTP** (`CARE-E2E-01`..`CARE-E2E-10`) | **`10/10` passed** (`15s`) | Passed |
| **Full Host Flutter Suite Sweep (`-j 2`)** | `(cd Health-Tribe-App-integration && flutter test -j 2 --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000)` | All host Flutter test suites combined | **`715 passed, 1 skipped, 17 pre-existing failures`** (`1m56s`) | Zero new regressions |
| **Frozen Archive Integrity** | SHA-256 check vs `01_Shopify_Connector_Source.zip` & `02_Customer_Support_Backend_Source.zip` | Cryptographic file verification | Shopify **`270/270`**, Support **`176/176` matched** (`0` modified) | Verified |

---

## 2. Extended Intent & Top-5 CTA Accuracy Evaluation (Section 8)
Measured across **`660`** held-out synthetic multilingual + challenge fixtures (`english_messages.json` `200`, `hindi_messages.json` `150`, `hinglish_messages.json` `250`, `v1_2_heldout_challenge_set.json` `60`) in [top5_cta_and_safety_eval_test.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/test/multilingual/top5_cta_and_safety_eval_test.dart):

| Metric | Measured Value | Notes |
|---|---|---|
| **Top-1 Intent Accuracy** | **`89.39%`** (`0.8939`) | Deterministic rule engine without probability calibration |
| **Top-3 Hit Rate** | **`90.76%`** (`0.9076`) | First 3 ranked non-negated journeys |
| **Top-5 Hit Rate** | **`90.76%`** (`0.9076`) | Max 5 CTAs returned (zero padding) |
| **Average Relevant CTA Count** | **`1.0258`** | Proves non-padded relevant suggestions (`<= 5`) |
| **No-Match Fallback Rate** | **`7.58%`** (`0.0758`) | Handled by `"Something else"` / clarification fallback |
| **Irrelevant / Incorrect CTA Rate** | **`11.52%`** (`0.1152`) | Secondary non-matching CTAs across multi-keyword messages |
| **Safety Escalation Recall** | **`100.0%`** (`55/55`, `1.0`) | Zero false negatives across EN/HI/Hinglish/clause-negation & 4,000-char tail fixtures |

*(Prior V1.2 split metrics remain valid and verified in the same suite run: EN `200` `macro_f1=0.9061`, HI `150` `macro_f1=0.9079`, Hinglish `250` `macro_f1=0.9708`, Entity `37/37` `P=1.0 R=1.0`.)*

---

## 3. Native Mobile Release Gates (Pending Environment)
- iOS CocoaPods (`pod install`) succeeded in `275.8s` on integrated host `Health-Tribe-App-integration/ios/` keeping `google_mlkit_commons: 0.8.1` and `GoogleMLKit ~> 6.0.0`.
- Full `xcodebuild` iOS binary archive (`iOS 26.5` Platform SDK absent in Xcode `26.6`), Android release APK split-ABI (`Android SDK` and `android/gradlew` absent), and physical-device OCR/Barcode/offline/RSS benchmarks remain **pending release gates** prior to enabling `CareIntelligenceFeatureFlags.masterEnabled = true`.
