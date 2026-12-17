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

## 2. Implemented Screens (`8` Primary Sidebar Modules) & RBAC Boundaries
- `OperationsDashboardScreen`: Master Issue Intelligence Dashboard with `10` clickable drill-down indicators, deterministic `P0`-first Prioritized Action-Bucket table, distinct open ticket vs active SLA clock separation, and reconciled pending financial approvals (`0` raw JSON).
- `TicketsWorkspaceScreen` (`ADM-01`–`ADM-08` + Buckets & Multi-Filter): `5` tabs (`All Issue Queues`, `Brand Buckets`, `Issue Category Buckets`, `SLA & Breach Buckets`, `Combined Dimensions`), `19`-dimension OR-within/AND-across filter drawer, Saved Views (`GET`/`POST`/`DELETE /admin/views`), eligible Bulk Queue `ASSIGN`/`REASSIGN`/`ESCALATE` w/ per-item `row_version` OCC (`409` conflict alert + financial bulk mutations blocked), status transition, `PUBLIC`/`INTERNAL_ONLY`/`PARTNER_SHARED` messaging, authoritative Brand/SKU/Batch attribution card, evidence quarantine & `COMPLIANCE_OFFICER` legal hold / DPDP erasure-hold check, audit log, SLA clocks, connector route context.
- `PartnerCasesScreen` (`PTR-01`–`PTR-04`): Strictly scoped to `actor.partnerIds` for `PARTNER_ADMIN`/`PARTNER_AGENT`; renders `Finalized (Read-Only)` without action buttons on `RESOLVED`/`CLOSED` cases.
- `FinancialResolutionScreen`: Maker-checker queue (`FINANCE_ADMIN` / `SUPPORT_SUPERVISOR`); UI blocks self-approval (`proposed_by === actor.id`) and binds `expected_payload_hash` + `expected_row_version`. Backend owns all settlement & payments.
- `CallbacksConsoleScreen` (`CS19`–`CS23`): `CALLBACK_REQUEST` (enabled) & `LIVE_AGENT_CHAT` (`Launch Policy Locked (Disabled at Launch)` — no 1-click enable override), masked verified contact display (`*******4821`), assign/attempts, and `Finalized — History Locked` on completed/cancelled callbacks.
- `ConfigurationConsoleScreen`: Categories/queues, calendars/SLA policies, KB, automation kill switch & DLQ (`TECHNICAL_ADMIN`), side-effect-free EN/HI/Hinglish chat intent simulator.
- `ReportsConsoleScreen`: Capability-gated `15` structured default reports (`daily-operations`, `volume`, `ageing`, `resolution-performance`, `sla-compliance`, `agents-queues`, `brands`, `partners`, `skus`, `product-safety`, `payment-refunds`, `financial-exposure`, `callbacks`, `csat`, `automation`/`notifications`), `1d`/`7d`/`30d`/`Custom` date presets, `group_by`, Saved Report Views, and zero raw JSON primary output.
- `DownloadsConsoleScreen`: Authorized Data Download Centre supporting `14` explicitly distinguished datasets (`TICKETS` register vs `AUDIT_HISTORY` full lifecycle, `CONVERSATIONS` metadata vs authorized content, `CALLBACKS` requests vs attempt history, `PARTNER_CASES` vs `FINANCIAL_RESOLUTIONS` recovery, `AUTOMATION_NOTIFICATIONS` runs vs deliveries) across `CSV` (formula-injection escaped), `XLSX` (OOXML), multi-page `PDF`, and `JSON` formats with zero `LIMIT 500` or `[:500]` auth-metadata truncation, `BOUNDED_SYNCHRONOUS` batch streaming early-abort beyond `max_export_rows=5000` (`FAILED` job + `422`), `content_bytes=NULL` scrubbing on cancel/expiry/failure, complete server-side `_auth_manifest` + SHA-256 `manifest_digest` excluded from client responses/file headers, PII redaction, and live RBAC/partner/record-ownership/`CONVERSATIONS` & `EVIDENCE_METADATA` visibility revocation checks on download.

## 3. Verification Status
- `npm run typecheck`: `0` errors
- `npm test` (Vitest + RTL): `6/6` passed (RBAC sidebar isolation, maker-checker self-approve guard & payload_hash binding, HTTP `409` OCC banner, masked callback contacts + disabled `LIVE_AGENT_CHAT`, path traversal guard & `401` handler, intelligence drill-down + finalized locks + Data Downloads)
- `npm run build` (`tsc -b && vite build`): exit `0`
- Headless Chrome E2E (`qa_tools/run_integrated_e2e.py`): `10` screenshots captured at desktop (`1440x900`) & tablet (`1024x768`, compact `77px` top sidebar) with `0` page errors and `0` HTTP >=400 errors.
