import 'dart:convert';

import 'package:health_tribe_app/core/database/garden_stats_local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GardenSession {
  final int id;
  final String date;
  final String context;
  final String emotion;
  final List<String> thoughts;

  const GardenSession({
    required this.id,
    required this.date,
    required this.context,
    required this.emotion,
    required this.thoughts,
  });

  factory GardenSession.fromJson(Map<String, dynamic> json) {
    final thoughtsRaw = json['thoughts'];
    return GardenSession(
      id: _intValue(json['id']),
      date: _stringValue(json['date']),
      context: _stringValue(json['context']),
      emotion: _stringValue(json['emotion']),
      thoughts: thoughtsRaw is List
          ? thoughtsRaw.map((item) => item.toString()).toList(growable: false)
          : const <String>[],
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'date': date,
      'context': context,
      'emotion': emotion,
      'thoughts': thoughts,
    };
  }
}

class GardenStats {
  final int totalSessions;
  final int currentStreak;
  final String? lastSessionDate;
  final int treesPlanted;
  final List<GardenSession> sessions;

  const GardenStats({
    required this.totalSessions,
    required this.currentStreak,
    required this.lastSessionDate,
    required this.treesPlanted,
    required this.sessions,
  });

  factory GardenStats.empty() {
    return const GardenStats(
      totalSessions: 0,
      currentStreak: 0,
      lastSessionDate: null,
      treesPlanted: 0,
      sessions: <GardenSession>[],
    );
  }

  factory GardenStats.fromJson(Map<String, dynamic> json) {
    final sessionsRaw = json['sessions'];
    return GardenStats(
      totalSessions: _intValue(json['totalSessions']),
      currentStreak: _intValue(json['currentStreak']),
      lastSessionDate: _nullableString(json['lastSessionDate']),
      treesPlanted: _intValue(json['treesPlanted']),
      sessions: sessionsRaw is List
          ? sessionsRaw
                .whereType<Map>()
                .map(
                  (item) =>
                      GardenSession.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList(growable: false)
          : const <GardenSession>[],
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'totalSessions': totalSessions,
      'currentStreak': currentStreak,
      'lastSessionDate': lastSessionDate,
      'treesPlanted': treesPlanted,
      'sessions': sessions.map((session) => session.toJson()).toList(),
    };
  }
}

class GardenStatsService {
  static const _statsKey = 'mind_garden_stats';
  static const _migrationKey = 'mind_garden_stats_sql_migrated';
  static const _recentSessionLimit = 50;

  GardenStatsService._();

  static Future<GardenStats> loadStats() async {
    await _migrateSharedPreferencesStats();

    final results = await Future.wait<Object>([
      GardenStatsLocalStore.countSessions(),
      GardenStatsLocalStore.loadSessionDates(),
      GardenStatsLocalStore.loadSessions(limit: _recentSessionLimit),
    ]);

    final totalSessions = results[0] as int;
    final dates = results[1] as List<String>;
    final sessionRows = results[2] as List<GardenSessionRow>;
    final sessions = sessionRows
        .map(
          (row) => GardenSession(
            id: row.id,
            date: row.date,
            context: row.context,
            emotion: row.emotion,
            thoughts: row.thoughts,
          ),
        )
        .toList(growable: false);

    return GardenStats(
      totalSessions: totalSessions,
      currentStreak: _currentStreak(dates),
      lastSessionDate: dates.isEmpty ? null : dates.first,
      treesPlanted: totalSessions,
      sessions: sessions,
    );
  }

  static Future<int> loadThoughtCount() async {
    await _migrateSharedPreferencesStats();
    return GardenStatsLocalStore.countThoughts();
  }

  static Future<void> _migrateSharedPreferencesStats() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_migrationKey) ?? false) return;

    final raw = prefs.getString(_statsKey);
    if (raw == null || raw.trim().isEmpty) {
      await prefs.setBool(_migrationKey, true);
      return;
    }

    GardenStats? stats;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        stats = GardenStats.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      await prefs.setBool(_migrationKey, true);
      return;
    }

    if (stats != null) {
      for (final session in stats.sessions.reversed) {
        await GardenStatsLocalStore.saveSession(
          id: session.id,
          date: session.date,
          context: session.context,
          emotion: session.emotion,
          thoughts: session.thoughts,
        );
      }
    }

    await prefs.setBool(_migrationKey, true);
  }

  static Future<GardenStats> plantTree({
    required String context,
    required String emotion,
    required List<String> thoughts,
  }) async {
    final today = DateTime.now().toIso8601String().split('T')[0];
    await _migrateSharedPreferencesStats();
    await GardenStatsLocalStore.saveSession(
      id: DateTime.now().millisecondsSinceEpoch,
      date: today,
      context: context,
      emotion: emotion,
      thoughts: List<String>.from(thoughts),
    );

    return loadStats();
  }
}

int _currentStreak(List<String> dates) {
  final uniqueDates = dates.toSet();
  if (uniqueDates.isEmpty) return 0;

  final now = DateTime.now();
  final today = now.toIso8601String().split('T')[0];
  final yesterday = now
      .subtract(const Duration(days: 1))
      .toIso8601String()
      .split('T')[0];
  final startDate = uniqueDates.contains(today)
      ? now
      : uniqueDates.contains(yesterday)
      ? now.subtract(const Duration(days: 1))
      : null;
  if (startDate == null) return 0;

  var cursor = startDate;
  var streak = 0;

  while (true) {
    final date = cursor.toIso8601String().split('T')[0];
    if (!uniqueDates.contains(date)) break;

    streak += 1;
    cursor = cursor.subtract(const Duration(days: 1));
  }

  return streak;
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

String? _nullableString(dynamic value) {
  if (value == null) return null;
  final s = value.toString().trim();
  return s.isEmpty ? null : s;
}

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
