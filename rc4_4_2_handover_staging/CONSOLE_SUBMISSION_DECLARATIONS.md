# HEALTH TRIBE RC4.4.2 — CONSOLE-READY STORE DECLARATIONS, METADATA & REVIEW NOTES

Generated for RC4.4.2 release closure (`integrate/rc4.4.2-release-closure`).
Native billing flags remain OFF (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`).
Live OMS/logistics automatic writeback remains OFF (`HT_COMMERCE_OPS_ENABLED=0`).

---

## 1. Google Play Data Safety Form (Console-Ready Draft)

- **Collects or shares required user data types?** Yes (Collects user data; **does NOT sell user data**; does **not** use Health Connect / HealthKit data for advertising or commercial targeting).
- **Is all user data collected encrypted in transit?** Yes (HTTPS / TLS 1.2+, `android:usesCleartextTraffic="false"`, `network_security_config.xml`).
- **Provides a way for users to request that their data is deleted?** Yes:
  - In-app: `Profile -> Settings -> Account Management -> Delete Account` (`DeleteAccountPage`)
  - Web URL: `https://healthtribe.co.in/delete-account` (verified live HTTP `200 OK`)

### Data Types Collected & Purposes

| Category | Data Type | Collected | Shared (Explicit Consent / Processor) | Ephemeral? | Required / Optional | Purposes |
|---|---|---|---|---|---|---|
| Personal info | Name, Public Handle/Username | Yes | No (public handle shown per user privacy settings) | No | Optional | App functionality, Account management |
| Personal info | Phone number | Yes | Cognito / OTP SMS provider (Auth only) | No | Required | Account management, Security & fraud prevention |
| Personal info | Email address | Yes | Support / Grievance tickets when submitted | No | Optional | App functionality, Customer support |
| Health and fitness | Fitness info (Steps, Exercise, Distance, Run routes, Hydration, Sleep) | Yes | Never shared for ads/commercial targeting | No | Optional | App functionality (fitness & hydration tracking; UCGE verified challenge scoring) |
| Health and fitness | Health info (Vitals, Sleep, Lab reports, Nutrition logs) | Yes | Two separate fail-closed opt-in consents: `ai_nutrition_processing` (meal photos/voice text -> Gemini) and `ai_health_lab_processing` (health chat/lab docs -> Gemini); HealthKit/Health Connect vitals never enter commercial recommendations | No | Optional | App functionality, Personal wellness insights |
| Location | Precise & Approximate Location | Yes | Optional GPS privacy zone masking; shared social routes follow user visibility choice | No | Optional | App functionality (Run V2, Trek recording, commerce pincode serviceability) |
| Photos and videos | Meal photos / Lab reports / Selfies / Stories / Trek pins | Yes | Meal photos/lab docs sent to Google Gemini ONLY after server-verified opt-in consent for the exact purpose | No | Optional | App functionality, Social stories |
| Audio | Voice speech-to-text transcripts | Yes | On-device Speech-to-Text (`speech_to_text`); transcript text sent to Gemini ONLY on submit & verified `ai_nutrition_processing` consent | Yes (audio not stored unless explicitly saved) | Optional | App functionality (YAP voice logging) |
| Financial info | Purchase history (Physical orders, Razorpay refs, Loyalty Coin ledger) | Yes | Razorpay Payment Gateway (physical commerce only) | No | Optional | App functionality, Fraud prevention & compliance |
| App info and performance | Crash logs & Diagnostics (Firebase Crashlytics / Analytics / PerfLogger) | Yes | Google Firebase (diagnostic/telemetry boundaries) | No | Required for stability | Analytics (non-health), App functionality |
| Device or other IDs | Push notification token / Device identifier | Yes | OneSignal Push Delivery | No | Optional | App functionality, Push notifications |

- **Contacts Note (`Verified Zero Collection`):** `READ_CONTACTS` on Android and the native iOS `CNContactStore` channel (`AppDelegate.swift` + `Info.plist` + `PrivacyInfo.xcprivacy`) are both removed (`DeviceContactsService` has 0 active callers). Do **not** declare Contacts in Play Data Safety or App Store Nutrition Labels.

---

## 2. Google Play Health Apps Declaration

- **Category / Features:** Fitness & Activity Tracking, Nutrition & Hydration Management, Wellness Coaching (non-medical).
- **Medical Device / Clinical Claim:** **NO** — informational wellness only (`Terms & Conditions`).
- **Health Connect Data Minimization (`13` read scopes):** `READ_STEPS`, `READ_HEART_RATE`, `READ_RESTING_HEART_RATE`, `READ_HEART_RATE_VARIABILITY`, `READ_ACTIVE_CALORIES_BURNED`, `READ_SLEEP`, `READ_WEIGHT`, `READ_BLOOD_PRESSURE`, `READ_BLOOD_GLUCOSE`, `READ_OXYGEN_SATURATION`, `READ_BODY_TEMPERATURE`, `READ_EXERCISE`, `READ_DISTANCE` (`0` write scopes). Isolated from ads and `product_recommendations`.

---

## 3. Apple App Store Privacy Nutrition Label (`PrivacyInfo.xcprivacy`)

- **Tracking (`NSPrivacyTracking`):** `false`.
- **Data Linked to User (`NSPrivacyCollectedDataTypeLinked = true`, `Tracking = false`):** Health & Fitness (`App Functionality`), Contact Info (Name, Phone Number, Email Address — Contacts removed), Location (`App Functionality`), Photos/Videos & Audio (`App Functionality`), User ID & Device ID (`App Functionality`, `Analytics`), Usage Data (`Analytics`).
- **Required Reason APIs Declared:** UserDefaults (`CA92.1`, `1C8F.1`), FileTimestamp (`C617.1`), DiskSpace (`E174.1`), SystemBootTime (`35F9.1`).
- **Archive Verification Note:** `Podfile.lock` lists `FirebaseAnalytics/AdIdSupport (10.29.0)`, while `strings` on built `Runner.app/Runner` shows zero `ASIdentifierManager`, `advertisingIdentifier`, or `AppTrackingTransparency` symbols. Still, confirm with Xcode Release Archive / `FirebaseAnalytics` without-AdId pod option before App Store Connect submission.

---

## 4. Age Rating & Eligibility Notes (Both Stores)

- **User-Generated Content (UGC):** Mitigated via Moderation v5 (`ILLEGAL_CONTENT` CSAM reporting, `SELF_HARM`, `VIOLENCE`, `NUDITY`, mute, block, hide, appeals).
- **Generative AI:** Bounded to nutrition (`ai_nutrition_processing`) and separate health/lab (`ai_health_lab_processing`) opt-in scopes with non-medical disclaimer and inline `'Report response'`.
- **Gambling / Wagering:** **NO** (1 Gold = 1,000 Silver loyalty coins have zero cash-out or transfer).
- **Age Gate Discrepancy Flagged (`Action Recommended before Submission`):** Flutter login UI & EULA/Terms specify `18+` or parental consent, whereas `backend/routers/users.py` `dob_iso` validator currently checks `YYYY-MM-DD` format only without server-side under-13/under-18 enforcement. Recommended rating target remains **12+ / Teen** unless founder approves stricter 17+/18+ gate + backend enforcement.

---

## 5. Required Permission Demonstration Video Scripts (Play Console Review)

1. **Location / Foreground Service (`FOREGROUND_SERVICE_LOCATION`, `ACCESS_FINE_LOCATION`):** Stack wheel -> **Run** -> GPS readiness -> Start Run -> lock/background -> ongoing notification -> Finish -> Run Recap + Privacy Zone masking.
2. **Health Connect (`READ_*`):** KliK Fitness -> circular Data Source button -> Health Connect permissions -> grant Steps/HR/Sleep -> synced metrics with read-only attribution.
3. **Camera & Microphone (AI Consent Gate):** KliK Camera/YAP -> show **AI Food Analysis Consent** opt-in (`ai_nutrition_processing`) -> log food -> show `'Report response'`; show separate Health/Lab consent prompt (`ai_health_lab_processing`) on Lab/Health AI.

---

## 6. Store Metadata & App Review Notes (Apple & Google)

- **Apple Review Access:** Server-side OTP-independent gate implemented in `services/apple_review_login.py` + `apple_review_session.py` (`7/7` local tests passing). Provision restricted UAT Cognito reviewer identity & env vars before submission.
- **Google Play Review Access:** Implemented restricted OTP-independent backend & Cognito Lambda gate (`services/google_review_login.py`, `services/google_review_session.py`, `lambdas/cognito_otp/google_review_verify.py`, migration `20261219_15`, zero hardcoded prod identities; `test_rc4_4_2_store_review_and_legal_audit.py` passing locally). Provision restricted UAT Cognito reviewer account & `GOOGLE_REVIEW_*` env vars before Play upload.
- **8 Authoritative Canonical Legal Keys:** `terms`, `privacy`, `eula`, `community_guidelines`, `customer_policies`, `club_membership_rewards`, `consent_permissions`, `grievance_redressal`. Do **not** submit stores until `HealthTribe_Consolidated_Legal_and_Customer_Policies_v1.1.docx` is supplied, placeholder text in `terms`/`privacy`/`grievance_redressal` is replaced with owner-approved entity/GSTIN/Grievance Officer contact details, and `healthtribe.co.in/.well-known/*` serves direct HTTP 200 JSON.
