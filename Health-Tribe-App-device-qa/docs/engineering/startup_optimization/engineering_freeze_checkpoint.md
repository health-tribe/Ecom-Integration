# Health Tribe — Phase 8D Engineering Freeze Checkpoint

## 1. Release Baseline & Toolchain State

- **Workspace Root:** `<REPO_ROOT>`
- **Package Name / Version:** `health_tribe_app` (`1.0.16+19`, `sdk: ^3.9.2`)
- **Base Git HEAD Commit (Uncommitted Freeze State):** `7011f61` (`Removed Home Screen, ui changes of klik Insights`) — *Per engineering freeze instructions, changes remain uncommitted in the local workspace with zero `git commit`, `git push`, or remote deploy actions executed.*
- **Toolchain:**
  - `Flutter 3.47.6 • channel stable` (`revision 5fc346839b`)
  - `Dart 3.13.5 • DevTools 2.60.0`
  - Android Release Signing Config: `android/key.properties` present (`True`)
  - `android/local.properties`: Contains `sdk.dir`, `flutter.sdk`, `flutter.buildMode`, `flutter.versionName`, `flutter.versionCode`, `API_BASE_URL`

---

## 2. Verification Gates at Freeze

| Gate | Command / Scope | Observed Result |
| :--- | :--- | :--- |
| Static Analysis | `flutter analyze` | **0 issues** (`11.7s`) |
| Full Repository Test Suite | `flutter test --reporter expanded --file-reporter json:...` (**60 files**) | **478 / 478 PASS** (`0` failed, `0` skipped, `0` incomplete, `29.07s`) |
| Dev Flavor Check | `flutter test test/api_environment_test.dart --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000 --name "default or compile-time host reaches every legacy alias"` | **1 / 1 PASS** |
| Production Android APK | `flutter build apk --release --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in` | **PASS** — `build\app\outputs\flutter-apk\app-release.apk` (**183,702,199 bytes** / **175.2MB**, `348.9s`) |
| Merged Release Manifest Security | `build\app\intermediates\merged_manifest\release\processReleaseMainManifest\AndroidManifest.xml` | Verified `android:networkSecurityConfig="@xml/network_security_config"` and `android:usesCleartextTraffic="false"` |
| Production Android AAB | `flutter build appbundle --release --dart-define=FLAVOR=prod --dart-define=API_BASE_URL=https://api.healthtribe.co.in` | **PASS** — `build\app\outputs\bundle\release\app-release.aab` (**164,044,915 bytes** / **156.4MB**, `83.8s`) |

---

## 3. Git Working Tree Inventory (`git status` Summary)

Total delta across `57` tracked modified files (`7,226 insertions(+), 4,380 deletions(-)`):
- **Production Modules (`31` modified + `1` new):**
  - `android/app/src/main/AndroidManifest.xml`
  - `android/app/src/main/res/xml/network_security_config.xml`
  - `android/app/src/profile/res/xml/network_security_config.xml` *(new profile-only dev transport config)*
  - `lib/core/config/env.dart`, `lib/core/config/feature_flags.dart`, `lib/core/constants/api_endpoints.dart`
  - `lib/core/network/dio_client.dart`, `lib/core/providers/follow_provider.dart`
  - `lib/core/services/app_permission_service.dart`, `auth_provider.dart`, `buddy_service.dart`, `health_provider.dart`, `hive_service.dart`, `onboarding_service.dart`, `tribe_service.dart`
  - `lib/core/storage/token_vault.dart`
  - `lib/features/auth/domain/auth_controller.dart`, `onboarding_routing_snapshot.dart` *(new)*
  - `lib/features/auth/presentation/auth_switch_gate.dart`
  - `lib/features/challenges/presentation/widgets/discover_challenge_card.dart`, `discover_challenges_provider.dart`
  - `lib/features/community/presentation/screens/followers_following_page.dart`
  - `lib/features/discover/presentation/screens/discover_page.dart`, `discovery_provider.dart`
  - `lib/features/profile/presentation/widgets/block_user_dialog.dart`, `report_content_dialog.dart`, `lib/features/profile/tabs/profile_challenges_tab.dart`
  - `lib/features/rewards/services/tribe_rewards_service.dart`
  - `lib/features/settings/account/account_management_page.dart`, `blocked_accounts_page.dart`
  - `lib/features/stories/presentation/widgets/story_card.dart`, `story_provider.dart`
  - `lib/splash_screen.dart`
