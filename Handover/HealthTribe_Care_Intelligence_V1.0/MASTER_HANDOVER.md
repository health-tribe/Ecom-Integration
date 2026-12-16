# Health Tribe On-Device Customer Care Intelligence V1.0 — Master Handover

**Package:** `healthtribe_care_intelligence` (`1.0.0`)
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/`
**Baseline Parent Commit:** `9078266ab73b069905aba0c6d9acecf8f24f0ef2` (`main`)
**Host Activation Default:** `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled = false`)

## 1. Executive Summary

`healthtribe_care_intelligence` provides an isolated, privacy-first, on-device intelligence package for Health Tribe Customer Care across English, Hindi (Devanagari & mixed), and Hinglish. It enhances chat intake (`C01`–`C06`) and evidence/ticket intake (`F01`–`F27`) without replacing or overriding the authoritative Customer Support backend (`customer_support/`) and without making any cloud LLM calls or consequential mutations.

## 2. Verification Status Breakdown

| Area | Classification | Evidence |
|---|---|---|
| Core Orchestrator (`CareIntelligenceCoordinator`), Normalization, ML-A..ML-G Pure-Dart Logic | **Implemented and Tested** | `flutter analyze` (0 issues); 32/32 tests in `flutter test` (`unit`, `contracts`, `security`, `regression`, `multilingual`, `performance`) |
| Presentation Controller & 9 Inline Suggestion Widgets (`Phase ML-H`) | **Implemented and Tested** | Widget regression test in `test/regression/customer_workflows_regression_test.dart` & `example/test/widget_test.dart` |
| Host ML Kit Dependency Compatibility (`google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0`) | **Implemented and Tested (Resolution + iOS CocoaPods)** | `example/pubspec.yaml` + `example/ios/Podfile.lock` resolved cleanly alongside `pose_detection: 0.12.1`, `object_detection: 0.13.1`, `image_labeling: 0.12.1` |
| Native ML Kit Runtime (Latin + Devanagari OCR, Language ID, Barcode on Physical Device) | **Implemented; Native Runtime Verification Pending** | Adapters implemented in `lib/src/adapters/mlkit/`; local Xcode lacks `iOS 26.5` platform runtime and workstation lacks Android SDK; run `NATIVE_DEVICE_TEST_RUNBOOK.md` on CI/physical devices |
| Host App Integration (`Health-Tribe-App-integration`) | **Prepared Only (Not Applied)** | 3 proposed patches in `integration/proposed_host_patches/`; zero edits applied to `Health-Tribe-App-integration` |
| `google_mlkit_entity_extraction`, Smart Reply, Translation | **Deferred Capability** | Excluded due to beta/remote model size & raw-text preservation rules |

## 3. Architecture Summary

```mermaid
flowchart LR
  Host["Health-Tribe-App-integration<br/>(Pending Post-Admin Approval)"] -->|"CareSessionScope(accountId, epoch)"| Coord["CareIntelligenceCoordinator"]
  Coord --> Lang["ML-A: Language Detector"]
  Coord --> Intent["ML-B: Deterministic Intent Engine"]
  Coord --> Ocr["ML-C: OcrCoordinator & PdfTextInspector"]
  Coord --> Ent["ML-D: DomainEntityExtractor"]
  Coord --> Bar["ML-E: BarcodeSafetyValidator"]
  Coord --> Qual["ML-F: ImageQualityAnalyzer"]
  Coord --> Ctx["ML-G: CareContextValidationAdapter"]
  Coord --> Safety["Deterministic SafetyEscalationDetector (P0)"]
```
