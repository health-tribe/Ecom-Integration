/// Model for `GET /api/dashboard` (the fitness-focused dashboard).
///
/// This is distinct from `/api/users-v2/dashboard-summary` which is the
/// programs/appointments dashboard for paid users.
class DashboardToday {
  final double calories;
  final int workouts;
  final int minutes;

  const DashboardToday({
    required this.calories,
    required this.workouts,
    required this.minutes,
  });

  factory DashboardToday.fromJson(Map<String, dynamic> json) {
    return DashboardToday(
      calories: _doubleValue(json['calories']),
      workouts: _intValue(json['workouts']),
      minutes: _intValue(json['minutes']),
    );
  }
}

class DashboardRecentSession {
  final String id;
  final String status;
  final DateTime? completedAt;
  final int? durationSeconds;
  final double? caloriesBurned;

  const DashboardRecentSession({
    required this.id,
    required this.status,
    this.completedAt,
    this.durationSeconds,
    this.caloriesBurned,
  });

  factory DashboardRecentSession.fromJson(Map<String, dynamic> json) {
    return DashboardRecentSession(
      id: _stringValue(json['id'] ?? json['session_id']),
      status: _stringValue(json['status']).toUpperCase(),
      completedAt: _dateTimeOrNull(
        json['completed_at'] ?? json['completedAt'],
      ),
      durationSeconds: _intOrNull(
        json['duration_seconds'] ?? json['durationSeconds'],
      ),
      caloriesBurned: _doubleOrNull(
        json['calories_burned'] ?? json['caloriesBurned'],
      ),
    );
  }
}

class DashboardSummary {
  final DashboardToday today;
  final int streakDays;
  final int weeklyMinutes;
  final int activeChallengesCount;
  final List<DashboardRecentSession> recentSessions;

  const DashboardSummary({
    required this.today,
    required this.streakDays,
    required this.weeklyMinutes,
    required this.activeChallengesCount,
    required this.recentSessions,
  });

  factory DashboardSummary.fromJson(Map<String, dynamic> json) {
    final todayRaw = json['today'];
    final recentRaw = json['recent_sessions'] ?? json['recentSessions'];
    return DashboardSummary(
      today: todayRaw is Map
          ? DashboardToday.fromJson(Map<String, dynamic>.from(todayRaw))
          : const DashboardToday(calories: 0, workouts: 0, minutes: 0),
      streakDays: _intValue(json['streak_days'] ?? json['streakDays']),
      weeklyMinutes: _intValue(
        json['weekly_minutes'] ?? json['weeklyMinutes'],
      ),
      activeChallengesCount: _intValue(
        json['active_challenges_count'] ?? json['activeChallengesCount'],
      ),
      recentSessions: recentRaw is List
          ? recentRaw
              .whereType<Map>()
              .map(
                (item) => DashboardRecentSession.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const <DashboardRecentSession>[],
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

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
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
