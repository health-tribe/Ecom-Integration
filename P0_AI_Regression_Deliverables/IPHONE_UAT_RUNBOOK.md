# PHYSICAL IPHONE UAT RUNBOOK

**Connected Physical iPhone Detected:**
- **Flutter USB Device ID (`flutter devices`):** `00008120-000A4D2036C3A01E` (`Admin’s iPhone`, `iOS 26.6 23G71`)
- **Xcode CoreDevice UDID (`xcrun devicectl list devices`):** `43922FE0-1D3C-56AE-921E-F9B285256AD8` (`iPhone 15`, `iPhone15,4`)
**Installed Build:** `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `741ef42`, preserving Stage 5 `7c053e9` / `bf5f4ce` UI)  
**Current Mac LAN IP (`ipconfig getifaddr en0`):** `192.168.1.16`  
**Status:** **`PENDING_FOUNDER_UAT`** (`UAT-DEVICE-01`, `UAT-DEVICE-02` — installed & running in-place on `Admin’s iPhone`; automated suites never replace physical hardware UAT)

---

## 1. Pre-Flight & Signing Verification (Verified 2026-12-17)

- **Code Signing Team (`U3DL6N6NNL`, `Earthed Soul Private Limited`):** Verified clean **signed** `flutter build ios --profile` (`build/ios/iphoneos/Runner.app`) using installed Apple Development identity `"Apple Development: Nirmala Panchole (95NB52V7GK)"` and provisioning profiles (`com.healthtribe.app`, `com.healthtribe.app.NutritionWidgetExtension`, `com.healthtribe.app.OneSignalNotificationServiceExtension`). Installed in-place preserving existing device app data.
- **App Group & Production Safety:** `Runner/Runner.entitlements` binds `group.com.healthtribe.app`, `aps-environment: development`, HealthKit, Sign in with Apple, and `NSSupportsLiveActivities` (`PRODUCT_BUNDLE_IDENTIFIER = com.healthtribe.app` unchanged).

```bash
export LAN_IP="$(ipconfig getifaddr en0)"
echo "Current Mac LAN IP: $LAN_IP"

# 1. Confirm local QA backend health on loopback and current LAN IP
curl -fsS "http://127.0.0.1:8765/health" && echo ""
curl -fsS "http://${LAN_IP}:8765/health" && echo ""

# 2. Confirm connected iPhone (Flutter + Xcode)
flutter devices
xcrun devicectl list devices
```

> QA Backend (`0.0.0.0:8765`):
> ```bash
> ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py
> ```
> Consolidated `learn-hub` Web Admin (`http://127.0.0.1:4175`, `integrate/stage5-final-admin` @ `4644516`):
> ```bash
> cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
> VITE_API_BASE_URL="http://127.0.0.1:8765" VITE_SUPPORT_API_BASE_URL="http://127.0.0.1:8765" npm run dev -- --port 4175
> ```

---

## 2. Install & Launch Integrated Canonical App on iPhone

Run from `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app` (using the **Stage 5 consolidated canonical host app**):

```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
export LAN_IP="$(ipconfig getifaddr en0)"

flutter build ios --profile --no-pub \
  --dart-define=FLAVOR=dev \
  --dart-define="API_BASE_URL=http://${LAN_IP}:8765" \
  --dart-define=ENABLE_CARE_INTELLIGENCE=true \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true \
  --dart-define=ENABLE_DISCOVER_TRENDING_POSTS=true \
  --dart-define=ENABLE_DISCOVER_SERIES_PROGRAMS=true \
  --dart-define=SHOW_LOCAL_MEAL_CHALLENGE=true \
  --dart-define=SHOW_LOCAL_RUN_CHALLENGE=true \
  --dart-define=QA_CATALOG_MODE=live_local_backend

xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 build/ios/iphoneos/Runner.app
xcrun devicectl device process launch --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 com.healthtribe.app
```

### iOS Hardware & Permission Readiness (`ios/Runner/Info.plist`)
- `NSAllowsLocalNetworking = true`, `NSAllowsArbitraryLoads = false`
- `NSCameraUsageDescription` (camera OCR & damage photos)
- `NSMicrophoneUsageDescription` & `NSSpeechRecognitionUsageDescription` (voice intake)
- `NSPhotoLibraryUsageDescription` & `NSPhotoLibraryAddUsageDescription` (evidence upload)
- Single shared ML Kit runtime (`google_mlkit_commons ^0.8.1`, `language_id ^0.11.1`, `text_recognition ^0.13.1`, `barcode_scanning ^0.12.1`) — zero duplicate ML runtimes.

