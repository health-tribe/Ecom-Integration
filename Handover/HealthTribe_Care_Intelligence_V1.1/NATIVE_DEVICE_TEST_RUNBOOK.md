# Native Device Test Runbook (Android & iOS) — V1.1

Because this workstation lacks an installed Android SDK and Xcode `iOS 26.5` device runtime, execute this runbook on a CI runner or physical device before enabling `CareIntelligenceFeatureFlags.masterEnabled = true`.

## 1. iOS Physical Device Verification & IPA Size Delta
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <IOS_DEVICE_ID>
../../tools/measure_native_sizes.sh .
flutter build ipa --release --analyze-size --export-options-plist=ExportOptions.plist
```
Verify:
- `MlKitTextRecognitionAdapter` recognizes Latin + Devanagari text (`GoogleMLKit/TextRecognitionDevanagari ~> 6.0.0` linked).
- `nativeModelConfidence` stays `null` on iOS without score fabrication.
- `MlKitBarcodeScannerAdapter` parses EAN-13/Code128/QR without executing `upi://` or external URLs.
- Co-existence test: running Customer Care OCR/Barcode + closing Care controller leaves host `PoseDetection`, `ObjectDetection`, and `ImageLabeling` detectors healthy across repeated initialize/dispose cycles.
- Offline airplane-mode test succeeds using bundled models.

## 2. Android Physical Device Verification & APK Size Delta
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <ANDROID_DEVICE_ID>
../../tools/measure_native_sizes.sh .
```
Verify:
- Minified release build (`isMinifyEnabled = true`) retains ML Kit classes via `proguard-rules.pro`.
- Record real device P50/P95 cold init, warm init, OCR, Barcode, LanguageID latencies and peak RSS.
- Record split-ABI `app-release.apk` byte delta before vs after applying `01_pubspec_and_native_plugins.patch`.
