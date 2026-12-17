# WEB ADMIN HOST INTEGRATION REPORT

**Date:** 2026-12-17  
**Actual Host Repository:** `https://github.com/health-tribe/learn-hub.git`  
**Local Host Path & Branch:** `/Users/nirmalapanchole/health-tribe-admin-host` -> **`integrate/customer-support-admin-host`** (branched cleanly from `local_testing` `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`)  
**Plugin Source Package:** `web_admin_customer_support/` (`@healthtribe/customer-support-web-admin`) bundled cleanly inside `~/health-tribe-admin-host/packages/customer-support-web-admin` (without `DevPreviewHarness` or QA tokens)  
**Overall Classification:** **`IMPLEMENTED_AND_VERIFIED`** (Actual `learn-hub` host integration, auth/refresh hardening, build & Vitest) + **`LOCAL_QA_VERIFIED`** (Chrome Playwright browser E2E Scenarios A–F against actual built `learn-hub` portal + isolated QA backend) + **`PENDING_CANONICAL_RUNTIME_VERIFICATION`** (against live Windows-hosted staging backend)

---

## 1. Host Architecture Identified in `learn-hub`

- **Active Admin Portal:** `src/pages/Admin.tsx` mounted at `/admin` inside `<AdminRoute><AppLayout>...</AppLayout></AdminRoute>`, using React 18.3.1, Vite 5.4.19, React Router v6.30.1, Tailwind CSS + Radix UI, TanStack React Query, and Lucide Icons (`0.462.0`).
- **Authentication & Session Layer:** `src/contexts/AuthContext.tsx`, `src/services/auth.ts`, `src/lib/auth-session.ts` (`healthtribe_access_token` / `healthtribe_refresh_token` in `localStorage`), `src/lib/api-client.ts` (`VITE_API_BASE_URL`), and `src/components/ProtectedRoute.tsx` (`ProtectedRoute`, `AdminRoute`, `ExpertRoute`, plus new `SupportAdminRoute`).
- **Build & Config Guard:** `src/lib/frontend-build-config.ts` validates staging/UAT `VITE_API_BASE_URL` cleanly (`validateFrontendBuild`) — preserved completely intact (`src/test/frontend-isolation.test.ts` continues passing).

---

## 2. Exact Integration Implemented inside `~/health-tribe-admin-host`

| File Added / Modified | Purpose |
|---|---|
| `packages/customer-support-web-admin/` | Clean source package synced from `web_admin_customer_support/src/{api,components,contracts,plugin,screens,styles,index.ts}` (`DevPreviewHarness` excluded completely); added as `"@healthtribe/customer-support-web-admin": "file:./packages/customer-support-web-admin"` in `package.json` & `package-lock.json`. |
| `src/lib/auth-session.ts` | Added `sessionEpoch`, `getSessionEpoch()`, and `bumpSessionEpoch()` incremented on every `saveAuthSession` and `clearAuthSession`. |
| `src/lib/api-client.ts` | Replaced uncoordinated `refreshAccessToken()` with exported `refreshAccessTokenSingleFlight()`, `resetRefreshCoordinator(isLoggingOut)`, and `clearLogoutGuard()`. Deduplicates concurrent `HTTP 401` refreshes on both `request()` and `stream()`, aborts retries if logout or session switch occurs mid-flight. |
| `src/services/auth.ts` | Added optional `partner_ids?: string[]` to `BackendSessionResponse`. |
| `src/contexts/AuthContext.tsx` | Exposed `roles?: string[]` and `partnerIds?: string[]`; updates `isAdmin` for `admin`/`super_admin`; triggers `resetRefreshCoordinator(true)` inside `signOut()`. |
| `src/lib/support-admin-adapter.ts` | Maps host backend roles to `SupportRole` (`mapHostUserToSupportActor`, failing closed on regular `user`/`expert`/`moderator` roles), validates `:section` (`parseSupportSection`), computes permitted sections (`getPermittedSupportSections`), and binds `SupportAdminHostAdapter` (`isDevPreviewHarness: false`, `mountBasePath: "/support-admin"`). |
| `src/components/ProtectedRoute.tsx` | Added `SupportAdminRoute`: redirects unauthenticated requests to `/auth?next=...`; renders fail-closed `403 Access denied` if actor has zero Support/Partner capabilities. |
| `src/pages/SupportAdmin.tsx` | Mounts `CustomerSupportAdminPlugin` synchronized bidirectionally with React Router `/support-admin/:section` URL parameters and host return navigation (`Admin Panel`, `Company Portal`, or `Dashboard`). |
| `src/App.tsx`, `src/components/TopNav.tsx`, `src/pages/Admin.tsx` | Mounted `/support-admin` & `/support-admin/:section`, added capability-gated `Support` link in `TopNav` (desktop + mobile drawer) and `Customer Support & Partner Ops` header button in `Admin.tsx`. |
| `src/test/support-admin-host.test.tsx` | Automated Vitest verification for role mapping, unauth redirect, plain-user deny, single-flight concurrent `401` refresh, failed refresh clearing, logout invalidation, and `/support-admin/finance` routing. |

---

## 3. Hardening in `web_admin_customer_support/`

- `src/api/supportAdminClient.ts`: Added client-side single-flight refresh lock keyed by `actorFingerprint + failedToken`, mid-flight logout/account/role/partner switch guard (`IDENTITY_CHANGED`), max `1` retry on `401`, and `downloadExportBlob(exportId)` replacing raw unguarded download fetch in `DownloadsConsoleScreen.tsx`.
- `src/plugin/CustomerSupportAdminPlugin.tsx`: Added `onSectionChange` callback & `initialSection` synchronization for host router integration.

---

## 4. Verification Summary

- `~/health-tribe-integrations/web_admin_customer_support`: `tsc --noEmit` `0` errors, `vitest run` **`9/9` passed**, `vite build` clean.
- `~/health-tribe-admin-host` (`learn-hub`): `vitest run` **`11/11` test files (`77/77` tests) passed**, `vite build` clean (`dist/` + PWA precache 167 entries), `0` TS errors across all integration/modified files (`25` pre-existing `tsc` errors exist in unrelated untouched `learn-hub` files).
- **Actual Host Browser E2E (`qa_tools/run_actual_host_e2e.py`):** Headless Chromium Playwright verified unauth redirect, user `403` deny, live expired JWT `401` single-flight refresh (`refreshPostCount === 1`), Dashboard, Tickets (`FORME` attribution + reply + resolve), Callbacks, Maker-Checker Finance, Config/Reports/Downloads, and `partner-forme` scoped Partner Portal on the actual built `learn-hub` application (`Handover/HealthTribe_Actual_Host_E2E_Evidence/screenshots/`).
