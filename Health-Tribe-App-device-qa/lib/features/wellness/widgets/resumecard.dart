import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/dashboard_summary_model.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/models/workout_session_model.dart';
import 'package:health_tribe_app/core/services/dashboard_service.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/core/services/workout_session_service.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _transformWorkoutSessionCacheKey = 'transform_workout_session_v1';

class ResumeCard extends StatefulWidget {
  final bool enabled;

  /// Optional hint from parent. The card still validates via API/cache
  /// before rendering a resumable session.
  final bool hasInProgressSession;
  final bool showFallbackWhenNoSession;

  const ResumeCard({
    super.key,
    this.enabled = true,
    this.hasInProgressSession = false,
    this.showFallbackWhenNoSession = false,
  });

  @override
  State<ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<ResumeCard> {
  bool _loading = true;
  _ResumeWorkoutData? _resumeData;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      _loadResumeData();
    } else {
      _loading = false;
    }
  }

  @override
  void didUpdateWidget(covariant ResumeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.enabled != widget.enabled ||
            oldWidget.hasInProgressSession != widget.hasInProgressSession ||
            oldWidget.showFallbackWhenNoSession !=
                widget.showFallbackWhenNoSession) &&
        widget.enabled) {
      _loadResumeData();
      return;
    }

    if (!widget.enabled) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _resumeData = null;
      });
    }
  }

  Future<void> _loadResumeData() async {
    if (!widget.enabled) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _resumeData = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _resumeData = null;
    });

    try {
      final candidateSessionIds = await _resolveCandidateSessionIds();
      _ResumeWorkoutData? resolvedData;

      if (candidateSessionIds.isNotEmpty) {
        for (final sessionId in candidateSessionIds) {
          final maybeData = await _buildResumeDataFromSession(sessionId);
          if (maybeData != null) {
            resolvedData = maybeData;
            break;
          }
        }
      }

      if (resolvedData == null) {
        resolvedData = await _buildResumeDataFromLastActivePlan();
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _resumeData = resolvedData;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _resumeData = null;
      });
    }
  }

  Future<List<String>> _resolveCandidateSessionIds() async {
    final ids = <String>[];
    final seen = <String>{};
    void addId(String rawId) {
      final id = rawId.trim();
      if (id.isEmpty) {
        return;
      }
      final key = id.toLowerCase();
      if (seen.add(key)) {
        ids.add(id);
      }
    }

    try {
      final summary = await DashboardService.getSummary();
      final primary = _pickResumeSession(summary.recentSessions);
      if (primary != null) {
        addId(primary.id);
      }
      for (final session in summary.recentSessions) {
        final status = session.status.trim().toUpperCase();
        if (status == 'ACTIVE' || status == 'PAUSED') {
          addId(session.id);
        }
      }
    } catch (_) {
      // Ignore dashboard failure and fallback to cached session id.
    }

    final cached = await _readCachedSessionId();
    if (cached != null) {
      addId(cached);
    }

    return ids;
  }

  Future<String?> _readCachedSessionId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_transformWorkoutSessionCacheKey);
      if (raw == null || raw.trim().isEmpty) {
        return null;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final map = Map<String, dynamic>.from(decoded);
      final sessionId = (map['session_id'] ?? '').toString().trim();
      return sessionId.isEmpty ? null : sessionId;
    } catch (_) {
      return null;
    }
  }

  Future<_ResumeWorkoutData?> _buildResumeDataFromSession(
    String sessionId,
  ) async {
    final restore = await WorkoutSessionService.restoreSession(sessionId);
    final session = restore.session;
    final status = session.status;
    if (status != WorkoutSessionStatus.active &&
        status != WorkoutSessionStatus.paused) {
      return null;
    }

    final planId = session.planId.trim();
    if (planId.isEmpty) {
      return null;
    }

    final plan = await TransformationService.getPlanDetail(planId);
    final orderedDays = _orderedDays(plan.days);
    final resolvedDay = _resolveDay(orderedDays: orderedDays, session: session);
    if (resolvedDay == null) {
      return null;
    }

    final dayIndex = orderedDays.indexOf(resolvedDay);
    final plannedWorkoutDays = _plannedWorkoutDays(orderedDays);
    final workoutDayIndex = plannedWorkoutDays.indexOf(resolvedDay);
    final completedStepCount = restore.progress
        .map((entry) => entry.stepIndex)
        .where((index) => index >= 0)
        .toSet()
        .length;
    final totalStepCount = math.max(
      resolvedDay.exercises.length,
      session.exercises.length,
    );
    if (totalStepCount <= 0) {
      return null;
    }
    if (completedStepCount >= totalStepCount) {
      return null;
    }
    final progressPercent = ((completedStepCount / totalStepCount) * 100)
        .round()
        .clamp(0, 100);
    final dayNumber = workoutDayIndex >= 0
        ? workoutDayIndex + 1
        : (resolvedDay.dayNumber > 0
              ? resolvedDay.dayNumber
              : (dayIndex >= 0 ? dayIndex + 1 : 1));
    final totalDays = plannedWorkoutDays.isNotEmpty
        ? plannedWorkoutDays.length
        : (orderedDays.isNotEmpty ? orderedDays.length : 7);
    final dayFocus = _resolveFocusLabel(resolvedDay);

    return _ResumeWorkoutData(
      sessionId: session.id,
      planId: planId,
      dayId: resolvedDay.id.trim(),
      status: session.status.apiValue,
      dayNumber: dayNumber,
      totalDays: totalDays,
      dayIndex: dayIndex >= 0 ? dayIndex : 0,
      dayFocusLabel: dayFocus,
      progressPercent: progressPercent,
      planTitle: plan.title,
      heroImageUrl: plan.heroImageUri,
    );
  }

  List<WorkoutDay> _plannedWorkoutDays(List<WorkoutDay> orderedDays) {
    final nonRestWithExercises = orderedDays
        .where((day) => !day.isRestDay && day.exercises.isNotEmpty)
        .toList();
    if (nonRestWithExercises.isNotEmpty) {
      return nonRestWithExercises;
    }

    final nonRest = orderedDays.where((day) => !day.isRestDay).toList();
    if (nonRest.isNotEmpty) {
      return nonRest;
    }

    return orderedDays;
  }

  DashboardRecentSession? _pickResumeSession(
    List<DashboardRecentSession> sessions,
  ) {
    for (final session in sessions) {
      if (session.id.trim().isEmpty) {
        continue;
      }
      final status = session.status.trim().toUpperCase();
      if (status == 'ACTIVE' || status == 'PAUSED') {
        return session;
      }
    }
    return null;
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

  WorkoutDay? _resolveDay({
    required List<WorkoutDay> orderedDays,
    required WorkoutSession session,
  }) {
    if (orderedDays.isEmpty) {
      return null;
    }

    final sessionDayId = session.dayId.trim();
    if (sessionDayId.isNotEmpty) {
      for (final day in orderedDays) {
        if (day.id.trim().isNotEmpty &&
            day.id.trim().toLowerCase() == sessionDayId.toLowerCase()) {
          return day;
        }
      }
    }

    for (final day in orderedDays) {
      if (!day.isRestDay && day.exercises.isNotEmpty) {
        return day;
      }
    }
    for (final day in orderedDays) {
      if (!day.isRestDay) {
        return day;
      }
    }
    return orderedDays.first;
  }

  String _resolveFocusLabel(WorkoutDay day) {
    final muscle = day.muscleGroup.trim();
    if (muscle.isNotEmpty) {
      return _prettyLabel(muscle);
    }
    final label = day.label.trim();
    if (label.isNotEmpty && !_isGenericDayLabel(label)) {
      return label;
    }
    return 'Workout';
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

  Future<_ResumeWorkoutData?> _buildResumeDataFromLastActivePlan() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastActivePlanId =
          prefs.getString('last_active_plan_id_v1')?.trim() ?? '';
      if (lastActivePlanId.isEmpty) {
        return null;
      }

      final plan = await TransformationService.getPlanDetail(lastActivePlanId);
      final orderedDays = _orderedDays(plan.days);
      if (orderedDays.isEmpty) {
        return null;
      }

      final plannedWorkoutDays = _plannedWorkoutDays(orderedDays);
      final completedDayIds =
          prefs.getStringList('completed_workout_days_v1') ?? [];

      final completedCount = plannedWorkoutDays
          .where((day) => completedDayIds.contains(day.id.trim()))
          .length;
      final totalDays = plannedWorkoutDays.isNotEmpty
          ? plannedWorkoutDays.length
          : (orderedDays.isNotEmpty ? orderedDays.length : 7);

      if (completedCount <= 0 || completedCount >= totalDays) {
        return null;
      }

      final progressPercent = ((completedCount / totalDays) * 100)
          .round()
          .clamp(0, 100);
      final dayNumber = completedCount;
      final dayIndex = completedCount < orderedDays.length ? completedCount : 0;
      final resolvedDay = dayIndex < orderedDays.length
          ? orderedDays[dayIndex]
          : orderedDays.first;
      final dayFocus = _resolveFocusLabel(resolvedDay);

      return _ResumeWorkoutData(
        sessionId: '',
        planId: lastActivePlanId,
        dayId: resolvedDay.id.trim(),
        status: '',
        dayNumber: dayNumber,
        totalDays: totalDays,
        dayIndex: dayIndex,
        dayFocusLabel: dayFocus,
        progressPercent: progressPercent,
        planTitle: plan.title,
        heroImageUrl: plan.heroImageUri,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _onResumeTap() async {
    final data = _resumeData;
    if (data == null) {
      return;
    }

    if (data.sessionId.isNotEmpty) {
      await _cacheTransformSession(data);
      try {
        await WorkoutSessionService.resumeSession(data.sessionId);
      } catch (_) {
        // Session may already be ACTIVE; navigation can continue.
      }
    } else {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_transformWorkoutSessionCacheKey);
      } catch (_) {}
    }

    if (!mounted) {
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TransformPage(
          planId: data.planId,
          fallbackTitle: data.dayFocusLabel,
          initialDayNumber: data.sessionId.isEmpty ? null : data.dayNumber,
          initialDayIndex: data.dayIndex,
        ),
      ),
    );

    if (!mounted) {
      return;
    }
    await _loadResumeData();
  }

  Future<void> _cacheTransformSession(_ResumeWorkoutData data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _transformWorkoutSessionCacheKey,
      jsonEncode({
        'session_id': data.sessionId,
        'plan_id': data.planId,
        'day_id': data.dayId,
        'status': data.status,
      }),
    );
  }

  static const _illustrations = <String>[
    'assets/images/trans1.svg',
    'assets/images/trans2.svg',
    'assets/images/trans3.svg',
    'assets/images/trans4.svg',
  ];

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return const SizedBox.shrink();
    }
    if (_loading && !widget.showFallbackWhenNoSession) {
      return const SizedBox.shrink();
    }
    final data =
        _resumeData ??
        (widget.showFallbackWhenNoSession
            ? const _ResumeWorkoutData(
                sessionId: '',
                planId: '',
                dayId: '',
                status: '',
                dayNumber: 1,
                totalDays: 7,
                dayIndex: 0,
                dayFocusLabel: 'Upper Body',
                progressPercent: 10,
                planTitle: 'Beginner workout',
                heroImageUrl: '',
              )
            : null);
    if (data == null) {
      return const SizedBox.shrink();
    }

    final illustration = _illustrations[data.dayIndex % _illustrations.length];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Ongoing workouts',
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF202020),
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 10),
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: _onResumeTap,
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: const Color(0xFFFFF4AE),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0x14000000)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top half: Illustration + Title
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    child: Row(
                      children: [
                        // Left: Illustration Box
                        SizedBox(
                          width: 70,
                          height: 50,
                          child: _TransformationArtwork(
                            imageUrl: data.heroImageUrl,
                            fallbackAsset: illustration,
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Right: Title
                        Expanded(
                          child: Text(
                            data.planTitle.isEmpty
                                ? 'Workout Plan'
                                : data.planTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF202020),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Bottom half: Progress bar (White container)
                  Container(
                    width: double.infinity,
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Progress',
                              style: GoogleFonts.dmSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF202020),
                              ),
                            ),
                            Text(
                              '${data.dayNumber} of ${data.totalDays} Day',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF25C46A),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: data.progressPercent / 100,
                            minHeight: 6,
                            backgroundColor: const Color(0xFFEAEAEA),
                            color: const Color(0xFF25C46A),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ResumeWorkoutData {
  final String sessionId;
  final String planId;
  final String dayId;
  final String status;
  final int dayNumber;
  final int totalDays;
  final int dayIndex;
  final String dayFocusLabel;
  final int progressPercent;
  final String planTitle;
  final String heroImageUrl;

  const _ResumeWorkoutData({
    required this.sessionId,
    required this.planId,
    required this.dayId,
    required this.status,
    required this.dayNumber,
    required this.totalDays,
    required this.dayIndex,
    required this.dayFocusLabel,
    required this.progressPercent,
    required this.planTitle,
    required this.heroImageUrl,
  });
}

class _TransformationArtwork extends StatelessWidget {
  final String imageUrl;
  final String fallbackAsset;
  final BoxFit fit;
  final EdgeInsetsGeometry padding;
  final Alignment alignment;

  const _TransformationArtwork({
    required this.imageUrl,
    required this.fallbackAsset,
    this.fit = BoxFit.contain,
    this.padding = EdgeInsets.zero,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = imageUrl.trim();

    if (trimmedUrl.isEmpty) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
        ),
      );
    }

    if (trimmedUrl.toLowerCase().endsWith('.svg')) {
      return SizedBox.expand(
        child: ClipRect(
          child: Padding(
            padding: padding,
            child: SizedBox.expand(
              child: FittedBox(
                fit: fit,
                alignment: alignment,
                child: SvgPicture.network(
                  trimmedUrl,
                  fit: BoxFit.fill,
                  placeholderBuilder: (_) => const SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox.expand(
      child: Padding(
        padding: padding,
        child: FittedBox(
          fit: fit,
          alignment: alignment,
          child: Image.network(
            trimmedUrl,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) =>
                SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}
