# Health Tribe — External & Device UAT Runbook (RC4.3)

## 1. Android App Links (`G22`) Ops Checklist
1. Retrieve SHA-256 certificate fingerprints from **Google Play Console -> App integrity -> App signing** (plus debug/upload keys for internal QA).
2. Configure backend env:
   - `ANDROID_SHA256_CERT_FINGERPRINTS="<SHA256_1>,<SHA256_2>"`
   - Optional GPS test flavor: `ANDROID_GPSTEST_SHA256_CERT_FINGERPRINTS="<SHA256_GPSTEST>"`
   - `APPLE_TEAM_ID="U3DL6N6NNL"`
3. Update CloudFront / CDN path routing for `healthtribe.co.in` and `www.healthtribe.co.in` so `/.well-known/assetlinks.json`, `/.well-known/apple-app-site-association`, and `/invite/buddy/*` proxy directly to the FastAPI backend with HTTP `200` and `application/json` / `text/html` (eliminating `302 -> /index.html`). Remove or park unused `healthtribe.app` (`NXDOMAIN`).
4. Verify on a physical Android device:
   - `adb shell pm verify-app-links --re-verify com.healthtribe.app`
   - `adb shell pm get-app-links com.healthtribe.app` (confirm `verified` for `healthtribe.co.in` and `www.healthtribe.co.in`)
   - Test signed-out cold start, sign-in -> Buddy invite resume banner (`My Buddies`), warm resume, and expired/revoked links.

## 2. Database Migration & OMS H1 / H2A Checklist
1. Ensure migrations `20261219_08_unified_oms_logistics.sql`, `20261219_09_story_reactions_closure.sql`, `20261219_10_moderation_v5_core.sql`, `20261219_11_oms_h2a_schema_reconciliation.sql`, and `20261219_12_snapshots_column_reconciliation.sql` are applied strictly in `CANONICAL_POST_MANIFEST_ORDER.json` sequence (`orders 68..99`).
2. Never run `_down.sql` scripts on databases containing live transactional, social, or moderation rows (all `_down.sql` scripts fail closed on populated tables).
3. Enable `HT_MODERATION_B2_API_ENABLED=1` and `HT_MODERATION_SOCIAL_WRITE_GUARD=1` ONLY after verifying `moderation_categories` seeds and RDS role grants.
4. Keep OMS H2–H4 runtime routers behind feature flags until host routing, live Unicommerce seller credentials, and Shiprocket pickup/webhook credentials are approved.

## 3. Connected Commerce (`C01..C16`) & Auth External UAT Gates
- **Live Auth:** Verify AWS Cognito + MSG91 real SMS OTP delivery and mobile identity provisioning.
- **Live AI:** Configure server-side Gemini key and verify live `gemini-flash-latest` inference parity.
- **Live Commerce / Payments:**
  - Verify Razorpay native checkout SDK + captured webhook signature + late-capture refund sandbox execution (`C09`, `C12`).
  - Run external Shopify store acceptance (`HT_RUN_EXTERNAL_STORE_ACCEPTANCE=1`) only against authorized staging credentials (`C10`).
  - Verify Finance Ops manual settlement batch export & refund reconciliation (`C14`).
- **Flutter Flavor Note:** Production-safe catalog guards forbid offline fixture fallbacks under default `FLAVOR=prod`; QA/CI running fixture commerce suites (`discover_product_journey_test`, `release_blockers_regression_test`, `customer_support_care_ml_integration_test`) must pass `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000`.

## 4. Physical Mobile Device Verification Matrix (`DEVICE_UAT_PENDING`)
- **iOS physical device:** HealthKit workouts/dedup, Universal Links (`healthtribe.co.in`), APNs push notifications, Run V2 background GPS, camera selfie capture & retake cleanup, `WidgetKit` / Live Activities, Razorpay native checkout.
- **Android physical device:** Health Connect permissions/dedup, App Links (`pm get-app-links`), FCM push delivery, `home_widget` updates, foreground wake-lock GPS.
- **Internal Peer DM (`G23` / `S40`):** Remains intentionally hidden behind `isInternalPeerChatAvailable = false` until a backend peer-chat service is commissioned.
