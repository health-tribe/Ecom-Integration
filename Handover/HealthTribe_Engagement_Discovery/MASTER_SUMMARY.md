# Health Tribe — User Engagement Integration Discovery Audit (`MASTER_SUMMARY.md`)

## A. Executive Summary

| Metric | Value |
|---|---|
| **Repository Inspected** | `c:\Project\HealthTribe\Health-Tribe-App` |
| **Git Branch & Commit** | `aws-production-migration` @ `9aeb192139366793f27b0522c55996dbfd46330c` |
| **Flutter & Dart Versions** | Flutter `3.47.6` (stable) / Dart `3.13.5` (`pubspec.yaml` constraint `^3.9.2`) |
| **Files Exported** | `281` (source, tests, manifests, pubspec, local contract reconciliation docs) |
| **API Contracts Documented** | `75` (`71` Flutter-verified + `3` partially verified + `1` known contract mismatch) |
| **Engagement Events Mapped** | `48` (`30` `VERIFIED`, `13` `PARTIALLY_VERIFIED`, `4` `NOT_IMPLEMENTED`, `1` `REQUIRES_BACKEND_VERIFICATION`) |
| **Domain Snapshots Mapped** | `17` (`9` `READY`, `7` `PARTIALLY_READY`, `1` `NOT_AVAILABLE`) |
| **Existing Relevant Tests Exported** | `33` test & fixture files |
| **Overall Readiness** | **PARTIALLY_READY** — Core Auth, UCGE Challenges, Steps, Nutrition, Running, Wallet, Checkout/Payments, and Local Notifications are well-structured; gaps exist in Cart timestamps, Streak Freeze/Repair, Order-linked Support, Quiet Hours, and Water tracking. |

---

## B. Domain Readiness Matrix

| Domain | Available Functionality | Endpoint Availability | Source Code | Event Hooks | Snapshot | Key Missing Fields / Gaps | Readiness |
|---|---|---|---|---|---|---|---|
| **Auth & Account Lifecycle** | `AuthController`, `TokenVault`, `AccountLifecycleGate` | Yes | Yes | Yes | `AccountSnapshot` | None (no guest users) | **READY** |
| **Onboarding & Activation** | `OnboardingService`, `AuthSwitchGate`, `OnboardingSnapshotStore` | Yes | Yes | Yes | `OnboardingSnapshot` | No dedicated first-activity flags | **READY** |
| **Steps & Health Sync** | `ActivityStepsService`, `HealthSyncService`, `HealthProvider` | Yes | Yes | Yes | `StepSnapshot`, `HealthActivitySnapshot` | Unified last-activity timestamp | **READY** |
| **Nutrition & Meal Tracking** | `NutritionService`, `NutritionLocalStore`, SQLite `sync_queue` | Yes | Yes | Yes | `NutritionSnapshot` | Server dedup on `client_entry_id` unverified | **READY** |
| **Running & Workouts** | `RunTracker`, `RunningQueue`, `WorkoutSessionService`, `SessionService` | Yes | Yes | Yes | `RunningSnapshot` | Dedicated water intake service/endpoint | **PARTIALLY_READY** |
| **UCGE Challenges** | `OfficialChallengesService`, `DiscoverChallengesNotifier` | Yes | Yes | Yes | `ChallengeSnapshot` | Running sources currently gated off | **READY** |
| **Streak Management** | Server-authoritative `currentStreak` / `longestStreak` in UCGE | Partial | Yes | Partial | `StreakSnapshot` | **Streak freeze & repair not implemented** | **PARTIALLY_READY** |
| **Wallet, Rewards, XP & Ranks** | `WalletService`, `WalletConversionService`, `ClubProgressController`, `TribeRewardsService` | Yes | Yes | Yes | `WalletSnapshot`, `RewardSnapshot`, `RankSnapshot` | UCGE `100` vs Commerce `1000` Silver/Gold mismatch; vouchers placeholder | **PARTIALLY_READY** |
| **Commerce & Cart** | `ApiCommerceRepository`, `CommerceController`, `CartQuote` | Yes | Yes | Yes | `CartSnapshot` | **`updatedAt`, `createdAt`, `revision`, server `cartId` missing**; no wishlist | **PARTIALLY_READY** |
| **Checkout, Payments & Orders** | `CheckoutSession`, `RazorpayCheckoutPage`, `verifyPayment`, `recoverPayment` | Yes | Yes | Yes | `CheckoutSnapshot`, `PaymentSnapshot`, `OrderSnapshot` | `ReturnDraft` mismatch; Razorpay test-key guard (`rzp_test_`) | **READY** |
| **Customer Support** | `ContactSupportPage` (static), `BugReportService` | Partial | Yes | Partial | `SupportSnapshot` | **No order/refund/complaint linkage** | **NOT_AVAILABLE** |
| **Notifications & Deep Links** | `PushNotificationService` (OneSignal), `MealReminderService`, `ChallengeReminderService`, `NotificationActionCoordinator`, `DeepLinkService` | Partial | Yes | Yes | `NotificationPreferencesSnapshot` | **No quiet hours**; `ReminderPreferencesService._syncWithBackend = false` | **PARTIALLY_READY** |
| **Social & Referrals** | `ShareLinkService`, `FriendsSharePage`, `/invite?ref=` | Partial | Yes | Partial | N/A | External share completion unverifiable | **PARTIALLY_READY** |

