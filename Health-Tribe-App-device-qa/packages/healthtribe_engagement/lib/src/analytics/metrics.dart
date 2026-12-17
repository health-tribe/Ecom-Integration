import '../core/config.dart';
import '../models/models.dart';
import '../storage/profile.dart';

/// Local metrics are observational. No delivery or causal conversion claim.
class AttributionWindow {
  final Duration duration;
  const AttributionWindow({this.duration = const Duration(hours: 24)});
  bool matches(DateTime opened, DateTime completed) =>
      !completed.isBefore(opened) && completed.difference(opened) <= duration;
}

class _AttributionMatch {
  final String conversionKey;
  final List<String> counters;
  const _AttributionMatch(this.conversionKey, this.counters);
}

_AttributionMatch? _matchConversion(Profile p, Candidate c, EngagementEvent e) {
  final entityMatches = c.entityId != null && c.entityId == e.entityId;
  switch (c.route) {
    case RouteTarget.nutrition:
      if (e.type == EventType.mealLogged) {
        return _AttributionMatch('health:mealLogged:${e.entityId ?? e.id}', [
          'attribution.health_action',
          if (p.healthReturnAt == e.occurredAt)
            'attribution.health_reactivated',
        ]);
      }
    case RouteTarget.running:
      if (e.type == EventType.runCompleted) {
        return _AttributionMatch('health:runCompleted:${e.entityId ?? e.id}', [
          'attribution.health_action',
          if (p.healthReturnAt == e.occurredAt)
            'attribution.health_reactivated',
        ]);
      }
    case RouteTarget.steps:
      if (e.type == EventType.stepGoalCompleted) {
        return _AttributionMatch(
            'health:stepGoalCompleted:${e.entityId ?? e.activityDay ?? e.id}', [
          'attribution.health_action',
          if (p.healthReturnAt == e.occurredAt)
            'attribution.health_reactivated',
        ]);
      }
    case RouteTarget.activity:
      if (e.meaningful) {
        return _AttributionMatch(
            'health:${e.type.name}:${e.entityId ?? e.id}', [
          'attribution.health_action',
          if (p.healthReturnAt == e.occurredAt)
            'attribution.health_reactivated',
        ]);
      }
    case RouteTarget.home:
      if (e.type == EventType.appOpened || e.type == EventType.appResumed) {
        return _AttributionMatch(
            'app_reactivated:${e.occurredAt.toIso8601String().substring(0, 10)}',
            const ['attribution.app_reactivated']);
      }
      if (e.meaningful) {
        return _AttributionMatch(
            'health:${e.type.name}:${e.entityId ?? e.id}', [
          'attribution.health_action',
          if (p.healthReturnAt == e.occurredAt)
            'attribution.health_reactivated',
        ]);
      }
    case RouteTarget.onboarding:
      if (e.type == EventType.onboardingCompleted) {
        return _AttributionMatch('onboarding:${e.entityId ?? p.accountId}',
            const ['attribution.onboarding_completed']);
      }
    case RouteTarget.healthConnection:
      if (e.type == EventType.healthDeviceConnected) {
        return _AttributionMatch('health_device:${e.entityId ?? p.accountId}',
            const ['attribution.health_device_connected']);
      }
    case RouteTarget.challenge:
      if (entityMatches &&
          const {
            EventType.challengeJoined,
            EventType.challengeStarted,
            EventType.challengeProgressUpdated,
            EventType.challengeCompleted,
            EventType.streakUpdated,
            EventType.streakRepaired
          }.contains(e.type)) {
        return _AttributionMatch(
            'challenge:${e.type.name}:${e.entityId ?? e.id}', [
          'attribution.challenge_engaged',
          if (e.type == EventType.challengeCompleted)
            'attribution.challenge_completed',
        ]);
      }
    case RouteTarget.cart:
      if (entityMatches && e.type == EventType.checkoutStarted) {
        return _AttributionMatch('cart_recovered:${e.entityId ?? e.id}',
            const ['attribution.cart_recovered']);
      }
      if (entityMatches && e.type == EventType.orderConfirmed) {
        return _AttributionMatch(
            'order_confirmed:${e.entityId ?? e.id}', const [
          'attribution.order_confirmed',
          'attribution.cart_recovered'
        ]);
      }
    case RouteTarget.checkout:
      if (entityMatches && e.type == EventType.orderConfirmed) {
        return _AttributionMatch(
            'order_confirmed:${e.entityId ?? e.id}', const [
          'attribution.order_confirmed',
          'attribution.checkout_recovered'
        ]);
      }
    case RouteTarget.paymentStatus:
      if (entityMatches && e.type == EventType.orderConfirmed) {
        return _AttributionMatch('order_confirmed:${e.entityId ?? e.id}',
            const ['attribution.order_confirmed']);
      }
    case RouteTarget.rewards:
    case RouteTarget.wallet:
      if (entityMatches && e.type == EventType.rewardRedeemed) {
        return _AttributionMatch('reward_redeemed:${e.entityId ?? e.id}',
            const ['attribution.reward_engaged']);
      }
    case RouteTarget.recap:
      if (e.meaningful) {
        return _AttributionMatch('health:${e.type.name}:${e.entityId ?? e.id}',
            const ['attribution.health_action']);
      }
  }
  return null;
}

