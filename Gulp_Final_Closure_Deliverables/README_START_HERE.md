# HEALTH TRIBE — UNIFIED KLIK, GULP SECURITY & SOCIAL CONSOLIDATION CLOSURE

**Package:** `HealthTribe_Gulp_Final_Security_And_Native_UAT_Closure.zip`  
**Release Candidate Tag:** `rc/unified-social-consolidation-20261218` (prior Gulp Security RC: `rc/gulp-security-uat-closure-20261218`)  
**Repositories:**
- Backend: `canonical_repositories/backend` (`integrate/canonical-full-stack-closure` @ **`8ec6a8b`**, prior Gulp Security `6fa79e0`)
- Flutter App: `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ **`fd84ceb`**, prior Gulp Security `6435a47`)
- Web Admin: `canonical_repositories/admin` (`integrate/stage5-final-admin` @ **`73a0a39`**, social/funnel `8f0afde`, prior Gulp Security `a0397e4`)

---

## Executive Status Summary

| Domain | Classification | Highlights |
|---|---|---|
| **P0 Gulp Reward Settlement & Simulation Isolation** | `IMPLEMENTED_AND_VERIFIED` | Hardened `retry_failed_settlement()` with row locks & 11 preconditions; removed `_fetch_live_campaign()` DRAFT fallback; isolated `SIMULATED_ONLY` (explicit `APP_ENV` + `GULP_ENABLE_QA_SIMULATION=true` gate, live `403` when unset); removed web bypass; enforced membership tiers, active dates, single lifetime award, `1 Gold = 1,000 Silver = INR 1`, and clinician fluid limits (`6fa79e0` preserved in `8ec6a8b`). |
| **Gulp Widget Verification & Notification Consolidation** | `IMPLEMENTED_AND_VERIFIED` | Removed generic `"gulp"`/`"hydration"` identifiers; bound structured OS widget evidence (`healthtribehydrationwidget` / `HydrationWidgetProvider`) + freshness TTLs; consolidated Gulp (`650000..650999`) into `HostExternalNotificationInventory` & `Stage3RuntimeConfigAdapter`. |
| **Buddy, Ping, Poke & Trek Canonical Integration** | `IMPLEMENTED_AND_VERIFIED` | Merged Agent 3 (`buddy_ping_poke`) and Agent 2 (`trek`) cleanly into canonical repos; unified notification inventories and shared engagement coordination; removed legacy Follow fallback in `repositories/trek.py` so Trek & Ping exclusively respect accepted Buddy links (`public.buddies`). |
| **Authoritative Public User ID & Privacy-Safe Discovery** | `IMPLEMENTED_AND_VERIFIED` | Adopted `public.profiles.username` as authoritative `@public_id` (`ht_<8-hex>` backfilled across `113/113` rows, unique lowercase index `uq_profiles_username_lower`); added `GET/PUT /api/buddy/public-id`, `GET /api/buddy/lookup/{public_id}`, `GET /api/users/by-handle/{public_id}`; strict Follow vs Buddy separation; zero phone/email/Cognito/health PII exposure. |
| **Shareable Buddy Invite Links, Share Sheet & App Links** | `IMPLEMENTED_AND_VERIFIED` (Host DNS pending) | Opaque `secrets.token_urlsafe(24)` links (`https://healthtribe.co.in/invite/buddy/{opaque_token}`), SHA-256 hashed DB store, `PENDING`-only redemption (blocks self-invite `400`, expired/revoked `410`, blocked `403`, duplicate idempotency); screenshot-adapted **Invite a Buddy** bottom sheet (`WhatsApp`, `Messages`, honest `Instagram`/OS Share Sheet, `Copy link`; dead `Send in chat` hidden via `isInternalPeerChatAvailable = false`); Universal Links (`Runner.entitlements`), Android `AndroidManifest.xml`, `.well-known/apple-app-site-association`, `assetlinks.json`, and branded HTML landing page. |
| **Social Funnel Analytics & Admin Governance** | `IMPLEMENTED_AND_VERIFIED` | Stage 3 Maker-Checker `Buddy, Ping & Poke Controls` extended with invite link toggles, limits, message template, store URLs, `Buddy Invitation Funnel & Link Acquisition` metrics, and Admin link revocation; zero referral coins/XP/Silver/Gold (`rewards_enabled: false` locked). |
| **iPhone Release-Flavor Dev Build Installation** | `PENDING_FOUNDER_UAT` / `PENDING_NATIVE_VERIFICATION` | Built `Runner.app` (217.2MB, `fd84ceb`, `http://192.168.1.16:8891`) and installed in-place on `Admin’s iPhone` (`databaseSequenceNumber: 9828`, existing device data preserved). Physical sharing, Universal Links, WidgetKit & notification UAT await founder execution. |

