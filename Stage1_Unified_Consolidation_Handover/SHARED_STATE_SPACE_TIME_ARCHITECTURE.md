# SHARED STATE, SHARED SPACE & TIME STATE ARCHITECTURE

## 1. Domain State Ownership Matrix ("Shared State")

| Domain | Authoritative Server Owner (`htt-flutter` / Future PG) | Local Runtime Owner (Flutter) | Persistent Client Store | Logout / Account Switch Teardown |
|---|---|---|---|---|
| **Identity & Session** | AWS Cognito / `/api/auth/*` + `users` | `AuthController` + `DioClient.instance` (`sessionEpoch`) | `FlutterSecureStorage` (`TokenVault`) | `_restoreEpoch++`, `TokenVault.clear()`, `AuthSessionCleanupCoordinator` |
| **Nutrition Diary & Goals** | `routers/nutrition.py` (`/api/nutrition/*`) | `NutritionService` + `NutritionLocalStore` | SQLite `local_cache` (`nutrition_*`) | `NutritionLocalStore.clearAll()`, `NutritionService.resetSessionState()`, `KlikSessionGuard` |
| **KliK / YAP Personalization & Plans** | `PENDING_CANONICAL_BACKEND` (local-first in Stage 1) | `SavedMealsService`, `KlikUserPreferencesService`, `MealPatternEngine`, `MealPlanningEngine` | Account-scoped `local_cache` (`saved_meals:<uid>`, `klik_*:<uid>`) | `KlikUserPreferencesService.clearGuestState()`, strict `KlikSessionGuard.resolveAuthorizedAccountId` |
| **Running & GPS Telemetry** | `routers/activity.py` / `/api/runs/*` (`>20k` chunk upload pending) | `RunTracker` + `RunningSyncCoordinator` | Account-scoped Hive boxes (`RunChallengeStore`) | Single tracker lock; `setAuthState(false)`; HealthSync GPS loader cleared |
| **Steps & Vitals Health Sync** | HealthKit / Health Connect + `routers/health.py` | `HealthSyncService` + `HealthProvider` | SharedPreferences `health_sync_connected_<uid>` + Hive cache | `HealthProvider.clearCache()`, `HealthSyncService.clearAccountConnectionFlag(uid)` |
| **Challenges & UCGE** | `OfficialChallengesService` backend (UCGE PG tables) | `OfficialChallengesService` + `ChallengesCoordinator` | Account-scoped cache | `setAuthState(false)` + `clearCache()` + `ChallengeWidgetService.setAccount(null)` |
| **Wallet & Rewards** | `services/wallet_service.py` (**Pending 1000:1 fix**) + UCGE ledger | `TribeRewardsService` + `WalletProvider` | In-memory / secure cache | `TribeRewardsService.clearCache()`; 1 Gold = 1,000 Silver = INR 1 preserved |
| **Orders & Commerce** | Shopify + `routers/commerce_*.py` (`connector/` pending) | `CommerceRepository` + `CommerceController` | Cart / session state (`idempotency_key`) | `DiscoveryProvider.reset()` + Support order-ownership validation |
| **Customer Care** | `customer_support/` (`52` PG `support.*` tables, unmounted in `htt-flutter`) | `CustomerSupportNavigator` + `ApiCareRepository` | Ephemeral draft state + `CareSessionScope` | Invalidates `careIntelligenceCoordinatorProvider` & `sharedMlServiceProvider` |
| **Notification & Reminder Prefs** | `GET/PUT /api/users-v2/reminder-preferences` (sync disabled in client) | `ReminderPreferencesService` + `MealReminderService` + `ChallengeReminderService` | `SharedPreferences` (`ht_*_<uid>`) | `cancelAllLocalReminders()`, `ChallengeReminderService.cancelAll()`, memory cache clears |

---

## 2. Native Shared Storage Architecture ("Shared Space")

1. **iOS App Group Container (`group.com.healthtribe.app`):**
   - `nutrition_widget_snapshot_v1`: Schema v1 (`schemaVersion`, `accountId`, `sessionSeq`, `dataRevision`, `summaryDate`, `dataStatus`, calories/macros only — **zero photos/PII**). Consumed natively by `NutritionProvider` + `NutritionWidgetView`.
   - `challenge_streak_widget_v1`: Current active challenge summary (neutral fallback on logout/empty — **zero hardcoded currency/distance claims**). Consumed by `ChallengeStreakProvider`.
   - `widget_instance_<id>_v2`: Per-instance v2 snapshots (`DynamicWidgetSnapshot`, `schemaVersion = 2`) cleared on `AuthSessionCleanupCoordinator` teardown via `WidgetInstanceRegistry.clearAllSnapshots()`.
2. **Android `HomeWidget` SharedPreferences + App-Private Files:**
   - All 4 widget receivers (`.ChallengeWidgetProvider`, `.NutritionWidgetProvider`, `.RunYourWayWidgetProvider`, `.KlikMealWidgetProvider`) have `android:exported="false"`.
   - Downloaded remote mascot/action PNGs in `${ApplicationSupport}/widget_assets/` are capped at 20 files with LRU eviction and deleted cleanly on logout.

---

## 3. Time State & Boundary Reconciliation ("Time State")

- **Authoritative Helper:** `lib/core/services/time_state_service.dart` (`TimeStateService`) normalizes `nowLocal()`, `nowUtc()`, `localDateKey()` (`YYYY-MM-DD`), `isSameLocalCalendarDay()`, `nextLocalMidnight()`, and `checkAndUpdateDayOrTimezoneBoundary()`.
- **Widget Midnight Rollover:** Both iOS `NutritionProvider` (`policy: .after(nextMidnight)`) and `ChallengeStreakProvider` (midnight entry + `.after(min(30m, nextMidnight))`) and Android `NutritionWidgetProvider` (`summaryDate == LocalDate.now()`) invalidate stale yesterday snapshots automatically at local midnight without waking Flutter.
- **Stage 3 Unified Scheduler Architecture (Pending Approval):** Consolidate app resume boundary check (`TimeStateService.checkAndUpdateDayOrTimezoneBoundary()`) to fan out a single ordered refresh (Meals -> Widgets -> Challenge Reminders) while respecting Engagement quiet hours (`21:00–08:00` local) and avoiding background polling daemons.
