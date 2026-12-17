# PHYSICAL IPHONE UAT RUNBOOK

**Connected Physical iPhone Detected:**
- **Flutter USB Device ID (`flutter devices`):** `00008120-000A4D2036C3A01E` (`Admin’s iPhone`)
- **Xcode CoreDevice UDID (`xcrun devicectl list devices`):** `43922FE0-1D3C-56AE-921E-F9B285256AD8` (`iPhone 15`, `iPhone15,4`)
**Installed Build:** `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `8f0eb6da1c2a5f5403f096730bc0d07d8146ab72`, signed `--profile`, preserving device data)  
**Current Mac LAN IP (`ipconfig getifaddr en0`):** `192.168.1.16`  
**Active QA Reference Server:** `http://192.168.1.16:8765` (loopback `http://127.0.0.1:8765`)  
**Canonical Backend Status:** `BACKEND_WRITE_OWNERSHIP_RELEASED` (`canonical_repositories/backend` @ `integrate/canonical-full-stack-closure` `4185520`, parallel backend agent finishing PostgreSQL + FastAPI parity; final full-stack re-test follows backend handover)  
**Physical UAT Status:** **`PENDING_FOUNDER_UAT`**

---

## 1. Pre-Flight & Signing Check

```bash
export LAN_IP="$(ipconfig getifaddr en0)"
echo "Current Mac LAN IP: $LAN_IP"
curl -fsS "http://127.0.0.1:8765/health" && echo ""
curl -fsS "http://${LAN_IP}:8765/health" && echo ""
xcrun devicectl list devices
```

---

## 2. Rebuild & Reinstall Command (If LAN IP or Backend Target Changes)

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

*(Note: Once the canonical backend agent hands back `canonical_repositories/backend` running on local PostgreSQL `healthtribe_test`, switch `--dart-define="API_BASE_URL=http://${LAN_IP}:8000"` or the canonical port and execute final full-stack E2E.)*

---

## 3. Hardening Walkthrough Cases (`Admin’s iPhone`)

- **QA Customer 1:** Mobile `+919999999991`, OTP `123456` (`cust-demo-1`)

### H-UAT-1 — Meal Plan Sync States, Retry, Versioning & Hindi PDF / WhatsApp Share
1. Open KliK -> YAP -> **Plan your meal**.
2. Try an unsafe daily calorie target (e.g. `750` kcal): verify inline validation rejects below `1200 kcal/day`. Enter `1800` kcal and confirm Day 1..7 tabs, `Target Calories/Day` split bar, and per-slot `Portion:` + scaled `kcal` update cleanly.
3. Tap **Save plan** while offline (toggle Wi-Fi off momentarily) -> confirm amber warning (`Saved locally ... pending` + **`Retry Sync`** action), NOT a false green `"Synced"` message. Re-enable Wi-Fi -> tap **`Retry Sync`** (or open **`My plans`** -> `Retry Sync`) and confirm badge flips to `Synced`.
4. Swap a meal (Plan increments to `v2`) -> verify Grocery List recalculates and saves for `v2` without corrupting `v1`.
5. Export **PDF** and **Share** for a plan containing Hindi/Devanagari dish names (`बेसन की रोटी`, `गवार सब्जी`, `दही`) -> verify native iOS Share Sheet & PDF preview render Hindi glyphs cleanly and discover WhatsApp if installed (no automatic sending; no diary/challenge logging).

### H-UAT-2 — Apple Health Integrity, Multi-Source Attribution & Connected Data Sources Sheet
1. Inspect Fitness & Health cards: verify `"Apple Health synced"` does not appear on top of cards, and multi-source aggregates (e.g., Apple Watch + iPhone) show both sources inside cards (`Apple Watch + iPhone`), never only the first app.
2. Open **Data Sources** bottom frosted button -> verify ONLY connected sources list cleanly (`[icon] [App Name] [green/grey toggle]`). Toggle a source off -> confirm existing historical vitals/rewards are not erased (`Source paused` vs destructive deletion).
3. Tap metric detail cards -> confirm synced records show device model / recording method (`Auto-synced` vs `Manual entry`) and remain read-only; verify unrecorded vitals show `--` / `No data`.

### H-UAT-3 — AI Runtime Transparency & Regional Food Identification
1. Test `"Besan ki roti, dahi, 1 katori daal, and gavar sabji"` in English/Hinglish/Devanagari. Confirm specific food identities stay intact (no substitution/omission).
2. Check live AI vs QA mode / error handling: if live Gemini upstream returns `503` / fails, verify UI displays explicit unavailable/retry guidance rather than silently substituting fabricated items.

---

## 4. Sign-Off Ledger

| Case ID | Status | Notes |
|---|---|---|
| `H-UAT-1` (Meal Plan Sync, Versioned Grocery & Hindi PDF/Share) | `PENDING_FOUNDER_UAT` | Automated Flutter + QA API tests pass; device UAT pending |
| `H-UAT-2` (Health Provenance, Multi-Source, Zeros & Data Sources) | `PENDING_FOUNDER_UAT` | Automated HealthSync/Provider tests pass; device UAT pending |
| `H-UAT-3` (AI Transparency, Retry & Regional Food Accuracy) | `PENDING_FOUNDER_UAT` / `PENDING_LIVE_GEMINI_API_AVAILABILITY` | Live Gemini key health must be verified when active |
