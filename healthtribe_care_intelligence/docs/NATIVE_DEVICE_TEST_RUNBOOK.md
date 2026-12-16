# Native Device Test Runbook (Android & iOS) — V1.2

Because this workstation lacks an installed Android SDK and Xcode `iOS 26.5` device runtime, physical-device execution remains a **mandatory release gate** before enabling `CareIntelligenceFeatureFlags.masterEnabled = true` in staging or production.

## Portable Size Measurement Script (`tools/measure_native_sizes.sh`)
- Run from `healthtribe_care_intelligence/`:
  ```bash
  ./tools/measure_native_sizes.sh
  ```
- Run from `healthtribe_care_intelligence/example/`:
  ```bash
  ../tools/measure_native_sizes.sh .
  ```
- Run against an isolated/staging integrated host copy:
  ```bash
  ./tools/measure_native_sizes.sh /path/to/integrated_host_app
  ```

## 1. iOS Physical Device Verification & Thinned IPA Delta
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <IOS_DEVICE_ID>
../tools/measure_native_sizes.sh .
flutter build ipa --release --analyze-size --export-options-plist=ExportOptions.plist
```
Verify on real iPhone hardware:
- `MlKitTextRecognitionAdapter` recognizes Latin + Devanagari text (`GoogleMLKit/TextRecognitionDevanagari ~> 6.0.0` linked).
- `nativeModelConfidence` stays `null` on iOS without fabricated scores.
- `MlKitBarcodeScannerAdapter` parses EAN-13/Code128/QR safely without executing `upi://` or external URLs.
- Co-existence cycle test: repeated initialize/dispose of Customer Care OCR/Barcode leaves host `PoseDetection`, `ObjectDetection`, and `ImageLabeling` intact.
- Airplane-mode offline test succeeds with bundled models; capture P50/P95 cold/warm latency and thinned IPA size delta (before vs after applying `01_pubspec_and_native_plugins.patch` to combined host).

## 2. Android Physical Device Verification & Split-ABI Release APK Delta
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <ANDROID_DEVICE_ID>
../tools/measure_native_sizes.sh .
```
Verify on real Android hardware:
- Minified release build (`isMinifyEnabled = true`) retains ML Kit classes via `proguard-rules.pro`.
- Measure real device P50/P95 cold init, warm init, LanguageID, OCR, Barcode latencies, offline execution, and peak RSS.
- Measure combined host `app-release.apk` split-ABI byte delta before vs after applying `01_pubspec_and_native_plugins.patch`.
