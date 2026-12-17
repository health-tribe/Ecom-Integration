# HEALTH TRIBE — STAGE 1 UNIFIED FLUTTER & WEB ADMIN CONSOLIDATION
## MASTER HANDOVER

**Date:** 2026-12-17  
**Consolidation Scope:** Sequential semantic consolidation of Customer Care (Agent 1), Run/GPS Stage 1A (Agent 2), KliK/YAP & Shared ML Stage 1B (Agent 3), Immediate Widget/Notification/Session-Security & TimeState Repairs (Agent 4 findings), and Actual Web Admin Host (`learn-hub`) integration onto canonical integration branches — leaving `canonical_repositories/backend` (`htt-flutter`) strictly read-only.

---

## 1. Authoritative Final Checkpoints (Corrected Index)

> **Correction Notice:** Earlier archive indexes (`00_MASTER_BUNDLE_INDEX.md` and `CANONICAL_WORKSPACE_REGISTRY.md` prior to this Stage 1 handover) referenced superseded Run/KliK commits `7276cfd` and `4e08124`. The actual source checkpoints reconciled into Stage 1 are **`2f882702b08e9487b7b6ca789848b435992a2cc8`** (Run Stage 1A) and **`1d08992db2815880bd83a426647a0a2cbfea9536`** (KliK/YAP Stage 1B).

| Repository / Role | Branch | Base Commit | Final Stage 1 Commit | Status |
|---|---|---|---|---|
| **Canonical Flutter App** (`canonical_repositories/app`) | `integrate/healthtribe-unified-stage1` (branched from `aws-production-migration`) | `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb` | `874f2e8` (Checkpoints A `39b7f98` -> B `587761d` -> C `9a06792` -> D `3be9e87` -> E `8762554` -> iOS extension fix `a8ec92d` -> CocoaPods/Xcode lock `874f2e8`) | Consolidated, Analyzed (`0` lib issues), Tested (`195/195` across 26 suites), Signed Dev `.app` Built |
| **Canonical Web Admin** (`canonical_repositories/admin`) | `integrate/healthtribe-admin-stage1` (branched from `local_testing`) | `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` | `6e75ea3` (Checkpoints `4da7ad1` + `6e75ea3`, cherry-picked from `~/health-tribe-admin-host` `a2e3f8d` + `38dd05b`) | Consolidated, Tested (`78/78` across `11` host test files + `10/10` plugin tests), Vite Built (`dist/`) |
| **Canonical Backend** (`canonical_repositories/backend`) | `local-testing` *(READ-ONLY)* | `e0ccb6138f527ae1b7205e16407254b52532fd8e` | `e0ccb6138f527ae1b7205e16407254b52532fd8e` | Untouched (`0` local edits); Windows team owns active Shopify & Postgres wiring |
| **Source: Main Mac Integrations** (`~/health-tribe-integrations`) | `main` | — | `adb67cfb24e495ab1632704712bc6be25b5a3dfb` | Preserved; Customer Care (`17` entrypoints), Discovery, Engagement, Support plugin & Python QA backend merged |
| **Source: Run Optimization Stage 1A** (`~/health-tribe-run-optimization`) | `feature/stage1a-run-optimization` | — | `2f882702b08e9487b7b6ca789848b435992a2cc8` | Reconciled cleanly with canonical OSM map (`RunGeographicMap`) |
| **Source: KliK/YAP Optimization Stage 1B** (`~/health-tribe-klik-optimization`) | `feature/stage1b-klik-ai-optimization` | — | `1d08992db2815880bd83a426647a0a2cbfea9536` | Reconciled + all 7 review findings closed + YAP branding |
| **Source: Actual Web Admin Host** (`~/health-tribe-admin-host`) | `integrate/customer-support-admin-host` | `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` | `38dd05bf102b235f3440abf07684e7a37d9da749` | Preserved & cherry-picked into `canonical_repositories/admin` |
| **Preserved Partner Demo** (`~/health-tribe-partner-demo`) | `demo/partner-iphone-ready` | — | `9971e4e` | Isolated & preserved; zero demo shortcuts or synthetic bypasses promoted into `canonical_repositories/app` |

