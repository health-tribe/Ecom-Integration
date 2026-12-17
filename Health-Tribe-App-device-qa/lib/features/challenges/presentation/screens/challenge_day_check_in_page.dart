import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/presentation/actions/activity_action_strategy.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';

typedef DiaryLoader = Future<Map<NutritionMealType, List<NutritionDiaryEntry>>>
    Function(DateTime date);

/// Clean Modal Bottom Sheet opened when tapping the `+` day cell in ChallengeHubPage.
/// Dynamically adapts its UI to the challenge's [ChallengeTaskConfig]:
/// - KLIK Your Meal: Breakfast, Lunch & Dinner tiles with custom app SVGs and camera Snap CTAs
/// - Biometric Sync: Steps, Running, or Stairs live progress + Sync/Share actions
/// - Proof Action: Photo/Video check-in for custom habit challenges
class ChallengeDayCheckInSheet extends ConsumerStatefulWidget {
  final DiscoverChallenge challenge;
  final int dayNumber;
  final int totalDays;
  final bool isDayCompleted;
  final DateTime? targetDate;
  final Map<NutritionMealType, List<NutritionDiaryEntry>>? initialDiary;
  final DiaryLoader? diaryLoader;
  final Future<void> Function(NutritionMealType mealType)? onLaunchMealCamera;
  final Future<File?> Function(GlobalKey boundaryKey)? onCaptureShareCard;
  final ValueChanged<String?>? onDayVerified;
  final OfficialChallengeDayProgress? officialDayProgress;
  final Future<void> Function()? onRefreshOfficialProgress;
  final Future<void> Function()? onSyncOfficialSteps;

  const ChallengeDayCheckInSheet({
    super.key,
    required this.challenge,
    required this.dayNumber,
    required this.totalDays,
    this.isDayCompleted = false,
    this.targetDate,
    this.initialDiary,
    this.diaryLoader,
    this.onLaunchMealCamera,
    this.onCaptureShareCard,
    this.onDayVerified,
    this.officialDayProgress,
    this.onRefreshOfficialProgress,
    this.onSyncOfficialSteps,
  });

  /// Presents the clean daily check-in modal bottom sheet with smooth cubic motion.
  static Future<bool?> show(
    BuildContext context, {
    required DiscoverChallenge challenge,
    required int dayNumber,
    required int totalDays,
    bool isDayCompleted = false,
    DateTime? targetDate,
    Map<NutritionMealType, List<NutritionDiaryEntry>>? initialDiary,
    DiaryLoader? diaryLoader,
    Future<void> Function(NutritionMealType mealType)? onLaunchMealCamera,
    ValueChanged<String?>? onDayVerified,
    OfficialChallengeDayProgress? officialDayProgress,
    Future<void> Function()? onRefreshOfficialProgress,
    Future<void> Function()? onSyncOfficialSteps,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 320),
        reverseDuration: Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (_) => ChallengeDayCheckInSheet(
        challenge: challenge,
        dayNumber: dayNumber,
        totalDays: totalDays,
        isDayCompleted: isDayCompleted,
        targetDate: targetDate,
        initialDiary: initialDiary,
        diaryLoader: diaryLoader,
        onLaunchMealCamera: onLaunchMealCamera,
        onDayVerified: onDayVerified,
        officialDayProgress: officialDayProgress,
        onRefreshOfficialProgress: onRefreshOfficialProgress,
        onSyncOfficialSteps: onSyncOfficialSteps,
      ),
    );
  }

  @override
  ConsumerState<ChallengeDayCheckInSheet> createState() =>
      _ChallengeDayCheckInSheetState();
}

