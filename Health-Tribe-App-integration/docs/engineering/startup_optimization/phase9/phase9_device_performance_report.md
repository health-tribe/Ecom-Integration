# Health Tribe — Phase 9 Physical-Device Performance Report

## 1. Executive Summary

- **Target Device:** `24116RNC1I` (`8db987af`), Android 16 (API 36), `arm64-v8a`, 3.5 GB RAM (`3,665,248 kB`), 60 Hz active display (`16.67 ms` frame budget).
- **Application & Git Baseline:** `com.healthtribe.app` (`1.0.16+19`, launcher `.MainActivity`), Git `dece2e3eb491677401e6143d04d3de7d16559eb8` (`aws-production-migration` / tag `phase8d-engineering-freeze`).
- **Build & Backend:** `--profile` build (`FLAVOR=dev`, `API_BASE_URL=http://192.168.1.15:8000` per user instruction and local FastAPI verification; production `--profile` APK `242.8 MB` also built and verified against `https://api.healthtribe.co.in` prior to local dev launch).
- **Cold Start (`n=10` measured + 1 warmup):**
  - Android `ActivityManager TotalTime`: **1,892.5 ms** median (`p90: 2,103.5 ms`, range `1,759–2,126 ms`).
  - First Flutter Frame: **164.5 ms** median (`p90: 180.4 ms`).
  - First Rasterized Frame: **177.0 ms** median (`p90: 192.8 ms`).
  - Time to Interactive `DiscoverPage`: **4,210.5 ms** median (`p90: 4,511.4 ms`, min `3,381 ms`, max `4,650 ms`) — **FAIL** vs `< 2,000 ms` target.
- **Warm Resume (`n=10` measured):**
  - `ActivityManager TotalTime` (`LaunchState: HOT`, 10/10 PID retained): **221.5 ms** median (`p90: 235.8 ms`, range `200–279 ms`), **0** API calls on resume — **PASS** vs `< 1,000 ms` target.
- **Startup API Workload:**
  - Total startup HTTP calls (`n=10`): median **9.0** (`mean: 9.1`, `p90: 10.0`), peak concurrency **7.0** (`p90: 9.1`, `max: 10`).
  - Discover-specific calls: **1** challenge catalog (`GET /api/challenges-v2/official/available`), **1** Discovery filters (`GET /api/discovery/filters`), **1** active filter content (`GET /api/discovery/filters/{id}/content`), **0** Series calls, **0** legacy story-feed calls, **0** blocking onboarding calls.
  - Confirmed duplicate: `POST /api/push/register` fired **3 times** during startup (`id=6, 7, 8`).
- **Rendering (`DiscoverPage`, 60 Hz / `16.67 ms`):**
  - UI thread: **0.58–1.54 ms** median (`p90: 0.74–5.21 ms`, `max: 13.43 ms`) — **PASS**.
  - Raster thread (Impeller Vulkan): **17.28–22.70 ms** median during continuous/rapid scroll (`p90: 23.53–25.42 ms`), **8.12–9.78 ms** median during filter/tab switching — **FAIL** on sustained scroll raster budget.
- **Memory (`dumpsys meminfo`):**
  - Initial `251.6 MB` PSS -> `DiscoverPage` entry `259.9 MB` -> Extended scroll `258.1 MB` -> 10 filter switches `276.7 MB` -> Bottom-nav switches `246.0 MB` -> Background/resume `280.9 MB`. Bounded `Dalvik Heap` (`12.3–15.1 MB`) and `Native Heap` (`30.9–33.4 MB`).
- **iOS Verification:** **BLOCKED** (Windows host; requires macOS + Xcode + physical iPhone).

---

## 2. Device & Environment Verification (Task 1)

