# NATIVE BUILD EVIDENCE

- **Post-Consolidation iOS Build (`integrate/stage5-final-app` @ `bf5f4ce8`):**
  - Command: `flutter build ios --debug --no-codesign --no-pub --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 --dart-define=ENABLE_DISCOVER_PRODUCTS=true`
  - Result: `Xcode build done. 80.1s`, built `build/ios/iphoneos/Runner.app` containing both `NutritionWidgetExtension.appex` and `OneSignalNotificationServiceExtension.appex`.
- **Signed Profile Device Build Preserved on `Admin’s iPhone`:**
  - Previously installed signed Stage 1 AOT `--profile` build (`228.7MB`, `CODESIGN_PROFILE_STRICT_OK` w/ identity `Apple Development: Nirmala Panchole (95NB52V7GK)`) remains intact on device; NOT overwritten without explicit founder approval.
- **Android Build:** `xmllint --noout` passed on updated AndroidManifest + widget layouts (`ANDROID_XML_LINT_OK`); Kotlin compilation requires Android CI SDK (`./gradlew :app:compileDevDebugKotlin :app:processDevDebugResources`).
