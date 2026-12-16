import '../models/models.dart';
import 'context.dart';
import '../personalization/preferred_time.dart';

DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

class HealthRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final s = c.fresh(c.snapshots.health);
    if (s == null) return [];
    final healthFreshUntil =
        c.snapshots.health!.observedAt.add(c.config.freshness);
    final day = c.calendar.day(c.now);
    final end = _earlier(
        c.calendar.shiftDays(c.calendar.atHour(c.now, 0), 1), healthFreshUntil);
    final start = c.calendar.atHour(c.now, preferredHour(c.profile));
    final out = <Candidate>[];
    if (s.onboardingComplete == false && c.profile.firstOpen != null) {
      final a = c.profile.firstOpen!;
      for (final h in [2, 24]) {
        out.add(c.candidate(
            'onboarding',
            '${a.millisecondsSinceEpoch}:$h',
            Domain.onboarding,
            78,
            a.add(Duration(hours: h)),
            a.add(Duration(hours: h == 2 ? 24 : 72)),
            RouteTarget.onboarding));
      }
    }
    if (s.deviceConnected == false) {
      out.add(c.candidate('device_connection', day, Domain.onboarding, 45,
          start, end, RouteTarget.healthConnection));
    }
    if (s.onboardingComplete == true &&
        c.profile.lastHealth == null &&
        c.profile.firstOpen != null) {
      final a = c.profile.firstOpen!;
      out.add(c.candidate(
          'first_activity',
          '${a.millisecondsSinceEpoch}',
          Domain.health,
          72,
          a.add(const Duration(days: 1)),
          a.add(const Duration(days: 4)),
          RouteTarget.activity));
    }
    if (s.mealDue == true) {
      out.add(c.candidate('meal_due', day, Domain.health, 60, start, end,
          RouteTarget.nutrition));
    }
    final target = s.stepTarget;
    final steps = s.steps;
    if (s.stepDay == day &&
        target != null &&
        target > 0 &&
        steps != null &&
        steps >= target * 0.8 &&
        steps < target) {
      out.add(c.candidate('step_proximity', day, Domain.health, 63, start, end,
          RouteTarget.steps));
    }
    return out;
  }
}

class ChallengeRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final list = c.fresh(c.snapshots.challenges);
    if (list == null) return [];
    final out = <Candidate>[];
    for (final s in list) {
      if (s.completed != false) continue;
      final end = s.deadline;
      if (end != null && !end.isAfter(c.now)) continue;
      if (s.started == false &&
          s.joinedAt != null &&
          !s.joinedAt!.isAfter(c.now)) {
        final due = s.joinedAt!.add(const Duration(days: 1));
        out.add(c.candidate('challenge_start', s.id, Domain.challenge, 75, due,
            end ?? due.add(const Duration(days: 2)), RouteTarget.challenge,
            entityId: s.id));
      }
      if (end != null) {
        out.add(c.candidate(
            'challenge_deadline',
            '${s.id}:${end.millisecondsSinceEpoch}',
            Domain.challenge,
            85,
            end.subtract(const Duration(days: 1)),
            end,
            RouteTarget.challenge,
            entityId: s.id));
      }
      final streak = s.streakDeadline;
      if (streak != null && streak.isAfter(c.now)) {
        out.add(c.candidate(
            'streak_risk',
            '${s.id}:${streak.millisecondsSinceEpoch}',
            Domain.challenge,
            90,
            streak.subtract(const Duration(hours: 4)),
            streak,
            RouteTarget.challenge,
            entityId: s.id));
      }
      if (s.repairEligible == true) {
        final repairEnd = _earlier(c.now.add(const Duration(hours: 6)),
            c.snapshots.challenges!.observedAt.add(c.config.freshness));
        if (c.now.isBefore(repairEnd)) {
          out.add(c.candidate(
              'streak_repair',
              '${s.id}:${c.calendar.day(c.now)}',
              Domain.challenge,
              82,
              c.now,
              repairEnd,
              RouteTarget.challenge,
              entityId: s.id));
        }
      }
    }
    return out;
  }
}

class WalletRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final s = c.fresh(c.snapshots.wallet);
    if (s == null || s.redeemable != true || s.eligibilityId == null) return [];
    final freshUntil = c.snapshots.wallet!.observedAt.add(c.config.freshness);
    final expires = _earlier(c.now.add(const Duration(hours: 12)), freshUntil);
    if (!expires.isAfter(c.now)) return [];
    return [
      c.candidate('reward_available', s.eligibilityId!, Domain.wallet, 65,
          c.now, expires, RouteTarget.rewards,
          entityId: s.eligibilityId)
    ];
  }
}

class MilestoneRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final out = <Candidate>[];
    for (final e in c.profile.milestones.entries) {
      final domain = e.key.contains('challengeCompleted')
          ? Domain.challenge
          : Domain.wallet;
      out.add(c.candidate(
          'achievement',
          e.key,
          domain,
          40,
          e.value,
          e.value.add(const Duration(days: 2)),
          domain == Domain.wallet ? RouteTarget.wallet : RouteTarget.challenge,
          messageId: 'milestone'));
    }
    final local = c.calendar.local(c.now);
    if (local.weekday == DateTime.sunday &&
        c.profile.healthDays.values
            .any((d) => c.calendar.daysBetween(d, c.now) < 7)) {
      final start = c.calendar.atHour(c.now, 18);
      out.add(c.candidate(
          'weekly_recap',
          c.calendar.day(c.now),
          Domain.health,
          35,
          start,
          c.calendar.shiftDays(c.calendar.atHour(c.now, 0), 1),
          RouteTarget.recap));
    }
    return out;
  }
}