---

## Deliverable Index

1. `README_START_HERE.md` — Unified executive summary & navigation
2. `SECURITY_REMEDIATION_REPORT.md` — Gulp P0/P1 findings & code remediations
3. `REWARD_SETTLEMENT_VERIFICATION.md` — Atomic retry settlement & negative test evidence
4. `SOCIAL_DISCOVERY_AND_USER_ID_REPORT.md` — Authoritative `@public_id`, privacy search & Follow!=Buddy boundary
5. `BUDDY_INVITATION_LINK_ARCHITECTURE.md` — Opaque invitation link lifecycle & screenshot-adapted share sheet
6. `APP_LINK_AND_DOWNLOAD_ROUTING_MATRIX.csv` — Universal Links / App Links / store / deferred recovery routing matrix
7. `SOCIAL_ACQUISITION_ANALYTICS_CONTRACT.md` — Privacy-safe acquisition funnel events (`LINK_GENERATED` -> `BUDDY_REQUEST_ACCEPTED`)
8. `PRIVACY_AND_ABUSE_PREVENTION_REPORT.md` — Anti-abuse guards, PII stripping, block enforcement & zero-coin policy lock
9. `ADMIN_DYNAMIC_CONFIGURATION_MATRIX.csv` — Unified Gulp + Social Admin -> Backend -> Flutter field mapping
10. `WIDGET_VERIFICATION_REPORT.md` — Stage 4 widget binding & OS limitation disclosure
11. `SHARED_NOTIFICATION_INTEGRATION_REPORT.md` — Shared inventory, arbitration & template routing
12. `CANONICAL_API_REGISTRY.json` & `OPENAPI_CANONICAL_FINAL.json` — Live mounted OpenAPI registry from port `8891`
13. `FINAL_REGRESSION_REPORT.md` — Full backend, PG17, Flutter, Care/Engagement, Admin, Vitest & Playwright evidence
14. `NATIVE_DEVICE_UAT_RUNBOOK.md` — Physical UAT steps for `Admin’s iPhone` (Gulp + Social/Buddy/Ping/Trek/Poke)
15. `REMAINING_GAPS_AND_OWNERSHIP.md` — Pending physical UAT, DNS/store hosting, policy approvals & limitations
16. `deployment_config/` & `website/` — `Runner.entitlements`, `Info.plist`, `AndroidManifest.xml`, `.well-known/*`, `invite_landing_sample.html`
17. `patches/` — Cumulative and per-milestone Git diffs for backend, app & admin
18. `migrations/` — Reversible PostgreSQL migrations (`20261218_01`..`20261218_04` + `_down.sql`)
19. `test_evidence/` — Sanitized raw pytest, live 2-account E2E, Flutter, Vitest & Playwright logs
20. `screenshots/` — Admin UI verification screenshots (`01`..`06`) + Stage 4 & Trek goldens
21. `GIT_COMMIT_AND_BRANCH_REGISTRY.md` — Branch, commit, tag & migration inventory
22. `PROJECT_MEMORY.md`, `HANDOVER_MANIFEST.json`, `SHA256_INVENTORY.txt` (+ external `.sha256`)
