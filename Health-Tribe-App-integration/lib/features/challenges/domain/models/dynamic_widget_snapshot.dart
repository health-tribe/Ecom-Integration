import 'package:flutter/foundation.dart';

import '../../../../core/services/widget_motivational_engine.dart';
import '../../providers/running_sync_coordinator.dart';
import '../../services/local_meal_challenge_store.dart';
import '../../services/run_challenge_store.dart';
import 'official_challenge_overview.dart';

enum WidgetPeriodType { daily, cumulative, both }

enum WidgetSyncState { idle, localOnly, pending, syncing, failed, synced }

enum WidgetValidationState { none, pending, accepted, rejected }

@immutable
class WidgetInstancePreference {
  const WidgetInstancePreference({
    required this.widgetInstanceId,
    required this.accountId,
    required this.challengeId,
    required this.activityCode,
    required this.widgetFamily,
    this.enrollmentId,
    this.periodPreference = WidgetPeriodType.daily,
    this.configVersion = 2,
    this.actionUri,
  });

  final String widgetInstanceId;
  final String accountId;
  final String challengeId;
  final String activityCode;
  final WidgetSizeVariant widgetFamily;
  final String? enrollmentId;
  final WidgetPeriodType periodPreference;
  final int configVersion;
  final String? actionUri;

  Map<String, dynamic> toJson() => {
    'widgetInstanceId': widgetInstanceId,
    'accountId': accountId,
    'challengeId': challengeId,
    'activityCode': activityCode,
    'widgetFamily': widgetFamily.name,
    if (enrollmentId != null) 'enrollmentId': enrollmentId,
    'periodPreference': periodPreference.name,
    'configVersion': configVersion,
    if (actionUri != null) 'actionUri': actionUri,
  };

  factory WidgetInstancePreference.fromJson(Map<String, dynamic> json) =>
      WidgetInstancePreference(
        widgetInstanceId: (json['widgetInstanceId'] ?? '').toString(),
        accountId: (json['accountId'] ?? '').toString(),
        challengeId: (json['challengeId'] ?? '').toString(),
        activityCode: (json['activityCode'] ?? 'RUNNING_DISTANCE').toString(),
        widgetFamily: json['widgetFamily'] == 'medium'
            ? WidgetSizeVariant.medium
            : WidgetSizeVariant.small,
        enrollmentId: json['enrollmentId']?.toString(),
        periodPreference: WidgetPeriodType.values.firstWhere(
          (v) => v.name == json['periodPreference'],
          orElse: () => WidgetPeriodType.daily,
        ),
        configVersion: (json['configVersion'] as num?)?.toInt() ?? 2,
        actionUri: json['actionUri']?.toString(),
      );
}

/// Privacy-safe, versioned widget rendering snapshot (schemaVersion = 2).
/// Never stores raw GPS routes, credentials, selfies, or private meal photos.
@immutable
class DynamicWidgetSnapshot {
  const DynamicWidgetSnapshot({
    this.schemaVersion = 2,
    required this.widgetInstanceId,
    required this.widgetFamily,
    required this.templateId,
    required this.challengeId,
    this.enrollmentId,
    required this.activityCode,
    this.configVersionId = 'v2',
    required this.challengeTitle,
    required this.activityType,
    required this.periodType,
    required this.dailyCurrent,
    required this.dailyTarget,
    required this.overallCurrent,
    required this.overallTarget,
    required this.canonicalUnit,
    required this.currentDay,
    required this.completedDays,
    required this.totalDays,
    required this.streakDays,
    required this.progressRatio,
    required this.activityState,
    required this.synchronizationState,
    required this.validationState,
    required this.messageId,
    required this.heading,
    required this.supportingText,
    required this.mascotAssetId,
    required this.themeId,
    required this.ctaAction,
    required this.lastUpdatedAt,
    this.expiresAt,
    this.isEnrolled = false,
    this.todayLogged = false,
    this.recordedDays = const [],
    this.mealSlotLabels = const [],
    this.overallSummaryText,
    this.startDate,
    this.lastLoggedDate,
    this.sessionEpoch = 0,
  });

