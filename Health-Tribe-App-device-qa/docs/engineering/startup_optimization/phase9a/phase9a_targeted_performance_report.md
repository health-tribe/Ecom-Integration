# Health Tribe — Phase 9A Targeted Performance Report

## 1. Executive Summary

Phase 9A addressed only the three runtime bottlenecks identified in Phase 9 on `24116RNC1I` (`8db987af`, Android 16 / API 36, 3.5 GB RAM, 60 Hz display, `com.healthtribe.app`, `--profile`, `FLAVOR=dev`, `http://192.168.1.15:8000`, Git baseline `dece2e3eb491677401e6143d04d3de7d16559eb8`):

1. **Cold Startup Critical Path:** Cold interactive `DiscoverPage` median improved from **4,210.5 ms** to **3,680.5 ms** (**-530.0 ms / -12.59%**, `p90`: `4,511.4 ms` -> `4,327.0 ms`), `profile_ready` improved from **2,934.5 ms** to **2,506.5 ms** (**-428.0 ms**), and `bottom_nav_ready` improved from **3,332.0 ms** to **3,033.5 ms** (**-298.5 ms**). The `< 2,000 ms` target remains unachievable on this hardware without backend bootstrap changes because Android Keystore (`FlutterSecureStorage`) serializes local credential/profile reads (~2.04s) and Discovery still requires a sequential `filters` -> `content` round trip (~645 ms).
2. **Duplicate Push Registration:** Eliminated `3x` startup `POST /api/push/register` calls. Measured cold-start count is now **0–1** (`0.0` median, `1.0` max, **0 duplicates**), backed by **3/3** passing unit tests in [phase9a_push_registration_test.dart](../../../../test/phase9a_push_registration_test.dart).
3. **`DiscoverPage` Raster Bottleneck:** Eliminated redundant `ClipRRect` layers and added `cacheWidth: 320` decode bounds on `DiscoverChallengeCard` images. Sustained-scroll raster time dropped from `17.28–22.70 ms` p50 (`23.53–25.42 ms` p90, `40–60` missed frames/60) to **9.75–10.90 ms p50** (**12.72–15.45 ms p90**, **0–1** missed raster frames/60) across scroll batches 3–7, meeting the `16.67 ms` (60 Hz) budget.

---

## 2. Instrumentation Validation & Corrections (Task 1)

- **Fixed `_inflight` Counter Leak:** Added `PerfProbe.httpEnd` on `DioClient.onError` (and offline cache fallback) plus `finally` in `ApiService` so failed/404/cancelled requests always decrement `_inflight`.
- **Recomputed Actual Peak Concurrency:** Using `[start_ms, start_ms + dur_ms]` overlap intervals, actual startup peak concurrency is **3.5** median (`p90: 4.1`, max `5`), confirming Phase 9's `7–10` peak was inflated by unleaked 404s (`/api/v1/challenges`, `/api/config/features`, `/api/v1/me/tribe-matches`).
- **Frame Deadline Separation:** `PerfProbe` now reports `ui_missed16`, `raster_missed16`, and `total_missed16` separately.
- **Historical Phase 1A Origin:** Removed the unsupported percentage improvement claim from [phase9_device_performance_report.md](../phase9/phase9_device_performance_report.md) while preserving all original Phase 9 measurements.

---

## 3. Before-and-After Comparison

Full table in [phase9a_before_after_benchmark.csv](./phase9a_before_after_benchmark.csv) and [phase9a_startup_critical_path.json](./phase9a_startup_critical_path.json).

| Metric | Phase 9 Before | Phase 9A After | Delta | Target Status |
| :--- | :---: | :---: | :---: | :---: |
| Cold `first_flutter_frame` (p50) | `164.5 ms` | `149.0 ms` | `-15.5 ms` | Tracked |
| Cold `first_raster_frame` (p50) | `177.0 ms` | `161.5 ms` | `-15.5 ms` | Tracked |
| Cold `profile_ready` (p50) | `2,934.5 ms` | `2,506.5 ms` | `-428.0 ms` | Improved |
| Cold `bottom_nav_ready` (p50) | `3,332.0 ms` | `3,033.5 ms` | `-298.5 ms` | Improved |
| Cold `discover_interactive` (p50) | `4,210.5 ms` | `3,680.5 ms` | `-530.0 ms (-12.6%)` | **FAIL** (`< 2,000 ms`) |
| Cold `discover_interactive` (p90) | `4,511.4 ms` | `4,327.0 ms` | `-184.4 ms` | Tracked |
| Warm Resume `am_total_time` (p50) | `221.5 ms` | `241.5 ms` | `+20.0 ms` | **PASS** (`< 1,000 ms`) |
| Duplicate `POST /api/push/register` | `3` per startup | `0–1` (`0` dupes) | `-2 to -3` | **PASS** |
| Sustained Scroll Raster (p50 / p90) | `17.28–22.70 / 23.53–25.42 ms` | `9.75–10.90 / 12.72–15.45 ms` | `~ -50%` | **PASS** (`< 16.67 ms`) |
| Memory PSS (Initial -> Post-BG) | `251.6 -> 280.9 MB` | `257.3 -> 286.1 MB` | `+5.2 MB` | **PASS** (no leak) |

