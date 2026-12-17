# KNOWN GAPS, TRUST LIMITATIONS & RELEASE GATES

Every gap observed during canonical integration is disclosed below with its exact classification.

---

## 1. Live Provider & External Credential Gates (**PENDING_LIVE_PROVIDER**)

1. **Live Gemini `gemini-flash-latest` Runtime Consistency:**
   - **Observed Behavior:** Switching client SDK from `v1` to `v1beta` resolved `404 NOT_FOUND`, but live E2E calls during testing returned upstream `400` (on synthetic 128×128 PNG) and `504 DEADLINE_EXCEEDED` (>15s timeout on Hinglish parse-voice), triggering honest `HTTP 503 AI_SERVICE_UNAVAILABLE` (`simulated_inference: false`, `retryable: true`).
   - **Release Gate:** Founder UAT must verify live Gemini latency and recognition quality on real meal photos & Hinglish audio on iPhone (`Admin’s iPhone`).
2. **Isolated Commerce Product Data & External Providers:**
   - `healthtribe_canonical_final_test` has `0` seeded rows in `public.commerce_products`. Full `/api/commerce/products -> /api/commerce/orders` HTTP reachability is verified (`HTTP 200`), and support tickets/callbacks/transitions passed E2E (`J9`), while physical checkout of an active product SKU awaits either test catalog seeding or isolated Shopify/Razorpay credentials.
   - Live AWS Cognito OTP SMS, Razorpay live settlement, OneSignal push delivery, and Shopify Admin API sync remain intentionally isolated (`SIMULATED_PROVIDER` / `PENDING_LIVE_PROVIDER`).

---

## 2. Physical Device & Browser Gates (**PENDING_FOUNDER_UAT** / **BLOCKED**)

1. **Founder Physical iPhone UAT (`PENDING_FOUNDER_UAT`):**
   - `com.healthtribe.app` (Release, pointing to `http://192.168.1.16:8891`) is installed on `Admin’s iPhone`, but on-device Hardware Camera, Microphone, HealthKit, GPS background tracking, Devanagari PDF share sheet, and Lock Screen Live Activity rendering cannot be claimed passed until executed by the founder.
2. **Live Admin Chrome Automated Verification (`BLOCKED` in this session):**
   - Admin Vite dev server (`http://127.0.0.1:4176/`) returns `HTTP 200` and all `12/12` Admin Vitest files (`84/84` tests) passed. Automated Playwright/Chrome DevTools inspection could not attach because user Chrome did not expose `DevToolsActivePort`.

---

## 3. Security & Architecture Disclosure Items

1. **No Cryptographic Hardware Attestation for Health Activity:**
   - Backend enforces strict bucket reconciliation (`verified + manual + unknown_aggregate == total`), removes missing-method auto-promotion, and blocks manual overwrites of synced external samples (`HTTP 403`). However, client-supplied `"recording_method": "automatic"` metadata is device-reported and **NOT** verified via Apple App Attest or Google Play Integrity.
2. **Keyword-Based Allergen Filtering Is Advisory Only:**
   - Backend `_validate_meal_plan_constraints` scans Flutter `slot.ingredients` strings and dish names against user dietary preferences/allergens, but keyword matching is **NOT** a clinical or guaranteed allergen safety boundary.
3. **Unmounted Legacy / Client Route References (Disclosed from Flutter/Admin Contract Audit):**
   - Backend mounts `965` paths (`1,198` ops). Of `123` Flutter URL patterns scanned, `109` match mounted OpenAPI routes directly; unmounted legacy calls still referenced in Dart code include `/api/hydration` (`HydrationTrackingService` — no backend `/api/hydration` route mounted), `/api/v1/gamification/award` (returns `404`; UCGE `/api/challenges-v2/*` is authoritative), `/api/v1/me/tribe-matches` (`/api/tribes/me` is mounted instead), and `/api/messaging/verify-otp` (`/api/auth/verify-otp` is mounted instead).
4. **Full Backend `pytest tests` Suite Caveats:**
   - Running unfiltered `pytest tests` against `healthtribe_canonical_final_test` fails/errors on legacy Commerce/Discovery tests hardcoded to fail unless DB name is `'healthtribe_test'`, expects missing `public.moderation_content_state` / `scripts.moderation_legacy_media_dryrun`, hits hardcoded port `8000` in 2 integration scripts, and splits between `LOCAL_AUTH_ENABLED=true` (canonical integration) vs `LOCAL_AUTH_ENABLED=false` (19 Cognito behavioral specs).
