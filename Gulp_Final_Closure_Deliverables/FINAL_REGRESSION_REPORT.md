# FINAL REGRESSION REPORT — UNIFIED KLIK, GULP SECURITY & SOCIAL CONSOLIDATION

**Release Candidate Tag:** `rc/unified-social-consolidation-20261218` (prior Gulp Security tag: `rc/gulp-security-uat-closure-20261218`)  
**Commits Tested:** Backend **`8ec6a8b`** | Flutter **`fd84ceb`** | Admin **`73a0a39`** (`8f0afde` + `trekAdminService` fix)  
**Database Target:** Isolated local PostgreSQL 17 `healthtribe_canonical_final_test` (migrations `20261218_01`..`20261218_04` applied cleanly)

---

## 1. Automated & Live Verification Matrix (All Executed on Final Committed Checkpoints)

| Layer | Command / Scope | Exact Outcome | Evidence Log (`test_evidence/`) | Status |
|---|---|---|---|---|
| **Backend PG17 Unified Regression** | `pytest -v` across **11 suites** (`test_buddy_social_discovery_links.py`, `test_buddy_ping_poke_e2e.py`, `test_trek_full_stack.py`, `test_gulp_hydration_closure.py`, `test_canonical_final_closure.py`, `test_stage3_dynamic_configuration.py`, `test_ucge_phase3_wallet.py`, `test_ucge_currency_config.py`, `test_ucge_final_closure.py`, `test_running_ucge_rewards.py`, `test_deployed_routes_v1_support_features.py`) | **`49 passed in 17.57s`** (`BACKEND_MAIN_EXIT=0`) | `backend_unified_pytest.log` (prior Gulp security baseline: `39/39` in `backend_security_and_regression.log`) | `IMPLEMENTED_AND_VERIFIED` |
| **Backend Cognito / Mobile OTP Behavior** | `pytest -v tests/test_aws_otp_mobile_behavior.py` (`LOCAL_AUTH_ENABLED=false`) | **`10 passed, 3 subtests passed in 0.36s`** (`BACKEND_OTP_EXIT=0`) | `backend_unified_pytest.log` | `IMPLEMENTED_AND_VERIFIED` |
| **PostgreSQL Migration Up / Down / Up** | Isolated PG17 temp DBs (`healthtribe_gulp_mig_test` for `20261218_02`, `healthtribe_social_mig_test` for `20261218_04`) | **`MIGRATION_04_ROUNDTRIP=OK`** (`_down.sql` -> `_up.sql`, temp DBs dropped cleanly) | `migrations/20261218_02..04_*.sql` | `IMPLEMENTED_AND_VERIFIED` |
| **Live FastAPI Two-Account Social & Security Smoke (`192.168.1.16:8891`)** | Two OTP-authenticated QA accounts (`qa_inviter_31` & `qa_recipient_32`): `@handle` search, invite link generation, HTML landing `200`, download click, self-redeem rejection (`400`), resolve (`200`), redeem `PENDING_SENT` (`REQUEST_CREATED`), duplicate idempotency (`ALREADY_PENDING`), accept (`ACCEPTED`), Ping Trek (`201`), Poke empty prior to mutual consent (`items: []`), link revoke -> `REVOKED` + cleanup (`remaining_qa_invites: 0`) | **All assertions passed against live PG17 backend** (`0` synthetic QA invites remaining) | `live_social_two_account_e2e.log` (plus Gulp security checks in `live_security_and_db_checks.log`) | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Static Analysis** | `flutter analyze` across social discovery, invite share sheet, profile, `buddies_screens.dart`, Trek & shared deep-link services (10 targets) | **`No issues found! (ran in 3.2s)`** (`FLUTTER_ANALYZE_EXIT=0`) | `flutter_unified_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Application Regression** | `flutter test -j 1 --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891` across **19 suites** (`social_discovery_invite_test.dart`, `buddy_ping_poke_e2e_test.dart`, `trek_feature_test.dart`, `gulp_hydration_integration_test.dart`, `user_profile_private_unfollow_race_test.dart`, all 5 `stage4a_*`, `founder_uat_closure_test.dart`, `p0_ai_quality_regression_test.dart`, `tribe_matching_onboarding_test.dart`, `shared_support_engagement_reconciliation_test.dart`, 3 `engagement_integration/*`, `customer_support_care_ml_integration_test.dart`, `customer_support_care_test.dart`) | **`+139: All tests passed!`** (`FLUTTER_APP_EXIT=0`) | `flutter_unified_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Flutter Engagement & Care Packages** | `flutter test` in `packages/healthtribe_engagement` and `packages/healthtribe_care_intelligence` | **Engagement `80/80` passed**, **Care Intelligence `62/62` passed** (`exit 0`) | `flutter_unified_regression.log` & `flutter_packages_regression.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Web Admin Typecheck, Vitest & Build** | `npx tsc --noEmit && npm test -- --run && npm run build` | **Typecheck `exit 0`, Vitest `15 files / 87 tests passed`, Vite build `✓ built in 8.60s`** (`ADMIN_BUILD_EXIT=0`) | `admin_vitest_and_build.log` | `IMPLEMENTED_AND_VERIFIED` |
| **Playwright Live Admin UI (Gulp + Buddy Funnel + Trek Ops)** | Isolated headless Chrome against `http://127.0.0.1:4176` & `http://127.0.0.1:8891` (logged in via seeded Admin `+919800001123`) | **`Buddy Invitation Funnel & Link Acquisition` verified (`hasBuddyFunnel: true`), `Trek Ops` verified (`hasTrekContent: true`), `0` pageErrors, `0` HTTP 5xx** (Gulp Maker-Checker `v2` flow also verified in `01..04`) | `playwright_social_admin_uat.log` + `screenshots/01..06.png` | `IMPLEMENTED_AND_VERIFIED` |
| **iOS Release-Flavor Dev Install** | `flutter build ios --release --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891` + `xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8` | **Built `Runner.app` (217.2MB), installed in-place (`databaseSequenceNumber: 9828`, existing device data preserved)** | Device UAT steps remain for founder | `PENDING_FOUNDER_UAT` |

---

## 2. Clean Post-Test Local Database State

- `healthtribe_canonical_final_test` has migrations `20261218_01`..`20261218_04` applied (`113/113` profiles populated with unique `@username` / `public_id`).
- Synthetic QA invite/buddy rows created during live smoke tests were deleted cleanly (`remaining_qa_invites: 0`, `gulp_hydration_profiles` remaining rows: `0`).
- Published campaign state preserved safely: `gulp_reward_campaigns` `v1` (`rewards_payout_enabled = false`, `alerts.enabled = false`) and `buddy_ping_poke_policies` `v1` (`rewards_enabled = false`).
