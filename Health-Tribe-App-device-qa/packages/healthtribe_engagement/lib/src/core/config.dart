import '../models/models.dart';

class EngagementConfig {
  final bool enabled;
  final Set<Domain> enabledDomains;
  final int dailyLimit,
      commerceLimit,
      quietStart,
      quietEnd,
      historyDays,
      maxEvents,
      fatigueUnattributedThreshold,
      fatigueDailyLimit,
      maxPendingPlatform;
  final Duration minGap,
      freshness,
      horizon,
      comebackHorizon,
      attributionWindow,
      fatigueCooldown;
  final List<int> cartHours, comebackDays;
  final Map<String, int> priorities;
  final bool suppressCommerceOnUnknownSupport,
      allowNeutralCartRecoveryWhenSupportUnavailable,
      fatigueAdaptationEnabled;
  final Map<Domain, int> domainDailyLimits;
  final Map<Domain, Duration> domainCooldowns;
  final Set<RouteTarget> unavailableRoutes;
  final Map<RouteTarget, RouteTarget> routeFallbacks;
  const EngagementConfig(
      {this.enabled = false,
      this.enabledDomains = const {
        Domain.onboarding,
        Domain.health,
        Domain.challenge,
        Domain.wallet,
        Domain.commerce,
        Domain.comeback
      },
      this.dailyLimit = 2,
      this.commerceLimit = 1,
      this.quietStart = 21,
      this.quietEnd = 8,
      this.historyDays = 30,
      this.maxEvents = 4096,
      this.minGap = const Duration(hours: 4),
      this.freshness = const Duration(hours: 24),
      this.horizon = const Duration(days: 7),
      this.comebackHorizon = const Duration(days: 37),
      this.cartHours = const [2, 24, 72],
      this.comebackDays = const [2, 4, 7, 14, 30],
      this.priorities = const {},
      this.suppressCommerceOnUnknownSupport = true,
      this.allowNeutralCartRecoveryWhenSupportUnavailable = false,
      this.fatigueAdaptationEnabled = true,
      this.fatigueUnattributedThreshold = 3,
      this.fatigueDailyLimit = 1,
      this.fatigueCooldown = const Duration(days: 2),
      this.attributionWindow = const Duration(hours: 24),
      this.maxPendingPlatform = 60,
      this.domainDailyLimits = const {},
      this.domainCooldowns = const {},
      this.unavailableRoutes = const {},
      this.routeFallbacks = const {}});
  void validate() {
    if (dailyLimit < 1 ||
        commerceLimit < 0 ||
        quietStart < 0 ||
        quietStart > 23 ||
        quietEnd < 0 ||
        quietEnd > 23 ||
        historyDays < 30 ||
        maxEvents < 100 ||
        minGap.isNegative ||
        freshness <= Duration.zero ||
        horizon <= Duration.zero ||
        comebackHorizon <= Duration.zero ||
        attributionWindow <= Duration.zero ||
        fatigueUnattributedThreshold < 1 ||
        fatigueDailyLimit < 1 ||
        fatigueCooldown.isNegative ||
        maxPendingPlatform < 1 ||
        domainDailyLimits.values.any((v) => v < 0) ||
        domainCooldowns.values.any((v) => v.isNegative) ||
        routeFallbacks.entries.any((e) => e.key == e.value) ||
        cartHours.any((x) => x <= 0) ||
        comebackDays.any((x) => x <= 0) ||
        cartHours.toSet().length != cartHours.length ||
        comebackDays.toSet().length != comebackDays.length) {
      throw ArgumentError('Invalid engagement configuration');
    }
  }

