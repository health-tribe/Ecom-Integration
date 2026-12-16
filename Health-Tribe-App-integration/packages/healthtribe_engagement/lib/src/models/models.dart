enum Domain {
  onboarding,
  health,
  challenge,
  wallet,
  commerce,
  comeback,
  social
}

enum EventType {
  appOpened,
  appResumed,
  appBackgrounded,
  onboardingStarted,
  onboardingCompleted,
  profileUpdated,
  healthDeviceConnected,
  healthDeviceDisconnected,
  mealLogged,
  mealUpdated,
  mealDeleted,
  stepsSynced,
  stepGoalCompleted,
  runCompleted,
  workoutCompleted,
  waterLogged,
  meditationCompleted,
  sleepSynced,
  challengeJoined,
  challengeStarted,
  challengeProgressUpdated,
  challengeCompleted,
  challengeExpired,
  streakUpdated,
  streakBroken,
  streakRepaired,
  walletUpdated,
  rewardEarned,
  rewardEligibilityUpdated,
  rewardRedeemed,
  xpUpdated,
  rankUpgraded,
  productViewed,
  productSaved,
  cartUpdated,
  cartEmptied,
  checkoutStarted,
  checkoutUpdated,
  paymentPending,
  paymentFailed,
  paymentSucceeded,
  orderConfirmed,
  orderCancelled,
  supportCaseUpdated,
  shareInitiated,
  referralInitiated,
  socialCampaignOpened,
  communityActivity
}

enum Lifecycle {
  unknown,
  newUser,
  current,
  atRiskWeekly,
  atRiskMonthly,
  dormant,
  reactivated,
  resurrected
}

enum Risk { unknown, active, slipping, atRisk, dormant, inactive }

enum PaymentState { unknown, none, pending, failed, succeeded }

enum SupportStatus {
  unknown,
  unavailable,
  lookupFailed,
  unresolvedComplaint,
  clear
}

enum CartState { unknown, empty, active, abandoned, recovered, expired }

enum RouteTarget {
  onboarding,
  nutrition,
  steps,
  running,
  activity,
  challenge,
  wallet,
  rewards,
  cart,
  checkout,
  paymentStatus,
  recap,
  home,
  healthConnection
}

class EngagementEvent {
  final String id, accountId;
  final EventType type;
  final DateTime occurredAt;
  final String? entityId;
  // The only accepted activity date is an explicit local calendar day.
  final String? activityDay;
  // Optional sync timestamp kept strictly separate from occurredAt (activity time).
  final DateTime? syncedAt;
  final bool historicalImport;
  const EngagementEvent(
      {required this.id,
      required this.accountId,
      required this.type,
      required this.occurredAt,
      this.entityId,
      this.activityDay,
      this.syncedAt,
      this.historicalImport = false});
  bool get meaningful => const {
        EventType.mealLogged,
        EventType.stepGoalCompleted,
        EventType.runCompleted,
        EventType.workoutCompleted,
        EventType.waterLogged,
        EventType.meditationCompleted
      }.contains(type);
}

class Candidate {
  final String key, messageId;
  final Domain domain;
  final int priority;
  final DateTime due, expires;
  final RouteTarget route;
  final String? entityId;
  const Candidate(
      {required this.key,
      required this.messageId,
      required this.domain,
      required this.priority,
      required this.due,
      required this.expires,
      required this.route,
      this.entityId});
  Map<String, dynamic> toJson() => {
        'key': key,
        'messageId': messageId,
        'domain': domain.name,
        'priority': priority,
        'due': due.toIso8601String(),
        'expires': expires.toIso8601String(),
        'route': route.name,
        'entityId': entityId
      };
  factory Candidate.fromJson(Map<String, dynamic> j) => Candidate(
      key: j['key'] as String,
      messageId: j['messageId'] as String,
      domain: Domain.values.byName(j['domain'] as String),
      priority: j['priority'] as int,
      due: DateTime.parse(j['due'] as String),
      expires: DateTime.parse(j['expires'] as String),
      route: RouteTarget.values.byName(j['route'] as String),
      entityId: j['entityId'] as String?);
}

class Preferences {
  final bool enabled;
  final Set<Domain> muted;
  final DateTime? pausedUntil;
  final int? maxDailyNotifications;
  const Preferences(
      {this.enabled = true,
      this.muted = const {},
      this.pausedUntil,
      this.maxDailyNotifications});
  bool allows(Domain domain, DateTime now) =>
      enabled &&
      (maxDailyNotifications == null || maxDailyNotifications! > 0) &&
      !muted.contains(domain) &&
      !(pausedUntil?.isAfter(now) ?? false);
  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'muted': muted.map((e) => e.name).toList(),
        'pausedUntil': pausedUntil?.toIso8601String(),
        if (maxDailyNotifications != null)
          'maxDailyNotifications': maxDailyNotifications
      };
  factory Preferences.fromJson(Map<String, dynamic> j) => Preferences(
      enabled: j['enabled'] as bool,
      muted: (j['muted'] as List)
          .map((e) => Domain.values.byName(e as String))
          .toSet(),
      pausedUntil: DateTime.tryParse(j['pausedUntil'] as String? ?? ''),
      maxDailyNotifications: j['maxDailyNotifications'] as int?);
}
