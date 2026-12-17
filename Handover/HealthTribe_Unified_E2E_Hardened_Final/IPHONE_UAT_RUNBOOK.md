# Physical iPhone UAT Runbook (Hardened Commit `48a3afb`)

- **Device Verified**: `Admin’s iPhone` (`00008120-000A4D2036C3A01E`)
- **Bundle Identity**: `com.healthtribe.app` (Apple Development Team `U3DL6N6NNL`, unmodified)
- **Backend LAN URL**: `http://192.168.1.16:8765`
- **Build Command**:
  ```bash
  cd /Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-device-qa
  flutter build ios --release \
    --dart-define=FLAVOR=dev \
    --dart-define=API_BASE_URL=http://192.168.1.16:8765 \
    --dart-define=ENABLE_CARE_INTELLIGENCE=true
  ```

## Founder UAT Checklist (`PENDING_FOUNDER_UAT`)

1. **Login & Discover Products**:
   - Sign in as `+919999999991` / OTP `123456`.
   - Open **Discover -> Products** tab (`products` filter published by `/api/config/features`).
2. **Product Journey & UI Fidelity**:
   - Confirm edge-to-edge Product Hub cards, Smooth Profile filter header, and bottom floating Cart dock (matching Discover).
   - Tap `FORME Nutrition BCAA – Citrus Lime` (`DEMO_FORME_BCAA`) or banner card; tap `Add to cart` -> verify bottom bar activates with `-`, qty `+`, `Go to Cart`, and `PAY USING` pill.
   - Add `Ceremonial Organic Matcha` (`prod-matcha-100`) and toggle Gold Coins on Matcha + Cocoa -> verify `1 Gold = 1,000 Silver = INR 1`.
3. **Checkout & Authoritative Order Tracking**:
   - Select/add delivery address -> place order (`Card` / `UPI` QA simulator).
   - Simulate fulfilment transitions cleanly from the Mac without touching other QA orders:
     ```bash
     # Replace <ORDER_ID> with the placed order ID
     curl -X POST http://127.0.0.1:8765/api/commerce/admin/orders/<ORDER_ID>/simulate-fulfilment \
       -H "Authorization: Bearer ops-token-1" \
       -H "Content-Type: application/json" \
       -d '{"status":"SHIPPED","carrier":"BlueDart QA Express"}'
     ```
   - Pull-to-refresh Order Tracking in the app and verify matching status/carrier/tracking.
4. **Customer Care, Evidence Upload & Hardware Permissions**:
   - Open Help Centre / Customer Care -> tap **Where is my order?** -> select the placed order and verify live status & shipment match.
   - Raise a ticket and attach a photo via **Camera** and **Photo Library** (verifies iOS Camera/Photo permission prompts and `http://192.168.1.16:8765/local-storage/...` LAN upload URL).
   - Test **Voice Input**, **OCR / Barcode Scan**, and ML top-5 suggestions (`Find FORME BCAA` -> navigates to Shop -> `Return to Customer Care` banner preserves conversation).
   - Open **Request a Callback** and verify only non-elapsed `Asia/Kolkata` slots inside `9 AM–12 PM`, `12 PM–3 PM`, `3 PM–6 PM` are offered.
5. **Admin Resolution Loop**:
   - Open Web Admin (`http://127.0.0.1:4173`), drill into **FORME Nutrition** Brand Bucket, assign/reply `CUSTOMER_PUBLIC`, transition to `RESOLVED`, and refresh **My Requests** on iPhone to confirm the reply & `RESOLVED` status appear.
