# PHYSICAL IPHONE UAT RUNBOOK

**Connected Physical iPhone Detected:**
- **Flutter USB Device ID (`flutter devices`):** `00008120-000A4D2036C3A01E` (`Admin’s iPhone`)
- **Xcode CoreDevice UDID (`xcrun devicectl list devices`):** `43922FE0-1D3C-56AE-921E-F9B285256AD8`
**Installed Build:** `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `04073b01103e14dba60c3db45a353168c9f317f6`, `Runner.app` `230.0MB`, signed `--profile` preserving device data)  
**Current Mac LAN IP (`ipconfig getifaddr en0`):** `192.168.1.16`  
**QA Backend Base URL:** `http://192.168.1.16:8765` (loopback `http://127.0.0.1:8765`)  
**Status:** **`PENDING_FOUNDER_UAT`** (installed & launched in-place on `Admin’s iPhone`; automated suites verify contracts and offline/QA server paths only and never replace physical hardware walkthrough)

---

## 1. Pre-Flight & Signing Verification

- **Code Signing Team (`U3DL6N6NNL`, `Earthed Soul Private Limited`):** Verified signed `flutter build ios --profile` (`build/ios/iphoneos/Runner.app`, `230.0MB`) using `com.healthtribe.app`, `com.healthtribe.app.NutritionWidgetExtension`, and `com.healthtribe.app.OneSignalNotificationServiceExtension`. Installed in-place preserving existing user data.
- **Health Check & Process Verification:**
```bash
export LAN_IP="$(ipconfig getifaddr en0)"
echo "Current Mac LAN IP: $LAN_IP"

curl -fsS "http://127.0.0.1:8765/health" && echo ""
curl -fsS "http://${LAN_IP}:8765/health" && echo ""

flutter devices
xcrun devicectl list devices
```

> Start / Restart Local QA Backend (`0.0.0.0:8765`):
> ```bash
> cd /Users/nirmalapanchole/health-tribe-integrations
> set -a && [ -f canonical_repositories/backend/.env ] && . canonical_repositories/backend/.env; set +a
> ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py
> ```
> Start Consolidated `learn-hub` Web Admin (`http://127.0.0.1:4175`, `integrate/stage5-final-admin` @ `4644516`):
> ```bash
> cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
> VITE_API_BASE_URL="http://127.0.0.1:8765" VITE_SUPPORT_API_BASE_URL="http://127.0.0.1:8765" npm run dev -- --port 4175
> ```

---

## 2. Rebuild & Reinstall Command (If LAN IP or Source Changes)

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

---

## 3. Physical iPhone Walkthrough Scenarios (Founder UAT Closure + Stage 5)

- **QA Customer 1:** Mobile `+919999999991`, OTP `123456` (`cust-demo-1`)
- **QA Customer 2 (Cross-Customer Isolation):** Mobile `+919999999992`, OTP `123456` (`cust-demo-2`)

### UAT-A — KliK / YAP Regional Food Identification, Voice & Crop Isolation
1. Open KliK -> YAP voice sheet -> test Hinglish/English speech (`"Besan ki roti, dahi, 1 katori daal, and gavar sabji"`). Verify transcript preserves specific food names without silent substitution (`Whole wheat roti`, `Mixed vegetable sabji`) or omission (`Dahi`). *(Note: Live upstream Gemini `:generateContent` returned `503 Service Unavailable` during verification; local QA backend deterministically validates schema/regional extraction while live Gemini end-to-end confirmation stays `PENDING_LIVE_GEMINI_API_AVAILABILITY`.)*
2. Test `FullCameraScreen` with a non-food object (shoe / mug / empty plate) followed immediately by a real food plate -> confirm each capture evaluates independently without stale `lastMlKitFoodFound` leakage.

