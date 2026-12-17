# FINAL REGRESSION REPORT (POST-FINAL-EDIT)

All checks below ran **after** the final source edits in `04073b01103e14dba60c3db45a353168c9f317f6` (Flutter) and `adaca5484c8f8900f162a8f9389c5fe27db5e456` (Main/QA).

---

## 1. Automated Verification Matrix

| Suite / Command | Scope | Result | Notes |
|---|---|---|---|
| `flutter analyze` | 14 modified source paths & service files | **`0 issues`** | Clean static analysis |
| Targeted Flutter Regression (13 suites, `-j 1`) | `founder_uat_closure_test.dart`, `health_sync_test.dart`, `insight_card_resolver_test.dart`, `p0_ai_quality_regression_test.dart`, `klik_stage1b_closure_verification_test.dart`, `klik_stage1b_review_findings_test.dart`, `klik_stage1b_engines_and_security_test.dart`, `klik_stage1b_voice_and_camera_lifecycle_test.dart`, `klik_stage1b_widgets_and_goldens_test.dart`, `klik_camera_capture_flow_test.dart`, `running_stage1a_final_hardening_test.dart`, `official_challenge_hub_flow_test.dart`, `phase2_cache_security_test.dart` | **`91/91 passed`** | Includes fix for headless `HiveError` leaks in `dio_client.dart` & `hive_service.dart` |
| Care Intelligence (`healthtribe_care_intelligence`) | Full package test suite | **`62/62 passed`** | Confirmed directly in test log |
| Engagement Engine (`healthtribe_engagement`) | Full package test suite | **`80/80 passed`** | Confirmed directly in test log |
| Customer Support Python (`./shopify/.venv/bin/pytest -q customer_support/tests`) | Full backend Customer Support suite | **`200 passed`** (`39.36s`) | Unchanged P0/safety/callback invariants |
| QA E2E Python (`test_founder_uat_closure.py`, `test_ai_quality_regression.py`, `test_unified_qa_extensions.py`) | Parts A/C/E/F closure & P0 AI API contracts | **`6 passed`** (`9.10s`) | Zero relaxed assertions |
| Interactive Auth & Shared Journeys (`test_interactive_qa_auth_roles_rotation_logout_and_shared_journeys`) | Run outside callback operating window (`19:29 IST`) | **1 failed due to IST window** | Callback attempt rejected cleanly with HTTP `400`: `"Normal callback execution is restricted to configured operating hours"` (09:00–18:00 IST policy intact) |

---

## 2. Protected QA State Integrity (SHA-256 Unchanged Before & After Runs)

- `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db`:
  `2abc7718e55c8eeb1b1df3014e603b4a5dacb05b4e32dd4eed4028ff957d389e`
- `Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json`:
  `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439`
- `Health-Tribe-App-device-qa/qa_server/qa_forme_demo.json`:
  `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f`

---

## 3. Physical iPhone Build & Live Gemini External Status

- **iOS Profile Build (`Runner.app`, `230.0MB`, `50.0s`, team `U3DL6N6NNL`):** Signed & installed in-place onto **`Admin’s iPhone`** (`43922FE0-1D3C-56AE-921E-F9B285256AD8`) pointed at `http://192.168.1.16:8765`, and launched (`com.healthtribe.app`).
- **Live Gemini Connectivity Check (`task-4397`):** `GEMINI_KEY_PRESENT: True LEN: 39` returned **`503 Service Unavailable`** (`PENDING_LIVE_GEMINI_API_AVAILABILITY`).
- **Physical Device UAT (`UAT-A`..`UAT-D`, `UAT-DEVICE-01`/`02`):** **`PENDING_FOUNDER_UAT`**.
