# Customer Support Web Admin UAT Runbook

- **Preview URL**: `http://127.0.0.1:4173/?api=http://127.0.0.1:8765`
- **Automated 12-Step Browser Verification**: Executed against real Chromium via `web_admin_customer_support/scripts/run_browser_operational_e2e.mjs` (`PASS_BROWSER_UI`, 0 page errors, 0 HTTP >=400 errors, screenshots archived in `evidence/screenshots/`).

## Operational Walkthrough

1. **Master Dashboard** (`OPERATIONS_ADMIN (ops-1)`): Inspect actionable KPIs (`P0 Safety Escalations`, `SLA Breached`, `Payment Disputes & Refunds`, `Pending Callbacks`, `Concentrated Brand Complaints`) and prioritized action-bucket table.
2. **FORME Brand Bucket Drill-Down**: Open **Tickets & Escalations -> Brand Buckets**, verify `DEMO_FORME / FORME Nutrition` ticket count, and click **View Filtered Tickets**.
3. **19-Dimension Filtering**: Click **Advanced Filters (19 dims)** to combine `Priority` (`P1`), `SLA State` (`RUNNING`), `Order IDs`, `Payment states`, and `Brands CSV`.
4. **Contextual Ticket Resolution**:
   - Open an order-linked ticket to inspect linked Order ID, Brand (`FORME Nutrition`), SKU (`DEMO_FORME_BCAA_CL_300G`), Partner (`partner-forme`), Tracked Shipments, and scanned Evidence (`CLEAN · CUSTOMER_PUBLIC`).
   - Assign via **Bulk Assign** (`care-1`) or **Claim Ticket**.
   - Switch persona to `CUSTOMER_CARE (care-1)`, select `CUSTOMER_PUBLIC (Public)`, and send a customer-visible reply. (Note: wire contract fixed from `'PUBLIC'` -> `'CUSTOMER_PUBLIC'` in commit `48a3afb`.)
   - Switch persona to `OPERATIONS_ADMIN (ops-1)` to transition `TRIAGED -> IN_PROGRESS -> RESOLVED` through `ConfirmActionModal`.
5. **Callback Queue Operations**: Open **Callbacks & Channels**, confirm `Asia/Kolkata` (`9 AM–12 PM`, `12 PM–3 PM`, `3 PM–6 PM`) and `LIVE_AGENT_CHAT` launch lock, click **Claim / Assign**, then **Log Call Outcome** (`COMPLETED`) with duration and disposition.
6. **Financial Resolution & RBAC**: Switch to `FINANCE_ADMIN (fin-1)` for Maker-Checker approvals/executions (synced to commerce order `refunded_paise` / `remaining_refundable` across restarts); switch to `PARTNER_ADMIN (partner-admin-1)` to confirm strict restricted navigation (`Partner Cases (PTR)` only; `Access Restricted` on Admin screens).
