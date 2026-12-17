# Future Integration Points (Read-Only Proposal)

Estimated existing files requiring minimal hook additions when integrating the standalone package: **~10–14 files**:
1. `lib/main.dart` (`_MyAppState.didChangeAppLifecycleState` for `APP_OPENED` / `APP_RESUMED` / `APP_BACKGROUNDED`).
2. `lib/features/auth/domain/auth_controller.dart` (`_markAuthenticated`, `logout`, `forceLogout` for `ACCOUNT_CHANGED` / `USER_LOGGED_OUT`).
3. `lib/core/services/onboarding_service.dart` (`complete` for `ONBOARDING_COMPLETED`).
4. `lib/core/services/activity_steps_service.dart` (`syncDailySteps` for `STEPS_SYNCED`).
5. `lib/core/services/nutrition_service.dart` (`addDiaryEntry`, `saveMealBatch`, `updateDiaryEntry`, `deleteDiaryEntry` for `MEAL_*`).
6. `lib/features/challenges/services/running_repository.dart` (`RunningQueue._syncOne` for `RUN_COMPLETED`).
7. `lib/core/services/workout_session_service.dart` (`completeSession` for `WORKOUT_COMPLETED`).
8. `lib/features/challenges/services/official_challenges_service.dart` (`join`, `fetchProgress`, `fetchRewards` for `CHALLENGE_*`, `STREAK_*`, `REWARD_EARNED`).
9. `lib/features/commerce/providers/commerce_controller.dart` (`updateCart`, `startCheckout`, `startOrResumePayment` for `CART_*`, `CHECKOUT_*`, `PAYMENT_*`, `ORDER_CONFIRMED`).
10. `lib/core/services/notification_action_coordinator.dart` (route engagement notification taps).
