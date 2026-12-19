# Health Tribe RC4.4.1 — Cross-Platform App Store & Google Play Submission Compliance Audit

**Candidate Branch:** `integrate/rc4.4.1-corrective-candidate`
**Preserved Frozen RC4.4 Tag:** `rc/rc4.4-release-consolidation-20261219`
**Audit Standard:** Evidence-based inspection of actual native manifests, entitlements, privacy manifests, PostgreSQL legal records, Dart/FastAPI/Admin security boundaries, and local release artifacts. No external store portal upload, no production billing activation, and no live external UAT device testing was performed on this host.

---

## Executive Readiness Summary

| Store | Total Items (`1–14`) | `PASS` / `PASS_CONFIG` / `PASS_LOCAL_PENDING_DOMAIN` | `FAIL` (Action Required) | `BLOCKED` (Env / Signing / External) |
|---|---:|---:|---:|---:|
| **Apple App Store (iOS)** | 14 | 9 (`IOS-02..05, 08..13` incl. UAT/domain pending) | **1** (`IOS-07` Legal Policies) | **4** (`IOS-01, 06, 14` + `IOS-11` live UAT verify) |
| **Google Play (Android)** | 14 | 9 (`AND-02..06, 08..09, 11..12` incl. config/manifest) | **2** (`AND-07` Legal Policies, `AND-13` `assetlinks.json` SHA-256) | **3** (`AND-01, 10, 14` — SDK/Keystore/Reviewer/UAT) |

**Current Submission Verdict:** **NOT READY FOR STORE UPLOAD WITHOUT CLOSING THE `FAIL` AND `BLOCKED` GATES BELOW.** All technical SDK/code/manifest/consent/firewall remediations within local control are implemented and verified locally.

