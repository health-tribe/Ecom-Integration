# Engagement Event Mapping

Total proposed events mapped: **48** (`contracts/ENGAGEMENT_EVENT_MAPPING.json`).

| Event | Status | Source File | Method | Line | Backend Ack Required |
|---|---|---|---|---|---|
| `APP_OPENED` | **VERIFIED** | `lib/main.dart` | `main` | 35 | False |
| `APP_RESUMED` | **VERIFIED** | `lib/main.dart` | `didChangeAppLifecycleState` | 171 | False |
| `APP_BACKGROUNDED` | **PARTIALLY_VERIFIED** | `lib/main.dart` | `didChangeAppLifecycleState` | 171 | False |
| `ACCOUNT_CHANGED` | **VERIFIED** | `lib/features/auth/domain/auth_controller.dart` | `_markAuthenticated` | 285 | False |
| `USER_LOGGED_OUT` | **VERIFIED** | `lib/features/auth/domain/auth_controller.dart` | `logout / forceLogout` | 212 | False |
| `ONBOARDING_STARTED` | **PARTIALLY_VERIFIED** | `lib/features/auth/presentation/auth_switch_gate.dart` | `_resolveDestination` | 460 | False |
| `ONBOARDING_COMPLETED` | **VERIFIED** | `lib/core/services/onboarding_service.dart` | `complete` | 129 | True |
| `PROFILE_UPDATED` | **VERIFIED** | `lib/core/services/auth_provider.dart` | `updateProfileDetails` | 1000 | True |
| `HEALTH_DEVICE_CONNECTED` | **VERIFIED** | `lib/core/services/health_sync_service.dart` | `requestPermissions` | 169 | False |
| `HEALTH_DEVICE_DISCONNECTED` | **NOT_IMPLEMENTED** | `lib/core/services/health_sync_service.dart` | `hasStepPermission` | 129 | False |
| `MEAL_LOGGED` | **VERIFIED** | `lib/core/services/nutrition_service.dart` | `addDiaryEntry / saveMealBatch` | 845 | True |
| `MEAL_UPDATED` | **VERIFIED** | `lib/core/services/nutrition_service.dart` | `updateDiaryEntry` | 962 | True |
| `MEAL_DELETED` | **VERIFIED** | `lib/core/services/nutrition_service.dart` | `deleteDiaryEntry` | 1020 | True |
| `STEPS_SYNCED` | **VERIFIED** | `lib/core/services/activity_steps_service.dart` | `syncDailySteps` | 206 | True |
| `STEP_GOAL_COMPLETED` | **PARTIALLY_VERIFIED** | `lib/features/challenges/presentation/screens/challenge_hub_page.dart` | `_syncFromHealthApp` | 326 | True |
| `RUN_COMPLETED` | **VERIFIED** | `lib/features/challenges/services/running_repository.dart` | `_syncOne` | 382 | True |
| `WORKOUT_COMPLETED` | **VERIFIED** | `lib/core/services/workout_session_service.dart` | `completeSession` | 140 | True |
| `WATER_LOGGED` | **NOT_IMPLEMENTED** | `N/A` | `N/A` | 0 | False |
| `MEDITATION_COMPLETED` | **PARTIALLY_VERIFIED** | `lib/core/services/mm_session_service.dart` | `trackHistory` | 100 | True |
| `SLEEP_SYNCED` | **PARTIALLY_VERIFIED** | `lib/core/services/health_sync_service.dart` | `syncDailySummaryToBackend` | 416 | True |
| `CHALLENGE_JOINED` | **VERIFIED** | `lib/features/challenges/services/official_challenges_service.dart` | `_performJoinOfficialChallenge` | 357 | True |
| `CHALLENGE_STARTED` | **PARTIALLY_VERIFIED** | `lib/features/challenges/services/official_challenges_service.dart` | `fetchProgress` | 596 | True |
| `CHALLENGE_PROGRESS_UPDATED` | **VERIFIED** | `lib/features/challenges/services/official_challenges_service.dart` | `_performFetchProgress` | 651 | True |
| `CHALLENGE_COMPLETED` | **VERIFIED** | `lib/features/challenges/presentation/screens/challenge_hub_page.dart` | `_maybeShowChallengeCompletedPopup` | 220 | True |
| `CHALLENGE_EXPIRED` | **PARTIALLY_VERIFIED** | `lib/features/challenges/domain/models/official_challenge_models.dart` | `fromJson` | 329 | True |
| `STREAK_UPDATED` | **VERIFIED** | `lib/features/challenges/domain/models/official_challenge_models.dart` | `fromJson` | 329 | True |
| `STREAK_BROKEN` | **PARTIALLY_VERIFIED** | `lib/features/challenges/services/challenges_coordinator.dart` | `evaluateMissedDays` | 675 | False |
| `STREAK_REPAIRED` | **NOT_IMPLEMENTED** | `N/A` | `N/A` | 0 | False |
| `WALLET_UPDATED` | **VERIFIED** | `lib/features/rewards/services/wallet_service.dart` | `getBalance` | 15 | True |
| `REWARD_EARNED` | **VERIFIED** | `lib/features/challenges/services/official_challenges_service.dart` | `_performFetchRewards` | 736 | True |
| `REWARD_ELIGIBILITY_UPDATED` | **PARTIALLY_VERIFIED** | `lib/features/rewards/providers/club_progress_controller.dart` | `build` | 6 | False |
| `REWARD_REDEEMED` | **PARTIALLY_VERIFIED** | `lib/features/commerce/data/repositories/commerce_repository.dart` | `updateCart` | 727 | True |
| `XP_UPDATED` | **VERIFIED** | `lib/features/challenges/domain/models/official_challenge_models.dart` | `fromJson` | 554 | True |
| `RANK_UPGRADED` | **PARTIALLY_VERIFIED** | `lib/features/rewards/models/tribe_rewards_model.dart` | `fromLifetimePoints` | 213 | False |
| `PRODUCT_VIEWED` | **VERIFIED** | `lib/features/commerce/data/repositories/commerce_repository.dart` | `product` | 297 | False |
| `PRODUCT_SAVED` | **NOT_IMPLEMENTED** | `N/A` | `N/A` | 0 | False |
| `CART_UPDATED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `updateCart` | 180 | True |
| `CART_EMPTIED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `updateCart` | 180 | True |
| `CHECKOUT_STARTED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `startCheckout` | 209 | True |
| `CHECKOUT_UPDATED` | **VERIFIED** | `lib/features/commerce/data/repositories/commerce_repository.dart` | `checkoutStatus` | 802 | True |
| `PAYMENT_PENDING` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `startOrResumePayment` | 263 | True |
| `PAYMENT_FAILED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `startOrResumePayment` | 345 | True |
| `PAYMENT_SUCCEEDED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `startOrResumePayment` | 309 | True |
| `ORDER_CONFIRMED` | **VERIFIED** | `lib/features/commerce/providers/commerce_controller.dart` | `startOrResumePayment` | 315 | True |
| `ORDER_CANCELLED` | **REQUIRES_BACKEND_VERIFICATION** | `lib/features/commerce/data/repositories/commerce_repository.dart` | `order` | 1121 | True |
| `SUPPORT_CASE_UPDATED` | **PARTIALLY_VERIFIED** | `lib/core/services/bug_report_service.dart` | `getMyReports` | 137 | True |
| `SHARE_INITIATED` | **VERIFIED** | `lib/core/services/share_link_service.dart` | `shareChallenge / shareStory / shareInvite` | 35 | False |
| `REFERRAL_INITIATED` | **PARTIALLY_VERIFIED** | `lib/features/community/presentation/screens/mybuddy/friends_share_page.dart` | `build` | 10 | False |
