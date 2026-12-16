import 'models.dart';

/// Normalized host data, not a wire schema. Null means unknown, never false.
class Snapshot<T> {
  final String accountId;
  final DateTime observedAt;
  final T value;
  const Snapshot(this.accountId, this.observedAt, this.value);
  bool fresh(String account, DateTime now, Duration ttl) =>
      accountId == account &&
      !observedAt.isAfter(now) &&
      now.difference(observedAt) <= ttl;
}

class HealthSnapshot {
  final bool? onboardingComplete, deviceConnected;
  final int? steps, stepTarget;
  final String? stepDay;
  final bool? mealDue;
  const HealthSnapshot(
      {this.onboardingComplete,
      this.deviceConnected,
      this.steps,
      this.stepTarget,
      this.stepDay,
      this.mealDue});
}

class ChallengeSnapshot {
  final String id;
  final DateTime? joinedAt, deadline, streakDeadline;
  final bool? started, completed, repairEligible;
  final int? remaining;
  const ChallengeSnapshot(
      {required this.id,
      this.joinedAt,
      this.deadline,
      this.streakDeadline,
      this.started,
      this.completed,
      this.repairEligible,
      this.remaining});
}

class WalletSnapshot {
  final String? eligibilityId;
  final bool? redeemable;
  final int? silver, gold;
  const WalletSnapshot(
      {this.eligibilityId, this.redeemable, this.silver, this.gold});
}

class CommerceSnapshot {
  final String? cartId, cartRevision, checkoutId, paymentAttemptId;
  final int? itemCount;
  final DateTime? lastCartInteraction, checkoutStartedAt, checkoutExpiresAt;
  final PaymentState payment;
  final bool? orderConfirmed, unresolvedSupport;
  final SupportStatus? supportStatus;
  const CommerceSnapshot(
      {this.cartId,
      this.cartRevision,
      this.checkoutId,
      this.paymentAttemptId,
      this.itemCount,
      this.lastCartInteraction,
      this.checkoutStartedAt,
      this.checkoutExpiresAt,
      this.payment = PaymentState.unknown,
      this.orderConfirmed,
      this.unresolvedSupport,
      this.supportStatus});

  SupportStatus get effectiveSupportStatus {
    if (supportStatus != null) {
      return supportStatus!;
    }
    if (unresolvedSupport == true) {
      return SupportStatus.unresolvedComplaint;
    }
    if (unresolvedSupport == false) {
      return SupportStatus.clear;
    }
    return SupportStatus.unknown;
  }
}

class DomainSnapshots {
  final Snapshot<HealthSnapshot>? health;
  final Snapshot<List<ChallengeSnapshot>>? challenges;
  final Snapshot<WalletSnapshot>? wallet;
  final Snapshot<CommerceSnapshot>? commerce;
  const DomainSnapshots(
      {this.health, this.challenges, this.wallet, this.commerce});
}
