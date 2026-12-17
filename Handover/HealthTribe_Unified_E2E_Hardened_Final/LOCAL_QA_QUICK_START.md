# Local QA Quick Start (Hardened Build)

- **Repository Root**: `/Users/nirmalapanchole/health-tribe-integrations`
- **Branch / Commit**: `integrate/healthtribe-unified-e2e` @ `48a3afb` (hardened from `c336827`)
- **Mac LAN IP**: `192.168.1.16`
- **Unified Local QA Backend Base URL**: `http://192.168.1.16:8765` (binds `0.0.0.0:8765`)
- **Web Admin URL**: `http://127.0.0.1:4173/?api=http://192.168.1.16:8765` (or `?api=http://127.0.0.1:8765` locally)

## 1. Start Unified Local QA Backend (Interactive Device UAT)

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py
```

- Health check: `curl http://192.168.1.16:8765/health`
- Uses persistent interactive QA state (`qa_commerce_state.json`, `qa_health_state.json`, `qa_device_uat.db`, `qa_forme_demo.json`).
- **Safety boundary**: Refuses to start (`RuntimeError`) if `HT_ENV`, `APP_ENV`, `FLAVOR`, or `ENVIRONMENT` is `prod`, `production`, `staging`, or `stage`.

## 2. Start Customer Care Web Admin Preview

```bash
cd /Users/nirmalapanchole/health-tribe-integrations/web_admin_customer_support
npx vite preview --host 127.0.0.1 --port 4173 --strictPort
```

Dev Preview Harness personas (`DEV_PERSONAS` in `src/dev/DevPreviewHarness.tsx`):
- `OPERATIONS_ADMIN (ops-1)` -> token `ops-token-1`
- `CUSTOMER_CARE (care-1)` -> token `care-token-1`
- `SUPPORT_SUPERVISOR (sup-1)` -> token `sup-token-1`
- `FINANCE_ADMIN (fin-1)` -> token `fin-token-1`
- `COMPLIANCE_OFFICER (comp-1)` -> token `comp-token-1`
- `TECHNICAL_ADMIN (tech-1)` -> token `tech-token-1`
- `SUPER_ADMIN (super-1)` -> token `super-token-1`
- `PARTNER_ADMIN (partner-admin-1)` -> token `partner-token-1` (PureFuel Wellness)

## 3. Run Isolated Automated E2E Acceptance (Never Modifies Interactive State)

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python qa_tools/run_unified_e2e_acceptance.py
```

Runs inside a fresh `TemporaryDirectory` on ports `8799` / `4177` with explicit `HT_SUPPORT_REF_DB`, `HT_QA_COMMERCE_STATE_PATH`, `HT_QA_HEALTH_STATE_PATH`, and `HT_QA_FORME_DEMO_PATH`, verifying before-and-after SHA-256 identity of interactive QA files.

## 4. Synthetic Customer Accounts

- Customer 1: Mobile `+919999999991`, OTP `123456` (`cust-demo-1`, token `cust-token-1`)
- Customer 2: Mobile `+919999999992`, OTP `123456` (`cust-demo-2`, token `cust-token-2`)
