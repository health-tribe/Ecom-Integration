# ADMIN SESSION ISOLATION & SECURITY CLOSURE REPORT

**Date:** 2026-12-17  
**Actual Host Repository:** `/Users/nirmalapanchole/health-tribe-admin-host` (`https://github.com/health-tribe/learn-hub.git`, branch `integrate/customer-support-admin-host`)  
**Plugin Source Package:** `/Users/nirmalapanchole/health-tribe-integrations/web_admin_customer_support` (identically synced into `packages/customer-support-web-admin/src/` without `DevPreviewHarness`)

---

## 1. Independent Finding Addressed

Previously, `SupportAdminClient` compared only an in-memory `actor` snapshot held on its injected `adapter` instance alongside a legacy `sessionEpoch` bumped identically on both normal refresh and login/logout, while host `api.downloadBlob()` lacked request-epoch checking, `stream()` lacked mid-stream identity abort, `VITE_SUPPORT_API_BASE_URL` lacked an environment origin allowlist, and `AuthContext` lacked cross-tab `storage` invalidation.

---

## 2. Host-Owned Session Lifecycle Implemented

| Concern | Implementation (`learn-hub` + Synced Plugin) |
|---|---|
| **Auth Generation vs Token Rotation** (`src/lib/auth-session.ts`) | Separated **`authGeneration`** (bumped on logout, new account login, authorization-scope change via `setSessionScopeKey`, or cross-tab `StorageEvent` revocation/change) from **`tokenGeneration`** (bumped on `rotateAuthSessionTokens` during normal same-session refresh). |
| **Legitimate Concurrent Requests Preserved** (`src/lib/api-client.ts`, `supportAdminClient.ts`) | Normal same-session token rotation preserves `authGeneration`; concurrent requests share a single `POST /api/auth/refresh` flight, and delayed `401` arrivals in the same `authGeneration` reuse the newly rotated credential directly (`latestToken !== failedToken`) without a redundant refresh call. |
| **In-Flight AbortController Cancellation** (`auth-session.ts`, `api-client.ts`, `supportAdminClient.ts`) | Host `request()`, `downloadBlob()`, `stream()`, and `SupportAdminClient.fetchWithSingleFlightAuth()` / `downloadExportBlob()` register per-request `AbortController`s and `client.destroy()`. Any logout, account switch, or scope change aborts in-flight requests, `stream()` readers stop delivering `onChunk` callbacks immediately, and `downloadBlob` / `downloadExportBlob` reject before returning blobs. |
| **Stale 401 & Unauthorized Isolation** (`supportAdminClient.ts`, `support-admin-adapter.ts`, `SupportAdmin.tsx`) | Every request binds `(actorFingerprint, authGeneration, scopeKey)`. A delayed `401` from a prior session throws `IDENTITY_CHANGED`, **never** triggers `refreshAccessToken` under the newly logged-in account, and **never** calls `onUnauthorized()` / `signOut()` when `ctx.authGeneration !== getAuthGeneration()`. |
| **Safe Mutation Retry Policy** (`supportAdminClient.ts`, `api-client.ts`) | Auto-retry on `401` is strictly capped at `1` and allowed only for safe reads (`GET`/`HEAD`/`OPTIONS`), read-only `/admin/tickets/search` (`/search`, `/preview`), or payloads carrying explicit idempotency/OCC markers (`idempotency_key`, `Idempotency-Key`, `expected_row_version`, `expected_payload_hash`). Unguarded mutating `POST`/`PATCH`/`DELETE` requests fail with `MUTATION_RETRY_BLOCKED` on `401`. |
| **React Component State & Cache Partitioning** (`AuthContext.tsx`, `SupportAdmin.tsx`, `CustomerSupportAdminPlugin.tsx`) | `AuthContext` clears `queryClient?.clear()` on logout or `setSessionScopeKey()` changes. `SupportAdmin.tsx` keys `<CustomerSupportAdminPlugin key={adapter.sessionKey} />` and `CustomerSupportAdminPlugin` keys `<SupportSectionErrorBoundary key={actorScopeKey} />` + resets UI filters/selection while calling `client.destroy()` on adapter unmount/replacement. |
| **Cross-Tab Browser Sync** (`auth-session.ts`, `AuthContext.tsx`) | `subscribeAuthSessionChange` attaches a `window` `storage` listener so cross-tab logout or token replacement immediately clears/revalidates host session state and aborts pending requests. |
| **`VITE_SUPPORT_API_BASE_URL` Origin Allowlist** (`support-admin-adapter.ts`) | `resolveSupportApiBaseUrl()` rejects unapproved external origins (`UNAPPROVED_SUPPORT_API_ORIGIN`), allowing only `API_BASE_URL`'s origin, `window.location.origin`, explicit HTTPS `VITE_APPROVED_SUPPORT_ORIGINS`, or dev/test loopback/RFC1918 hosts. |

---

## 3. Verification Results

- **`web_admin_customer_support` (`npm run typecheck && npm test && npm run build`):** `0` TypeScript errors, `10/10` Vitest passed (covering held old adapters across host `authGeneration` advance, delayed `401` token reuse without extra refresh, unguarded mutation `401` block, export download cancel, and React `CustomerSupportAdminPlugin` adapter replacement).
- **`~/health-tribe-admin-host` (`npm test && npm run build`):** `11` test files, `78/78` Vitest passed (`support-admin-host.test.tsx` verifies origin allowlist rejection, `downloadBlob` & `stream` cancellation, delayed same-session `401` credential reuse, full `<SupportAdmin />` account switch from `OPERATIONS_ADMIN` to `PARTNER_ADMIN`, and cross-tab `StorageEvent` logout) + Vite build clean (`167` PWA precache entries).