---

## 3. Scenario-by-Scenario Physical iPhone Test Script

- **QA Customer 1:** Mobile `+919999999991`, OTP `123456` (`cust-demo-1`)
- **QA Customer 2 (Cross-Customer Isolation):** Mobile `+919999999992`, OTP `123456` (`cust-demo-2`)

### UAT-DEVICE-01 — Full Host Entry Points, Order Picker, Commerce, Support & Admin Closure
1. **Sign-in & Discovery Safety:** Sign in as `+919999999991`. Browse Discover -> Products -> **FORME BCAA**. Verify navigating Discover & product views creates **0** support tickets.
2. **Product Support & Urgent Safety Escalation:** Tap **Product Support** (`product_screen.dart`) and verify `sku_id`, `brand_id`, `partner_id` populate without fabrication. Separately verify **Report safety or damaged product** opens urgent `CareScreen.safety`.
3. **Checkout & Payment Failure:** Add item -> Cart -> Checkout (`1G = 1,000 Silver = INR 1`) -> trigger simulated failed payment -> tap **Payment help & dispute** (`order_screens.dart`) -> confirm `payment_id` opens cleanly with zero duplicated payments or fabricated `order_id`.
4. **Order History Multi-Order Picker & Line Attribution:** Ensure `>= 2` orders exist, open Order History, tap **Order support** -> confirm **`Select an order for support`** bottom sheet opens (does NOT silently attach the latest order!). Pick an order (and line item if multi-line), attach a LAN photo (verifying upload to `http://${LAN_IP}:8765`), and submit.
5. **Callback Booking (IST Windows):** Book a callback inside an active IST slot (`09:00–12:00`, `12:00–15:00`, or `15:00–18:00 IST`) -> verify in Web Admin Callbacks Queue and ticket linkage.
6. **Wallet, Challenges, Run, Nutrition, Health & Account:** Open Wallet Activity (`wallet_activity_screen.dart`), Tribe Rewards, Ongoing Challenge, Run Challenge (note general runs vs challenge-qualified runs), Nutrition Log, Health Dashboard, and Account Management -> tap Support icon and verify **Back** returns cleanly to originating screen.
7. **API Error Dual Action:** Trigger offline state (`api_error_state.dart`) -> confirm both **Report** (`IssueReportingPage` / Report a Bug) and **Get Support** (`CustomerCarePage`) remain intact.
8. **Admin Response Visibility:** Reply publicly and transition ticket in Web Admin -> pull-to-refresh `My Requests` on iPhone and verify reply & `RESOLVED` status appear cleanly.

### UAT-DEVICE-02 — Native Hardware Permissions, Camera OCR, Barcode & Hindi/Hinglish Voice Capture
1. Allow Camera & Photo Library prompts -> snap a real bottle label / barcode in Customer Care intake or YAP food attachment -> verify `cropFoodRegion: true` aspect-preserving food cropping works without stretching, and text/barcode prefill assists category/intent selection cleanly.
2. Allow Microphone & Speech Recognition -> confirm `'Starting mic...'` waits for actual readiness before `'Listening (...)'` so first words are not clipped, pause briefly between items (`pauseFor: 6s`), and test rapid stop/start + language toggle (`EN / Hinglish` `en_IN` ↔ `हिन्दी / Mix` `hi_IN`) on all 6 founder benchmark sentences (`आज मैंने दो रोटी और एक कटोरी दाल खाई।`, `आधी कटोरी पोहा और एक कप चाय।`, `दो अंडे और आधा केला।`, `मैंने सुबह one bowl oats खाया था।`, `Actually दो रोटी नहीं, एक रोटी खाई थी।`, `Two rotis and one bowl of dal.`).

---

## 4. Failure Reporting Instructions & Sign-Off Ledger
If any scenario fails during physical UAT, capture iPhone screen recording/screenshot, console output from `flutter run`, ticket/order IDs, and backend logs (`Health-Tribe-App-device-qa/qa_server/`) without erasing `qa_device_uat.db`.

| Case ID | Verdict (`PASS` / `FAIL` / `PENDING_FOUNDER_UAT`) | Notes / Device OS |
|---|---|---|
| `UAT-DEVICE-01` | `PENDING_FOUNDER_UAT` | Awaiting interactive founder run on iPhone `00008120-000A4D2036C3A01E` |
| `UAT-DEVICE-02` | `PENDING_FOUNDER_UAT` | Awaiting live camera/microphone/OCR/voice run on iPhone `00008120-000A4D2036C3A01E` |
