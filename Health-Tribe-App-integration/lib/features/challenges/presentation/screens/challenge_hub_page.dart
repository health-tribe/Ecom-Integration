import 'package:health_tribe_app/features/challenges/providers/step_day_state.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/activity_steps_service.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_day_check_in_page.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/congratulation_commitment_screen.dart';
export 'package:health_tribe_app/features/challenges/presentation/widgets/congratulation_commitment_screen.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/widget_setup_screen.dart';
import 'package:health_tribe_app/features/challenges/providers/widget_setup_provider.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChallengeHubPage extends ConsumerStatefulWidget {
  final DiscoverChallenge challenge;
  final bool openCurrentDay;

  const ChallengeHubPage({
    super.key,
    required this.challenge,
    this.openCurrentDay = false,
  });

  @override
  ConsumerState<ChallengeHubPage> createState() => _ChallengeHubPageState();
}

class _ChallengeHubPageState extends ConsumerState<ChallengeHubPage>
    with WidgetsBindingObserver {
  int _completedDays = 0; // 0 until server/cache confirms progress
  int _totalDays = 0;
  int _targetSteps = 0;
  bool _isSyncing = false;
  bool _todayVerified = false;
  int _todayLoggedMealsCount = 0;
  bool _journeyExpanded = false;
  bool _isHoldingMealButton = false;
  Timer? _mealHoldTimer;
  final Map<int, String> _dayThumbnails = {};
  bool _isJoining = false;
  bool _isShowingCompletionPopup = false;
  int _acknowledgedRewardSilver = 0;
  String? _checkedRewardReceiptAccount;

  OfficialChallengeOverview? get _officialOverview => _isOfficialChallenge
      ? ref.read(officialChallengesProvider).overviewFor(widget.challenge.id)
      : null;

  OfficialChallengeProgress? get _officialProgress => _isOfficialChallenge
      ? ref.read(officialChallengesProvider).progressFor(widget.challenge.id)
      : null;

  bool get _isOfficialChallenge =>
      OfficialChallengesService.isValidUuid(widget.challenge.id);

  bool get _isMealChallenge =>
      !_isOfficialChallenge && ChallengeTaskConfig.isMealChallenge(widget.challenge);

  bool get _isRunningChallenge =>
      ChallengeTaskConfig.isRunningChallenge(widget.challenge);

  bool get _isStairChallenge =>
      ChallengeTaskConfig.isStairChallenge(widget.challenge);

  bool get _isStepChallenge =>
      ChallengeTaskConfig.isStepChallenge(widget.challenge);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Fast-path: seed with cached overview/progress/rewards if available for 0ms transition
    final cachedOverview = OfficialChallengesService.instance.getCachedOverview(widget.challenge.id);
    final cachedProgress = OfficialChallengesService.instance.getCachedProgress(widget.challenge.id);
    final cachedRewards = OfficialChallengesService.instance.getCachedRewards(widget.challenge.id);
    _totalDays = widget.challenge.durationDays ?? ChallengeTaskConfig.parseDurationDays(
      widget.challenge.duration,
      fallback: _isOfficialChallenge ? 0 : 14,
    );
    if (cachedOverview != null && cachedOverview.durationDays > 0) {
      _totalDays = cachedOverview.durationDays;
    }
    if (cachedProgress != null) {
      if (cachedProgress.durationDays > 0) {
        _totalDays = cachedProgress.durationDays;
      }
      _completedDays = cachedProgress.completedDays;
      _todayVerified = (cachedProgress.currentDayProgress?.isCompleted ?? false) ||
          cachedProgress.isCompleted;
    }

    _targetSteps = _isOfficialChallenge
        ? 0
        : ChallengeTaskConfig.parseDailyStepsTarget(widget.challenge.title);

    if (cachedProgress == null && !_isOfficialChallenge) {
      final coordinator = ref.read(challengesCoordinatorProvider);
      final enrollment = coordinator.getEnrollment(widget.challenge.id);
      if (enrollment != null) {
        _completedDays = enrollment.completedDaysCount;
        final now = DateTime.now();
        for (final record in enrollment.dailyRecords) {
          if (record.publishedThumbnailUrl != null &&
              record.publishedThumbnailUrl!.isNotEmpty) {
            _dayThumbnails[record.dayNumber] = record.publishedThumbnailUrl!;
          }
          if (record.status == ChallengeDayStatus.completed &&
              record.date.year == now.year &&
              record.date.month == now.month &&
              record.date.day == now.day) {
            _todayVerified = true;
          }
        }
        if (_completedDays >= _totalDays && _totalDays > 0) {
          _todayVerified = true;
        }
      } else {
        _completedDays = (widget.challenge.progress * _totalDays).round();
        if (_completedDays >= _totalDays && _totalDays > 0) {
          _todayVerified = true;
        }
      }
    }

    // Mirror KlikInsightPage initialization: load health data and trigger sync with Health Connect / HealthKit
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (_isOfficialChallenge) {
          ref
              .read(officialChallengesProvider.notifier)
              .seedFromServiceCache(widget.challenge.id);
        }
        _loadOfficialOverview();
        ref.read(healthProvider).loadHealthData().catchError((e) {
          debugPrint('[ChallengeHubPage] loadHealthData error: $e');
        });
        if (!_isOfficialChallenge) {
          if (!_isMealChallenge) {
            _syncFromHealthApp(userTriggered: false);
          } else {
            _syncMealChallengeFromRealLife(userTriggered: false);
          }
        }
      }
    });
  }

  Future<void> _loadOfficialOverview() async {
    if (!OfficialChallengesService.isValidUuid(widget.challenge.id)) {
      return;
    }
    final session = ref.read(officialChallengesProvider);
    try {
      final overview = await ref
          .read(officialChallengesProvider.notifier)
          .loadOverview(widget.challenge.id, forceRefresh: true);
      // Ignore responses that arrive after an account switch.
      if (overview != null && mounted && _sameSession(session)) {
        if (overview.durationDays > 0) {
          setState(() => _totalDays = overview.durationDays);
        }
        if (overview.isJoined == true) {
          await _loadOfficialProgress();
          if (mounted && widget.openCurrentDay && _officialProgress?.currentDayProgress != null) {
            final day = _officialProgress!.currentDayProgress!;
            await _openDayCheckIn(day.day, widget.challenge.applyOverview(overview),
                isDone: day.isCompleted, isCurrent: !day.isCompleted);
          }
        }
      }
    } catch (e) {
      debugPrint('[ChallengeHubPage] _loadOfficialOverview error: $e');
    }
  }

  bool _sameSession(OfficialChallengesState before) {
    final now = ref.read(officialChallengesProvider);
    return now.accountId == before.accountId &&
        now.sessionEpoch == before.sessionEpoch;
  }

  Future<void> _loadOfficialProgress() async {
    if (!OfficialChallengesService.isValidUuid(widget.challenge.id)) return;
    final session = ref.read(officialChallengesProvider);
    await ref
        .read(officialChallengesProvider.notifier)
        .refreshHubData(widget.challenge.id);
    if (mounted && _sameSession(session)) {
      unawaited(_maybeShowChallengeCompletedPopup());
    }
  }

  Future<void> _maybeShowChallengeCompletedPopup() async {
    if (!mounted || !_isOfficialChallenge || _isShowingCompletionPopup) return;
    if (_officialProgress?.isCompleted != true &&
        _officialOverview?.enrollmentStatus != 'COMPLETED') {
      return;
    }
    final account = ref.read(walletAccountProvider);
    if (account == null || account == _checkedRewardReceiptAccount) return;

    _isShowingCompletionPopup = true;
    try {
      final rewards = await ref
          .read(officialChallengesProvider.notifier)
          .loadRewards(widget.challenge.id, requireFresh: true);
      if (!mounted || ref.read(walletAccountProvider) != account ||
          rewards == null) return;

      final prefs = await SharedPreferences.getInstance();
      if (!mounted || ref.read(walletAccountProvider) != account ||
          ModalRoute.of(context)?.isCurrent != true) return;
      final key = 'challenge_reward_receipts_v1_${account}_${widget.challenge.id}';
      final seen = prefs.getStringList(key)?.toSet() ?? <String>{};
      final awards = rewards.earnedClaims.where(
        (claim) => claim.isEarned && claim.claimId.isNotEmpty &&
            claim.coinsAwarded > 0 && !seen.contains(claim.claimId),
      ).toList();
      _checkedRewardReceiptAccount = account;
      if (awards.isEmpty) return;

      final silver = awards.fold<int>(0, (sum, claim) => sum + claim.coinsAwarded);
      final amount = NumberFormat.decimalPattern('en_IN').format(silver);
      invalidateWalletAfterConversion(ref);
      final acknowledged = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Challenge rewards confirmed'),
          content: Text('The server awarded $amount Silver Coins for ${widget.challenge.title}.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (acknowledged == true && mounted &&
          ref.read(walletAccountProvider) == account) {
        setState(() => _acknowledgedRewardSilver += silver);
        await prefs.setStringList(key, [...seen, ...awards.map((claim) => claim.claimId)]);
      }
    } catch (error) {
      debugPrint('[ChallengeHubPage] Could not show reward receipt: $error');
    } finally {
      _isShowingCompletionPopup = false;
    }
  }

  OfficialChallengeDayProgress? _resolveOfficialDayProgress(int dayNum) {
    final days = _officialProgress?.days;
    if (days == null || days.isEmpty) return null;
    for (final d in days) {
      if (d.day == dayNum) return d;
    }
    return _officialProgress?.currentDayProgress;
  }

  @override
  void dispose() {
    _mealHoldTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      if (_isOfficialChallenge) {
        unawaited(_loadOfficialProgress());
      } else if (_isMealChallenge) {
        _syncMealChallengeFromRealLife(userTriggered: false);
      } else if (!_isRunningChallenge) {
        debugPrint('[ChallengeHubPage] Resumed, syncing with Klik Health data...');
        _syncFromHealthApp(userTriggered: false);
      }
    }
  }

  /// Extract steps exactly like KlikInsightPage & KlikFitnessCombinedScreen
  int _resolveStepsFromHealth(HealthProvider health) {
    if (health.todaySteps != null && health.todaySteps! > 0) {
      return health.todaySteps!;
    }
    for (final vital in health.vitals) {
      if (vital is! Map) continue;
      final type = vital['metric_type']?.toString().trim().toLowerCase();
      if (type == 'steps' || type == 'step_count' || type == 'step') {
        final val = vital['value'];
        if (val is num) return val.toInt();
        final parsed = int.tryParse(val.toString());
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    return health.todaySteps ?? 0;
  }

  /// Sync live steps from Health Connect / Apple Health / Pedometer via HealthProvider
  Future<void> _syncFromHealthApp({bool userTriggered = false}) async {
    if (_isSyncing) return;
    final capturedAccountId = _isOfficialChallenge ? DioClient.instance.activeAccountId : null;
    final capturedDioEpoch = _isOfficialChallenge ? DioClient.instance.sessionEpoch : null;
    setState(() => _isSyncing = true);

    try {
      // Trigger the central HealthProvider sync that Klik Insight uses
      await ref
          .read(healthProvider)
          .syncWithHealthHub(promptIfDisconnected: userTriggered);
      await ref.read(healthProvider).fetchVitalsFast(forceReload: true);
    } catch (e) {
      debugPrint('[ChallengeHubPage] _syncFromHealthApp error: $e');
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }

    if (!mounted) return;

    final health = ref.read(healthProvider);
    final currentSteps = _resolveStepsFromHealth(health);

    if (_isOfficialChallenge && currentSteps >= 0) {
      if (capturedAccountId == null ||
          capturedAccountId != DioClient.instance.activeAccountId ||
          capturedDioEpoch != DioClient.instance.sessionEpoch) return;
      final syncRes = await ActivityStepsService.instance.syncDailySteps(
        steps: currentSteps,
        triggerProgressRefresh: false,
      );
      if (syncRes.success && mounted) {
        await ref.read(officialChallengesProvider.notifier).refreshAfterActivitySync(
              challengeId: widget.challenge.id,
              expectedAccountId: capturedAccountId,
              expectedDioEpoch: capturedDioEpoch,
            );
      }
      if (userTriggered &&
          mounted &&
          capturedAccountId == DioClient.instance.activeAccountId &&
          capturedDioEpoch == DioClient.instance.sessionEpoch) {
        final state = ref.read(officialChallengesProvider);
        final verified = syncRes.success &&
            (state.progressFor(widget.challenge.id)?.currentDayProgress?.isCompleted ?? false);
        final message = !syncRes.success
            ? 'Steps couldn’t sync. Try again.'
            : verified
                ? 'Steps synced. Challenge day verified!'
                : state.isSyncUnchanged(widget.challenge.id)
                    ? 'Activity saved. Challenge progress hasn’t changed yet.'
                    : 'Steps synced. Challenge progress updated.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message, style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
            backgroundColor: verified ? const Color(0xFF14AE5C) : AppColors.grey500,
            duration: const Duration(seconds: 3),
          ),
        );
      }
      return;
    } else if (currentSteps >= _targetSteps && !_todayVerified) {
      final currentDay = (_completedDays + 1).clamp(1, _totalDays > 0 ? _totalDays : 1);
      _markDayVerified(currentDay);
    } else if (!_isOfficialChallenge && currentSteps >= 0) {
      unawaited(
        ref.read(challengesCoordinatorProvider).recordDailySteps(
              challengeId: widget.challenge.id,
              steps: currentSteps,
              context: context,
            ),
      );
    }

    if (userTriggered && mounted) {
      final formattedSteps = NumberFormat.decimalPattern().format(currentSteps);
      final formattedTarget = NumberFormat.decimalPattern().format(_targetSteps);
      final msg = currentSteps >= _targetSteps
          ? "Synced $formattedSteps steps from Health! Day $_completedDays verified! 🎉"
          : currentSteps > 0
              ? "Synced $formattedSteps / $formattedTarget steps from Health. Keep walking! 👟"
              : "Synced from Health: 0 steps recorded yet today. Keep moving!";
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            msg,
            style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: currentSteps >= _targetSteps
              ? const Color(0xFF14AE5C)
              : AppColors.grey500,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  /// Sync real-life logged meals from NutritionLocalStore for KLIK Your Meal challenge.
  /// Requires Breakfast, Lunch, and Dinner to all be logged before marking the day verified.
  Future<void> _syncMealChallengeFromRealLife({bool userTriggered = false}) async {
    if (!_isMealChallenge || _isSyncing) return;

    final coordinator = ref.read(challengesCoordinatorProvider);
    final isJoined =
        widget.challenge.isJoined || coordinator.isEnrolled(widget.challenge.id);
    if (!isJoined) return;

    setState(() => _isSyncing = true);

    try {
      final now = DateTime.now();

      // Fetch real-life logged meals from NutritionLocalStore for today
      final diary = await NutritionLocalStore.getDiary(now);
      final loggedSlots = ChallengeTaskConfig.countCompletedMealSlots(diary);
      final allThreeLogged =
          ChallengeTaskConfig.areAllRequiredMealSlotsLogged(diary);

      final requiredEntries = <NutritionDiaryEntry>[
        for (final meal in ChallengeTaskConfig.requiredMealTypes)
          ...(diary[meal] ?? const <NutritionDiaryEntry>[]),
      ];

      String? firstPhotoUrl;
      for (final entry in requiredEntries) {
        if (entry.imageUrl != null && entry.imageUrl!.trim().isNotEmpty) {
          firstPhotoUrl = entry.imageUrl!.trim();
          break;
        }
      }

      if (mounted) {
        setState(() {
          _todayLoggedMealsCount = loggedSlots;
          if (firstPhotoUrl != null) {
            final currentDay = (_completedDays + 1).clamp(1, _totalDays > 0 ? _totalDays : 1);
            _dayThumbnails[currentDay] = firstPhotoUrl;
          }
        });
      }

      if (allThreeLogged && !_todayVerified) {
        final currentDay = (_completedDays + 1).clamp(1, _totalDays > 0 ? _totalDays : 1);
        _markDayVerified(currentDay, mediaUrl: firstPhotoUrl ?? '');

        if (userTriggered && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "Breakfast, Lunch & Dinner logged! Day $currentDay verified with KLIK! 🥗",
                style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
              ),
              backgroundColor: const Color(0xFF14AE5C),
              duration: const Duration(seconds: 3),
            ),
          );
        }
      } else if (userTriggered && mounted && _todayVerified) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Day $_completedDays is already verified for today! 🔥",
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: const Color(0xFF14AE5C),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      debugPrint('[ChallengeHubPage] _syncMealChallengeFromRealLife error: $e');
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  String? _effectiveEnrollmentStatus(DiscoverChallenge currentChallenge) {
    return currentChallenge.overview?.enrollmentStatus ??
        _officialOverview?.enrollmentStatus;
  }

  bool _isOfficialClosedForUser(DiscoverChallenge currentChallenge) {
    final status = _effectiveEnrollmentStatus(currentChallenge);
    return status == 'COMPLETED' || status == 'ABORTED';
  }

  Future<bool> _joinChallenge(
    DiscoverChallenge currentChallenge, {
    bool showSuccessSnackBar = true,
  }) async {
    if (_isJoining) return false;

    if (OfficialChallengesService.isValidUuid(currentChallenge.id)) {
      if (_isOfficialClosedForUser(currentChallenge)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'You have already completed or aborted this challenge',
                style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
              ),
              backgroundColor: AppColors.grey500,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        return false;
      }

      if (mounted) {
        setState(() => _isJoining = true);
      }
      try {
        final result = await ref
            .read(officialChallengesProvider.notifier)
            .joinChallenge(currentChallenge.id);

        if (!mounted) return result.success;

        if (result.success) {
          if (showSuccessSnackBar) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  "Joined ${currentChallenge.title}! Let's crush it! 💪",
                  style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
                ),
                backgroundColor: const Color(0xFF14AE5C),
                duration: const Duration(seconds: 2),
              ),
            );
          }
          return true;
        }

        if (result.isConflict) {
          unawaited(_loadOfficialOverview());
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.errorMessage ?? 'Unable to join ${currentChallenge.title}',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.grey500,
            duration: const Duration(seconds: 3),
          ),
        );
        return false;
      } finally {
        if (mounted) {
          setState(() => _isJoining = false);
        }
      }
    }

    _toggleJoinStatus(currentChallenge);
    return true;
  }

  void _toggleJoinStatus(DiscoverChallenge currentChallenge) {
    final willBeJoined = !currentChallenge.isJoined;

    ref
        .read(discoverChallengesProvider.notifier)
        .toggleJoin(currentChallenge.id);

    // Sync with canonical coordinator
    if (willBeJoined) {
      try {
        final coordinator = ref.read(challengesCoordinatorProvider);
        if (!coordinator.isEnrolled(currentChallenge.id)) {
          coordinator.enrollInChallenge(challengeId: currentChallenge.id);
        }
      } catch (_) {}

      // Trigger real-life sync immediately upon joining for meal challenge
      if (_isMealChallenge) {
        _syncMealChallengeFromRealLife(userTriggered: true);
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          willBeJoined
              ? "Joined ${currentChallenge.title}! Let's crush it! 💪"
              : "Left ${currentChallenge.title}",
          style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
        ),
        backgroundColor: willBeJoined
            ? const Color(0xFF14AE5C)
            : AppColors.grey500,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _markDayVerified(int dayNum, {String? mediaUrl}) {
    if (_todayVerified) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Day $dayNum is already verified for today! 🔥",
            style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: const Color(0xFF14AE5C),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final effectiveMediaUrl = mediaUrl ?? '';

    setState(() {
      _todayVerified = true;
      if (_completedDays < _totalDays) {
        _completedDays += 1;
      }
      _dayThumbnails[dayNum] = effectiveMediaUrl;
    });

    final newProgress = (_completedDays / _totalDays).clamp(0.0, 1.0);
    ref
        .read(discoverChallengesProvider.notifier)
        .updateProgress(widget.challenge.id, newProgress);

    if (!OfficialChallengesService.isValidUuid(widget.challenge.id)) {
      unawaited(
        BuddyService.updateChallengeProgress(widget.challenge.id, newProgress)
            .catchError((_) => null),
      );
    }

    // Sync with canonical coordinator if active
    unawaited(_syncVerificationToCoordinator(dayNum, effectiveMediaUrl));

    if (_completedDays >= _totalDays && _totalDays > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_maybeShowChallengeCompletedPopup());
      });
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _isMealChallenge
              ? "Day $dayNum meal verified with KLIK! +${widget.challenge.points} TP streak active! 🥗"
              : "Day $dayNum progress posted & verified! Great job! 🎉",
          style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
        ),
        backgroundColor: const Color(0xFF14AE5C),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _syncVerificationToCoordinator(int dayNum, String mediaUrl) async {
    try {
      final coordinator = ref.read(challengesCoordinatorProvider);
      if (!coordinator.isEnrolled(widget.challenge.id)) {
        final fallback = UnifiedChallenge(
          id: widget.challenge.id,
          title: widget.challenge.title,
          description: widget.challenge.description,
          category: widget.challenge.category,
          tags: widget.challenge.tags,
          totalDays: _totalDays,
          durationLabel: '$_totalDays Days',
          dailyTargetSteps: _targetSteps,
          targetLabel: widget.challenge.description,
          points: widget.challenge.points,
          assetPath: widget.challenge.assetPath,
          isSvg: widget.challenge.isSvg,
        );
        await coordinator.enrollInChallenge(
          challengeId: widget.challenge.id,
          fallbackChallenge: fallback,
          awardJoinReward: false,
        );
      }
      await coordinator.submitChallengeEvidence(
        challengeId: widget.challenge.id,
        dayNumber: dayNum,
        mediaUrl: mediaUrl,
        caption: _isMealChallenge
            ? 'Healthy meal verified with KLIK AI'
            : 'Workout proof completed',
        initialStatus: EvidenceReviewStatus.approved,
      );
      await coordinator.linkPublishedStory(
        challengeId: widget.challenge.id,
        dayNumber: dayNum,
        postId: 'post_${widget.challenge.id}_day$dayNum',
        thumbnailUrl: mediaUrl,
      );
    } catch (e) {
      debugPrint('[ChallengeHubPage] Coordinator sync error: $e');
    }
  }

  Future<void> _openDayCheckIn(
    int dayNum,
    DiscoverChallenge currentChallenge, {
    required bool isDone,
    required bool isCurrent,
  }) async {
    final coordinatorRef = ref.read(challengesCoordinatorProvider);
    final isJoined = currentChallenge.isJoined ||
        widget.challenge.isJoined ||
        coordinatorRef.isEnrolled(currentChallenge.id);

    if (!isJoined) {
      if (_isOfficialClosedForUser(currentChallenge)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'You have already completed or aborted this challenge',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.grey500,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }
      _showJoinPrompt();
      return;
    }

    if (isCurrent) {
      if (_isOfficialChallenge && _resolveOfficialDayProgress(dayNum) == null) {
        await _loadOfficialProgress();
        if (!mounted || _resolveOfficialDayProgress(dayNum) == null) return;
      }
      await ChallengeDayCheckInSheet.show(
        context,
        challenge: currentChallenge,
        dayNumber: dayNum,
        totalDays: _totalDays,
        isDayCompleted: false,
        officialDayProgress: _resolveOfficialDayProgress(dayNum),
        onRefreshOfficialProgress: _isOfficialChallenge ? _loadOfficialProgress : null,
        onSyncOfficialSteps: _isOfficialChallenge
            ? () => _syncFromHealthApp(userTriggered: true)
            : null,
        onDayVerified: (mediaUrl) {
          if (!_isOfficialChallenge && mounted && !_todayVerified) {
            _markDayVerified(dayNum, mediaUrl: mediaUrl);
          }
        },
      );
      if (mounted) {
        if (_isOfficialChallenge) {
          await _loadOfficialProgress();
        } else if (_isMealChallenge) {
          await _syncMealChallengeFromRealLife(userTriggered: false);
        }
      }
      return;
    }

    if (isDone) {
      final officialDay = _resolveOfficialDayProgress(dayNum);
      if (_isMealChallenge || (officialDay != null && officialDay.activities.isNotEmpty)) {
        await ChallengeDayCheckInSheet.show(
          context,
          challenge: currentChallenge,
          dayNumber: dayNum,
          totalDays: _totalDays,
          isDayCompleted: true,
          officialDayProgress: officialDay,
          onRefreshOfficialProgress: _isOfficialChallenge ? _loadOfficialProgress : null,
        );
      } else {
        _showCompletedDayModal(dayNum);
      }
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          "Day $dayNum is locked. Complete Day ${_todayVerified ? _completedDays : _completedDays + 1} first! 🔒",
          style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
        ),
        backgroundColor: AppColors.grey500,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showJoinPrompt() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8FDF0),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.lock_open_rounded, color: Color(0xFF14AE5C), size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Join Challenge First",
                            style: GoogleFonts.dmSans(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppColors.pblack500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            "You must join this challenge to unlock your daily progress journey and submit video/photo proof.",
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isJoining
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            final currentChallenge = ref
                                .read(discoverChallengesProvider)
                                .allChallenges
                                .firstWhere((c) => c.id == widget.challenge.id,
                                    orElse: () => widget.challenge);
                            _joinChallenge(currentChallenge);
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF14AE5C),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                    child: Text(
                      "Join Challenge Now",
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCompletedDayModal(int dayNum) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
                  children: [
                    const Icon(Icons.verified, color: Color(0xFF14AE5C), size: 24),
                    const SizedBox(width: 10),
                    Text(
                      "Day $dayNum Completed",
                      style: GoogleFonts.dmSans(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.pblack500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _isMealChallenge
                      ? "You have snapped and verified your healthy meal for Day $dayNum."
                      : "You have completed your daily check-in for Day $dayNum. You can post additional stories for this day.",
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    color: const Color(0xFF64748B),
                  ),
                ),
                if (_isMealChallenge &&
                    _dayThumbnails[dayNum] != null &&
                    _dayThumbnails[dayNum]!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 150,
                      child: _dayThumbnails[dayNum]!.startsWith('http')
                          ? Image.network(
                              _dayThumbnails[dayNum]!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            )
                          : Image.file(
                              File(_dayThumbnails[dayNum]!),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                _buildModalActionTile(
                  icon: Icons.add_photo_alternate_rounded,
                  title: "Add Another Story / Video",
                  subtitle: "Share more workout or meal highlights for this day",
                  color: const Color(0xFF14AE5C),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CreateStoryPage(
                          initialChallengeTitle: widget.challenge.title,
                          initialChallengeId: widget.challenge.id,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildModalActionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.dmSans(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.pblack500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final health = ref.watch(healthProvider);
    final officialOverview = _isOfficialChallenge
        ? ref.watch(
            officialChallengesProvider.select((s) => s.overviewFor(widget.challenge.id)),
          )
        : null;
    final officialProgress = _isOfficialChallenge
        ? ref.watch(
            officialChallengesProvider.select((s) => s.progressFor(widget.challenge.id)),
          )
        : null;
    final officialRewards = _isOfficialChallenge
        ? ref.watch(
            officialChallengesProvider.select((s) => s.rewardsFor(widget.challenge.id)),
          )
        : null;
    final officialPendingSync = _isOfficialChallenge
        ? ref.watch(
            officialChallengesProvider.select((s) => s.pendingSyncFor(widget.challenge.id)),
          )
        : ChallengePendingSyncStatus.none;

    if (_isOfficialChallenge && officialProgress == null) {
      // Loading, failed or account-switched: never show unconfirmed progress.
      _completedDays = 0;
      _todayVerified = false;
      _dayThumbnails.clear();
    }
    if (_isOfficialChallenge && officialProgress != null) {
      if (officialProgress.durationDays > 0) {
        _totalDays = officialProgress.durationDays;
      }
      _completedDays = officialProgress.completedDays;
      _todayVerified = officialProgress.currentDayProgress?.isCompleted ?? false;
      if (officialProgress.isCompleted &&
          _checkedRewardReceiptAccount != ref.read(walletAccountProvider) &&
          !_isShowingCompletionPopup) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybeShowChallengeCompletedPopup());
        });
      }
    }

    final isSyncing = _isSyncing ||
        health.isSyncingHealthHub ||
        officialPendingSync == ChallengePendingSyncStatus.syncing;

    final challengesState = ref.watch(discoverChallengesProvider);
    final storedChallenge = challengesState.allChallenges.firstWhere(
      (c) => c.id == widget.challenge.id,
      orElse: () => widget.challenge,
    );
    var currentChallenge = widget.challenge.copyWith(
      isJoined: storedChallenge.isJoined ||
          (officialOverview?.isJoined ?? false) ||
          widget.challenge.isJoined,
    );
    if (officialOverview != null) {
      currentChallenge = currentChallenge.applyOverview(officialOverview);
    } else if (storedChallenge.overview != null) {
      currentChallenge = currentChallenge.applyOverview(storedChallenge.overview!);
    }

    final unifiedScaffold = _buildMealChallengeScaffold(
      currentChallenge,
      officialRewards: officialRewards,
      officialPendingSync: officialPendingSync,
    );
    return PopScope(
      canPop: _acknowledgedRewardSilver == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _acknowledgedRewardSilver > 0) {
          Navigator.of(context).pop(_acknowledgedRewardSilver);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.white,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
        child: unifiedScaffold,
      ),
    );
  }

  void _showChallengeInstructionsSheet(DiscoverChallenge currentChallenge) {
    final adminInstructions = (_officialProgress?.instructions ??
            _officialOverview?.instructions ??
            currentChallenge.instructions ??
            '')
        .trim();
    final bodyText = adminInstructions.isNotEmpty
        ? adminInstructions
        : (currentChallenge.description.trim().isNotEmpty
            ? currentChallenge.description.trim()
            : 'No additional instructions provided for this challenge.');

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
                  children: [
                    Expanded(
                      child: Text(
                        'Instructions',
                        style: GoogleFonts.dmSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Color(0xFF64748B),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  bodyText,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    height: 1.5,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Unified Challenge Hub Scaffold matching Figma designs
  Widget _buildMealChallengeScaffold(
    DiscoverChallenge currentChallenge, {
    OfficialChallengeRewards? officialRewards,
    ChallengePendingSyncStatus officialPendingSync =
        ChallengePendingSyncStatus.none,
  }) {
    final String titleText = currentChallenge.title.isNotEmpty
        ? currentChallenge.title
        : "Challenge";
    final String subtitleText = currentChallenge.description.isNotEmpty
        ? currentChallenge.description
        : "";
    final String? rewardHighlightText = _isOfficialChallenge
        ? (officialPendingSync == ChallengePendingSyncStatus.syncing
            ? "Checking challenge progress..."
            : officialRewards?.summaryLine)
        : (officialRewards?.summaryLine ??
            ((currentChallenge.progressPromptText != null &&
                    currentChallenge.progressPromptText!.trim().isNotEmpty)
                ? currentChallenge.progressPromptText!.trim()
                : currentChallenge.points > 0
                    ? "Earn ${formatUcgeReward(totalSilver: currentChallenge.points, xp: 0)}"
                    : (currentChallenge.isRewardEnabled == true
                        ? "Complete daily activities to earn rewards"
                        : null)));

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: const Key('meal_back_button'),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 19,
            color: Color(0xFF1E293B),
          ),
          onPressed: () => Navigator.of(context).pop(
            _acknowledgedRewardSilver > 0 ? _acknowledgedRewardSilver : null,
          ),
        ),
        actions: [
          IconButton(
            key: const Key('challenge_instructions_info_button'),
            tooltip: 'Challenge Instructions',
            icon: const Icon(
              Icons.info_outline_rounded,
              size: 21,
              color: Color(0xFF475569),
            ),
            onPressed: () => _showChallengeInstructionsSheet(currentChallenge),
          ),
          IconButton(
            tooltip: 'Challenge support',
            icon: const Icon(
              Icons.help_outline_rounded,
              size: 21,
              color: Color(0xFF475569),
            ),
            onPressed: () {
              if (_isStepChallenge) {
                CustomerSupportNavigator.openFromStepTracking(
                  context,
                  ref,
                  challengeId: currentChallenge.id,
                  title: currentChallenge.title,
                );
              } else {
                CustomerSupportNavigator.openFromChallenge(
                  context,
                  ref,
                  challengeId: currentChallenge.id,
                  title: currentChallenge.title,
                );
              }
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
          children: [
            // Title & Subtitle (Screen 1)
            Text(
              titleText,
              style: GoogleFonts.dmSans(
                color: const Color(0xFF333333),
                fontSize: 25,
                fontWeight: FontWeight.w700,
                height: 1.4,
                letterSpacing: 0,
              ),
            ),
            if (subtitleText.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitleText,
                style: GoogleFonts.dmSans(
                  color: const Color(0xFF5D5D5D),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                  letterSpacing: 0,
                ),
              ),
            ],
            if (rewardHighlightText != null && rewardHighlightText.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text(
                rewardHighlightText,
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                  letterSpacing: 0.18,
                  color: const Color(0xFF0D6636),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Center(
              child: SizedBox(
                height: 180,
                child: _buildCustomHeaderIllustration(currentChallenge),
              ),
            ),
            const SizedBox(height: 16),

            // "20 Joined" Row (Tapping opens Screen 2 drawer)
            GestureDetector(
              onTap: () => _showMealCircleDrawer(currentChallenge),
              child: Row(
                children: [
                  SizedBox(
                    width: 52,
                    height: 24,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: const Color(0xFFD1D5DB),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 14,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: const Color(0xFF9CA3AF),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 28,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: const Color(0xFF6B7280),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    currentChallenge.displayJoinedCount,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF343434),
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      height: 1.4,
                      letterSpacing: 0,
                    ),
                  ),
                  if (currentChallenge.isJoined || _isOfficialClosedForUser(currentChallenge)) ...[
                    const SizedBox(width: 10),
                    _buildEnrollmentStatusPill(currentChallenge),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // "Snap your progress" card
            _buildCustomSnapProgressCard(currentChallenge),
            if (!currentChallenge.isJoined && !_isOfficialClosedForUser(currentChallenge)) ...[
              const SizedBox(height: 24),

              // Concentric Glowing Green "Hold" Button at bottom (hidden once joined)
              _buildMealHoldButton(currentChallenge),
            ],
          ],
        ),
      ),
    );
  }

  /// Concentric Glowing Green "Hold" Button at bottom (Screen 1)
  Widget _buildMealHoldButton(DiscoverChallenge currentChallenge) {
    return Center(
      child: GestureDetector(
        onLongPressStart: (_) => _handleHoldStart(currentChallenge),
        onLongPressEnd: (_) => _handleHoldEnd(),
        onTap: () => _handleHoldTap(currentChallenge),
        child: AnimatedScale(
          scale: _isHoldingMealButton ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: const Color(0xFF55EB9B).withOpacity(0.35),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF55EB9B).withOpacity(0.65),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: const BoxDecoration(
                      color: Color(0xFF55EB9B),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        "Hold",
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0C1115),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEnrollmentStatusPill(DiscoverChallenge currentChallenge) {
    final status = _effectiveEnrollmentStatus(currentChallenge);
    final isJoinedActive = currentChallenge.isJoined || status == 'ACTIVE';
    late final String label;
    late final Color bgColor;
    late final Color textColor;

    if (isJoinedActive) {
      label = 'Joined';
      bgColor = const Color(0xFFE8FDF0);
      textColor = const Color(0xFF14AE5C);
    } else if (status == 'COMPLETED') {
      label = 'Completed';
      bgColor = const Color(0xFFEFF6FF);
      textColor = const Color(0xFF1D4ED8);
    } else {
      label = 'Ended';
      bgColor = const Color(0xFFF1F5F9);
      textColor = const Color(0xFF64748B);
    }

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: GoogleFonts.dmSans(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
    );

    if (!isJoinedActive) return pill;

    return GestureDetector(
      onTap: () => _confirmLeaveChallenge(currentChallenge),
      child: pill,
    );
  }

  Future<void> _confirmLeaveChallenge(DiscoverChallenge currentChallenge) async {
    final shouldLeave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave Challenge?'),
        content: Text(
          'Do you want to leave "${currentChallenge.title}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Leave',
              style: TextStyle(color: Color(0xFFDC2626)),
            ),
          ),
        ],
      ),
    );

    if (shouldLeave != true || !mounted) return;
    await ref
        .read(officialChallengesProvider.notifier)
        .quitChallenge(currentChallenge.id);
    if (!mounted) return;
    setState(() {
      _todayVerified = false;
      _completedDays = 0;
    });
  }

  void _handleHoldStart(DiscoverChallenge currentChallenge) {
    if (_isJoining || currentChallenge.isJoined || _isOfficialClosedForUser(currentChallenge)) {
      return;
    }
    setState(() => _isHoldingMealButton = true);
    HapticFeedback.selectionClick();
    _mealHoldTimer?.cancel();
    _mealHoldTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) {
        _onHoldCommitmentTriggered(currentChallenge);
      }
    });
  }

  void _handleHoldEnd() {
    setState(() => _isHoldingMealButton = false);
    _mealHoldTimer?.cancel();
  }

  void _handleHoldTap(DiscoverChallenge currentChallenge) {
    if (_isJoining) return;
    if (!currentChallenge.isJoined) {
      if (_isOfficialClosedForUser(currentChallenge)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'You have already completed or aborted this challenge',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.grey500,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }
      _onHoldCommitmentTriggered(currentChallenge);
    } else {
      final currentDay = (_completedDays + 1).clamp(1, _totalDays > 0 ? _totalDays : 1);
      _openDayCheckIn(
        currentDay,
        currentChallenge,
        isDone: _todayVerified,
        isCurrent: !_todayVerified,
      );
    }
  }

  void _onHoldCommitmentTriggered(DiscoverChallenge currentChallenge) {
    HapticFeedback.mediumImpact();
    setState(() => _isHoldingMealButton = false);
    _openSealedFlow(currentChallenge);
  }

  /// Screen 2: "30-days Klik meal challenge" Drawer
  void _showMealCircleDrawer(DiscoverChallenge currentChallenge) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final maxHeight = MediaQuery.of(ctx).size.height * 0.78;
        return Container(
          constraints: BoxConstraints(minHeight: maxHeight * 0.65, maxHeight: maxHeight),
          decoration: const BoxDecoration(
            color: Color(0xFF14AE5C),
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 48,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.5),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.topRight,
                    child: GestureDetector(
                      onTap: () => Navigator.of(ctx).pop(),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.2),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    currentChallenge.title.isNotEmpty
                        ? currentChallenge.title
                        : "30-days Klik meal challenge",
                    style: GoogleFonts.dmSans(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  if (currentChallenge.description.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      currentChallenge.description,
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        height: 1.35,
                        color: Colors.white.withOpacity(0.9),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.people_alt_rounded,
                              color: Colors.white, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            "People in your circle",
                            style: GoogleFonts.dmSans(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        currentChallenge.displayJoinedCount,
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFFFFF7A8),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      "No circle activity yet. Invite friends or log your meals to start building your circle leaderboard.",
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF475569),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Hold-to-join flow:
  /// 1. CongratulationCommitmentScreen (pulsing concentric green waves)
  /// 2. OS Health permissions + join challenge API
  /// 3. _SealedFullScreenPage ("Sealed !") -> returns to ChallengeHubPage & syncs
  Future<void> _openSealedFlow(DiscoverChallenge currentChallenge) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (commitCtx) => _CommitmentSuccessPage(
          autoCloseAfter: const Duration(seconds: 2),
          onClose: () async {
            // Directly trigger native OS permissions for biometric challenges
            if ((_isOfficialChallenge
                    ? ChallengeTaskConfig.isStepChallenge(currentChallenge)
                    : !_isMealChallenge && !_isRunningChallenge) &&
                !kIsWeb &&
                (Platform.isAndroid || Platform.isIOS)) {
              try {
                final health = HealthSyncService.instance;
                final stepChallenge = ChallengeTaskConfig.isStepChallenge(currentChallenge);
                if (!stepChallenge || !await health.hasStepPermission()) {
                  await health.requestPermissions(stepsOnly: stepChallenge);
                }
              } catch (e) {
                debugPrint('[ChallengeHubPage] OS Health permission request error: $e');
              }
            }

            if (!mounted) return;

            bool joined = currentChallenge.isJoined;
            if (!joined) {
              joined = await _joinChallenge(
                currentChallenge,
                showSuccessSnackBar: false,
              );
            }

            if (commitCtx.mounted) {
              if (joined) {
                Navigator.of(commitCtx).pushReplacement(
                  MaterialPageRoute(
                    builder: (sealedCtx) => _SealedFullScreenPage(
                      onComplete: () {
                        if (sealedCtx.mounted && Navigator.of(sealedCtx).canPop()) {
                          Navigator.of(sealedCtx).pop();
                        }
                        if (mounted) {
                          if (_isMealChallenge) {
                            _syncMealChallengeFromRealLife(userTriggered: true);
                          } else if (_isOfficialChallenge
                              ? ChallengeTaskConfig.isStepChallenge(currentChallenge)
                              : !_isRunningChallenge) {
                            _syncFromHealthApp(userTriggered: false);
                          }
                          unawaited(_maybeShowWidgetSetupPopup(currentChallenge));
                        }
                      },
                    ),
                  ),
                );
              } else {
                Navigator.of(commitCtx).pop();
              }
            }
          },
        ),
      ),
    );
  }

  Future<void> _maybeShowWidgetSetupPopup(DiscoverChallenge challenge) async {
    final accountId = DioClient.instance.activeAccountId ?? 'guest';
    final alreadyPrompted =
        await WidgetSetupPromptStore.hasPrompted(accountId, challenge.id);
    if (alreadyPrompted || !mounted) return;
    await WidgetSetupPromptStore.markPrompted(accountId, challenge.id);
    if (!mounted) return;
    await AddChallengeWidgetPopup.show(
      context,
      challenge: challenge,
      currentDay: _officialProgress?.currentDay ?? 1,
    );
  }

  /// Header illustration helper for Custom Challenges
  Widget _buildCustomHeaderIllustration(DiscoverChallenge currentChallenge) {
    if (_isStairChallenge) {
      return SvgPicture.asset(
        'assets/images/stairs_challenge.svg',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox(width: 120, height: 120),
      );
    } else if (_isRunningChallenge) {
      return SvgPicture.asset(
        'assets/images/run1.svg',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox(width: 120, height: 120),
      );
    } else if (currentChallenge.imageUrl != null &&
        currentChallenge.imageUrl!.isNotEmpty) {
      final imageUrl = currentChallenge.imageUrl!;
      if (currentChallenge.isSvg || DiscoverChallenge.isSvgUrl(imageUrl)) {
        return SvgPicture.network(
          imageUrl,
          height: 180,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          errorBuilder: (_, __, ___) => SvgPicture.asset(
            'assets/images/profile_challenges_start.svg',
            fit: BoxFit.contain,
          ),
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: CachedNetworkImage(
          imageUrl: imageUrl,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => SvgPicture.asset(
            'assets/images/profile_challenges_start.svg',
            fit: BoxFit.contain,
          ),
        ),
      );
    } else {
      if (currentChallenge.assetPath != null && currentChallenge.assetPath!.isNotEmpty) {
        if (currentChallenge.isSvg) {
          return SvgPicture.asset(
            currentChallenge.assetPath!,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox(width: 120, height: 120),
          );
        } else {
          return Image.asset(
            currentChallenge.assetPath!,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox(width: 120, height: 120),
          );
        }
      }
      return SvgPicture.asset(
        'assets/images/profile_challenges_start.svg',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox(width: 120, height: 120),
      );
    }
  }

  /// Second Card: "Snap your progress" with progression rows matching Image 1
  Widget _buildCustomSnapProgressCard(DiscoverChallenge currentChallenge) {
    final List<List<int>> rows = [];
    final allDays = List.generate(_totalDays, (index) => index + 1);
    for (var i = 0; i < allDays.length; i += 5) {
      rows.add(allDays.sublist(
          i, (i + 5 > allDays.length) ? allDays.length : i + 5));
    }
    final currentDayNum = (_officialProgress?.currentDay ?? (_completedDays + 1))
        .clamp(1, _totalDays > 0 ? _totalDays : 1);
    final currentRowIndex =
        ((currentDayNum - 1) ~/ 5).clamp(0, rows.isNotEmpty ? rows.length - 1 : 0);
    final displayedRows = _journeyExpanded
        ? rows
        : (rows.isNotEmpty ? [rows[currentRowIndex]] : <List<int>>[]);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F8FA),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  (_officialProgress?.progressPromptText ??
                          currentChallenge.progressPromptText ??
                          '')
                      .trim()
                      .isNotEmpty
                      ? (_officialProgress?.progressPromptText ??
                              currentChallenge.progressPromptText)!
                          .trim()
                      : "Your Progress",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF262A34),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.calendar_today_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          currentChallenge.duration.isNotEmpty
                              ? currentChallenge.duration.toLowerCase()
                              : (_totalDays == 1 ? "1 day" : "$_totalDays days"),
                          style: GoogleFonts.dmSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_totalDays > 5) ...[
                    const SizedBox(width: 6),
                    GestureDetector(
                      key: const Key('journey_dropdown_arrow'),
                      onTap: () =>
                          setState(() => _journeyExpanded = !_journeyExpanded),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: AnimatedRotation(
                          turns: _journeyExpanded ? 0.5 : 0.0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 22,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: Color(0xFFE9ECEF), height: 1, thickness: 1),
          const SizedBox(height: 16),

          // Progression rows (1 row of 5 if collapsed, all rows if expanded)
          for (int r = 0; r < displayedRows.length; r++) ...[
            if (r > 0) const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...displayedRows[r].map((dayNum) => Expanded(
                      child: _buildCustomDayCell(dayNum, currentChallenge),
                    )),
                ...List.generate(
                  5 - displayedRows[r].length,
                  (_) => const Expanded(child: SizedBox.shrink()),
                ),
              ],
            ),
          ],
          if (_officialProgress?.currentDayProgress?.activities.isNotEmpty ?? false) ...[
            const SizedBox(height: 14),
            const Divider(color: Color(0xFFE9ECEF), height: 1, thickness: 1),
            const SizedBox(height: 10),
            for (final activity in _officialProgress!.currentDayProgress!.activities)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(
                      activity.isCompleted
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 16,
                      color: activity.isCompleted
                          ? const Color(0xFF14AE5C)
                          : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        activity.resolvedLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      activity.formattedProgress,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      activity.isRequired ? 'Required' : 'Optional',
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: activity.isRequired
                            ? const Color(0xFF14AE5C)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// Day progression cell for Custom challenges
  Widget _buildCustomDayCell(int dayNum, DiscoverChallenge currentChallenge) {
    final officialDay = _officialProgress?.days.where((day) => day.day == dayNum).firstOrNull;
    final isCurrentDay = dayNum == (_officialProgress?.currentDay ?? _completedDays + 1);

    final coordinator = ref.watch(challengesCoordinatorProvider);
    final enrollment = coordinator.getEnrollment(currentChallenge.id);
    final record = enrollment?.dailyRecords
        .where((d) => d.dayNumber == dayNum)
        .firstOrNull;
    final trackStepPhotos = officialDay?.stepActivity != null;
    final photos = trackStepPhotos ? ref.watch(stepPhotosProvider(currentChallenge.id)) : const <int, String>{};
    final String? thumbUrl =
        photos[dayNum] ?? officialDay?.publishedThumbnailUrl ?? _dayThumbnails[dayNum] ?? record?.publishedThumbnailUrl;
    final bool hasPost = thumbUrl != null && thumbUrl.isNotEmpty;

    final isDone = officialDay?.isCompleted ?? (dayNum <= _completedDays);
    final isCurrent = isCurrentDay && !isDone;
    Widget illustration;
    Widget statusLabel;

    if (isDone || (trackStepPhotos && hasPost)) {
      if (hasPost) {
        final photoUrl = thumbUrl;
        illustration = SizedBox(
          width: 38,
          height: 65,
          child: Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                bottom: 2,
                child: Container(
                  width: 32,
                  height: 28,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: const Color(0xFFD4DCE8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: photoUrl.startsWith('http')
                        ? Image.network(
                            photoUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              color: const Color(0xFFD4DCE8),
                              child: const Icon(Icons.image,
                                  size: 14, color: Colors.white70),
                            ),
                          )
                        : Image.file(
                            File(photoUrl),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              color: const Color(0xFFD4DCE8),
                              child: const Icon(Icons.image,
                                  size: 14, color: Colors.white70),
                            ),
                          ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                child: SvgPicture.string(kChallengeCompletedCharacterSvg,
                    width: 32, height: 63),
              ),
            ],
          ),
        );
      } else {
        illustration = SizedBox(
          width: 38,
          height: 65,
          child: SvgPicture.asset(
            'assets/images/Challenge_done_icon.svg',
            width: 32,
            height: 63,
          ),
        );
      }
      statusLabel = isDone ? const Icon(
        Icons.verified,
        size: 14,
        color: Color(0xFF14AE5C),
      ) : Text('Day $dayNum');
    } else if (isCurrent) {
      illustration = SizedBox(
        width: 44,
        height: 65,
        child: SvgPicture.asset(
          'assets/images/currentDay_challenge_icon.svg',
          width: 44,
          height: 59,
        ),
      );
      final showMealSubProgress =
          _isMealChallenge && _todayLoggedMealsCount > 0 && _todayLoggedMealsCount < 3;
      statusLabel = Text(
        showMealSubProgress ? 'Day $dayNum ($_todayLoggedMealsCount/3)' : 'Day $dayNum',
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.dmSans(
          fontSize: showMealSubProgress ? 10.5 : 12,
          fontWeight: FontWeight.w700,
          color: showMealSubProgress ? const Color(0xFF14AE5C) : const Color(0xFF1E293B),
        ),
      );
    } else {
      illustration = SizedBox(
        width: 44,
        height: 65,
        child: SvgPicture.asset(
          'assets/images/challenge_missed.svg',
          width: 44,
          height: 67,
        ),
      );
      statusLabel = Text(
        'Day $dayNum',
        style: GoogleFonts.dmSans(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: const Color(0xFFBEBEBE),
        ),
      );
    }

    return InkWell(
      key: Key('stair_challenge_day_$dayNum'),
      onTap: () => _openDayCheckIn(
        dayNum,
        currentChallenge,
        isDone: isDone,
        isCurrent: isCurrent,
      ),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            illustration,
            const SizedBox(height: 8),
            statusLabel,
          ],
        ),
      ),
    );
  }
}