---

## 2. Executive Summary of What Stage 1 Delivered

1. **Checkpoint A (`39b7f98`) — Customer Care, Discover & Engagement:** Reconciled all 17 contextual Customer Care entry points, authoritative order/product/payment/challenge/brand/partner attribution, multi-order selection, P0 safety priority consistency, Care Intelligence package (`62/62`), Engagement Engine (`80/80`) with complaint-based suppression, and gitignored-endpoint template `lib/core/constants/api_endpoints.example.dart` + `scripts/setup_dev_endpoints.sh`, while preserving canonical cart idempotency, OTP timeout/redaction, and OSM map upgrades from `ecca6fa`.
2. **Checkpoint B (`587761d`) — Run / GPS Stage 1A:** Reconciled Run as KliK inner tab 0, GPS filtering, >20k point recovery & RDP display cache (`simplifyOffsetsRdp` + `renderedVertexCount`), EXIF-stripped PNG selfie uploads, OSM `RunGeographicMap` (`RunRoutePreview`/`LiveRunMap`), and wired `HealthSyncService.configureGpsRunWindowLoader(...)` in `AuthController` (kept official running rewards disabled).
3. **Checkpoint C (`9a06792`) — KliK / YAP Stage 1B, Shared ML & 7 Review Findings Closed:** Merged KliK/YAP engines (`SavedMealsService`, `KlikUserPreferencesService`, `MealPatternEngine`, `NutritionTrendEngine`, `MealPlanningEngine`), minimal **YAP** branding + **`KliK it. YAP it. Track it.`**, server-proxied FocusSwitch (`/api/pattern-break/ai/chat`, zero Gemini keys), AND fixed all 7 review findings:
   - Finding 1: Active authenticated ownership enforcement (`KlikSessionGuard.resolveAuthorizedAccountId`) across saved meals, preferences, pattern suppression, and meal plans.
   - Finding 2: Message-scoped `mealPlan` / `mealPlanRef` binding (`plan_id`, `version`) for historical CTAs in `VoiceLoggingSheet`.
   - Finding 3: Per-account serialized mutation lock + version/cancellation checks in `MealPlanningEngine`, plus fixing `cancelPlan`'s destructive `LocalCacheStore.deleteByPrefix` bug.
   - Finding 4: Stable `submissionId` idempotent meal persistence via `NutritionService.saveMealBatch` in `VoiceLoggingSheet` (eliminating uncoordinated dual local+network writes).
   - Finding 5: Intra-session `_refreshEpoch` in `KlikInsightPage`, `KlikSessionGuard` in `SearchMealsPage` and `NutritionService.getDiary`/`getSummary`.
   - Finding 6: Explicit single-day `HealthDailySummary` vs multi-day nutrition trend disclosure in `NutritionTrendEngine`.
   - Finding 7: `SharedMlHub.identifyFoodTextLanguage` + `SharedMlHub.inspectPackagedFoodImage` callers in `VoiceLoggingSheet`, plus migrating `BurnItScreen` off raw `speech_to_text` onto `AppSpeechService.instance`.
