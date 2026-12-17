# iPhone Launch Guide — Partner Demonstration Build

> **IMPORTANT:** The signed Partner Demo `.app` has been **built and verified** (`build/ios/iphoneos/Runner.app`) inside the isolated worktree `/Users/nirmalapanchole/health-tribe-partner-demo`, **without overwriting** the existing app installed on `Admin’s iPhone` (`00008120-000A4D2036C3A01E`).  
> Proceed with installation only when you approve replacing the existing `com.healthtribe.app` dev build on your iPhone.

---

## 1. Verified Build Configuration

- **Device Connected:** `Admin’s iPhone (26.6)` (`00008120-000A4D2036C3A01E`)
- **Bundle ID:** `com.healthtribe.app`
- **Signing Identity:** `Apple Development: Nirmala Panchole (95NB52V7GK)` (`Team U3DL6N6NNL`)
- **Current Mac LAN IP (`en0`):** `192.168.1.16`
- **Build Flags Baked Into App:**
  - `FLAVOR=dev`
  - `API_BASE_URL=http://192.168.1.16:8765`
  - `ENABLE_CARE_INTELLIGENCE=true`
  - `ENABLE_DISCOVER_PRODUCTS=true`
  - `ENABLE_DISCOVER_TRENDING_POSTS=true`
  - `QA_CATALOG_MODE=live_local_backend`
- **Permissions Verified in `Info.plist`:** Camera, Microphone, Speech Recognition, Photo Library, Location When-In-Use, Local Networking (`NSAllowsLocalNetworking=true`).

---

## 2. Step-by-Step Launch (After Your Approval)

### Step A — Start the Isolated Demo Backend on Mac
```bash
# If your previous QA server is running on port 8765, stop it first (Ctrl+C in its terminal, or run QA_BACKEND_START_STOP.md)
cd /Users/nirmalapanchole/health-tribe-partner-demo
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_partner_demo_backend.py
```

### Step B — Install the Signed Partner Demo Build onto `Admin’s iPhone`
Choose **either** fast pre-built install (`xcrun devicectl`) **or** Flutter run:

**Option 1 — Instant Install (recommended, ~10 seconds, zero recompile):**
```bash
xcrun devicectl device install app \
  --device 00008120-000A4D2036C3A01E \
  /Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-integration/build/ios/iphoneos/Runner.app
```

**Option 2 — Direct Flutter Install & Attach Console:**
```bash
cd /Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-integration
flutter run -d 00008120-000A4D2036C3A01E \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://192.168.1.16:8765 \
  --dart-define=ENABLE_CARE_INTELLIGENCE=true \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true \
  --dart-define=ENABLE_DISCOVER_TRENDING_POSTS=true \
  --dart-define=QA_CATALOG_MODE=live_local_backend
```

### Step C — Sign In on iPhone
- Open **Health Tribe** -> Enter phone **`9999999998`** -> Enter OTP **`123456`** -> Account: **Aarav Mehta** (`cust-partner-demo-1`).

---

## 3. Re-building If Your Mac Wi-Fi IP Changes Later

If your Mac switches Wi-Fi networks before the partner meeting (`ipconfig getifaddr en0` shows a new IP `<NEW_IP>`):
```bash
cd /Users/nirmalapanchole/health-tribe-partner-demo/Health-Tribe-App-integration
flutter build ios --debug \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://<NEW_IP>:8765 \
  --dart-define=ENABLE_CARE_INTELLIGENCE=true \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true \
  --dart-define=ENABLE_DISCOVER_TRENDING_POSTS=true \
  --dart-define=QA_CATALOG_MODE=live_local_backend
```

---

## 4. Fallback Build Preservation

Your earlier signed baseline build remains untouched at:
`/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration/build/ios/iphoneos/Runner.app`
You can reinstall it anytime with `xcrun devicectl device install app --device 00008120-000A4D2036C3A01E ...`.
