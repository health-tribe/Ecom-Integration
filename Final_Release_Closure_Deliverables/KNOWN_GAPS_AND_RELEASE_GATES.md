# KNOWN GAPS, DEFECTS & RELEASE GATES

Every remaining blocker, external dependency, architectural limitation, and discovered bug is disclosed below without omission.

---

## 1. Live Provider Blockers (`BLOCKED_WITH_REASON` / `PENDING_LIVE_PROVIDER`)

1. **Google Gemini Free-Tier Daily Quota Exhaustion (`BLOCKED_WITH_REASON`):**
   - Server `.env` `GEMINI_API_KEY` (`len=39`, `sha8=442a9ab2`, the only workspace key) is on Free Tier (`limit: 20` requests/day on `gemini-flash-latest` / `gemini-3.8-flash`) and currently returns `429 RESOURCE_EXHAUSTED` (retry window `~15h40m`).
   - Backend SDK routing (`v1beta`), `30000ms` timeout, structured `response_mime_type="application/json"`, `application/octet-stream` MIME detection, `400 -> 422 AI_UPSTREAM_INVALID_REQUEST`, and honest `503 AI_SERVICE_UNAVAILABLE` (`simulated_inference: false`) are implemented and verified. Real live Gemini accuracy on real Indian meal photos & Hinglish speech awaits quota reset or a billed API key (`BLOCKED_WITH_REASON`).
2. **External Staging / Live Providers (`PENDING_LIVE_PROVIDER`):**
   - Live AWS Cognito SMS OTP, live Razorpay capture/refund webhooks, OneSignal live push delivery, live AWS S3 presigned storage (`test_phase7_real_s3_api.py`), and Windows Shopify live sync remain isolated / unexecuted against production/staging.

---

## 2. Discovered Code & Schema Defects Disclosed Honestly

1. **Support Callback Safety Escalation Kwarg Mismatch (`customer_support/domain/phase4c/callback_service.py:1175`):**
   - Calling `POST /api/v1/support/admin/callbacks/{callback_id}/attempts` with `escalate_to_safety=True` triggers `TypeError: SQLiteReferenceTicketRepository.reclassify_ticket() got an unexpected keyword argument 'updated_at'`, returning `HTTP 500`. Urgent callbacks created with `is_safety_urgent=True` succeed normally (`200`) when `escalate_to_safety` is `False`.
2. **Missing Moderation V5 Schema in Canonical PG Migrations (`public.moderation_content_state`, `snapshots.image_url`):**
   - Discovery Phase 3–5 & Phase 3 Media/Profile Avatar suites fail/error against `healthtribe_canonical_final_test` because Moderation v5 DDL (`20261016_05_moderation_group_media_foundation.sql`) is not present in `canonical_repositories/backend/migrations/`.
3. **`auth.users.updated_at` & Seller Approval Test Drift:**
   - `test_t01_t03_defect_regressions.py` assumes `auth.users.updated_at` column absent in local Supabase stub schema; `test_commerce_phase1f.py` fixture fails against the stricter `COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED` seller-approval business gate; `tests/conftest.py` (`healthtribe_test`/`healthtribe_canonical_final_test`) conflicts with Windows Shopify `test_commerce_integration_*.py` (`db_name == 'healthtribe'` + pre-seeded Windows sellers).
4. **Web Admin Legacy / Unmounted Calls & Support Refresh Banner:**
   - `admin/src/components/expert/ProgramSessionManager.tsx:126` (`PUT /api/programs/mark-complete/{participantId}`) and `admin/src/lib/mascot-presets.tsx:110` (`GET /api/v1/series/admin/all`) call unmounted backend routes (`BROKEN` / `LEGACY`).
   - On `/support-admin/dashboard` during Playwright token-injection UAT, a background sub-fetch raised the UI banner `"Session expired or unauthorized (HTTP 401)"` even though dashboard telemetry loaded cleanly (`0` JS page/console errors).
5. **Flutter Unmounted Legacy Calls (Contract Matrix):**
   - `/api/hydration` (local Hive/SharedPreferences only; Figma Gulp deferred), `/api/v1/gamification/award` (`404`; UCGE `/api/challenges-v2/*` authoritative), `/api/v1/me/tribe-matches` (`404` graceful `[]`), and `/api/messaging/verify-otp` (non-retry guard list only).
6. **Health Hardware Attestation & Allergen Advisory Limits:**
   - No Apple App Attest / Google Play Integrity attestation is implemented (client `"automatic"` provenance metadata is not cryptographically attested). Keyword allergen scanning in meal planning is advisory only, not a medical safety guarantee.

---

## 3. Physical Device Gate (`PENDING_FOUNDER_UAT`)

- Physical iPhone execution on `Admin’s iPhone` (`com.healthtribe.app`, connected to `192.168.1.16:8891`) across Camera, Mic, HealthKit, GPS background, PDF share sheet, Push, and Live Activities awaits founder completion.
