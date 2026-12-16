import '../models/models.dart';
import '../personalization/preferred_time.dart';
import '../rules/context.dart';
import 'comeback.dart';

/// App return and health return have independent anchors. When both are absent,
/// health comeback owns the campaign to avoid parallel reminders.
class AppComebackRule implements EngagementRule {
  @override
  List<Candidate> evaluate(RuleContext c) {
    final last = c.profile.lastOpen;
    final health = c.profile.lastHealth;
    final out = <Candidate>[];
    final destination = selectPersonalisedReturnDestination(
      c.profile,
      c.snapshots,
      c.now,
      c.config,
      c.calendar,
      fallback: RouteTarget.home,
    );

    // Welcome-back intervention after >= 2 days of app inactivity, cancelled
    // automatically once a confirmed meaningful health activity is completed.
    final appReturnAt = c.profile.appReturnAt;
    if (appReturnAt != null &&
        c.calendar.daysBetween(appReturnAt, c.now) <= 1 &&
        (health == null || health.isBefore(appReturnAt))) {
      out.add(c.candidate(
          'welcome_back',
          '${appReturnAt.millisecondsSinceEpoch}',
          Domain.comeback,
          62,
          appReturnAt.add(const Duration(hours: 2)),
          appReturnAt.add(const Duration(hours: 24)),
          destination,
          messageId: 'welcome_back'));
    }

    if (last == null ||
        (health != null && c.calendar.daysBetween(last, health) < 2)) {
      return out;
    }

    final days = c.config.comebackDays.toList()..sort();
    for (var i = 0; i < days.length; i++) {
      final due = c.calendar.shiftDays(
          c.calendar.atHour(last, preferredHour(c.profile)), days[i]);
      final expiry = c.calendar.shiftDays(
          c.calendar.atHour(last, preferredHour(c.profile)),
          i + 1 < days.length ? days[i + 1] : days[i] + 7);
      out.add(c.candidate(
          'app_comeback',
          '${last.millisecondsSinceEpoch}:${days[i]}',
          Domain.comeback,
          54,
          due,
          expiry,
          destination,
          messageId: 'app_comeback'));
    }
    return out;
  }
}
