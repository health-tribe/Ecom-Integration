# Performance Report — Health Tribe Care Intelligence V1.1

**Measured Environment:** macOS arm64, Flutter `3.44.6`, Dart `3.12.2`
**Benchmark Command:** `flutter test test/performance/benchmark_test.dart --reporter expanded`
**Size Measurement Command:** `./tools/measure_native_sizes.sh` (executed on `example/`)

> **Truthfulness Boundary:** Pure-Dart latencies and CocoaPods directory footprints below were directly observed in this session. Native Android APK size delta, thinned iOS IPA delta, physical-device OCR/Barcode/LanguageID cold/warm latency, peak RSS memory, and simultaneous ML Kit Pose+Object+OCR runtime telemetry remain **Pending CI / Physical Device Execution** per `NATIVE_DEVICE_TEST_RUNBOOK.md`. Zero native performance figures have been fabricated.

## 1. Measured Pure-Dart Latencies (`benchmark_test.dart`)

| Operation | P50 (ms) | P95 (ms) | Scope / Notes |
|---|---:|---:|---|
| Coordinator & Shared Runtime Cold Init | `1.695` | — | Lazy native ML Kit adapters remain uninitialized at startup (`0 ms` model load) |
| Language Identification (Deterministic) | `0.197` | `0.468` | 100 iterations |
| Intent Classification (36 Rules) | `2.068` | `2.787` | 100 iterations |
| Entity Extraction (`DomainEntityExtractor`) | `0.089` | `0.179` | 100 iterations |
| Full Un-Cached `analyzeText` Pipeline | `2.352` | `3.131` | 100 iterations |
| Image Quality Analysis (`800x600` PNG) | `7.291` | `41.339` | 20 iterations; downsampled on isolate |

## 2. Observed Native Dependency Disk Footprint (`example/ios/Pods/`)

Measured via `du -sh example/ios/Pods/GoogleMLKit* example/ios/Pods/MLKit*`:
- **Host-existing frameworks (already linked by host pose/object/image labeling):**
  - `MLKitCommon`: `9.7M`, `MLKitVision`: `1.9M`, `MLKitVisionKit`: `88M`, `MLKitXenoCommon`: `59M`, `GoogleMLKit`: `1.5M`, `MLKitPoseDetection` + `Accurate` + `Common`: `18.7M`, `MLKitObjectDetection` + `Common` + `Custom`: `12.0M`, `MLKitImageLabeling` + `Common` + `Custom`: `13.3M`.
- **Additional CocoaPods introduced for Customer Care / Shared ML:**
  - `MLKitLanguageID`: `18M` (`GoogleMLKit/LanguageID 6.0.0`) + `MLKitNaturalLanguage`: `3.9M`
  - `MLKitTextRecognition`: `2.3M` + `MLKitTextRecognitionCommon`: `101M` + `MLKitTextRecognitionDevanagari`: `2.9M`
  - `MLKitBarcodeScanning`: `42M` (`GoogleMLKit/BarcodeScanning 6.0.0`)

*(Multi-architecture CocoaPods bundles contain arm64 + x86_64 simulator slices, bitcode/headers, and unthinned assets. Actual App Store thinned IPA delta and split-ABI APK delta must be captured via `./tools/measure_native_sizes.sh` in CI with Android SDK & Apple signing.)*

## 3. Native & Concurrency Hardening Bounds (`CareIntelligenceConfig`)
- **Startup cost:** Zero model preloading at startup; models initialize lazily on first Customer Care or shared ML request when `masterEnabled == true`.
- **Native slot pool:** `maxConcurrentJobs = 2`, enforced by accounting in-flight native `Future` lifetimes via `.then(_, onError: _)` rather than Dart `Future.timeout` expiry.
- **Bounded Queue:** `maxQueuedJobs = 8`; queue-wait elapsed time counts toward the job's overall `analysisTimeout` (`12s`).
- **Image Memory Bounds:** `maxImageBytes = 25 MiB`, `maxRawImageDimensionPx = 8192`, `maxDecodedPixels = 24,000,000` (checked pre-decode on JPEG/PNG/WebP/BMP/GIF headers before frame allocation), single-decode isolate resize to `maxImageDimensionPx = 1600`.
- **PDF Limits:** `maxPdfBytes = 10 MiB`, `maxPdfPages = 10`.
- **Stage Timeouts:** Language `1500ms`, OCR `8000ms`, Barcode `4000ms`, Context `5000ms`, Overall `12s`.
