# Partner Demo Smoke & Regression Test Results

All checks below ran in `/Users/nirmalapanchole/health-tribe-partner-demo` **after the final code edits** (`HEAD 9971e4e2fab6c06a735e7b4c22199fb9a297427a`). Zero test assertions were relaxed or skipped.

---

## 1. Static Analysis & iOS Compilation / Signing

| Check | Command Summary | Result |
|---|---|---|
| Dart / Flutter Analyzer | `flutter analyze lib/` | **PASSED — 0 issues** (2.8s) |
| Signed iOS Debug Device Build | `flutter build ios --debug --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 ...` | **PASSED** (`Xcode build done. 66.7s`, signed by `Apple Development: Nirmala Panchole (95NB52V7GK)`, `TeamIdentifier=U3DL6N6NNL`) |

---

## 2. Backend Isolated QA & Partner Demo E2E Tests

| Suite | Result | Details |
|---|---|---|
| `Health-Tribe-App-device-qa/qa_server/smoke_test_partner_demo.py` | **PASSED (`PARTNER_DEMO_QA_SMOKE_ALL_PASSED`)** | Verified OTP login (`+919999999998` / `cust-partner-demo-1`), Discover filters, pre-seeded Cart -> Checkout -> simulated Razorpay verify -> 4th order created, 2 seeded Support tickets + valid IST callback slot booking, KliK `scan-food` (`qa_local_demo_simulator`), YAP `parse-voice` & `chat`, 7-day diary summary, 2 active Official Challenges, disabled running rewards (`is_reward_enabled: false`), Wallet `1000:1` transactions, Silver Club, and Gamification summary. |
| `qa_tools/tests/test_interactive_qa_auth_and_journeys.py` & `qa_tools/tests/test_hardening_boundaries.py` | **7 / 7 PASSED** | Verified QA session isolation, ticket/order/callback transitions, and customer/partner security boundaries. |

---

## 3. Flutter Widget, Integration & Visual Capture Suites

*(Executed with `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765` or `127.0.0.1:8765`.)*

| Suite | Passed | Failed | Scope Covered |
|---|---|---|---|
| `test/klik_stage1b_engines_and_security_test.dart` | **Included in 43** | 0 | KliK trends engine, pattern detection, meal planning, prompt sanitizer |
| `test/klik_stage1b_voice_and_camera_lifecycle_test.dart` | **Included in 43** | 0 | YAP voice sheet lifecycle, camera lifecycle, SharedML adapter |
| `test/klik_stage1b_widgets_and_goldens_test.dart` | **Included in 43** | 0 | Saved meals repeat flow, KliK Insights + `KliK it. YAP it. Track it.` tagline, 7-day plan & grocery list |
| `test/klik_stage1b_closure_verification_test.dart` | **Included in 43** | 0 | Saved meal retry idempotency, account switch session guards |
| `test/run_challenge_test.dart` | **Included in 43** | 0 | Outdoor run tracking, Hive route persistence, history & selfie states |
| *(Subtotal for 5 suites above)* | **43 / 43 PASSED** | **0** | Combined Run (`2f88270`) + KliK (`1d08992`) + YAP label verification |
| `test/customer_support_care_test.dart` | **Included in 53** | 0 | Care repository, ticket creation, safety routing |
| `test/customer_support_care_ml_integration_test.dart` | **Included in 53** | 0 | Shared ML runtime, top-5 CTAs, Product Discovery no-ticket return |
| `test/customer_support_host_integration_test.dart` | **Included in 53** | 0 | Contextual support entry points & Report a Bug preservation |
| `test/discover_product_journey_test.dart` | **Included in 53** | 0 | Product hub, filters, variants, cart, QA catalog mode |
| `test/discover_trending_highlights_test.dart` | **Included in 53** | 0 | Trending highlights / social Discover feed |
| *(Subtotal for 5 suites above)* | **53 / 53 PASSED** | **0** | Customer Support + Care ML + Discover Product Commerce |
| `test/discover_product_visual_capture_test.dart` (`CAPTURE_SCREENSHOTS=1`) | **1 / 1 PASSED** | **0** | Rendered 6 Discover Product PNG screenshots at 390×844 |
| `test/partner_demo_smoke_and_capture_test.dart` | **2 / 2 PASSED** | **0** | Verified `PartnerDemoSeeder` idempotency (3 saved meals, 2 general runs) + YAP sheet badge/tagline screenshot |

**Total Automated Flutter Verification:** **99 / 99 PASSED (0 failures)** in `demo/partner-iphone-ready`.

---

## 4. Known Limitations & Pending Device Verification

1. **Physical iPhone Walkthrough (`PENDING_FOUNDER_UAT`):** Build is compiled and signed on Mac (`build/ios/iphoneos/Runner.app`), awaiting founder confirmation before overwriting `com.healthtribe.app` on `Admin’s iPhone` (`00008120-000A4D2036C3A01E`).
2. **Simulated AI Inference (`qa_local_demo_simulator`):** Local QA mode uses deterministic simulated responses for KliK `/scan-food` and YAP `/parse-voice` & `/chat`; live Gemini keys are intentionally excluded from local QA assets.
3. **Pre-existing Unrelated Test Baseline Note:** Previously documented pre-existing unrelated test failures outside this demo scope (`challenges_integration_regression_test.dart`, `discover_challenges_cache_test.dart`, Web Admin 25 pre-existing TS errors) remain unmodified and tracked separately for post-demo canonical consolidation.
