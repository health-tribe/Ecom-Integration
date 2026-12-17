import '../core/config.dart';
import '../models/models.dart';
import '../models/snapshots.dart';
import '../personalization/preferred_time.dart';
import '../rules/context.dart';
import '../storage/profile.dart';

/// Chooses the user's most relevant return destination from confirmed activity
/// history and fresh domain snapshots without inventing unsupported paths.
RouteTarget selectPersonalisedReturnDestination(
  Profile p,
  DomainSnapshots snapshots,
  DateTime now,
  EngagementConfig config,
  CalendarPolicy calendar, {
  RouteTarget fallback = RouteTarget.activity,
}) {
  final healthSnap = snapshots.health;
  if (healthSnap != null &&
      healthSnap.fresh(p.accountId, now, config.freshness)) {
    if (healthSnap.value.onboardingComplete == false) {
      return RouteTarget.onboarding;
    }
    if (healthSnap.value.deviceConnected == false) {
      return RouteTarget.healthConnection;
    }
  }
  final meal = p.counters['activity.mealLogged'] ?? 0;
  final run = p.counters['activity.runCompleted'] ?? 0;
  final step = p.counters['activity.stepGoalCompleted'] ?? 0;
  final workout = p.counters['activity.workoutCompleted'] ?? 0;
  final water = p.counters['activity.waterLogged'] ?? 0;
  final meditation = p.counters['activity.meditationCompleted'] ?? 0;
  if (meal > 0 && meal >= run && meal >= step && meal >= workout) {
    return RouteTarget.nutrition;
  }
  if (run > 0 && run >= step && run >= workout) {
    return RouteTarget.running;
  }
  if (step > 0 && step >= workout) {
    return RouteTarget.steps;
  }
  if (workout > 0 || water > 0 || meditation > 0) {
    return RouteTarget.activity;
  }
  final challenges = snapshots.challenges;
  if (challenges != null &&
      challenges.fresh(p.accountId, now, config.freshness)) {
    if (challenges.value.any((c) => c.completed == false)) {
      return RouteTarget.challenge;
    }
  }
  return fallback;
}

class ComebackRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final p = c.profile;
    final anchor = p.lastHealth;
    final out = <Candidate>[];
    final preferred = preferredHour(p);
    final route = selectPersonalisedReturnDestination(
      p,
      c.snapshots,
      c.now,
      c.config,
      c.calendar,
      fallback: RouteTarget.activity,
    );

    if (anchor != null &&
        !(p.lastOpen != null &&
            c.calendar.daysBetween(p.lastOpen!, anchor) >= 2)) {
      final days = c.config.comebackDays.toList()..sort();
      for (var i = 0; i < days.length; i++) {
        final d = days[i];
        final due =
            c.calendar.shiftDays(c.calendar.atHour(anchor, preferred), d);
        final end = c.calendar.shiftDays(c.calendar.atHour(anchor, preferred),
            i + 1 < days.length ? days[i + 1] : d + 7);
        out.add(c.candidate('comeback', '${anchor.millisecondsSinceEpoch}:$d',
            Domain.comeback, 55, due, end, route,
            messageId: d >= 30
                ? 'comeback_fresh'
                : d >= 7
                    ? 'comeback_return'
                    : 'comeback_gentle'));
      }
    }

    // Three-day consistency reinforcement after meaningful health return.
    final returnAt = p.healthReturnAt;
    if (returnAt != null &&
        anchor != null &&
        !anchor.isBefore(returnAt) &&
        c.calendar.daysBetween(anchor, c.now) < 2) {
      final returnDay = c.calendar.day(returnAt);
      final activeSinceReturn = p.healthDays.entries
          .where((e) => !e.value.isBefore(returnAt) || e.key == returnDay)
          .map((e) => e.key)
          .toSet();
      final daysSinceReturn = c.calendar.daysBetween(returnAt, c.now);
      if (p.consistencyCompletedAt != null &&
          c.calendar.daysBetween(p.consistencyCompletedAt!, c.now) <= 2) {
        out.add(c.candidate(
            'comeback_reinforced',
            '${returnAt.millisecondsSinceEpoch}',
            Domain.comeback,
            59,
            p.consistencyCompletedAt!,
            p.consistencyCompletedAt!.add(const Duration(days: 2)),
            RouteTarget.recap,
            messageId: 'comeback_reinforced'));
      } else if (p.consistencyCompletedAt == null &&
          daysSinceReturn >= 0 &&
          daysSinceReturn <= 3 &&
          activeSinceReturn.length < 3) {
        final todayLogged = p.healthDays.containsKey(c.calendar.day(c.now));
        final nextStep = activeSinceReturn.length + 1;
        final targetDayInstant =
            todayLogged ? c.calendar.shiftDays(c.now, 1) : c.now;
        final due = c.calendar.atHour(targetDayInstant, preferred);
        final expires =
            c.calendar.shiftDays(c.calendar.atHour(targetDayInstant, 0), 1);
        out.add(c.candidate(
            'comeback_consistency',
            '${returnAt.millisecondsSinceEpoch}:$nextStep',
            Domain.comeback,
            58,
            due,
            expires,
            route,
            messageId: nextStep <= 2
                ? 'comeback_consistency_2'
                : 'comeback_consistency_3'));
      }
    }

    return out;
  }
}
