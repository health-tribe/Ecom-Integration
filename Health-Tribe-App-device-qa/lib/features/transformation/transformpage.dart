import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/models/workout_session_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/dashboard_service.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/core/services/workout_session_service.dart';
import 'package:health_tribe_app/features/transformation/ml_training/exercise_ml_panel.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/features/transformation/transcompletepage.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _transformWorkoutSessionCacheKey = 'transform_workout_session_v1';

String _workoutDayCompletionKey({
  required String planId,
  required int dayNumber,
}) {
  final normalizedPlanId = planId.trim();
  if (normalizedPlanId.isEmpty || dayNumber <= 0) {
    return '';
  }
  return 'plan:$normalizedPlanId:day:$dayNumber';
}

class _TransformSessionCache {
  final String sessionId;
  final String planId;
  final String dayId;
  final String status;

  const _TransformSessionCache({
    required this.sessionId,
    required this.planId,
    required this.dayId,
    required this.status,
  });

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'session_id': sessionId,
      'plan_id': planId,
      'day_id': dayId,
      'status': status,
    };
  }

  factory _TransformSessionCache.fromJson(Map<String, dynamic> json) {
    return _TransformSessionCache(
      sessionId: (json['session_id'] ?? '').toString().trim(),
      planId: (json['plan_id'] ?? '').toString().trim(),
      dayId: (json['day_id'] ?? '').toString().trim(),
      status: (json['status'] ?? '').toString().trim().toUpperCase(),
    );
  }
}

Future<_TransformSessionCache?> _readTransformSessionCache() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_transformWorkoutSessionCacheKey);
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }

  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      await prefs.remove(_transformWorkoutSessionCacheKey);
      return null;
    }
    final parsed = _TransformSessionCache.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    if (parsed.sessionId.isEmpty || parsed.planId.isEmpty) {
      await prefs.remove(_transformWorkoutSessionCacheKey);
      return null;
    }
    return parsed;
  } catch (_) {
    await prefs.remove(_transformWorkoutSessionCacheKey);
    return null;
  }
}

Future<void> _saveTransformSessionCache(_TransformSessionCache cache) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    _transformWorkoutSessionCacheKey,
    jsonEncode(cache.toJson()),
  );
}

Future<void> _clearTransformSessionCache() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(_transformWorkoutSessionCacheKey);
}

class TransformPage extends StatefulWidget {
  final String planId;
  final List<String> planIdCandidates;
  final String? fallbackTitle;
  final int? initialDayNumber;
  final int? initialDayIndex;
  final String? challengeId;

  const TransformPage({
    super.key,
    required this.planId,
    this.planIdCandidates = const [],
    this.fallbackTitle,
    this.initialDayNumber,
    this.initialDayIndex,
    this.challengeId,
  });

  @override
  State<TransformPage> createState() => _TransformPageState();
}

