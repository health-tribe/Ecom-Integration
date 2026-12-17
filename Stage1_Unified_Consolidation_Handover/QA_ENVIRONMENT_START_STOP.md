# QA ENVIRONMENT START / STOP GUIDE

## 1. Isolated Reference QA Backend (Port `8765`)
- **Start:**
  ```bash
  cd /Users/nirmalapanchole/health-tribe-integrations
  ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_unified_e2e_server.py
  ```
- **Health Check:**
  ```bash
  curl -s http://127.0.0.1:8765/health
  curl -s http://192.168.1.16:8765/health
  ```
- **Note:** Only one server binds port `8765` at a time. Stop any active demo backend cleanly before switching between partner demo mode and unified interactive QA mode (`lsof -ti :8765 | xargs kill`).

## 2. Canonical Web Admin Host Local Preview (`learn-hub`)
- **Start:**
  ```bash
  cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
  VITE_API_BASE_URL=http://127.0.0.1:8765 VITE_SUPPORT_API_BASE_URL=http://127.0.0.1:8765 npm run dev -- --port 4175
  ```
- **Access:** Open `http://127.0.0.1:4175/support-admin/dashboard` after authenticating with a synthetic QA Admin account.

## 3. Flutter Reproducible Endpoint Configuration (No Secret / LAN IP Leak)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
bash scripts/setup_dev_endpoints.sh "$(ipconfig getifaddr en0)" 8765
```
Generates gitignored `lib/core/constants/api_endpoints.dart` from `lib/core/constants/api_endpoints.example.dart`.
