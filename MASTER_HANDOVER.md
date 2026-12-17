# MASTER HANDOVER — HEALTH TRIBE MAC CONSOLIDATION & CANONICAL ADMIN MOUNT

**Date:** 2026-12-17  
**Consolidated Review Archive:** `HealthTribe_Mac_Host_Admin_Final_Checkpoint.zip`  
**Mac Consolidation Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Actual Admin Host Repository:** `/Users/nirmalapanchole/health-tribe-admin-host` (`https://github.com/health-tribe/learn-hub.git`, local branch `integrate/customer-support-admin-host`)  
**Middleware Contract Reference (READ-ONLY):** `/Users/nirmalapanchole/health-tribe-middleware-reference` (`https://github.com/health-tribe/htt-flutter.git`, branch `local-testing`)

---

## 1. Executive Summary

This handover completes the Mac-side development consolidation across three workstreams while strictly respecting every safety, ownership, and parallel-agent boundary:

1. **Flutter Customer Care Host Integration (`Health-Tribe-App-integration/`):**
   - All **17/17** `SupportEntrySurface` contracts wired via `CustomerSupportNavigator` + shared `CustomerCarePage` + Care Intelligence + `EngagementCoordinator`.
   - Closed Order History multi-order & multi-line/multi-partner selection (`OrderHistoryScreen`), General Run vs Qualified Challenge context attribution (`RunChallengePage` / `openFromRunningChallenge`), canonical `partner_id ?? seller_id` attribution (`commerce_models.dart`), and dev LAN attachment upload trust (`HostCareSignedUploader`).
   - Compiled the real integrated iOS dev build (`Runner.app`, `--no-codesign`, LAN `172.20.10.2:8765`) for connected `Admin’s iPhone`.
2. **Actual Health Tribe Web Admin Host Integration (`~/health-tribe-admin-host`):**
   - Integrated `@healthtribe/customer-support-web-admin` (`web_admin_customer_support/` without `DevPreviewHarness`) into the actual `learn-hub` admin application under `/support-admin/*` (`SupportAdminRoute` + `SupportAdmin` + `SupportAdminHostAdapter`), preserving existing styling, navigation (`TopNav` + `Admin`), and session model.
   - Hardened `src/lib/auth-session.ts`, `src/lib/api-client.ts`, `src/contexts/AuthContext.tsx`, and `SupportAdminClient` with `sessionEpoch`, host-wide single-flight `HTTP 401` refresh (`refreshAccessTokenSingleFlight`), single-retry limit, logout cancellation, and Bearer export downloads.
3. **Read-Only Canonical Middleware Reconciliation (`~/health-tribe-middleware-reference`):**
   - Audited `htt-flutter` (`local-testing` `07817b3f`): cataloged `938` AST routes across `64` routers (`MIDDLEWARE_API_REGISTRY.json`), reconciled `277` consumer/contract rows (`MIDDLEWARE_API_RECONCILIATION.csv`), and documented concrete Windows backend integration tasks (`MW-01..MW-10` in `BACKEND_CONTRACT_MISMATCHES.md` & `CANONICAL_BACKEND_DEPENDENCIES.md`).

---

## 2. Verification Highlights (Post-Final-Edit)

- **Python Backend + Hardening + Shopify (`pytest`):** `245/245 passed` (`199` customer_support + `6` hardening + `40` shopify)
- **Care Intelligence (`flutter test`):** `62/62 passed`
- **Engagement Engine (`flutter test`):** `80/80 passed`
- **Web Admin Plugin (`web_admin_customer_support`):** `9/9 passed`, `tsc` `0` errors, `vite build` clean
- **Actual `learn-hub` Web Admin Host (`~/health-tribe-admin-host`):** `11 test files, 77/77 passed`, `vite build` clean (`0` errors in new/modified files; `25` pre-existing untouched `tsc` errors)
- **Flutter Host Application (`Health-Tribe-App-integration/`):** `flutter analyze` `0` issues; `111 + 57 + 30 + 2 = 200` host Flutter tests passed + `10/10` live local HTTP E2E + iOS `Runner.app` build succeeded
- **Actual Full-Stack E2E (`qa_tools/run_actual_host_e2e.py`):** Scenarios `A–F` PASS (`8/8` Chromium Playwright checks on live `learn-hub` preview `:4175`, `0` pageErrors, `refreshPostCount=1`)
- **Unified Hardened E2E (`qa_tools/run_unified_e2e_acceptance.py`):** `28 passed`, `2 PENDING_FOUNDER_UAT`, `0 failed`, interactive QA SHA-256 `100%` unchanged
- **Physical Device UAT (`UAT-DEVICE-01`, `UAT-DEVICE-02`):** Explicitly `PENDING_FOUNDER_UAT`

---

## 3. Strict Boundaries & Parallel Worktree Preservations

- Zero pushes to GitHub, zero AWS/staging/production writes, zero live Shopify/Razorpay/notification mutations.
- Zero modifications to `~/health-tribe-middleware-reference` (`htt-flutter`), `~/health-tribe-run-optimization` (`feature/stage1a-run-optimization`), or `~/health-tribe-discover-product-wt` (`feat/discover-product-journey`).
- Preserved `1 Gold = 1,000 Silver = INR 1` (with `wallet_service_default_1000_silver_per_gold.patch` ready for `htt-flutter/services/wallet_service.py:19`), Shop API `2026-10`, maker-checker controls, partner isolation, and interactive QA files (`qa_commerce_state.json`, `qa_health_state.json`, `qa_device_uat.db`, `qa_forme_demo.json`).