class _TransformPageState extends State<TransformPage>
    with WidgetsBindingObserver {
  WorkoutPlan? _plan;
  bool _loading = true;
  TransformationException? _error;
  String? _sessionId;
  String _sessionPlanId = '';
  String _sessionDayId = '';
  WorkoutSessionStatus? _sessionStatus;
  int _nextStepIndex = 0;
  Set<int> _completedStepIndexes = <int>{};
  bool _syncingSession = false;
  bool _sessionControlInFlight = false;
  bool _pauseIssuedByLifecycle = false;
  int? _activeDayIndex;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPlan();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_sessionId == null || _sessionId!.trim().isEmpty) {
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_pauseSessionForLifecycle());
      return;
    }

    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeSessionForLifecycle());
    }
  }

  Future<void> _loadPlan() async {
    setState(() {
      _loading = true;
      _error = null;
      _syncingSession = true;
    });

    final planCandidates = _buildPlanIdCandidates();
    if (planCandidates.isEmpty) {
      setState(() {
        _error = TransformationException.app(
          operation: 'load workout plan',
          endpoint: 'api/v1/plans',
          message:
              'The app received an empty plan id for this transformation item.',
          cause: {
            'planId': widget.planId,
            'candidates': widget.planIdCandidates,
          },
        );
        _loading = false;
        _syncingSession = false;
      });
      return;
    }

    try {
      TransformationException? lastError;

      for (var index = 0; index < planCandidates.length; index++) {
        final candidate = planCandidates[index];
        try {
          WorkoutPlan? localPlan;
          for (var p in TransformationService.userPlans) {
            if (p.id == candidate) {
              localPlan = p;
              break;
            }
          }

          if (localPlan != null) {
            if (!mounted) {
              return;
            }
            setState(() => _plan = localPlan);
            await _initializeWorkoutSession(localPlan);
            return;
          }

          WorkoutPlan? plan;
          try {
            plan = await TransformationService.getPlanDetail(candidate);
          } catch (apiError) {
            try {
              final customPlans =
                  await TransformationService.getUserCustomPlans();
              for (var p in customPlans) {
                if (p.id == candidate) {
                  plan = p;
                  break;
                }
              }
            } catch (_) {}
            if (plan == null) {
              rethrow;
            }
          }

          if (!mounted) {
            return;
          }
          setState(() => _plan = plan);
          await _initializeWorkoutSession(plan);
          return;
        } catch (error) {
          final candidateError = TransformationException.fromUnexpected(
            error: error,
            operation: 'load workout plan',
            endpoint: 'api/v1/plans/$candidate',
          );
          lastError = candidateError;
          final isLast = index == planCandidates.length - 1;
          if (isLast || !_canTryNextPlanCandidate(candidateError)) {
            throw candidateError;
          }
        }
      }

      throw lastError ??
          TransformationException.app(
            operation: 'load workout plan',
            endpoint: 'api/v1/plans',
            message: 'Failed to resolve a valid plan id for this workout.',
            cause: planCandidates,
          );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        final endpoint = planCandidates.isEmpty
            ? 'api/v1/plans'
            : 'api/v1/plans/${planCandidates.first}';
        _error = TransformationException.fromUnexpected(
          error: error,
          operation: 'load workout plan',
          endpoint: endpoint,
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _syncingSession = false;
        });
      }
    }
  }

  List<String> _buildPlanIdCandidates() {
    final seen = <String>{};
    final candidates = <String>[];
    for (final rawId in [widget.planId, ...widget.planIdCandidates]) {
      final trimmed = rawId.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final dedupeKey = trimmed.toLowerCase();
      if (seen.add(dedupeKey)) {
        candidates.add(trimmed);
      }
    }
    return candidates;
  }

  bool _canTryNextPlanCandidate(TransformationException error) {
    if (error.source == TransformationErrorSource.api) {
      if (error.statusCode == 404 || error.statusCode == 500) {
        return true;
      }
      final normalizedMessage = error.message.toLowerCase();
      return normalizedMessage.contains('not found') ||
          normalizedMessage.contains('plan not found') ||
          normalizedMessage.contains('failed to fetch plan');
    }

    if (error.source == TransformationErrorSource.app) {
      final normalizedMessage = error.message.toLowerCase();
      return normalizedMessage.contains('valid uuid plan id');
    }

    return false;
  }

  Future<void> _initializeWorkoutSession(WorkoutPlan plan) async {
    final orderedDays = _orderedDays(plan.days);
    final selectedDayIndex = _resolveSelectedDayIndex(orderedDays);
    final selectedDay = selectedDayIndex == null
        ? null
        : orderedDays[selectedDayIndex];
    final resolvedPlanId = _resolvePlanId(plan).trim();
    final resolvedDayId = selectedDay?.id.trim() ?? '';

    if (mounted) {
      setState(() => _activeDayIndex = selectedDayIndex);
    } else {
      _activeDayIndex = selectedDayIndex;
    }

    if (resolvedPlanId.isEmpty ||
        selectedDay == null ||
        selectedDay.isRestDay) {
      _sessionId = null;
      _sessionPlanId = '';
      _sessionDayId = '';
      _sessionStatus = null;
      _nextStepIndex = 0;
      _completedStepIndexes = <int>{};
      await _clearTransformSessionCache();
      return;
    }

    _sessionPlanId = resolvedPlanId;
    _sessionDayId = resolvedDayId;
    if (resolvedPlanId.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('last_active_plan_id_v1', resolvedPlanId);
      } catch (_) {}
    }

    if (!await _hasAuthToken()) {
      _sessionId = null;
      _sessionStatus = null;
      _nextStepIndex = 0;
      _completedStepIndexes = <int>{};
      await _clearTransformSessionCache();
      return;
    }

    final cached = await _readTransformSessionCache();
    if (cached != null &&
        cached.planId == resolvedPlanId &&
        _matchesDayId(cached.dayId, resolvedDayId)) {
      try {
        final restored = await WorkoutSessionService.restoreSession(
          cached.sessionId,
        );
        if (_isResumableSession(
          restored.session,
          planId: resolvedPlanId,
          dayId: resolvedDayId,
        )) {
          _applyRestoredSession(restored, selectedDay: selectedDay);
          await _persistSessionCache(restored.session);
          return;
        }
      } catch (_) {
        await _clearTransformSessionCache();
      }
    }

    final started = await WorkoutSessionService.startSession(
      planId: resolvedPlanId,
      dayId: resolvedDayId.isEmpty ? null : resolvedDayId,
    );
    if (!mounted) {
      return;
    }

    final nextIndex = _normalizeStepIndex(
      0,
      selectedDay: selectedDay,
      session: started,
    );
    setState(() {
      _sessionId = started.id.trim().isEmpty ? null : started.id.trim();
      _sessionStatus = started.status;
      _nextStepIndex = nextIndex;
      _completedStepIndexes = <int>{};
      _pauseIssuedByLifecycle = false;
    });
    await _persistSessionCache(started);
  }

  Future<bool> _hasAuthToken() async {
    final token = await ApiService.accessToken;
    return token != null && token.trim().isNotEmpty;
  }

  String _resolvePlanId(WorkoutPlan plan) {
    final fromPlan = plan.id.trim();
    if (fromPlan.isNotEmpty) {
      return fromPlan;
    }

    final candidates = _buildPlanIdCandidates();
    if (candidates.isNotEmpty) {
      return candidates.first;
    }
    return '';
  }

  bool _matchesDayId(String a, String b) {
    final normalizedA = a.trim().toLowerCase();
    final normalizedB = b.trim().toLowerCase();
    if (normalizedA.isEmpty || normalizedB.isEmpty) {
      return true;
    }
    return normalizedA == normalizedB;
  }

  bool _isResumableSession(
    WorkoutSession session, {
    required String planId,
    required String dayId,
  }) {
    final sessionId = session.id.trim();
    if (sessionId.isEmpty) {
      return false;
    }

    final planMatches =
        session.planId.trim().isEmpty ||
        session.planId.trim().toLowerCase() == planId.trim().toLowerCase();
    final dayMatches =
        _matchesDayId(session.dayId, dayId) ||
        _matchesDayId(dayId, session.dayId);
    final status = session.status;
    final resumableStatus =
        status == WorkoutSessionStatus.active ||
        status == WorkoutSessionStatus.paused;

    return planMatches && dayMatches && resumableStatus;
  }

  void _applyRestoredSession(
    WorkoutSessionRestore restored, {
    required WorkoutDay selectedDay,
  }) {
    if (!mounted) {
      return;
    }

    final completed = <int>{};
    for (final entry in restored.progress) {
      if (entry.stepIndex >= 0) {
        completed.add(entry.stepIndex);
      }
    }

    final nextIndex = _normalizeStepIndex(
      restored.nextStepIndex,
      selectedDay: selectedDay,
      session: restored.session,
    );

    setState(() {
      _sessionId = restored.session.id.trim().isEmpty
          ? null
          : restored.session.id.trim();
      _sessionStatus = restored.session.status;
      _nextStepIndex = nextIndex;
      _completedStepIndexes = completed;
      _pauseIssuedByLifecycle =
          restored.session.status == WorkoutSessionStatus.paused;
    });
  }

  int _normalizeStepIndex(
    int index, {
    required WorkoutDay selectedDay,
    required WorkoutSession session,
  }) {
    final exerciseCount = math.max(
      selectedDay.exercises.length,
      session.exercises.length,
    );
    if (exerciseCount <= 0) {
      return 0;
    }
    if (index < 0) {
      return 0;
    }
    if (index >= exerciseCount) {
      return exerciseCount - 1;
    }
    return index;
  }

  Future<void> _persistSessionCache(WorkoutSession session) async {
    final id = session.id.trim();
    if (id.isEmpty) {
      return;
    }

    await _saveTransformSessionCache(
      _TransformSessionCache(
        sessionId: id,
        planId: _sessionPlanId,
        dayId: _sessionDayId,
        status: session.status.apiValue,
      ),
    );
  }

  Future<void> _refreshWorkoutSessionState() async {
    final activeSessionId = _sessionId?.trim() ?? '';
    if (activeSessionId.isEmpty) {
      return;
    }

    setState(() => _syncingSession = true);
    try {
      final restored = await WorkoutSessionService.restoreSession(
        activeSessionId,
      );
      if (!mounted) {
        return;
      }

      final selectedDay = _resolveSelectedDay(
        _orderedDays(_plan?.days ?? const []),
      );
      if (selectedDay == null) {
        return;
      }

      if (_isResumableSession(
        restored.session,
        planId: _sessionPlanId,
        dayId: _sessionDayId,
      )) {
        _applyRestoredSession(restored, selectedDay: selectedDay);
        await _persistSessionCache(restored.session);
      } else {
        setState(() {
          _sessionId = null;
          _sessionStatus = restored.session.status;
          _completedStepIndexes = <int>{};
          _nextStepIndex = 0;
        });
        await _clearTransformSessionCache();
      }
    } catch (_) {
      // Best effort sync: keep local state if backend restore fails.
    } finally {
      if (mounted) {
        setState(() => _syncingSession = false);
      }
    }
  }

  Future<void> _pauseSessionForLifecycle() async {
    final activeSessionId = _sessionId?.trim() ?? '';
    if (activeSessionId.isEmpty ||
        _sessionControlInFlight ||
        _pauseIssuedByLifecycle ||
        _sessionStatus != WorkoutSessionStatus.active) {
      return;
    }

    _sessionControlInFlight = true;
    try {
      await WorkoutSessionService.pauseSession(activeSessionId);
      if (!mounted) {
        return;
      }
      setState(() {
        _pauseIssuedByLifecycle = true;
        _sessionStatus = WorkoutSessionStatus.paused;
      });
    } catch (_) {
      // Best effort lifecycle pause.
    } finally {
      _sessionControlInFlight = false;
    }
  }

  Future<void> _resumeSessionForLifecycle() async {
    final activeSessionId = _sessionId?.trim() ?? '';
    if (activeSessionId.isEmpty ||
        _sessionControlInFlight ||
        !_pauseIssuedByLifecycle) {
      return;
    }

    _sessionControlInFlight = true;
    try {
      await WorkoutSessionService.resumeSession(activeSessionId);
      if (!mounted) {
        return;
      }
      setState(() {
        _pauseIssuedByLifecycle = false;
        _sessionStatus = WorkoutSessionStatus.active;
      });
      await _refreshWorkoutSessionState();
    } catch (_) {
      // Best effort lifecycle resume.
    } finally {
      _sessionControlInFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderedDays = _orderedDays(_plan?.days ?? const []);
    final selectedDay = _resolveSelectedDay(orderedDays);
    final pageTitle = _resolveAppBarTitle(selectedDay);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F4),
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: const Color(0xFFF7F7F4),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          pageTitle,
          style: GoogleFonts.dmSans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E1E1E),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? _TransformationErrorState(error: _error!, onRetry: _loadPlan)
            : _buildContent(selectedDay),
      ),
    );
  }

  Widget _buildContent(WorkoutDay? today) {
    final exercises = today?.exercises ?? const <Exercise>[];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_syncingSession) ...[
            const LinearProgressIndicator(minHeight: 2.5),
            const SizedBox(height: 12),
          ],
          if (exercises.isEmpty)
            _EmptyExerciseCard(isRestDay: today?.isRestDay ?? false)
          else
            ...List.generate(exercises.length, (index) {
              final exercise = exercises[index];
              return Padding(
                padding: EdgeInsets.only(
                  bottom: index == exercises.length - 1 ? 0 : 16,
                ),
                child: _ExerciseFocusCard(
                  exercise: exercise,
                  onTap: () => _showExerciseDetails(exercises, index),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildSessionStateCard(int exerciseCount) {
    final safeExerciseCount = exerciseCount <= 0 ? 1 : exerciseCount;
    final nextStepDisplay = (_nextStepIndex + 1).clamp(1, safeExerciseCount);
    final completedCount = _completedStepIndexes
        .where((step) => step >= 0 && step < safeExerciseCount)
        .length;
    final status = _sessionStatus ?? WorkoutSessionStatus.active;
    final statusLabel = status == WorkoutSessionStatus.paused
        ? 'Paused'
        : status == WorkoutSessionStatus.active
        ? 'Active'
        : status.apiValue;
    final statusColor = status == WorkoutSessionStatus.paused
        ? const Color(0xFFC17A00)
        : const Color(0xFF1A9D50);
    final statusBg = status == WorkoutSessionStatus.paused
        ? const Color(0xFFFFF4E1)
        : const Color(0xFFEAF9EE);
    final hintText = status == WorkoutSessionStatus.paused
        ? 'The app will resume this workout when you come back.'
        : 'Your workout session is being tracked on the server.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE8E8E8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel.toUpperCase(),
                  style: GoogleFonts.dmSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '$completedCount / $safeExerciseCount done',
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF6C6C6C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Continue from exercise $nextStepDisplay',
            style: GoogleFonts.dmSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF262626),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hintText,
            style: GoogleFonts.dmSans(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF7E7E7E),
            ),
          ),
        ],
      ),
    );
  }

  WorkoutDay? _resolveTodayDay(List<WorkoutDay> days) {
    if (days.isEmpty) {
      return null;
    }
    for (final day in days) {
      if (!day.isRestDay && day.exercises.isNotEmpty) {
        return day;
      }
    }
    for (final day in days) {
      if (!day.isRestDay) {
        return day;
      }
    }
    return days.first;
  }

  int? _resolveSelectedDayIndex(List<WorkoutDay> days) {
    if (days.isEmpty) {
      return null;
    }

    final activeDayIndex = _activeDayIndex;
    if (activeDayIndex != null &&
        activeDayIndex >= 0 &&
        activeDayIndex < days.length) {
      return activeDayIndex;
    }

    final requestedDayNumber = widget.initialDayNumber;
    if (requestedDayNumber != null && requestedDayNumber > 0) {
      for (var index = 0; index < days.length; index++) {
        if (days[index].dayNumber == requestedDayNumber) {
          return index;
        }
      }
    }

    final requestedDayIndex = widget.initialDayIndex;
    if (requestedDayIndex != null &&
        requestedDayIndex >= 0 &&
        requestedDayIndex < days.length) {
      return requestedDayIndex;
    }

    final today = _resolveTodayDay(days);
    final todayIndex = today == null ? -1 : days.indexOf(today);
    return todayIndex >= 0 ? todayIndex : 0;
  }

  WorkoutDay? _resolveSelectedDay(List<WorkoutDay> days) {
    final selectedDayIndex = _resolveSelectedDayIndex(days);
    if (selectedDayIndex == null) {
      return null;
    }
    return days[selectedDayIndex];
  }

  List<WorkoutDay> _orderedDays(List<WorkoutDay> days) {
    final sorted = [...days];
    sorted.sort((a, b) {
      if (a.dayNumber <= 0 || b.dayNumber <= 0) {
        return 0;
      }
      return a.dayNumber.compareTo(b.dayNumber);
    });
    return sorted;
  }

  String _resolveAppBarTitle(WorkoutDay? today) {
    if (today == null) {
      return widget.fallbackTitle?.trim().isNotEmpty == true
          ? widget.fallbackTitle!.trim()
          : 'Workout Focus';
    }

    final label = today.label.trim();
    if (label.isNotEmpty && !_isGenericDayLabel(label)) {
      return label;
    }

    final muscle = today.muscleGroup.trim();
    if (muscle.isNotEmpty) {
      return '${_prettyLabel(muscle)} Focus';
    }

    final planTitle = _plan?.title.trim() ?? '';
    if (planTitle.isNotEmpty) {
      return planTitle;
    }

    return 'Workout Focus';
  }

  String _resolveHeading(WorkoutDay? today) {
    if (today == null) {
      return widget.fallbackTitle?.trim().isNotEmpty == true
          ? widget.fallbackTitle!.trim()
          : 'Workout Focus';
    }

    final label = today.label.trim();
    if (label.isNotEmpty && !_isGenericDayLabel(label)) {
      return label;
    }

    final muscle = today.muscleGroup.trim();
    if (muscle.isNotEmpty) {
      return '${_prettyLabel(muscle)} Focus';
    }

    final planTitle = _plan?.title.trim() ?? '';
    if (planTitle.isNotEmpty) {
      return planTitle;
    }

    return 'Workout Focus';
  }

  String _resolveDescription(WorkoutDay? today) {
    if (today != null && today.isRestDay) {
      return 'Recovery session to let your body reset and stay consistent.';
    }

    final firstExercise = (today?.exercises.isNotEmpty ?? false)
        ? today!.exercises.first
        : null;
    if (firstExercise != null && firstExercise.description.trim().isNotEmpty) {
      return firstExercise.description.trim();
    }

    final planDescription = _plan?.description.trim() ?? '';
    if (planDescription.isNotEmpty) {
      return planDescription;
    }

    final muscle = today?.muscleGroup.trim() ?? '';
    if (muscle.isNotEmpty) {
      return 'Focused on ${_prettyLabel(muscle).toLowerCase()} strength.';
    }

    return 'Structured daily progression designed for consistency and results.';
  }

  bool _isGenericDayLabel(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized == 'day' || RegExp(r'^day\s*\d+$').hasMatch(normalized);
  }

  String _prettyLabel(String raw) {
    return raw
        .split('_')
        .where((part) => part.trim().isNotEmpty)
        .map(
          (part) =>
              '${part.substring(0, 1).toUpperCase()}${part.substring(1).toLowerCase()}',
        )
        .join(' ');
  }

  Future<void> _showExerciseDetails(
    List<Exercise> exercises,
    int initialIndex,
  ) async {
    if (exercises.isEmpty) {
      return;
    }
    final safeIndex = initialIndex < 0
        ? 0
        : (initialIndex >= exercises.length
              ? exercises.length - 1
              : initialIndex);
    final activeSessionId = _sessionId?.trim() ?? '';
    final resumeIndex = _nextStepIndex < 0
        ? 0
        : (_nextStepIndex >= exercises.length
              ? exercises.length - 1
              : _nextStepIndex);
    final launchIndex = activeSessionId.isEmpty
        ? safeIndex
        : (safeIndex < resumeIndex ? resumeIndex : safeIndex);
    final orderedDays = _orderedDays(_plan?.days ?? const []);
    final selectedDayIndex = _resolveSelectedDayIndex(orderedDays);
    final selectedDay = selectedDayIndex == null
        ? null
        : orderedDays[selectedDayIndex];
    final nextDayIndex = selectedDayIndex == null
        ? null
        : _nextWorkoutDayIndex(orderedDays, selectedDayIndex);
    final completionKey = selectedDay == null
        ? ''
        : _workoutDayCompletionKey(
            planId: _sessionPlanId,
            dayNumber: selectedDay.dayNumber,
          );

    final result = await Navigator.push<_ExerciseDetailResult>(
      context,
      MaterialPageRoute(
        builder: (_) => _ExerciseDetailSheet(
          exercises: exercises,
          initialIndex: launchIndex,
          sessionId: activeSessionId.isEmpty ? null : activeSessionId,
          completedStepIndexes: _completedStepIndexes,
          completePlanOnFinish: nextDayIndex == null,
          dayId: _sessionDayId.isNotEmpty
              ? _sessionDayId
              : (selectedDay?.id ?? ''),
          completionKey: completionKey,
          challengeId: widget.challengeId,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    await _refreshWorkoutSessionState();
    if (result == _ExerciseDetailResult.nextDay && nextDayIndex != null) {
      await Navigator.maybePop(context);
    }
  }

  int? _nextWorkoutDayIndex(List<WorkoutDay> days, int currentDayIndex) {
    for (var index = currentDayIndex + 1; index < days.length; index++) {
      final day = days[index];
      if (!day.isRestDay && day.exercises.isNotEmpty) {
        return index;
      }
    }
    return null;
  }

  Future<void> _openWorkoutDayAt(int dayIndex) async {
    final plan = _plan;
    if (plan == null) {
      return;
    }

    final orderedDays = _orderedDays(plan.days);
    if (dayIndex < 0 || dayIndex >= orderedDays.length) {
      return;
    }

    final day = orderedDays[dayIndex];
    if (day.isRestDay || day.exercises.isEmpty) {
      return;
    }

    setState(() {
      _activeDayIndex = dayIndex;
      _syncingSession = true;
    });

    try {
      await _initializeWorkoutSession(plan);
    } finally {
      if (mounted) {
        setState(() => _syncingSession = false);
      }
    }

    if (!mounted) {
      return;
    }
    await _showExerciseDetails(day.exercises, 0);
  }
}

enum _ExerciseDetailResult { nextDay }

int _estimatedExerciseDurationMins(Exercise exercise) {
  final name = exercise.name.trim().toLowerCase();
  if (name.contains('chest press')) return 4;
  if (name.contains('push-up') || name.contains('pushup')) return 3;
  if (name.contains('deadlift')) return 5;
  final sets = exercise.sets > 0 ? exercise.sets : 3;
  final reps = exercise.reps > 0 ? exercise.reps : 15;
  final est = (sets * reps * 4) ~/ 60;
  return est.clamp(2, 8).toInt();
}

class _ExerciseFocusCard extends StatelessWidget {
  final Exercise exercise;
  final VoidCallback onTap;

  const _ExerciseFocusCard({required this.exercise, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final title = exercise.name.trim().isEmpty
        ? 'Exercise'
        : exercise.name.trim();
    final sets = exercise.sets > 0 ? exercise.sets : 3;
    final reps = exercise.reps > 0 ? exercise.reps : 15;
    final minutes = _estimatedExerciseDurationMins(exercise);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          height: 229,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0x14000000)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top half: Illustration Container (height 144)
              Container(
                width: double.infinity,
                height: 144,
                color: const Color(0xFFF5F5F5),
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: _ExerciseThumbnail(
                    thumbnailUri: exercise.thumbnailUri,
                  ),
                ),
              ),
              // Bottom half: Details
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFF1E1E1E),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$minutes min',
                            style: GoogleFonts.dmSans(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF196B40),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          // Dumbbell Icon
                          const Icon(
                            Icons.fitness_center_rounded,
                            size: 16,
                            color: Color(0xFF64748B),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$sets sets',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(width: 18),
                          // Reps Sync/Circular Icon
                          const Icon(
                            Icons.sync_rounded,
                            size: 16,
                            color: Color(0xFF64748B),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$reps reps',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExerciseThumbnail extends StatelessWidget {
  final String thumbnailUri;

  const _ExerciseThumbnail({required this.thumbnailUri});

  @override
  Widget build(BuildContext context) {
    final trimmedUri = thumbnailUri.trim();

    if (trimmedUri.isEmpty) {
      return SvgPicture.asset('assets/images/squats.svg', fit: BoxFit.contain);
    }

    if (_isSvgUrl(trimmedUri)) {
      return SvgPicture.network(
        trimmedUri,
        fit: BoxFit.contain,
        placeholderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
      );
    }

    if (_isLottieUrl(trimmedUri)) {
      return Lottie.network(
        trimmedUri,
        fit: BoxFit.contain,
        repeat: false,
        animate: false,
        decoder: _isDotLottieUrl(trimmedUri) ? _decodeDotLottie : null,
        errorBuilder: (_, __, ___) =>
            SvgPicture.asset('assets/images/squats.svg', fit: BoxFit.contain),
      );
    }

    return Image.network(
      trimmedUri,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) =>
          SvgPicture.asset('assets/images/squats.svg', fit: BoxFit.contain),
    );
  }
}

class _EmptyExerciseCard extends StatelessWidget {
  final bool isRestDay;

  const _EmptyExerciseCard({required this.isRestDay});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8E8E8)),
      ),
      child: Text(
        isRestDay
            ? 'Rest day selected. Focus on recovery and hydration.'
            : 'No exercises available for this day yet.',
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: const Color(0xFF777777),
        ),
      ),
    );
  }
}

