import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/challenge_reminder_service.dart';
import 'package:health_tribe_app/core/services/challenge_widget_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/step_day_state.dart';

/// Optional explicit activity override (`'running'`, `'meal'`, `'steps'`)
/// for combined challenges supporting multiple activity source types.
final widgetActivityPreferenceProvider =
    StateProvider.family<String?, (String accountId, String challengeId)>(
      (ref, key) => null,
    );

final _stepWidgetDetails = FutureProvider.autoDispose
    .family<void, (String, String, bool)>((ref, key) async {
      final notifier = ref.read(officialChallengesProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      if (DioClient.instance.activeAccountId != key.$1) return;
      final overview = await notifier.loadOverview(key.$2);
      if (DioClient.instance.activeAccountId == key.$1 &&
          (overview?.isJoined ?? key.$3)) {
        await notifier.loadProgress(key.$2);
      }
    });

/// Reactive Riverpod binding that keeps [ChallengeWidgetProvider] in sync
/// with the active 7-day Step Club challenge on startup and data updates.
final stepWidgetBindingProvider = Provider.autoDispose<void>((ref) {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return;
  }

  final account = DioClient.instance.activeAccountId;
  if (account == null || account.isEmpty) return;

  final catalog = ref.watch(discoverChallengesProvider);
  final official = ref.watch(officialChallengesProvider);
  final selection = ref.watch(widgetChallengeSelectionProvider(account));
  if (selection.isLoading) return;
  bool joined(DiscoverChallenge item) =>
      official.overviewFor(item.id)?.isJoined ?? item.isJoined;

  final selected = catalog.allChallenges
      .where((item) => item.id == selection.asData?.value)
      .firstOrNull;
  final selectedStatus = selected == null
      ? null
      : official.overviewFor(selected.id)?.enrollmentStatus;
  final challenge =
      selected != null && (joined(selected) || selectedStatus == 'COMPLETED')
      ? selected
      : catalog.allChallenges.where(joined).firstOrNull ??
            catalog.featuredChallenge;
  if (challenge == null) {
    if (!catalog.isLoading && !catalog.hasLoadError) {
      unawaited(ChallengeWidgetService.resetWidget());
    }
    return;
  }

  ref.watch(_stepWidgetDetails((account, challenge.id, joined(challenge))));
  final overview = official.overviewFor(challenge.id) ?? challenge.overview;
  final progress = official.progressFor(challenge.id);
  final photos = ref.watch(stepPhotosProvider(challenge.id));
  final coordinator = ref.watch(challengesCoordinatorProvider);
  final localEnrollment = coordinator.getEnrollment(challenge.id);

  final bool isJoined =
      overview?.isJoined == true ||
      challenge.isJoined ||
      progress?.isCompleted == true ||
      (localEnrollment?.isActive ?? false);

  final configuredDuration =
      progress?.durationDays ?? overview?.durationDays ?? 0;
  final duration = configuredDuration > 0
      ? configuredDuration
      : ChallengeTaskConfig.parseDurationDays(challenge.duration, fallback: 7);
  final currentDay = (progress?.currentDay ?? 1).clamp(1, duration);
  final day = progress?.days.where((d) => d.day == currentDay).firstOrNull;
  final hasMealActivity =
      ChallengeTaskConfig.isMealChallenge(challenge) ||
      challenge.activitySourceTypes.any(
        (s) => s == 'NUTRITION_DIARY' || s == 'NUTRITION_SCAN',
      );
  final hasRunningActivity = ChallengeTaskConfig.isRunningChallenge(challenge);
  final hasStepActivity =
      challenge.activitySourceTypes.contains('STEP_COUNT') ||
      ChallengeTaskConfig.isStepChallenge(challenge);

  final preferredActivity = ref.watch(
    widgetActivityPreferenceProvider((account, challenge.id)),
  );
  final bool isRunning;
  final bool meals;
  final bool isSteps;
  if (hasRunningActivity && hasMealActivity) {
    // Combined challenge: respect explicit selection instead of forcing meal-only.
    isRunning = preferredActivity == 'running';
    meals = !isRunning && preferredActivity != 'steps';
    isSteps = preferredActivity == 'steps' && hasStepActivity;
  } else {
    meals = hasMealActivity;
    isRunning = !meals && hasRunningActivity;
    isSteps = !meals && !isRunning && hasStepActivity;
  }

  List<OfficialChallengeActivityProgress> tracked(
    OfficialChallengeDayProgress? record,
  ) {
    if (record == null) return const [];
    if (meals) {
      final nutrition = record.activities
          .where(
            (a) =>
                a.sourceType == 'NUTRITION_DIARY' ||
                a.sourceType == 'NUTRITION_SCAN',
          )
          .toList();
      final required = nutrition.where((a) => a.isRequired).toList();
      return required.isEmpty ? nutrition : required;
    }
    final step = isSteps ? record.stepActivity : null;
    return step == null ? const [] : [step];
  }

  final activity = tracked(day);
  final steps = activity.firstOrNull;
  final isStepSyncPending =
      isJoined &&
      isSteps &&
      (official.pendingSyncFor(challenge.id) ==
              ChallengePendingSyncStatus.syncing ||
          steps == null ||
          (steps.currentValue == 0 &&
              steps.lastSyncedAt == null &&
              day?.lastSyncedAt == null));
  final stepsToday = activity.length > 1
      ? activity.where((a) => a.isCompleted).length
      : steps?.currentValue.round() ?? 0;
  final dailyTarget = activity.length > 1
      ? activity.length
      : steps?.targetValue.round() ?? 0;

  final dayRecords = List<DayChallengeRecord>.generate(duration, (idx) {
    final dayNum = idx + 1;
    final oDay = progress?.days.where((d) => d.day == dayNum).firstOrNull;
    final localRec = localEnrollment?.dailyRecords
        .where((d) => d.dayNumber == dayNum)
        .firstOrNull;
    final thumb =
        photos[dayNum] ??
        oDay?.publishedThumbnailUrl ??
        localRec?.publishedThumbnailUrl;
    final dayActivities = tracked(oDay);
    final stepsMet =
        dayActivities.isNotEmpty &&
        dayActivities.every(
          (a) =>
              a.isCompleted ||
              (a.targetValue > 0 && a.currentValue >= a.targetValue),
        );
    final bool photoMet =
        (thumb != null && thumb.isNotEmpty) ||
        (oDay?.activities.any(
              (a) => a.sourceType == 'STORY' && a.isCompleted,
            ) ??
            false) ||
        (localRec?.photoPublished ?? false);
    return DayChallengeRecord(
      dayNumber: dayNum,
      stepsCompleted: stepsMet,
      photoPublished: photoMet,
      publishedThumbnailUrl: thumb,
    );
  });

  final stateConfigs = StepWidgetRemoteConfig.parseStateConfigs(
    overview?.widgetStyle ?? const <String, dynamic>{},
  );

  unawaited(
    ChallengeWidgetService.syncStepWidget(
      accountId: account,
      challengeId: challenge.id,
      challengeTitle: challenge.title,
      activityUnit: meals
          ? "meals"
          : isRunning
          ? "km"
          : isSteps
          ? "steps"
          : "",
      isJoined: isJoined,
      durationDays: duration,
      currentDay: currentDay,
      stepsToday: stepsToday,
      dailyStepTarget: dailyTarget,
      isStepSyncPending: isStepSyncPending,
      dayRecords: dayRecords,
      stateConfigs: stateConfigs,
    ),
  );

  // Sync challenge-specific timing notifications for all joined challenges
  final activeTargets = <ChallengeReminderTarget>[];
  for (final item in catalog.allChallenges) {
    final itemOverview = official.overviewFor(item.id) ?? item.overview;
    final itemJoined =
        itemOverview?.isJoined == true ||
        item.isJoined ||
        (coordinator.getEnrollment(item.id)?.isActive ?? false);
    if (!itemJoined) continue;

    final isPrimary = item.id == challenge.id;
    final itemProgress = official.progressFor(item.id);
    final itemDuration =
        (itemProgress?.durationDays ?? itemOverview?.durationDays ?? 0) > 0
        ? (itemProgress?.durationDays ?? itemOverview!.durationDays)
        : ChallengeTaskConfig.parseDurationDays(item.duration, fallback: 7);
    final itemCurrentDay = (itemProgress?.currentDay ?? 1).clamp(
      1,
      itemDuration,
    );
    final currentRecord = isPrimary && currentDay - 1 < dayRecords.length
        ? dayRecords[currentDay - 1]
        : null;
    final resolvedState = isPrimary
        ? ChallengeWidgetService.resolveState(
            isJoined: isJoined,
            currentDay: currentDay,
            stepsToday: stepsToday,
            dailyStepTarget: dailyTarget,
            dayRecords: dayRecords,
          )
        : null;

    activeTargets.add(
      ChallengeReminderTarget(
        accountId: account,
        challengeId: item.id,
        title: item.title,
        currentDay: itemCurrentDay,
        durationDays: itemDuration,
        isJoined: true,
        isTodayCompleted:
            currentRecord?.isDayComplete ??
            (itemProgress?.isCompleted ?? false),
        isPhotoDue: resolvedState == StepWidgetState.photoDue,
        activityUnit: isPrimary
            ? (meals
                  ? 'meals'
                  : isRunning
                  ? 'km'
                  : isSteps
                  ? 'steps'
                  : '')
            : '',
      ),
    );
  }
  unawaited(ChallengeReminderService.instance.syncChallenges(activeTargets));
});