  final int schemaVersion;
  final String widgetInstanceId;
  final WidgetSizeVariant widgetFamily;
  final String templateId;
  final String challengeId;
  final String? enrollmentId;
  final String activityCode;
  final String configVersionId;
  final String challengeTitle;
  final WidgetActivityFamily activityType;
  final WidgetPeriodType periodType;
  final double dailyCurrent;
  final double dailyTarget;
  final double overallCurrent;
  final double overallTarget;
  final String canonicalUnit;
  final int currentDay;
  final int completedDays;
  final int totalDays;
  final int streakDays;
  final double progressRatio;
  final WidgetLifecycleState activityState;
  final WidgetSyncState synchronizationState;
  final WidgetValidationState validationState;
  final String messageId;
  final String heading;
  final String supportingText;
  final String mascotAssetId;
  final String themeId;
  final String ctaAction;
  final DateTime lastUpdatedAt;
  final DateTime? expiresAt;
  final bool isEnrolled;
  final bool todayLogged;
  final List<int> recordedDays;
  final List<String> mealSlotLabels;
  final String? overallSummaryText;
  final String? startDate;
  final String? lastLoggedDate;
  final int sessionEpoch;

  int get progressPercent => (progressRatio * 100).clamp(0, 100).round();

  Map<String, dynamic> toJson() {
    final remainingDays = (totalDays - completedDays).clamp(0, totalDays);
    return {
      // Versioned v2 fields
      'schemaVersion': schemaVersion,
      'widgetInstanceId': widgetInstanceId,
      'widgetFamily': widgetFamily.name,
      'templateId': templateId,
      'challengeId': challengeId,
      if (enrollmentId != null) 'enrollmentId': enrollmentId,
      'activityCode': activityCode,
      'configVersionId': configVersionId,
      'challengeTitle': challengeTitle,
      'activityType': activityType.name,
      'periodType': periodType.name,
      'dailyCurrent': dailyCurrent,
      'dailyTarget': dailyTarget,
      'overallCurrent': overallCurrent,
      'overallTarget': overallTarget,
      'canonicalUnit': canonicalUnit,
      'currentDay': currentDay,
      'completedDays': completedDays,
      'totalDays': totalDays,
      'streakDays': streakDays,
      'progressRatio': progressRatio,
      'activityState': activityState.name,
      'synchronizationState': synchronizationState.name,
      'validationState': validationState.name,
      'messageId': messageId,
      'heading': heading,
      'supportingText': supportingText,
      'mascotAssetId': mascotAssetId,
      'themeId': themeId,
      'ctaAction': ctaAction,
      'lastUpdatedAt': lastUpdatedAt.toUtc().toIso8601String(),
      if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
      'isEnrolled': isEnrolled,
      'todayLogged': todayLogged,
      'recordedDays': recordedDays,
      if (mealSlotLabels.isNotEmpty) 'mealSlotLabels': mealSlotLabels,
      if (overallSummaryText != null) 'overallSummaryText': overallSummaryText,
      'sessionEpoch': sessionEpoch,
      // Backward-compatible v1 fields for existing providers (never storing days in distance!)
      if (startDate != null) 'startDate': startDate,
      if (lastLoggedDate != null) 'lastLoggedDate': lastLoggedDate,
      'duration': totalDays,
      'target': WidgetMotivationalEngine.pluralize(totalDays, 'day', 'days'),
      'remaining': WidgetMotivationalEngine.pluralize(
        remainingDays,
        'day',
        'days',
      ),
      'progress': progressPercent,
    };
  }

