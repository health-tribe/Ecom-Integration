import 'dart:math' as math;
import '../core/config.dart';
import '../models/models.dart';
import '../storage/profile.dart';
import 'scheduler.dart';

class Selection {
  final Map<String, Candidate> planned;
  final Map<String, String> suppressed;
  const Selection(this.planned, this.suppressed);
}

Domain _inferDomain(String key) {
  if (key.startsWith('cart_recovery:') ||
      key.startsWith('checkout_recovery:') ||
      key.startsWith('payment_')) {
    return Domain.commerce;
  }
  if (key.startsWith('comeback:') ||
      key.startsWith('app_comeback:') ||
      key.startsWith('welcome_back:') ||
      key.startsWith('comeback_consistency:') ||
      key.startsWith('comeback_reinforced:')) {
    return Domain.comeback;
  }
  if (key.startsWith('challenge_') || key.startsWith('streak_')) {
    return Domain.challenge;
  }
  if (key.startsWith('reward_')) {
    return Domain.wallet;
  }
  if (key.startsWith('onboarding:') || key.startsWith('device_connection:')) {
    return Domain.onboarding;
  }
  return Domain.health;
}

Selection selectCandidates(List<Candidate> candidates, Profile p, DateTime now,
    EngagementConfig config, CalendarPolicy cal,
    {List<ExternalNotificationEntry> externalEntries = const []}) {
  final planned = <String, Candidate>{};
  final suppressed = <String, String>{};
  final daily = <String, int>{};
  final domainDaily = <Domain, Map<String, int>>{};
  final domainBooked = <Domain, List<DateTime>>{};
  final booked = <DateTime>[];

  for (final ext in externalEntries) {
    final t = ext.scheduledAt?.toUtc();
    if (t == null) {
      continue;
    }
    final day = cal.day(t);
    daily[day] = (daily[day] ?? 0) + 1;
    booked.add(t);
  }

  for (final e in p.handled.entries) {
    final t = e.value;
    final day = cal.day(t);
    daily[day] = (daily[day] ?? 0) + 1;
    booked.add(t);
    final domain = p.elapsed[e.key]?.domain ?? _inferDomain(e.key);
    final byDay = domainDaily.putIfAbsent(domain, () => <String, int>{});
    byDay[day] = (byDay[day] ?? 0) + 1;
    domainBooked.putIfAbsent(domain, () => <DateTime>[]).add(t);
  }

  var effectiveDailyLimit = config.dailyLimit;
  if (p.preferences.maxDailyNotifications != null) {
    effectiveDailyLimit =
        math.min(effectiveDailyLimit, p.preferences.maxDailyNotifications!);
  }
  if (config.fatigueAdaptationEnabled) {
    final anyDomainFatigued = p.consecutiveUnattributed.values
        .any((count) => count >= config.fatigueUnattributedThreshold);
    if (anyDomainFatigued) {
      effectiveDailyLimit =
          math.min(effectiveDailyLimit, config.fatigueDailyLimit);
    }
  }

  final sorted = candidates.toList()
    ..sort((a, b) {
      final priority = b.priority.compareTo(a.priority);
      if (priority != 0) {
        return priority;
      }
      final due = a.due.compareTo(b.due);
      return due != 0 ? due : a.key.compareTo(b.key);
    });

  for (final c in sorted) {
    var effectiveRoute = c.route;
    if (config.unavailableRoutes.contains(effectiveRoute)) {
      final fallback = config.routeFallbacks[effectiveRoute];
      if (fallback == null || config.unavailableRoutes.contains(fallback)) {
        suppressed[c.key] = 'destination_unavailable';
        continue;
      }
      effectiveRoute = fallback;
    }
    final horizon =
        c.domain == Domain.comeback ? config.comebackHorizon : config.horizon;
    String? reason;
    if (!config.enabled ||
        !config.enabledDomains.contains(c.domain) ||
        !p.preferences.allows(c.domain, now)) {
      reason = 'disabled';
    } else if (p.handled.containsKey(c.key)) {
      reason = 'handled';
    } else if (!c.expires.isAfter(now)) {
      reason = 'expired';
    } else if (c.due.isAfter(now.add(horizon))) {
      reason = 'outside_horizon';
    }
    if (reason != null) {
      suppressed[c.key] = reason;
      continue;
    }

    var t = c.due.isBefore(now) ? now : c.due;
    t = cal.outsideQuiet(t, config);

    final fatigueUntil = p.domainCooldownUntil[c.domain.name];
    if (config.fatigueAdaptationEnabled &&
        c.priority < 95 &&
        fatigueUntil != null &&
        fatigueUntil.isAfter(t)) {
      if (!fatigueUntil.isBefore(c.expires) ||
          fatigueUntil.isAfter(now.add(horizon))) {
        suppressed[c.key] = 'fatigue_cooldown';
        continue;
      }
      t = cal.outsideQuiet(fatigueUntil, config);
    }

    final domainLimit = config.limitForDomain(c.domain);
    final domainCooldown = config.domainCooldowns[c.domain];
    final domainTimes = domainBooked[c.domain] ?? const <DateTime>[];

    for (var attempt = 0; attempt < 64; attempt++) {
      if (!t.isBefore(c.expires) || t.isAfter(now.add(horizon))) {
        reason = 'no_slot';
        break;
      }
      final day = cal.day(t);
      final dayDomainCount = domainDaily[c.domain]?[day] ?? 0;
      if ((daily[day] ?? 0) >= effectiveDailyLimit ||
          dayDomainCount >= domainLimit) {
        t = cal.outsideQuiet(cal.shiftDays(cal.atHour(t, 0), 1), config);
        continue;
      }
      final conflicts = booked
          .where((b) => t.difference(b).abs() < config.minGap)
          .toList()
        ..sort();
      if (conflicts.isNotEmpty) {
        t = cal.outsideQuiet(conflicts.last.add(config.minGap), config);
        continue;
      }
      if (domainCooldown != null && domainCooldown > Duration.zero) {
        final domConflicts = domainTimes
            .where((b) => t.difference(b).abs() < domainCooldown)
            .toList()
          ..sort();
        if (domConflicts.isNotEmpty) {
          t = cal.outsideQuiet(domConflicts.last.add(domainCooldown), config);
          continue;
        }
      }
      break;
    }

    final finalDay = cal.day(t);
    final finalDomainCount = domainDaily[c.domain]?[finalDay] ?? 0;
    final hasDomainCooldownConflict = domainCooldown != null &&
        domainCooldown > Duration.zero &&
        domainTimes.any((b) => t.difference(b).abs() < domainCooldown);
    if (reason == null &&
        ((daily[finalDay] ?? 0) >= effectiveDailyLimit ||
            finalDomainCount >= domainLimit ||
            booked.any((b) => t.difference(b).abs() < config.minGap) ||
            hasDomainCooldownConflict ||
            !t.isBefore(c.expires) ||
            t.isAfter(now.add(horizon)))) {
      reason = 'no_slot';
    }
    if (reason != null) {
      suppressed[c.key] = reason;
      continue;
    }

    daily[finalDay] = (daily[finalDay] ?? 0) + 1;
    final byDay = domainDaily.putIfAbsent(c.domain, () => <String, int>{});
    byDay[finalDay] = (byDay[finalDay] ?? 0) + 1;
    booked.add(t);
    domainBooked.putIfAbsent(c.domain, () => <DateTime>[]).add(t);
    planned[c.key] = Candidate(
        key: c.key,
        messageId: c.messageId,
        domain: c.domain,
        priority: c.priority,
        due: t,
        expires: c.expires,
        route: effectiveRoute,
        entityId: c.entityId);
  }
  return Selection(planned, suppressed);
}
