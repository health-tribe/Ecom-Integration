# INTERACTIVE QA ENVIRONMENT QUICK START (`:8765` + `learn-hub :4175`)

**Architecture:**
- **Shared Local QA Backend (`0.0.0.0:8765`):** Serves BOTH the physical iPhone Flutter dev build (over LAN `http://172.20.10.2:8765`) AND the actual `learn-hub` Admin Host (on `http://127.0.0.1:4175`) cleanly with CORS + dev-only synthetic authentication (`HT_ENV` refuses to run in `prod`/`staging`).

> **Note:** If a pre-existing QA server process (`run_qa_backend.py`) is already running from earlier before these changes, restart it cleanly so it picks up `:4175` CORS and `/api/auth/login` multi-role QA accounts. Keep existing `qa_commerce_state.json`, `qa_health_state.json`, `qa_device_uat.db`, and `qa_forme_demo.json` intact.

---

## 1. Synthetic Dev-Only QA Accounts (`Health-Tribe-App-device-qa/qa_server/run_qa_backend.py`)

Default dev-only password (or override via `HT_QA_LOGIN_PASS`): **`qa-local-123`** *(strictly dev-only; refused if `HT_ENV`/`FLAVOR` is `staging`/`production`; never embedded in production `learn-hub` source)*.

| Persona | Role (`learn-hub` Auth) | Partner Scope | Interactive Credentials |
|---|---|---|---|
| **Customer 1 (`cust-demo-1`)** | `user` | — | Flutter Mobile OTP: `+919999999991`, OTP `123456` (or `cust1@qa.healthtribe.local` / `qa-local-123`) |
| **Customer 2 (`cust-demo-2`)** | `user` | — | Mobile `+919999999992`, OTP `123456` (`cust2@qa.healthtribe.local` / `qa-local-123`) |
| **Operations Admin (`ops-1`)** | `operations_admin`, `admin` | All | `ops@qa.healthtribe.local` / `qa-local-123` |
| **Customer Care (`care-1`)** | `customer_care` | All (No Finance) | `care@qa.healthtribe.local` / `qa-local-123` |
| **Finance Admin (`fin-1`)** | `finance_admin` | Finance Maker-Checker Approve | `finance@qa.healthtribe.local` / `qa-local-123` |
| **Partner Admin (`partner-forme-admin-1`)** | `partner_admin` | `["partner-forme"]` ONLY | `partner-forme@qa.healthtribe.local` / `qa-local-123` |
| **Super Admin (`super-1`)** | `super_admin`, `admin` | Full | `super@qa.healthtribe.local` / `qa-local-123` |

---

## 2. Exact Startup Commands

```bash
# Terminal 1: Start / Restart Interactive QA Backend on port 8765
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py

# Terminal 2: Start Actual learn-hub Admin Host on port 4175 pointed at :8765
cd /Users/nirmalapanchole/health-tribe-admin-host
VITE_API_BASE_URL=http://127.0.0.1:8765 VITE_SUPPORT_API_BASE_URL=http://127.0.0.1:8765 npm run dev -- --port 4175
# Open http://127.0.0.1:4175/support-admin/dashboard (redirects to /auth?next=...)

# Terminal 3 (Health Check):
export LAN_IP="$(ipconfig getifaddr en0)"
curl -fsS http://127.0.0.1:8765/health && echo ""
curl -fsS "http://${LAN_IP}:8765/health" && echo ""
```

---

## 3. Verified Shared Interactive Flows (`:8765` + `:4175`)

1. **Ticket End-to-End:** Customer creates ticket -> sign into `http://127.0.0.1:4175` as `ops@qa.healthtribe.local` -> assign to `care-1` -> switch/log in as `care@qa.healthtribe.local` -> transition `TRIAGED -> IN_PROGRESS`, reply `CUSTOMER_PUBLIC`, transition `RESOLVED` -> Customer sees reply & `RESOLVED`.
2. **Commerce + Attribution:** Customer buys `DEMO_FORME_BCAA` via Razorpay simulator -> mark `DELIVERED` -> create Order ticket -> verify `FORME` (`partner-forme`) attribution in Admin & `partner-forme@qa.healthtribe.local` scoped visibility -> resolve.
3. **Callback Request:** Customer requests callback in active IST window -> `ops-1` sees in `/support-admin/callbacks`, assigns `care-1` -> `care-1` logs `COMPLETED` attempt -> Customer tracking reflects `COMPLETED`.
4. **Refresh & Logout Verification:** `/api/auth/refresh` rotates bearer token dynamically and `/api/auth/logout` revokes the rotated session token (`401`).
