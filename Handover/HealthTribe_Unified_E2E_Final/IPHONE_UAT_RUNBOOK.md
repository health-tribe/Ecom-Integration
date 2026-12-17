# iPhone Physical Device UAT Runbook

## 1. Environment & Network Configuration

- **Bundle Identity**: `com.healthtribe.app` (Apple Development Team `U3DL6N6NNL`, preserved unchanged)
- **Permissions Verified (`ios/Runner/Info.plist`)**:
  - `NSCameraUsageDescription`
  - `NSMicrophoneUsageDescription`
  - `NSSpeechRecognitionUsageDescription`
  - `NSAllowsLocalNetworking = true` (required for LAN QA backend connectivity)
- **Unified Local Backend URL (LAN)**: `http://192.168.1.16:8765` (never `127.0.0.1` on physical iPhone)
- **Web Admin URL (Desktop)**: `http://127.0.0.1:4173/?api=http://127.0.0.1:8765`

## 2. Build & Wired USB Install Commands

```bash
cd /Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration

flutter build ios --release \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://192.168.1.16:8765 \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true \
  --dart-define=ENABLE_CARE_INTELLIGENCE=true \
  --dart-define=QA_CATALOG_MODE=live_local_backend

xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 \
  build/ios/iphoneos/Runner.app

xcrun devicectl device process launch --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 \
  --terminate-existing --activate com.healthtribe.app
```

*(Or interactive wired debug: `flutter run -d 00008120-000A4D2036C3A01E --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8765 --dart-define=ENABLE_DISCOVER_PRODUCTS=true --dart-define=ENABLE_CARE_INTELLIGENCE=true --dart-define=QA_CATALOG_MODE=live_local_backend`)*

### Xcode Signing Checklist (if provisioning expires)
1. Open `Health-Tribe-App-integration/ios/Runner.xcworkspace` in Xcode.
2. Select `Runner` & `OneSignalNotificationServiceExtension` -> Signing & Capabilities -> Team `U3DL6N6NNL`, Automatically manage signing checked.
3. On iPhone: `Settings -> General -> VPN & Device Management -> Trust Developer Certificate` (plus Developer Mode ON in Privacy & Security).

## 3. Physical iPhone Verification Checklist

1. **Login**: Enter `+91 9999999991`, OTP `123456` (or switch to `+91 9999999992` to verify Account Isolation).
2. **Discover -> Products Tab**: Verify `Products` chip loads edge-to-edge Product Hub with **floating bottom Cart bar** (no top-right Cart button) and FORME Nutrition campaigns (`DEMO_FORME_BCAA`, `DEMO_FORME_PROTEIN_BAR`).
3. **Search & Category**: Search `Matcha` or `FORME`, filter by `FORME Nutrition` or `Sports Nutrition`, clear filters cleanly.
4. **Product Detail (`12243:16129`)**:
   - Confirm full-bleed hero image behind status bar and symmetric cards.
   - Tap **Add to cart** -> bottom bar transitions to **`Added to your cart` + `[- 1 +]` + `Go to Cart ->`**.
5. **Cart, Gold Coins & Payment Selector**:
   - Open Cart, verify **250 GC** wallet card (`1 Gold = 1,000 Silver = INR 1`).
   - Tap Gold Coins on **Cocoa Plant Protein Powder** and **Ceremonial Organic Matcha** -> verify Matcha applies `40 GC` and remaining `210 GC` stays on Cocoa cleanly.
   - Tap **PAY USING** (`UPI v`) on bottom left to switch between UPI / Card / NetBanking / Wallet, select/add address, tap **Pay ₹... ->**.
6. **Checkout, Order Tracking & Fulfilment Progression**:
   - Complete QA payment -> verify confirmation screen & persistent order number (`HT-QA-...`).
   - Simulate fulfilment progression on host:
     ```bash
     curl -X POST http://127.0.0.1:8765/api/commerce/admin/orders/<ORDER_ID>/simulate-fulfilment \
       -H "Authorization: Bearer ops-token-1" \
       -H "Content-Type: application/json" \
       -d '{"status":"SHIPPED","carrier":"BlueDart QA Express"}'
     ```
   - Pull-to-refresh Order Detail on iPhone to see updated shipment timeline.
7. **Customer Care & Admin Resolution**:
   - Open Help / Support -> ask *"Where is my order?"* -> select newly placed order -> inspect live shipment status -> raise delivery ticket -> verify ticket in Web Admin (`http://127.0.0.1:4173`), assign, reply, and resolve -> confirm updated response & status appear in iPhone **My Requests**.
   - Test **"Find a product"** / ML intent CTA -> browse FORME -> return cleanly to original chat via **Return to chat** banner.
   - Book IST callback (`09:00-12:00`, `12:00-15:00`, `15:00-18:00`) and verify in Admin Callbacks queue.
