import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';

class TransformationWorkoutDetailPage extends StatefulWidget {
  final String planId;
  final List<String> planIdCandidates;
  final String? fallbackTitle;
  final String? fallbackDescription;
  final int? fallbackDurationMins;
  final String? fallbackHeroImageUrl;

  const TransformationWorkoutDetailPage({
    super.key,
    required this.planId,
    this.planIdCandidates = const [],
    this.fallbackTitle,
    this.fallbackDescription,
    this.fallbackDurationMins,
    this.fallbackHeroImageUrl,
  });

  @override
  State<TransformationWorkoutDetailPage> createState() =>
      _TransformationWorkoutDetailPageState();
}

class _TransformationWorkoutDetailPageState
    extends State<TransformationWorkoutDetailPage> {
  WorkoutPlan? _plan;
  bool _loading = true;
  TransformationException? _error;

  @override
  void initState() {
    super.initState();
    _loadPlan();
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
    final today = _resolveTodayDay(_orderedDays(_plan?.days ?? const []));
    final appBarTitle = _resolveAppBarTitle(today);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F5F4),
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: const Color(0xFFF4F5F4),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          appBarTitle,
          style: GoogleFonts.dmSans(
            fontSize: 30,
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
                  : _buildContent(today),
            ),
            _buildBottomButton(today),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(WorkoutDay? today) {
    final title = _resolveHeading(today);
    final description = _resolveDescription(today);
    final hasLinkedPlan = _buildPlanIdCandidates().isNotEmpty;
    final imageUrl = _plan?.heroImageUri.trim().isNotEmpty == true
        ? _plan!.heroImageUri
        : (widget.fallbackHeroImageUrl ?? '');
    final exercises = today?.exercises ?? const <Exercise>[];
    final durations = _exerciseDurations(today, exercises.length);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            height: 360,
            decoration: BoxDecoration(
              color: const Color(0xFFF2EAA4),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Center(child: _HeroArtwork(imageUrl: imageUrl)),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: GoogleFonts.dmSans(
              fontSize: 33,
              height: 1,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E1E1E),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: GoogleFonts.dmSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              height: 1.35,
              color: const Color(0xFF7B7B7B),
            ),
          ),
          if (!hasLinkedPlan) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFEAEAEA)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.link_off_rounded,
                    size: 16,
                    color: Color(0xFF8A8A8A),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This workout card is available, but the API has not linked a detailed plan yet.',
                      style: GoogleFonts.dmSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF7C7C7C),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFEAEAEA)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: Color(0xFF8A8A8A),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'You can perform this exercise with or without the band '
                    'based on your comfort and performance.',
                    style: GoogleFonts.dmSans(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF7C7C7C),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            "Today's Focus",
            style: GoogleFonts.dmSans(
              fontSize: 31,
              height: 1.02,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E1E1E),
            ),
          ),
          const SizedBox(height: 12),
          if (exercises.isEmpty)
            _EmptyExerciseCard(isRestDay: today?.isRestDay ?? false)
          else
            ...List.generate(exercises.length, (index) {
              final exercise = exercises[index];
              final minutes = durations[index];
              return Padding(
                padding: EdgeInsets.only(
                  bottom: index == exercises.length - 1 ? 0 : 10,
                ),
                child: _ExerciseFocusCard(
                  index: index + 1,
                  exercise: exercise,
                  minutes: minutes,
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildBottomButton(WorkoutDay? today) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      color: const Color(0xFFF4F5F4),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _loading || _error != null
                ? null
                : () => _openTransformPage(today),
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

  void _openTransformPage(WorkoutDay? today) {
    final planCandidates = _buildPlanIdCandidates();
    if (planCandidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Detailed exercises are not available yet because this workout is not linked to a plan.',
          ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TransformPage(
          planId: planCandidates.first,
          planIdCandidates: planCandidates.skip(1).toList(),
          fallbackTitle: _resolveHeading(today),
        ),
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

  List<int> _exerciseDurations(WorkoutDay? day, int count) {
    if (count <= 0) {
      return const [];
    }
    final declaredDuration = day?.durationMins ?? 0;
    var total = declaredDuration > 0
        ? declaredDuration
        : (widget.fallbackDurationMins ?? 0);
    if (total <= 0) {
      total = (count * 4).clamp(4, 60);
    }

    final base = total ~/ count;
    final remainder = total % count;
    return List<int>.generate(count, (index) {
      final value = base + (index < remainder ? 1 : 0);
      return value <= 0 ? 1 : value;
    });
  }

  String _resolveAppBarTitle(WorkoutDay? today) {
    if (today != null && today.muscleGroup.trim().isNotEmpty) {
      return _prettyLabel(today.muscleGroup);
    }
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

    final fallbackDescription = widget.fallbackDescription?.trim() ?? '';
    if (fallbackDescription.isNotEmpty) {
      return fallbackDescription;
    }

    final muscle = today?.muscleGroup.trim() ?? '';
    if (muscle.isNotEmpty) {
      return 'Focused on ${_prettyLabel(muscle).toLowerCase()} strength and mobility.';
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
}

class _HeroArtwork extends StatelessWidget {
  final String imageUrl;

  const _HeroArtwork({required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = imageUrl.trim();

    if (trimmedUrl.isEmpty) {
      return SvgPicture.asset(
        'assets/images/Exercise.svg',
        fit: BoxFit.contain,
      );
    }

    if (trimmedUrl.toLowerCase().endsWith('.svg')) {
      return SvgPicture.network(
        trimmedUrl,
        fit: BoxFit.contain,
        placeholderBuilder: (_) =>
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final isNetwork =
        trimmedUrl.startsWith('http://') || trimmedUrl.startsWith('https://');

    return isNetwork
        ? Image.network(
            trimmedUrl,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SvgPicture.asset(
              'assets/images/Exercise.svg',
              fit: BoxFit.contain,
            ),
          )
        : Image.file(
            File(trimmedUrl),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SvgPicture.asset(
              'assets/images/Exercise.svg',
              fit: BoxFit.contain,
            ),
          );
  }
}

class _ExerciseFocusCard extends StatelessWidget {
  final int index;
  final Exercise exercise;
  final int minutes;

  const _ExerciseFocusCard({
    required this.index,
    required this.exercise,
    required this.minutes,
  });

  @override
  Widget build(BuildContext context) {
    final title = exercise.name.trim().isEmpty
        ? 'Exercise'
        : exercise.name.trim();
    final sets = exercise.sets > 0 ? exercise.sets : 3;
    final reps = exercise.reps > 0 ? exercise.reps : 12;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFF4F4F4),
            ),
            alignment: Alignment.center,
            child: Text(
              '$index',
              style: GoogleFonts.dmSans(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF8A8A8A),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF222222),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$sets sets x $reps reps',
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF8A8A8A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$minutes Min',
            style: GoogleFonts.dmSans(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF20B35B),
            ),
          ),
        ],
      ),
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
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        isRestDay
            ? 'Rest day selected. Focus on recovery and hydration.'
            : 'No exercises available for this day yet.',
        style: GoogleFonts.dmSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: const Color(0xFF777777),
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