  /// Migrates legacy v1 (`run_your_way_widget_v1` / `klik_meal_widget_v1`) payloads.
  factory DynamicWidgetSnapshot.fromLegacyJson(
    Map<String, dynamic> json, {
    required bool isMeal,
    String widgetInstanceId = 'default',
  }) {
    if ((json['schemaVersion'] as num?)?.toInt() == 2) {
      return DynamicWidgetSnapshot(
        schemaVersion: 2,
        widgetInstanceId: (json['widgetInstanceId'] ?? widgetInstanceId)
            .toString(),
        widgetFamily: json['widgetFamily'] == 'medium'
            ? WidgetSizeVariant.medium
            : WidgetSizeVariant.small,
        templateId: (json['templateId'] ?? '').toString(),
        challengeId: (json['challengeId'] ?? '').toString(),
        enrollmentId: json['enrollmentId']?.toString(),
        activityCode: (json['activityCode'] ?? '').toString(),
        configVersionId: (json['configVersionId'] ?? 'v2').toString(),
        challengeTitle: (json['challengeTitle'] ?? '').toString(),
        activityType: WidgetActivityFamily.values.firstWhere(
          (v) => v.name == json['activityType'],
          orElse: () =>
              isMeal ? WidgetActivityFamily.meal : WidgetActivityFamily.running,
        ),
        periodType: WidgetPeriodType.values.firstWhere(
          (v) => v.name == json['periodType'],
          orElse: () => WidgetPeriodType.daily,
        ),
        dailyCurrent: (json['dailyCurrent'] as num?)?.toDouble() ?? 0,
        dailyTarget: (json['dailyTarget'] as num?)?.toDouble() ?? 0,
        overallCurrent: (json['overallCurrent'] as num?)?.toDouble() ?? 0,
        overallTarget: (json['overallTarget'] as num?)?.toDouble() ?? 0,
        canonicalUnit: (json['canonicalUnit'] ?? (isMeal ? 'meals' : 'm'))
            .toString(),
        currentDay: (json['currentDay'] as num?)?.toInt() ?? 1,
        completedDays: (json['completedDays'] as num?)?.toInt() ?? 0,
        totalDays: (json['totalDays'] as num?)?.toInt() ?? (isMeal ? 30 : 10),
        streakDays: (json['streakDays'] as num?)?.toInt() ?? 0,
        progressRatio: (json['progressRatio'] as num?)?.toDouble() ?? 0,
        activityState: WidgetLifecycleState.values.firstWhere(
          (v) => v.name == json['activityState'],
          orElse: () => WidgetLifecycleState.notEnrolled,
        ),
        synchronizationState: WidgetSyncState.values.firstWhere(
          (v) => v.name == json['synchronizationState'],
          orElse: () => WidgetSyncState.idle,
        ),
        validationState: WidgetValidationState.values.firstWhere(
          (v) => v.name == json['validationState'],
          orElse: () => WidgetValidationState.none,
        ),
        messageId: (json['messageId'] ?? '').toString(),
        heading: (json['heading'] ?? '').toString(),
        supportingText: (json['supportingText'] ?? '').toString(),
        mascotAssetId: (json['mascotAssetId'] ?? '').toString(),
        themeId: (json['themeId'] ?? '').toString(),
        ctaAction: (json['ctaAction'] ?? '').toString(),
        lastUpdatedAt:
            DateTime.tryParse(json['lastUpdatedAt']?.toString() ?? '') ??
            DateTime.now().toUtc(),
        expiresAt: DateTime.tryParse(json['expiresAt']?.toString() ?? ''),
        isEnrolled: json['isEnrolled'] == true,
        todayLogged: json['todayLogged'] == true,
        recordedDays: (json['recordedDays'] as List? ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        mealSlotLabels: (json['mealSlotLabels'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        overallSummaryText: json['overallSummaryText']?.toString(),
        startDate: json['startDate']?.toString(),
        lastLoggedDate: json['lastLoggedDate']?.toString(),
        sessionEpoch: (json['sessionEpoch'] as num?)?.toInt() ?? 0,
      );
    }

    // Legacy v1 migration
    final duration = (json['duration'] as num?)?.toInt() ?? (isMeal ? 30 : 10);
    final recorded = (json['recordedDays'] as List? ?? const [])
        .map((e) => (e as num).toInt())
        .toList();
    final progress = ((json['progress'] as num?)?.toInt() ?? 0).clamp(0, 100);
    final completed = recorded.length;
    final currentDay = (completed + 1).clamp(1, duration);
    final isEnrolled =
        json['startDate'] != null ||
        json['lastLoggedDate'] != null ||
        recorded.isNotEmpty;

    return DynamicWidgetSnapshot(
      schemaVersion: 2,
      widgetInstanceId: widgetInstanceId,
      widgetFamily: WidgetSizeVariant.small,
      templateId: isMeal ? 'meal_small' : 'running_small',
      challengeId: isMeal ? 'local_klik_your_meal' : 'local_run_your_way',
      activityCode: isMeal ? 'NUTRITION_DIARY' : 'RUNNING_DISTANCE',
      challengeTitle: isMeal ? 'KliK Your Meal' : 'Run Your Way',
      activityType: isMeal
          ? WidgetActivityFamily.meal
          : WidgetActivityFamily.running,
      periodType: WidgetPeriodType.daily,
      dailyCurrent: 0,
      dailyTarget: isMeal ? 1 : 0,
      overallCurrent: completed.toDouble(),
      overallTarget: duration.toDouble(),
      canonicalUnit: isMeal ? 'days' : 'm',
      currentDay: currentDay,
      completedDays: completed,
      totalDays: duration,
      streakDays: 0,
      progressRatio: progress / 100.0,
      activityState: !isEnrolled
          ? WidgetLifecycleState.notEnrolled
          : progress == 100
          ? WidgetLifecycleState.challengeCompleted
          : WidgetLifecycleState.partialProgress,
      synchronizationState: WidgetSyncState.localOnly,
      validationState: WidgetValidationState.none,
      messageId: isMeal ? 'MOT-M-MIGRATED' : 'MOT-R-MIGRATED',
      heading: isMeal
          ? '$completed / $duration days'
          : '$completed / $duration days',
      supportingText: isMeal ? 'Tap to log a meal' : 'Tap to open Run Your Way',
      mascotAssetId: isMeal ? 'mascot_meal_widget' : 'mascot_run_kettlebell',
      themeId: isMeal ? 'ht_turquoise_mint' : 'ht_green',
      ctaAction: isMeal
          ? 'healthtribe://challenges?id=local_klik_your_meal'
          : 'healthtribe://challenges?id=local_run_your_way',
      lastUpdatedAt: DateTime.now().toUtc(),
      isEnrolled: isEnrolled,
      recordedDays: recorded,
      startDate: json['startDate']?.toString(),
      lastLoggedDate: json['lastLoggedDate']?.toString(),
    );
  }
}

/// Computes genuine consecutive-day streak ending on [currentDay] or [currentDay - 1].
int computeGenuineStreak(Set<int> completedDays, int currentDay) {
  if (completedDays.isEmpty || currentDay < 1) return 0;
  var cursor = completedDays.contains(currentDay) ? currentDay : currentDay - 1;
  if (cursor < 1 || !completedDays.contains(cursor)) return 0;
  var streak = 0;
  while (cursor >= 1 && completedDays.contains(cursor)) {
    streak++;
    cursor--;
  }
  return streak;
}

/// Resolves a privacy-safe Running widget snapshot from canonical local/official state.
/// Excludes rejected activities and never double-counts synced activities.
DynamicWidgetSnapshot resolveRunningWidgetSnapshot({
  String widgetInstanceId = 'default',
  WidgetSizeVariant widgetFamily = WidgetSizeVariant.small,
  String challengeId = 'local_run_your_way',
  String challengeTitle = 'Run Your Way',
  String? enrollmentId,
  DateTime? joined,
  Iterable<RecordedRun> runs = const [],
  Set<String> rejectedRunIds = const {},
  OfficialChallengeOverview? official,
  RunningSyncStatus? syncStatus,
  double? dailyTargetMeters,
  double? cumulativeTargetMeters,
  int totalDays = runChallengeDays,
  DateTime? now,
  int sessionEpoch = 0,
  String? actionUri,
}) {
  final clock = now ?? DateTime.now();
  // Exclude rejected runs from confirmed/local progress.
  final eligibleRuns = runs
      .where((r) => !r.rejected && !rejectedRunIds.contains(r.id))
      .toList();
  final hasRejected =
      runs.any((r) => r.rejected) || rejectedRunIds.isNotEmpty ||
      (syncStatus?.rejectedCount ?? 0) > 0 ||
      syncStatus?.phase == RunningSyncPhase.rejected;
  final hasPending =
      (syncStatus?.pendingCount ?? 0) > 0 ||
      syncStatus?.phase == RunningSyncPhase.waitingForInternet ||
      syncStatus?.phase == RunningSyncPhase.syncing;
  final hasSyncFailed =
      syncStatus?.phase == RunningSyncPhase.waitingForRetry ||
      syncStatus?.phase == RunningSyncPhase.retryRequired;

  final safeDays = totalDays < 1 ? runChallengeDays : totalDays;
  final isEnrolled = joined != null || (official?.isJoined ?? false);
  final start = joined?.toLocal();
  final rawDay = start == null ? 1 : runDayIndex(start, clock);
  final expired = isEnrolled && rawDay > safeDays;
  final currentDay = rawDay.clamp(1, safeDays);

  final officialRun = official?.running;
  final double? officialTargetMeters = officialRun == null
      ? null
      : officialRun.unit.toLowerCase() == 'km'
      ? officialRun.target * 1000
      : officialRun.target;

  final dailyGoal = dailyTargetMeters ?? officialTargetMeters ?? 0.0;
  final overallGoal = cumulativeTargetMeters ?? (dailyGoal * safeDays);

  final dailyProgress = RunDailyProgress(
    start,
    eligibleRuns,
    goalMeters: dailyGoal > 0 ? dailyGoal : null,
    challengeDays: safeDays,
  );
  final todayMeters = start == null ? 0.0 : dailyProgress.metersOn(currentDay);
  final overallMeters = eligibleRuns.fold<double>(
    0,
    (sum, r) => sum + (r.meters.isFinite && r.meters > 0 ? r.meters : 0),
  );
  final completedDaysSet = dailyProgress.completedDays;
  final streak = computeGenuineStreak(completedDaysSet, currentDay);
  final challengeCompleted = completedDaysSet.length >= safeDays;

  final periodType =
      (dailyTargetMeters != null && cumulativeTargetMeters != null)
      ? WidgetPeriodType.both
      : (cumulativeTargetMeters != null && dailyTargetMeters == null)
      ? WidgetPeriodType.cumulative
      : WidgetPeriodType.daily;

  final useOverall =
      periodType == WidgetPeriodType.cumulative ||
      (widgetFamily == WidgetSizeVariant.medium &&
          periodType == WidgetPeriodType.cumulative);
  final activeCurrent = useOverall ? overallMeters : todayMeters;
  final activeTarget = useOverall ? overallGoal : dailyGoal;
  final ratio = activeTarget > 0
      ? (activeCurrent / activeTarget).clamp(0.0, 1.0)
      : 0.0;
  final remainingMeters = (activeTarget - activeCurrent).clamp(
    0.0,
    activeTarget,
  );

  final WidgetLifecycleState lifecycle;
  if (!isEnrolled) {
    lifecycle = WidgetLifecycleState.notEnrolled;
  } else if (challengeCompleted) {
    lifecycle = WidgetLifecycleState.challengeCompleted;
  } else if (expired) {
    lifecycle = WidgetLifecycleState.expired;
  } else if (hasRejected && eligibleRuns.isEmpty) {
    lifecycle = WidgetLifecycleState.rejected;
  } else if (ratio >= 1.0) {
    lifecycle = WidgetLifecycleState.goalCompleted;
  } else if (hasSyncFailed) {
    lifecycle = WidgetLifecycleState.syncFailed;
  } else if (hasPending && activeCurrent > 0) {
    lifecycle = WidgetLifecycleState.offlinePending;
  } else if (activeCurrent <= 0) {
    lifecycle = WidgetLifecycleState.enrolledZeroProgress;
  } else {
    lifecycle = WidgetLifecycleState.partialProgress;
  }

  final motivation = WidgetMotivationalEngine.resolve(
    family: WidgetActivityFamily.running,
    size: widgetFamily,
    state: lifecycle,
    progressRatio: ratio,
    remainingMeters: remainingMeters,
    streakDays: streak,
    now: clock,
    rotationSeed: currentDay + completedDaysSet.length,
  );

  final heading = !isEnrolled
      ? challengeTitle
      : '${WidgetMotivationalEngine.formatDistance(activeCurrent)} / ${WidgetMotivationalEngine.formatDistance(activeTarget)}';

  final String? overallSummary =
      (widgetFamily == WidgetSizeVariant.medium &&
          periodType == WidgetPeriodType.both)
      ? '${WidgetMotivationalEngine.formatDistance(overallMeters)} / ${WidgetMotivationalEngine.formatDistance(overallGoal)} overall'
      : null;

  final syncState = hasSyncFailed
      ? WidgetSyncState.failed
      : hasPending
      ? WidgetSyncState.pending
      : (syncStatus?.phase == RunningSyncPhase.synced)
      ? WidgetSyncState.synced
      : WidgetSyncState.localOnly;

  final validationState =
      (syncStatus?.phase == RunningSyncPhase.validationPending)
      ? WidgetValidationState.pending
      : hasRejected
      ? WidgetValidationState.rejected
      : (syncStatus?.phase == RunningSyncPhase.synced)
      ? WidgetValidationState.accepted
      : WidgetValidationState.none;

  return DynamicWidgetSnapshot(
    schemaVersion: 2,
    widgetInstanceId: widgetInstanceId,
    widgetFamily: widgetFamily,
    templateId: widgetFamily == WidgetSizeVariant.medium
        ? 'running_medium'
        : 'running_small',
    challengeId: challengeId,
    enrollmentId: enrollmentId,
    activityCode: 'RUNNING_DISTANCE',
    challengeTitle: challengeTitle,
    activityType: WidgetActivityFamily.running,
    periodType: periodType,
    dailyCurrent: todayMeters,
    dailyTarget: dailyGoal,
    overallCurrent: overallMeters,
    overallTarget: overallGoal,
    canonicalUnit: 'm',
    currentDay: currentDay,
    completedDays: completedDaysSet.length,
    totalDays: safeDays,
    streakDays: streak,
    progressRatio: ratio,
    activityState: lifecycle,
    synchronizationState: syncState,
    validationState: validationState,
    messageId: motivation.messageId,
    heading: heading,
    supportingText: motivation.text,
    mascotAssetId: 'mascot_run_kettlebell_${motivation.mascotState}',
    themeId: 'ht_green',
    ctaAction: actionUri ?? 'healthtribe://challenges?id=$challengeId',
    lastUpdatedAt: clock.toUtc(),
    isEnrolled: isEnrolled,
    todayLogged: todayMeters >= dailyGoal,
    recordedDays: completedDaysSet.toList()..sort(),
    overallSummaryText: overallSummary,
    startDate: start?.toIso8601String().split('T').first,
    sessionEpoch: sessionEpoch,
  );
}

/// Resolves a privacy-safe KliK Meal widget snapshot supporting 1..N configurable meals.
DynamicWidgetSnapshot resolveMealWidgetSnapshot({
  String widgetInstanceId = 'default',
  WidgetSizeVariant widgetFamily = WidgetSizeVariant.small,
  String challengeId = 'local_klik_your_meal',
  String challengeTitle = 'KliK Your Meal',
  String? enrollmentId,
  required LocalMealChallengeProgress progress,
  int mealsLoggedToday = 0,
  int mealTargetPerDay = 1,
  List<String> mealSlotLabels = const [],
  bool isOfflinePending = false,
  DateTime? now,
  int sessionEpoch = 0,
  String? actionUri,
}) {
  final clock = now ?? DateTime.now();
  const safeDays = LocalMealChallengeProgress.duration;
  final isEnrolled = progress.joined;
  final completedDaysCount = progress.days.length.clamp(0, safeDays).toInt();
  final todayIso = clock.toIso8601String().split('T').first;
  final todayLogged =
      (progress.days.isNotEmpty && progress.days.last.date == todayIso) ||
      (mealTargetPerDay > 0 && mealsLoggedToday >= mealTargetPerDay);

  final effectiveMealsToday = mealsLoggedToday > 0
      ? mealsLoggedToday
      : (todayLogged ? mealTargetPerDay : 0);
  final safeMealTarget = mealTargetPerDay < 1 ? 1 : mealTargetPerDay;
  final ratio = safeMealTarget > 1
      ? (effectiveMealsToday / safeMealTarget).clamp(0.0, 1.0)
      : (completedDaysCount / safeDays).clamp(0.0, 1.0);
  final remainingMeals = (safeMealTarget - effectiveMealsToday).clamp(
    0,
    safeMealTarget,
  );

  final currentDay = (completedDaysCount + (todayLogged ? 0 : 1)).clamp(
    1,
    safeDays,
  );
  final recorded = List<int>.generate(completedDaysCount, (i) => i + 1);
  final streak = computeGenuineStreak(recorded.toSet(), completedDaysCount);
  final challengeCompleted = completedDaysCount >= safeDays;

  final WidgetLifecycleState lifecycle;
  if (!isEnrolled) {
    lifecycle = WidgetLifecycleState.notEnrolled;
  } else if (challengeCompleted) {
    lifecycle = WidgetLifecycleState.challengeCompleted;
  } else if (todayLogged || remainingMeals == 0) {
    lifecycle = WidgetLifecycleState.goalCompleted;
  } else if (isOfflinePending && effectiveMealsToday > 0) {
    lifecycle = WidgetLifecycleState.offlinePending;
  } else if (effectiveMealsToday == 0 && completedDaysCount == 0) {
    lifecycle = WidgetLifecycleState.enrolledZeroProgress;
  } else {
    lifecycle = WidgetLifecycleState.partialProgress;
  }

  final motivation = WidgetMotivationalEngine.resolve(
    family: WidgetActivityFamily.meal,
    size: widgetFamily,
    state: lifecycle,
    progressRatio: ratio,
    remainingMeals: remainingMeals,
    streakDays: streak,
    now: clock,
    rotationSeed: currentDay + effectiveMealsToday,
  );

  final String heading;
  if (!isEnrolled) {
    heading = challengeTitle;
  } else if (safeMealTarget > 1) {
    final unit = WidgetMotivationalEngine.pluralize(
      safeMealTarget,
      'meal',
      'meals',
    );
    heading = widgetFamily == WidgetSizeVariant.medium
        ? '$effectiveMealsToday / $unit today'
        : '$effectiveMealsToday / $unit';
  } else {
    heading = '$completedDaysCount / $safeDays days';
  }

  return DynamicWidgetSnapshot(
    schemaVersion: 2,
    widgetInstanceId: widgetInstanceId,
    widgetFamily: widgetFamily,
    templateId: widgetFamily == WidgetSizeVariant.medium
        ? 'meal_medium'
        : 'meal_small',
    challengeId: challengeId,
    enrollmentId: enrollmentId,
    activityCode: 'NUTRITION_DIARY',
    challengeTitle: challengeTitle,
    activityType: WidgetActivityFamily.meal,
    periodType: safeMealTarget > 1
        ? WidgetPeriodType.both
        : WidgetPeriodType.cumulative,
    dailyCurrent: effectiveMealsToday.toDouble(),
    dailyTarget: safeMealTarget.toDouble(),
    overallCurrent: completedDaysCount.toDouble(),
    overallTarget: safeDays.toDouble(),
    canonicalUnit: safeMealTarget > 1 ? 'meals' : 'days',
    currentDay: currentDay,
    completedDays: completedDaysCount,
    totalDays: safeDays,
    streakDays: streak,
    progressRatio: ratio,
    activityState: lifecycle,
    synchronizationState: isOfflinePending
        ? WidgetSyncState.pending
        : WidgetSyncState.localOnly,
    validationState: WidgetValidationState.none,
    messageId: motivation.messageId,
    heading: heading,
    supportingText: motivation.text,
    mascotAssetId: 'mascot_meal_widget_${motivation.mascotState}',
    themeId: 'ht_turquoise_mint',
    ctaAction: actionUri ?? 'healthtribe://camera',
    lastUpdatedAt: clock.toUtc(),
    isEnrolled: isEnrolled,
    todayLogged: todayLogged,
    recordedDays: recorded,
    mealSlotLabels: mealSlotLabels,
    overallSummaryText: safeMealTarget > 1
        ? '$completedDaysCount / $safeDays days completed'
        : null,
    lastLoggedDate: progress.days.isEmpty ? null : progress.days.last.date,
    sessionEpoch: sessionEpoch,
  );
}
