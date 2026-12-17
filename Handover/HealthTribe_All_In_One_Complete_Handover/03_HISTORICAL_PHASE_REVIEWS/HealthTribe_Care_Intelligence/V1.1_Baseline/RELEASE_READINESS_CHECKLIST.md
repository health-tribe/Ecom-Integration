# Release Readiness Checklist — Health Tribe Care Intelligence V1.1

- [x] V1.0 deliverables & git tag `v1.0` preserved (`Handover/HealthTribe_Care_Intelligence_V1.0/`, `backups/healthtribe_care_intelligence_v1.0_backup.zip`).
- [x] Shared ML runtime extracted (`SharedMlService`, `AuthoritativeSessionManager`, `SharedImagePreprocessor`, `StandardGenericEntityExtractor`, `SpeechToTextAdapter` contract) for cross-feature reuse without package fragmentation.
- [x] Host locked dependencies reconfirmed unchanged (`google_mlkit_commons: 0.8.1`, `pose_detection: 0.12.1`, `object_detection: 0.13.1`, `image_labeling: 0.12.1`, `GoogleMLKit 6.0.0`).
- [x] Authorization-sensitive cache fixed: caches only recognition outputs (`retainOcrTextInCache = false` default); never caches `contextValidation`, customer-record ownership, safety triage, or UI prompts.
- [x] Authoritative session ownership fixed: analysis requests cannot bind/replace active session; host lifecycle controls `setAuthenticatedSession` / `clearAuthenticatedSession` with atomic mutex & epoch fencing.
- [x] Timeout & concurrency fixed: native slot & temp file lease held until underlying native `Future` settles via `.then(_, onError: _)`.
- [x] Image memory protection strengthened: pre-decode JPEG/PNG/WebP/BMP/GIF header check (`<= 8192 px`, `<= 24 MP`), single isolate decode, original user evidence untouched.
- [x] Composite result status truthful (`PARTIAL_RESULT` / `TIMEOUT` / `MODEL_UNAVAILABLE` never masked as `SUCCESS`).
- [x] Non-blocking Flutter UX (`CareController.pickEvidence` renders `evidencePreview` immediately; `CareIntelligenceAssistantCard` renders `SizedBox.shrink()` when `masterEnabled == false`).
- [x] All 3 host integration patches verified cleanly in an isolated disposable host copy (`flutter analyze` 0 issues, `customer_support_care_test.dart` 9/9 passed); shared host repo untouched.
- [x] All 46 root package tests (`v1_1_cache_session_concurrency_test.dart` 13/13, `v1_1_detailed_accuracy_test.dart`, etc.), `flutter analyze`, `dart format`, and `example` tests pass.
- [x] `CareIntelligenceFeatureFlags.masterEnabled` defaults to `false` (`productionDisabled`).
- [ ] Run `integration_test/native_mlkit_integration_test.dart` on physical Android device & measure split-ABI release APK delta (`./tools/measure_native_sizes.sh`).
- [ ] Run `integration_test/native_mlkit_integration_test.dart` on physical iOS device & measure thinned IPA delta (`./tools/measure_native_sizes.sh`).
- [ ] Expand deterministic pediatric symptom aliases in V1.2 (address `CHL-010` residual safety gap) prior to host rollout approval.
