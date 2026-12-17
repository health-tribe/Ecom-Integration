# Health Tribe — Authenticated Physical-Device Benchmark & Profiling Guide

> [!IMPORTANT]
> **Baseline Status:** Automated unit, provider, and widget suites (**60/60 files**, **478/478 tests**) and release builds have passed, while **authenticated multi-run physical-device benchmarks remain BLOCKED** on authorized signed-in test credentials (and iOS builds remain blocked on Windows hosts without macOS/Xcode). Never substitute unauthenticated measurements or estimates for signed-in metrics.

---

## 1. Environment & Build Matrix

| Mode | Purpose | Required Command / Defines | Transport Security Behavior |
| :--- | :--- | :--- | :--- |
| **Production Profile Benchmark** | Closest runtime behavior to Play Store release with Flutter DevTools timeline enabled | `flutter run --profile -d <device_id> --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in` | HTTPS only (`Env.approvedProdHosts`: `api.healthtribe.co.in`), `main/AndroidManifest.xml` has `usesCleartextTraffic="false"` |
| **Local LAN HTTP Profile Testing** *(Optional Dev Backend Only)* | Physical-device testing against a local backend over Wi-Fi/ADB reverse | `flutter run --profile -d <device_id> --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://<LAN_IP>:8000` | Permitted only via `android/app/src/profile/res/xml/network_security_config.xml`; never ships in release APK/AAB |
| **Staging Profile Verification** | Pre-production HTTPS staging backend validation | `flutter run --profile -d <device_id> --dart-define=FLAVOR=staging --dart-define=API_BASE_URL=https://staging-api.healthtribe.co.in` | HTTPS public hosts only |
| **Production Release Artifact** | Play Store / sideload signed release verification | `flutter build apk --release --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in` | Stripped release manifest (`usesCleartextTraffic="false"`), R8 minified, zero cleartext HTTP |

---

## 2. Pre-Benchmark Device Preparation

1. Confirm device USB debugging (`adb devices`) and disable battery-saver throttling on the test device.
2. Install the `--profile` APK built against `FLAVOR=prod`:
   ```bash
   flutter build apk --profile --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in
   adb install -r build/app/outputs/flutter-apk/app-profile.apk
   ```
3. Launch the app once, sign in with the authorized test account containing realistic data (joined Official Challenge, Tribe match, Discovery tabs, Stories), verify biometric lock settings, and allow `OnboardingRoutingSnapshot` (`7`-day TTL) + Discovery initial cache to populate.
4. Close the app completely so the returning-user `SecureStore` session + snapshot are persisted on disk.

---

## 3. Reproducible 10-Run Cold & Warm Startup Protocol

### A. Android Cold Start (10 Measured Iterations + 1 Uncounted Warmup)

Record for **each** of runs 1–10:
```bash
# Force-stop cleanly (do NOT clear app data, so returning-user snapshot & TokenVault remain intact)
adb shell am force-stop com.example.healthtribe

# Launch and capture Android ActivityManager TotalTime + WaitTime
adb shell am start -W -n com.example.healthtribe/.MainActivity
```

For Flutter DevTools / Dart VM timeline verification (`flutter run --profile` or `flutter attach --profile`):
- Measure and record from DevTools **Performance** tab and logs:
  1. **TTFD / First Frame** (`FlutterFirstFrame`): Android Activity launch -> first Flutter frame rendered.
  2. **Auth-to-Interactive (`BottomNavShell`)**: First frame -> interactive `DiscoverPage` with catalog & dynamic filters visible.
  3. **Startup HTTP Request Count**: Intercept/log total HTTP calls during the first `3s` of cold start:
     - `POST /api/auth/refresh` (only when access token requires refresh; max `1`)
     - `GET /api/v1/account/status` (`1` lifecycle gate call)
     - `GET /api/v1/challenges` (`1` single-flight call; `0` overview prefetches)
     - `GET /api/v1/discover/...` (single-flight active tab request; `0` Series calls while `discoverSeriesProgramsEnabled == false`; `0` background `StoryProvider` fetches while dynamic filters exist)
     - `OnboardingRevalidationCoordinator`: **0 blocking onboarding calls** before UI render; non-blocking background revalidation after interactive home settles.

### B. Android Warm Resume & Background Lock Return (10 Iterations)

1. Press Home (`adb shell input keyevent KEYCODE_HOME`), wait `2s`, resume app (`adb shell am start -n com.example.healthtribe/.MainActivity`) across 10 iterations while recording transition latency and `AppStateLock` concealment (`0ms` sensitive-surface concealment on lock/logout).

### C. iOS Physical Device Profiling (Requires macOS + Xcode)

1. Connect physical iPhone (Release-like `--profile` mode):
   ```bash
   flutter run --profile -d <ios_device_id> --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in
   ```
2. Attach Xcode **Instruments -> App Launch** + **Core Animation / Time Profiler** alongside Flutter DevTools (`flutter attach --profile`) over 10 cold kills and 10 warm resumes.

---

## 4. `DiscoverPage` Scroll, Image Memory & Network Stress Capture

With DevTools attached to the `--profile` build:
1. Open the **Performance** overlay / Timeline + **Memory** view (`--profile`).
2. Scroll `DiscoverPage` continuously through **all dynamic filter tabs**, Official Challenge cards, and Stories for `30s`.
3. Rapidly switch between filter tab A -> B -> C -> A (verifying zero stale images or `no-store` leakage and single-flight cancellation).
4. Record:
   - UI thread median (`p50`), `p90`, and worst-case (`max`) build+layout frame time (`ms`).
   - Raster thread median (`p50`), `p90`, and worst-case (`max`) frame time (`ms`).
   - Missed frames >`16.6ms` (60Hz) and >`8.3ms` (120Hz).
   - Peak Dart Heap + ImageCache MB (`<= 640x640` / `320x320` decoded bounds on cards).

---

## 5. Acceptance Targets & Reporting Template

Record actual median (`p50`), `p90`, worst-case (`max`), sample size (`n=10`), device model, OS version, and git revision in the release sign-off table:

| Metric | Acceptance Target | Historical Pre-Phase 7A Baseline (`24116RNC1I`) | Signed-In Phase 8D Result (Fill During QA) |
| :--- | :--- | :--- | :--- |
| Cold Start TTFD (`sample_size=10`) | Track median / `p90` / worst-case (regression vs historical baseline) | `1,169.9 ms` (`n=1`, unauthenticated) | `PENDING AUTHENTICATED DEVICE RUN` |
| Blocking Onboarding Calls on Trusted Snapshot | `0` blocking calls prior to `BottomNavShell` | `0` (verified in widget tests) | `PENDING AUTHENTICATED DEVICE RUN` |
| Challenge Overview Prefetches at Startup | `0` | `0` (verified in widget tests) | `PENDING AUTHENTICATED DEVICE RUN` |
| `DiscoverPage` Scroll `p90` / Worst-Case Frame Time | `p90 < 16.6 ms` (60fps target) | Not measured | `PENDING AUTHENTICATED DEVICE RUN` |
| Logout / Biometric Concealment | `0 ms` outgoing exposure | `0 ms` (verified in widget tests) | `PENDING AUTHENTICATED DEVICE RUN` |
