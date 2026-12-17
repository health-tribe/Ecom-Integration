# PHYSICAL IPHONE UAT RUNBOOK (UNIFIED STAGE 1 BUILD)

**Status:** `PENDING_PHYSICAL_DEVICE_UAT`  
**Important Device Safety Guard:** Do **NOT** overwrite the currently installed app or demo data on `Admin's iPhone` without explicit founder approval (for example, keep any active partner demo build intact until the founder asks to replace it).

## 1. Environment & Signing Summary
- **Repository:** `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app`
- **Branch / Commit:** `integrate/healthtribe-unified-stage1` @ `874f2e8` (source `a8ec92d` + CocoaPods/Xcode lockfile wiring `874f2e8`)
- **Bundle ID:** `com.healthtribe.app`
- **Team / Certificate:** `U3DL6N6NNL` — `Apple Development: Nirmala Panchole (95NB52V7GK)`
- **Current Mac LAN IP:** `192.168.1.16`
- **Verified Build Output:** `canonical_repositories/app/build/ios/iphoneos/Runner.app` (`codesign --verify --deep --strict` passed)
- **Endpoint Setup File:** Generated safely via `bash scripts/setup_dev_endpoints.sh 192.168.1.16 8765` (from `lib/core/constants/api_endpoints.example.dart`; zero secrets or hardcoded IPs tracked in Git).

## 2. Pre-Flight Check Before Device Launch
1. Verify interactive QA backend is healthy on `0.0.0.0:8765`:
   ```bash
   curl -s http://192.168.1.16:8765/health
   ```
2. Verify iPhone (`Admin's iPhone`) and Mac are on the same Wi-Fi LAN (`192.168.1.x`).
3. Confirm with the founder that replacing the currently installed build on the iPhone is approved.

## 3. Install & Launch Command (Upon Founder Approval)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
bash scripts/setup_dev_endpoints.sh 192.168.1.16 8765
flutter run -d <IPHONE_DEVICE_ID> --debug --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765
```
*(Or install prebuilt `build/ios/iphoneos/Runner.app` via `xcrun devicectl device install app --device <IPHONE_DEVICE_ID> build/ios/iphoneos/Runner.app`.)*

## 4. Physical Device Test Cases (`PENDING_FOUNDER_UAT`)
1. **Customer Care & Live ML Hardware:** Open Help Centre -> capture photo using physical iPhone camera / barcode / OCR / voice mic (test Settings, Order detail, Product detail, Safety concern P0 route, Callback 3 IST windows, Report a Bug preserved).
2. **Run & GPS First Tab in KliK:** Open KliK -> verify Tab 0 (`Run`) renders OSM `RunGeographicMap` -> record short walk/run -> finish & verify EXIF-free post-run selfie prompt.
3. **KliK & YAP Voice/Camera:** Open YAP sheet -> confirm badge (`YAP`), tagline (`KliK it. YAP it. Track it.`), camera snap, voice mic dictation, saved meal creation, repeat track, and 7-day meal plan + grocery list.
4. **Widgets & Session Teardown:** Verify iOS Nutrition widget (`systemSmall` + `systemMedium`) and ChallengeStreak widget show real data when logged in, and reset cleanly to signed-out/neutral state upon logout.