class _NetworkSvgImage extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;
  final EdgeInsetsGeometry padding;

  const _NetworkSvgImage({
    required this.imageUrl,
    this.fit = BoxFit.contain,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = imageUrl.trim();

    if (trimmedUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    if (_isSvgUrl(trimmedUrl)) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: SvgPicture.network(
            trimmedUrl,
            fit: fit,
            placeholderBuilder: (_) => const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    if (_isLottieUrl(trimmedUrl)) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: Lottie.network(
            trimmedUrl,
            fit: fit,
            repeat: true,
            decoder: _isDotLottieUrl(trimmedUrl) ? _decodeDotLottie : null,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      );
    }

    return SizedBox.expand(
      child: Padding(
        padding: padding,
        child: Image.network(
          trimmedUrl,
          fit: fit,
          filterQuality: FilterQuality.high,
          errorBuilder: (_, __, ___) => const SizedBox(),
        ),
      ),
    );
  }
}

String _normalizedMediaPath(String url) {
  final uri = Uri.tryParse(url);
  return (uri?.path ?? url).toLowerCase();
}

bool _isSvgUrl(String url) => _normalizedMediaPath(url).endsWith('.svg');

bool _isLottieUrl(String url) {
  final path = _normalizedMediaPath(url);
  return path.endsWith('.json') || path.endsWith('.lottie');
}

bool _isDotLottieUrl(String url) =>
    _normalizedMediaPath(url).endsWith('.lottie');

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) {
          continue;
        }

        fallbackJson ??= file;

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/');

        if (!isManifest && isAnimationPath) {
          animationJson = file;
          break;
        }
      }

      animationJson ??= fallbackJson;
      return animationJson;
    },
  );
}

