# Health Tribe — Consolidated Pre-Admin Hardening Engineering Review

**Date (UTC):** `2026-12-16T10:46:52Z`  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations/`  
**Status:** **ACCEPTED FOR LOCAL WEB ADMIN (`Phase 5A`) WORK** — All Customer Support backend hardening (`148/148`), Flutter Customer Care (`CARE-01..07`), Engagement (`ENG-01..08`), shared-file reconciliation (`5/5`), live local FastAPI Care E2E (`9/9`), standalone `healthtribe_engagement` (`80/80`), `shopify/` preservation (`364/364`, `281/281` SHA-256 preserved), and Pyrefly static analysis (`0` errors) pass cleanly. Production Engagement remains disabled (`enabled: false`, `liveBackendVerified: false`); `Phase 4B` (Advanced AI) and `Phase 5C` (PostgreSQL / Cognito / S3 / live Commerce cutover) remain gated.

---

## 1. Verified Pre-Admin Baseline Summary

| Surface | Verified Result | Source / Scope |
|---|---|---|
| `customer_support/` Backend Regression | **`148 / 148` passed** (`30` modules, `0` failed) | `customer_support/run_support_regression.py` |
| `customer_support/` Static Analysis | **`0` errors** (`1` pre-existing warning at `sqlite_reference.py:245`) | `pyrefly` (`Python 3.9.6`) |
| `customer_support/` API & Schema | **`159` HTTP operations across `134` paths**; **`50` SQLite tables**, `29` triggers, `70` indexes | Verified against `OPENAPI_IMPLEMENTED.json` & `qa_support_reference_v1.db` |
| `shopify/` Connector Preservation | **`364 / 364` passed** (`27` modules); **`281/281` file hashes preserved (`0` changes)** | `shopify/run_regression.py` vs `PRE_HARDENING_MANIFEST.json` |
| Standalone `healthtribe_engagement/` | **`80 / 80` passed** (`0` package code changes vs `Health-Tribe-App-integration/packages/healthtribe_engagement`) | `healthtribe_engagement/` |
| Flutter `flutter analyze` | **`0` errors, `0` warnings** (`1` pre-existing `info` in `lib/features/challenges/presentation/widgets/run_route_preview.dart:215`) | `Health-Tribe-App-integration/` |
| Flutter Customer Care + Engagement + Reconciliation | **`44 / 44` passed** (`0` failed: Care unit/widget/host + Engagement integration + `5` Coexistence + `3` Settings Bug Report) | Verified in this run (see verbatim log) |
| Flutter Live Local FastAPI Care E2E (`CARE-05`) | **`9 / 9` passed** (`0` failed; `CARE-E2E-01`..`CARE-E2E-09` on fresh disposable DB) | `test/customer_support_local_backend_e2e_test.dart` |
| Flutter Dev-Flavor Host Check | **`22 / 22` passed** (`0` failed: `api_environment_test.dart` + `ucge_dynamic_challenge_test.dart`) | `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000` |
| Flutter Full Host Regression (`post_hardening_flutter_test.txt`) | **`590` passed, `1` skipped, `38` failed** (vs baseline `148e1ac`: `548` passed, `1` skipped, `39` failed + `1` compile error) | **Zero regressions introduced** (compile error & bug-report tap resolved) |
| Seeded QA DB Preservation | **`support_reference.db` bit-for-bit intact** (`950,272` bytes, SHA-256 `79567fee6d4c6be088f489fd34d0f39aa2a1f4e93e134e8f71f1ab3ecadc219d`) | Disposable QA snapshot in `qa_support_reference_v1.db` |

---

## 2. Customer Support Backend Hardening (54-Scenario Individualization + Callback Hardening)

- **Individualized 54-Scenario Suite ([test_stage5_individual_scenarios.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_stage5_individual_scenarios.py)):**
  - Converted all **`45` executable standalone E2E scenarios** (`E2E-01`..`E2E-52` minus blocked/deferred) into independently parameterized pytest cases (`test_executable_stage5_scenario[E2E-..]`) on isolated temporary SQLite databases, asserting business effects, persisted DB rows, `audit_log` entries, RBAC boundaries, and idempotency keys per scenario.
  - Preserved **`9` blocked/deferred scenarios** (`test_blocked_or_deferred_stage5_scenario[E2E-..]`) with explicit fail-closed proofs (`6` canonical backend blockers `E2E-04`, `E2E-09`, `E2E-10`, `E2E-16`, `E2E-25`, `E2E-26` raising `CanonicalContractUnavailableError`; `3` deferred `E2E-35` partial DPDP legal-hold proof, `E2E-53` Phase 5C PG migration, `E2E-54` Phase 5C live refund execution). Exact breakdown included in `SCENARIO_54_BREAKDOWN.csv`.
- **Callback Hardening ([callback_service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/phase4c/callback_service.py) & [test_human_channels_and_callbacks.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_human_channels_and_callbacks.py)):**
  - Fixed verified gap in `HumanSupportService.record_callback_attempt`: now enforces `cb_cfg.max_attempts` from channel config and raises `ConcurrencyConflictError` when `cb.attempt_count >= max_attempts`.
  - Added `3` dedicated tests covering consent/ownership/duplicate payload checks, concurrent reschedule vs cancel OCC (`expected_row_version`) + append-only `callback_events` audit history, and `max_attempts` / disabled channel safety (`3 -> 6` tests in `test_human_channels_and_callbacks.py`).

---

## 3. Customer Care Flutter Closure Matrix (`CARE-01`–`CARE-07`)

| ID | Requirement | Resolution & Evidence |
|---|---|---|
| **CARE-01** | Verified contact reference (`no cref-*` client fallback) | Removed `'cref-${sha256...}'` fallback from `customerCareVerifiedContactProvider` in `lib/features/customer_support/providers/customer_support_providers.dart`; requires backend-supplied `profile['contact_ref']`/`profile['verified_contact_ref']` or fails closed (`null`) with customer-facing unavailable state (`customer_care_page.dart:1025-1031`, disabled submit `:1077`). Synthetic contacts restricted strictly to isolated test helpers. |
| **CARE-02** | Evidence upload security | Hardened `HostCareSignedUploader` in `lib/features/customer_support/data/host_care_adapters.dart`: enforces `defaultTrustedStorageHosts` (`storage/media/r2/uploads.healthtribe.co.in`), raw-URL traversal checks prior to `Uri.tryParse`, `approvedLocalOrigins` (test-only), exact `object_key` verification, `followRedirects: false` / `maxRedirects: 0` + explicit `3xx` block (`UNSAFE_REDIRECT`), and strips `Authorization` & `Cookie` headers. |
| **CARE-03** | API isolation | Replaced broad path-prefix matching in `HostCareTransport` (`host_care_adapters.dart`) with explicit `GET`/`POST` `RegExp` route-template allowlists from `OPENAPI_IMPLEMENTED.json`, rejecting `..`, `%2e`, `%2f`, `%5c`, `?`, `#`, `\`, `//`, wrong HTTP methods, and all `/admin/`, `/internal/`, `/partners/`, `/api/commerce/` routes. |
| **CARE-04** | Contextual navigation (`17` entry surfaces) | Added `SupportEntryWiringState` (`connected` vs `provisioned`), `SupportEntryContract`, `CustomerSupportNavigator.entryContracts` (`17` entries: `3` connected — `settingsSupport`, `notificationAction`, `deepLinkToken`; `14` provisioned non-intrusively without altering non-Support screens), and `isValidEntityId` in `lib/features/customer_support/presentation/support_navigation.dart`. |
| **CARE-05** | Independent HTTP E2E tests | Split single combined E2E test into **`9` independent HTTP tests** (`CARE-E2E-01`..`CARE-E2E-09`) in `test/customer_support_local_backend_e2e_test.dart`; verified `9/9` passing against local FastAPI reference server on fresh disposable SQLite DB. |
| **CARE-06** | Visual & font configuration | Preserved Figma tokens in `care_theme.dart` (`#14AE5C`, `22.0`, `FontWeight.w700`, corner radius `20.0`). Verified `pubspec.yaml:46,167-183` uses `google_fonts: ^8.0.2` with commented-out local `fonts:` block (no bundled `DMSans-*.ttf` asset files); native rendering not claimed without physical/emulator run. |
| **CARE-07** | Production boundaries | Preserved `Cognito` (`DEP-02`) and private `S3` signed storage (`DEP-07`) as `Phase 5C` blockers; zero local synthetic auth bypass in production code. |

