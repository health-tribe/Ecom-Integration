import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';

import 'engagement_coordinator.dart';

/// Non-intrusive post-success hooks from verified host domain services into
/// [EngagementCoordinator].
///
/// Every method fails safely and performs zero work when engagement is disabled.
class EngagementHooks {
  const EngagementHooks._();

  static EngagementCoordinator get _coord => EngagementCoordinator.instance;

  static Future<void> onOnboardingProgress({required bool completed}) async {
    try {
      await _coord.recordDomainEvent(
        id: completed
            ? 'onboarding:completed'
            : 'onboarding:step:${DateTime.now().toUtc().millisecondsSinceEpoch}',
        type: completed
            ? EventType.onboardingCompleted
            : EventType.onboardingStarted,
      );
      await _coord.refreshSnapshots(
        (account, now) => DomainSnapshots(
          health: Snapshot<HealthSnapshot>(
            account,
            now,
            HealthSnapshot(onboardingComplete: completed),
          ),
        ),
      );
    } catch (_) {}
  }

  static Future<void> onHealthDeviceConnected() async {
    try {
      await _coord.recordDomainEvent(
        id: 'health_device:connected',
        type: EventType.healthDeviceConnected,
      );
      await _coord.refreshSnapshots(
        (account, now) => DomainSnapshots(
          health: Snapshot<HealthSnapshot>(
            account,
            now,
            const HealthSnapshot(deviceConnected: true),
          ),
        ),
      );
    } catch (_) {}
  }

  /// Confirmed diary save ONLY (never image scans).
  static Future<void> onMealSaved({
    required DateTime date,
    required String entityId,
    String? accountId,
  }) async {
    try {
      await _coord.recordDomainEvent(
        id: 'meal:${date.toIso8601String().substring(0, 10)}:$entityId',
        type: EventType.mealLogged,
        occurredAt: date,
        entityId: entityId,
        expectedAccountId: accountId,
      );
    } catch (_) {}
  }

  static Future<void> onStepsSynced({
    required String date,
    required int steps,
    DateTime? recordedAt,
    DateTime? syncedAt,
    int stepTarget = 10000,
    String? accountId,
  }) async {
    try {
      final occurred = (recordedAt ?? syncedAt ?? DateTime.now()).toUtc();
      await _coord.recordDomainEvent(
        id: 'steps:$date:$steps',
        type: EventType.stepsSynced,
        occurredAt: occurred,
        activityDay: date,
        syncedAt: syncedAt?.toUtc(),
        expectedAccountId: accountId,
      );
      if (steps >= stepTarget && stepTarget > 0) {
        await _coord.recordDomainEvent(
          id: 'step-goal:$date',
          type: EventType.stepGoalCompleted,
          occurredAt: occurred,
          activityDay: date,
          syncedAt: syncedAt?.toUtc(),
          expectedAccountId: accountId,
        );
      }
      await _coord.refreshSnapshots(
        (account, now) => DomainSnapshots(
          health: Snapshot<HealthSnapshot>(
            account,
            now,
            HealthSnapshot(
              steps: steps,
              stepDay: date,
              stepTarget: stepTarget,
            ),
          ),
        ),
        expectedAccountId: accountId,
      );
    } catch (_) {}
  }

  static Future<void> onWorkoutCompleted({
    required String sessionId,
  }) async {
    try {
      await _coord.recordDomainEvent(
        id: 'workout:$sessionId',
        type: EventType.workoutCompleted,
        entityId: sessionId,
      );
    } catch (_) {}
  }

  static Future<void> onRunsSynced({required int syncedCount}) async {
    if (syncedCount <= 0) return;
    try {
      final now = DateTime.now().toUtc();
      await _coord.recordDomainEvent(
        id: 'run:sync:${now.millisecondsSinceEpoch}',
        type: EventType.runCompleted,
        occurredAt: now,
      );
    } catch (_) {}
  }