  factory EngagementConfig.fromJson(Map<String, dynamic> j) {
    if (j['version'] != 1) {
      throw const FormatException('Unsupported rule configuration');
    }
    int number(String key, int fallback) {
      final v = j[key];
      if (v == null) return fallback;
      if (v is! int) throw FormatException('Invalid $key');
      return v;
    }

    List<int> sequence(String key, List<int> fallback) =>
        j[key] == null ? fallback : List<int>.from(j[key] as List);
    final domainLimits = <Domain, int>{};
    if (j['domainDailyLimits'] is Map) {
      (j['domainDailyLimits'] as Map).forEach((k, v) {
        domainLimits[Domain.values.byName(k as String)] = v as int;
      });
    }
    final domainCooldownMap = <Domain, Duration>{};
    if (j['domainCooldownHours'] is Map) {
      (j['domainCooldownHours'] as Map).forEach((k, v) {
        domainCooldownMap[Domain.values.byName(k as String)] =
            Duration(hours: v as int);
      });
    }
    final unavailableRoutesSet = j['unavailableRoutes'] == null
        ? const <RouteTarget>{}
        : (j['unavailableRoutes'] as List)
            .map((v) => RouteTarget.values.byName(v as String))
            .toSet();
    final routeFallbacksMap = <RouteTarget, RouteTarget>{};
    if (j['routeFallbacks'] is Map) {
      (j['routeFallbacks'] as Map).forEach((k, v) {
        routeFallbacksMap[RouteTarget.values.byName(k as String)] =
            RouteTarget.values.byName(v as String);
      });
    }
    final c = EngagementConfig(
        enabled: j['enabled'] as bool? ?? false,
        dailyLimit: number('dailyLimit', 2),
        commerceLimit: number('commerceLimit', 1),
        quietStart: number('quietStart', 21),
        quietEnd: number('quietEnd', 8),
        historyDays: number('historyDays', 30),
        maxEvents: number('maxEvents', 4096),
        minGap: Duration(minutes: number('minGapMinutes', 240)),
        freshness: Duration(hours: number('freshnessHours', 24)),
        horizon: Duration(days: number('horizonDays', 7)),
        comebackHorizon: Duration(days: number('comebackHorizonDays', 37)),
        cartHours: sequence('cartHours', const [2, 24, 72]),
        comebackDays: sequence('comebackDays', const [2, 4, 7, 14, 30]),
        enabledDomains: j['enabledDomains'] == null
            ? const {
                Domain.onboarding,
                Domain.health,
                Domain.challenge,
                Domain.wallet,
                Domain.commerce,
                Domain.comeback
              }
            : (j['enabledDomains'] as List)
                .map((v) => Domain.values.byName(v as String))
                .toSet(),
        priorities: j['priorities'] == null
            ? const {}
            : Map<String, int>.from(j['priorities'] as Map),
        suppressCommerceOnUnknownSupport:
            j['suppressCommerceOnUnknownSupport'] as bool? ?? true,
        allowNeutralCartRecoveryWhenSupportUnavailable:
            j['allowNeutralCartRecoveryWhenSupportUnavailable'] as bool? ??
                false,
        fatigueAdaptationEnabled:
            j['fatigueAdaptationEnabled'] as bool? ?? true,
        fatigueUnattributedThreshold: number('fatigueUnattributedThreshold', 3),
        fatigueDailyLimit: number('fatigueDailyLimit', 1),
        fatigueCooldown: Duration(hours: number('fatigueCooldownHours', 48)),
        attributionWindow:
            Duration(hours: number('attributionWindowHours', 24)),
        maxPendingPlatform: number('maxPendingPlatform', 60),
        domainDailyLimits: domainLimits,
        domainCooldowns: domainCooldownMap,
        unavailableRoutes: unavailableRoutesSet,
        routeFallbacks: routeFallbacksMap);
    c.validate();
    return c;
  }
  int priority(String key, int fallback) => priorities[key] ?? fallback;
  int limitForDomain(Domain domain) =>
      domainDailyLimits[domain] ??
      (domain == Domain.commerce ? commerceLimit : dailyLimit);
}

/// Inject calendar policy. Fixed offset for deterministic IST tests; host should
/// replace this with timezone-aware local calendar logic for other regions.
class CalendarPolicy {
  final Duration offset;
  const CalendarPolicy({this.offset = const Duration(hours: 5, minutes: 30)});
  DateTime local(DateTime t) => t.toUtc().add(offset);
  String day(DateTime t) => local(t).toIso8601String().substring(0, 10);
  int daysBetween(DateTime a, DateTime b) =>
      DateTime.parse('${day(b)}T00:00:00Z')
          .difference(DateTime.parse('${day(a)}T00:00:00Z'))
          .inDays;
  DateTime atHour(DateTime t, int hour) =>
      DateTime.utc(local(t).year, local(t).month, local(t).day, hour)
          .subtract(offset);
  DateTime shiftDays(DateTime instant, int days) =>
      instant.add(Duration(days: days));
  DateTime outsideQuiet(DateTime t, EngagementConfig c) {
    final h = local(t).hour;
    if (c.quietStart == c.quietEnd) return t;
    final overnight = c.quietStart > c.quietEnd;
    final quiet = overnight
        ? (h >= c.quietStart || h < c.quietEnd)
        : (h >= c.quietStart && h < c.quietEnd);
    if (!quiet) return t;
    return shiftDays(
        atHour(t, c.quietEnd), overnight && h >= c.quietStart ? 1 : 0);
  }
}
