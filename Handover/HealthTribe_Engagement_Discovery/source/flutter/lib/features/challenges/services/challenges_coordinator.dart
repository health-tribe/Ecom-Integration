import 'dart:async';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';

/// Central coordinator for all challenge operations across Health Tribe.
/// Serves as the single source of truth for enrollment, daily progress,
/// proof verification, and reward transactions.
class ChallengesCoordinator extends ChangeNotifier {
  static ChallengesCoordinator? _instance;
  static ChallengesCoordinator? get current => _instance;

  final ChallengesRepository _repository;

  ChallengesCoordinator({
    ChallengesRepository? repository,
    bool initialAuthenticated = true,
    String? initialAccountId = 'current_user',
  })  : _repository = repository ?? LocalChallengesRepository(initialAccountId: initialAccountId),
        _isAuthenticated = initialAuthenticated,
        _currentAccountId = initialAuthenticated ? initialAccountId : null {
    _instance = this;
    _initFuture = Future.microtask(() {
      if (_authStateExplicitlySet) return Future<void>.value();
      if (!_isAuthenticated || _currentAccountId == null || _currentAccountId!.isEmpty) {
        return Future<void>.value();
      }
      return _loadState();
    });
  }

  bool _authStateExplicitlySet = false;

  late final Future<void> _initFuture;
  Future<void> ensureInitialized() => _initFuture;

  String? _currentAccountId;
  bool _isAuthenticated;
  int _sessionEpoch = 0;
  Completer<void>? _queueCompleter;

  String? get currentAccountId => _currentAccountId;
  bool get isAuthenticated => _isAuthenticated;
  int get sessionEpoch => _sessionEpoch;

  bool _isSameSession(int epoch, String? accountId) {
    return _isAuthenticated &&
        _sessionEpoch == epoch &&
        _currentAccountId != null &&
        _currentAccountId == accountId;
  }

  List<UnifiedChallenge> _catalog = [];
  Map<String, ChallengeEnrollment> _enrollments = {};
  final Set<String> _awardedTransactionKeys = {};
  bool _isLoading = false;

  List<UnifiedChallenge> get catalog => List.unmodifiable(_catalog);
  Map<String, ChallengeEnrollment> get enrollments => Map.unmodifiable(_enrollments);
  Set<String> get awardedTransactionKeys => Set.unmodifiable(_awardedTransactionKeys);
  bool get isLoading => _isLoading;

  /// Returns the primary active enrollment (e.g. for MyBoard and Profile tabs).
  ChallengeEnrollment? get primaryActiveEnrollment {
    final active = _enrollments.values.where((e) => e.isActive).toList();
    if (active.isEmpty) return null;
    return active.first;
  }

  Future<T> _enqueueCoordinator<T>(Future<T> Function() action) async {
    final previous = _queueCompleter?.future;
    final completer = Completer<void>();
    _queueCompleter = completer;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }
    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  Future<void> setAuthState({
    required bool isAuthenticated,
    String? accountId,
  }) {
    _authStateExplicitlySet = true;
    final normalizedAccountId =
        (isAuthenticated && accountId != null && accountId.trim().isNotEmpty)
            ? accountId.trim()
            : null;
    final epoch = ++_sessionEpoch;
    _isAuthenticated = normalizedAccountId != null;
    _currentAccountId = normalizedAccountId;
    if (normalizedAccountId == null) {
      _enrollments.clear();
      _awardedTransactionKeys.clear();
      ChallengeMockService.hasAcceptedMockChallenge = false;
      ChallengeMockService.currentMockChallenge = null;
      notifyListeners();
    }

    return _enqueueCoordinator(() async {
      if (epoch != _sessionEpoch) return;

      if (normalizedAccountId == null) {
        await _repository.setAccount(null);
        if (epoch != _sessionEpoch) return;
        notifyListeners();
        return;
      }

      _enrollments.clear();
      _awardedTransactionKeys.clear();
      _isLoading = true;
      notifyListeners();

      try {
        await _repository.setAccount(normalizedAccountId);
        if (!_isSameSession(epoch, normalizedAccountId)) return;
        final catalog = await _repository.getCatalog();
        if (!_isSameSession(epoch, normalizedAccountId)) return;
        final list = await _repository.getEnrollments();
        if (!_isSameSession(epoch, normalizedAccountId)) return;
        _catalog = catalog;
        _enrollments = {for (final e in list) e.challengeId: e};
        await reconcileStartupCompletions(normalizedAccountId);
        if (!_isSameSession(epoch, normalizedAccountId)) return;
        await evaluateMissedDays();
        if (!_isSameSession(epoch, normalizedAccountId)) return;
        _syncToLegacyMockService();
      } finally {
        if (epoch == _sessionEpoch) {
          _isLoading = false;
          notifyListeners();
        }
      }
    });
  }

