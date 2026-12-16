# Health Tribe — Phase 10 Package-Size Optimization & Verification Report

## 1. Artifact Provenance & Baseline Comparison

- **Baseline Tag:** `phase9a-performance-freeze` (`ead501fe7ea7f98f75b147fd73f41ce806dbc91c`), with two preserved pre-existing working-tree files (`lib/features/offers/presentation/widgets/discover_offer_card.dart` and `test/phase6_rendering_architecture_test.dart`) present during both baseline and final builds/tests.
- **Note on Phase 9A Universal APK Size:** The fresh Phase 9A baseline `assembleRelease` build (`113.5s`) produced `183,702,199` bytes (`175.19 MiB`), matching Phase 8D's historical universal APK size because Phase 9A changes were primarily `kProfileMode`-gated `PerfProbe` instrumentation (tree-shaken in `--release`) and minor Dart control-flow edits.
- **Full Provenance Table:** [phase10_artifact_provenance.csv](./phase10_artifact_provenance.csv)

| Artifact | Phase 9A Baseline | Phase 10 Final | Reduction | Final SHA-256 (prefix) |
| :--- | :---: | :---: | :---: | :--- |
| Universal Release APK | `183,702,199` B (`175.19 MiB`) | **`177,184,555` B (`168.98 MiB`)** | **`-6.22 MiB` (`-3.55%`)** | `64a29a149c4408df...` |
| ARM64 Release APK (`arm64-v8a`) | `90,511,789` B (`86.32 MiB`) | **`83,994,145` B (`80.10 MiB`)** | **`-6.22 MiB` (`-7.20%`)** | `7d030a6b6fa35c2f...` |
| ARMv7 Release APK (`armeabi-v7a`) | `81,623,773` B (`77.84 MiB`) | **`75,106,129` B (`71.63 MiB`)** | **`-6.22 MiB` (`-7.98%`)** | `0fb76f1f3d813634...` |
| x86_64 Release APK | `94,752,141` B (`90.36 MiB`) | **`88,234,497` B (`84.15 MiB`)** | **`-6.22 MiB` (`-6.88%`)** | `2062d4140d11ee22...` |
| Release AAB (`app-release.aab`) | `164,077,485` B (`156.48 MiB`) | **`156,990,033` B (`149.71 MiB`)** | **`-6.76 MiB` (`-4.32%`)** | `c5ea673625a678c3...` |

- **Estimated Compressed Play Store Download Size:** **Pending Google Play Console verification** (`bundletool` is not installed on this Windows host; `80.10 MiB` is the uncompressed/ZIP ARM64 split APK size, not the Play Store compressed download size).

---

## 2. Package-Size Breakdown & Implemented Optimizations

- **Dominant Contributors Retained for Active Features:**
  - Native libraries (`lib/x86_64`, `lib/arm64-v8a`, `lib/armeabi-v7a`: `libapp.so`, `libflutter.so`, `libmlkitcommonpipeline.so`, `libxeno_native.so`) and ML Kit `.tflite` models (`~9.0 MiB` compressed) for active pose detection, object detection, and image labeling.
- **Removed Direct Dependencies (16 direct, 21 transitive packages removed in `pubspec.yaml` / `pubspec.lock`):**
  `cupertino_icons`, `unicons`, `animated_text_kit`, `flutter_sound`, `beep`, `audioplayers`, `audio_waveforms`, `syncfusion_flutter_gauges`, `percent_indicator`, `pull_to_refresh`, `flutter_staggered_animations`, `cube_transition_plus`, `flutter_screenutil`, `intl_phone_field`, `sendotp_flutter_sdk`, `sms_autofill`.
- **Archived Unused Assets (`C:\Project\HealthTribe\Health-Tribe-App-Garbage`):**
  - **156** conclusively unreferenced assets (**6.83 MiB** raw) moved to `unused_assets/` and `unused_animations/` with SHA-256 checksums in `archive_manifest.csv`.
  - Archive integrity verified: `156/156` files present, `0` missing, `0` SHA-256 mismatches, `0` filename collisions, `-DryRun` and isolated temporary restoration verified.
  - **Restoration Command:**
    ```powershell
    powershell -ExecutionPolicy Bypass -File "C:\Project\HealthTribe\Health-Tribe-App-Garbage\restore_archived_files.ps1" -DryRun
    ```

---

## 3. Verification Status

- **Static Analysis & Automated Regression:** `flutter analyze` **0 issues** (`8.3s`); `flutter test` **481 / 481 passed** across 61 files (`26s`).
- **Generated Plugin Registrants:** Reconciled 5 Linux/macOS/Windows generated plugin files (exclusively removing `flutter_sound` after Phase 10 `pubspec.yaml` cleanup).
- **Physical-Device Functional Smoke Test (Task 3) & Bounded Performance Regression Check (Task 4):** **BLOCKED** — `24116RNC1I` (`8db987af`) remained disconnected (`adb devices -l` returned empty). All individual device checks (OTP/autofill, biometric, `DiscoverPage` scroll, challenges, camera/food scan, mindfulness audio, exercise timers, ML Kit, push notifications, home-screen widgets, logout/account switch) are **BLOCKED** pending device reconnection. Phase 10 `--profile` APK (`243.0 MB`) is built and ready. Phase 9A verified baseline preserved (`3,680.5 ms` cold interactive p50, `241.5 ms` warm resume p50, `9.75–10.90 ms` scroll raster p50, `12.72–15.45 ms` scroll raster p90, `9–10` startup HTTP requests).
- **Remaining Release Blockers:**
  1. Reconnect `24116RNC1I` to execute Phase 10 physical-device functional smoke & performance regression check.
  2. Google Play Console / `bundletool` compressed download size verification.
  3. Production HTTPS (`api.healthtribe.co.in`) signed-in benchmark, iOS profiling/archive on macOS/Xcode, and historical Android keystore credential rotation.
