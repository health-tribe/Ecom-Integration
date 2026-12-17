# Web Admin UAT Runbook

## 1. Launch & Access

1. Ensure the unified QA backend is running (`http://127.0.0.1:8765`).
2. Ensure Web Admin preview is running (`http://127.0.0.1:4173`).
3. Open `http://127.0.0.1:4173/?api=http://127.0.0.1:8765`.
4. **QA Persona Switcher (Development Only)**:
   The dev harness (`web_admin_customer_support/src/dev/DevPreviewHarness.tsx`) exposes local role personas (`OPERATIONS_ADMIN` (`ops-1`), `CUSTOMER_CARE` (`care-1`), `SUPPORT_SUPERVISOR` (`sup-1`), `FINANCE_ADMIN` (`fin-1`), `COMPLIANCE_OFFICER` (`comp-1`), `PARTNER_ADMIN` (`partner-admin-1`, scoped to `partner-1`)) without shipping hardcoded credentials in production builds.
   You can also pass `?role=OPERATIONS_ADMIN&api=http://127.0.0.1:8765` directly in the local preview URL.

## 2. Operational Verification Walkthrough

1. **Master Dashboard**: Verify actionable summary cards for Open tickets, Unassigned tickets, Safety-critical (P0), Payment issues, SLA breaches, Partner/Brand volumes, Pending callbacks, and Financial resolution cases.
2. **Filtered Queue Navigation**: Click any metric card (e.g., `DELIVERY`, `FOOD_SAFETY`, `partner-1` / `DEMO_FORME`) to drill into the filtered ticket queue.
3. **Order-Linked Ticket Resolution**:
   - Open the ticket raised from the iPhone UAT order (`HT-QA-...`).
   - Assign to queue `default` / agent `care-1`.
   - Post a `CUSTOMER_PUBLIC` response and transition `IN_PROGRESS` -> `RESOLVED`.
   - Verify the customer sees the message & `RESOLVED` status in Flutter **My Requests**.
4. **Callback Queue & IST Enforcement**:
   - Open the **Callbacks** queue, verify `Asia/Kolkata` (`09:00-12:00`, `12:00-15:00`, `15:00-18:00`) booking, assign to `care-1`, and record a disposition (`CONNECTED` / notes).
5. **Financial Maker-Checker**:
   - As `OPERATIONS_ADMIN`, propose a `CUSTOMER_REFUND` action linked to the order/payment.
   - Switch persona to `FINANCE_ADMIN` (`fin-1`) to approve and execute (self-approval by `ops-1` is blocked with HTTP `403`).