---

## 4. Engagement Closure Matrix (`ENG-01`–`ENG-08`)

| ID | Requirement | Resolution & Evidence |
|---|---|---|
| **ENG-01** | Reward eligibility vs `upcoming_rewards` | Verified `HostRewardEligibilityParser` in `lib/core/services/engagement/host_read_adapters.dart:213-301` never infers claimability from `upcoming_rewards` or `is_reward_enabled`; requires explicit claimable state plus authoritative claim/eligibility ID. |
| **ENG-02..03** | 8 Canonical endpoints & local backend probe | Reconciled normalizers (`cart`, `activeCheckout`, `onboarding`, `rewards`, `challenges`, `wallet`); probed `http://192.168.1.15:8000` -> `Failed to connect to 192.168.1.15 port 8000` (`LOCAL_BACKEND_UNREACHABLE`). Reported blocked honestly with `liveBackendVerified: false`. |
| **ENG-04..06** | Scheduling, timezone, isolation & rollback | Verified in standalone `healthtribe_engagement` (`80/80` passed: timezone changes, quiet hours, daily quota, 2/24/72h recovery, account switch, orphaned notice reconciliation, `4,096` bounded eviction) and `Health-Tribe-App-integration/test/engagement_integration/` (`restoreProductionDefaults()`, disabled kill switch `enabled: false`, cross-account isolation). |
| **ENG-07** | `HostSupportSuppressionAdapter` | Created `lib/core/services/engagement/host_support_suppression_adapter.dart` and wired into `EngagementCoordinator`; distinguishes `unavailable`, `unknown`, `lookupFailed`, `unresolvedComplaint`, and `clear` states with freshness TTL (`_defaultFreshness = 5 minutes`) and privacy-safe `reasonCode`s only (zero raw/clinical/financial exposure); preserves neutral cart recovery on unknown when configured, suppresses claimable-reward nudges on unknown/unresolved complaints (`contract_verification_test.dart`). |
| **ENG-08** | `100` vs `1000` Silver-to-Gold discrepancy | Inspected canonical backend `reference/backend_extraction/.../services/wallet_service.py:19-22,78-110` (`DEFAULT_SILVER_PER_GOLD = 100` fallback, `SILVER_PER_GOLD = 1000` cutover, DB-driven `currency_configurations.silver_per_gold`) and `repositories/challenges.py:2524-2540` (server splits `gold_amount` & `silver_amount` dynamically). Updated `lib/features/challenges/domain/models/official_challenge_models.dart` (`silverPerGold`, `hasExplicitDenominationSplit`, optional `silverPerGold` in `formatUcgeReward`) instead of hardcoding `100` (`ENG-08` test passing). |