---

## C. High-Priority Findings

1. **Can abandoned cart recovery be implemented using existing cart timestamps and states?**
   **Partially.** `CartQuote` (`lib/features/commerce/data/models/cart_quote.dart`) provides `itemCount`, `payablePaise`, `quoteHash`, and `expiresAt`, **but lacks `createdAt`, `updatedAt`, `revision`, and a server-issued `cartId`** (`id` is synthesized client-side). The standalone engagement package must persist client-observed `cartUpdatedAt` and `lastQuoteHash` locally per account.
2. **Can checkout interruption be reliably identified?**
   **Yes.** `GET /api/commerce/checkouts/active` (`ApiCommerceRepository.activeCheckout`) returns any open `CheckoutSession` (`CheckoutStatus.pending` or `requiresPayment`) with `id`, `expiresAt`, and `remainingSeconds`.
3. **Can pending and failed payments be distinguished?**
   **Yes.** `CheckoutSession.paymentStatus` (`NOT_STARTED`, `PAYMENT_INITIATED`, `PAYMENT_PROCESSING`) and `PaymentRecoveryResult` / `PaymentVerificationResult` (`payment_pending`, `verified`, `recovered`) cleanly separate pending from failed/cancelled outcomes.
4. **Can completed orders reliably cancel cart recovery?**
   **Yes.** `CommerceController.startOrResumePayment` sets `_verifiedOrder` only when `verifyPayment` returns `verified == true && order != null` (or zero-payable `initiatePayment` returns `order != null`) and immediately refreshes `cart()`.
5. **Can comeback interventions use actual historical activity timestamps?**
   **Partially.** Historical timestamps exist across domains (`StepSnapshot.lastSyncedAt`, `NutritionDiaryEntry.eatingTime`, `RunChallengeStore` `started`/`last_confirmed_at`, `OfficialChallengeProgress.days`), but there is no single unified backend "last activity" endpoint. Local tracking per account is recommended.
6. **Can app inactivity and health inactivity be measured separately?**
   **Yes.** App opens/resumes are observable via `_MyAppState.didChangeAppLifecycleState` (`lib/main.dart:171`), while confirmed health activities are observable via `ActivityStepsService.syncDailySteps`, `NutritionService.addDiaryEntry`/`saveMealBatch`, `RunningQueue._syncOne`, and `WorkoutSessionService.completeSession`.
7. **Can existing notifications be reused?**
   **Yes.** `flutter_local_notifications` (`^22.3.3`) + `timezone` (`^0.11.2`) and `NotificationActionCoordinator` are already initialized in `main.dart`, with dedicated Android channels (`health_tribe_meal_reminders`, `health_tribe_challenge_reminders`).
8. **Can notifications be cancelled by account and entity?**
   **Partially.** `MealReminderService.cancelAllLocalReminders()` cancels on logout, and `ChallengeReminderService` tracks IDs `[800000..899999]` in `SharedPreferences` (`ht_challenge_reminder_ids_v1`), allowing entity-scoped cancellation. Engagement notifications should reserve a disjoint ID range (e.g., `900000..999999`) scoped by `accountId` in local storage.
9. **Can existing navigation routes be reused?**
   **Yes.** `BottomNavShell`, `openCommerceCart`, `openCommerceProduct`, `openCommerceOrders`, `ChallengeHubPage`, `NotificationActionCoordinator`, and `DeepLinkService` provide concrete destinations (except Streak Recovery, which has no dedicated screen and should fall back to `ChallengeHubPage`).
10. **Can challenge and streak deadlines be obtained from authoritative state?**
    **Yes.** `GET /api/challenges-v2/official/{id}/progress` returns server-authoritative `currentStreak`, `longestStreak`, `currentDay`, `durationDays`, `timezone`, and `days[]` statuses.
