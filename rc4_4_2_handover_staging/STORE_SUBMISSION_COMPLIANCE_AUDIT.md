# Health Tribe RC4.4.2 — Cross-Platform App Store & Google Play Submission Compliance Audit

**Candidate Branch:** `integrate/rc4.4.2-release-closure`
**Preserved Prior Frozen Tags:** `rc/rc4.4.1-release-consolidation-20261219`, `rc/rc4.4-release-consolidation-20261219`, `rc/rc4.3-release-consolidation-20261219`, `rc/rc4.2-release-consolidation-20261219`, `rc/rc4.1-freeze-20261219`
**Audit Discipline:** Strictly separates `VERIFIED_LOCAL` (executable local evidence on isolated PG17 / macOS host), `VERIFIED_UAT` (none executed without UAT deployment), `BLOCKED_EXTERNAL` (signing/SDK/live domain/Cognito/GCP retention), and `OWNER_APPROVAL_REQUIRED` (legal DOCX v1.1 & statutory entity details).

---

## Executive Readiness Summary

| Store | Total Items (`14` each) | `VERIFIED_LOCAL` | `VERIFIED_UAT` | `OWNER_APPROVAL_REQUIRED` | `BLOCKED_EXTERNAL` |
|---|---:|---:|---:|---:|---:|
| **Apple App Store (iOS)** | 14 | **9** (`IOS-02, 03, 04, 05, 08, 09, 10, 11, 12`) | 0 | **1** (`IOS-07` Legal v1.1 DOCX & statutory placeholders) | **4** (`IOS-01, 06, 13, 14` — plus processor ZDR & live UAT) |
| **Google Play (Android)** | 14 | **10** (`AND-02..06, 08..12`) | 0 | **1** (`AND-07` Legal v1.1 DOCX & statutory placeholders) | **3** (`AND-01, 13, 14` — SDK/keystore, live `assetlinks.json`, AAB UAT) |

**Current Production Store Submission Verdict:** **NOT READY FOR PRODUCTION STORE UPLOAD.** All local source-code, AI server-consent, fail-closed client consent, Contacts removal, Google Play reviewer backend/Lambda code, and legal key reconciliation defects are closed cleanly in RC4.4.2; external signing, Android CI SDK build, live CloudFront/API deployment, UAT Cognito reviewer account setup, GCP Gemini ZDR confirmation, and legal v1.1 DOCX publication remain external/owner gates.

---

## Key RC4.4.2 Closures Over RC4.4.1

1. **P0 Server-Side AI Consent Enforcement (`IOS-08`, `AND-08`, `AI_CONSENT_AND_DATA_FLOW_INVENTORY.csv`):**
   - Added [services/ai_consent_guard.py](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend/services/ai_consent_guard.py) + migration [20261219_15_rc4_4_2_ai_consent_and_store_review.sql](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend/migrations/sql/20261219_15_rc4_4_2_ai_consent_and_store_review.sql) strictly separating **`ai_nutrition_processing`** (`nutrition.py`, `pattern_break.py`, `recommendation_engine.py`) from **`ai_health_lab_processing`** (`health.py`, `experts.py` reanalyze, `admin.py` document reparse, and optional authenticated `wellness.py`).
   - Enforced fail-closed HTTP `403 AI_CONSENT_REQUIRED` / `503 AI_CONSENT_VERIFICATION_UNAVAILABLE` (preserving explicit `detail` in `main.py`), canonical/linked account alias resolution, zero Gemini invocations on denied/declined/revoked/DB-unavailable/wrong-purpose requests, and uninterrupted manual tracking/food search fallback.
   - Fixed [ai_consent_helper.dart](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/app/lib/features/legal/ai_consent_helper.dart) so stale local cache and failed server saves never authorize AI sharing, separated Nutrition vs Health/Lab opt-in toggles in `ConsentPermissionsScreen`, gated `CodyScreen` (both modes), `DocumentListWidget`, `HealthDashboardScreen`, and `FocusSwitchPage`, and added unchecked opt-in consent box in Admin `EventWellness.tsx`.
   - Verified external processor retention boundary accurately: `GenerateContentConfig` offers no per-request training opt-out field; GCP Gemini API billing tier / zero-data-retention posture remains **`BLOCKED_EXTERNAL`**.

2. **Legal Policy Reconciliation (`IOS-07`, `AND-07`, `LEGAL_POLICY_CANONICAL_RECONCILIATION.csv`):**
   - Reconciled PostgreSQL `legal_documents` / `legal_document_versions` to the **exact 8 canonical keys**: `terms`, `privacy`, `eula`, `community_guidelines`, `customer_policies`, `club_membership_rewards`, `consent_permissions`, `grievance_redressal` (zero duplicates, zero mutations to historical acceptances or `33` `transaction_policy_snapshots`).
   - Corrected the RC4.4.1 register error (`refund_cancellation`, `shipping_delivery`, `rewards_loyalty`, `health_wellness_disclaimer` were misstated in prose/CSV).
   - Reported honestly as **`OWNER_APPROVAL_REQUIRED`** / `BLOCKED_MISSING_SOURCE_DOCX`: `HealthTribe_Consolidated_Legal_and_Customer_Policies_v1.1.docx` does not exist on this host, and published DB `terms`, `privacy`, and `grievance_redressal` still carry pending review/entity placeholders.

3. **iOS Contacts Dead-Code Removal (`IOS-03`, `IOS-05`):**
   - Confirmed zero Dart callers of `DeviceContactsService` across `lib/` and `test/`, then removed `import Contacts`, `CNContactStore` `readContacts`, `contactsChannel` from `AppDelegate.swift`, `NSContactsUsageDescription` from `Info.plist`, and `NSPrivacyCollectedDataTypeContacts` from `PrivacyInfo.xcprivacy`; kept `DeviceContactsService.getContacts()` returning `const <DeviceContact>[]`; verified `flutter build ios --debug --no-codesign` (`Runner.app`, `21.7s`) and confirmed zero `ASIdentifierManager` symbols in built binary (noting `Podfile.lock` lists `FirebaseAnalytics/AdIdSupport 10.29.0` for Archive verification).

4. **Google Play Restricted Reviewer Access (`AND-10`):**
   - Implemented [services/google_review_login.py](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend/services/google_review_login.py), [services/google_review_session.py](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend/services/google_review_session.py), [google_review_verify.py](file:///Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend/lambdas/cognito_otp/google_review_verify.py), wired `otp_login_service.py` & `verify_auth_challenge_response.py` & both Lambda deploy scripts (`zero` hardcoded prod credentials, fail-closed unless `GOOGLE_REVIEW_LOGIN_ENABLED=true` & `OTP_AUTH_MODE=custom_auth`), and added DB grant function `consume_google_review_grant` in migration `20261219_15`. Local suite passes; UAT Cognito user provisioning remains **`BLOCKED_EXTERNAL`**.

5. **Live Domain URL & Environment Probe (`IOS-13`, `AND-13`):**
   - Live curl verification observed `https://healthtribe.co.in/delete-account` returning HTTP `200`, `https://healthtribe.co.in/.well-known/apple-app-site-association` returning HTTP `301`, `https://healthtribe.co.in/.well-known/assetlinks.json` returning HTTP `302 -> /index.html`, and `https://api.healthtribe.co.in/api/legal/documents` / `.well-known/*` returning HTTP `404` — confirming RC4.4/RC4.4.2 routes and SHA-256 Asset Links are not yet deployed to external CloudFront/API origins (`BLOCKED_EXTERNAL`).