class ExerciseDetailPage extends StatelessWidget {
  final List<Exercise> exercises;
  final int initialIndex;
  final String? sessionId;
  final Set<int> completedStepIndexes;
  final bool completePlanOnFinish;
  final String completionKey;
  final String? workoutTitle;
  final String? sourceType;
  final String? challengeId;
  final int? targetDurationSeconds;
  final Future<void> Function()? onWorkoutFinished;

  const ExerciseDetailPage({
    super.key,
    required this.exercises,
    this.initialIndex = 0,
    this.sessionId,
    this.completedStepIndexes = const <int>{},
    this.completePlanOnFinish = true,
    this.completionKey = '',
    this.workoutTitle,
    this.sourceType,
    this.challengeId,
    this.targetDurationSeconds,
    this.onWorkoutFinished,
  }) : assert(exercises.length > 0);

  @override
  Widget build(BuildContext context) {
    final safeIndex = initialIndex < 0
        ? 0
        : (initialIndex >= exercises.length
              ? exercises.length - 1
              : initialIndex);
    return _ExerciseDetailSheet(
      exercises: exercises,
      initialIndex: safeIndex,
      sessionId: sessionId,
      completedStepIndexes: completedStepIndexes,
      completePlanOnFinish: completePlanOnFinish,
      completionKey: completionKey,
      workoutTitle: workoutTitle,
      sourceType: sourceType,
      challengeId: challengeId,
      targetDurationSeconds: targetDurationSeconds,
      onWorkoutFinished: onWorkoutFinished,
    );
  }
}

