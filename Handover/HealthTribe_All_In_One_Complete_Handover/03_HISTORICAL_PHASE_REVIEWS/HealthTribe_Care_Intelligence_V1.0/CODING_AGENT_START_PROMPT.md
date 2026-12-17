# Coding Agent Start Prompt (Post-Admin Host Integration)

You are integrating `healthtribe_care_intelligence` V1.0 into `Health-Tribe-App-integration/` after the Admin development agent has completed its work and Care Intelligence V1.0 has been accepted.

Strict constraints:
1. Do NOT upgrade `google_mlkit_pose_detection` (`0.12.1`), `google_mlkit_object_detection` (`0.13.1`), or `google_mlkit_image_labeling` (`0.12.1`), which lock `google_mlkit_commons: 0.8.1` and `GoogleMLKit ~> 6.0.0`.
2. Review and apply the three patches in `healthtribe_care_intelligence/integration/proposed_host_patches/` incrementally while keeping `CareIntelligenceFeatureFlags.masterEnabled = false` (`productionDisabled`) by default.
3. Verify `customerCareScopeProvider` (`accountId` + `sessionEpoch`) triggers `careIntelligenceCoordinatorProvider` invalidation on `AuthController.logout()` and `forceLogout()`.
4. Run `NATIVE_DEVICE_TEST_RUNBOOK.md` on physical Android and iOS devices (testing Latin + Devanagari OCR, offline mode after model bundle, and memory/latency) before toggling `masterEnabled` via feature flags.
5. Never enable auto-submission, never execute UPI QR or external QR URLs, and never block P0 `FOOD_SAFETY_ALERT` submission on image quality or missing evidence.