  Future<void> _loadState() async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isAuthenticated || accountId == null || accountId.isEmpty) {
      return;
    }

    _isLoading = true;
    notifyListeners();

    try {
      final catalog = await _repository.getCatalog();
      if (!_isSameSession(epoch, accountId)) return;
      final list = await _repository.getEnrollments();
      if (!_isSameSession(epoch, accountId)) return;
      _catalog = catalog;
      _enrollments = {for (final e in list) e.challengeId: e};
      await reconcileStartupCompletions(accountId);
      if (!_isSameSession(epoch, accountId)) return;
      await evaluateMissedDays();
      if (!_isSameSession(epoch, accountId)) return;
      _syncToLegacyMockService();
    } finally {
      if (epoch == _sessionEpoch) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  bool isEnrolled(String challengeId) {
    final e = _enrollments[challengeId];
    return e != null && e.isActive;
  }

  ChallengeEnrollment? getEnrollment(String challengeId) {
    return _enrollments[challengeId];
  }

  /// Enroll in a challenge. Idempotent: returns existing enrollment if already active.
  Future<ChallengeEnrollment?> enrollInChallenge({
    required String challengeId,
    ChallengeParticipationMode mode = ChallengeParticipationMode.solo,
    List<String> invitedBuddyNames = const [],
    BuildContext? context,
    UnifiedChallenge? fallbackChallenge,
    bool awardJoinReward = true,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return null;

    final existing = _enrollments[challengeId];
    if (existing != null && existing.isActive) {
      return existing;
    }

    final challenge = await _repository.getChallengeById(challengeId) ??
        fallbackChallenge;
    if (!_isSameSession(epoch, accountId) || challenge == null) return null;

    final startDate = DateTime.now();
    final days = <DailyProgressRecord>[];

    for (int day = 1; day <= challenge.totalDays; day++) {
      final date = startDate.add(Duration(days: day - 1));
      days.add(DailyProgressRecord(
        dayNumber: day,
        date: date,
        status: day == 1 ? ChallengeDayStatus.inProgress : ChallengeDayStatus.upcoming,
        targetSteps: challenge.dailyTargetSteps,
      ));
    }

    final enrollment = ChallengeEnrollment(
      id: 'enrollment_${challenge.id}_${DateTime.now().millisecondsSinceEpoch}',
      challengeId: challenge.id,
      challenge: challenge,
      startDate: startDate,
      endDate: startDate.add(Duration(days: challenge.totalDays)),
      mode: mode,
      status: ChallengeEnrollmentStatus.active,
      dailyRecords: days,
      invitedBuddyNames: invitedBuddyNames,
      currentStreak: 0,
      completedDaysCount: 0,
      progressRatio: 0.0,
    );

    await _repository.saveEnrollment(enrollment);
    if (!_isSameSession(epoch, accountId)) return null;
    _enrollments[challenge.id] = enrollment;

    // Synchronize to legacy ChallengeMockService for backward compatibility
    _syncToLegacyMockService();

    notifyListeners();

    // Trigger join reward points safely (enforcing idempotency key and ledger audit)
    if (awardJoinReward && _isSameSession(epoch, accountId)) {
      await awardTribePointsLedger(
        challengeId: challenge.id,
        eventType: 'enrollment',
        points: 50,
        context: context,
      );
    }

    return enrollment;
  }

  /// Marks an active enrollment as completed without deleting its history.
  Future<void> completeChallenge(String challengeId) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null) return;

    final updated = enrollment.copyWith(
      status: ChallengeEnrollmentStatus.completed,
      progressRatio: enrollment.progressRatio > 0 ? enrollment.progressRatio : 1.0,
    );
    await _repository.saveEnrollment(updated);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments[challengeId] = updated;
    _syncToLegacyMockService();
    notifyListeners();
  }

  /// Leave an enrolled challenge.
  Future<void> leaveChallenge(String challengeId) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    await _repository.removeEnrollment(challengeId);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments.remove(challengeId);
    _syncToLegacyMockService();
    notifyListeners();
  }

  /// Record daily progress steps and update streaks.
  Future<void> recordDailySteps({
    required String challengeId,
    required int steps,
    BuildContext? context,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null || !enrollment.isActive) return;

    final updatedRecords = List<DailyProgressRecord>.from(enrollment.dailyRecords);
    final inProgressIndex = updatedRecords.indexWhere(
      (d) => d.status == ChallengeDayStatus.inProgress,
    );

    if (inProgressIndex == -1) return;

    final currentRecord = updatedRecords[inProgressIndex];
    final isGoalMet = steps >= currentRecord.targetSteps;

    updatedRecords[inProgressIndex] = currentRecord.copyWith(
      measuredSteps: steps,
      status: isGoalMet ? ChallengeDayStatus.completed : ChallengeDayStatus.inProgress,
      note: isGoalMet ? 'Daily goal completed!' : 'Today in progress',
    );

    int completedCount = 0;
    int streak = 0;

    for (final record in updatedRecords) {
      if (record.status == ChallengeDayStatus.completed) {
        completedCount++;
        streak++;
      } else if (record.status == ChallengeDayStatus.missed) {
        streak = 0;
      }
    }

    final newProgressRatio =
        (completedCount / enrollment.challenge.totalDays).clamp(0.0, 1.0);
    final isAllCompleted = completedCount >= enrollment.challenge.totalDays;

    final updatedEnrollment = enrollment.copyWith(
      dailyRecords: updatedRecords,
      completedDaysCount: completedCount,
      currentStreak: streak,
      progressRatio: newProgressRatio,
      status: isAllCompleted
          ? ChallengeEnrollmentStatus.completed
          : ChallengeEnrollmentStatus.active,
    );

    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments[challengeId] = updatedEnrollment;
    _syncToLegacyMockService();
    notifyListeners();

    // If milestone reached (100%), award victory bonus idempotently via ledger
    if (isAllCompleted && !enrollment.hasClaimedReward && _isSameSession(epoch, accountId)) {
      await awardTribePointsLedger(
        challengeId: challengeId,
        eventType: 'challenge_completion',
        points: enrollment.challenge.points,
        context: context,
      );
    }
  }

  bool _isMealChallengeEnrollment(String challengeId, ChallengeEnrollment? enrollment) {
    if (challengeId == 'challenge_snap_meal' || challengeId == 'challenge_klik_meal_1') {
      return true;
    }
    if (enrollment == null) {
      return ChallengeTaskConfig.isMealText(challengeId);
    }
    final c = enrollment.challenge;
    return ChallengeTaskConfig.isMealText(
      challengeId,
      title: c.title,
      category: c.category,
      tags: c.tags,
    );
  }

  /// Records a confirmed meal save for a KLIK / meal challenge.
  /// Enforces:
  /// - Strict account guard (originatingAccountId must match active currentAccountId and authenticated)
  /// - Strict meal-challenge guard
  /// - Strict source ('ai_scan')
  /// - Normalized date (YYYY-MM-DD) matching an active day in the enrollment
  /// - Optional [requireDailyMealTriplet] mode requiring Breakfast, Lunch, and Dinner
  /// - Idempotent ledger (at most once per account, enrollment, and date)
  /// - Grand bonus only upon reaching 100% completion
  Future<bool> recordConfirmedMealSave({
    required String originatingAccountId,
    required String challengeId,
    required String enrollmentId,
    required DateTime mealDate,
    required String source,
    required String saveGroupId,
    required List<String> diaryEntryIds,
    NutritionMealType? mealType,
    bool requireDailyMealTriplet = false,
    BuildContext? context,
  }) {
    final capturedEpoch = _sessionEpoch;
    return _enqueueCoordinator(() async {
    if (!_isSameSession(capturedEpoch, originatingAccountId)) {
      debugPrint('[ChallengesCoordinator] In-flight save rejected: account/session mismatch ($originatingAccountId vs $_currentAccountId)');
      return false;
    }

    if (source != 'ai_scan') {
      debugPrint('[ChallengesCoordinator] Source ignored: $source is not ai_scan');
      return false;
    }

    final enrollment = _enrollments[challengeId];
    if (!_isMealChallengeEnrollment(challengeId, enrollment)) {
      debugPrint('[ChallengesCoordinator] Challenge ignored: $challengeId is not a meal challenge');
      return false;
    }

    if (enrollment == null || !enrollment.isActive || enrollment.id != enrollmentId) {
      debugPrint('[ChallengesCoordinator] No active enrollment or mismatch for $challengeId ($enrollmentId)');
      return false;
    }

    if (requireDailyMealTriplet) {
      try {
        final diary = await NutritionLocalStore.getDiary(mealDate);
        if (!_isSameSession(capturedEpoch, originatingAccountId)) {
          return false;
        }
        if (!ChallengeTaskConfig.areAllRequiredMealSlotsLogged(diary)) {
          debugPrint('[ChallengesCoordinator] Partial meal logged (${mealType?.apiValue ?? 'unknown'}); waiting for Breakfast, Lunch & Dinner');
          return false;
        }
      } catch (e) {
        debugPrint('[ChallengesCoordinator] Failed checking daily meal triplet: $e');
        return false;
      }
    }

    final mealDateStr = _formatDate(mealDate);
    final idempotencyKey = 'confirmed_meal_${originatingAccountId}_${enrollmentId}_$mealDateStr';

    if (_awardedTransactionKeys.contains(idempotencyKey)) {
      debugPrint('[ChallengesCoordinator] Meal already credited for date $mealDateStr');
      return false;
    }

    final updatedRecords = List<DailyProgressRecord>.from(enrollment.dailyRecords);
    final dayIndex = updatedRecords.indexWhere((d) {
      return _formatDate(d.date) == mealDateStr;
    });

    if (dayIndex == -1) {
      debugPrint('[ChallengesCoordinator] Meal date $mealDateStr is outside challenge enrollment range');
      return false;
    }

    final targetRecord = updatedRecords[dayIndex];
    if (targetRecord.status == ChallengeDayStatus.completed) {
      debugPrint('[ChallengesCoordinator] Day $dayIndex already completed');
      return false;
    }

    _awardedTransactionKeys.add(idempotencyKey);

    updatedRecords[dayIndex] = targetRecord.copyWith(
      status: ChallengeDayStatus.completed,
      note: 'Meal confirmed & saved via KLIK ($saveGroupId)',
    );

    int completedCount = 0;
    int streak = 0;
    for (final r in updatedRecords) {
      if (r.status == ChallengeDayStatus.completed) {
        completedCount++;
        streak++;
      } else if (r.status == ChallengeDayStatus.missed) {
        streak = 0;
      }
    }

    final newProgressRatio = (completedCount / enrollment.challenge.totalDays).clamp(0.0, 1.0);
    final isAllCompleted = completedCount >= enrollment.challenge.totalDays;

    final updatedEnrollment = enrollment.copyWith(
      dailyRecords: updatedRecords,
      completedDaysCount: completedCount,
      currentStreak: streak,
      progressRatio: newProgressRatio,
      status: isAllCompleted
          ? ChallengeEnrollmentStatus.completed
          : ChallengeEnrollmentStatus.active,
    );

    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(capturedEpoch, originatingAccountId)) return false;
    _enrollments[challengeId] = updatedEnrollment;
    _syncToLegacyMockService();
    notifyListeners();

    // Grand bonus award ONLY when entire challenge reaches 100%
    if (isAllCompleted &&
        !enrollment.hasClaimedReward &&
        _isSameSession(capturedEpoch, originatingAccountId)) {
      await awardTribePointsLedger(
        challengeId: challengeId,
        eventType: 'challenge_completion',
        points: enrollment.challenge.points,
        context: context,
      );
    }

    return true;
  });
  }

  /// Reconciles confirmed meal completions stored in SQLite across app restarts and midnight.
  /// Runs BEFORE evaluateMissedDays so past days verified in SQLite are credited rather than marked missed.
  Future<void> reconcileStartupCompletions(String accountId) async {
    final mealEnrollments = _enrollments.values
        .where((e) => e.isActive && _isMealChallengeEnrollment(e.challengeId, e))
        .toList();
    if (mealEnrollments.isEmpty) return;

    for (final enrollment in mealEnrollments) {
      List<Map<String, dynamic>> records;
      try {
        records = await NutritionLocalStore.getChallengeMealCompletions(
          accountId,
          challengeId: enrollment.challengeId,
          enrollmentId: enrollment.id,
        );
      } catch (_) {
        continue;
      }

      if (records.isEmpty) continue;

      final updatedRecords = List<DailyProgressRecord>.from(enrollment.dailyRecords);
      bool changed = false;

      for (final row in records) {
        final mealDateStr = row['meal_date']?.toString();
        final source = row['source']?.toString();
        final rowEnrollmentId = row['enrollment_id']?.toString();
        final saveGroupId = row['save_group_id']?.toString() ?? 'reconciled';
        if (mealDateStr == null || source != 'ai_scan') continue;
        if (rowEnrollmentId != null && rowEnrollmentId != enrollment.id) continue;

        final dayIndex = updatedRecords.indexWhere((d) => _formatDate(d.date) == mealDateStr);
        if (dayIndex != -1) {
          final current = updatedRecords[dayIndex];
          if (current.status != ChallengeDayStatus.completed) {
            final idempotencyKey = 'confirmed_meal_${accountId}_${enrollment.id}_$mealDateStr';
            _awardedTransactionKeys.add(idempotencyKey);
            updatedRecords[dayIndex] = current.copyWith(
              status: ChallengeDayStatus.completed,
              note: 'Meal confirmed & saved via KLIK ($saveGroupId)',
            );
            changed = true;
          }
        }
      }

      if (changed) {
        int completedCount = 0;
        int streak = 0;
        for (final r in updatedRecords) {
          if (r.status == ChallengeDayStatus.completed) {
            completedCount++;
            streak++;
          } else if (r.status == ChallengeDayStatus.missed) {
            streak = 0;
          }
        }

        final newProgressRatio = (completedCount / enrollment.challenge.totalDays).clamp(0.0, 1.0);
        final isAllCompleted = completedCount >= enrollment.challenge.totalDays;

        final updatedEnrollment = enrollment.copyWith(
          dailyRecords: updatedRecords,
          completedDaysCount: completedCount,
          currentStreak: streak,
          progressRatio: newProgressRatio,
          status: isAllCompleted
              ? ChallengeEnrollmentStatus.completed
              : ChallengeEnrollmentStatus.active,
        );

        await _repository.saveEnrollment(updatedEnrollment);
        _enrollments[enrollment.challengeId] = updatedEnrollment;
      }
    }
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  /// Link a published story to a completed day.
  Future<void> linkPublishedStory({
    required String challengeId,
    required int dayNumber,
    required String postId,
    required String thumbnailUrl,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null) return;

    final updatedRecords = enrollment.dailyRecords.map((r) {
      if (r.dayNumber == dayNumber) {
        return r.copyWith(
          publishedPostId: postId,
          publishedThumbnailUrl: thumbnailUrl,
        );
      }
      return r;
    }).toList();

    final updatedEnrollment = enrollment.copyWith(dailyRecords: updatedRecords);
    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments[challengeId] = updatedEnrollment;
    notifyListeners();
  }

  /// Remove a published story from a day (e.g., when deleted) and re-sync the widget.
  Future<void> unlinkPublishedStory({
    required String challengeId,
    required int dayNumber,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null) return;

    final updatedRecords = enrollment.dailyRecords.map((r) {
      if (r.dayNumber == dayNumber) {
        return DailyProgressRecord(
          dayNumber: r.dayNumber,
          date: r.date,
          status: r.status,
          measuredSteps: r.measuredSteps,
          targetSteps: r.targetSteps,
          note: r.note,
          publishedPostId: null,
          publishedThumbnailUrl: null,
        );
      }
      return r;
    }).toList();

    final updatedEnrollment = enrollment.copyWith(dailyRecords: updatedRecords);
    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments[challengeId] = updatedEnrollment;
    notifyListeners();
  }

  /// Evaluates past days against the challenge's strict missed-day policy.
  /// A day becomes eligible for missed evaluation once the user's local day has passed (after 23:59:59).
  /// Days with pending evidence or active synchronization are marked 'unverified' and NOT failed prematurely.
  Future<void> evaluateMissedDays({DateTime? referenceTime}) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final now = referenceTime ?? DateTime.now();
    final todayMidnight = DateTime(now.year, now.month, now.day);
    bool changed = false;

    for (final enrollment in _enrollments.values.where((e) => e.isActive).toList()) {
      if (!_isSameSession(epoch, accountId)) return;
      final updatedRecords = <DailyProgressRecord>[];
      bool streakBroken = false;
      int streak = 0;
      int completed = 0;

      for (final record in enrollment.dailyRecords) {
        final recordDateOnly = DateTime(record.date.year, record.date.month, record.date.day);
        final isPastDay = recordDateOnly.isBefore(todayMidnight);

        DailyProgressRecord evaluated = record;

        if (isPastDay) {
          if (record.status == ChallengeDayStatus.completed) {
            // Already completed
            completed++;
            if (!streakBroken) streak++;
          } else if (record.status == ChallengeDayStatus.unverified) {
            // Pending review or syncing health data: preserve unverified status without failing
            streakBroken = true;
          } else {
            // InProgress or Upcoming in a past day: target missed
            final isMet = (record.measuredSteps ?? 0) >= record.targetSteps;
            if (isMet) {
              evaluated = record.copyWith(
                status: ChallengeDayStatus.completed,
                note: 'Target met retroactively',
              );
              completed++;
              if (!streakBroken) streak++;
            } else {
              evaluated = record.copyWith(
                status: ChallengeDayStatus.missed,
                note: 'Daily target missed under strict policy',
              );
              streakBroken = true;
            }
          }
        } else if (recordDateOnly.isAtSameMomentAs(todayMidnight)) {
          // Today: keep active inProgress or completed
          if (record.status == ChallengeDayStatus.completed) {
            completed++;
            if (!streakBroken) streak++;
          }
        }

        updatedRecords.add(evaluated);
      }

      // Under strict policy, a missed day resets streak
      if (enrollment.challenge.strictMissedDayPolicy && streakBroken) {
        streak = 0;
      }

      final updatedEnrollment = enrollment.copyWith(
        dailyRecords: updatedRecords,
        currentStreak: streak,
        completedDaysCount: completed,
        progressRatio: (completed / enrollment.challenge.totalDays).clamp(0.0, 1.0),
      );

      await _repository.saveEnrollment(updatedEnrollment);
      if (!_isSameSession(epoch, accountId)) return;
      _enrollments[enrollment.challengeId] = updatedEnrollment;
      changed = true;
    }

    if (changed && _isSameSession(epoch, accountId)) {
      _syncToLegacyMockService();
      notifyListeners();
    }
  }

  /// Submit evidence for a specific challenge day with user validation and audit persistence.
  /// If initialStatus is pending, the day remains unverified until reviewed.
  /// If initialStatus is approved, marks day as completed.
  Future<ChallengeEvidence?> submitChallengeEvidence({
    required String challengeId,
    required int dayNumber,
    required String mediaUrl,
    String? caption,
    String userId = 'current_user',
    EvidenceReviewStatus initialStatus = EvidenceReviewStatus.pending,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return null;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null || !enrollment.isActive) return null;

    if (dayNumber < 1 || dayNumber > enrollment.challenge.totalDays) return null;

    final evidence = ChallengeEvidence(
      id: 'evidence_${challengeId}_day_${dayNumber}_${DateTime.now().millisecondsSinceEpoch}',
      challengeId: challengeId,
      enrollmentId: enrollment.id,
      userId: userId,
      dayNumber: dayNumber,
      mediaUrl: mediaUrl,
      caption: caption,
      reviewStatus: initialStatus,
      submittedAt: DateTime.now(),
      reviewedAt: initialStatus == EvidenceReviewStatus.approved ? DateTime.now() : null,
    );

    await _repository.saveEvidence(evidence);
    if (!_isSameSession(epoch, accountId)) return null;

    final updatedRecords = enrollment.dailyRecords.map((r) {
      if (r.dayNumber == dayNumber) {
        final isApproved = initialStatus == EvidenceReviewStatus.approved;
        return r.copyWith(
          status: isApproved ? ChallengeDayStatus.completed : ChallengeDayStatus.unverified,
          publishedThumbnailUrl: mediaUrl,
          note: isApproved
              ? 'Evidence approved and verified!'
              : 'Evidence submitted — review pending',
        );
      }
      return r;
    }).toList();

    int completedCount = updatedRecords.where((r) => r.status == ChallengeDayStatus.completed).length;
    final updatedEnrollment = enrollment.copyWith(
      dailyRecords: updatedRecords,
      completedDaysCount: completedCount,
      progressRatio: (completedCount / enrollment.challenge.totalDays).clamp(0.0, 1.0),
    );

    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(epoch, accountId)) return null;
    _enrollments[challengeId] = updatedEnrollment;
    notifyListeners();
    return evidence;
  }

  /// Approve or reject previously submitted evidence under formal review rules.
  /// Supports rejection reasons and idempotent point awards.
  Future<void> reviewEvidence({
    required String challengeId,
    required int dayNumber,
    required bool approved,
    String? rejectionReason,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    final enrollment = _enrollments[challengeId];
    if (enrollment == null) return;

    final existingEvidence = await _repository.getEvidenceForChallenge(challengeId);
    if (!_isSameSession(epoch, accountId)) return;
    final targetEvidence = existingEvidence.where((e) => e.dayNumber == dayNumber).firstOrNull;
    if (targetEvidence != null) {
      final updatedEvidence = targetEvidence.copyWith(
        reviewStatus: approved ? EvidenceReviewStatus.approved : EvidenceReviewStatus.rejected,
        rejectionReason: rejectionReason,
        reviewedAt: DateTime.now(),
      );
      await _repository.saveEvidence(updatedEvidence);
      if (!_isSameSession(epoch, accountId)) return;
    }

    final updatedRecords = enrollment.dailyRecords.map((r) {
      if (r.dayNumber == dayNumber) {
        return r.copyWith(
          status: approved ? ChallengeDayStatus.completed : ChallengeDayStatus.unverified,
          note: approved
              ? 'Evidence approved and verified!'
              : (rejectionReason ?? 'Evidence rejected — please resubmit'),
        );
      }
      return r;
    }).toList();

    int completedCount = updatedRecords.where((r) => r.status == ChallengeDayStatus.completed).length;
    final updatedEnrollment = enrollment.copyWith(
      dailyRecords: updatedRecords,
      completedDaysCount: completedCount,
      progressRatio: (completedCount / enrollment.challenge.totalDays).clamp(0.0, 1.0),
    );

    await _repository.saveEnrollment(updatedEnrollment);
    if (!_isSameSession(epoch, accountId)) return;
    _enrollments[challengeId] = updatedEnrollment;

    if (approved) {
      await awardTribePointsLedger(
        challengeId: challengeId,
        eventType: 'daily_completion',
        dayNumber: dayNumber,
        points: 20,
      );
    }

    if (_isSameSession(epoch, accountId)) {
      notifyListeners();
    }
  }

  /// Records an immutable point transaction in the ledger, preventing duplicate awards.
  Future<bool> awardTribePointsLedger({
    required String challengeId,
    required String eventType,
    int? dayNumber,
    required int points,
    BuildContext? context,
  }) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return false;

    final idempotencyKey = dayNumber != null
        ? '${eventType}_${challengeId}_day_$dayNumber'
        : '${eventType}_$challengeId';

    if (_awardedTransactionKeys.contains(idempotencyKey)) {
      debugPrint('[ChallengesCoordinator] Duplicate reward ignored: $idempotencyKey');
      return false;
    }

    _awardedTransactionKeys.add(idempotencyKey);

    final tx = ChallengeRewardTransaction(
      transactionId: 'tx_${DateTime.now().millisecondsSinceEpoch}_$idempotencyKey',
      challengeId: challengeId,
      eventType: eventType,
      dayNumber: dayNumber,
      points: points,
      timestamp: DateTime.now(),
      idempotencyKey: idempotencyKey,
    );

    await _repository.recordRewardTransaction(tx);
    if (!_isSameSession(epoch, accountId)) return false;

    try {
      TribeRewardsCoordinator.claimReward(
        context: context,
        activityType: 'challenge',
        activityId: challengeId,
        points: points,
        title: 'Tribe Reward: $eventType',
      ).catchError((e) {
        debugPrint('[ChallengesCoordinator] claimReward handled safely: $e');
      });
    } catch (_) {}

    notifyListeners();
    return true;
  }

  /// Auditable reversal of an erroneous or revoked reward transaction.
  Future<void> reverseRewardTransaction(String idempotencyKey) async {
    final epoch = _sessionEpoch;
    final accountId = _currentAccountId;
    if (!_isSameSession(epoch, accountId)) return;

    _awardedTransactionKeys.remove(idempotencyKey);
    final reversalTx = ChallengeRewardTransaction(
      transactionId: 'rev_${DateTime.now().millisecondsSinceEpoch}_$idempotencyKey',
      challengeId: '',
      eventType: 'reversal',
      points: 0,
      timestamp: DateTime.now(),
      idempotencyKey: 'reversal_$idempotencyKey',
      isReversed: true,
    );
    await _repository.recordRewardTransaction(reversalTx);
    if (!_isSameSession(epoch, accountId)) return;
    notifyListeners();
  }

  /// Synchronize canonical state with legacy ChallengeMockService.
  /// Guarantees that the coordinator is authoritative.
  void _syncToLegacyMockService() {
    final primary = primaryActiveEnrollment;
    if (primary != null) {
      ChallengeMockService.hasAcceptedMockChallenge = true;
      ChallengeMockService.currentMockChallenge = BuddyChallenge(
        id: primary.challengeId,
        title: primary.challenge.title,
        subtitle: primary.challenge.description,
        durationLabel: primary.challenge.durationLabel,
        timeLabel: primary.challenge.targetLabel,
        intensityLabel: primary.challenge.difficulty.name.toUpperCase(),
        progress: primary.progressRatio,
        isFinished: primary.isCompleted,
        status: primary.status.name.toUpperCase(),
        updatedAt: DateTime.now(),
        participants: [
          ChallengeParticipant(
            id: 'me-mock-user',
            name: 'You',
            isCurrentUser: true,
            progress: primary.progressRatio,
            stepsLogged: primary.todayRecord?.measuredSteps ?? 0,
            goalSteps: primary.challenge.dailyTargetSteps,
          ),
        ],
      );
    } else {
      ChallengeMockService.hasAcceptedMockChallenge = false;
      ChallengeMockService.currentMockChallenge = null;
    }
  }
}

