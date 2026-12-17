/// Models for the `/api/workout/*` (Workout Sessions) API.
///
/// Documented in `API.md` § Workout Sessions API. These models represent the
/// session lifecycle: ACTIVE -> PAUSED -> ACTIVE -> COMPLETED (or ABORTED).

enum WorkoutSessionStatus {
  active('ACTIVE'),
  paused('PAUSED'),
  completed('COMPLETED'),
  aborted('ABORTED');

  const WorkoutSessionStatus(this.apiValue);

  final String apiValue;

  static WorkoutSessionStatus fromApi(dynamic value) {
    final normalized = value?.toString().trim().toUpperCase() ?? '';
    for (final status in WorkoutSessionStatus.values) {
      if (status.apiValue == normalized) {
        return status;
      }
    }
    return WorkoutSessionStatus.active;
  }
}

/// Single ordered exercise inside a session payload.
///
/// Server returns `{ id, name, reps, sets, thumbnail_uri }` for each step.
/// We deliberately keep this minimal (instead of reusing `Exercise` from
/// `workout_model.dart`) because the session payload is intentionally a
/// thin slice optimized for the player UI.
class ExerciseStep {
  final String id;
  final String name;
  final int reps;
  final int sets;
  final String thumbnailUri;

  const ExerciseStep({
    required this.id,
    required this.name,
    required this.reps,
    required this.sets,
    required this.thumbnailUri,
  });

  factory ExerciseStep.fromJson(Map<String, dynamic> json) {
    return ExerciseStep(
      id: _stringValue(json['id'] ?? json['uuid'] ?? json['exercise_id']),
      name: _stringValue(json['name'] ?? json['title']),
      reps: _intValue(json['reps']),
      sets: _intValue(json['sets']),
      thumbnailUri: _stringValue(
        json['thumbnail_uri'] ??
            json['thumbnailUri'] ??
            json['thumbnail_url'] ??
            json['image_url'],
      ),
    );
  }
}

/// Session header + ordered exercises.
class WorkoutSession {
  final String id;
  final WorkoutSessionStatus status;
  final DateTime? startedAt;
  final String planId;
  final String dayId;
  final List<ExerciseStep> exercises;
  final DateTime? pausedAt;
  final int totalPausedSeconds;
  final DateTime? completedAt;
  final int? durationSeconds;
  final double? caloriesBurned;
  final int? exercisesCompleted;

  const WorkoutSession({
    required this.id,
    required this.status,
    required this.startedAt,
    required this.planId,
    required this.dayId,
    required this.exercises,
    this.pausedAt,
    this.totalPausedSeconds = 0,
    this.completedAt,
    this.durationSeconds,
    this.caloriesBurned,
    this.exercisesCompleted,
  });

  factory WorkoutSession.fromJson(Map<String, dynamic> json) {
    final exercisesRaw = json['exercises'];
    return WorkoutSession(
      id: _stringValue(
        json['id'] ?? json['session_id'] ?? json['sessionId'] ?? json['uuid'],
      ),
      status: WorkoutSessionStatus.fromApi(json['status']),
      startedAt: _dateTimeOrNull(json['started_at'] ?? json['startedAt']),
      planId: _stringValue(json['plan_id'] ?? json['planId']),
      dayId: _stringValue(json['day_id'] ?? json['dayId']),
      exercises: exercisesRaw is List
          ? exercisesRaw
              .whereType<Map>()
              .map((item) => ExerciseStep.fromJson(Map<String, dynamic>.from(item)))
              .toList()
          : const <ExerciseStep>[],
      pausedAt: _dateTimeOrNull(json['paused_at'] ?? json['pausedAt']),
      totalPausedSeconds: _intValue(
        json['total_paused_seconds'] ?? json['totalPausedSeconds'],
      ),
      completedAt: _dateTimeOrNull(
        json['completed_at'] ?? json['completedAt'],
      ),
      durationSeconds: _intOrNull(
        json['duration_seconds'] ?? json['durationSeconds'],
      ),
      caloriesBurned: _doubleOrNull(
        json['calories_burned'] ?? json['caloriesBurned'],
      ),
      exercisesCompleted: _intOrNull(
        json['exercises_completed'] ?? json['exercisesCompleted'],
      ),
    );
  }
}

/// One row from the `workout_session_progress` table.
class WorkoutProgressEntry {
  final String id;
  final String sessionId;
  final int stepIndex;
  final String exerciseId;
  final int? repsCompleted;
  final int? setsCompleted;
  final double? weightKg;
  final int? durationSeconds;
  final double? calories;
  final DateTime? recordedAt;

  const WorkoutProgressEntry({
    required this.id,
    required this.sessionId,
    required this.stepIndex,
    required this.exerciseId,
    this.repsCompleted,
    this.setsCompleted,
    this.weightKg,
    this.durationSeconds,
    this.calories,
    this.recordedAt,
  });

  factory WorkoutProgressEntry.fromJson(Map<String, dynamic> json) {
    return WorkoutProgressEntry(
      id: _stringValue(json['id'] ?? json['uuid']),
      sessionId: _stringValue(json['session_id'] ?? json['sessionId']),
      stepIndex: _intValue(json['step_index'] ?? json['stepIndex']),
      exerciseId: _stringValue(json['exercise_id'] ?? json['exerciseId']),
      repsCompleted: _intOrNull(
        json['reps_completed'] ?? json['repsCompleted'],
      ),
      setsCompleted: _intOrNull(
        json['sets_completed'] ?? json['setsCompleted'],
      ),
      weightKg: _doubleOrNull(json['weight_kg'] ?? json['weightKg']),
      durationSeconds: _intOrNull(
        json['duration_seconds'] ?? json['durationSeconds'],
      ),
      calories: _doubleOrNull(json['calories']),
      recordedAt: _dateTimeOrNull(
        json['recorded_at'] ?? json['recordedAt'],
      ),
    );
  }
}

/// Composite payload returned by `GET /api/workout/session/{session_id}`.
class WorkoutSessionRestore {
  final WorkoutSession session;
  final List<WorkoutProgressEntry> progress;
  final int nextStepIndex;

  const WorkoutSessionRestore({
    required this.session,
    required this.progress,
    required this.nextStepIndex,
  });

  factory WorkoutSessionRestore.fromJson(Map<String, dynamic> json) {
    final sessionRaw = json['session'];
    final progressRaw = json['progress'];
    return WorkoutSessionRestore(
      session: sessionRaw is Map
          ? WorkoutSession.fromJson(Map<String, dynamic>.from(sessionRaw))
          : WorkoutSession.fromJson(json),
      progress: progressRaw is List
          ? progressRaw
              .whereType<Map>()
              .map(
                (item) => WorkoutProgressEntry.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const <WorkoutProgressEntry>[],
      nextStepIndex: _intValue(
        json['next_step_index'] ?? json['nextStepIndex'],
      ),
    );
  }
}

/// Result of `POST /api/workout/challenge-update`.
class WorkoutChallengeUpdateResult {
  final String challengeId;
  final double myProgress;
  final String status;

  const WorkoutChallengeUpdateResult({
    required this.challengeId,
    required this.myProgress,
    required this.status,
  });

  factory WorkoutChallengeUpdateResult.fromJson(Map<String, dynamic> json) {
    return WorkoutChallengeUpdateResult(
      challengeId: _stringValue(json['challenge_id'] ?? json['challengeId']),
      myProgress: _doubleOrNull(json['my_progress'] ?? json['myProgress']) ?? 0,
      status: _stringValue(json['status']),
    );
  }
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _intOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

double? _doubleOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

DateTime? _dateTimeOrNull(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}
