# NATIVE iOS AND ANDROID CONSOLIDATED CHANGES

## iOS (`ios/Runner` + `ios/NutritionWidgetExtension`)
- **Verified Build (`2026-12-17`):** `flutter build ios --debug --no-codesign --no-pub --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 --dart-define=ENABLE_DISCOVER_PRODUCTS=true` succeeded in `80.1s`.
- **Embedded Extensions Confirmed in `build/ios/iphoneos/Runner.app/PlugIns/`:**
  - `NutritionWidgetExtension.appex` (`HealthTribeAdvancedWidgets.swift`, `HealthTribeLiveActivity.swift`, `HealthTribeSharedWidgetModels.swift`, `NutritionWidgetView.swift`, `HealthTribeNutritionWidget.swift`).
  - `OneSignalNotificationServiceExtension.appex` (unwrapped `UNNotificationRequest` build fix preserved).
- **`Info.plist`:** Reconciles `NSSupportsLiveActivities = true`, `NSSupportsLiveActivitiesFrequentUpdates = false`, and `NSAllowsLocalNetworking = true` (dev LAN QA connectivity).
- **Live Activity Channel:** `LiveActivityPlatformChannel.swift` enforces non-empty digest `accountScope`, `sessionGeneration`, and `expiresAtMs > nowMs`.
- **Signing Identity:** `Apple Development: Nirmala Panchole (95NB52V7GK)` (`E87C20AC402D1F7114F1A32CB45B6CD1E35B6A74`) present on Mac. Pre-existing `Admin’s iPhone` build untouched until founder approval.

## Android (`android/app/src/main/kotlin/com/healthtribe/app`)
- **Consolidated Source:** `MainActivity.kt`, `Stage4WidgetSnapshotReader.kt`, `Stage4AdvancedWidgetProviders.kt`, `LiveActivityNotificationManager.kt` (`IMPORTANCE_LOW`, `setOnlyAlertOnce`, `setUsesChronometer`), `AndroidManifest.xml` (`exported="false"` providers), `stage4_card_widget_layout.xml`, `stage4_card_widget_info.xml`.
- **Verification on Mac:** `xmllint --noout` -> `ANDROID_XML_LINT_OK`. Gradle Kotlin compilation is `BLOCKED_ENV` locally (no Android SDK/Gradle installed); run in CI:
  `cd canonical_repositories/app/android && ./gradlew :app:compileDevDebugKotlin :app:processDevDebugResources`
