# HEALTH TRIBE RC4.4.1 — CONSOLE-READY STORE DECLARATIONS, METADATA & REVIEW NOTES

Generated for RC4.4.1 corrective & compliance audit candidate (`integrate/rc4.4.1-corrective-candidate`).
Native billing production flags remain OFF (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`).
Live OMS/logistics automatic writeback remains OFF (`HT_COMMERCE_OPS_ENABLED=0`).

---

## 1. Google Play Data Safety Form (Console-Ready Draft)

- **Collects or shares required user data types?** Yes (Collects user data; **does NOT sell user data**; does **not** use Health Connect / HealthKit data for advertising or commercial targeting).
- **Is all user data collected encrypted in transit?** Yes (HTTPS / TLS 1.2+, `android:usesCleartextTraffic="false"`, `network_security_config.xml`).
- **Provides a way for users to request that their data is deleted?** Yes:
  - In-app: `Profile -> Settings -> Account Management -> Delete Account` (`DeleteAccountPage`)
  - Web URL: `https://healthtribe.co.in/delete-account`
- **Independent security review badge:** Not claimed unless formally certified.

### Data Types Collected & Purposes

| Category | Data Type | Collected | Shared (with Consent / Processor) | Ephemeral? | Required / Optional | Purposes |
|---|---|---|---|---|---|---|
| Personal info | Name, Public Handle/Username | Yes | No (public handle shown per user privacy settings) | No | Optional (name/display) | App functionality, Account management |
| Personal info | Phone number | Yes | Cognito / OTP SMS provider (Auth only) | No | Required (Account auth) | Account management, Security & fraud prevention |
| Personal info | Email address | Yes | Support / Grievance tickets when submitted | No | Optional | App functionality, Customer support |
| Health and fitness | Fitness info (Steps, Exercise, Distance, Run routes, Hydration, Sleep) | Yes | Never shared for ads/commercial targeting | No | Optional (user-initiated) | App functionality (personal fitness & hydration tracking; UCGE verified challenge scoring) |
| Health and fitness | Health info (Heart rate, resting HR, HRV, BP, blood glucose, SpO2, body temp, weight, nutrition logs) | Yes | Google Gemini API receives **only user-initiated meal/food text/photos after explicit opt-in consent** (`ai_nutrition_processing`); Health Connect / HealthKit vitals are NEVER sent to commercial product recommendations or ads | No | Optional (user-initiated) | App functionality, Personal wellness insights |
| Location | Precise & Approximate Location | Yes | Optional GPS privacy zone masking; shared social Run/Trek routes strictly follow user visibility choice | No | Optional (GPS Run/Trek & serviceability pincode) | App functionality (Run V2, Trek navigation/recording, commerce serviceability) |
| Photos and videos | Photos / Meal images / Selfies / Stories / Trek pins | Yes | Meal photos sent to server -> Google Gemini ONLY after explicit opt-in AI consent; public posts/stories visible per user audience settings | No | Optional (user-initiated) | App functionality (KliK AI meal scan, Social Stories, Trek memories) |
| Audio | Voice recordings / Audio | Yes | On-device Speech-to-Text (`speech_to_text`); resulting food text transcript sent to Gemini ONLY on user submission & explicit AI consent | Yes (audio not persisted as media unless posted) | Optional (user-initiated) | App functionality (YAP voice meal logging) |
| Financial info | Purchase history (Physical orders, Razorpay payment verification refs, Loyalty Coin ledger) | Yes | Razorpay Payment Gateway (for physical goods orders only) | No | Optional (when ordering physical goods) | App functionality, Fraud prevention & compliance |
| App info and performance | Crash logs & Diagnostics (Firebase Crashlytics / Analytics / PerfLogger) | Yes | Google Firebase (diagnostic/telemetry boundaries) | No | Required for stability | Analytics (non-health), App functionality |
| Device or other IDs | Push notification token / Device identifier | Yes | OneSignal Push Delivery | No | Optional (notification permission) | App functionality, Push notifications |

> **IMPORTANT VERIFICATION NOTE ON `Contacts`:** Unused `READ_CONTACTS` permission has been removed from `AndroidManifest.xml` (`DeviceContactsService` has zero active callers). Do NOT declare Contacts collection in Play Data Safety unless a future contacts feature is explicitly added.

---

## 2. Google Play Health Apps Declaration

- **Category / Features:** Fitness & Activity Tracking, Nutrition & Hydration Management, Wellness Coaching (non-medical).
- **Medical Device / Clinical Claim:** **NO** — Health Tribe is strictly informational and wellness-focused (`Terms & Conditions §2`). It does not diagnose, treat, cure, or prevent any disease.
- **Health Connect Data Minimization (Verified 1:1 against `AndroidManifest.xml` & `health_sync_service.dart`):**
  - Declared READ scopes (`13`): `READ_STEPS`, `READ_HEART_RATE`, `READ_RESTING_HEART_RATE`, `READ_HEART_RATE_VARIABILITY`, `READ_ACTIVE_CALORIES_BURNED`, `READ_SLEEP`, `READ_WEIGHT`, `READ_BLOOD_PRESSURE`, `READ_BLOOD_GLUCOSE`, `READ_OXYGEN_SATURATION`, `READ_BODY_TEMPERATURE`, `READ_EXERCISE`, `READ_DISTANCE`.
  - Unused `WRITE_EXERCISE`, `READ_BODY_FAT`, and `READ_TOTAL_CALORIES_BURNED` removed from `AndroidManifest.xml`.
  - Hardware & Health Connect data stays isolated behind the backend Platform Data Firewall (`test_rc4_4_legal_firewall_billing_deeplinks.py`) and is never consumed by `product_recommendations` or advertising.

---

## 3. Apple App Store Privacy Nutrition Label (`PrivacyInfo.xcprivacy`)

- **Tracking (`NSPrivacyTracking`):** `false` (no IDFA / cross-app ad tracking).
- **Data Linked to User (`NSPrivacyCollectedDataTypeLinked = true`, `Tracking = false`):**
  - Health & Fitness (`App Functionality`) — strictly isolated from commercial targeting & ads
  - Contact Info: Name, Phone Number (`App Functionality`), Email Address (`App Functionality` / Support)
  - Location: Precise Location (`App Functionality` — Run V2, Trek, Pincode)
  - User Content: Photos or Videos (`App Functionality`), Audio Data (`App Functionality`)
  - Identifiers: User ID, Device ID (`App Functionality`, `Analytics`)
  - Usage Data: Product Interaction (`Analytics`)
- **Required Reason APIs Declared (`NSPrivacyAccessedAPITypes`):**
  - `NSPrivacyAccessedAPICategoryUserDefaults`: `CA92.1`, `1C8F.1`
  - `NSPrivacyAccessedAPICategoryFileTimestamp`: `C617.1`
  - `NSPrivacyAccessedAPICategoryDiskSpace`: `E174.1`
  - `NSPrivacyAccessedAPICategorySystemBootTime`: `35F9.1`
- **Action Item before Archive:** Notice `NSPrivacyCollectedDataTypeContacts` remains in `PrivacyInfo.xcprivacy` because `AppDelegate.swift` retains `CNContactStore`; either remove the unused `readContacts` method + `PrivacyInfo` Contacts entry before final archive OR document its unused status explicitly during App Store Connect Nutrition Label entry.

---

## 4. Age Rating Answers (Both Stores)

- **User-Generated Content (UGC) / Social Feed / Stories / Comments:** Yes (`Moderate / Frequently` -> Mitigated via Moderation v5 reporting, user blocking, muting, hidden-content filtering, `CHILD_SAFETY/ILLEGAL_CONTENT`, `SELF_HARM`, `VIOLENCE`, `NUDITY` categories, and Terms minimum age 18+ or parental consent).
- **AI Chat / Generative Content:** Yes (KliK / YAP bounded exclusively to nutrition & wellness guidance, medical disclaimer, explicit third-party consent dialog, and in-chat `'Report response'` action).
- **Medical / Wellness Information:** Yes (Informational wellness only; non-medical).
- **Unrestricted Web Access / Gambling / Real-Money Wagering / Contests:** **NO** (1 Gold = 1,000 Silver loyalty coins have zero cash-out, zero bank/UPI transfer, zero wagering).
- **Recommended Rating Target:** **12+ / Teen (Play: Teen / Parental Guidance)** due to social UGC & wellness metrics (confirm exact IARC questionnaire responses in Play Console).

---

## 5. Required Permission Demonstration Video Scripts (Play Console Review)

1. **Location / Foreground Service (`FOREGROUND_SERVICE_LOCATION`, `ACCESS_FINE_LOCATION`):**
   - Start from KliK Stack wheel -> tap **Run** -> accept GPS readiness disclosure -> grant location -> start run -> lock screen / background app briefly -> show ongoing foreground notification -> resume & tap Finish -> show Run Recap + Privacy Zone masking.
2. **Health Connect (`READ_*` scopes):**
   - Open KliK Fitness -> tap circular Data Source button -> open Health Connect permission prompt -> grant Steps / Heart Rate / Sleep -> return to Fitness card showing synced metrics and read-only source attribution.
3. **Camera & Microphone (KliK AI Food Scan & YAP Voice Log):**
   - Open KliK -> Camera/YAP -> show explicit **AI Food Analysis Consent** dialog (`Agree & Continue`) -> capture meal image OR record spoken food log -> show nutrition breakdown -> show `'Report response'` button.

---

## 6. Store Metadata & App Review Notes (Apple & Google)

### Suggested Reviewer Notes (Substitute Authorized UAT Credentials at Submission Time)
- **Authentication (OTP-Independent Reviewer Access):**
  - **Apple Review Account (configured in UAT when `APPLE_REVIEW_LOGIN_ENABLED=true` & `OTP_AUTH_MODE=custom_auth`):** Phone `+91 9234567890`, OTP code from `APPLE_REVIEW_CODE` (stored server-side, restricted scope, isolated in `apple_review_login_attempts`).
  - **Google Play Review Account:** **PENDING PROVISIONING** — mirror the restricted OTP-independent reviewer gate (`GOOGLE_REVIEW_LOGIN_ENABLED` / Play test account in UAT Cognito) and verify login on signed AAB against UAT before Play submission.
- **HealthKit & Health Connect Usage:** Used strictly for personal fitness tracking, daily wellness insights, and verified UCGE challenge qualification. Never sold or used for advertising/commercial recommendations.
- **Third-Party AI Processing (Google Gemini):** Triggered solely upon user-initiated meal photo/voice food logging (across `VoiceLoggingSheet`, `FullCameraScreen`, `NutritionPage`, and `CodyScreen`) after explicit opt-in consent (`AI Food Analysis Consent` dialog & `Consent & Permissions`). Outputs include non-medical disclaimer and an inline `'Report response'` control.
- **Payments & Digital Goods:** Physical wellness merchandise checkout uses Razorpay with verified server cart/inventory/return/refund reconciliation. Unapproved digital Club paid tiers remain disabled (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`, `commercial_approved=false`). Earned Gold/Silver coins have zero cash withdrawal.
- **UGC & Safety:** Users can block accounts, hide/mute content, and report users/posts/comments/AI outputs (including Child Safety/CSAM, Self-Harm, Violence, Harassment, Privacy Violation). Users can request account deletion in-app (`Profile -> Settings -> Delete Account`) or at `https://healthtribe.co.in/delete-account`.