- **Dependencies:** `pubspec.yaml`, `pubspec.lock` *(added `sqflite_common_ffi` dev dependency only)*
- **Tests (`24` modified + `11` new files + `test/helpers/`):**
  - Shared test-only challenge fixtures: `test/helpers/challenge_test_fixtures.dart`, `test/helpers/seeded_challenges_repository.dart`
  - Phase-specific suites: `phase1a` through `phase7`, `phase8c_moderation_p1_test.dart`, `phase8d_security_closure_test.dart`
  - Stabilized & reconciled existing suites (`account_lifecycle_gate_test.dart`, `api_environment_test.dart`, `bottomnavigation_test.dart`, `challenge_*`, `challenges_*`, `compliance_test.dart`, `discover_trending_highlights_test.dart`, `dynamic_discovery_test.dart`, `klik_challenge_integration_test.dart`, `meal_logging_widget_and_reminder_test.dart`, `official_challenge_hub_*`, `onboarding_unification_test.dart`, `profile_*`, `rewards_challenges_mapping_test.dart`, `stage3b_moderation_visibility_test.dart`, `stage3c_management_test.dart`).
- **Workspace Hygiene:** Zero stray temporary scripts or scratch binaries in the workspace root (scratch scripts/logs reside strictly inside the Antigravity artifact directory).

---

## 4. Recommended Git Commit Strategy & Dependencies

Two clean commit options are supported depending on team preference:

1. **Single Consolidated Checkpoint Commit (Recommended for Freeze Tagging):**
   Stages all `71` verified Phase 0–8D modified/untracked files atomically using explicit paths (`perf(app): complete startup optimization, security hardening and full regression stabilization`), avoiding partial splits across shared files (`auth_controller.dart`, `dio_client.dart`, `discover_page.dart`, `follow_provider.dart`).
2. **Modular Commit Sequence (If Splitting by Architectural Layer):**
   - **Commit 1 — Environment, Transport Security & Network Hardening:** `env.dart`, `api_endpoints.dart`, `dio_client.dart`, `AndroidManifest.xml`, `network_security_config.xml` (main + profile), `token_vault.dart`, `api_environment_test.dart`, `phase2_cache_security_test.dart`.
   - **Commit 2 — Startup, Onboarding Fast Path, Discovery & Rendering:** `feature_flags.dart`, `splash_screen.dart`, `auth_controller.dart`, `onboarding_routing_snapshot.dart`, `auth_switch_gate.dart`, `auth_provider.dart`, `onboarding_service.dart`, `tribe_service.dart`, `buddy_service.dart`, `health_provider.dart`, `tribe_rewards_service.dart`, `discovery_provider.dart`, `discover_challenges_provider.dart`, `discover_page.dart`, `discover_challenge_card.dart`, `story_card.dart`, `app_permission_service.dart`, `phase1a`–`phase7` tests, `dynamic_discovery_test.dart`, `discover_trending_highlights_test.dart`, `bottomnavigation_test.dart`.
   - **Commit 3 — Moderation, Storage Lifecycle & UI Fixes:** `follow_provider.dart`, `hive_service.dart`, `story_provider.dart`, `account_management_page.dart`, `blocked_accounts_page.dart`, `followers_following_page.dart`, `block_user_dialog.dart`, `report_content_dialog.dart`, `profile_challenges_tab.dart`, `compliance_test.dart`, `stage3b_moderation_visibility_test.dart`, `stage3c_management_test.dart`, `account_lifecycle_gate_test.dart`, `phase8c_moderation_p1_test.dart`, `phase8d_security_closure_test.dart`.
   - **Commit 4 — Challenge Test Infrastructure & Suite Reconciliation:** `pubspec.yaml`, `pubspec.lock`, `test/helpers/*`, remaining stabilized challenge/nutrition/onboarding test suites.

---

## 5. Verified vs. Blocked Boundaries

- **Verified & Closed Locally:** Static analysis, all 60 test suites (478/478 tests), prod host allowlist & fail-closed env validation, onboarding/discovery/Hive/SecureStore async race protection, moderation projection/idempotency rules, and Android signed release APK + AAB generation.
- **Explicitly Blocked / Requires External Infrastructure:**
  - **Authenticated physical-device multi-run startup & frame benchmarks:** Blocked on authorized signed-in credentials on target Android/iOS devices ([authenticated_device_benchmark_guide.md](./authenticated_device_benchmark_guide.md)).
  - **Live `--profile` local HTTP device verification:** Statically verified in config/tests; runtime LAN connectivity requires a physical device and running local server.
  - **iOS release archive (`flutter build ipa --release`):** Blocked on Windows host (requires macOS + Xcode).