  static Future<void> onChallengeJoined({
    required String challengeId,
    String? accountId,
  }) async {
    try {
      await _coord.recordDomainEvent(
        id: 'challenge_joined:$challengeId',
        type: EventType.challengeJoined,
        entityId: challengeId,
        expectedAccountId: accountId,
      );
    } catch (_) {}
  }

  static Future<void> onChallengeProgressUpdated({
    required String challengeId,
    required String status,
    required int currentDay,
    required int durationDays,
    required int completedDays,
    String? accountId,
  }) async {
    try {
      final isCompleted = status.toUpperCase() == 'COMPLETED';
      await _coord.recordDomainEvent(
        id: 'challenge:${isCompleted ? 'completed' : 'progress'}:$challengeId:$currentDay:$completedDays',
        type: isCompleted
            ? EventType.challengeCompleted
            : EventType.challengeProgressUpdated,
        entityId: challengeId,
        expectedAccountId: accountId,
      );
      final remaining = durationDays > currentDay ? durationDays - currentDay : 0;
      await _coord.refreshSnapshots(
        (account, now) => DomainSnapshots(
          challenges: Snapshot<List<ChallengeSnapshot>>(
            account,
            now,
            <ChallengeSnapshot>[
              ChallengeSnapshot(
                id: challengeId,
                started: completedDays > 0 ? true : null,
                completed: isCompleted,
                remaining: remaining,
              ),
            ],
          ),
        ),
        expectedAccountId: accountId,
      );
    } catch (_) {}
  }

  static Future<void> onRewardClaimed({
    required String rewardId,
    required String activityType,
  }) async {
    try {
      await _coord.recordDomainEvent(
        id: 'reward_claimed:$activityType:$rewardId',
        type: EventType.rewardEarned,
        entityId: rewardId,
      );
    } catch (_) {}
  }

  static Future<void> onWalletUpdated() async {
    try {
      await _coord.recordDomainEvent(
        id: 'wallet:updated:${DateTime.now().toUtc().millisecondsSinceEpoch}',
        type: EventType.walletUpdated,
      );
    } catch (_) {}
  }

  /// Observes cart / checkout / order transitions without recalculating totals
  /// or mutating financial state.
  static Future<void> onCommerceObserved({
    required CartQuote quote,
    required bool userInteraction,
    required bool checkoutLookupSucceeded,
    CheckoutSession? session,
    bool orderConfirmed = false,
    bool verifiedFailed = false,
    required EventType eventType,
  }) async {
    try {
      final lineStrings = quote.lines
          .map((l) => '${Uri.encodeComponent(l.id)}:${l.quantity}')
          .toList()
        ..sort();
      final cartWire = CartWire(
        quote.itemCount,
        quote.quoteHash,
        lineStrings.join('|'),
      );
      CheckoutWire? checkoutWire;
      if (session != null) {
        final payment = switch (session.paymentStatus) {
          'NOT_STARTED' => PaymentState.none,
          'PAYMENT_INITIATED' || 'PAYMENT_PROCESSING' => PaymentState.pending,
          _ => session.status == CheckoutStatus.failed
              ? PaymentState.failed
              : session.orderId != null
                  ? PaymentState.succeeded
                  : PaymentState.unknown,
        };
        checkoutWire = CheckoutWire(
          session.id,
          session.orderId,
          session.expiresAt,
          payment,
          session.isOpen,
          paymentOrderId: session.paymentOrderId,
        );
      }
      await _coord.observeCommerceState(
        cart: cartWire,
        userInteraction: userInteraction,
        checkoutLookupSucceeded: checkoutLookupSucceeded,
        checkout: checkoutWire,
        supportStatus: SupportStatus.unavailable,
        orderConfirmed: orderConfirmed,
        verifiedFailed: verifiedFailed,
        triggerEvent: eventType,
        triggerEntityId: session?.id ?? quote.id,
      );
    } catch (_) {}
  }
}
