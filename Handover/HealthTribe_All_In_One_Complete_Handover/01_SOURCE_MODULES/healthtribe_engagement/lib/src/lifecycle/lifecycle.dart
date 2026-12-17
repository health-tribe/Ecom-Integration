import '../core/config.dart';
import '../models/models.dart';
import '../storage/profile.dart';

Risk classifyRisk(DateTime? last, DateTime now, CalendarPolicy cal) {
  if (last == null) return Risk.unknown;
  final d = cal.daysBetween(last, now);
  return d < 2
      ? Risk.active
      : d < 4
          ? Risk.slipping
          : d < 7
              ? Risk.atRisk
              : d < 30
                  ? Risk.dormant
                  : Risk.inactive;
}

Lifecycle classifyLifecycle(Profile p, DateTime now, CalendarPolicy cal) {
  final last = p.lastOpen;
  if (last == null) return Lifecycle.unknown;
  final gap = cal.daysBetween(last, now);
  if (gap >= 30) return Lifecycle.dormant;
  if (gap >= 7) return Lifecycle.atRiskMonthly;
  if (gap >= 2) return Lifecycle.atRiskWeekly;
  if (p.previousOpen != null && gap == 0) {
    final previousGap = cal.daysBetween(p.previousOpen!, last);
    if (previousGap >= 30) return Lifecycle.resurrected;
    if (previousGap >= 7) return Lifecycle.reactivated;
  }
  if (p.firstOpen != null && cal.daysBetween(p.firstOpen!, now) == 0) {
    return Lifecycle.newUser;
  }
  return Lifecycle.current;
}
