import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/features/transformation/transcompletepage.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TransformationOverviewPage extends StatefulWidget {
  final String planId;
  final List<String> planIdCandidates;
  final String? fallbackTitle;
  final String? fallbackDescription;
  final int? fallbackDurationMins;
  final String? fallbackHeroImageUrl;

  const TransformationOverviewPage({
    super.key,
    required this.planId,
    this.planIdCandidates = const [],
    this.fallbackTitle,
    this.fallbackDescription,
    this.fallbackDurationMins,
    this.fallbackHeroImageUrl,
  });

  @override
  State<TransformationOverviewPage> createState() =>
      _TransformationOverviewPageState();
}

class _TransformationOverviewPageState
    extends State<TransformationOverviewPage> {
  WorkoutPlan? _plan;
  bool _loading = true;
  TransformationException? _error;
  int? _selectedDayIndex;
  final Set<String> _completedDayIds = <String>{};

  @override
  void initState() {
    super.initState();
    _loadPlan();
    _loadCompletedDayIds();
  }

  Future<void> _loadCompletedDayIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final completed = prefs.getStringList('completed_workout_days_v1') ?? [];
      if (mounted) {
        setState(() {
          _completedDayIds.clear();
          _completedDayIds.addAll(completed);
        });
      }
    } catch (_) {}
  }

  Future<void> _refreshCompletedDaysAndSelectNext(int completedDayIndex) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final completed = prefs.getStringList('completed_workout_days_v1') ?? [];
      if (!mounted) {
        return;
      }

      setState(() {
        _completedDayIds
          ..clear()
          ..addAll(completed);
        _selectedDayIndex = _nextSelectableDayIndexAfter(completedDayIndex);
      });
    } catch (_) {
      await _loadCompletedDayIds();
    }
  }

  Future<void> _loadPlan() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final planCandidates = _buildPlanIdCandidates();
    if (planCandidates.isEmpty) {
      setState(() {
        _plan = null;
        _error = null;
        _loading = false;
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
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('last_active_plan_id_v1', localPlan.id);
            } catch (_) {}
            return;
          }

          WorkoutPlan? plan;
          try {
            plan = await TransformationService.getPlanDetail(candidate);
          } catch (apiError) {
            try {
              final customPlans = await TransformationService.getUserCustomPlans();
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
          if (plan != null) {
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('last_active_plan_id_v1', plan.id);
            } catch (_) {}
          }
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
        setState(() => _loading = false);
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
      return error.message.toLowerCase().contains('valid uuid plan id');
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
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
          _resolvePlanTitle(),
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E1E1E),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _TransformationErrorState(
                      error: _error!,
                      onRetry: _loadPlan,
                    )
                  : _buildContent(),
            ),
            // _buildBottomButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final orderedDays = _orderedDays(_plan?.days ?? const []);
    final dayCards = orderedDays.isEmpty ? [_buildFallbackDay()] : orderedDays;
    final selectedDayIndex =
        _selectedDayIndex ?? _firstUncompletedDayIndex(dayCards);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...List.generate(dayCards.length, (index) {
            final day = dayCards[index];
            final isCompleted = _isDayCompleted(day);
            return _TimelineDayCard(
              day: day,
              title: _timelineTitle(day),
              isSelected: selectedDayIndex == index,
              isCompleted: isCompleted,
              onTap: () => _openTransformPageForDay(day, index),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildBottomButton() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      color: const Color(0xFFF7F7F4),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _loading || _error != null ? null : _openTransformPage,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1CB85A),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: Text(
              'Start Now',
              style: GoogleFonts.dmSans(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openTransformPage() {
    final orderedDays = _orderedDays(_plan?.days ?? const []);
    final today = _resolveTodayDay(orderedDays) ?? _buildFallbackDay();
    final todayIndex = orderedDays.indexOf(today);
    final resolvedTodayIndex = todayIndex >= 0 ? todayIndex : 0;
    final planCandidates = _buildPlanIdCandidates();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TransformPage(
          planId: planCandidates.isEmpty ? '' : planCandidates.first,
          planIdCandidates: planCandidates.isEmpty
              ? const []
              : planCandidates.skip(1).toList(),
          fallbackTitle: _timelineTitle(today),
          initialDayNumber: today.dayNumber > 0 ? today.dayNumber : null,
          initialDayIndex: resolvedTodayIndex,
        ),
      ),
    );
  }

  void _openTransformPageForDay(WorkoutDay day, int dayIndex) {
    setState(() => _selectedDayIndex = dayIndex);
    if (day.isRestDay) {
      _openRestDayCompletion(day, dayIndex);
      return;
    }

    final planCandidates = _buildPlanIdCandidates();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TransformPage(
          planId: planCandidates.isEmpty ? '' : planCandidates.first,
          planIdCandidates: planCandidates.isEmpty
              ? const []
              : planCandidates.skip(1).toList(),
          fallbackTitle: _timelineTitle(day),
          initialDayNumber: day.dayNumber > 0 ? day.dayNumber : null,
          initialDayIndex: dayIndex,
        ),
      ),
    ).then((_) {
      _refreshCompletedDaysAndSelectNext(dayIndex);
    });
  }

  Future<void> _openRestDayCompletion(WorkoutDay day, int dayIndex) async {
    await _markDayCompleted(day);
    if (!mounted) {
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const TransformationCompletePage(restDayMode: true),
      ),
    );

    if (mounted) {
      await _refreshCompletedDaysAndSelectNext(dayIndex);
    }
  }

  Future<void> _markDayCompleted(WorkoutDay day) async {
    final dayId = day.id.trim();
    final completionKey = _completionKeyForDay(day);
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

  int _nextSelectableDayIndexAfter(int currentIndex) {
    final orderedDays = _orderedDays(_plan?.days ?? const []);
    if (orderedDays.isEmpty) {
      return currentIndex;
    }

    final currentDay = currentIndex >= 0 && currentIndex < orderedDays.length
        ? orderedDays[currentIndex]
        : null;
    if (currentDay == null || !_isDayCompleted(currentDay)) {
      return currentIndex;
    }

    for (var index = currentIndex + 1; index < orderedDays.length; index++) {
      final day = orderedDays[index];
      if (!_isDayCompleted(day)) {
        return index;
      }
    }

    return currentIndex.clamp(0, orderedDays.length - 1).toInt();
  }

  int _firstUncompletedDayIndex(List<WorkoutDay> days) {
    for (var index = 0; index < days.length; index++) {
      if (!_isDayCompleted(days[index])) {
        return index;
      }
    }
    return days.isEmpty ? 0 : days.length - 1;
  }

  bool _isDayCompleted(WorkoutDay day) {
    final dayId = day.id.trim();
    return (dayId.isNotEmpty && _completedDayIds.contains(dayId)) ||
        _completedDayIds.contains(_completionKeyForDay(day));
  }

  String _completionKeyForDay(WorkoutDay day) {
    final planId = (_plan?.id.trim().isNotEmpty ?? false)
        ? _plan!.id.trim()
        : (_buildPlanIdCandidates().isEmpty
              ? ''
              : _buildPlanIdCandidates().first);
    if (planId.isEmpty || day.dayNumber <= 0) {
      return '';
    }
    return 'plan:$planId:day:${day.dayNumber}';
  }

  String _resolvePlanTitle() {
    final title = _plan?.title.trim() ?? '';
    if (title.isNotEmpty) {
      return title;
    }
    final fallback = widget.fallbackTitle?.trim() ?? '';
    if (fallback.isNotEmpty) {
      return fallback;
    }
    return 'Workout';
  }

  String _resolvePlanDescription() {
    final description = _plan?.description.trim() ?? '';
    if (description.isNotEmpty) {
      return description;
    }
    final fallback = widget.fallbackDescription?.trim() ?? '';
    if (fallback.isNotEmpty) {
      return fallback;
    }
    return 'A structured weekly progression for building foundation and mobility.';
  }

  WorkoutDay _buildFallbackDay() {
    return WorkoutDay(
      id: '',
      dayNumber: 1,
      label: widget.fallbackTitle?.trim().isNotEmpty == true
          ? widget.fallbackTitle!.trim()
          : 'Today',
      muscleGroup: '',
      durationMins: widget.fallbackDurationMins ?? 20,
      isRestDay: false,
      exercises: const [],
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

  String _timelineDayLabel(WorkoutDay day, int index) {
    final dayNumber = day.dayNumber > 0 ? day.dayNumber : index + 1;
    return 'DAY $dayNumber';
  }

  String _timelineTitle(WorkoutDay day) {
    if (day.isRestDay) {
      return 'Rest Day';
    }
    final label = day.label.trim();
    if (label.isNotEmpty && !_isGenericDayLabel(label)) {
      return label;
    }
    final muscle = day.muscleGroup.trim();
    if (muscle.isNotEmpty) {
      return '${_prettyLabel(muscle)} Focus';
    }
    return 'Workout Focus';
  }

  String _timelineSubtitle(WorkoutDay day) {
    if (day.isRestDay) {
      return 'you deserve it .';
    }
    final firstExercise = day.exercises.isNotEmpty ? day.exercises.first : null;
    if (firstExercise != null && firstExercise.description.trim().isNotEmpty) {
      return firstExercise.description.trim();
    }
    if (day.exercises.isNotEmpty) {
      return 'Build strength with today\'s guided workout.';
    }
    final fallback = widget.fallbackDescription?.trim() ?? '';
    if (fallback.isNotEmpty) {
      return fallback;
    }
    return 'Light daily movement for consistency and recovery.';
  }

  int _timelineDuration(WorkoutDay day) {
    if (day.durationMins > 0) {
      return day.durationMins;
    }
    return widget.fallbackDurationMins ?? 20;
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
}

class _TimelineDayCard extends StatelessWidget {
  final WorkoutDay day;
  final String title;
  final bool isSelected;
  final bool isCompleted;
  final VoidCallback onTap;

  const _TimelineDayCard({
    required this.day,
    required this.title,
    required this.isSelected,
    required this.isCompleted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (day.isRestDay) {
      final cardBgColor = isCompleted ? const Color(0xFFE3F2EA) : const Color(0xFFEAEAEA);
      final titleColor = isCompleted ? const Color(0xFF14AE5C) : const Color(0xFF1E1E1E);
      final borderColor = isSelected ? const Color(0xFF1E1E1E) : Colors.transparent;

      return GestureDetector(
        onTap: onTap,
        child: Container(
          height: 95,
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: cardBgColor,
            borderRadius: BorderRadius.circular(24),
            border: isCompleted
                ? null
                : Border.all(
                    color: borderColor,
                    width: isSelected ? 1.8 : 0,
                  ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Left: Title and Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Rest Day',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'you deserve it .',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isCompleted ? const Color(0xFF64748B) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              // Middle: Smiley face
              Align(
                alignment: Alignment.center,
                child: Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: SizedBox(
                    width: 60,
                    height: 50,
                    child: SvgPicture.asset(
                      'assets/images/Sleeep.svg',
                      fit: BoxFit.contain,
                      colorFilter: isCompleted
                          ? null
                          : const ColorFilter.mode(Color(0xFF94A3B8), BlendMode.srcIn),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              // Right: Day number or completed status
              Align(
                alignment: Alignment.center,
                child: isCompleted
                    ? const _CompletedDayStatus()
                    : Text(
                        'Day ${day.dayNumber}',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF1E1E1E),
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    }

    final minutes = day.durationMins > 0 ? day.durationMins : 20;
    final exerciseCount = day.exercises.length;

    final cardBgColor = isCompleted ? const Color(0xFFE3F2EA) : Colors.white;
    final titleColor = isCompleted ? const Color(0xFF14AE5C) : const Color(0xFF1E1E1E);
    final borderColor = isCompleted
        ? Colors.transparent
        : (isSelected ? const Color(0xFF1E1E1E) : const Color(0xFFE2E8F0));
    final borderWidth = isCompleted ? 0.0 : (isSelected ? 1.8 : 1.2);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 95,
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(24),
          border: isCompleted
              ? null
              : Border.all(
                  color: borderColor,
                  width: borderWidth,
                ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Left: Title and Metrics row
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: _DayMetric(
                          icon: Icons.fitness_center_rounded,
                          label: '$exerciseCount Exercises',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: _DayMetric(
                          icon: Icons.access_time_rounded,
                          label: '$minutes minutes',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // Right: Day number or Completed checkmark
            Align(
              alignment: Alignment.center,
              child: isCompleted
                  ? const _CompletedDayStatus()
                  : Text(
                      'Day ${day.dayNumber}',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF1E1E1E),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayMetric extends StatelessWidget {
  final IconData icon;
  final String label;

  const _DayMetric({
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 16,
          color: const Color(0xFF64748B),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF64748B),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompletedDayStatus extends StatelessWidget {
  const _CompletedDayStatus();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Completed',
          style: GoogleFonts.dmSans(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF14AE5C),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 28,
          height: 28,
          child: Lottie.asset(
            'assets/animations/Success Checkmark.json',
            repeat: false,
            fit: BoxFit.contain,
          ),
        ),
      ],
    );
  }
}

class _HeroArtwork extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;
  final EdgeInsetsGeometry padding;

  const _HeroArtwork({
    required this.imageUrl,
    this.fit = BoxFit.contain,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = imageUrl.trim();

    if (trimmedUrl.isEmpty) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: SvgPicture.asset(
            'assets/images/Exercise.svg',
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    if (trimmedUrl.toLowerCase().endsWith('.svg')) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: SizedBox.expand(
            child: FittedBox(
              fit: fit,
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
      );
    }

    final isNetwork =
        trimmedUrl.startsWith('http://') || trimmedUrl.startsWith('https://');

    return SizedBox.expand(
      child: Padding(
        padding: padding,
        child: FittedBox(
          fit: fit,
          child: isNetwork
              ? Image.network(
                  trimmedUrl,
                  filterQuality: FilterQuality.high,
                  errorBuilder: (_, __, ___) => SvgPicture.asset(
                    'assets/images/Exercise.svg',
                    fit: BoxFit.contain,
                  ),
                )
              : Image.file(
                  File(trimmedUrl),
                  filterQuality: FilterQuality.high,
                  errorBuilder: (_, __, ___) => SvgPicture.asset(
                    'assets/images/Exercise.svg',
                    fit: BoxFit.contain,
                  ),
                ),
        ),
      ),
    );
  }
}

class _TransformationErrorState extends StatelessWidget {
  final TransformationException error;
  final Future<void> Function() onRetry;

  const _TransformationErrorState({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(onRetry: onRetry);
  }
}
