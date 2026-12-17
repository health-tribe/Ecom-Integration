# IPHONE & ANDROID PHYSICAL DEVICE UAT RUNBOOK

## A. Active Physical iPhone QA Installation (`Admin’s iPhone`)
- **Installed Device:** `Admin’s iPhone` (`iPhone 15` / `iPhone15,4`, iOS `26.6`, CoreDevice `43922FE0-1D3C-56AE-921E-F9B285256AD8`, UDID `00008120-000A4D2036C3A01E`)
- **Installed Build Commit:** `canonical_repositories/app` on `integrate/stage5-final-app` @ `7c053e9fc16c7f84918d32aae5de4b596f381803` (Stage 5 consolidated baseline `bf5f4ce` + edge-offset KliK semicircle wheel with grey frosted hub, 10–15% back glass, `60 px` tags, `Gulp`, and `Poke`)
- **Signing & Extensions:** Signed `--profile` (`Apple Development: Nirmala Panchole (95NB52V7GK)`, Team `U3DL6N6NNL`, bundle `com.healthtribe.app`, in-place upgrade preserving app data); embedded `NutritionWidgetExtension.appex` and `OneSignalNotificationServiceExtension.appex` (`group.com.healthtribe.app`).
- **Live QA Endpoints:**
  - Local QA Backend (Mac LAN): `http://192.168.1.16:8765` (`/health` OK)
  - Consolidated Web Admin: `http://127.0.0.1:4175/support-admin/dashboard`
- **Synthetic QA Test Credentials (`HT_QA_LOGIN_PASS` default: `qa-local-123`):**
  - App Customer 1: phone `+919999999991`, OTP `123456` (or `cust1@qa.healthtribe.local`)
  - App Customer 2: phone `+919999999992`, OTP `123456` (or `cust2@qa.healthtribe.local`)
  - Web Admin Ops: `ops@qa.healthtribe.local`
  - Web Admin Customer Care: `care@qa.healthtribe.local`
  - Web Admin Finance: `finance@qa.healthtribe.local`
  - Web Admin Partner (FORME): `partner-forme@qa.healthtribe.local`
  - Web Admin Super Admin: `super@qa.healthtribe.local`

### Rebuild / Relaunch Command (if LAN IP changes)
```bash
cd canonical_repositories/app
LAN_IP=$(ipconfig getifaddr en0)
flutter build ios --profile --no-pub \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://$LAN_IP:8765 \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true \
  --dart-define=ENABLE_DISCOVER_TRENDING_POSTS=true \
  --dart-define=ENABLE_DISCOVER_SERIES_PROGRAMS=true \
  --dart-define=ENABLE_CARE_INTELLIGENCE=true \
  --dart-define=SHOW_LOCAL_MEAL_CHALLENGE=true \
  --dart-define=SHOW_LOCAL_RUN_CHALLENGE=true
xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 build/ios/iphoneos/Runner.app
xcrun devicectl device process launch --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 com.healthtribe.app
```

## B. Android CI & Device Verification
```bash
cd canonical_repositories/app/android
./gradlew :app:compileDevDebugKotlin :app:processDevDebugResources
cd ..
flutter build apk --debug --flavor dev --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://<LAN_IP>:8765
```

## C. Founder Connected 10-Step Walkthrough (`PENDING_FOUNDER_UAT`)
1. **Discover & Simulated Purchase:** Open Discover -> browse products/marketing cards -> add item to cart -> place simulated QA order.
2. **Order Tracking:** Open Orders -> verify new order status & shipment timeline.
3. **Contextual Customer Support:** From that order -> open Customer Support -> verify authoritative order & brand/partner context is attached -> test top-5 intent CTAs & `Other` fallback.
4. **Ticket & Callback:** Create a ticket and book a callback inside `09:00–12:00`, `12:00–15:00`, or `15:00–18:00` IST.
5. **Web Admin Operations:** Open `http://127.0.0.1:4175/support-admin/dashboard` as `ops@qa.healthtribe.local` (`qa-local-123`) -> locate the new ticket & callback -> assign/respond -> verify customer response appears in app `My Requests`.
6. **KliK & YAP:** Open KliK (`Your Insights`) -> tap camera for food photo/OCR/barcode -> use YAP voice mic -> verify interactive meal confirmation & `KliK it. YAP it. Track it.` branding (QA backend returns clearly labeled local inference fixtures).
7. **Saved Meal & Circular Semicircle Wheel:** Save a regular meal and repeat-track it. Tap the doubled edge-offset center semicircle (`Menu`, `100 px`) on the right screen edge -> verify frosted glass outer ring activates only after tap/drag and shows 2–3 of 5 options (`Run`, `Trek`, `Ping`, `Gulp`, `Poke`) -> thumb-scroll to reveal all 5 -> open `Gulp` (static hydration preview) and `Poke` (local friend nudge preview).
8. **General Run:** Tap `Run` on the circular wheel -> start, pause, resume, and finish a general GPS run -> verify route & private-by-default post-run selfie (stripped location metadata). Switch back via `Insights`.
9. **Wallet, XP & Challenges:** Open Wallet -> verify balance, XP rank/streak, Challenge progress, and Silver-to-Gold test conversion (`1,000 Silver = 1 Gold = INR 1`; official running rewards & unapproved Gold membership policies remain inactive).
10. **iPhone Widgets & Live Activity:** Long-press iPhone Home Screen -> `+` -> add **Health Tribe** widgets (Nutrition, Running, Hydration, Rewards/Membership) -> start a Run to test local Live Activity / Dynamic Island -> log out to confirm widgets neutralize safely.

## D. Historical UAT Tracking IDs (`PENDING_FOUNDER_UAT`)
1. `UAT-DEVICE-01`: Commerce -> Order -> Support -> Admin roundtrip + IST callback booking.
2. `UAT-DEVICE-02`: KliK/YAP -> Circular Wheel (`Run`/`Trek`/`Ping`/`Gulp`/`Poke`) -> Run GPS/Selfie -> WidgetKit/Live Activity + Logout isolation.
