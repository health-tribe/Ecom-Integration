import '../models/models.dart';
import '../rules/context.dart';

/// Suggests an existing achievable activity, without changing any health goal,
/// adding a challenge requirement, or granting a reward. In-app suggestion only.
class DailyMission {
  final RouteTarget route;
  final String message;
  final String? entityId;
  const DailyMission(this.route, this.message, {this.entityId});
  Map<String, dynamic> toJson() =>
      {'route': route.name, 'message': message, 'entityId': entityId};
}

DailyMission? selectDailyMission(RuleContext c) {
  if (!c.config.enabled ||
      !c.config.enabledDomains.contains(Domain.health) ||
      !c.profile.preferences.allows(Domain.health, c.now)) {
    return null;
  }
  final h = c.fresh(c.snapshots.health);
  if (h?.onboardingComplete != true) return null;
  final challenges = c.fresh(c.snapshots.challenges);
  if (c.config.enabledDomains.contains(Domain.challenge) &&
      c.profile.preferences.allows(Domain.challenge, c.now) &&
      challenges != null) {
    final urgent = challenges
        .where((s) =>
            s.completed == false &&
            s.streakDeadline != null &&
            s.streakDeadline!.isAfter(c.now))
        .toList()
      ..sort((a, b) => a.streakDeadline!.compareTo(b.streakDeadline!));
    if (urgent.isNotEmpty) {
      return DailyMission(
          RouteTarget.challenge, 'Review your next challenge activity.',
          entityId: urgent.first.id);
    }
  }
  if (h?.mealDue == true) {
    return const DailyMission(RouteTarget.nutrition, 'Record your next meal.');
  }
  final target = h?.stepTarget, steps = h?.steps;
  if (h?.stepDay == c.calendar.day(c.now) &&
      target != null &&
      steps != null &&
      target > 0 &&
      steps >= 0 &&
      steps < target) {
    return const DailyMission(
        RouteTarget.steps, 'Review today’s step progress.');
  }
  return null;
}
