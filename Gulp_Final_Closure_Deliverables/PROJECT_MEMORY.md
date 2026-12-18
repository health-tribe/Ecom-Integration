# PROJECT MEMORY — HEALTH TRIBE UNIFIED KLIK, GULP SECURITY & SOCIAL CONSOLIDATION

**Updated:** 2026-12-18T13:30+05:30  
**Repositories & Release Candidate (`rc/unified-social-consolidation-20261218`):**
- Canonical Backend (`canonical_repositories/backend`, branch `integrate/canonical-full-stack-closure`): **`8ec6a8b`** (Gulp Security `6fa79e0`, accepted Gulp `20dc606`, pre-Gulp `0b60d24`).
- Canonical Flutter App (`canonical_repositories/app`, branch `fix/p0-ai-quality-regression`): **`fd84ceb`** (Gulp Security `6435a47`, accepted Gulp `fb24e34`, pre-Gulp `9e46930`); release-flavor dev build (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`, `217.2MB`) installed in-place on `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, `com.healthtribe.app`, `databaseSequenceNumber: 9828`, preserving existing device data).
- Canonical Web Admin (`canonical_repositories/admin`, branch `integrate/stage5-final-admin`): **`73a0a39`** (social consolidation `8f0afde` + `trekAdminService` response unwrap fix, Gulp Security `a0397e4`, accepted Gulp `9effac2`, pre-Gulp `4644516`), Vite running at `http://127.0.0.1:4176/` (`VITE_API_BASE_URL=http://127.0.0.1:8891`).
- Live Canonical Backend: `0.0.0.0:8891` (`http://192.168.1.16:8891`) on PG17 `healthtribe_canonical_final_test` with `ENABLE_TEST_LOGIN=true`, `TEST_PHONE_NUMBERS="*"`, `TEST_OTP="123456"`, and `GULP_ENABLE_QA_SIMULATION` **unset** (live simulation fails closed `403`).
- Isolation Preserved: Agent 1 ports (`8765`, `4173`, `4175`) and `healthtribe_test`, sibling worktrees (`buddy-ping-poke`, `trek`), and Windows Shopify branches untouched; zero remote pushes or AWS/staging/prod writes.

## Key Consolidated Architecture State

1. **Gulp Security Closure (`6fa79e0`/`6435a47`/`a0397e4`, preserved in HEAD):**
   - `20261218_02_gulp_security_hardening.sql`: `clinician_limit_*`, `widget_verified_device_id`, `widget_evidence_meta`, `is_simulated`, `simulated_at`, `last_revalidated_at`.
   - `retry_failed_settlement()` enforces `FOR UPDATE` locks + 11 preconditions; `_fetch_live_campaign()` strictly `PUBLISHED`; QA simulation requires explicit `APP_ENV` + `GULP_ENABLE_QA_SIMULATION=true`; `web` bypass removed; `max_awards_per_user: Literal[1] = 1`; `1 Gold = 1,000 Silver = INR 1`; `rewards_payout_enabled = false` & `alerts.enabled = false` in `v1`.
   - Widget evidence removes generic `"gulp"`/`"hydration"` identifiers, binds `device_id`/`platform`/6h-24h TTLs, and surfaces `widget_reliability_note`.
   - Gulp notifications (`650000..650999`) consolidated into `HostExternalNotificationInventory`, `Stage3RuntimeConfigAdapter`, quiet hours, 20-min spacing, and allowlisted `NavigationIntentResolver` CTAs.
2. **Buddy, Ping, Poke, Trek & Social Discovery/Invite Consolidation (`8ec6a8b`/`fd84ceb`/`73a0a39`):**
   - Merged Agent 3 (`feature/buddy-ping-poke`) and Agent 2 (`feature/trek-full-stack`) cleanly; `repositories/trek.py` Follow fallback removed so Trek & Ping strictly honor `public.buddies` (`status = 'ACCEPTED'`); Poke remains consent-gated behind mutual habit sharing.
   - `20261218_04_buddy_social_discovery_links.sql`: Backfilled authoritative `@public_id` (`public.profiles.username`, `ht_<8-hex>` across `113/113` rows, `uq_profiles_username_lower`), created `public.buddy_invite_links` (`token_hash` SHA-256 unique, opaque `secrets.token_urlsafe(24)` tokens, zero PII in URLs) and `public.buddy_invite_events` (`LINK_GENERATED`, `LINK_OPENED`, `DOWNLOAD_CTA_CLICKED`, `SIGNUP_ATTRIBUTED`, `BUDDY_REQUEST_CREATED`, `BUDDY_REQUEST_ACCEPTED`), and locked `buddy_ping_poke_v1` `rewards_enabled: false`.
   - Privacy-safe search/lookup (`GET /api/buddy/search`, `GET /api/buddy/lookup/{public_id}`, `GET /api/users/by-handle/{public_id}`) strips PII, respects blocks/hidden/deactivated/rate limits, and strictly separates `Follow` (`is_following`) from `Buddy` (`relationship_status`).
   - Invite link lifecycle (`POST /api/buddy/invites/link`, `GET /api/buddy/invites/resolve/{token}`, `POST /api/buddy/invites/{token}/redeem`, revoke endpoints, branded HTML `GET /invite/buddy/{token}`, `.well-known/apple-app-site-association`, `.well-known/assetlinks.json`): opening/redeeming creates a `PENDING` Buddy request only (never auto-accepts; blocks self-redeem `400`, revoked/expired `410`, blocked `403`, duplicate idempotency).
   - Screenshot-adapted `InviteBuddyShareSheet` in Flutter (`WhatsApp`, `Messages`, honest `Instagram`/OS Share Sheet, `Copy link`; `isInternalPeerChatAvailable = false` hides dead `Send in chat`); `clearForAccountTeardown()` clears pending invite tokens on logout/switch.
   - Admin `Stage3BuddyPingPokePanel` exposes invite policy controls, `Buddy Invitation Funnel & Link Acquisition` metrics, Admin link revocation, and `Rewards Locked OFF` enforcement.

## Verified Post-Consolidation Checks

- Backend PG17 Unified Regression (11 suites): **`49/49` passed** (`17.57s`)
- Backend Cognito OTP Behavior (`LOCAL_AUTH_ENABLED=false`): **`10/10` + 3 subtests passed** (`0.36s`)
- Migrations `20261218_02` & `20261218_04` isolated `_down -> _up`: **clean exit `0`**
- Live FastAPI Two-Account Social E2E (`192.168.1.16:8891`) + cleanup: **passed** (`remaining_qa_invites: 0`)
- Flutter Analyze (10 social/invite/profile/trek targets): **`No issues found!`** (`3.2s`)
- Flutter App Unified Regression (19 suites `-j 1 FLAVOR=dev`): **`139/139` passed**
- Flutter Packages: **`80/80` (`healthtribe_engagement`), `62/62` (`healthtribe_care_intelligence`)**
- Web Admin: **`tsc --noEmit` exit `0`, Vitest `15 files / 87 tests` passed, Vite build `✓ built in 8.60s`**
- Playwright Live Admin Browser UAT (`Buddy, Ping & Poke` Funnel + `Trek Ops`): **`hasBuddyFunnel: true`, `hasTrekContent: true`, `0` pageErrors, `0` HTTP 5xx**
- Pending Physical / Live Gates: `Admin’s iPhone` physical UAT (`fd84ceb` installed in-place), `https://healthtribe.co.in` production DNS/AASA/AssetLinks/landing activation, verified store URLs & deferred deep-link manual code fallback, live Gemini/MSG91/Shopify providers, and standing Requirement F KliK mascot backlog item.