### UAT-B — Nutrition Diary, Saved Meals & Refresh
1. Log a confirmed meal in KliK/YAP -> tap `Save as Meal` -> verify the daily calorie/macro card refreshes immediately (`diaryRevision`), `My Meals` contains the saved entry without duplicating the diary entry, and one-click logging works cleanly.
2. Force-quit and relaunch app -> verify diary entries and Saved Meals persist from backend (`/api/nutrition/diary`, `/api/nutrition/saved-meals`).

### UAT-C — 7-Day Meal Plan (Target Calories + Portion Size), Grocery List & Share/PDF
1. In YAP, tap **Plan your meal** -> tap/edit target calories (e.g., `1850 kcal/day`).
2. Confirm the `liteBite`-inspired top summary shows Day 1..7 tabs, `Target Calories/Day` split bar (`PLANNED` vs `REMAINING`), and macros, and every meal slot displays `Portion:` and final scaled `kcal`.
3. Swap one single meal slot -> verify day total recalculates -> Save Plan -> open `My plans` -> Export `PDF` / `Share` (native iOS Share Sheet / WhatsApp if installed).
4. Generate/open Grocery List -> confirm categorized consolidated items show `Confirmed qty` vs `Est.` labels, plus `Save`, `PDF`, and `Share`.

### UAT-D — KliK Circular Dock & Apple Health / Fitness Connected Data Sources
1. Open **KliK -> Your Insights**: confirm bottom-right rotary circular hover wheel shows **10% translucent outer ring** and **darker grey 3D center circle with shadow**; thumb-scroll between **Run**, **Trek**, **Ping**, **Gulp**, **Poke**.
2. Inspect **Fitness** and **Health** insight cards: confirm `"Apple Health synced"` no longer renders above cards; data input source appears cleanly inside the card.
3. Open **Fitness & Activity** and **Health** detail screens: confirm bottom frosted glass **`Data Sources`** pill floats cleanly above scroll content; tap it to confirm **only connected sources** appear (each 1 line: `[icon] [App Name] [green/grey interactive switch]`). Toggle off/on and verify card state updates cleanly.
4. Tap synced metric cards (e.g., Apple Health steps/HR/HRV/sleep) -> verify breakdown/provenance shows source + read-only lock (`synced` metrics cannot be overwritten manually). Check an unrecorded metric shows `--` / `No data` rather than fake defaults.
5. Check **Run / Step Challenge**: confirm manually entered vitals cannot satisfy verified step/run official challenges.

### UAT-E — Stage 1/5 Support, Discover & Admin Smoke (Preserved Regression)
- Discover -> Commerce checkout (`1G = 1,000 Silver = INR 1`) -> Order History -> Support ticket + IST callback (`09:00–12:00`, `12:00–15:00`, `15:00–18:00`) -> Web Admin (`http://127.0.0.1:4175/support-admin/dashboard`) response.

---

## 4. Sign-Off Ledger

| Case ID | Verdict (`PASS` / `FAIL` / `PENDING_FOUNDER_UAT`) | Notes / Device OS |
|---|---|---|
| `UAT-A` (AI Food ID, Hinglish/Hindi & Crop) | `PENDING_FOUNDER_UAT` | Live Gemini API `503` upstream during Mac check (`PENDING_LIVE_GEMINI_API_AVAILABILITY`) |
| `UAT-B` (Diary Totals & Saved Meals Persistence) | `PENDING_FOUNDER_UAT` | Automated API + Flutter tests pass; hardware walkthrough pending |
| `UAT-C` (Target Calories Meal Plan & Grocery PDF/Share) | `PENDING_FOUNDER_UAT` | Automated PDF + retargeting tests pass; iOS Share Sheet pending |
| `UAT-D` (Data Sources, 3D Dock & Health Integrity) | `PENDING_FOUNDER_UAT` | Installed `04073b0` build on `Admin’s iPhone`; HealthKit real-device sync pending |
| `UAT-DEVICE-01` / `UAT-DEVICE-02` (Support & Admin) | `PENDING_FOUNDER_UAT` | Preserved intact; hardware walkthrough pending |
