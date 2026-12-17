# IPHONE FOUNDER UAT RUNBOOK

**Target Device:** `Admin’s iPhone` (iPhone 15, iOS `26.6`, CoreDevice ID `43922FE0-1D3C-56AE-921E-F9B285256AD8`, UDID `00008120-000A4D2036C3A01E`)  
**Installed App Bundle:** `com.healthtribe.app` (Release build compiled from `canonical_repositories/app @ 9e46930` with `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`, `NSAllowsLocalNetworking=true`, existing device data preserved)  
**Canonical Local Stack Services (Running):**
- **Backend API (LAN accessible):** `http://192.168.1.16:8891` (bound to `0.0.0.0:8891`, PostgreSQL `healthtribe_canonical_final_test`)
- **Web Admin SPA (Mac local):** `http://127.0.0.1:4176/` (`VITE_API_BASE_URL=http://127.0.0.1:8891`)

> **Important Classification:** The integrated build is installed and API connectivity verified, but physical on-device execution by the founder has **NOT** yet been performed (**PENDING_FOUNDER_UAT**).

---

## Pre-Flight Check on Mac & Same Wi-Fi

1. Confirm the iPhone and Mac are on the same local Wi-Fi network (`192.168.1.x`).
2. Confirm Safari on the iPhone can reach `http://192.168.1.16:8891/openapi.json` (`HTTP 200`).
3. Keep `uvicorn main:app --host 0.0.0.0 --port 8891` and Vite admin server (`127.0.0.1:4176`) running throughout the founder UAT session.

---

## Founder Physical UAT Checklist (`PENDING_FOUNDER_UAT`)

- [ ] **1. Launch & Preserve Session:** Open Health Tribe app cleanly; verify previously stored account state loads and authenticated requests hit `192.168.1.16:8891` (not production).
- [ ] **2. KliK Camera Journey:** Capture real Indian meal photo -> verify crop & compression UI -> confirm live recognition OR honest retryable error (no silent fake dish) -> edit quantity -> save to diary & confirm persistence across restart.
- [ ] **3. YAP Microphone & Regional Language:** Grant mic permission -> speak English/Hindi/Hinglish multi-item meal -> confirm multi-item parse -> voice/text correction -> confirm diary entry & clean mic release.
- [ ] **4. Saved Meals & 7-Day Meal Plan:** Reuse a saved meal -> generate/edit 7-day meal plan -> swap a slot -> confirm & save (`expected_version` concurrency) -> verify grocery list recalculation -> export PDF & inspect Hindi/Devanagari rendering + iOS share sheet.
- [ ] **5. Apple HealthKit Sync & Provenance:** Grant Apple Health permissions -> sync steps, sleep stages, HR/RHR, HRV, workouts -> verify source-wise & day-wise breakdown and read-only guard on externally synced metrics.
- [ ] **6. General GPS Run:** Grant Location permission -> start GPS Run -> pause & resume -> optional selfie -> save -> verify workout appears in Fitness history (with official running rewards remaining disabled).
- [ ] **7. Challenges, Wallet & Membership:** Open Challenge Hub / UCGE challenge progress -> verify Gold/Silver balance reflects `1 Gold = 1,000 Silver = INR 1`.
- [ ] **8. Notifications, Widgets & Live Activities:** Confirm home-screen Nutrition widget, push permission/token registration, and Live Activities (iOS Lock Screen / Dynamic Island) under active flags.
- [ ] **9. Discover Commerce & Customer Support:** Browse Discover -> view product/order tracking (seed isolated test product in Admin if testing live checkout in empty DB) -> submit contextual Support Ticket -> reply & request callback from Admin (`http://127.0.0.1:4176/`) -> verify customer ticket status & message update on iPhone.
- [ ] **10. Scope Boundary Visual Confirmation:** Confirm existing circular KliK navigation is intact and none of the deferred Figma Trek/Gulp/Poke/Ping/Buddy flows are exposed.