| Property | Verified Value |
| :--- | :--- |
| Device Model | `24116RNC1I` (`8db987af`) |
| Operating System | Android 16 (API 36) |
| CPU Architecture | `arm64-v8a` |
| Total / Available RAM | `3,665,248 kB` (~3.50 GB) / `1,104,472 kB` (~1.05 GB) |
| Display & Refresh Rate | `720 x 1640`, active `60.0 Hz` (`16.67 ms` budget; supports 60/90/120 Hz) |
| Battery / Saver | `94%` (USB powered), Battery Saver `OFF` (`low_power=0`) |
| Thermal State | Nominal (`Thermal Status: 0`; battery `30.0°C`, GPU `44.9°C`, CPU `48.3–52.3°C`) |
| Network | Cellular LTE (`MOBILE[LTE] CONNECTED`, `jionet`) / LAN `192.168.1.15:8000` |
| Flutter / Dart | Flutter `3.47.6` (stable, `5fc346839b`), Dart `3.13.5`, DevTools `2.60.0` |
| Application ID & Activity | `com.healthtribe.app` / `com.healthtribe.app/.MainActivity` |
| Application Version | `1.0.16+19` |
| Git Revision | `dece2e3eb491677401e6143d04d3de7d16559eb8` (`phase8d-engineering-freeze`) |

---

## 3. Authenticated Cold Startup Benchmark (`n=10` + 1 Warmup, Task 5)

Percentile method: **Hyndman & Fan Type 7 (R-7 linear interpolation)**. Full per-run data in [phase9_cold_start_benchmark.csv](./phase9_cold_start_benchmark.csv) and [startup_performance_phase9.json](./startup_performance_phase9.json).

| Milestone | Min (ms) | Median / p50 (ms) | Mean (ms) | p90 (ms) | Max (ms) | StdDev (ms) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| Android `ActivityManager TotalTime` | 1,759 | 1,892.5 | 1,923.1 | 2,103.5 | 2,126 | 142.57 |
| First Flutter Frame (`first_flutter_frame`) | 147 | 164.5 | 165.9 | 180.4 | 193 | 13.91 |
| First Rasterized Frame (`first_raster_frame`) | 163 | 177.0 | 181.4 | 192.8 | 200 | 11.12 |
| Secure Storage Ready (`secure_storage_ready`) | 1,215 | 1,311.5 | 1,324.3 | 1,390.7 | 1,514 | 82.00 |
| Session Restoration Done (`session_restore_done`) | 1,532 | 1,900.5 | 1,848.4 | 1,998.8 | 2,123 | 178.89 |
| Profile Ready (`profile_ready`) | 2,506 | 2,934.5 | 2,875.7 | 3,199.1 | 3,227 | 261.34 |
| Onboarding Snapshot Resolved (`stage=home`) | 2,791 | 3,331.0 | 3,238.0 | 3,567.2 | 3,596 | 289.16 |
| `BottomNavShell` Ready (`bottom_nav_ready`) | 2,791 | 3,332.0 | 3,238.3 | 3,567.2 | 3,596 | 289.08 |
| `DiscoverPage` Mount (`discover_mount`) | 2,792 | 3,332.5 | 3,239.4 | 3,569.2 | 3,598 | 289.30 |
| Discovery Filters Ready (`discovery_filters_ready`) | 3,100 | 3,811.0 | 3,657.0 | 3,882.9 | 3,918 | 311.83 |
| First Useful Content (`discover_first_useful_content`) | 3,372 | 4,193.5 | 4,107.3 | 4,491.9 | 4,626 | 376.37 |
| Interactive `DiscoverPage` (`discover_interactive`) | 3,381 | 4,210.5 | 4,122.8 | 4,511.4 | 4,650 | 378.90 |

All 10 measured runs completed with `result=authenticated` and `stage=home` without token refresh (`0` runs required refresh).

---

## 4. Warm Resume Benchmark (`n=10`, Task 6)

Full per-run data in [phase9_warm_start_benchmark.csv](./phase9_warm_start_benchmark.csv).