11. **Can reward eligibility be observed without recalculating it?**
    **Yes.** `OfficialChallengesService.fetchRewards` returns authoritative `earnedClaims` and `upcomingRewards`, and `ClubProgressController` exposes `ClubDynamicChallenge.lifecycleState == claimable`.
12. **Can existing storage support a lightweight engagement profile?**
    **Yes.** `AppDatabase` (`health_tribe.db`, SQLite) and `LocalCacheStore` (`local_cache` table) or a dedicated account-scoped SQLite/Hive store can safely persist engagement state and event history.

---

## D. Integration Blockers

### Blockers for Standalone Package Development (None Fatal)
- No direct blockers to building the standalone Dart package using adapter interfaces and normalized snapshot models.
- Must model `CartSnapshot.updatedAt` as client-observed/optional until backend exposes `updated_at` on `CartQuote`.
- Must model `SupportSnapshot.hasOpenOrderComplaint` as optional/unavailable.

### Blockers for Future Main Application Integration
1. **Cart timestamps missing** (`CartQuote` has no `updatedAt`/`revision`).
2. **Customer Support / Order Complaints unavailable** (cannot suppress abandoned-cart recovery on active order disputes).
3. **Silver-to-Gold conversion discrepancy** (`official_challenge_models.dart` uses `100` vs Commerce's `1000`).
4. **Streak Freeze & Repair unimplemented** in both Flutter and UCGE contracts.
5. **Quiet Hours & Notification Preference Sync** (`_syncWithBackend = false`, no quiet-hours model).
6. **Razorpay `rzp_test_` guard** in `RazorpayCheckoutPage` (`lib/features/commerce/presentation/widgets/razorpay_checkout_page.dart:41`).

---

## E. Recommended Adapter Interfaces (For Standalone Package Only)

```dart
abstract interface class EngagementAuthAdapter {
  String? get currentAccountId;
  Stream<String?> get accountIdChanges;
}

abstract interface class EngagementStorageAdapter {
  Future<Map<String, dynamic>?> readAccountJson(String accountId, String key);
  Future<void> writeAccountJson(String accountId, String key, Map<String, dynamic> value);
  Future<void> clearAccount(String accountId);
}

abstract interface class EngagementNotificationAdapter {
  Future<void> scheduleLocal({
    required int id,
    required String channelId,
    required String title,
    required String body,
    required DateTime scheduledAtUtc,
    Map<String, dynamic>? payload,
  });
  Future<void> cancelById(int id);
  Future<void> cancelAllForScope(List<int> ids);
}

abstract interface class EngagementNavigationAdapter {
  Future<void> openDestination(String destinationKey, {Map<String, dynamic>? args});
}

abstract interface class EngagementDomainSnapshotProvider {
  Future<Map<String, dynamic>?> fetchCartSnapshot(String accountId);
  Future<Map<String, dynamic>?> fetchActiveCheckoutSnapshot(String accountId);
  Future<Map<String, dynamic>?> fetchOfficialChallengeProgress(String accountId, String challengeId);
}
```

---

## F. Future Minimal Integration Plan

1. Add standalone engagement package dependency in `pubspec.yaml`.
2. Wire `EngagementAuthAdapter` to `authControllerProvider` (`lib/features/auth/domain/auth_controller.dart`).
3. Wire `EngagementStorageAdapter` to `LocalCacheStore` (`lib/core/database/local_cache_store.dart`).
4. Wire `EngagementNotificationAdapter` to `flutter_local_notifications` using disjoint IDs (`900000..999999`) and `NotificationActionCoordinator`.
5. Emit lifecycle/domain events from `~10–14` existing hook points (documented in `docs/FUTURE_INTEGRATION_POINTS.md`).

---

## G. Verification Limitations

- **Backend Repository:** Not present in workspace; backend contract alignment relies on Flutter source + local static reconciliation docs (`docs/app_upgrade/21_cross_repository_api_mapping.md`, `22_api_contract_reconciliation.csv`).
- **Fixtures:** All JSON payloads in `fixtures/` are `SYNTHETIC_FROM_VERIFIED_MODEL` derived from Dart models (no live staging/production payloads).
- **Known Stale / Conflicting Definitions:** `official_challenge_models.dart` (`100 Silver = 1 Gold`) conflicts with `commerce_repository.dart` (`1000 Silver = 1 Gold`); `ReturnDraft.toJson` conflicts with gateway `ReturnCreateRequest` per `docs/app_upgrade/21_cross_repository_api_mapping.md`.
