# API Endpoint Registry

Total documented endpoints: **83** (machine-readable: `contracts/API_REGISTRY.json`).

| Domain | Method | Path | Classification | Caller | Source | Status |
|---|---|---|---|---|---|---|
| auth | `POST` | `/api/auth/login` | MUTATION | `AuthApi.signInWithPassword` | `lib/features/auth/data/auth_api.dart:15` | VERIFIED_FLUTTER |
| auth | `POST` | `/api/auth/apple` | MUTATION | `AuthApi.signInWithApple` | `lib/features/auth/data/auth_api.dart:29` | VERIFIED_FLUTTER |
| auth | `POST` | `/api/auth/refresh` | MUTATION | `TokenVault.refreshTokens` | `lib/core/storage/token_vault.dart:244` | VERIFIED_FLUTTER |
| auth | `POST` | `/api/auth/logout` | MUTATION | `AuthApi.logout` | `lib/features/auth/data/auth_api.dart:48` | VERIFIED_FLUTTER |
| auth | `POST` | `/api/auth/send-otp` | MUTATION | `AuthProvider.sendOtp` | `lib/core/services/auth_provider.dart:1200` | PARTIALLY_VERIFIED |
| auth | `POST` | `/api/auth/verify-otp` | MUTATION | `AuthProvider.verifyOtp` | `lib/core/services/auth_provider.dart:1300` | PARTIALLY_VERIFIED |
| auth | `GET` | `/api/users-v2/profile` | READ | `AuthProvider.fetchProfile` | `lib/core/services/auth_provider.dart:800` | VERIFIED_FLUTTER |
| auth | `PUT` | `/api/users-v2/profile` | MUTATION | `AuthProvider.updateProfileDetails` | `lib/core/services/auth_provider.dart:1000` | VERIFIED_FLUTTER |
| account_lifecycle | `GET` | `/api/v1/account/status` | READ | `AccountLifecycleService.getStatus` | `lib/features/account_lifecycle/services/account_lifecycle_service.dart:10` | VERIFIED_FLUTTER |
| account_lifecycle | `POST` | `/api/v1/account/cancel-delete` | MUTATION | `AccountLifecycleService.cancelDeletion` | `lib/features/account_lifecycle/services/account_lifecycle_service.dart:76` | VERIFIED_FLUTTER |
| account_lifecycle | `POST` | `/api/v1/account/request-delete` | MUTATION | `AccountLifecycleService.requestDeletion` | `lib/features/account_lifecycle/services/account_lifecycle_service.dart:64` | VERIFIED_FLUTTER |
| onboarding | `GET` | `/api/v1/me/onboarding` | READ | `OnboardingService.getOnboarding` | `lib/core/services/onboarding_service.dart:75` | VERIFIED_FLUTTER |
| onboarding | `PATCH` | `/api/v1/me/onboarding` | MUTATION | `OnboardingService.patchStep` | `lib/core/services/onboarding_service.dart:106` | VERIFIED_FLUTTER |
| onboarding | `POST` | `/api/v1/me/onboarding/complete` | MUTATION | `OnboardingService.complete` | `lib/core/services/onboarding_service.dart:129` | VERIFIED_FLUTTER |
| onboarding | `GET` | `/api/v1/me/tribe-matches` | READ | `OnboardingService.getTribeMatches` | `lib/core/services/onboarding_service.dart:205` | VERIFIED_FLUTTER |
| config | `GET` | `/api/config/features` | READ | `FeatureFlagsNotifier._defaultRemoteFetch` | `lib/core/config/feature_flags.dart:212` | VERIFIED_FLUTTER |
| steps | `POST` | `/api/v1/activity/steps/sync` | MUTATION | `ActivityStepsService.syncDailySteps` | `lib/core/services/activity_steps_service.dart:206` | VERIFIED_FLUTTER |
| steps | `GET` | `/api/v1/activity/steps/today` | READ | `ActivityStepsService.getTodaySteps` | `lib/core/services/activity_steps_service.dart:314` | VERIFIED_FLUTTER |
| steps | `GET` | `/api/v1/activity/steps/history` | READ | `ActivityStepsService.getStepHistory` | `lib/core/services/activity_steps_service.dart:338` | VERIFIED_FLUTTER |
| health | `POST` | `/api/health/sync-hub` | MUTATION | `HealthSyncService.syncDailySummaryToBackend` | `lib/core/services/health_sync_service.dart:427` | VERIFIED_FLUTTER |
| health | `POST` | `/api/health/vitals` | MUTATION | `HealthProvider.logVitalReading` | `lib/core/services/health_provider.dart:279` | VERIFIED_FLUTTER |
| health | `GET` | `/api/health/vitals` | READ | `HealthProvider.fetchVitalsFast` | `lib/core/services/health_provider.dart:219` | VERIFIED_FLUTTER |
| health | `GET` | `/api/dashboard` | READ | `DashboardService.getSummary` | `lib/core/services/dashboard_service.dart:15` | VERIFIED_FLUTTER |
| nutrition | `GET` | `/api/nutrition/diary` | READ | `NutritionService.getDiary` | `lib/core/services/nutrition_service.dart:155` | VERIFIED_FLUTTER |
| nutrition | `GET` | `/api/nutrition/summary` | READ | `NutritionService.getSummary` | `lib/core/services/nutrition_service.dart:236` | VERIFIED_FLUTTER |
| nutrition | `GET` | `/api/nutrition/goals` | READ | `NutritionService.getGoals` | `lib/core/services/nutrition_service.dart:295` | VERIFIED_FLUTTER |
| nutrition | `PUT` | `/api/nutrition/goals` | MUTATION | `NutritionService.updateGoals` | `lib/core/services/nutrition_service.dart:400` | VERIFIED_FLUTTER |
| nutrition | `GET` | `/api/nutrition/food-search` | READ | `NutritionService.searchFood` | `lib/core/services/nutrition_service.dart:455` | VERIFIED_FLUTTER |
| nutrition | `POST` | `/api/nutrition/diary` | MUTATION | `NutritionService.addDiaryEntry` | `lib/core/services/nutrition_service.dart:857` | VERIFIED_FLUTTER |
| nutrition | `PUT` | `/api/nutrition/diary/{entryId}` | MUTATION | `NutritionService.updateDiaryEntry` | `lib/core/services/nutrition_service.dart:974` | VERIFIED_FLUTTER |
| nutrition | `DELETE` | `/api/nutrition/diary/{entryId}` | MUTATION | `NutritionService.deleteDiaryEntry` | `lib/core/services/nutrition_service.dart:1037` | VERIFIED_FLUTTER |
| nutrition | `POST` | `/api/nutrition/scan-food` | READ | `NutritionService.scanFood` | `lib/core/services/nutrition_service.dart:1088` | VERIFIED_FLUTTER |
| nutrition | `POST` | `/api/nutrition/parse-voice` | READ | `NutritionService.parseVoiceText` | `lib/core/services/nutrition_service.dart:1210` | VERIFIED_FLUTTER |
| running | `POST` | `/api/v1/activity/running/start` | MUTATION | `ApiRunningRepository.start` | `lib/features/challenges/services/running_repository.dart:108` | VERIFIED_FLUTTER |
| running | `POST` | `/api/v1/activity/running/complete` | MUTATION | `ApiRunningRepository.complete` | `lib/features/challenges/services/running_repository.dart:112` | VERIFIED_FLUTTER |
| running | `GET` | `/api/v1/activity/running/history` | READ | `ApiRunningRepository.history` | `lib/features/challenges/services/running_repository.dart:117` | VERIFIED_FLUTTER |
| running | `GET` | `/api/v1/activity/running/{sessionId}` | READ | `ApiRunningRepository.detail` | `lib/features/challenges/services/running_repository.dart:134` | VERIFIED_FLUTTER |
| workout | `POST` | `/api/workout/start` | MUTATION | `WorkoutSessionService.startSession` | `lib/core/services/workout_session_service.dart:17` | VERIFIED_FLUTTER |
| workout | `POST` | `/api/workout/complete` | MUTATION | `WorkoutSessionService.completeSession` | `lib/core/services/workout_session_service.dart:140` | VERIFIED_FLUTTER |
| meditation | `POST` | `/api/user/history` | MUTATION | `SessionService.trackHistory` | `lib/core/services/mm_session_service.dart:100` | PARTIALLY_VERIFIED |
| ucge | `GET` | `/api/challenges-v2/official/available` | READ | `DiscoverChallengesNotifier._fetchAndCacheCatalog` | `lib/features/challenges/providers/discover_challenges_provider.dart:422` | VERIFIED_FLUTTER |
| ucge | `GET` | `/api/challenges-v2/official/{challenge_id}/overview` | READ | `OfficialChallengesService._fetchAndPersistOverview` | `lib/features/challenges/services/official_challenges_service.dart:282` | VERIFIED_FLUTTER |
| ucge | `POST` | `/api/challenges-v2/official/{challenge_id}/join` | MUTATION | `OfficialChallengesService._performJoinOfficialChallenge` | `lib/features/challenges/services/official_challenges_service.dart:414` | VERIFIED_FLUTTER |
| ucge | `GET` | `/api/challenges-v2/official/enrollments` | READ | `OfficialChallengesService.fetchEnrollments` | `lib/features/challenges/services/official_challenges_service.dart:559` | VERIFIED_FLUTTER |
| ucge | `GET` | `/api/challenges-v2/official/{challenge_id}/progress` | READ | `OfficialChallengesService._performFetchProgress` | `lib/features/challenges/services/official_challenges_service.dart:651` | VERIFIED_FLUTTER |
| ucge | `GET` | `/api/challenges-v2/official/{challenge_id}/rewards` | READ | `OfficialChallengesService._performFetchRewards` | `lib/features/challenges/services/official_challenges_service.dart:736` | VERIFIED_FLUTTER |
| ucge | `POST` | `/api/challenges-v2/official/{challenge_id}/check-in` | MUTATION | `OfficialChallengesService.submitManualCheckIn` | `lib/features/challenges/services/official_challenges_service.dart:779` | VERIFIED_FLUTTER |
| ucge | `POST` | `/api/challenges-v2/official/{challenge_id}/quit` | MUTATION | `OfficialChallengesService.quitOfficialChallenge` | `lib/features/challenges/services/official_challenges_service.dart:853` | VERIFIED_FLUTTER |
| wallet | `GET` | `/api/wallet/balance` | READ | `WalletService.getBalance` | `lib/features/rewards/services/wallet_service.dart:15` | VERIFIED_FLUTTER |
| wallet | `GET` | `/api/wallet/transactions` | READ | `WalletService.getTransactions` | `lib/features/rewards/services/wallet_service.dart:40` | VERIFIED_FLUTTER |
| wallet | `GET` | `/api/wallet/silver-club/progress` | READ | `WalletService.getSilverClubProgress` | `lib/features/rewards/services/wallet_service.dart:70` | VERIFIED_FLUTTER |
| wallet | `POST` | `/api/wallet/silver-club/sync` | MUTATION | `SilverClubRewardsNotifier.sync` | `lib/features/rewards/providers/silver_club_rewards_provider.dart:21` | VERIFIED_FLUTTER |
| wallet | `GET` | `/api/wallet/conversion/options` | READ | `WalletConversionService.getOptions` | `lib/features/rewards/services/wallet_conversion_service.dart:25` | VERIFIED_FLUTTER |
| wallet | `POST` | `/api/wallet/conversion/preview` | READ | `WalletConversionService.preview` | `lib/features/rewards/services/wallet_conversion_service.dart:40` | VERIFIED_FLUTTER |
| wallet | `POST` | `/api/wallet/conversion/execute` | MUTATION | `WalletConversionService.execute` | `lib/features/rewards/services/wallet_conversion_service.dart:78` | VERIFIED_FLUTTER |
| rewards | `GET` | `/api/v1/gamification/summary` | READ | `TribeRewardsService.getSummary` | `lib/features/rewards/services/tribe_rewards_service.dart:45` | VERIFIED_FLUTTER |
| rewards | `POST` | `/api/v1/gamification/award` | MUTATION | `TribeRewardsService.awardPoints` | `lib/features/rewards/services/tribe_rewards_service.dart:85` | VERIFIED_FLUTTER |
| commerce | `GET` | `/api/commerce/products` | READ | `ApiCommerceRepository.catalog` | `lib/features/commerce/data/repositories/commerce_repository.dart:253` | VERIFIED_FLUTTER |
| commerce | `GET` | `/api/commerce/products/{id}` | READ | `ApiCommerceRepository.product` | `lib/features/commerce/data/repositories/commerce_repository.dart:299` | VERIFIED_FLUTTER |
| cart | `GET` | `/api/commerce/cart` | READ | `ApiCommerceRepository.cart` | `lib/features/commerce/data/repositories/commerce_repository.dart:472` | VERIFIED_FLUTTER |
| cart | `POST` | `/api/commerce/cart/items` | MUTATION | `ApiCommerceRepository.updateCart` | `lib/features/commerce/data/repositories/commerce_repository.dart:698` | VERIFIED_FLUTTER |
| cart | `PATCH` | `/api/commerce/cart/items/{itemId}` | MUTATION | `ApiCommerceRepository.updateCart` | `lib/features/commerce/data/repositories/commerce_repository.dart:721` | VERIFIED_FLUTTER |
| cart | `DELETE` | `/api/commerce/cart/items/{itemId}` | MUTATION | `ApiCommerceRepository.updateCart` | `lib/features/commerce/data/repositories/commerce_repository.dart:718` | VERIFIED_FLUTTER |
| cart | `POST` | `/api/commerce/cart/coupon` | MUTATION | `ApiCommerceRepository.updateCart` | `lib/features/commerce/data/repositories/commerce_repository.dart:744` | VERIFIED_FLUTTER |
| cart | `DELETE` | `/api/commerce/cart/coupon` | MUTATION | `ApiCommerceRepository.updateCart` | `lib/features/commerce/data/repositories/commerce_repository.dart:746` | VERIFIED_FLUTTER |
| checkout | `POST` | `/api/commerce/checkout` | MUTATION | `ApiCommerceRepository.startCheckout` | `lib/features/commerce/data/repositories/commerce_repository.dart:764` | VERIFIED_FLUTTER |
| checkout | `GET` | `/api/commerce/checkouts/active` | READ | `ApiCommerceRepository.activeCheckout` | `lib/features/commerce/data/repositories/commerce_repository.dart:785` | VERIFIED_FLUTTER |
| checkout | `GET` | `/api/commerce/checkouts/{sessionId}` | READ | `ApiCommerceRepository.checkoutStatus` | `lib/features/commerce/data/repositories/commerce_repository.dart:802` | VERIFIED_FLUTTER |
| checkout | `POST` | `/api/commerce/checkouts/{sessionId}/cancel` | MUTATION | `ApiCommerceRepository.cancelCheckout` | `lib/features/commerce/data/repositories/commerce_repository.dart:808` | VERIFIED_FLUTTER |
| payments | `POST` | `/api/commerce/checkouts/{sessionId}/initiate-payment` | MUTATION | `ApiCommerceRepository.initiatePayment` | `lib/features/commerce/data/repositories/commerce_repository.dart:822` | VERIFIED_FLUTTER |
| payments | `POST` | `/api/commerce/checkouts/{sessionId}/payment-processing` | MUTATION | `ApiCommerceRepository.markPaymentProcessing` | `lib/features/commerce/data/repositories/commerce_repository.dart:853` | VERIFIED_FLUTTER |
| payments | `POST` | `/api/commerce/checkouts/{sessionId}/verify-payment` | MUTATION | `ApiCommerceRepository.verifyPayment` | `lib/features/commerce/data/repositories/commerce_repository.dart:868` | VERIFIED_FLUTTER |
| payments | `POST` | `/api/commerce/checkouts/{sessionId}/payment-failed` | MUTATION | `ApiCommerceRepository.reportPaymentFailed` | `lib/features/commerce/data/repositories/commerce_repository.dart:900` | VERIFIED_FLUTTER |
| payments | `POST` | `/api/commerce/checkouts/{sessionId}/recover-payment` | MUTATION | `ApiCommerceRepository.recoverPayment` | `lib/features/commerce/data/repositories/commerce_repository.dart:934` | VERIFIED_FLUTTER |
| orders | `GET` | `/api/commerce/orders` | READ | `ApiCommerceRepository.orders` | `lib/features/commerce/data/repositories/commerce_repository.dart:1091` | VERIFIED_FLUTTER |
| orders | `GET` | `/api/commerce/orders/{id}` | READ | `ApiCommerceRepository.order` | `lib/features/commerce/data/repositories/commerce_repository.dart:1121` | VERIFIED_FLUTTER |
| orders | `POST` | `/api/commerce/orders/{orderId}/returns` | MUTATION | `ApiCommerceRepository.submitReturn` | `lib/features/commerce/data/repositories/commerce_repository.dart:1132` | CONTRACT_MISMATCH_KNOWN |
| offers | `GET` | `/api/offers/active` | READ | `OfferRepository.fetchActiveOffer` | `lib/features/offers/data/repositories/offer_repository.dart:45` | VERIFIED_FLUTTER |
| support | `POST` | `/api/bug-reports/` | MUTATION | `BugReportService.createReport` | `lib/core/services/bug_report_service.dart:13` | VERIFIED_FLUTTER |
| support | `GET` | `/api/bug-reports/my` | READ | `BugReportService.getMyReports` | `lib/core/services/bug_report_service.dart:137` | VERIFIED_FLUTTER |
| notifications | `POST` | `/api/push/register` | MUTATION | `PushNotificationService._registerPushToken` | `lib/core/services/push_notification_service.dart:328` | VERIFIED_FLUTTER |
| notifications | `GET` | `/api/users-v2/notifications` | READ | `NotificationService.getNotifications` | `lib/core/services/notification_service.dart:79` | VERIFIED_FLUTTER |
| notifications | `PUT` | `/api/users-v2/notifications/{id}/read` | MUTATION | `NotificationService.markAsRead` | `lib/core/services/notification_service.dart:172` | VERIFIED_FLUTTER |

## Verification of Known Paths
- `/api/v1/activity/steps/sync`: **VERIFIED** (`ActivityStepsService.syncDailySteps`, `lib/core/services/activity_steps_service.dart:206`)
- `/api/v1/activity/steps/today`: **VERIFIED** (`ActivityStepsService.getTodaySteps`, `lib/core/services/activity_steps_service.dart:314`)
- `/api/v1/activity/steps/history`: **VERIFIED** (`ActivityStepsService.getStepHistory`, `lib/core/services/activity_steps_service.dart:338`)
- `/api/nutrition/scan-food`: **VERIFIED** (`NutritionService.scanFood`, `lib/core/services/nutrition_service.dart:1088`)
