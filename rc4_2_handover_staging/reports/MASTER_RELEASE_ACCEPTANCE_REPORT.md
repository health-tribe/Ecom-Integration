# Health Tribe — RC4.2 Integrated Release Acceptance Report

- **Release Candidate Tag (Local Only):** `rc/rc4.2-release-consolidation-20261219`
- **Final Commits on `integrate/rc4.2-release-consolidation`:**
  - `backend`: `14130ab696d3ddb96108d947c452e7e2c2bae64d`
  - `app`: `1edebe8269a68c2cdb7e6b6827b274436c337d3d`
  - `admin`: `fbbffd0a53db60695bc1d663074471847f42c3e4`
- **Baseline Frozen Tag Preserved:** `rc/rc4.1-freeze-20261219` (`Backend 5ab2b1927b811e09fba83ae7669d445ffc242688`, `Flutter 13ff06d8de12b28cbc9eb1488eb3dc43adcb7733`, `Admin fbbffd0a53db60695bc1d663074471847f42c3e4`)
- **Agent 2 Candidate Consolidated:** `Backend cd2c7373`, `Flutter cac4754b`, `Admin 85b94776`
- **Date:** 2026-12-19

## 1. Consolidated Scope Closed
1. **Agent A Findings (`F-01` .. `F-19`):** All `19/19` independent adversarial social, identity, block/mute, story reaction locking, consent reciprocity, timezone evaluation, legacy `/api/challenges-v2/buddy*`, Trek consent/buddy key, notification security, Moderation v5 DDL/RBAC/appeal/comment/buddy-triage, and DB indexing/constraint findings closed and verified against real PG17 (`test_rc4_2_social_adversarial_regression.py` + `adversarial_social_audit_part1/2.py`).
2. **FigJam Closure (`G01`..`G30`, `A01`..`A15`, `S01`..`S62`):** All closed except intentional backend deferral `G23` / `S40` (Internal peer-to-peer DM kept disabled via `isInternalPeerChatAvailable = false`), and `G22` Android App Links (`CLOSED_WITH_EXTERNAL_GATE` for Play App Signing SHA-256, CloudFront `302` bypass on `/.well-known/*`, and unused `healthtribe.app` DNS NXDOMAIN).
3. **Database Migrations (`20261219_08` .. `20261219_10`):**
   - `20261219_08_unified_oms_logistics.sql` (+ `_down.sql`): OMS H1 (`18` tables, CAS triggers, settlement guards) cleanly landed in slot `08`.
   - `20261219_09_story_reactions_closure.sql` (+ `_down.sql`): Canonical alias backfill, non-negative `CHECK >= 0` constraints on `stories`, `ap_notifications (user_id, created_at DESC)` index, and `pg_trgm` GIN indexes on `profiles`.
   - `20261219_10_moderation_v5_core.sql` (+ `_down.sql`): 12 Moderation v5 core tables, 12 seeded categories, `tribe_access_policy`, `tribe_member_moderation`, and grants.
   - `CANONICAL_POST_MANIFEST_ORDER.json`: Deterministic `30`-file post-manifest order (`orders 68..97`), cleanly replayed on fresh cloned PG17 (`healthtribe_rc4_2_fresh_mig_test`) plus `UP -> IDEMPOTENT -> GUARDED_DOWN -> UP` verified on `healthtribe_rc4_2_consolidation_test`.
4. **Android App Links (`G22`):**
   - Separated `android:autoVerify="true"` strictly onto HTTPS `healthtribe.co.in` and `www.healthtribe.co.in` in `AndroidManifest.xml`, removing plaintext `http://healthtribe.app` and isolating unresolvable `healthtribe.app`.
   - Hardened `/.well-known/assetlinks.json` (`services/buddy_ping_poke_service.py` + `routers/buddy_ping_poke.py`) to validate SHA-256 colon-hex fingerprints, support multi-key `ANDROID_SHA256_CERT_FINGERPRINTS` + `.gpstest` env config, and never publish fake placeholder certificate strings.
   - Fixed cold-start pre-auth `/invite/buddy/{token}` persistence bug in `DeepLinkService.handleUri()` (`deep_link_service.dart`) so unauthenticated invite tokens persist before Navigator mounting.

## 2. Independent Verification Results (Post-Final Edit)
| Suite / Check | Result | Notes |
|---|---|---|
| Backend Full `pytest` (`tests`, `auth_isolated/tests`) | **929 passed, 13 failed, 35 skipped, 0 errors, 21 subtests passed** | 0 regressions; all 13 failures classified in `matrices/BACKEND_AND_FLUTTER_FAILURE_RECONCILIATION.csv` (9 legacy OTP/Chia/Cognito auth, 2 live-HTTP scripts, 2 pre-existing schema fixtures). All 47 Commerce Phase1/Integration tests passed. |
| Backend Targeted Adversarial & Moderation (`test_rc4_2_social_adversarial_regression.py`, `test_social_closure_*`, `test_discovery_phase4_phase5_e2e.py`, `test_moderation_*.py`, `test_social_*`) | **292+10 = 100% passed (0 failed)** | Re-verified alias-owner story asset access, concurrent clap locking, fail-closed 503 without `story_reactions`, Moderation v5, and App Links. |
| OMS H1 Standalone (`uniware_shiprocket/commerce_integrations/tests`) | **132 passed, 0 failed** | Verified alongside `shopify/run_regression.py` (**364 passed**) and `customer_support/run_support_regression.py` (**200 passed**). |
| Web Admin (`tsc --noEmit`, `vitest`, `vite build`) | **0 TS errors, 18 files / 107 passed, Vite PWA build 12.68s** | Clean production bundle generated (167 precache entries). |
| Flutter Static & Unit/Widget (`flutter analyze lib/ test/`, `flutter test -j 1`) | **0 analyzer issues; 978 passed, 2 skipped, 19 pre-existing failed** | Exact 0 new regressions vs RC4.1; 19 pre-existing UI/stale test failures cataloged in CSV. |
| OpenAPI & PostgreSQL Schema Snapshots | **1,147 paths / 1,393 ops / 326 PG public tables** | Exported to `contracts/openapi_rc4_2.json` and `contracts/pg17_schema_rc4_2.sql`. |

## 3. Explicit Remaining External & Device Hold Gates (`PENDING`)
1. **Live Web Well-Known & CloudFront Routing:** `https://healthtribe.co.in/.well-known/assetlinks.json` currently returns CloudFront `302 -> /index.html`; `healthtribe.app` returns `NXDOMAIN`. Ops must bypass SPA redirect for `/.well-known/*` and configure production `ANDROID_SHA256_CERT_FINGERPRINTS` from Google Play App Signing.
2. **Physical Mobile Device UAT (`DEVICE_UAT_PENDING`):** No physical Android/iOS phones attached locally (`flutter build ios --debug --no-codesign` compiles without codesign; real device App Links `adb shell pm verify-app-links`, Apple HealthKit / Health Connect, push delivery, Razorpay live UI, camera/voice/GPS remain pending device QA).
3. **CLI Reviewers (`TOOL_ABSENT`):** `opencode`, `cline`, and `codex` CLIs are absent from local shell PATH; independent self-audit performed via direct source inspection and Agent A's standalone PG17 adversarial scripts.
4. **Live External Integrations (`EXTERNAL_INTEGRATION_PENDING`):** AWS Cognito SMS OTP, live Gemini/Vertex key, live Razorpay capture, live Shopify `earthed-soul` external flag (`HT_RUN_EXTERNAL_STORE_ACCEPTANCE=1`), and OMS H2–H4 runtime routers (awaiting explicit host-landing approval after H1 migration `08`).
