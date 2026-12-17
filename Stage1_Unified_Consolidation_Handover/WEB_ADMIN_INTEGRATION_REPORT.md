# WEB ADMIN INTEGRATION REPORT (`learn-hub`)

**Target Repository:** `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin` (`integrate/healthtribe-admin-stage1`)  
**Upstream Base:** `local_testing` @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`  
**Stage 1 Consolidated HEAD:** `6e75ea3` (cherry-picked `a2e3f8d` -> `4da7ad1` and `38dd05b` -> `6e75ea3` from `~/health-tribe-admin-host`)

---

## 1. Integrated Architecture & Routes

1. **Authenticated Host Mounting (`/support-admin/*`):**
   - `src/App.tsx`: Registers `<Route path="/support-admin" ... />` and `<Route path="/support-admin/:section" ... />` wrapped in `<SupportAdminRoute>` (`src/components/ProtectedRoute.tsx`) and `<AppLayout>`.
   - `src/components/TopNav.tsx` & `src/pages/Admin.tsx`: Expose capability-gated entry links to `/support-admin/<defaultSection>` only for authorized roles.
2. **Vendored Support Admin Plugin (`packages/customer-support-web-admin/`):**
   - Kept synchronized with standalone `/Users/nirmalapanchole/health-tribe-integrations/web_admin_customer_support`.
   - 8 operational consoles integrated: Master Operations Dashboard (`dashboard`), Tickets & Escalations (`tickets`), Partner Cases (`partner`), Financial Resolution (`finance`, Maker-Checker + payload hash lock), Callback Operations (`callbacks`), Configuration & Conversational AI Simulator (`config`), Reports (`reports`), and Downloads (`downloads`).
3. **Host Session & Auth Isolation Hardening (`6e75ea3`):**
   - `src/lib/auth-session.ts` & `src/contexts/AuthContext.tsx`: Monotonic `authGeneration` counter increments on logout, login, account switch, or role change, cancelling held adapters/requests/downloads/streams.
   - `src/lib/api-client.ts` & `packages/customer-support-web-admin/src/api/supportAdminClient.ts`: Single-flight HTTP `401` refresh with `refreshAccessToken()`, max 1 retry for idempotent GETs, `AbortController` cancellation across `request()`, `downloadBlob()`, and `stream()`, plus origin allowlist validation for `VITE_SUPPORT_API_BASE_URL` / `VITE_APPROVED_SUPPORT_ORIGINS`.

## 2. Verification Results on Canonical Admin Repo
- `npm test` (`vitest run`): **`11` test files passed, `78` tests passed** (including `src/test/support-admin-host.test.tsx`, `ucge-admin.test.tsx`, `seller-admin.test.tsx`, `seller-portal.test.tsx`, `discovery-phase-*.test.tsx`).
- Standalone plugin (`web_admin_customer_support`): **`1` test file passed, `10/10` tests passed**.
- `npm run build` (`vite build`): Succeeded (`11.42s`, PWA precache `167` entries).
- `npx tsc --noEmit`: `0` TypeScript errors reported under current repo `tsconfig` baseline. (Note: any broader strict-TS or endpoint-configuration gaps are tracked in `ADMIN_CONFIGURATION_REMEDIATION_MATRIX.csv`.)

## 3. Production Cutover Dependency
- Admin UI is merged and tested against isolated QA fixtures/mocks. Live traffic requires the Windows backend team to mount `/api/v1/support/*` routes in `htt-flutter` (`PENDING_CANONICAL_BACKEND`) and configure Cognito role claims (`SUPPORT_OPS_ADMIN`, `SUPPORT_FINANCE_ADMIN`, `SUPPORT_CARE_AGENT`, `SUPPORT_PARTNER_ADMIN`, `SUPPORT_AUDITOR`).
