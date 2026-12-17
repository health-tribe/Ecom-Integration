# Customer Support Web Admin Host Integration Guide

This package (`@healthtribe/customer-support-web-admin`) is a modular UI feature plugin for the existing Health Tribe Web Admin application. It does **not** ship a separate production authentication system, database, or deployment infrastructure.

## 1. Host Integration Steps

1. Add workspace/package dependency pointing to `web_admin_customer_support/`.
2. Mount `CustomerSupportAdminPlugin` inside an authenticated Admin route (`/support-admin/*`):

```tsx
import { CustomerSupportAdminPlugin, type SupportAdminHostAdapter } from '@healthtribe/customer-support-web-admin';

const adapter: SupportAdminHostAdapter = {
  apiBaseUrl: hostEnv.SUPPORT_API_BASE_URL,
  actor: mapHostUserToSupportActor(hostAuth.currentUser), // id, role, principalType, partnerIds
  getAccessToken: () => hostAuth.getBearerToken(),
  onUnauthorized: () => hostAuth.handleSessionExpired(),
  themeTokens: { primaryColor: '#14ae5c' },
  mountBasePath: '/support-admin',
};

<CustomerSupportAdminPlugin adapter={adapter} />;
```

3. For Partner-only portal integration (`PTR01`–`PTR04`), either mount `<PartnerCasesScreen client={client} actor={partnerActor} />` directly or pass `actor.principalType = 'PARTNER'`, `role = 'PARTNER_ADMIN' | 'PARTNER_AGENT'`, and `partnerIds = [partnerId]`. Backend RBAC enforces strict isolation regardless of client UI state.

## 2. Role & Capability Guardrails

- Client sidebar visibility (`SUPPORT_ADMIN_SIDEBAR_ITEMS` + `hasCapability`) mirrors backend RBAC cleanly (`CUSTOMER_CARE`, `SUPPORT_SUPERVISOR`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `COMPLIANCE_OFFICER`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`, `PARTNER_ADMIN`, `PARTNER_AGENT`).
- Backend FastAPI enforces authoritative permissions, partner scope, maker-checker `reviewer_id != proposed_by`, payload hash binding (`expected_payload_hash`), and optimistic locking (`expected_row_version`).

## 3. Local Development Preview Harness

For local QA against the reference SQLite server ONLY:

```bash
# Terminal 1 (from repo root)
bash qa_tools/start_local_backend.sh

# Terminal 2
cd web_admin_customer_support && npm run dev
```

Never import `src/dev/DevPreviewHarness.tsx` into production bundles.
