# Performance Report — Health Tribe Care Intelligence V1.2

**Measured Environment:** macOS arm64, Flutter `3.44.6`, Dart `3.12.2` (`flutter test test/performance/benchmark_test.dart --reporter expanded`)

> **Truthfulness Boundary:** Pure-Dart latencies and `example/ios/Pods` multi-architecture framework disk sizes below were directly observed in this environment. Real physical-device Android/iOS ML Kit latencies, offline model execution after bundling, peak RSS memory, combined host APK split-ABI size delta, and thinned App Store IPA delta remain **Pending Physical Device & CI Execution** per `NATIVE_DEVICE_TEST_RUNBOOK.md`.

## 1. Measured Pure-Dart Latencies (`benchmark_test.dart`)

| Operation | P50 (ms) | P95 (ms) | Scope / Notes |
|---|---:|---:|---|
| Coordinator & Shared Runtime Cold Init | `1.769` | — | Lazy native ML Kit adapters remain uninitialized at startup (`0 ms` model load) |
| Language Identification (Deterministic) | `0.199` | `0.372` | 100 iterations |
| Intent Classification (36 Rules) | `2.495` | `3.497` | 100 iterations (expanded V1.2 EN/HI/Hinglish/safety dictionaries) |
| Entity Extraction (`DomainEntityExtractor`) | `0.090` | `0.183` | 100 iterations |
| Full Un-Cached `analyzeText` Pipeline | `2.897` | `3.996` | 100 iterations |
| Image Quality Analysis (`800x600` PNG) | `4.982` | `13.925` | 20 iterations; downsampled on isolate |

## 2. Resource, Memory & Concurrency Protections
- **Low-Memory / Concurrency Budgets:** `maxConcurrentJobs = 2` (native slots held until underlying native `Future` settles), `maxQueuedJobs = 8`, `maxImageBytes = 25 MiB`, pre-decode header limit `maxRawImageDimensionPx = 8192` & `maxDecodedPixels = 24,000,000` (approx. 96 MB worst-case RGBA decoded buffer per worker), single isolate decode downscaled to `maxImageDimensionPx = 1600`.
- **Bounded Shutdown:** `SharedMlService.dispose()` caps pending cleanup awaits at `200 ms` so permanently stalled native platform calls never block teardown.
- **Native Footprint Scripts (`tools/measure_native_sizes.sh`):** Updated with portable relative path handling (`./tools/measure_native_sizes.sh` or `../tools/measure_native_sizes.sh .` from `example/`). Captured `example/ios/Pods` sizes (`MLKitLanguageID 18M`, `MLKitTextRecognition 2.3M`, `MLKitTextRecognitionCommon 101M`, `MLKitTextRecognitionDevanagari 2.9M`, `MLKitBarcodeScanning 42M`); combined host APK/IPA delta pending Android SDK & Xcode device archive environment.
