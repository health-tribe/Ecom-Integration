# IPHONE FOUNDER UAT RUNBOOK

**Device Installed:** `Admin’s iPhone` (iPhone 15, iOS `26.6`, CoreDevice ID `43922FE0-1D3C-56AE-921E-F9B285256AD8`, UDID `00008120-000A4D2036C3A01E`)  
**Bundle & Build:** `com.healthtribe.app` (`canonical_repositories/app @ 9e46930`), built with:
```bash
flutter build ios --release \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://192.168.1.16:8891
```
Installed cleanly (`databaseSequenceNumber: 9748`, `216.4 MB`) preserving all existing Keychain/Hive/SharedPreferences device data (`NSAllowsLocalNetworking=true` verified in `ios/Runner/Info.plist`).

**Canonical Backend Running For Founder Testing:**
- FastAPI: `http://192.168.1.16:8891` (`0.0.0.0:8891`, PG17 `healthtribe_canonical_final_test`)
- Web Admin: `http://127.0.0.1:4176/`

> **Status:** **`PENDING_FOUNDER_UAT`** — App installation & local LAN connectivity (`192.168.1.18 -> 192.168.1.16:8891`) are verified; physical founder walkthrough below must be executed directly by the founder.

---

## Pre-Flight & Local Test OTP Sign-In

- **Local Test OTP Mode (`APP_ENV=local`, `ENABLE_TEST_LOGIN=true`):** No live MSG91 SMS key is required for local device UAT. Enter **any 10-digit Indian mobile number** (e.g., `9999999991` or your own number) and enter OTP **`123456`** (`POST /api/auth/send-otp` -> `test_bypass`, `POST /api/auth/verify-otp` -> local JWT `access_token` + `refresh_token`). *(Note: `purpose` OTPs such as account deletion/password recovery still require live MSG91 credentials.)*

## Single Practical Founder Physical UAT Checklist

- [ ] **1. Startup & Session:** Confirm app launches with existing user session preserved and Safari can load `http://192.168.1.16:8891/openapi.json` (`200`).
- [ ] **2. KliK Camera & Food AI** *(Prerequisite: valid billed/unexhausted server `GEMINI_API_KEY`)*: Capture plated Indian meal photo -> verify crop/compression -> check regional dish names (`Besan ki Roti`, `Dahi`, `Gavar Sabji`, etc.) -> test non-food rejection on empty plate -> adjust portion & save to diary; confirm outage banner retries cleanly if AI quota is unavailable.
- [ ] **3. YAP Voice Logging & Mic Lifecycle:** Tap YAP mic -> speak `"Besan ki roti, dahi, 1 katori daal aur gavar sabji"` + Hinglish/Hindi follow-up correction (`"Make that 2 besan roti"`) -> verify rapid stop/restart doesn't fail overlapping speech session -> save meal & confirm diary persists across app restart.
- [ ] **4. Saved Meals, 7-Day Plan, Grocery PDF & Share:** Save meal -> reuse in later session -> generate/swap 7-day meal plan -> confirm optimistic version save (`expected_version`) -> generate Grocery List -> export PDF & confirm Hindi/Devanagari dish rendering -> Share sheet (WhatsApp/System Share).
- [ ] **5. Apple HealthKit Sync & Provenance:** Sync steps, sleep stages, HR, resting HR, HRV, and workouts -> inspect source-wise (`Apple Watch + iPhone`) & day-wise breakdown, genuine `0` vs missing display, and read-only lock on externally synced entries.
- [ ] **6. General GPS Run & History:** Start General GPS Run -> Pause -> Resume -> take optional post-run selfie -> Save -> verify session in Fitness History (`official running rewards disabled` verified).
- [ ] **7. Challenges, Wallet & Membership:** View Challenge Hub/UCGE progress & Wallet (`1 Gold = 1,000 Silver = INR 1`), confirm manual steps do not qualify verified challenge progress.
- [ ] **8. Widgets, Notifications & Live Activities:** Verify Nutrition home widget shared state & Live Activity Lock Screen/Dynamic Island behavior under active config flags.
- [ ] **9. Commerce & Contextual Support:** *(Seed test SKU via Admin if empty DB)* Discover -> product detail -> cart -> test checkout -> order tracking -> raise order-linked ticket -> open Web Admin (`http://127.0.0.1:4176/support-admin`) -> reply & book callback -> confirm message/callback updates on iPhone.
- [ ] **10. Scope Boundary Check:** Confirm circular KliK navigation is intact and Figma Trek/Gulp/Poke/Ping/Buddy are NOT active.
