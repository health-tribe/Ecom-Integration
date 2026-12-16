import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/features/transformation/ml_training/exercise_ml_panel.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';

class TransformationExercisesPage extends StatefulWidget {
  const TransformationExercisesPage({super.key});

  @override
  State<TransformationExercisesPage> createState() =>
      _TransformationExercisesPageState();
}

class _TransformationExercisesPageState
    extends State<TransformationExercisesPage> {
  bool _loading = true;
  TransformationException? _error;
  List<Exercise> _exercises = const [];

  @override
  void initState() {
    super.initState();
    _loadExercises();
  }

  Future<void> _loadExercises() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final exercises =
          await TransformationService.getExercisesFromPublicWorkouts();
      if (!mounted) {
        return;
      }
      setState(() => _exercises = exercises);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = TransformationException.fromUnexpected(
          error: error,
          operation: 'load exercises',
          endpoint: 'api/v1/workouts/browse',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.neutral100,
      appBar: AppBar(
        backgroundColor: AppColors.neutral100,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: Color(0xFF212121),
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          'Exercises',
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1F1F1F),
          ),
        ),
      ),
      body: SafeArea(top: false, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return _TransformationExercisesErrorState(
        error: _error!,
        onRetry: _loadExercises,
      );
    }

    if (_exercises.isEmpty) {
      return Center(
        child: Text(
          'No exercises found.',
          style: GoogleFonts.dmSans(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF666666),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadExercises,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        itemCount: _exercises.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          final exercise = _exercises[index];
          return _ExerciseListCard(
            exercise: exercise,
            index: index,
            onTap: () => _openExerciseMlPanel(exercise),
          );
        },
      ),
    );
  }

  void _openExerciseMlPanel(Exercise exercise) {
    final initialIndex = _exercises.indexOf(exercise);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ExerciseDetailPage(
          exercises: _exercises,
          initialIndex: initialIndex < 0 ? 0 : initialIndex,
        ),
      ),
    );
  }
}

class _ExerciseListCard extends StatelessWidget {
  final Exercise exercise;
  final int index;
  final VoidCallback onTap;

  const _ExerciseListCard({
    required this.exercise,
    required this.index,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title = exercise.name.trim().isEmpty
        ? 'Exercise ${index + 1}'
        : exercise.name.trim();
    final subtitle = _buildSubtitle(exercise);
    final setRepText = _buildSetRepText(exercise);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE8E8E8)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ExerciseThumbnail(thumbnailUri: exercise.thumbnailUri),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF222222),
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF707070),
                        ),
                      ),
                    ],
                    if (setRepText.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF9EE),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          setRepText,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1A9D50),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: Color(0xFF969696),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildSubtitle(Exercise exercise) {
    if (exercise.targetMuscle.trim().isNotEmpty &&
        exercise.equipment.trim().isNotEmpty) {
      return '${_prettyLabel(exercise.targetMuscle)} | ${exercise.equipment}';
    }
    if (exercise.targetMuscle.trim().isNotEmpty) {
      return _prettyLabel(exercise.targetMuscle);
    }
    if (exercise.equipment.trim().isNotEmpty) {
      return exercise.equipment;
    }
    if (exercise.description.trim().isNotEmpty) {
      return exercise.description.trim();
    }
    return '';
  }

  String _buildSetRepText(Exercise exercise) {
    final sets = exercise.sets > 0 ? exercise.sets : 0;
    final reps = exercise.reps > 0 ? exercise.reps : 0;
    if (sets > 0 && reps > 0) {
      return '$sets sets x $reps reps';
    }
    if (sets > 0) {
      return '$sets sets';
    }
    if (reps > 0) {
      return '$reps reps';
    }
    return '';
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

class _ExerciseThumbnail extends StatelessWidget {
  final String thumbnailUri;

  const _ExerciseThumbnail({required this.thumbnailUri});

  @override
  Widget build(BuildContext context) {
    final uri = thumbnailUri.trim();
    const fallbackAsset = 'assets/images/squats.svg';

    return Container(
      width: 58,
      height: 58,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: uri.isEmpty
          ? SvgPicture.asset(fallbackAsset, fit: BoxFit.contain)
          : _isSvgUrl(uri)
          ? SvgPicture.network(
              uri,
              fit: BoxFit.contain,
              placeholderBuilder: (_) => const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              errorBuilder: (_, __, ___) =>
                  SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
            )
          : _isLottieUrl(uri)
          ? Lottie.network(
              uri,
              fit: BoxFit.contain,
              repeat: true,
              decoder: _isDotLottieUrl(uri) ? _decodeDotLottie : null,
              errorBuilder: (_, __, ___) =>
                  SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
            )
          : Image.network(
              uri,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) =>
                  SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
            ),
    );
  }
}

String _normalizedMediaPath(String url) =>
    url.trim().toLowerCase().split('?').first;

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
      dynamic manifestJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) {
          continue;
        }

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          manifestJson ??= file;
          continue;
        }

        fallbackJson ??= file;

        if (isAnimationPath) {
          animationJson = file;
          break;
        }
      }

      animationJson ??= fallbackJson ?? manifestJson;
      return animationJson;
    },
  );
}

class _TransformationExercisesErrorState extends StatelessWidget {
  final TransformationException error;
  final Future<void> Function() onRetry;

  const _TransformationExercisesErrorState({
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(onRetry: onRetry);
  }
}

class _ExerciseMlPanelPage extends StatelessWidget {
  final Exercise exercise;

  const _ExerciseMlPanelPage({required this.exercise});

  @override
  Widget build(BuildContext context) {
    final title = exercise.name.trim().isEmpty
        ? 'Exercise'
        : exercise.name.trim();
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F4),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F4),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: Color(0xFF212121),
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.dmSans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1F1F1F),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [Expanded(child: ExerciseMlPanel(exercise: exercise))],
          ),
        ),
      ),
    );
  }
}
