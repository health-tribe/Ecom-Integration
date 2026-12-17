# CUSTOMER SUPPORT WEB ADMIN UAT RUNBOOK (ACTUAL `learn-hub` HOST)

**Integrated Host Repository:** `/Users/nirmalapanchole/health-tribe-admin-host` (`learn-hub`, branch `integrate/customer-support-admin-host`)  
**Mounted Route Pattern:** `/support-admin/*` (`CustomerSupportAdminPlugin` inside `<SupportAdminRoute><AppLayout>...</AppLayout></SupportAdminRoute>`)  
**Local Automated Browser E2E:** Verified in Chrome Playwright via `qa_tools/run_actual_host_e2e.py` (Scenarios A–F PASS; screenshots in `Handover/HealthTribe_Actual_Host_E2E_Evidence/screenshots/`).

---

## 1. Starting Local Verification Preview Against QA Backend

```bash
# Terminal 1: Start / Restart Interactive QA Backend on port 8765 (with CORS + /api/auth/login personas)
cd /Users/nirmalapanchole/health-tribe-integrations
./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_qa_backend.py

# Terminal 2: Start Actual learn-hub Admin Host on port 4175 pointed at :8765
cd ~/health-tribe-admin-host
VITE_API_BASE_URL=http://127.0.0.1:8765 VITE_SUPPORT_API_BASE_URL=http://127.0.0.1:8765 npm run dev -- --port 4175
```

### Interactive Synthetic QA Login Accounts (Dev-Only, Password `qa-local-123`)
- **Operations Admin (`ops-1`):** `ops@qa.healthtribe.local` (`roles: ["operations_admin", "admin"]`)
- **Customer Care Agent (`care-1`):** `care@qa.healthtribe.local` (`roles: ["customer_care"]`)
- **Finance Admin (`fin-1`):** `finance@qa.healthtribe.local` (`roles: ["finance_admin"]`)
- **Partner Admin FORME:** `partner-forme@qa.healthtribe.local` (`roles: ["partner_admin"]`, `partner_ids: ["partner-forme"]`)
- **Super Admin:** `super@qa.healthtribe.local` (`roles: ["super_admin", "admin"]`)

See [INTERACTIVE_QA_QUICK_START.md](file:///Users/nirmalapanchole/health-tribe-integrations/INTERACTIVE_QA_QUICK_START.md) for automated test harness commands (`qa_tools/run_actual_host_e2e.py`). *(Never inject `DevPreviewHarness` or hardcoded QA tokens into production builds or `/support-admin/*` host routes.)*

---

## 2. Manual QA Checklist on Actual `learn-hub` Admin Host (`/support-admin/*`)

1. **Authentication & Unauth Guard:**
   - Open `http://127.0.0.1:4175/support-admin/tickets` in a clean/incognito tab -> confirms immediate redirect to `/auth?next=%2Fsupport-admin%2Ftickets`.
   - Sign in as a non-admin regular user (`roles: ['user']`) -> confirms `Access denied` alert (`403` client guard, zero Admin API calls).
2. **Master Dashboard (`/support-admin/dashboard`):**
   - Sign in with an `operations_admin` / `admin` session -> verify TopNav shows `Support`, Admin Panel header shows `Customer Support & Partner Ops`, KPI cards + P0-first bucket table load cleanly inside `<AppLayout>`.
3. **Tickets, Brand Buckets & 19-Dim Filters (`/support-admin/tickets`):**
   - Drill down via `Brand Buckets -> FORME`, apply filters (`Priority`, `SLA State`, `Order ID`), open FORME ticket, verify authoritative `Order ID`, `SKU`, `Brand`, `Partner`, reply `CUSTOMER_PUBLIC`, and transition `TRIAGED -> IN_PROGRESS -> RESOLVED`.
4. **Partner Cases Isolation (`/support-admin/partners`):**
   - Sign in as `partner_admin` (`partnerIds: ['partner-forme']`) -> auto-lands on `/support-admin/partners`, sees ONLY `partner-forme` cases; `Financial Resolution` and `Data Downloads` are hidden/blocked.
5. **Maker-Checker Financial Resolution (`/support-admin/finance`):**
   - Ops Admin proposes `CUSTOMER_REFUND` -> `Approve` button disabled / server blocks self-approval (`403`).
   - Switch to distinct `finance_admin` session -> approve & execute with `expected_payload_hash` and `expected_row_version`.
6. **Callback Queue & IST Windows (`/support-admin/callbacks`):**
   - Verify `Asia/Kolkata` slots (`09:00–12:00`, `12:00–15:00`, `15:00–18:00` IST) and `LIVE_AGENT_CHAT` launch lock; assign agent and log call outcome (`COMPLETED`).
7. **Configuration, Reports & Downloads (`/support-admin/configuration`, `/support-admin/reports`, `/support-admin/downloads`):**
   - Confirm capability gating and verified Bearer export download (`downloadExportBlob`).
8. **Token Expiry & Refresh (`HTTP 401` Single-Flight):**
   - Trigger an expired access token while concurrent dashboard/queue requests run -> confirm single `POST /api/auth/refresh` renews session and retries once without logging out; verify `Sign Out` invalidates pending refresh cleanly.
