# GULP EXISTING IMPLEMENTATION AUDIT & REUSE MATRIX

**Date:** 2026-12-18  
**Scope:** Canonical Flutter (`canonical_repositories/app`), FastAPI Backend (`canonical_repositories/backend`), and Web Admin (`canonical_repositories/admin`).  
**Figma References:** `G4mbhkDGnL0x50vlNR5MmI` (`12557:10953` Gulp Hydration Journey, `12557:11831` Admin Gulp Reward Config, `12524:7861` KliK Circular Nav).

## Reuse vs New Implementation Matrix

| Domain / Subsystem | Existing Canonical Primitive Found | Action Taken | Authoritative Location / Symbol |
| :--- | :--- | :--- | :--- |
| Hydration State & Widget Logging | `HydrationTrackingService`, `DailyHydrationState` (`getTodayState`, `logExplicitIntake`, `undoLastIntake`) | **REUSED_AND_EXTENDED** — preserved existing local methods & callers while adding `/api/hydration/*` sync, offline queue, Health water import, and widget verification | `canonical_repositories/app/lib/core/services/stage4/hydration_tracking_service.dart` |
| Shared App Group / Widget State | `WidgetSharedStateV3` / `WidgetSharedSnapshotV3`, `Stage4RuntimeBindingCoordinator`, `AdvancedWidgetOrchestrator` | **REUSED** — zero duplicate shared storage introduced; `hydration` family payload published to App Group & Android `SharedPreferences` | `canonical_repositories/app/lib/core/services/stage4/` |
| Native Home Screen Widgets | `HealthTribeHydrationWidget` (iOS SwiftUI WidgetKit) & `HydrationWidgetProvider` (Android Kotlin Glance/RemoteViews) | **REUSED_AND_UPDATED** — wired Gulp water metrics, `+250 mL` quick log deep link, and `Open Gulp` CTA | `ios/NutritionWidgetExtension/HealthTribeAdvancedWidgets.swift`, `android/.../Stage4AdvancedWidgetProviders.kt` |
| Deep Links & Intent Coordination | `NavigationIntentResolver`, `WidgetNavigationCoordinator`, `NotificationActionCoordinator`, `DeepLinkService` | **REUSED_AND_EXTENDED** — registered `gulp` intent, `hydration`/`water`/`gulp` hosts, and `gulp_hydration` notification action | `canonical_repositories/app/lib/core/services/` |
| Notifications & Scheduling | `flutter_local_notifications`, `HostExternalNotificationInventory`, `NotificationPermissionService` | **REUSED** — allocated disjoint notification ID block `[650000..650999]`; honored OS permission, quiet hours (`22..06`), Admin caps | `lib/features/hydration/services/gulp_reminder_scheduler.dart`, `host_external_notification_inventory.dart` |
| Account Logout & Switch Teardown | `AuthSessionCleanupCoordinator` | **REUSED_AND_EXTENDED** — hooked `GulpReminderScheduler.instance.cancelAll` & `HydrationTrackingService.instance.clearForAccountTeardown` | `lib/core/services/auth_session_cleanup_coordinator.dart` |
| Entry Points (KliK, Fitness, Health, Previews) | `KlikInsightPage` (`_showGulpHydrationSheet`), `KlikFitnessCombinedScreen`, `HealthDashboardScreen`, `Stage4WidgetAndLiveActivityPreviews` | **REUSED_AND_EXTENDED** — routed all entry points through `GulpNavigator.openEntry` | `canonical_repositories/app/lib/features/health_vitals/presentation/screens/` |
| Health Activity & UCGE Qualification | `user_vitals` (`water_intake`), `reconcile_user_vital_challenges` (`services/activity_adapters.py`) | **REUSED** — Gulp logs sync `water_intake` into `user_vitals` and trigger UCGE reconciliation without a parallel engine | `canonical_repositories/backend/services/gulp_hydration_service.py` |
| Wallet Ledger & Currency | `wallet_service.credit_wallet` (`user_coin_wallets`, `coin_transactions`), `1 Gold = 1,000 Silver = INR 1` | **REUSED** — integer Silver ledger accounting, idempotent reward reference IDs, zero separate wallet tables | `canonical_repositories/backend/services/wallet_service.py` |
| Admin Governance & RBAC | Stage 3 `assert_maker_checker`, `stage3_config_audit_log`, `PlatformSettings`, `ChallengesManager` | **REUSED_AND_EXTENDED** — added `Stage3GulpRewardsPanel` & `gulpAdminService` inside existing Admin tabs and RBAC model | `canonical_repositories/admin/src/components/admin/` |
| Figma Gulp UI & Mascot SVGs | GS0–GS8 frames (`12557:10953`) — no pre-existing Figma-aligned Flutter UI existed | **NEW_WITHIN_CANONICAL_APP** — exported 9 Figma SVG assets (`assets/images/gulp/`) + GS0..GS8 screens & interactive dial/bottle widgets | `canonical_repositories/app/lib/features/hydration/` |
| Gulp Persistence & 48h Engine | No dedicated persistent reminder/curtain/48h campaign tables existed | **NEW_ADDITIVE_SCHEMA** — additive PostgreSQL migration `20261218_01_gulp_hydration_closure.sql` & `/api/hydration/*` + `/api/admin/stage3/gulp/*` | `canonical_repositories/backend/migrations/sql/20261218_01_gulp_hydration_closure.sql` |

## Audit Guardrails Verified
- Legacy non-Gulp routes (`Trek`, `Ping`, `Poke`, `Buddy`) remain untouched.
- Official running rewards remain disabled (`running` kill switch untouched).
- Historical wallet balances and existing non-Gulp `coin_transactions` rows remain untouched.
- Externally imported water samples (`apple_health`, `healthkit`, `health_connect`) remain strictly read-only (`403 EXTERNAL_HEALTH_RECORD_READ_ONLY` on mutation/delete attempts) and excluded from manual totals to avoid double-counting.