---

## 5. Shared Flutter File Reconciliation

| Shared Surface | Changes & Verification |
|---|---|
| `NotificationActionCoordinator` (`lib/core/services/notification_action_coordinator.dart`) | Partitioned local IDs (`[0..20000]` + `999999` Meal, `[700000..799999]` Support, `[800000..899999]` Challenges, `[900000..999000]` Engagement); tightened `dedupeKey` with `ticket_id`/`callback_id`/`token`; added support range & OneSignal `SUPPORT` payload routing before generic fallback; clears queued actions on logout/account switch (`test/shared_support_engagement_reconciliation_test.dart`). |
| `HostExternalNotificationInventory` (`lib/core/services/engagement/host_external_notification_inventory.dart`) | Explicitly added `IdRange(700000, 799999)` (`CustomerSupportNavigator`) and tagged `[700000..799999]` as `'customer_support'`. Engagement counts external notices for its own promo caps without ever cancelling, modifying, or suppressing Customer Support notifications. |
| `DeepLinkService` (`lib/core/services/deep_link_service.dart`) | Routes `/support/...` to `CustomerSupportNavigator.openFromContainer` which fails closed when `customerCareScopeProvider == null` or unauthenticated and reacts to account switches/logouts (`test/shared_support_engagement_reconciliation_test.dart`). |
| `AuthController` & `AccountLifecycleGate` (`lib/features/auth/`) | Notifies `EngagementCoordinator.onLoggedOut`/`onAuthenticated`/`onAccountLifecycleStatus` and `NotificationActionCoordinator.setAuthState`. Same-account token refresh keeps `DioClient.instance.sessionEpoch` stable; logout & account swap increment `sessionEpoch` cleanly (`test/shared_support_engagement_reconciliation_test.dart`). |
| `LocalCacheStore` (`HostCareDraftPersistence` vs `HostEngagementKvStore`) | Isolated key prefixes (`support:pending_draft:<accountId>` vs `engagement_v1_*`); Engagement account cleanup & rollback preserve Support drafts untouched. |
| `ReminderPreferencesService` & `SettingsPage` (`lib/features/settings/presentation/screens/settings_page.dart`) | `Settings -> Support` routed to `CustomerSupportNavigator.openFromSettings`; `Report a Bug -> IssueReportingPage` preserved (`3/3` passing in `issue_reporting_settings_test.dart`). |
| `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml` | Added local path deps `healthtribe_engagement` + `healthtribe_engagement_flutter` and excluded `packages/healthtribe_engagement/example/**` in `analysis_options.yaml`. Zero ML Kit or unapproved packages added. |

