# Domain Snapshot Mapping

Total snapshots mapped: **17** (`contracts/DOMAIN_SNAPSHOT_MAPPING.json`).

| Snapshot | Availability | Source Service | API Endpoint |
|---|---|---|---|
| `AccountSnapshot` | **READY** | `AuthController / AuthProvider / AccountLifecycleService` | `/api/users-v2/profile, /api/v1/account/status` |
| `OnboardingSnapshot` | **READY** | `OnboardingService / OnboardingSnapshotStore` | `/api/v1/me/onboarding` |
| `HealthActivitySnapshot` | **PARTIALLY_READY** | `HealthSyncService / HealthProvider` | `/api/health/sync-hub, /api/health/vitals` |
| `StepSnapshot` | **READY** | `ActivityStepsService` | `/api/v1/activity/steps/today` |
| `NutritionSnapshot` | **READY** | `NutritionService / NutritionLocalStore` | `/api/nutrition/summary, /api/nutrition/diary` |
| `RunningSnapshot` | **READY** | `RunChallengeStore / ApiRunningRepository` | `/api/v1/activity/running/history` |
| `ChallengeSnapshot` | **READY** | `OfficialChallengesService` | `/api/challenges-v2/official/enrollments, /{id}/progress` |
| `StreakSnapshot` | **PARTIALLY_READY** | `OfficialChallengesService (no freeze/repair)` | `/api/challenges-v2/official/{id}/progress` |
| `WalletSnapshot` | **READY** | `WalletService` | `/api/wallet/balance` |
| `RewardSnapshot` | **READY** | `OfficialChallengesService / ClubProgressController` | `/api/challenges-v2/official/{id}/rewards` |
| `RankSnapshot` | **PARTIALLY_READY** | `TribeRewardsService / MembershipProvider` | `/api/v1/gamification/summary` |
| `CartSnapshot` | **PARTIALLY_READY** | `ApiCommerceRepository / CommerceController` | `/api/commerce/cart` |
| `CheckoutSnapshot` | **READY** | `ApiCommerceRepository / CommerceController` | `/api/commerce/checkouts/active` |
| `PaymentSnapshot` | **READY** | `ApiCommerceRepository / CommerceController` | `/api/commerce/checkouts/{id}/verify-payment, /recover-payment` |
| `OrderSnapshot` | **READY** | `ApiCommerceRepository` | `/api/commerce/orders, /api/commerce/orders/{id}` |
| `SupportSnapshot` | **NOT_AVAILABLE** | `BugReportService (not linked to orders)` | `/api/bug-reports/my` |
| `NotificationPreferencesSnapshot` | **PARTIALLY_READY** | `ReminderPreferencesService / NotificationPermissionService` | `Local SharedPreferences only (_syncWithBackend = false)` |
