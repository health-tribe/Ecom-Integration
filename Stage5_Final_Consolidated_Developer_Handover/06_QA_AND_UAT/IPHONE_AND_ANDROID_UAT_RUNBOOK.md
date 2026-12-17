# IPHONE & ANDROID PHYSICAL DEVICE UAT RUNBOOK

## A. Installing Consolidated Stage 5 Build on Physical iPhone (Founder Approval Required)
Do NOT silently overwrite `Admin’s iPhone` while an existing test/demo build is installed. Once approved:
```bash
cd canonical_repositories/app
LAN_IP=$(ipconfig getifaddr en0)
flutter build ios --profile --no-pub \
  --dart-define=FLAVOR=dev \
  --dart-define=API_BASE_URL=http://$LAN_IP:8765 \
  --dart-define=ENABLE_DISCOVER_PRODUCTS=true
# Install onto connected iPhone via Xcode / flutter install --profile -d <DEVICE_ID>
```

## B. Android CI & Device Verification
```bash
cd canonical_repositories/app/android
./gradlew :app:compileDevDebugKotlin :app:processDevDebugResources
cd ..
flutter build apk --debug --flavor dev --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://<LAN_IP>:8765
```

## C. Founder Physical UAT Checklist (`PENDING_PHYSICAL_DEVICE_UAT`)
1. `UAT-DEVICE-01`: Discover -> Product Details -> Cart -> QA Checkout -> Order Tracking -> Support Ticket -> Web Admin Assign/Respond/Resolve -> Customer My Requests & Callback slot (9-12 / 12-3 / 3-6 IST).
2. `UAT-DEVICE-02`: KliK camera/gallery -> OCR/Barcode -> YAP voice mic -> Saved meal repeat -> Run GPS start/pause/finish/selfie (location metadata stripped) -> Circular wheel (Run / Trek / Ping) -> Widget neutral state on logout.