---

## 6. Host Regression Baseline vs Post-Hardening Classification

- **Baseline (`148e1ac`, `backups/baseline_148e1ac_test.txt`):** `548` passed, `1` skipped, `39` test failures + `1` compile failure (`api_environment_test.dart:187-188`).
- **Post-Hardening (`backups/post_hardening_flutter_test.txt`):** **`590` passed, `1` skipped, `38` failed**, **ZERO compile errors**:
  - **2 Baseline Defects Fixed (Test-Harness Only):**
    1. `test/api_environment_test.dart:187-188` — removed invalid `const` on non-const `ApiUserBlockService()`/`ApiUserMuteService()` constructors (now compiles cleanly; passes all `17/17` tests under `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000`).
    2. `test/issue_reporting_settings_test.dart:49` — added `await tester.ensureVisible(reportTile)` before tapping `'Report a Bug'` below 600px test viewport (`3/3` passing).
  - **Pre-Existing Host Failures Unchanged (38 remaining markers — Unrelated to Support/Engagement Integration, Documented Only):**
    - **`14` failures across `14` suites (`FormatException` under default `prod` flavor without `--dart-define=FLAVOR=dev`):** `api_environment_test.dart`, `challenges_p0_session_isolation_test.dart`, `challenges_p1_reactive_owner_test.dart`, `discover_challenges_cache_test.dart`, `dynamic_discovery_test.dart`, `official_challenge_hub_flow_test.dart`, `official_challenge_hub_widget_test.dart`, `official_challenge_join_test.dart`, `phase1a_challenges_startup_test.dart`, `phase1b_story_gating_test.dart`, `phase2_cache_security_test.dart`, `phase5_dynamic_discovery_test.dart`, `phase6_rendering_architecture_test.dart`, `ucge_dynamic_challenge_test.dart`.
    - **`24` pre-existing unrelated unit/widget test failures (identical to `148e1ac` baseline):** `bottomnavigation_test.dart` (3 — `LateInitializationError: Field 'dio'`), `challenge_hub_dynamic_test.dart` (4), `challenge_progress_ui_test.dart` (1), `challenges_integration_regression_test.dart` (1), `onboarding_unification_test.dart` (1), `phase7_security_lifecycle_test.dart` (1 — uninitialized Hive box), `rewards_challenges_mapping_test.dart` (1), `running_auth_session_isolation_test.dart` (3), `running_group2_group3_ui_test.dart` (1), `running_meal_widget_w2_test.dart` (1), `running_step3b3_3b5_test.dart` (3), `widget_setup_test.dart` (3).
    - **Integration-Introduced Regressions:** **`0` (`0` new failures relative to `148e1ac`).**

---

## 7. Modified / Added File Inventory vs Pre-Hardening Manifest

- **Pre-Hardening Snapshot:** `backups/pre_consolidated_hardening_20261216T101500Z/PRE_HARDENING_MANIFEST.json` (`1985` files -> `1988` current files).
- **Shopify Preservation:** **`281/281` hashes match (`0` modifications).**
- **Added Files (3):**
  - `Health-Tribe-App-integration/lib/core/services/engagement/host_support_suppression_adapter.dart`
  - `Health-Tribe-App-integration/test/shared_support_engagement_reconciliation_test.dart`
  - `customer_support/tests/test_stage5_individual_scenarios.py`
