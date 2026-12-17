# ADMIN HOST AUTHENTICATION & TOKEN REFRESH REPORT

**Host Repository:** `https://github.com/health-tribe/learn-hub.git` (`~/health-tribe-admin-host`)  
**Integration Branch:** `integrate/customer-support-admin-host`  
**Auth Mechanism:** Health Tribe Host Session (`healthtribe_access_token` / `healthtribe_refresh_token` in `src/lib/auth-session.ts` + `AuthProvider` in `src/contexts/AuthContext.tsx` backed by `GET /api/auth/session`, `POST /api/auth/refresh`, `POST /api/auth/logout`)

---

## 1. End-to-End Authentication & Session Hardening Implemented

1. **Protected Route Enforcement (`src/components/ProtectedRoute.tsx` -> `SupportAdminRoute`):**
   - Unauthenticated direct URL visits or browser refreshes on `/support-admin` or `/support-admin/:section` check `AuthProvider` (`loading`, `user`, `session?.access_token`) and immediately redirect to `/auth?next=<encoded_path>`.
   - Authenticated users without an authoritative Support or Partner role (`user`, `expert`, `moderator` alone) are blocked with an explicit fail-closed `Access denied` (`role="alert"`) screen before `CustomerSupportAdminPlugin` or any Support API calls execute.

2. **Authoritative Role & Partner Mapping (`src/lib/support-admin-adapter.ts`):**
   - `mapHostUserToSupportActor` maps backend `roles` (`super_admin`, `finance_admin`, `operations_admin`, `support_supervisor`, `compliance_officer`, `technical_admin`, `customer_care`, `admin`, `partner_admin`, `partner_agent`) with deterministic precedence (`admin` maps conservatively to `OPERATIONS_ADMIN` so it cannot silently self-approve `FINANCE_APPROVE` payouts).
   - Partner users (`partner_admin`, `partner_agent`) resolve `principalType: 'PARTNER'` and receive only session/profile-issued `partnerIds`.

3. **Single-Flight Concurrent HTTP 401 Refresh (`src/lib/api-client.ts` & `packages/customer-support-web-admin/src/api/supportAdminClient.ts`):**
   - `refreshAccessTokenSingleFlight()` deduplicates concurrent `POST /api/auth/refresh` requests across the entire Admin host so simultaneous `HTTP 401` responses trigger **at most one** refresh request (`refreshPostCount === 1` verified in Vitest & Chromium Playwright E2E).
   - `SupportAdminClient.singleFlightRefresh()` also deduplicates concurrent Support API `401` retries per `actorFingerprint + token` before invoking `adapter.refreshAccessToken()`.
   - Binary export downloads (`DownloadsConsoleScreen` -> `SupportAdminClient.downloadExportBlob`) now route through `fetchWithSingleFlightAuth` rather than unguarded raw `fetch`.

4. **Maximum One Retry & Mutation Safety:**
   - Eligible requests retry **at most once** when an expired token returns `HTTP 401` (rejected by FastAPI `Depends(get_current_user)` prior to controller execution) and `refreshAccessToken()` yields a strictly distinct renewed token.
   - HTTP `403`, `409` (optimistic locking / stale `row_version`), `422`, and `5xx` responses are never automatically retried, preventing duplicate ticket or financial action mutations.

5. **Logout Invalidation & Cross-Identity Replay Protection:**
   - `signOut()` invokes `resetRefreshCoordinator(true)` which increments `sessionEpoch` (`src/lib/auth-session.ts`) and aborts/ignores any in-flight refresh promise before calling `/api/auth/logout` and clearing local storage and React Query cache.
   - Both `api-client.ts` and `SupportAdminClient` capture the initial session epoch and `actorFingerprint(actor)` (`id | role | principalType | partnerIds | teamScopes`) prior to network I/O; if logout or an account/role/partner switch occurs mid-request or mid-refresh, retries and late responses abort cleanly (`IDENTITY_CHANGED` / `401`) without replaying under another identity.

6. **Production Hygiene:**
   - `createHostSupportAdminAdapter` binds `isDevPreviewHarness: false` and excludes `DevPreviewHarness` from `~/health-tribe-admin-host/packages/customer-support-web-admin`.
   - Zero hardcoded Admin tokens or QA personas exist in `learn-hub` source or build outputs; QA browser E2E uses an explicitly isolated temporary server (`qa_tools/run_actual_host_e2e.py`).
