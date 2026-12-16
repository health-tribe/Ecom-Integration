# Coding Agent Start Prompt (Post-Admin Host Integration — V1.2)

You are integrating `healthtribe_care_intelligence` **V1.2** into `Health-Tribe-App-integration/` after the Admin development agent has completed its work and physical-device native verification gates pass.

Strict constraints:
1. Do NOT upgrade `google_mlkit_pose_detection` (`0.12.1`), `google_mlkit_object_detection` (`0.13.1`), `google_mlkit_image_labeling` (`0.12.1`), `google_mlkit_commons` (`0.8.1`), or `GoogleMLKit ~> 6.0.0`.
2. Mount `sharedMlServiceProvider` once at app root (`SharedRuntimeFlags.allEnabled`) and keep Customer Care behind `careIntelligenceFeatureFlagsProvider` (`CareIntelligenceFeatureFlags.productionDisabled`, `masterEnabled: false`) until rollout sign-off.
3. Never add session-binding logic to Flutter UI controllers; ONLY host auth lifecycle (`customerCareScopeProvider`, `AuthController.logout` / `forceLogout`) controls `setAuthenticatedSession` / `clearAuthenticatedSession`.
4. Apply the three verified host patches in `healthtribe_care_intelligence/integration/proposed_host_patches/` and coordinate with backend owners to apply `integration/proposed_backend_patches/01_backend_safety_taxonomy.patch` so server-side `_SAFETY_TERMS` matches client P0 safety coverage.
5. Execute `NATIVE_DEVICE_TEST_RUNBOOK.md` and `tools/measure_native_sizes.sh` on physical Android and iOS devices (measuring APK/IPA delta, offline Latin+Devanagari OCR accuracy, latency, peak RSS, and pose/object coexistence) before enabling `masterEnabled = true`.
6. Never auto-submit chat messages or tickets, never transmit unconfirmed entities (`onlyConfirmedEntities = const []`), never execute UPI/external QR URLs, and never gate manual P0 safety reporting on ML availability or image quality.
