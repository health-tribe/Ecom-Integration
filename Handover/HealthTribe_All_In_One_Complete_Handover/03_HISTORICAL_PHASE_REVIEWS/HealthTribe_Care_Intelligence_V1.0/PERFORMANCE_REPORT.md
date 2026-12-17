# Performance Report

**Measured Environment:** macOS arm64, Flutter `3.44.6`, Dart `3.12.2` (`flutter test test/performance/benchmark_test.dart --reporter expanded`)

> **Truthfulness Boundary:** Pure-Dart measurements below were directly observed in `benchmark_test.dart` (`task-279`). Native Android/iOS ML Kit runtime latencies (cold/warm OCR, Barcode, Language ID) and peak device RSS remain **Native Verification Pending** until executed on physical mobile hardware per `NATIVE_DEVICE_TEST_RUNBOOK.md`.

## 1. Measured Pure-Dart Latencies

| Operation | P50 (ms) | P95 (ms) | Iterations / Scope |
|---|---:|---:|---|
| Coordinator Cold Initialization | 1.095 | — | Single cold construction (lazy ML Kit adapters uninitialized) |
| Language Identification (Deterministic Layer) | 0.147 | 0.372 | 100 Hinglish/order-ref iterations |
| Intent Classification | 2.319 | 4.491 | 100 iterations across 36 rules |
| Domain Entity Extraction | 0.125 | 0.356 | 100 iterations (order + UTR + INR paise) |
| Full `analyzeText` Pipeline (un-cached) | 3.096 | 6.066 | 100 iterations |
| Image Quality Analysis (`800x600` PNG) | 7.191 | 17.975 | 20 iterations (downsampled to `256px` width) |

## 2. Native Binary Footprint Observed (`example/ios/Pods/`)

Measured on-disk sizes of downloaded multi-architecture (`arm64` + simulator) CocoaPods frameworks in `example/ios/Pods/`:
- **Already present in host app (`Health-Tribe-App-integration`):** `MLKitCommon` (`9.7 MB`), `MLKitVision` (`1.9 MB`), `MLKitVisionKit` (`88 MB`), `MLKitXenoCommon` (`59 MB`), `GoogleMLKit` (`1.5 MB`).
- **New pods added by `healthtribe_care_intelligence`:**
  - `MLKitLanguageID` (`18 MB`) + `MLKitNaturalLanguage` (`3.9 MB`)
  - `MLKitTextRecognition` (`2.3 MB`) + `MLKitTextRecognitionCommon` (`101 MB`) + `MLKitTextRecognitionDevanagari` (`2.9 MB`)
  - `MLKitBarcodeScanning` (`42 MB`)

*(Note: Fat Pods directories include simulator architectures and headers; thinned App Store `arm64` IPA delta and Android `app-release.apk` split-ABI delta must be measured during CI release builds.)*

## 3. Resource Protections Implemented
- Lazy model initialization (zero startup impact).
- Bounded concurrency (`maxConcurrentJobs = 2`) with cooperative cancellation.
- Image dimensions bounded to `maxImageDimensionPx = 2048` on isolated temp copies (`maxImageBytes = 25 MiB`).
- PDF analysis bounded to `10 MiB` and `10 pages`.
- Timeouts enforced per stage (`1.5s` language, `8s` OCR, `4s` barcode, `5s` context, `12s` total).
