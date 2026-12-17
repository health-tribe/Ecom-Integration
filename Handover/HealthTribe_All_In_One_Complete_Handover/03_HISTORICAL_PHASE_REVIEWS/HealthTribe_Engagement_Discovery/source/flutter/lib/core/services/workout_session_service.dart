import 'package:health_tribe_app/core/models/workout_session_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

/// Wraps the `/api/workout/*` (Workout Sessions) API documented in
/// `API.md` § Workout Sessions API.
///
/// All endpoints require Bearer auth and operate against the user's own
/// session rows. The service mirrors the static-method pattern used by
/// `TransformationService` (the existing TribeFit catalog service) so that
/// both can be composed by the workout player UI.
class WorkoutSessionService {
  static const String _basePath = 'api/workout';

  /// Start a new session for [planId] (and optionally a specific [dayId]).
  /// The server creates a `workout_sessions` row with status `ACTIVE` and
  /// returns the ordered exercise list.
  static Future<WorkoutSession> startSession({
    required String planId,
    String? dayId,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/start',
      body: <String, dynamic>{
        'plan_id': planId,
        if (dayId != null && dayId.trim().isNotEmpty) 'day_id': dayId.trim(),
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to start workout session.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid response from start session.');
    }

    return WorkoutSession.fromJson(payload);
  }

  /// Fetch the session header + ordered exercises for [sessionId].
  static Future<WorkoutSession> getSession(String sessionId) async {
    final response = await ApiService.authGet('$_basePath/$sessionId');

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load workout session.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid response from get session.');
    }

    return WorkoutSession.fromJson(payload);
  }

  /// Log per-step progress (reps/sets/weight/duration/calories).
  /// Returns the raw progress row payload (id, session_id, step_index,
  /// recorded_at) so callers can correlate optimistic UI updates.
  static Future<Map<String, dynamic>> logProgress({
    required String sessionId,
    required int stepIndex,
    String? exerciseId,
    int? repsCompleted,
    int? setsCompleted,
    double? weightKg,
    int? durationSeconds,
    double? calories,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/progress',
      body: <String, dynamic>{
        'session_id': sessionId,
        'step_index': stepIndex,
        if (exerciseId != null && exerciseId.trim().isNotEmpty)
          'exercise_id': exerciseId.trim(),
        if (repsCompleted != null) 'reps_completed': repsCompleted,
        if (setsCompleted != null) 'sets_completed': setsCompleted,
        if (weightKg != null) 'weight_kg': weightKg,
        if (durationSeconds != null) 'duration_seconds': durationSeconds,
        if (calories != null) 'calories': calories,
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to log workout progress.');
    }

    return _extractMap(response.data) ?? <String, dynamic>{};
  }

  /// Pause an ACTIVE session. Server stamps `paused_at`.
  static Future<Map<String, dynamic>> pauseSession(String sessionId) async {
    final response = await ApiService.authPost(
      '$_basePath/pause',
      body: <String, dynamic>{'session_id': sessionId},
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to pause workout session.');
    }

    return _extractMap(response.data) ?? <String, dynamic>{};
  }

  /// Resume a PAUSED session. Server adds the elapsed pause to
  /// `total_paused_seconds` and clears `paused_at`.
  static Future<Map<String, dynamic>> resumeSession(String sessionId) async {
    final response = await ApiService.authPost(
      '$_basePath/resume',
      body: <String, dynamic>{'session_id': sessionId},
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to resume workout session.');
    }

    return _extractMap(response.data) ?? <String, dynamic>{};
  }

  /// Restore the full session state — header + every progress row + the
  /// computed `next_step_index`. Used to rehydrate after a cold-open.
  static Future<WorkoutSessionRestore> restoreSession(String sessionId) async {
    final response = await ApiService.authGet('$_basePath/session/$sessionId');

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to restore workout session.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid response from restore session.');
    }

    return WorkoutSessionRestore.fromJson(payload);
  }

  /// Mark the session COMPLETED. Server computes `duration_seconds` and
  /// `calories_burned` from the progress rows.
  static Future<WorkoutSession> completeSession(String sessionId) async {
    final response = await ApiService.authPost(
      '$_basePath/complete',
      body: <String, dynamic>{'session_id': sessionId},
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to complete workout session.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid response from complete session.');
    }

    return WorkoutSession.fromJson(payload);
  }

  /// Sync session metrics into a linked challenge.
  ///
  /// Current backend behavior: if [challengeId] is omitted, response can be
  /// `NO_CHALLENGE` because the router does not auto-resolve challenge by plan.
  static Future<WorkoutChallengeUpdateResult> updateChallenge({
    required String sessionId,
    String? challengeId,
    required double calories,
    required int durationSeconds,
    int steps = 0,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/challenge-update',
      body: <String, dynamic>{
        'session_id': sessionId,
        if (challengeId != null && challengeId.trim().isNotEmpty)
          'challenge_id': challengeId.trim(),
        'calories': calories,
        'duration_seconds': durationSeconds,
        'steps': steps,
      },
    );

    if (!response.success) {
      throw Exception(
        response.error ?? 'Failed to sync challenge progress.',
      );
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid response from challenge update.');
    }

    return WorkoutChallengeUpdateResult.fromJson(payload);
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }
}
