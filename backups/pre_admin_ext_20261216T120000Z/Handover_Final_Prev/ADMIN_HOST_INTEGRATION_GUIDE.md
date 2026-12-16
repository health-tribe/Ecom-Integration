# Modular Web Admin UI Host Integration Guide (`web_admin_customer_support/`)

> **Important Architecture Rule:** `web_admin_customer_support/` is a **pluggable React 18 / TypeScript feature package** intended to mount directly inside Health Tribe's existing Web Admin portal. Do NOT deploy `DevPreviewHarness` or a standalone unauthenticated portal in production.

## 1. Host Integration Contract (`SupportAdminHostAdapter`)
Import and render `<CustomerSupportAdminPlugin adapter={hostAdapter} />` inside your authenticated Admin shell route (`/support-admin/*`):

```tsx
import { CustomerSupportAdminPlugin, type SupportAdminHostAdapter } from '@healthtribe/customer-support-web-admin';
import '@healthtribe/customer-support-web-admin/src/styles/support-admin.css';

const hostAdapter: SupportAdminHostAdapter = {
  apiBaseUrl: import.meta.env.VITE_API_BASE_URL, // e.g. https://api.healthtribe.in
  actor: {
    id: currentAdmin.canonicalUserId,
    displayName: currentAdmin.name,
    role: currentAdmin.supportRole, // e.g. 'OPERATIONS_ADMIN', 'FINANCE_ADMIN', 'PARTNER_ADMIN'
    principalType: currentAdmin.isPartner ? 'PARTNER' : 'ADMIN',
    partnerIds: currentAdmin.partnerIds, // Required when principalType === 'PARTNER'
  },
  getAccessToken: () => authSession.getFreshCognitoBearerToken(),
  onUnauthorized: () => authSession.redirectToLogin(),
  mountBasePath: '/support-admin',
  themeTokens: { primaryColor: '#14ae5c' },
};
```

## 2. Implemented Screens & RBAC Boundaries
- `OperationsDashboardScreen`: Live KPIs, SLA alerts, callbacks, approvals, DLQ count (`DLQ_REPLAY`-gated).
- `TicketsWorkspaceScreen` (`ADM-01`–`ADM-08`): Queue filter, claim/assign with `expected_row_version` OCC (`409` conflict alert), status transition, `PUBLIC`/`INTERNAL_ONLY`/`PARTNER_SHARED` messaging, evidence quarantine & `COMPLIANCE_OFFICER` legal hold / DPDP erasure-hold check, audit log, SLA clocks, connector route context.
- `PartnerCasesScreen` (`PTR-01`–`PTR-04`): Strictly scoped to `actor.partnerIds` for `PARTNER_ADMIN`/`PARTNER_AGENT` (sidebar restricts all non-partner sections).
- `FinancialResolutionScreen`: Maker-checker queue (`FINANCE_ADMIN` / `SUPPORT_SUPERVISOR`); UI blocks self-approval (`proposed_by === actor.id`) and binds `expected_payload_hash` + `expected_row_version`. Backend owns all settlement & payments.
- `CallbacksConsoleScreen` (`CS19`–`CS23`): `CALLBACK_REQUEST` (enabled) & `LIVE_AGENT_CHAT` (disabled at launch) toggle/policy card, masked verified contact display (`*******4821`), assign, log no-answer/complete attempts.
- `ConfigurationConsoleScreen`: Categories/queues, calendars/SLA policies, KB, automation kill switch & DLQ (`TECHNICAL_ADMIN`), side-effect-free EN/HI/Hinglish chat intent simulator.
- `ReportsConsoleScreen`: Capability-gated `volume`, `sla-compliance`, `csat`, `partners`, `skus`, `automation`, `financial-exposure` reports.

## 3. Verification Status
- `npm run typecheck`: `0` errors
- `npm test` (Vitest + RTL): `5/5` passed (RBAC sidebar isolation, maker-checker self-approve guard & payload_hash binding, HTTP `409` OCC banner, masked callback contacts + disabled `LIVE_AGENT_CHAT`, path traversal guard & `401` handler)
- `npm run build` (`tsc -b && vite build`): exit `0`
- Headless Chrome E2E (`qa_tools/run_integrated_e2e.py`): `9` screenshots captured at desktop (`1440x900`) & tablet (`1024x768`) with `0` page errors and `0` HTTP errors.
