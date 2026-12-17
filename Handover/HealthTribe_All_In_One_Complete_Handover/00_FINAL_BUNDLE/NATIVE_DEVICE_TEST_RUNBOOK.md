# Native Device Test Runbook (`Android` & `iOS`) — Care Intelligence V1.2

Because this workstation lacks an installed Android SDK (`android/gradlew`) and downloadable `iOS 26.5` Platform SDK, **physical-device execution is a mandatory release gate before setting `CareIntelligenceFeatureFlags.masterEnabled = true`** in staging or production.

## 1. Portable Size Measurement Script
From `healthtribe_care_intelligence/`:
```bash
./tools/measure_native_sizes.sh
# Or against the integrated Flutter host:
./tools/measure_native_sizes.sh ../Health-Tribe-App-integration
```

## 2. iOS Physical Device Verification & Thinned IPA Delta
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <IOS_DEVICE_ID>
../tools/measure_native_sizes.sh .
flutter build ipa --release --analyze-size --export-options-plist=ExportOptions.plist
```
Verify on physical iPhone hardware:
- `MlKitTextRecognitionAdapter` recognizes Latin + Devanagari text (`GoogleMLKit/TextRecognitionDevanagari ~> 6.0.0`).
- `nativeModelConfidence` stays `null` on iOS without fabricated scores.
- `MlKitBarcodeScannerAdapter` parses EAN-13/Code128/QR without executing `upi://` or external URLs.
- Co-existence cycle test: repeated initialize/dispose of Customer Care OCR/Barcode leaves host `PoseDetection`, `ObjectDetection`, and `ImageLabeling` intact.
- Airplane-mode offline test succeeds with bundled models; capture cold/warm P50/P95 latency & thinned IPA size delta.

## 3. Android Physical Device Verification & Split-ABI Release APK
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <ANDROID_DEVICE_ID>
../tools/measure_native_sizes.sh .
```
Verify on physical Android hardware:
- Minified release build (`isMinifyEnabled = true`) retains ML Kit classes via `android/app/proguard-rules.pro`.
- Measure real device P50/P95 cold/warm init, LanguageID, OCR, Barcode latencies, offline execution, peak RSS, and split-ABI APK size delta.
