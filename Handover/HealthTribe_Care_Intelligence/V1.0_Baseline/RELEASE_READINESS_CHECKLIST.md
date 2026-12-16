# Release Readiness Checklist

- [x] Isolated workspace at `healthtribe_care_intelligence/` with independent Git history.
- [x] Reference directories (`Health-Tribe-App-integration/`, `customer_support/`, `healthtribe_engagement/`, `shopify/`, `reference/`, `Handover/` pre-existing files) verified unmodified via SHA-256 checksums.
- [x] Compatible ML Kit dependency closure verified (`google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0`) with host's existing ML Kit plugins (`pose_detection`, `object_detection`, `image_labeling`).
- [x] `CareIntelligenceFeatureFlags.masterEnabled` defaults to `false` (`productionDisabled`).
- [x] `dart format --output=none --set-exit-if-changed` passes with 0 diffs.
- [x] `flutter analyze` passes with 0 issues in both root package and `example/`.
- [x] Pure-Dart unit, contract, security, regression, multilingual evaluation, and benchmark suites pass (`32/32` root tests + `1/1` example widget test).
- [x] Proposed host integration patches prepared in `integration/proposed_host_patches/` (not applied).
- [ ] Execute `integration_test/native_mlkit_integration_test.dart` on physical Android device (pending Android SDK / CI runner).
- [ ] Execute `integration_test/native_mlkit_integration_test.dart` on physical iOS device (pending Xcode `iOS 26.5` platform component & physical device).
- [ ] Measure release APK and thinned IPA binary size deltas on CI before toggling `masterEnabled = true`.
