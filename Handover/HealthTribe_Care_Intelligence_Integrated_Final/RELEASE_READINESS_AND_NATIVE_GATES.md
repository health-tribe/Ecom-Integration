# Release Readiness & Native Mobile Release Gates

## 1. Workstation Verification Results (Measured vs Blocked)

### A. iOS Dependency Closure & Pods Footprint (Verified on Integrated Host)
Command executed on `Health-Tribe-App-integration/`:
```bash
flutter build ios --config-only --no-codesign --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.15:8000
bash healthtribe_care_intelligence/tools/measure_native_sizes.sh Health-Tribe-App-integration
```
- **CocoaPods Result:** `pod install` succeeded (`275.8s`, Xcode `26.6`, CocoaPods `1.17.0`).
- **Existing Plugin Compatibility Preserved:** `google_mlkit_pose_detection: 0.12.1`, `google_mlkit_object_detection: 0.13.1`, `google_mlkit_image_labeling: 0.12.1`, `google_mlkit_commons: 0.8.1`, `GoogleMLKit ~> 6.0.0` unchanged.
- **Measured Integrated `ios/Pods/` Footprint:**
  - Newly added Care Pods: `MLKitLanguageID` (`18M`), `MLKitNaturalLanguage` (`3.9M`), `MLKitTextRecognition` (`2.3M`), `MLKitTextRecognitionCommon` (`101M`), `MLKitTextRecognitionDevanagari` (`2.9M`), `MLKitBarcodeScanning` (`42M`).
  - Pre-existing Vision/Common/Pose/Object Pods retained: `GoogleMLKit` (`1.5M`), `MLKitCommon` (`9.7M`), `MLKitVision` (`1.9M`), `MLKitVisionKit` (`88M`), `MLKitXenoCommon` (`59M`), `MLKitImageLabeling` (`8.7M`), `MLKitImageLabelingCommon` (`1.6M`), `MLKitImageLabelingCustom` (`3.0M`), `MLKitObjectDetection` (`6.1M`), `MLKitObjectDetectionCommon` (`2.9M`), `MLKitObjectDetectionCustom` (`3.0M`), `MLKitPoseDetection` (`7.0M`), `MLKitPoseDetectionAccurate` (`10M`), `MLKitPoseDetectionCommon` (`1.7M`).

### B. Native Binary Build Blockers on Current Workstation
1. **iOS `xcodebuild` / IPA Archive:** `flutter build ios --release --no-codesign` resolved CocoaPods cleanly but halted in Xcode because **Xcode `26.6` lacks the downloadable `iOS 26.5` Platform SDK** (`{ generic:1, platform:iOS }`) and no Apple signing identity/profile was applied.
2. **Android APK Build:** `Unable to locate Android SDK` and no `android/gradlew` wrapper present in `Health-Tribe-App-integration`.
3. **Rule Enforced:** No Android APK deltas, thinned IPA sizes, device OCR accuracy, or physical-device latencies have been fabricated or extrapolated.

---

## 2. Mandatory Pre-Activation Physical Device Gates
Before setting `careIntelligenceFeatureFlagsProvider` `masterEnabled = true` in any staging or production build:
1. Install Android SDK + generate Gradle wrapper in CI / release Mac and verify `flutter build apk --release --split-per-abi` (confirming `android/app/proguard-rules.pro` ML Kit keep rules under R8).
2. Install Xcode iOS Platform component + signing profile and run `flutter build ipa --release --analyze-size` + `measure_native_sizes.sh` to record exact pre- vs post-integration release deltas.
3. Run `healthtribe_care_intelligence/integration_test/native_mlkit_integration_test.dart` on real iOS and Android devices verifying:
   - Latin + Devanagari script OCR accuracy and bounding boxes
   - Language ID on English, Hindi (Devanagari & Romanized), and Hinglish
   - Barcode check-digit validation and blocked `upi://` / URL handling
   - Offline model availability after initial model setup
   - Concurrent coexistence of Care OCR/Barcode with existing Pose/Object/ImageLabeling + peak RSS / P50 & P95 latencies.
