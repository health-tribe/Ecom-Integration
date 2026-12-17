# Physical iPhone Launch, Restart & Walkthrough Guide

## 1. Current Hardware & Build Identity
- **Device:** `Admin’s iPhone` (iPhone 15 `iPhone15,4`, iOS `26.6`)
  - CoreDevice ID: `43922FE0-1D3C-56AE-921E-F9B285256AD8`
  - USB-C UDID: `00008120-000A4D2036C3A01E`
- **App Bundle & Commit:** `com.healthtribe.app`, Team `U3DL6N6NNL`, `integrate/healthtribe-unified-stage1` @ **`4e3db94`**
- **Mac LAN Server IP:** `http://192.168.1.16:8765`
- **Web Admin Host UI:** `http://127.0.0.1:4175/support-admin/dashboard`

## 2. Starting Unified QA Backend & Web Admin (If Stopped After Reboot)
```bash
# Terminal 1 — Unified Stage 1 QA Backend (port 8765)
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py

# Terminal 2 — Canonical Web Admin Host (port 4175)
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
VITE_API_BASE_URL=http://127.0.0.1:8765 VITE_SUPPORT_API_BASE_URL=http://127.0.0.1:8765 npm run dev -- --port 4175
```

## 3. Re-Installing or Relaunching Over USB-C (Profile Build)
Because the app is built in `--profile` AOT mode (`FLAVOR=dev`, `ENABLE_DISCOVER_PRODUCTS=true`, `NSAllowsLocalNetworking=true`), you can tap **Health Tribe** directly from the iPhone Home Screen even outdoors (no Mac tether needed while walking/running!), OR relaunch over USB-C:
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
# Optional if LAN IP changed:
bash scripts/setup_dev_endpoints.sh --force "$(ipconfig getifaddr en0)" 8765
flutter build ios --profile --dart-define=FLAVOR=dev --dart-define=API_BASE_URL="http://$(ipconfig getifaddr en0):8765" --dart-define=ENABLE_DISCOVER_PRODUCTS=true
xcrun devicectl device install app --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 build/ios/Profile-iphoneos/Runner.app
xcrun devicectl device process launch --terminate-existing --device 43922FE0-1D3C-56AE-921E-F9B285256AD8 com.healthtribe.app
```

## 4. Synthetic QA Accounts (Dev-Only)
- **Customer 1:** `+919999999991` / OTP `123456` (or `cust1@qa.healthtribe.local` / `qa-local-123`)
- **Customer 2 (Account Switch Test):** `+919999999992` / OTP `123456` (or `cust2@qa.healthtribe.local` / `qa-local-123`)
- **Web Admin (`http://127.0.0.1:4175/support-admin/dashboard`):** `ops@qa.healthtribe.local`, `care@qa.healthtribe.local`, `finance@qa.healthtribe.local` (password `qa-local-123` unless `HT_QA_LOGIN_PASS` override set)

## 5. Returning to Partner Demo Mode Later (Preserved Untouched)
Your earlier demo repo (`~/health-tribe-partner-demo`, `9971e4e`) and `partner_demo_state/partner_demo_uat.db` remain completely untouched on disk. To switch port `8765` back to Partner Demo later, stop the Unified QA server and run `~/health-tribe-partner-demo/Health-Tribe-App-device-qa/qa_server/run_partner_demo_backend.py`.