---

## 4. Legacy API Cleanup Gate & Bounded 3-Run Smoke Verification

- **Legacy Challenge Callers (`GET /api/v1/challenges` & `GET /api/v1/challenges/enrollments`):**
  - Both endpoints are called by `RemoteChallengesRepository.getCatalog()` and `getEnrollments()` via `ChallengesCoordinator`.
  - **Duplicate Execution Eliminated:** `ChallengesCoordinator()` constructor previously called `_loadState()` immediately before `AuthController._markAuthenticated()` called `setAuthState()`, causing **2x** `/api/v1/challenges` and **2x** `/api/v1/challenges/enrollments` (4 calls). Deferring `_loadState()` to a microtask guarded by `_authStateExplicitlySet` in [challenges_coordinator.dart](../../../../lib/features/challenges/services/challenges_coordinator.dart) eliminated the duplicate startup load while preserving all 481 tests.
  - **Deferred Full Removal:** `ChallengesCoordinator` is still actively used by 15+ screens (`challenge_hub_page.dart`, `ongoing_challenge_page.dart`, `profile_challenges_tab.dart`, `tribe_rewards_screen.dart`, etc.), so removing the remaining `1x + 1x` calls is deferred until full `ChallengesCoordinator` -> V2 migration.
- **Remaining Dev-Backend 404s:**
  - `GET /api/config/features` (`FeatureFlagsNotifier.initIfNeeded()`) and `GET /api/v1/me/tribe-matches` (`OnboardingService.getSavedTribeMatches()`) are valid production/onboarding endpoints that return `404` on the local dev FastAPI backend and fail safe to defaults.
- **3-Run Smoke Check (`--profile`, `http://192.168.1.15:8000`):** Total startup HTTP requests **9–10** (`10, 10, 9`), with `0–1` `POST /api/push/register` (`200`), `1x` `GET /api/v1/challenges` (`404`), `1x` `GET /api/v1/challenges/enrollments` (`404`), `1x` `GET /api/challenges-v2/official/available` (`200`), `1x` `GET /api/discovery/filters` (`200`), `1x` `GET /api/discovery/filters/{id}/content` (`200`), `1x` `GET /api/v1/me/onboarding` (`200`), `1x` `GET /api/tribes/me` (`200`), `1x` `GET /api/config/features` (`404`), `1x` `GET /api/v1/me/tribe-matches` (`404`).
- **Offline & Memory Notes:** Offline returning-user cold launch was verified in Phase 9 (`discover_mount` `2,846 ms`) and Phase 9A (`discover_mount` `2,618.5 ms` p50 when offline during initial Wi-Fi-disabled run). Logout memory was NOT separately re-measured in Phase 9A (marked **NOT MEASURED**); post-BG/resume PSS was `286.1 MB`. Transition/initial scroll batches 1, 2, and 8 still showed `18–27` `raster_missed16` frames during image decode/upload.

---

## 5. Modified Files & Regression Verification

- **Modified Production Files:**
  - [perf_probe.dart](../../../../lib/core/utils/perf_probe.dart)
  - [dio_client.dart](../../../../lib/core/network/dio_client.dart)
  - [api_service.dart](../../../../lib/core/services/api_service.dart)
  - [token_vault.dart](../../../../lib/core/storage/token_vault.dart)
  - [main.dart](../../../../lib/main.dart)
  - [auth_controller.dart](../../../../lib/features/auth/domain/auth_controller.dart)
  - [auth_provider.dart](../../../../lib/core/services/auth_provider.dart)
  - [auth_switch_gate.dart](../../../../lib/features/auth/presentation/auth_switch_gate.dart)
  - [push_notification_service.dart](../../../../lib/core/services/push_notification_service.dart)
  - [challenges_coordinator.dart](../../../../lib/features/challenges/services/challenges_coordinator.dart)
  - [discover_challenge_card.dart](../../../../lib/features/challenges/presentation/widgets/discover_challenge_card.dart)
- **New Tests:** [phase9a_push_registration_test.dart](../../../../test/phase9a_push_registration_test.dart) (**3/3 PASS**).
- **Full Suite & Static Analysis:** `flutter analyze` **0 issues**; `flutter test` **481 / 481 PASS** (61/61 files).

---

## 5. Remaining Bottlenecks & Recommendation for Phase 10

1. **Android Keystore Serialization (~2.04s):** `FlutterSecureStorage` serializes Keystore decryption on Android, limiting local `TokenVault` + `AuthProvider` cache hydration on 3.5 GB entry-level hardware.
2. **Discovery Waterfall (~645 ms):** `GET /api/discovery/filters` must complete before `GET /api/discovery/filters/{id}/content` can start. A backend `/api/discovery/bootstrap` endpoint (returning filters + default tab content in 1 round trip) is recommended for a future backend release.
3. **Recommendation:** **Proceed to Phase 10** for Android release sign-off (with iOS profiling/archive on macOS/Xcode and historical keystore rotation tracked as mandatory external gates).
