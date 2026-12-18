# GIT COMMIT & BRANCH REGISTRY

**Workspace Root:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Latest Release Candidate Tag (All 3 Canonical Repos):** `rc/unified-social-consolidation-20261218`  
**Prior Gulp Security RC Tag:** `rc/gulp-security-uat-closure-20261218`  
**Remote Pushes:** **None** (zero unauthorized pushes performed)

---

| Repository | Branch | Pre-Gulp (`backup/pre-gulp-integration-20261218`) | Accepted Gulp Baseline (`rc/gulp-hydration-20261218`) | Gulp Security Closure (`rc/gulp-security-uat-closure-20261218`) | Unified Social + Trek + Buddy HEAD (`rc/unified-social-consolidation-20261218`) |
|---|---|---|---|---|---|
| `canonical_repositories/backend` | `integrate/canonical-full-stack-closure` | `0b60d24` | `20dc606` | `6fa79e0` | **`8ec6a8b`** |
| `canonical_repositories/app` | `fix/p0-ai-quality-regression` | `9e46930` | `fb24e34` | `6435a47` | **`fd84ceb`** |
| `canonical_repositories/admin` | `integrate/stage5-final-admin` | `4644516` | `9effac2` | `a0397e4` | **`73a0a39`** (social `8f0afde` + Trek unwrap fix) |

## Included Source Patches (`patches/`)

- Backend: `backend_gulp_security_closure.patch`, `backend_gulp_cumulative.patch`, and unified consolidation diffs (`8ec6a8b`)
- Flutter App: `app_gulp_security_closure.patch`, `app_gulp_cumulative.patch`, and unified consolidation diffs (`fd84ceb`)
- Web Admin: `admin_gulp_security_closure.patch`, `admin_gulp_cumulative.patch`, and unified consolidation diffs (`73a0a39`)

## Database Schema Migrations Included (`migrations/`)

1. `20261218_01_gulp_hydration_closure.sql` (+ `_down.sql`) — Base Gulp profiles, water logs, reward campaigns, task qualifications, and settlement ledger linkage.
2. `20261218_02_gulp_security_hardening.sql` (+ `_down.sql`) — Security hardening columns (`clinician_limit_*`, `widget_verified_device_id`, `widget_evidence_meta`, `is_simulated`, `simulated_at`, `last_revalidated_at`).
3. `20261218_03_buddy_ping_poke_closure.sql` (+ `_down.sql`) — Canonical Buddy, Ping activity invitations, Poke consent-gated nudges, safety blocks/reports, and Stage 3 Maker-Checker policies (`buddy_ping_poke_v1`).
4. `20261218_03_trek_full_stack.sql` (+ `_down.sql`) — Canonical Trek catalog, GPS sessions, trail pins, buddy photo tags, and community submissions.
5. `20261218_04_buddy_social_discovery_links.sql` (+ `_down.sql`) — Authoritative `username` / `@public_id` backfill (`113/113` rows) + `uq_profiles_username_lower`, `public.buddy_invite_links`, `public.buddy_invite_events`, and `buddy_ping_poke_v1` invite-link defaults (`rewards_enabled: false`). Verified reversible roundtrip (`_down` -> `_up` -> `MIGRATION_04_ROUNDTRIP=OK`) in isolated PG17 DB.