- **Modified Files (17):**
  - `Health-Tribe-App-integration/lib/core/services/engagement/engagement_coordinator.dart`
  - `Health-Tribe-App-integration/lib/core/services/engagement/host_external_notification_inventory.dart`
  - `Health-Tribe-App-integration/lib/core/services/notification_action_coordinator.dart`
  - `Health-Tribe-App-integration/lib/features/challenges/domain/models/official_challenge_models.dart`
  - `Health-Tribe-App-integration/lib/features/customer_support/data/host_care_adapters.dart`
  - `Health-Tribe-App-integration/lib/features/customer_support/presentation/support_navigation.dart`
  - `Health-Tribe-App-integration/lib/features/customer_support/providers/customer_support_providers.dart`
  - `Health-Tribe-App-integration/test/api_environment_test.dart`
  - `Health-Tribe-App-integration/test/customer_support_host_integration_test.dart`
  - `Health-Tribe-App-integration/test/customer_support_local_backend_e2e_test.dart`
  - `Health-Tribe-App-integration/test/engagement_integration/contract_verification_test.dart`
  - `Health-Tribe-App-integration/test/issue_reporting_settings_test.dart`
  - `customer_support/SUPPORT_MEMORY.md`
  - `customer_support/docs/SUPPORT_TEST_MATRIX.md`
  - `customer_support/domain/phase4c/callback_service.py`
  - `customer_support/run_support_regression.py`
  - `customer_support/tests/test_human_channels_and_callbacks.py`
- **Removed Files:** `0`

---

## 8. Remaining Blockers, Rollback & Local Web Admin Runbook

1. **Remaining External Blockers (`Phase 5C`):**
   - Canonical PostgreSQL schema/FKs (`DEP-01`), Cognito JWT/contact verification (`DEP-02`), canonical Commerce/Payments/Rewards/Diagnostics/Device adapters (`DEP-03..06`), private S3 signed evidence bucket + scanner (`DEP-07`), Email/SMS/WhatsApp/Push provider + KMS HMAC secret (`DEP-08`), canonical `admin_dependency`/`PartnerRegistryProvider` (`DEP-09`), live Shopify `2026-10` verification (`DEP-10`), and local backend `http://192.168.1.15:8000` (`LOCAL_BACKEND_UNREACHABLE` in this sandbox -> `liveBackendVerified: false`).
   - Commercial thresholds & policy defaults (`DEC-01`..`DEC-10`); bundled `DMSans-*.ttf` asset verification on device/emulator if offline font guarantees are needed (`CARE-06`).
2. **Engagement Rollback Procedure:**
   - Default shipping config keeps `EngagementCoordinator.instance.isMasterEnabled == false` (zero background/network/notification work). To roll back any test activation: call `await EngagementCoordinator.instance.restoreProductionDefaults();` (cancels Engagement range `[900000..999000]` only; preserves Customer Support `[700000..799999]`, Meal, Challenges, and Support drafts).
3. **Local Web Admin (`Phase 5A`) Startup Runbook (After Authorization):**
   - **Original Seeded Demo DB (untouched):** `backups/local_reference_support/support_reference.db` (SHA-256 `79567fee6d4c6be088f489fd34d0f39aa2a1f4e93e134e8f71f1ab3ecadc219d`). Always copy before write testing!
   - **Clean QA Disposable Run Example:**
     ```bash
     cp backups/pre_consolidated_hardening_20261216T101500Z/qa_support_reference_v1.db /tmp/admin_qa.db
     HT_SUPPORT_PORT=8765 HT_SUPPORT_REF_DB=/tmp/admin_qa.db ./shopify/.venv/bin/python /Users/nirmalapanchole/.gemini/antigravity/brain/0dc2e657-05dd-4d4c-b212-b8c089d0e052/scratch/local_support_ref_server.py
     ```
   - Admin endpoints served under `/api/v1/support/admin/...` (Group 1..16 OpenAPI contract `159` ops across `134` paths). Begin `Phase 5A` Web Admin UI work **only upon explicit authorization**.
