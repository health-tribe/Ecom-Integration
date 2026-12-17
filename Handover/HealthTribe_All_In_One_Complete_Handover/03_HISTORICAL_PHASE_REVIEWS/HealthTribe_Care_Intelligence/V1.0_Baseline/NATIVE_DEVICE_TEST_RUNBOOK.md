# Native Device Test Runbook (Android & iOS)

Because the current build workstation lacks the Android SDK and an installed Xcode `iOS 26.5` device runtime, execute this runbook on a CI runner or physical test device before flipping `masterEnabled` in staging.

## 1. iOS Verification (Physical iPhone / Simulator with iOS Platform Installed)
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <IOS_DEVICE_ID>
flutter build ipa --release --no-codesign
```
Verify:
- `MlKitTextRecognitionAdapter` recognizes Latin text and Devanagari Hindi text (`TextRecognitionDevanagari ~> 6.0.0` linked).
- `MlKitTextRecognitionAdapter` leaves `nativeModelConfidence == null` on iOS without fabricating scores.
- `MlKitBarcodeScannerAdapter` scans EAN-13, Code 128, and QR without opening URLs or UPI URIs.
- Airplane-mode test passes after initial run (all bundled models operate 100% offline).

## 2. Android Verification (Physical Android Device / Emulator with Android SDK)
```bash
cd healthtribe_care_intelligence/example
flutter pub get
flutter test integration_test/native_mlkit_integration_test.dart -d <ANDROID_DEVICE_ID>
flutter build apk --release
```
Verify:
- Minified release APK (`isMinifyEnabled = true`) retains ML Kit classes via `proguard-rules.pro`.
- Measure real device P50/P95 OCR latency, Barcode latency, Language ID latency, and peak RSS memory.
- Record APK size delta (`app-release.apk` before vs after adding ML Kit plugins + Devanagari artifact).
