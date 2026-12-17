# NATIVE VOICE & IMAGE VALIDATION VERIFICATION (PART B)

**Branch & Commit:** `fix/p0-ai-quality-regression` @ `04073b01103e14dba60c3db45a353168c9f317f6`

---

## 1. Per-Capture ML Kit Isolation (`FoodCropResult` & `resetCaptureTelemetry`)

### Defect Traced
Static capture telemetry (`lastMlKitFoodFound`) in the image pipeline allowed an earlier food capture outcome to bleed into subsequent captures inside `FullCameraScreen`.

### Code Implemented
- `canonical_repositories/app/lib/core/services/image_compression_service.dart`:
  - Added immutable per-capture `FoodCropResult` model carrying validation outcome, crop region bounds, and aspect-preserving resize metadata (`computeAspectPreservingBounds`).
  - Added `detectAndCropFoodDetailed()` returning an independent `FoodCropResult` per capture rather than relying on shared mutable static verdict state.
  - Added `resetCaptureTelemetry()` to clear stale capture telemetry cleanly between captures/sessions.
- `canonical_repositories/app/lib/features/nutrition/presentation/screens/full_camera_screen.dart`:
  - Calls `resetCaptureTelemetry()` cleanly on camera capture reset and consumes isolated `FoodCropResult` per capture.

---

## 2. Shared Speech Lifecycle Preservation

- Preserved `741ef42` single-owner `AppSpeechService` + `HostSpeechToTextAdapter` serialization (`pauseFor: 6s`, `listenFor: 60s`, post-locale epoch validation, mic readiness indicator `'Starting mic...'`, `_speechBasePrefix` preservation across restarts, `SpeechCaptureTelemetry`, and explicit `SpeechLanguageMode.hindiMix` (`hi_IN`) / `englishHinglish` (`en_IN`) selector without visual redesign).
- Verified via `klik_stage1b_voice_and_camera_lifecycle_test.dart`, `klik_camera_capture_flow_test.dart`, `p0_ai_quality_regression_test.dart`, and `founder_uat_closure_test.dart` inside the `91/91` passing Flutter run.

---

## 3. Physical Hardware Timing Boundaries

Real iOS microphone onset latency, ambient multi-dish lighting, and physical non-food rejection sweeps (`plate`, `cup`, `shoe`, `furniture`) require interactive inspection on `Admin’s iPhone` (`PENDING_FOUNDER_UAT`). No fabricated on-device timings are claimed in automated outputs.