/// Record at most one relevant post-open action per intervention and at most
/// one intervention per conversion, using entity matching for
/// commerce/challenge/reward. Temporal correlation only; never asserts causality.
void observePostOpenAction(Profile p, EngagementEvent e,
    {AttributionWindow window = const AttributionWindow()}) {
  if (e.historicalImport) {
    return;
  }
  final eligible = <MapEntry<String, DateTime>>[];
  final matches = <String, _AttributionMatch>{};
  for (final entry in p.opened.entries) {
    if (p.attributed.containsKey(entry.key) ||
        !window.matches(entry.value, e.occurredAt)) {
      continue;
    }
    final c = p.elapsed[entry.key] ?? p.scheduled[entry.key];
    if (c == null || !c.expires.isAfter(entry.value)) {
      continue;
    }
    final match = _matchConversion(p, c, e);
    if (match != null &&
        !p.attributedConversions.containsKey(match.conversionKey)) {
      eligible.add(entry);
      matches[entry.key] = match;
    }
  }
  if (eligible.isEmpty) {
    return;
  }
  eligible.sort((a, b) {
    final byTime = b.value.compareTo(a.value);
    return byTime != 0 ? byTime : a.key.compareTo(b.key);
  });
  final key = eligible.first.key;
  final chosen = matches[key]!;
  p.attributed[key] = e.occurredAt;
  p.attributedConversions[chosen.conversionKey] = key;
  p.count('intervention.observed_target_action');
  for (final counter in chosen.counters) {
    p.count(counter);
  }
  final candidate = p.elapsed[key] ?? p.scheduled[key];
  if (candidate != null) {
    p.consecutiveUnattributed[candidate.domain.name] = 0;
    p.domainCooldownUntil.remove(candidate.domain.name);
  }
}

/// Evaluates elapsed notifications whose attribution window has expired without
/// an observed attributed action, updating local fatigue adaptation state.
/// Never claims OS delivery or user ignore.
void evaluateAttributionWindowsAndFatigue(
    Profile p, DateTime now, EngagementConfig config) {
  final window = config.attributionWindow;
  for (final entry in p.elapsed.entries) {
    final key = entry.key;
    if (p.expiredAttributionWindows.containsKey(key)) {
      continue;
    }
    final c = entry.value;
    final openedAt = p.opened[key];
    final windowEnd = (openedAt ?? c.due).add(window);
    if (!now.isAfter(windowEnd)) {
      continue;
    }
    p.expiredAttributionWindows[key] = now;
    if (p.attributed.containsKey(key)) {
      p.consecutiveUnattributed[c.domain.name] = 0;
      continue;
    }
    if (c.domain == Domain.comeback &&
        ((p.appReturnAt != null && !p.appReturnAt!.isBefore(c.due)) ||
            (p.healthReturnAt != null && !p.healthReturnAt!.isBefore(c.due)))) {
      continue;
    }
    p.count('attribution.window_expired_unsuccessful');
    final streak = (p.consecutiveUnattributed[c.domain.name] ?? 0) + 1;
    p.consecutiveUnattributed[c.domain.name] = streak;
    if (config.fatigueAdaptationEnabled &&
        streak >= config.fatigueUnattributedThreshold) {
      p.domainCooldownUntil[c.domain.name] = now.add(config.fatigueCooldown);
      p.count('fatigue.reduced.${c.domain.name}');
    }
  }
}

/// Account-scoped observational analytics summary. Explicitly distinguishes
/// temporal attribution from causal impact.
Map<String, dynamic> buildAnalyticsReport(Profile p, DateTime now) {
  final scheduled = p.counters['notification.scheduled'] ?? 0;
  final opened = p.counters['notification.opened'] ?? 0;
  final destinationOpened = p.counters['notification.destination_opened'] ?? 0;
  return {
    'accountId': p.accountId,
    'attributionModel': 'observational_temporal_attribution_not_causal_impact',
    'deliveryVerification': 'unverified_by_os_scheduler_elapsed_only',
    'generatedAt': now.toUtc().toIso8601String(),
    'notificationResponse': {
      'scheduled': scheduled,
      'dueElapsed': p.counters['notification.due_elapsed'] ?? 0,
      'cancelled': p.counters['notification.cancelled'] ?? 0,
      'opened': opened,
      'destinationOpened': destinationOpened,
      'observedOpenPerScheduled': scheduled > 0 ? opened / scheduled : 0.0,
      'unsuccessfulAttributionWindows':
          p.counters['attribution.window_expired_unsuccessful'] ?? 0,
    },
    'conversions': {
      'recoveredCarts': p.counters['attribution.cart_recovered'] ?? 0,
      'recoveredCheckouts': p.counters['attribution.checkout_recovered'] ?? 0,
      'confirmedOrdersAfterIntervention':
          p.counters['attribution.order_confirmed'] ?? 0,
      'appReactivations': p.counters['comeback.app_return'] ?? 0,
      'attributedAppReactivations':
          p.counters['attribution.app_reactivated'] ?? 0,
      'meaningfulHealthReactivations':
          p.counters['comeback.health_return'] ?? 0,
      'attributedHealthReactivations':
          p.counters['attribution.health_reactivated'] ?? 0,
      'challengeEngagements': p.counters['attribution.challenge_engaged'] ?? 0,
      'rewardEngagements': p.counters['attribution.reward_engaged'] ?? 0,
      'attributedTargetActions':
          p.counters['intervention.observed_target_action'] ?? 0,
    },
    'fatigue': {
      'consecutiveUnattributedByDomain':
          Map<String, int>.from(p.consecutiveUnattributed),
      'activeDomainCooldowns': p.domainCooldownUntil.map(
          (k, v) => MapEntry(k, v.isAfter(now) ? v.toIso8601String() : null))
        ..removeWhere((_, v) => v == null),
    },
  };
}
