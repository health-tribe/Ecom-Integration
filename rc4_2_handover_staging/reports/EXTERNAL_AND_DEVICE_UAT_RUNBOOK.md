# Health Tribe — External & Device UAT Runbook (RC4.2)

## 1. Android App Links (`G22`) Ops Checklist
1. Retrieve SHA-256 certificate fingerprints from **Google Play Console -> App integrity -> App signing** (and debug/upload key if QA testing).
2. Configure backend env:
   - `ANDROID_SHA256_CERT_FINGERPRINTS="<SHA256_1>,<SHA256_2>"`
   - Optional GPS test app flavor: `ANDROID_GPSTEST_SHA256_CERT_FINGERPRINTS="<SHA256_GPSTEST>"`
   - `APPLE_TEAM_ID="U3DL6N6NNL"`
3. Update CloudFront / CDN path routing for `healthtribe.co.in` and `www.healthtribe.co.in` so `/.well-known/assetlinks.json`, `/.well-known/apple-app-site-association`, and `/invite/buddy/*` proxy directly to the FastAPI backend with HTTP `200` and `application/json` / `text/html` (eliminating the current `302 -> /index.html` SPA rewrite).
4. Verify on a physical Android device:
   - `adb shell pm verify-app-links --re-verify com.healthtribe.app`
   - `adb shell pm get-app-links com.healthtribe.app` (confirm `verified` for `healthtribe.co.in` and `www.healthtribe.co.in`)
   - Test cold start while signed out, sign in, confirm Buddy invite resume banner (`My Buddies`), and test warm-resume + expired/revoked links.

## 2. Database Migration & OMS H1 Checklist
1. Before deploying OMS H2–H4 runtime routers, ensure `20261219_08_unified_oms_logistics.sql`, `20261219_09_story_reactions_closure.sql`, and `20261219_10_moderation_v5_core.sql` are applied in `CANONICAL_POST_MANIFEST_ORDER.json` sequence (`orders 68..97`).
2. Never run `_down.sql` scripts on environments with live transactional or moderation rows (all `_down.sql` scripts fail closed on populated tables).
3. Enable `HT_MODERATION_B2_API_ENABLED=1` and `HT_MODERATION_SOCIAL_WRITE_GUARD=1` ONLY after verifying `moderation_categories` seeds and RDS role grants on the target environment.

## 3. Physical Device & Live Provider Verification Gates
- iOS physical device: HealthKit workouts/dedup, Universal Links (`healthtribe.co.in`), APNs push routing, Run V2 background GPS, camera selfie, Razorpay native SDK checkout.
- Android physical device: Health Connect, App Links (`pm get-app-links`), Firebase/FCM, home widget updates (`home_widget`), background location.
- Live Backend staging/QA: Cognito SMS OTP, live Gemini flash inference (`gemini-flash-latest`), live Razorpay webhook signature & refund recovery, `HT_RUN_EXTERNAL_STORE_ACCEPTANCE=1` Shopify check.