/// Screen 3: "Sealed !" Fullscreen Page matching Figma Image 3
class _SealedFullScreenPage extends StatefulWidget {
  final VoidCallback onComplete;

  const _SealedFullScreenPage({required this.onComplete});

  @override
  State<_SealedFullScreenPage> createState() => _SealedFullScreenPageState();
}

class _SealedFullScreenPageState extends State<_SealedFullScreenPage> {
  Timer? _autoTransitionTimer;
  bool _completed = false;

  void _triggerComplete() {
    if (_completed || !mounted) return;
    _completed = true;
    _autoTransitionTimer?.cancel();
    widget.onComplete();
  }

  @override
  void initState() {
    super.initState();
    // Auto-proceeds to OS permissions after celebration moment
    _autoTransitionTimer = Timer(const Duration(milliseconds: 1400), () {
      _triggerComplete();
    });
  }

  @override
  void dispose() {
    _autoTransitionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBFBFB),
      body: SafeArea(
        child: InkWell(
          onTap: _triggerComplete,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Stack(
            children: [
              // Top-right subtle circular '+' button matching Image 3
              Positioned(
                top: 12,
                right: 18,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border:
                        Border.all(color: const Color(0xFFE5E7EB), width: 1.5),
                  ),
                  child:
                      const Icon(Icons.add, size: 18, color: Color(0xFFD1D5DB)),
                ),
              ),

              // Centered Celebratory Mascot and "Sealed !"
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SvgPicture.asset(
                      'assets/images/sealed.svg',
                      height: 260,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      "Sealed !",
                      style: GoogleFonts.dmSans(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF222222),
                        letterSpacing: -0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Screen 5: "Congratulation For Commitment" Fullscreen Page
/// Uses exact Figma hex palette (#57EF66, #7CEB87, #9AEEA2, #AFEFB5),
/// responsive proportional scaling based on the 393x852 Figma frame,
/// staggered concentric wave animations, and DM Sans typography.
/// Full implementation is in [CongratulationCommitmentScreen].
typedef _CommitmentSuccessPage = CongratulationCommitmentScreen;