class _ChallengeDayCheckInSheetState
    extends ConsumerState<ChallengeDayCheckInSheet> {
  late final ChallengeTaskConfig _config;
  late final DateTime _effectiveDate;
  late Map<NutritionMealType, List<NutritionDiaryEntry>> _diary;
  bool _isLoadingDiary = false;
  bool _isSyncingBiometric = false;
  bool _isCapturingShareCard = false;
  late bool _dayVerified;
  bool _didTriggerVerificationCallback = false;
  OfficialChallengeDayProgress? _officialDay;
  bool _isRefreshingOfficial = false;
  final GlobalKey _shareCardBoundaryKey = GlobalKey();

  bool get _hasOfficialActivities =>
      _officialDay != null && _officialDay!.activities.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _config = ChallengeTaskConfig.fromChallenge(widget.challenge);
    _effectiveDate = widget.targetDate ?? DateTime.now();
    _diary = widget.initialDiary ?? emptyNutritionMealMap();
    _officialDay = widget.officialDayProgress;
    _dayVerified = widget.isDayCompleted || (_officialDay?.isCompleted ?? false);

    if (_hasOfficialActivities) {
      return;
    }

    if (_config.kind == ChallengeTaskKind.multiSlotChecklist &&
        widget.initialDiary == null) {
      _refreshDiary(silent: false);
    } else if (_config.kind == ChallengeTaskKind.multiSlotChecklist) {
      _evaluateMealCompletion(notifyParent: false);
    } else if (_config.kind == ChallengeTaskKind.biometricSync) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _evaluateBiometricFromCurrentHealth();
        }
      });
    }
  }

  void _evaluateBiometricFromCurrentHealth() {
    if (_config.kind != ChallengeTaskKind.biometricSync) return;
    if (_officialDay != null) return;
    final metricProgress = _resolveBiometricProgress(ref.read(healthProvider));
    if (metricProgress.isGoalMet && !_dayVerified) {
      HapticFeedback.mediumImpact();
      setState(() => _dayVerified = true);
      if (!_didTriggerVerificationCallback) {
        _didTriggerVerificationCallback = true;
        widget.onDayVerified?.call(null);
      }
    }
  }

  Future<void> _refreshDiary({bool silent = true}) async {
    if (!silent && mounted) {
      setState(() => _isLoadingDiary = true);
    }
    try {
      final loader = widget.diaryLoader ?? NutritionLocalStore.getDiary;
      final fresh = await loader(_effectiveDate);
      if (!mounted) return;
      setState(() {
        _diary = fresh;
        _isLoadingDiary = false;
      });
      _evaluateMealCompletion(notifyParent: true);
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingDiary = false);
      }
    }
  }

  void _evaluateMealCompletion({required bool notifyParent}) {
    if (_config.kind != ChallengeTaskKind.multiSlotChecklist) return;
    final allLogged = ChallengeTaskConfig.areAllRequiredMealSlotsLogged(_diary);
    if (allLogged && !_dayVerified) {
      HapticFeedback.mediumImpact();
      setState(() => _dayVerified = true);
    }
    if (allLogged && notifyParent && !_didTriggerVerificationCallback) {
      _didTriggerVerificationCallback = true;
      widget.onDayVerified?.call(_firstMealThumbnail());
    }
  }

  String? _firstMealThumbnail() {
    for (final slot in _config.slots) {
      final mealType = slot.mealType;
      if (mealType == null) continue;
      final entries = _diary[mealType] ?? const [];
      for (final entry in entries) {
        if (entry.imageUrl != null && entry.imageUrl!.trim().isNotEmpty) {
          return entry.imageUrl!.trim();
        }
      }
    }
    return null;
  }

  Future<void> _launchMealCamera(NutritionMealType mealType) async {
    HapticFeedback.lightImpact();

    if (widget.onLaunchMealCamera != null) {
      await widget.onLaunchMealCamera!(mealType);
    } else {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => FullCameraScreen(
            initToHealth: false,
            initialMealType: mealType,
            returnOnMealLogged: true,
            activeChallengeId: widget.challenge.id,
          ),
        ),
      );
    }

    if (mounted) {
      await _refreshDiary(silent: true);
    }
  }

  Future<void> _launchStoryProof() async {
    HapticFeedback.lightImpact();
    final beforePostCount = ref.read(storyProvider).posts.length;
    final coordinator = ref.read(challengesCoordinatorProvider);
    final beforeThumb = coordinator
        .getEnrollment(widget.challenge.id)
        ?.dailyRecords
        .where((d) => d.dayNumber == widget.dayNumber)
        .firstOrNull
        ?.publishedThumbnailUrl;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CreateStoryPage(
          initialChallengeTitle: widget.challenge.title,
          initialChallengeId: widget.challenge.id,
        ),
      ),
    );

    if (!mounted) return;
    final afterPosts = ref.read(storyProvider).posts;
    final afterThumb = coordinator
        .getEnrollment(widget.challenge.id)
        ?.dailyRecords
        .where((d) => d.dayNumber == widget.dayNumber)
        .firstOrNull
        ?.publishedThumbnailUrl;

    final storyPublished = afterPosts.length > beforePostCount ||
        (afterThumb != null &&
            afterThumb.isNotEmpty &&
            afterThumb != beforeThumb);

    if (storyPublished && !_dayVerified) {
      final latestThumb = afterThumb?.isNotEmpty == true
          ? afterThumb
          : (afterPosts.isNotEmpty && afterPosts.first.imageUrls.isNotEmpty
              ? afterPosts.first.imageUrls.first
              : null);
      setState(() => _dayVerified = true);
      if (!_didTriggerVerificationCallback) {
        _didTriggerVerificationCallback = true;
        widget.onDayVerified?.call(latestThumb);
      }
    }
  }

  Future<void> _syncBiometricTarget() async {
    if (_isSyncingBiometric) return;
    setState(() => _isSyncingBiometric = true);
    try {
      await ref
          .read(healthProvider)
          .syncWithHealthHub(promptIfDisconnected: true);
      await ref.read(healthProvider).fetchVitalsFast(forceReload: true);
    } catch (_) {
      // UI falls back cleanly to available HealthProvider values.
    } finally {
      if (mounted) {
        setState(() => _isSyncingBiometric = false);
      }
    }

    if (!mounted || _officialDay != null) return;
    final metricProgress = _resolveBiometricProgress(ref.read(healthProvider));
    if (metricProgress.isGoalMet && !_dayVerified) {
      HapticFeedback.mediumImpact();
      setState(() => _dayVerified = true);
      if (!_didTriggerVerificationCallback) {
        _didTriggerVerificationCallback = true;
        widget.onDayVerified?.call(null);
      }
    }
  }

  Future<void> _refreshOfficialDay() async {
    if (_isRefreshingOfficial) return;
    setState(() => _isRefreshingOfficial = true);
    try {
      await widget.onRefreshOfficialProgress?.call();
      final progress = await ref
          .read(officialChallengesProvider.notifier)
          .loadProgress(widget.challenge.id, forceRefresh: true);
      if (!mounted || progress == null) return;
      OfficialChallengeDayProgress? updated;
      for (final d in progress.days) {
        if (d.day == widget.dayNumber) {
          updated = d;
          break;
        }
      }
      updated ??= progress.currentDayProgress;
      setState(() {
        _officialDay = updated;
        _dayVerified = (updated?.isCompleted ?? false) || progress.isCompleted;
      });
    } finally {
      if (mounted) {
        setState(() => _isRefreshingOfficial = false);
      }
    }
  }

  Future<void> _submitManualOfficialCheckIn(String activityCode) async {
    setState(() => _isRefreshingOfficial = true);
    try {
      final progress = await ref
          .read(officialChallengesProvider.notifier)
          .submitManualCheckIn(
            widget.challenge.id,
            activityCode: activityCode,
          );
      if (!mounted || progress == null) return;
      OfficialChallengeDayProgress? updated;
      for (final d in progress.days) {
        if (d.day == widget.dayNumber) {
          updated = d;
          break;
        }
      }
      updated ??= progress.currentDayProgress;
      setState(() {
        _officialDay = updated;
        _dayVerified = (updated?.isCompleted ?? false) || progress.isCompleted;
      });
    } finally {
      if (mounted) setState(() => _isRefreshingOfficial = false);
    }
  }

  Future<void> _handleOfficialActivityAction(
    OfficialChallengeActivityProgress activity,
  ) {
    final actionContext = ActivityActionContext(
      context: context,
      challengeId: widget.challenge.id,
      onLaunchMealCamera: widget.onLaunchMealCamera,
      onSyncSteps: widget.onSyncOfficialSteps ?? _syncBiometricTarget,
      onManualCheckIn: _submitManualOfficialCheckIn,
      onRefresh: _refreshOfficialDay,
    );
    return ActivityActionRegistry.instance.execute(actionContext, activity);
  }

  Widget _buildOfficialActivitiesBody() {
    final registry = ActivityActionRegistry.instance;
    final partitioned = registry.partition(_officialDay!.activities);
    final requiredActivities = partitioned.requiredActivities;
    final optionalActivities = partitioned.optionalActivities;

    Widget buildRow(OfficialChallengeActivityProgress activity) {
      final ratio = (activity.progressPercentage / 100.0).clamp(0.0, 1.0);
      final sharedHint = registry.sharedTrackerHintFor(
        activity,
        partitioned.requiredTrackerGroups,
      );
      final isSecondarySharedCta = sharedHint != null;

      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: activity.isCompleted
                ? const Color(0xFF14AE5C)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activity.resolvedLabel,
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${activity.formattedProgress} • ${activity.isRequired ? 'Required for streak' : 'Reward-related • Not required for streak'}',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _isRefreshingOfficial
                      ? null
                      : () => _handleOfficialActivityAction(activity),
                  style: TextButton.styleFrom(
                    backgroundColor: activity.isCompleted
                        ? const Color(0xFFE8FDF0)
                        : isSecondarySharedCta
                            ? Colors.white
                            : const Color(0xFF14AE5C),
                    foregroundColor: (activity.isCompleted || isSecondarySharedCta)
                        ? const Color(0xFF14AE5C)
                        : Colors.white,
                    side: isSecondarySharedCta
                        ? const BorderSide(color: Color(0xFF14AE5C))
                        : null,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  child: Text(
                    registry.resolveLabel(activity),
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation<Color>(
                  activity.isRequired
                      ? const Color(0xFF14AE5C)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
            if (sharedHint != null) ...[
              const SizedBox(height: 6),
              Text(
                sharedHint,
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF64748B),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (requiredActivities.isNotEmpty) ...[
          Text(
            'Required Activities',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF14AE5C),
            ),
          ),
          const SizedBox(height: 8),
          ...requiredActivities.map(buildRow),
        ],
        if (optionalActivities.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Optional Activities',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 8),
          ...optionalActivities.map(buildRow),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final reactiveProgress = ref.watch(
      officialChallengesProvider.select((s) => s.progressFor(widget.challenge.id)),
    );
    if (reactiveProgress != null) {
      OfficialChallengeDayProgress? matchedDay;
      for (final d in reactiveProgress.days) {
        if (d.day == widget.dayNumber) {
          matchedDay = d;
          break;
        }
      }
      matchedDay ??= reactiveProgress.currentDayProgress;
      if (matchedDay != null) {
        _officialDay = matchedDay;
        _dayVerified = matchedDay.isCompleted || reactiveProgress.isCompleted;
      }
    }

    if (!_hasOfficialActivities && _config.kind == ChallengeTaskKind.biometricSync) {
      return _buildFigmaBiometricSheet(context);
    }

    final mediaQuery = MediaQuery.of(context);
    final maxHeight = mediaQuery.size.height * 0.88;
    final completedSlots = _config.kind == ChallengeTaskKind.multiSlotChecklist
        ? ChallengeTaskConfig.countCompletedMealSlots(_diary)
        : (_dayVerified ? 1 : 0);
    final totalSlots = _config.kind == ChallengeTaskKind.multiSlotChecklist
        ? _config.slots.length
        : 1;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle + Compact Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.totalDays > 0
                                  ? 'Day ${widget.dayNumber} of ${widget.totalDays}'
                                  : 'Day ${widget.dayNumber}',
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF14AE5C),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _hasOfficialActivities
                                  ? widget.challenge.title
                                  : _config.headerTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF18181B),
                                letterSpacing: -0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _dayVerified
                              ? const Color(0xFFE8FDF0)
                              : const Color(0xFFF4F5F7),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _hasOfficialActivities
                              ? '${_officialDay!.activities.where((a) => a.isCompleted).length}/${_officialDay!.activities.length} Done'
                              : _config.kind == ChallengeTaskKind.multiSlotChecklist
                                  ? '$completedSlots/$totalSlots Meals'
                                  : (_dayVerified ? 'Verified' : 'In Progress'),
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _dayVerified
                                ? const Color(0xFF14AE5C)
                                : const Color(0xFF475569),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('check_in_back_button'),
                        onPressed: () =>
                            Navigator.of(context).pop(_dayVerified),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: Color(0xFF64748B),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Body
            Flexible(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: _hasOfficialActivities
                    ? _buildOfficialActivitiesBody()
                    : switch (_config.kind) {
                        ChallengeTaskKind.multiSlotChecklist =>
                          _buildMealSheetBody(completedSlots, totalSlots),
                        ChallengeTaskKind.biometricSync => const SizedBox.shrink(),
                        ChallengeTaskKind.proofAction => _buildProofSheetBody(),
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMealSheetBody(int completedSlots, int totalSlots) {
    final suggestedMeal =
        ChallengeTaskConfig.suggestedMealTypeForTime(DateTime.now());
    final progressRatio =
        totalSlots > 0 ? (completedSlots / totalSlots).clamp(0.0, 1.0) : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _dayVerified
              ? 'Day ${widget.dayNumber} Verified! All 3 meals logged.'
              : _config.taskDescription,
          style: GoogleFonts.dmSans(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF64748B),
            height: 1.35,
          ),
        ),
        const SizedBox(height: 12),

        // Slim animated progress bar
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: progressRatio),
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          builder: (_, val, __) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: val,
                backgroundColor: const Color(0xFFF1F5F9),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF14AE5C),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),

        if (_isLoadingDiary)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: CircularProgressIndicator(
                color: Color(0xFF14AE5C),
                strokeWidth: 2.5,
              ),
            ),
          )
        else
          ..._config.slots.map((slot) {
            final mealType = slot.mealType!;
            final entries = _diary[mealType] ?? const [];
            final isUpNext = !widget.isDayCompleted &&
                !_dayVerified &&
                entries.isEmpty &&
                mealType == suggestedMeal;

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _MealSheetTile(
                key: Key('meal_slot_${slot.id}'),
                slot: slot,
                entries: entries,
                isUpNext: isUpNext,
                readOnly: widget.isDayCompleted,
                onSnapMeal: () => _launchMealCamera(mealType),
              ),
            );
          }),

        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: _dayVerified
              ? Padding(
                  key: const Key('meal_day_completed_footer'),
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      if (!widget.isDayCompleted) ...[
                        OutlinedButton(
                          onPressed: _launchStoryProof,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF14AE5C),
                            side: const BorderSide(color: Color(0xFF14AE5C)),
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: const Icon(Icons.share_rounded, size: 18),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: ElevatedButton(
                          key: const Key('check_in_done_button'),
                          onPressed: () => Navigator.of(context).pop(true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF14AE5C),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            minimumSize: const Size.fromHeight(48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: Text(
                            widget.isDayCompleted
                                ? 'Close'
                                : 'Done for Day ${widget.dayNumber}',
                            style: GoogleFonts.dmSans(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  _BiometricStats _resolveBiometricProgress(HealthProvider health) {
    final target = _config.dailyTargetValue ?? 10000;
    final liveSteps = health.todaySteps ?? 0;

    final calsVital = health.getLatestVital('active_calories') ??
        health.getLatestVital('calories') ??
        health.getLatestVital('active_energy_burned');
    final double? parsedCals = calsVital != null
        ? double.tryParse(calsVital['value']?.toString() ?? '')
        : null;
    final int liveCals = parsedCals != null && parsedCals > 0
        ? parsedCals.round()
        : (liveSteps > 0 ? (liveSteps * 0.042).round() : 0);

    switch (_config.biometricMetric) {
      case ChallengeBiometricMetric.flightsClimbed:
        final vital = health.getLatestVital('flights_climbed') ??
            health.getLatestVital('flights') ??
            health.getLatestVital('stairs');
        final parsed = double.tryParse(vital?['value']?.toString() ?? '');
        final hasRealData = (parsed != null && parsed > 0) ||
            (parsedCals != null && parsedCals > 0) ||
            liveSteps > 0;
        final int liveFloors = parsed != null && parsed > 0
            ? parsed.round()
            : (liveSteps > 0 ? (liveSteps / 160).round() : 0);
        final ratio = (liveFloors / target).clamp(0.0, 1.0);
        final int topPercent = hasRealData
            ? ((1.0 - ratio * 0.95) * 100).round().clamp(1, 99)
            : 100;
        return _BiometricStats(
          stat1Val: hasRealData ? '$topPercent%' : '--',
          stat1Label: hasRealData
              ? 'You are top $topPercent% of the climbers'
              : 'Sync Health data to see your ranking',
          stat2Val: '$liveFloors',
          stat2Label: '/${target.round()} floors climbed',
          stat3Val: '$liveCals',
          stat3Label: 'extra calories burned',
          isGoalMet: liveFloors >= target,
        );
      case ChallengeBiometricMetric.distanceKm:
        final vital = health.getLatestVital('distance') ??
            health.getLatestVital('running_distance') ??
            health.getLatestVital('walking_distance');
        final parsed = double.tryParse(vital?['value']?.toString() ?? '');
        final double? distKm = parsed != null
            ? (parsed > 50 ? parsed / 1000.0 : parsed)
            : null;
        final hasRealData = (distKm != null && distKm > 0) ||
            (parsedCals != null && parsedCals > 0) ||
            liveSteps > 0;
        final double liveKm = distKm != null && distKm > 0
            ? distKm
            : (liveSteps > 0 ? liveSteps * 0.00078 : 0.0);
        final ratio = (liveKm / target).clamp(0.0, 1.0);
        final int topPercent = hasRealData
            ? ((1.0 - ratio * 0.92) * 100).round().clamp(1, 99)
            : 100;
        return _BiometricStats(
          stat1Val: hasRealData ? '$topPercent%' : '--',
          stat1Label: hasRealData
              ? 'You are top $topPercent% of the runners'
              : 'Sync Health data to see your ranking',
          stat2Val: liveKm.toStringAsFixed(1),
          stat2Label: '/${target.toStringAsFixed(1)} km completed today',
          stat3Val: '$liveCals',
          stat3Label: 'extra calories burned',
          isGoalMet: liveKm >= target,
        );
      case ChallengeBiometricMetric.steps:
      case null:
        final hasRealData =
            liveSteps > 0 || (parsedCals != null && parsedCals > 0);
        final ratio = (liveSteps / target).clamp(0.0, 1.0);
        final int topPercent = hasRealData
            ? ((1.0 - ratio * 0.88) * 100).round().clamp(1, 99)
            : 100;
        return _BiometricStats(
          stat1Val: hasRealData ? '$topPercent%' : '--',
          stat1Label: hasRealData
              ? 'You are top $topPercent% of the walkers'
              : 'Sync Health data to see your ranking',
          stat2Val: NumberFormat.decimalPattern().format(liveSteps),
          stat2Label:
              '/${NumberFormat.decimalPattern().format(target.round())} steps walked today',
          stat3Val: '$liveCals',
          stat3Label: 'extra calories burned',
          isGoalMet: liveSteps >= target,
        );
    }
  }

  Future<void> _captureCardAndShare(_BiometricStats stats) async {
    if (_isCapturingShareCard) return;
    HapticFeedback.lightImpact();

    setState(() => _isCapturingShareCard = true);
    File? capturedCard;
    try {
      if (widget.onCaptureShareCard != null) {
        capturedCard = await widget.onCaptureShareCard!(_shareCardBoundaryKey);
      } else {
        capturedCard = await StoryMediaPipeline.compositeAndRasterizeImage(
          boundaryKey: _shareCardBoundaryKey,
        );
      }
    } catch (e) {
      debugPrint('[ChallengeDayCheckInSheet] Card capture failed, falling back: $e');
      capturedCard = null;
    } finally {
      if (mounted) {
        setState(() => _isCapturingShareCard = false);
      }
    }

    if (!mounted) return;

    final beforePostCount = ref.read(storyProvider).posts.length;
    final coordinator = ref.read(challengesCoordinatorProvider);
    final beforeThumb = coordinator
        .getEnrollment(widget.challenge.id)
        ?.dailyRecords
        .where((d) => d.dayNumber == widget.dayNumber)
        .firstOrNull
        ?.publishedThumbnailUrl;

    if (capturedCard != null && capturedCard.existsSync()) {
      final statSummary =
          'Day ${widget.dayNumber} • ${stats.stat2Val} ${stats.stat2Label.replaceFirst('/', '').trim()}';
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => StoryEditorPage(
            mediaFiles: [capturedCard!],
            isVideo: false,
            initialShowGrid: false,
            initialCaption: statSummary,
            initialChallengeTitle: widget.challenge.title,
            initialChallengeId: widget.challenge.id,
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CreateStoryPage(
            initialChallengeTitle: widget.challenge.title,
            initialChallengeId: widget.challenge.id,
          ),
        ),
      );
    }

    if (!mounted) return;
    final afterPosts = ref.read(storyProvider).posts;
    final afterThumb = coordinator
        .getEnrollment(widget.challenge.id)
        ?.dailyRecords
        .where((d) => d.dayNumber == widget.dayNumber)
        .firstOrNull
        ?.publishedThumbnailUrl;

    final storyPublished = afterPosts.length > beforePostCount ||
        (afterThumb != null &&
            afterThumb.isNotEmpty &&
            afterThumb != beforeThumb);

    if (storyPublished && !_dayVerified) {
      final latestThumb = afterThumb?.isNotEmpty == true
          ? afterThumb
          : (afterPosts.isNotEmpty && afterPosts.first.imageUrls.isNotEmpty
              ? afterPosts.first.imageUrls.first
              : null);
      setState(() => _dayVerified = true);
      if (!_didTriggerVerificationCallback) {
        _didTriggerVerificationCallback = true;
        widget.onDayVerified?.call(latestThumb);
      }
    }
  }

  /// Figma-matched bottom sheet for Steps, Running, and Stairs challenges.
  Widget _buildFigmaBiometricSheet(BuildContext context) {
    final health = ref.watch(healthProvider);
    final auth = ref.watch(authProvider);
    final stats = _resolveBiometricProgress(health);

    final userProfile = auth.profile ?? const <String, dynamic>{};
    final userAvatarUrl =
        (userProfile['avatar_url'] ?? auth.user?['avatar_url'])
                ?.toString()
                .trim() ??
            '';
    final userDisplayName =
        auth.displayName.trim().isEmpty ? 'You' : auth.displayName.trim();
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),

                // Shareable Card Snapshot Boundary (captured directly when tapping "Snap and Share")
                RepaintBoundary(
                  key: _shareCardBoundaryKey,
                  child: Container(
                    color: Colors.white,
                    width: double.infinity,
                    padding: const EdgeInsets.only(top: 12, bottom: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top edge-to-edge Figma character illustration
                        SizedBox(
                          width: double.infinity,
                          height: 220,
                          child: SvgPicture.asset(
                            'assets/images/snap_and_share.svg',
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            errorBuilder: (_, __, ___) => const SizedBox(
                              height: 220,
                              child: Center(
                                child: Icon(
                                  Icons.fitness_center_rounded,
                                  size: 60,
                                  color: Color(0xFF14AE5C),
                                ),
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 22),

                        // User Identity Progress Pill (tappable LIVE badge refreshes Health sync)
                        Center(
                          child: Container(
                            width: 308,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xFF14AE5C)
                                        .withValues(alpha: 0.12),
                                    border: Border.all(
                                      color: const Color(0xFF14AE5C),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: ClipOval(
                                    child: userAvatarUrl.isNotEmpty
                                        ? Image.network(
                                            userAvatarUrl,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) =>
                                                _buildAvatarInitial(
                                                    userDisplayName),
                                          )
                                        : _buildAvatarInitial(userDisplayName),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        userDisplayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.dmSans(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: const Color(0xFF1E293B),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Day ${widget.dayNumber} • Real-time Sync',
                                        style: GoogleFonts.dmSans(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w500,
                                          color: const Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                GestureDetector(
                                  key: const Key('biometric_sync_button'),
                                  onTap: _isSyncingBiometric
                                      ? null
                                      : _syncBiometricTarget,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE8FDF0),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_isSyncingBiometric)
                                          const SizedBox(
                                            width: 8,
                                            height: 8,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.6,
                                              color: Color(0xFF14AE5C),
                                            ),
                                          )
                                        else
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFF14AE5C),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _isSyncingBiometric ? 'SYNC' : 'LIVE',
                                          style: GoogleFonts.dmSans(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            color: const Color(0xFF14AE5C),
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Bold Italic Figma Stat Rows
                        Center(
                          child: SizedBox(
                            width: 308,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildFigmaStatRow(
                                    stats.stat1Val, stats.stat1Label),
                                const SizedBox(height: 22),
                                _buildFigmaStatRow(
                                    stats.stat2Val, stats.stat2Label),
                                const SizedBox(height: 22),
                                _buildFigmaStatRow(
                                    stats.stat3Val, stats.stat3Label),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 4),

                // Primary CTA: "Snap and Share"
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      key: const Key('snap_and_share_button'),
                      onPressed: _isCapturingShareCard
                          ? null
                          : () => _captureCardAndShare(stats),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(27),
                        ),
                      ),
                      child: _isCapturingShareCard
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text(
                              'Snap and Share',
                              style: GoogleFonts.dmSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                    ),
                  ),
                ),

                const SizedBox(height: 28),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAvatarInitial(String userDisplayName) {
    return Center(
      child: Text(
        userDisplayName.isNotEmpty ? userDisplayName[0].toUpperCase() : 'U',
        style: GoogleFonts.dmSans(
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: const Color(0xFF14AE5C),
        ),
      ),
    );
  }

  Widget _buildFigmaStatRow(String value, String label) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          value,
          style: GoogleFonts.dmSans(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            fontStyle: FontStyle.italic,
            color: const Color(0xFF18181B),
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w400,
              color: const Color(0xFF18181B),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProofSheetBody() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _dayVerified
                ? const Color(0xFFECF8F1)
                : const Color(0xFFF7F8FA),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _dayVerified
                  ? const Color(0xFF14AE5C).withValues(alpha: 0.35)
                  : const Color(0xFFE9ECEF),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _dayVerified
                    ? 'Day ${widget.dayNumber} Completed'
                    : _config.taskHeadline,
                style: GoogleFonts.dmSans(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF18181B),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _config.taskDescription,
                style: GoogleFonts.dmSans(
                  fontSize: 13.5,
                  color: const Color(0xFF475569),
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          key: const Key('proof_action_submit_button'),
          onPressed: _launchStoryProof,
          icon: Icon(
            _dayVerified
                ? Icons.add_photo_alternate_rounded
                : Icons.videocam_rounded,
          ),
          label: Text(
            _dayVerified
                ? 'Add Another Story Proof'
                : 'Capture Photo / Video Proof',
            style: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF14AE5C),
            foregroundColor: Colors.white,
            elevation: 0,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
        ),
      ],
    );
  }
}

class _BiometricStats {
  final String stat1Val;
  final String stat1Label;
  final String stat2Val;
  final String stat2Label;
  final String stat3Val;
  final String stat3Label;
  final bool isGoalMet;

  const _BiometricStats({
    required this.stat1Val,
    required this.stat1Label,
    required this.stat2Val,
    required this.stat2Label,
    required this.stat3Val,
    required this.stat3Label,
    required this.isGoalMet,
  });
}

class _MealSheetTile extends StatelessWidget {
  final ChallengeTaskSlot slot;
  final List<NutritionDiaryEntry> entries;
  final bool isUpNext;
  final bool readOnly;
  final VoidCallback onSnapMeal;

  const _MealSheetTile({
    super.key,
    required this.slot,
    required this.entries,
    required this.isUpNext,
    required this.readOnly,
    required this.onSnapMeal,
  });

  @override
  Widget build(BuildContext context) {
    final isDone = entries.isNotEmpty;
    final totalCalories = entries.fold<double>(
      0,
      (sum, e) => sum + e.item.calories,
    );
    final foodSummary = entries
        .map((e) => e.item.name.trim())
        .where((name) => name.isNotEmpty)
        .take(2)
        .join(', ');
    final thumbUrl = entries
        .map((e) => e.imageUrl?.trim())
        .firstWhere((u) => u != null && u.isNotEmpty, orElse: () => null);
    final loggedTime = entries
        .map((e) => e.eatingTime)
        .firstWhere((t) => t != null, orElse: () => null);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: readOnly ? null : onSnapMeal,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: isDone ? const Color(0xFFECF8F1) : const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDone
                  ? const Color(0xFF14AE5C).withValues(alpha: 0.4)
                  : isUpNext
                      ? const Color(0xFF14AE5C).withValues(alpha: 0.65)
                      : const Color(0xFFE5E7EB),
              width: isUpNext && !isDone ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              _buildLeadingVisual(thumbUrl, isDone),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            slot.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF18181B),
                            ),
                          ),
                        ),
                        if (isUpNext && !isDone) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE8FDF0),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              'Up Next',
                              style: GoogleFonts.dmSans(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF14AE5C),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    if (isDone)
                      Text(
                        '${foodSummary.isNotEmpty ? foodSummary : 'Meal logged'}'
                        '${totalCalories > 0 ? ' • ${totalCalories.round()} kcal' : ''}'
                        '${loggedTime != null ? ' • ${DateFormat.jm().format(loggedTime.toLocal())}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF166534),
                        ),
                      )
                    else
                      Text(
                        slot.timeWindowHint,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (isDone)
                const Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF14AE5C),
                  size: 24,
                )
              else if (!readOnly)
                ElevatedButton.icon(
                  key: Key('log_${slot.id}_camera_button'),
                  onPressed: onSnapMeal,
                  icon: const Icon(Icons.camera_alt_rounded, size: 15),
                  label: Text(
                    'Snap',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeadingVisual(String? thumbUrl, bool isDone) {
    if (isDone && thumbUrl != null && thumbUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: SizedBox(
          width: 46,
          height: 46,
          child: thumbUrl.startsWith('http')
              ? Image.network(
                  thumbUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _svgOrIconVisual(isDone),
                )
              : Image.file(
                  File(thumbUrl),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _svgOrIconVisual(isDone),
                ),
        ),
      );
    }
    return _svgOrIconVisual(isDone);
  }

  Widget _svgOrIconVisual(bool isDone) {
    final bgColor = isDone
        ? const Color(0xFF14AE5C).withValues(alpha: 0.14)
        : Colors.white;
    final iconColor = isDone ? const Color(0xFF14AE5C) : slot.accentColor;

    return Container(
      width: 46,
      height: 46,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(13),
        border: isDone
            ? null
            : Border.all(color: const Color(0xFFE5E7EB), width: 1),
      ),
      child: slot.svgAsset != null
          ? SvgPicture.asset(
              slot.svgAsset!,
              fit: BoxFit.contain,
              placeholderBuilder: (_) =>
                  Icon(slot.icon, color: iconColor, size: 22),
            )
          : Icon(slot.icon, color: iconColor, size: 22),
    );
  }
}