class _ExerciseDetailSheet extends StatefulWidget {
  final List<Exercise> exercises;
  final int initialIndex;
  final String? sessionId;
  final Set<int> completedStepIndexes;
  final bool completePlanOnFinish;
  final String? dayId;
  final String completionKey;
  final String? workoutTitle;
  final String? sourceType;
  final String? challengeId;
  final int? targetDurationSeconds;
  final Future<void> Function()? onWorkoutFinished;

  const _ExerciseDetailSheet({
    required this.exercises,
    required this.initialIndex,
    this.sessionId,
    this.completedStepIndexes = const <int>{},
    this.completePlanOnFinish = true,
    this.dayId,
    this.completionKey = '',
    this.workoutTitle,
    this.sourceType,
    this.challengeId,
    this.targetDurationSeconds,
    this.onWorkoutFinished,
  }) : assert(exercises.length > 0);

  @override
  State<_ExerciseDetailSheet> createState() => _ExerciseDetailSheetState();
}

class _ExerciseDetailSheetState extends State<_ExerciseDetailSheet>
    with SingleTickerProviderStateMixin {
  late int _currentIndex;
  late Exercise _exercise;
  bool _loading = true;
  bool _submittingProgress = false;
  TransformationException? _error;
  bool _showMlPanel = false;
  late final Set<int> _completedStepIndexes;
  late final AnimationController _flipController;

  Timer? _timer;
  int _elapsedSeconds = 0;
  bool _timerRunning = true;
  WorkoutSessionStatus? _sessionStatus;
  bool _sessionControlInFlight = false;
  bool _timeCompletionInFlight = false;

  Exercise get _currentSummaryExercise => widget.exercises[_currentIndex];
  bool get _hasSession => (widget.sessionId?.trim().isNotEmpty ?? false);
  bool get _canGoPrevious => _currentIndex > 0;
  bool get _canGoNext => _currentIndex < widget.exercises.length - 1;
  int get _currentExerciseDurationSeconds =>
      _estimatedExerciseDurationMins(_exercise) * 60;

  int get _targetExerciseDurationSeconds {
    if (widget.targetDurationSeconds != null && widget.targetDurationSeconds! > 0) {
      return widget.targetDurationSeconds!;
    }
    final est = _currentExerciseDurationSeconds;
    if (est > 0) return est;
    return 60; // default 1 minute
  }

  int get _remainingSeconds {
    final rem = _targetExerciseDurationSeconds - _elapsedSeconds;
    return rem < 0 ? 0 : rem;
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _timerRunning) {
        final nextElapsedSeconds = _elapsedSeconds + 1;
        final targetSeconds = _targetExerciseDurationSeconds;
        final remaining = targetSeconds - nextElapsedSeconds;

        setState(() {
          _elapsedSeconds = nextElapsedSeconds;
        });

        // Audio & haptic tick for final 10 seconds: 10, 9, 8... 1, 0
        if (remaining <= 10 && remaining >= 1) {
          try {
            SystemSound.play(SystemSoundType.click);
            HapticFeedback.selectionClick();
          } catch (_) {}
        } else if (remaining == 0) {
          try {
            SystemSound.play(SystemSoundType.alert);
            HapticFeedback.heavyImpact();
          } catch (_) {}
        }

        if (nextElapsedSeconds >= targetSeconds) {
          unawaited(_handleExerciseTimeComplete());
        }
      }
    });
  }

  String _formatTime(int totalSeconds) {
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  bool _shouldCompleteExerciseForElapsedTime(int elapsedSeconds) {
    if (_loading ||
        _error != null ||
        _submittingProgress ||
        _timeCompletionInFlight) {
      return false;
    }

    final durationSeconds = _targetExerciseDurationSeconds;
    return durationSeconds > 0 && elapsedSeconds >= durationSeconds;
  }

  Future<void> _handleExerciseTimeComplete() async {
    if (_timeCompletionInFlight ||
        _loading ||
        _error != null ||
        _submittingProgress) {
      return;
    }

    setState(() => _timeCompletionInFlight = true);
    try {
      await _handlePrimaryAction();
    } finally {
      if (mounted) {
        setState(() => _timeCompletionInFlight = false);
      }
    }
  }

  Future<void> _togglePlayPause() async {
    final activeSessionId = widget.sessionId?.trim() ?? '';
    if (_sessionControlInFlight) {
      return;
    }

    final shouldRun = !_timerRunning;
    setState(() {
      _timerRunning = shouldRun;
      _sessionStatus = shouldRun
          ? WorkoutSessionStatus.active
          : WorkoutSessionStatus.paused;
    });

    if (activeSessionId.isEmpty) {
      return;
    }

    setState(() => _sessionControlInFlight = true);
    try {
      if (shouldRun) {
        await WorkoutSessionService.resumeSession(activeSessionId);
      } else {
        await WorkoutSessionService.pauseSession(activeSessionId);
      }
    } catch (_) {
      // Keep the local timer responsive even if session sync fails.
    } finally {
      if (mounted) {
        setState(() => _sessionControlInFlight = false);
      }
    }
  }

  int get _displaySets {
    if (_exercise.sets > 0) {
      return _exercise.sets;
    }
    if (_currentSummaryExercise.sets > 0) {
      return _currentSummaryExercise.sets;
    }
    return 3;
  }

  int get _displayReps {
    if (_exercise.reps > 0) {
      return _exercise.reps;
    }
    if (_currentSummaryExercise.reps > 0) {
      return _currentSummaryExercise.reps;
    }
    return 15;
  }

  @override
  void initState() {
    super.initState();
    _completedStepIndexes = {...widget.completedStepIndexes};
    _currentIndex = widget.initialIndex < 0
        ? 0
        : (widget.initialIndex >= widget.exercises.length
              ? widget.exercises.length - 1
              : widget.initialIndex);
    _exercise = widget.exercises[_currentIndex];
    _flipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _sessionStatus = _hasSession ? WorkoutSessionStatus.active : null;
    _elapsedSeconds = 0;
    _timerRunning = true;
    _startTimer();
    _loadExerciseDetail();
  }

  Future<void> _loadExerciseDetail() async {
    final exerciseId = _exercise.id.trim();

    if (exerciseId.isEmpty) {
      setState(() {
        _loading = false;
        _error = TransformationException.app(
          operation: 'load exercise detail',
          endpoint: 'api/v1/exercises',
          message:
              'The app cannot load exercise details because the exercise id is missing.',
        );
      });
      return;
    }

    try {
      final detail = await TransformationService.getExerciseDetail(exerciseId);
      if (!mounted) {
        return;
      }
      setState(() => _exercise = detail);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = TransformationException.fromUnexpected(
          error: error,
          operation: 'load exercise detail',
          endpoint: 'api/v1/exercises/$exerciseId',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _flipController.dispose();
    super.dispose();
  }

  Future<void> _toggleExerciseView() async {
    if (_flipController.isAnimating || _loading || _error != null) {
      return;
    }
    if (_showMlPanel) {
      await _flipController.reverse();
    } else {
      await _flipController.forward();
    }
    if (mounted) {
      setState(() => _showMlPanel = !_showMlPanel);
    }
  }

  Future<void> _moveToExercise(int nextIndex) async {
    if (nextIndex < 0 ||
        nextIndex >= widget.exercises.length ||
        nextIndex == _currentIndex ||
        _flipController.isAnimating) {
      return;
    }

    setState(() {
      _currentIndex = nextIndex;
      _exercise = widget.exercises[nextIndex];
      _loading = true;
      _error = null;
      _showMlPanel = false;
      _flipController.value = 0;
      _elapsedSeconds = 0;
      _timeCompletionInFlight = false;
    });

    await _loadExerciseDetail();
  }

  Future<bool> _logCurrentStepProgress() async {
    if (!_hasSession) {
      return true;
    }
    if (_loading || _error != null) {
      return false;
    }

    final sessionId = widget.sessionId?.trim() ?? '';
    if (sessionId.isEmpty) {
      return false;
    }

    if (_completedStepIndexes.contains(_currentIndex)) {
      return true;
    }

    setState(() => _submittingProgress = true);
    try {
      await WorkoutSessionService.logProgress(
        sessionId: sessionId,
        stepIndex: _currentIndex,
        exerciseId: _exercise.id.trim().isEmpty ? null : _exercise.id.trim(),
        repsCompleted: _displayReps,
        setsCompleted: _displaySets,
        durationSeconds: _elapsedSeconds,
      );
      if (!mounted) {
        return false;
      }
      setState(() => _completedStepIndexes.add(_currentIndex));
      return true;
    } catch (error) {
      if (!mounted) {
        return false;
      }
      _showTransientMessage('Could not save step progress: $error');
      return false;
    } finally {
      if (mounted) {
        setState(() => _submittingProgress = false);
      }
    }
  }

  Future<void> _finishWorkout() async {
    if (_loading || _submittingProgress) {
      return;
    }

    final progressLogged = await _logCurrentStepProgress();
    if (!progressLogged) {
      return;
    }

    final sessionId = widget.sessionId?.trim() ?? '';
    if (sessionId.isNotEmpty) {
      setState(() => _submittingProgress = true);
      try {
        await WorkoutSessionService.completeSession(sessionId);
        await _clearTransformSessionCache();
        final challengeId = widget.challengeId?.trim();
        if (challengeId != null && challengeId.isNotEmpty) {
          unawaited(
            WorkoutSessionService.updateChallenge(
              sessionId: sessionId,
              challengeId: challengeId,
              calories: 0,
              durationSeconds: _elapsedSeconds,
            ).then((_) {}, onError: (_) {}),
          );
        }
      } catch (error) {
        if (!mounted) {
          return;
        }
        _showTransientMessage('Could not complete session: $error');
        setState(() => _submittingProgress = false);
        return;
      } finally {
        if (mounted) {
          setState(() => _submittingProgress = false);
        }
      }
    }

    await _markWorkoutDayCompleted();

    try {
      await DashboardService.getSummary();
    } catch (_) {
      // Best-effort dashboard refresh after completion.
    }

    if (!mounted) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final hasWon = prefs.getBool('has_completed_any_challenge_or_series') ?? false;
    final isFirstWin = !hasWon;
    if (isFirstWin) {
      await prefs.setBool('has_completed_any_challenge_or_series', true);
    }

    if (widget.onWorkoutFinished != null) {
      try {
        await widget.onWorkoutFinished!();
      } catch (_) {}
    }

    if (widget.sourceType != 'series') {
      unawaited(
        TribeRewardsCoordinator.claimReward(
          context: context,
          activityType: 'transform',
          activityId: 'workout_${widget.workoutTitle ?? _exercise.name}_${DateTime.now().millisecondsSinceEpoch}',
          points: 30,
          title: 'Workout: ${widget.workoutTitle ?? _exercise.name}',
        ),
      );
    }

    if (!mounted) {
      return;
    }

    if (!widget.completePlanOnFinish) {
      Navigator.pop(context, _ExerciseDetailResult.nextDay);
      return;
    }

    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => TransformationCompletePage(
          firstExerciseMode: isFirstWin,
          workoutTitle: widget.workoutTitle ?? _exercise.name,
          sourceType: widget.sourceType,
        ),
      ),
    );
  }

  Future<void> _markWorkoutDayCompleted() async {
    final dayId = (widget.dayId ?? '').trim();
    final completionKey = widget.completionKey.trim();
    if (dayId.isEmpty && completionKey.isEmpty) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final completed = prefs.getStringList('completed_workout_days_v1') ?? [];
      var changed = false;
      if (dayId.isNotEmpty && !completed.contains(dayId)) {
        completed.add(dayId);
        changed = true;
      }
      if (completionKey.isNotEmpty && !completed.contains(completionKey)) {
        completed.add(completionKey);
        changed = true;
      }
      if (changed) {
        await prefs.setStringList('completed_workout_days_v1', completed);
      }
    } catch (_) {}
  }

  void _showTransientMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _goToPreviousExercise() {
    if (!_canGoPrevious || _loading) {
      return;
    }
    _moveToExercise(_currentIndex - 1);
  }

  Future<void> _goToNextExercise() async {
    if (!_canGoNext || _loading || _submittingProgress) {
      return;
    }
    final progressLogged = await _logCurrentStepProgress();
    if (!progressLogged) {
      return;
    }
    await _moveToExercise(_currentIndex + 1);
  }

  Future<void> _handleForwardAction() async {
    if (_loading || _submittingProgress) {
      return;
    }
    if (_canGoNext) {
      await _goToNextExercise();
      return;
    }
    await _finishWorkout();
  }

  Future<void> _handlePrimaryAction() async {
    if (_canGoNext) {
      await _goToNextExercise();
      return;
    }
    await _finishWorkout();
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_loading) {
      return;
    }
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 240) {
      return;
    }
    if (velocity < 0) {
      unawaited(_handleForwardAction());
    } else {
      _goToPreviousExercise();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isPaused = !_timerRunning;

    return Scaffold(
      backgroundColor: const Color(0xffF5F5F5),
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: const Color(0xffF5F5F5),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.black,
            size: 18,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          _exercise.name.isEmpty ? 'Exercise Detail' : _exercise.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.dmSans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Colors.black,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, bottomInset + 20),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? _TransformationErrorState(
                  error: _error!,
                  onRetry: _loadExerciseDetail,
                  compact: true,
                )
              : Column(
                  children: [
                    // Top row: Track in real time + Camera Button & Timer
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Track in real time',
                                style: GoogleFonts.dmSans(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF475569),
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: _submittingProgress
                                    ? null
                                    : _toggleExerciseView,
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF1CB85A),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.flip_camera_ios_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            _formatTime(_remainingSeconds),
                            style: GoogleFonts.dmSans(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: _remainingSeconds <= 10 && _remainingSeconds > 0
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xFF1E1E1E),
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Large flippable artwork view
                    Expanded(
                      child: Center(
                        child: GestureDetector(
                          onHorizontalDragEnd: _onHorizontalDragEnd,
                          behavior: HitTestBehavior.translucent,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: _buildFlippableExerciseView(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    // Bottom playback controls
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Skip Previous
                        IconButton(
                          iconSize: 32,
                          icon: const Icon(Icons.skip_previous_rounded),
                          color:
                              _canGoPrevious &&
                                  !_loading &&
                                  !_submittingProgress
                              ? Colors.black
                              : Colors.grey.shade400,
                          onPressed:
                              _canGoPrevious &&
                                  !_loading &&
                                  !_submittingProgress
                              ? _goToPreviousExercise
                              : null,
                        ),
                        const SizedBox(width: 24),
                        // Play/Pause Circle Button
                        GestureDetector(
                          onTap: _togglePlayPause,
                          child: Container(
                            width: 60,
                            height: 60,
                            decoration: BoxDecoration(
                              color: Colors.transparent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.black,
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              isPaused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_rounded,
                              size: 32,
                              color: Colors.black,
                            ),
                          ),
                        ),
                        const SizedBox(width: 24),
                        // Skip Next
                        IconButton(
                          iconSize: 32,
                          icon: const Icon(Icons.skip_next_rounded),
                          color: !_loading && !_submittingProgress
                              ? Colors.black
                              : Colors.grey.shade400,
                          onPressed: !_loading && !_submittingProgress
                              ? () => unawaited(_handleForwardAction())
                              : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    // Complete Workout / Complete Exercise Button
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _submittingProgress
                            ? null
                            : () => unawaited(_handlePrimaryAction()),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1CB85A),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: const Color(0xFFE2E8F0),
                          disabledForegroundColor: Colors.grey.shade500,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        child: _submittingProgress
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                _canGoNext
                                    ? 'Complete Exercise'
                                    : 'Complete Workout',
                                style: GoogleFonts.dmSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildFlippableExerciseView() {
    return AnimatedBuilder(
      animation: _flipController,
      builder: (context, child) {
        final angle = _flipController.value * math.pi;
        final isFrontVisible = angle <= (math.pi / 2);

        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.001)
            ..rotateY(angle),
          child: isFrontVisible
              ? _buildFrontExerciseFace()
              : Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()..rotateY(math.pi),
                  child: _buildBackExerciseFace(),
                ),
        );
      },
    );
  }

  Widget _buildFrontExerciseFace() {
    final mediaUrl = _exercise.thumbnailUri.trim();

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF2),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0x0A000000)),
      ),
      padding: const EdgeInsets.all(24),
      child: mediaUrl.isEmpty
          ? SvgPicture.asset('assets/images/squats.svg', fit: BoxFit.contain)
          : _NetworkSvgImage(
              imageUrl: mediaUrl,
              fit: BoxFit.contain,
              padding: EdgeInsets.zero,
            ),
    );
  }

  Widget _buildBackExerciseFace() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: SizedBox.expand(child: ExerciseMlPanel(exercise: _exercise)),
    );
  }
}

class _TransformationErrorState extends StatelessWidget {
  final TransformationException error;
  final Future<void> Function() onRetry;
  final bool compact;

  const _TransformationErrorState({
    required this.error,
    required this.onRetry,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(onRetry: onRetry);
  }
}
