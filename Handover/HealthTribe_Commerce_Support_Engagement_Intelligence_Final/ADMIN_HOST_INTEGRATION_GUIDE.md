# Modular Web Admin UI Host Integration Guide (`web_admin_customer_support/`)

> **Architecture Rule:** `web_admin_customer_support/` is a **pluggable React 18 / TypeScript feature package** intended to mount directly inside Health Tribe's existing Web Admin portal. Never deploy `DevPreviewHarness` or an unauthenticated standalone portal in production.

## 1. Host Integration Contract (`SupportAdminHostAdapter`)
Import and render `<CustomerSupportAdminPlugin adapter={hostAdapter} />` inside your authenticated Admin shell route (`/support-admin/*`):

```tsx
import { CustomerSupportAdminPlugin, type SupportAdminHostAdapter } from '@healthtribe/customer-support-web-admin';
import '@healthtribe/customer-support-web-admin/src/styles/support-admin.css';

const hostAdapter: SupportAdminHostAdapter = {
  apiBaseUrl: import.meta.env.VITE_API_BASE_URL,
  actor: {
    id: currentAdmin.canonicalUserId,
    displayName: currentAdmin.name,
    role: currentAdmin.supportRole,
    principalType: currentAdmin.isPartner ? 'PARTNER' : 'ADMIN',
    partnerIds: currentAdmin.partnerIds,
  },
  getAccessToken: () => authSession.getFreshCognitoBearerToken(),
  onUnauthorized: () => authSession.redirectToLogin(),
  mountBasePath: '/support-admin',
  themeTokens: { primaryColor: '#14ae5c' },
};
```

## 2. Implemented Screens (`8` Sidebar Modules) & Callback Console Extensions
- `OperationsDashboardScreen`: Master Issue Intelligence Dashboard (`10` drill-down indicators, clickable Callback Operations KPI cards, deterministic `P0`-first Action-Bucket table, distinct open ticket vs SLA clock counts, pending financial approvals).
- `TicketsWorkspaceScreen`: `5` bucket tabs, `19`-dimension OR/AND filter drawer, Saved Views, eligible Bulk Queue `ASSIGN`/`REASSIGN`/`ESCALATE` w/ OCC (`409` conflict guard; financial bulk blocked), messaging, authoritative Brand/SKU/Batch attribution, evidence legal hold / DPDP erasure hold, audit, SLA clocks, connector context, and `Related Callbacks` panel (with `Open in Callback Queue` jump).
- `PartnerCasesScreen`: `PARTNER_ADMIN`/`PARTNER_AGENT` scoped; `Finalized (Read-Only)` lock on closed cases (`related_callbacks` strictly suppressed for partner principals).
- `FinancialResolutionScreen`: Maker-checker queue blocking self-approval and binding `expected_payload_hash` + `expected_row_version`.
- `CallbacksConsoleScreen` (`CS19`–`CS23`):
  - Centralized Callback Operations Queue (`GET /api/v1/support/admin/callbacks/queue`) supporting `ALL`/`MY_QUEUE`/`UNASSIGNED`/`DUE_TODAY`/`OVERDUE`/`URGENT_P0`/`FOLLOW_UP`/`LEGACY_OOH`/`COMPLETED` tabs, multi-filter, search, sorting, pagination, KPI cards, executive/slot workload strip, and Supervisor+ bulk assignment w/ OCC (`POST /api/v1/support/admin/callbacks/bulk-assign`).
  - Callback Detail Drawer (`GET /api/v1/support/admin/callbacks/{id}`) with audited manual-dial `tel:` contact reveal (`POST .../contact-reveal`, `COMPLIANCE_OFFICER` / Partner `403`), `13` structured attempt outcomes + manual call recording (`POST .../attempts`), `enquiry_only` resolution without spurious tickets, `link-ticket` (`LINK_EXISTING`/`CREATE_TICKET`/`ESCALATE_SAFETY`), and lossless history lock on completed/cancelled records (`Finalized — History Locked`).
  - `CALLBACK_REQUEST` card displays timezone (`Asia/Kolkata`), weekday working hours, holiday count, and the `3` configured scheduling windows (`09_12` `9 AM–12 PM`, `12_15` `12 PM–3 PM`, `15_18` `3 PM–6 PM` w/ capacities); expandable `"Configure Hours, Holidays & Slots"` editor (`CHANNELS_CONFIGURE` capability) updates `PUT /api/v1/support/admin/human-channels/CALLBACK_REQUEST`, keeping `LIVE_AGENT_CHAT` locked (`Launch Policy Locked`).
- `ConfigurationConsoleScreen`: Categories, queues, calendars, SLA policies, KB, automation kill switch & DLQ, side-effect-free EN/HI/Hinglish chat intent simulator.
- `ReportsConsoleScreen` & `DownloadsConsoleScreen`: `15` structured reports (incl. rich `callbacks` outcome/executive/SLA summary) and `14` authorized export datasets (`CSV`/`XLSX`/multi-page `PDF`/`JSON`) with complete `_auth_manifest` validation, visibility revocation checks, and `BOUNDED_SYNCHRONOUS` early-abort streaming (`5,000` row max).

## 3. Verification Status
- `npm run typecheck`: `0` errors.
- `npm test` (Vitest): **`8 / 8` passed** (includes Centralized Callback Queue, manual `tel:` reveal, 13-outcome attempt logging, Compliance Auditor `403`, working-day/holiday/3-window capacity config, `legacy_only` filter, and concrete IST slot rescheduling).
- `npm run build` (`tsc -b && vite build`): exit `0`.
- Chrome E2E (`qa_tools/run_integrated_e2e.py`): **`13` desktop/tablet PNG screenshots + `browser_verification_report.json`**, `0` page errors, `0` HTTP errors.
