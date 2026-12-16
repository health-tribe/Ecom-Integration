import '../models/models.dart';

class Profile {
  final String accountId;
  DateTime? firstOpen,
      lastOpen,
      lastHealth,
      previousOpen,
      appReturnAt,
      healthReturnAt,
      firstActivityAfterInactivityAt,
      consistencyCompletedAt;
  int? appReturnGapDays, healthReturnGapDays;
  Lifecycle lifecycle = Lifecycle.unknown;
  Preferences preferences = const Preferences();
  final Map<String, DateTime> eventIds = {},
      healthDays = {},
      handled = {},
      opened = {},
      destinationOpened = {},
      expiredAttributionWindows = {},
      milestones = {},
      attributed = {},
      domainCooldownUntil = {};
  final Map<String, String> attributedConversions = {};
  final Map<String, int> counters = {},
      activityHours = {},
      consecutiveUnattributed = {};
  final Map<String, Candidate> scheduled = {}, elapsed = {};
  final List<String> cancellationHistory = [];

  Profile(this.accountId);

  void count(String key) {
    counters[key] = (counters[key] ?? 0) + 1;
  }

  void recordCancellation(String entry) {
    cancellationHistory.add(entry);
    if (cancellationHistory.length > 50) {
      cancellationHistory.removeAt(0);
    }
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'accountId': accountId,
        'firstOpen': firstOpen?.toIso8601String(),
        'lastOpen': lastOpen?.toIso8601String(),
        'lastHealth': lastHealth?.toIso8601String(),
        'previousOpen': previousOpen?.toIso8601String(),
        'appReturnAt': appReturnAt?.toIso8601String(),
        'healthReturnAt': healthReturnAt?.toIso8601String(),
        'firstActivityAfterInactivityAt':
            firstActivityAfterInactivityAt?.toIso8601String(),
        'consistencyCompletedAt': consistencyCompletedAt?.toIso8601String(),
        'appReturnGapDays': appReturnGapDays,
        'healthReturnGapDays': healthReturnGapDays,
        'lifecycle': lifecycle.name,
        'preferences': preferences.toJson(),
        'eventIds': _encode(eventIds),
        'healthDays': _encode(healthDays),
        'handled': _encode(handled),
        'opened': _encode(opened),
        'destinationOpened': _encode(destinationOpened),
        'expiredAttributionWindows': _encode(expiredAttributionWindows),
        'attributed': _encode(attributed),
        'attributedConversions': attributedConversions,
        'milestones': _encode(milestones),
        'counters': counters,
        'activityHours': activityHours,
        'consecutiveUnattributed': consecutiveUnattributed,
        'domainCooldownUntil': _encode(domainCooldownUntil),
        'scheduled': scheduled.map((k, v) => MapEntry(k, v.toJson())),
        'elapsed': elapsed.map((k, v) => MapEntry(k, v.toJson())),
        'cancellationHistory': cancellationHistory,
      };

  static Map<String, String> _encode(Map<String, DateTime> m) =>
      m.map((k, v) => MapEntry(k, v.toIso8601String()));

  factory Profile.fromJson(Map<String, dynamic> j) {
    if (j['version'] != 1) {
      throw const FormatException('Unsupported profile version');
    }
    final p = Profile(j['accountId'] as String);
    DateTime? date(String k) => DateTime.tryParse(j[k] as String? ?? '');
    p.firstOpen = date('firstOpen');
    p.lastOpen = date('lastOpen');
    p.lastHealth = date('lastHealth');
    p.previousOpen = date('previousOpen');
    p.appReturnAt = date('appReturnAt');
    p.healthReturnAt = date('healthReturnAt');
    p.firstActivityAfterInactivityAt = date('firstActivityAfterInactivityAt');
    p.consistencyCompletedAt = date('consistencyCompletedAt');
    p.appReturnGapDays = j['appReturnGapDays'] as int?;
    p.healthReturnGapDays = j['healthReturnGapDays'] as int?;
    p.lifecycle = Lifecycle.values.byName(j['lifecycle'] as String);
    p.preferences = Preferences.fromJson(
        Map<String, dynamic>.from(j['preferences'] as Map));
    void dates(String k, Map<String, DateTime> dest) {
      final raw = j[k];
      if (raw is Map) {
        raw.forEach((a, b) => dest[a as String] = DateTime.parse(b as String));
      }
    }

    dates('eventIds', p.eventIds);
    dates('healthDays', p.healthDays);
    dates('handled', p.handled);
    dates('opened', p.opened);
    dates('destinationOpened', p.destinationOpened);
    dates('expiredAttributionWindows', p.expiredAttributionWindows);
    dates('attributed', p.attributed);
    dates('milestones', p.milestones);
    dates('domainCooldownUntil', p.domainCooldownUntil);
    if (j['attributedConversions'] is Map) {
      p.attributedConversions
          .addAll(Map<String, String>.from(j['attributedConversions'] as Map));
    }
    p.counters.addAll(Map<String, int>.from(j['counters'] as Map));
    p.activityHours.addAll(Map<String, int>.from(j['activityHours'] as Map));
    if (j['consecutiveUnattributed'] is Map) {
      p.consecutiveUnattributed
          .addAll(Map<String, int>.from(j['consecutiveUnattributed'] as Map));
    }
    (j['scheduled'] as Map).forEach((k, v) => p.scheduled[k as String] =
        Candidate.fromJson(Map<String, dynamic>.from(v as Map)));
    (j['elapsed'] as Map).forEach((k, v) => p.elapsed[k as String] =
        Candidate.fromJson(Map<String, dynamic>.from(v as Map)));
    if (j['cancellationHistory'] is List) {
      p.cancellationHistory
          .addAll(List<String>.from(j['cancellationHistory'] as List));
    }
    return p;
  }
}
