# Coding Agent Start Prompt (Post-Admin Host Integration — V1.1)

You are integrating `healthtribe_care_intelligence` **V1.1** into `Health-Tribe-App-integration/` after the Admin development agent has completed its work and Care Intelligence V1.1 has been accepted.

Strict constraints:
1. Do NOT upgrade `google_mlkit_pose_detection` (`0.12.1`), `google_mlkit_object_detection` (`0.13.1`), or `google_mlkit_image_labeling` (`0.12.1`), which lock `google_mlkit_commons: 0.8.1` and `GoogleMLKit ~> 6.0.0`.
2. Mount `sharedMlServiceProvider` once at app root (`lib/core/providers/app_providers.dart`) and consume it from `careIntelligenceCoordinatorProvider` rather than spawning per-feature ML runtimes.
3. Ensure ONLY the host auth lifecycle (`customerCareScopeProvider` and `AuthController.logout` / `forceLogout`) invokes `SharedMlService.setAuthenticatedSession` / `clearAuthenticatedSession`. Never call session-binding methods from UI widgets or analysis helpers.
4. Apply the three verified unified diffs in `healthtribe_care_intelligence/integration/proposed_host_patches/` while keeping `CareIntelligenceFeatureFlags.masterEnabled = false` (`productionDisabled`) by default.
5. Run `NATIVE_DEVICE_TEST_RUNBOOK.md` and `./tools/measure_native_sizes.sh` on physical Android and iOS CI/test devices (verifying offline Hindi/Latin OCR, release APK/IPA size delta, and concurrent pose/object/OCR stability) before enabling `masterEnabled`.
6. Keep `pickEvidence` non-blocking, preserve manual P0 safety reporting paths, never auto-submit messages or execute UPI/external QR URLs, and never leak raw OCR or prohibited secrets.
