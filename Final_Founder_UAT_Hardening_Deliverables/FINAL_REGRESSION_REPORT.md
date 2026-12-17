# FINAL REGRESSION REPORT (POST-FINAL-EDIT)

All automated checks below were executed **after** the final source edits in Flutter (`8f0eb6da1c2a5f5403f096730bc0d07d8146ab72`) and Main/QA (`b4fa7424a00a10f19e70ed72fe31ac953ef763ca`).

---

## 1. Automated Verification Summary

| Suite / Command | Scope | Observed Result | Classification |
|---|---|---|---|
| `flutter analyze` | 9 modified Dart source/test files (`meal_planning_engine.dart`, `klik_chat_router.dart`, `klik_plan_export_service.dart`, `health_sync_service.dart`, `health_provider.dart`, `nutrition_service.dart`, `voice_logging_sheet.dart`, `health_data_sources_sheet.dart`, `founder_uat_closure_test.dart`) | **`0 issues`** (`2.4s`) | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| Targeted Flutter Regression (13 suites, `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765 -j 1`) | `founder_uat_closure_test.dart` (15 tests incl. offline sync reconciliation, versioned grocery isolation, unsafe calorie refusal, Devanagari PDF transliteration, manual vs automatic steps, zero energy & multi-source attribution, non-destructive source disable), `health_sync_test.dart`, `insight_card_resolver_test.dart`, `p0_ai_quality_regression_test.dart`, 5 `klik_stage1b_*` suites, `klik_camera_capture_flow_test.dart`, `running_stage1a_final_hardening_test.dart`, `official_challenge_hub_flow_test.dart`, `phase2_cache_security_test.dart` | **`95/95 passed`** (`35s`) | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| Care Intelligence (`healthtribe_care_intelligence`) | Full package test suite (`flutter test`) | **`62/62 passed`** | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| Engagement Engine (`healthtribe_engagement`) | Full package test suite (`dart test`) | **`80/80 passed`** | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| Python QA & Customer Support (`./shopify/.venv/bin/pytest -q ...`) | `qa_tools/tests/test_founder_uat_closure.py`, `qa_tools/tests/test_ai_quality_regression.py`, `qa_tools/tests/test_unified_qa_extensions.py`, `qa_tools/tests/test_interactive_qa_auth_and_journeys.py` (with `_ControlledIstBusinessClock` at `Wed 11:00 IST`), `customer_support/tests` | **`208 passed`** (`40.31s`, `0 failed`) | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| Protected QA Files SHA-256 Checksum Check | `qa_device_uat.db`, `qa_commerce_state.json`, `qa_forme_demo.json` | Unchanged before & after pytest | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |

---

## 2. Physical iOS Build, Install & Connectivity

- **Signed Build (`flutter build ios --profile`, team `U3DL6N6NNL`):** **`Runner.app` `230.1MB`** compiled cleanly in `60.4s` with `API_BASE_URL=http://192.168.1.16:8765`, `FLAVOR=dev`, and approved flags enabled.
- **Physical Device Installation:** Installed in-place onto **`Admin’s iPhone`** (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, bundle `com.healthtribe.app`, preserving existing device data) and launched cleanly.

---

## 3. Canonical Backend & External Dependencies

- **Canonical Backend (`canonical_repositories/backend` @ `4185520`):** Collection of `tests/test_stage3_dynamic_configuration.py` failed on `relation "event_outbox" does not exist` because upstream `612d7dc` mounts Support tables against `healthtribe_test`. Backend write ownership released to parallel backend agent via `BACKEND_OWNERSHIP_HANDOFF.md` (**`BACKEND_WRITE_OWNERSHIP_RELEASED`**).
- **Live Upstream Gemini Check:** Earlier runtime probe returned `503 Service Unavailable` (`PENDING_LIVE_GEMINI_API_AVAILABILITY`).
- **Physical Device Interactive UAT (`H-UAT-1`..`H-UAT-3`):** **`PENDING_FOUNDER_UAT`**.