- **Process Retention:** `10 / 10` runs retained the same PID (`LaunchState: HOT`).
- **Resume Latency (`am_total_time_ms`):** Min `200 ms`, **Median `221.5 ms`**, Mean `223.9 ms`, **`p90` `235.8 ms`**, Max `279 ms`, StdDev `21.72 ms`.
- **Network / Auth / Provider Activity on Resume:** `0` API calls, `0` auth restoration calls, `0` duplicate challenge or `StoryProvider` initializations, `0` splash replays.

---

## 5. Startup API Workload (Task 7)

Representative trace in [phase9_api_request_trace.csv](./phase9_api_request_trace.csv) (`RUN_1`, 10 total calls, peak concurrency `7`):

- **Discover-related calls (3):**
  1. `GET /api/challenges-v2/official/available` (1 call, `155 ms`, `200`, `dio`) — `0` overview prefetches.
  2. `GET /api/discovery/filters` (1 call, `476 ms`, `200`, `dio`).
  3. `GET /api/discovery/filters/{id}/content` (1 call, `355 ms`, `200`, `dio`).
- **Non-blocking / Background / Global calls (7):**
  - `POST /api/push/register` (**3 calls**, `id=6, 7, 8`, `api_service`, `200`) — duplicate startup registration.
  - `GET /api/config/features` (1 call, `210 ms`, `404` on dev backend).
  - `GET /api/v1/me/onboarding` (1 call, `540 ms`, `200`, non-blocking background revalidation after `BottomNavShell`).
  - `GET /api/v1/me/tribe-matches` (1 call, `87 ms`, `404` on dev backend) & `GET /api/tribes/me` (1 call, `362 ms`, `200`).
- **Verified Zero-Call Rules:** `0` Series calls (`/api/v1/series`), `0` legacy `StoryProvider` feed calls, `0` blocking onboarding calls before `BottomNavShell`.

---

## 6. `DiscoverPage` Rendering, Memory, Offline & Historical Comparison (Tasks 8–13)

- **Rendering ([phase9_frame_performance.csv](./phase9_frame_performance.csv)):** Across 11 batches (660 frames), UI thread stayed fast (`p50` `0.58–1.54 ms`, `p90` `0.74–5.21 ms`, `max` `13.43 ms`). Raster thread exceeded `16.67 ms` during continuous/rapid scroll (`p50` `17.28–22.70 ms`, `p90` `23.53–25.42 ms`), then dropped to `p50` `8.12–9.78 ms` during filter/tab switches. `dumpsys gfxinfo` reported `101` Android frames (`5.94%` janky, `50th: 32ms`, `90th: 48ms`).
- **Memory ([phase9_memory_profile.csv](./phase9_memory_profile.csv)):** `251.6 MB` (initial) -> `259.9 MB` (Discover entry) -> `258.1 MB` (post-scroll) -> `276.7 MB` (post-10 filter switches) -> `246.0 MB` (post-bottom-nav switches) -> `280.9 MB` (post-BG/resume). No unbounded heap growth.
- **Offline Returning-User Launch (Task 10):** With Wi-Fi and cellular data disabled, cold launch restored session (`1,661 ms`), resolved `OnboardingRoutingSnapshot` (`stage=home` at `2,845 ms`), and mounted `BottomNavShell` + `DiscoverPage` (`2,846 ms`) without indefinite splash deadlock.
- **Local Dev Connectivity (Task 11):** Verified `--profile` `FLAVOR=dev` against `http://192.168.1.15:8000` over LAN.
- **Historical Phase 1A Comparison (Task 13):** Historical `24116RNC1I` unauthenticated baseline (`n=1`) was `1,169.925 ms` first Flutter frame / `1,188.821 ms` first rasterized frame. Current `n=10` authenticated profile `first_flutter_frame` from `main_start` is **`164.5 ms`** median and `first_raster_frame` is **`177.0 ms`** median. Because the Phase 1A timing origin (native launch / DevTools timeline) differs from Phase 9's Dart `main_start` origin and `n=1` unauthenticated scope, comparative improvement is marked **NOT MEASURED** (absolute values reported separately without a percentage reduction claim).