4. **Checkpoint D (`3be9e87`) — Immediate Widget Repairs:** Repaired `NutritionWidgetView.swift` to read `entry.state` (`NutritionWidgetState`) and added `.systemMedium`; stripped hardcoded `"3/15 km"`, `"Unlock Rs 500"`, and `local_run_your_way` from `ChallengeStreakWidget.swift` + added midnight rollover & URL-encoded `challengeId`; added `isRunning` tracking in `step_challenge_widget.dart`; repaired `NutritionWidgetProvider.kt` to consume `nutrition_widget_snapshot_v1`; removed `'current_user'` unauthenticated widget write fallback; added 20-file LRU eviction for `widget_assets/`; set `android:exported="false"` on widget receivers in `AndroidManifest.xml`; removed dead `StepChallengeWidgetProvider.kt` and `step_widget_store.dart`.
5. **Checkpoint E (`8762554`) — Notification, Routing Security & TimeState:** Added `AuthSessionCleanupCoordinator`, `NavigationIntentResolver`, and `TimeStateService`; fixed cold-start `accountId==null` pending action restoration, unauthenticated `skip_reminder`, cross-coordinator duplicate challenge navigation, web universal-link first-segment allowlist & dot-traversal blocking; account-scoped `NotificationService._cache` and `health_sync_connected_<uid>`; added `ReminderPreferencesService.clearCache()` and `MealReminderService.clearMemoryCache()`; fixed `NutritionLocalStore.saveDiary` snacks reminder cancellation; capped iOS pending notifications (`24 + 28 = 52 < 56`).
6. **Checkpoint F (`6e75ea3`) — Actual Web Admin Consolidation:** Cherry-picked `a2e3f8d` + `38dd05b` cleanly onto `canonical_repositories/admin` branch `integrate/healthtribe-admin-stage1`, verified `11` host test files (`78/78` tests), `10/10` plugin tests, `vite build`, and zero new TypeScript errors.
7. **Checkpoint G (`a8ec92d` / `874f2e8`) — Unified Build & Regression Closure:** Fixed `OneSignalNotificationServiceExtension/NotificationService.swift` Swift optional unwrap for Xcode device compilation (`a8ec92d`), locked CocoaPods MLKit & OneSignal Xcode project wiring (`874f2e8`), verified consolidated Flutter (`195/195` across 26 suites), Python (`207/207`), Engagement (`80/80`), Care Intelligence (`62/62`), Web Admin Host (`78/78`), and Support Plugin (`10/10`) suites, preserved interactive QA state SHA-256 checksums, and built signed dev iOS `.app` (`CODESIGN_STRICT_OK`) for Mac LAN `192.168.1.16:8765` (without overwriting the founder's device build).

---

## 3. Classification Summary & Production Gates

- **`IMPLEMENTED_AND_VERIFIED`:** Flutter Stage 1 consolidated code (`874f2e8`), Web Admin host integration (`6e75ea3`), `web_admin_customer_support` plugin (`10/10`), Care Intelligence (`62/62`), Engagement (`80/80`), isolated Python QA server (`207/207`), signed iOS `.app` build (`CODESIGN_STRICT_OK`).
- **`PENDING_CANONICAL_BACKEND`:** Mounting `customer_support/` (189 ops, 52 tables), `connector/` Shopify package, Wallet `1000:1` default fix (`wallet_service.py`), push unregister/reassignment (`ap_push_tokens`), notification table unification (`ap_notifications` + `notifications`), long-run chunked GPS upload (>20k points), KliK saved meals/prefs/plans backend sync, and `GET /api/config/widgets` / engagement remote config.
- **`PENDING_ADMIN_CONFIGURATION`:** Remote UI controls for engagement rules, KliK prompt governance, meal windows, widget `widget_style` JSON editor, and campaign/notification approval workflows (Stage 2/Stage 3 — see `ADMIN_CONFIGURATION_REMEDIATION_MATRIX.csv`).
- **`PENDING_PHYSICAL_DEVICE_UAT`:** Physical iPhone E2E walkthrough on `integrate/healthtribe-unified-stage1` (requires explicit founder approval before replacing currently installed app).
- **`PENDING_FOUNDER_APPROVAL`:** Stage 3 Live Activities (`ActivityKit` / Android ongoing notification), hourly/time-window widget background strategy, dynamic engagement rollout (`_masterEnabled` remains `false`), and official running rewards activation (`is_reward_enabled` remains disabled).