See itemized line-by-line registers:
- [APP_STORE_COMPLIANCE_REGISTER.csv](file:///Users/nirmalapanchole/health-tribe-integrations/rc4_4_1_handover_staging/matrices/APP_STORE_COMPLIANCE_REGISTER.csv)
- [GOOGLE_PLAY_COMPLIANCE_REGISTER.csv](file:///Users/nirmalapanchole/health-tribe-integrations/rc4_4_1_handover_staging/matrices/GOOGLE_PLAY_COMPLIANCE_REGISTER.csv)
- [CONSOLE_SUBMISSION_DECLARATIONS.md](file:///Users/nirmalapanchole/health-tribe-integrations/rc4_4_1_handover_staging/CONSOLE_SUBMISSION_DECLARATIONS.md)

---

## Itemized Findings (`1–14`)

### 1. Android Release AAB, Merged Manifest, SDKs, Permissions & Native Compatibility (`AND-01..04`)
- **Build & Signing (`AND-01` — `BLOCKED`):** Local macOS host lacks Android SDK (`flutter doctor` reports `Unable to locate Android SDK` / `NO_ANDROID_SDK`) and `app/android/key.properties` release keystore is intentionally absent. Release APK/AAB generation and `bundletool` APKS inspection must run on the Android CI/signing host.
- **SDK Targets & 16KB Pages (`AND-02` — `PASS_CONFIG`):** `app/android/app/build.gradle.kts` compiles and targets `flutter.compileSdkVersion` / `flutter.targetSdkVersion` (`API 36` under current Flutter SDK), `minSdk = max(flutter.minSdkVersion, 26)` (`26`), `ndkVersion = "28.2.13676358"` (NDK r28 natively supports 16KB ELF alignment), R8 `isMinifyEnabled = true`, and `isShrinkResources = true`.
- **Manifest Permissions & Photo Picker (`AND-03` — `PASS`):** `app/android/app/src/main/AndroidManifest.xml` explicitly removes legacy `READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE`, `READ_MEDIA_IMAGES`, and `READ_MEDIA_VIDEO` via `tools:node="remove"` in favor of Android Photo Picker (`image_picker`), enforces `android:allowBackup="false"` and `android:usesCleartextTraffic="false"`. Unused `READ_CONTACTS` permission was removed (`DeviceContactsService` has 0 callers).
- **Health Connect Parity (`AND-04` — `PASS`):** Removed unused `WRITE_EXERCISE`, `READ_BODY_FAT`, and `READ_TOTAL_CALORIES_BURNED`; added missing `READ_RESTING_HEART_RATE` and `READ_HEART_RATE_VARIABILITY` so declared permissions match `health_sync_service.dart` 1:1 (13 read scopes).

### 2. iOS Archive, Entitlements, Info.plist, Privacy Manifest & Required Reason APIs (`IOS-01..06`)
- **Signed Archive (`IOS-01` — `BLOCKED`) / Debug Build (`IOS-02` — `PASS`):** Unsigned `flutter build ios --debug --no-codesign` built cleanly (`Runner.app`). Signed `.ipa` archive is blocked because zero Distribution provisioning profiles are installed locally (`Apple Development: Nirmala Panchole (95NB52V7GK)` only).
- **Info.plist Hygiene (`IOS-03`, `IOS-04` — `PASS`):** Removed debug Bonjour services (`_dartobservatory._tcp`, `_dartvm._tcp`), debug `NSLocalNetworkUsageDescription`, unused `NSCalendarsUsageDescription`, unused `NSHealthUpdateUsageDescription`, and legacy `api.healthtribe.app` ATS exception (`NSAllowsLocalNetworking=true` also removed; `NSAllowsArbitraryLoads=false` retained).
- **Privacy Manifest (`IOS-05` — `PASS` with cleanup note):** `PrivacyInfo.xcprivacy` declares `NSPrivacyTracking=false`, non-tracking linked data types, and Required Reason API codes (`CA92.1`, `1C8F.1`, `C617.1`, `E174.1`, `35F9.1`). Dead-code note: `ios/Runner/AppDelegate.swift` still contains `CNContactStore` `readContacts` (no Flutter caller); remove both `readContacts` and `Contacts` from `PrivacyInfo.xcprivacy` before archive if Contacts is not used.
- **Entitlements (`IOS-06` — `BLOCKED_RELEASE_ENV`):** `Runner.entitlements` configures `group.com.healthtribe.app`, `applinks:healthtribe.co.in` / `www.healthtribe.co.in`, HealthKit (`com.apple.developer.healthkit`), and APNs (`aps-environment=development`, switched to `production` automatically by Distribution provisioning profile on Xcode archive).

### 3. Eight Canonical Legal Policies (`IOS-07`, `AND-07` — `FAIL`)
- Audited all 8 rows in PostgreSQL `legal_document_versions`: `privacy`, `terms`, `grievance_redressal`, `community_guidelines`, `refund_cancellation`, `shipping_delivery`, `rewards_loyalty`, `health_wellness_disclaimer`.
- Technical delivery (`GET /api/legal/documents`, `POST /api/legal/acceptances`, `LegalPoliciesHubScreen`, Web Admin Maker-Checker & `healthtribe.co.in` SSR routes) works cleanly.
- **Mandatory Store Blocker (`FAIL`):** `privacy` and `terms` still contain `"Effective Date: 19 December 2026 (Pending Final Legal Review)"`; `terms` marks GSTIN/CIN registration pending, and `grievance_redressal` marks Grievance Officer phone number and physical office address pending final legal sign-off. Legal counsel must publish approved final versions via Admin before store submission.

### 4. Third-Party AI Consent & AI Response Reporting (`IOS-08`, `AND-08` — `PASS`)
- Added `ai_nutrition_processing` (`false` opt-in default) to backend `repositories/legal_policies.py` (`ALLOWED_PURPOSES`, `DEFAULT_PURPOSE_STATES`).
- Created `app/lib/features/legal/ai_consent_helper.dart` enforcing explicit opt-in dialog (`AI Food Analysis Consent` disclosing Google Gemini processor, scope of meal photo/text/voice data only, exclusion of HealthKit/Health Connect/vitals/contacts, and revocation path) before AI calls in `VoiceLoggingSheet`, `FullCameraScreen`, `NutritionPage`, and `CodyScreen`.
- Added `'AI Food & Wellness Processing (Google Gemini)'` switch in `ConsentPermissionsScreen` (`Profile -> Settings -> Legal & Policies -> Consent & Permissions`).
- Added inline `'Report response'` action chip on completed YAP AI bubbles backed by `LegalPolicyService.instance.submitGrievance(...)` (`'ai_nutrition_processing'`).

### 5. HealthKit & Health Connect Minimization & Commercial Isolation (`IOS-09`, `AND-04`, `AND-05` — `PASS`)
- Zero HealthKit write scopes (`NSHealthUpdateUsageDescription` removed) and zero Health Connect write scopes.
- Platform Data Firewall (`backend/tests/test_rc4_4_legal_firewall_billing_deeplinks.py`) verifies HealthKit, Health Connect, `user_vitals`, and health issues never leak into `product_recommendations` or ad/sponsored surfaces.

### 6. Social Reporting, Child Safety, Blocking, Muting, Deletion & Grievance (`IOS-10`, `AND-09` — `PASS` local; env flag check for UAT)
- Extended `ContentReportReason` and `ApiContentReportService` with explicit `childSafety` (`ILLEGAL_CONTENT`), `selfHarm` (`SELF_HARM`), `violence` (`VIOLENCE`), and `nudity` (`NUDITY`) aligned with Moderation v5, plus `ModerationRepository` mute/block/hide controls.
- Verified in-app deletion (`DeleteAccountPage`) and web account deletion route (`healthtribe.co.in/delete-account`) plus public `/api/legal/grievances`.
- Deployment requirement: Ensure `HT_MODERATION_B2_API_ENABLED=1` is set in UAT/production backend environments.

### 7. Restricted OTP-Independent Reviewer Accounts (`IOS-11` — `PASS_CONFIG_PENDING_UAT`, `AND-10` — `BLOCKED`)
- **Apple Review:** `backend/services/apple_review_login.py` and `test_apple_review_uat_configuration.py` (`7/7` tests) validate OTP-independent custom-auth reviewer gate with rate/attempt tracking (`apple_review_login_attempts`). Live verification against UAT Cognito remains `BLOCKED` pending UAT run.
- **Google Play Review (`BLOCKED`):** No dedicated Google Play reviewer account/bypass flag is provisioned in UAT Cognito yet (`CONSOLE_SUBMISSION_DECLARATIONS.md §6`).

### 8. GPS, Camera, Microphone, Notifications, Widgets & Background Execution (`IOS-03..06`, `AND-03`, `AND-06` — `PASS` / `PASS_CONFIG`)
- **Run V2 GPS Foreground Service:** `run_tracker.dart` configures `AndroidSettings(foregroundNotificationConfig: ...)` paired with `FOREGROUND_SERVICE_LOCATION`. Camera/Location/BT features are marked `android:required="false"`.
- **On-device Speech & Camera:** Used only on user action; YAP AI transfer gated by `AiConsentHelper`.
- **Notifications & Widgets:** OneSignal notification extension + WidgetKit (`NutritionWidgetExtension`) + App Group `group.com.healthtribe.app` verified; idle hydration aperture pauses animation when backgrounded or under reduced motion.

### 9. Club Tiers, Loyalty Coins & Billing Segregation (`IOS-12`, `AND-11` — `PASS`)
- All 4 PostgreSQL `club_tiers` rows remain `commercial_approved = false`, `price_paise = 0`, `native_billing_enabled = false`, `benefit_classification = 'MIXED_UNAPPROVED'`.
- `HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, and `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0` remain OFF; Razorpay checkout is restricted exclusively to physical commerce (`PaymentRoutingDecision` tests).

### 10. Physical Commerce E2E & Support (`AND-12`, Backend Store Suite — `PASS`)
- Cart, Razorpay payment verification, late-capture refund recovery, cancellation, return/RTO, coin reservation/restoration, legal snapshot binding, and customer support are verified locally across C01–C16, H2B, commerce integration, and support regression suites. Live Uniware/Shiprocket writeback stays OFF (`HT_COMMERCE_OPS_ENABLED=0`).

### 11. Android App Links & iOS Universal Links (`IOS-13` — `PASS_LOCAL_PENDING_DOMAIN`, `AND-13` — `FAIL_PENDING_KEYSTORE`)
- **iOS AASA (`IOS-13`):** `/.well-known/apple-app-site-association` serves valid JSON for `U3DL6N6NNL.com.healthtribe.app`; live domain TLS check at `https://healthtribe.co.in/.well-known/apple-app-site-association` is pending external UAT/DNS verification.
- **Android Asset Links (`AND-13` — `FAIL_PENDING_KEYSTORE`):** Because upload/Play App Signing keystore SHA-256 fingerprint (`ANDROID_SHA256_CERT_FINGERPRINTS`) is unset locally, `/.well-known/assetlinks.json` emits `[]` (`X-AssetLinks-Status: unconfigured-missing-sha256`).

### 12–14. Console Declarations, UAT Signed Build Tests & Final Registers
- Console-ready Data Safety, Health Apps, Privacy Nutrition Label, Age Rating, Permission Demo Scripts, and Review Notes are documented in [CONSOLE_SUBMISSION_DECLARATIONS.md](file:///Users/nirmalapanchole/health-tribe-integrations/rc4_4_1_handover_staging/CONSOLE_SUBMISSION_DECLARATIONS.md).
- Signed Release AAB & Distribution IPA execution against live UAT (`IOS-14`, `AND-14`) remain `BLOCKED` pending keystore, App Store Distribution profile, and authorized UAT verification.
