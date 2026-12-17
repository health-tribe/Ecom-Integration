import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';

class SeriesService {
  static const String _endpoint = '/api/v1/series';
  static const String _boxName = 'series_cache';

  // In-memory cache for 0ms access
  static List<SeriesProgram>? _cachedActivePrograms;
  static final Map<String, SeriesProgram> _cachedProgramDetails = {};

  static List<SeriesProgram>? getCachedActivePrograms() => _cachedActivePrograms;
  static SeriesProgram? getCachedProgramDetail(String programId) => _cachedProgramDetails[programId];

  /// Fetch all active Multi-Week Series Programs visible on mobile using Stale-While-Revalidate
  static Future<List<SeriesProgram>> getActivePrograms({
    bool forceRefresh = false,
    Function(List<SeriesProgram>)? onRevalidated,
  }) async {
    // 1. Return in-memory cache immediately if valid (0ms)
    if (!forceRefresh && _cachedActivePrograms != null && _cachedActivePrograms!.isNotEmpty) {
      _refreshActiveProgramsInBackground(onRevalidated);
      return _cachedActivePrograms!;
    }

    // 2. Check persistent Hive cache
    if (!forceRefresh) {
      final hivePrograms = await _loadHiveActivePrograms();
      if (hivePrograms.isNotEmpty) {
        _cachedActivePrograms = hivePrograms;
        _refreshActiveProgramsInBackground(onRevalidated);
        return hivePrograms;
      }
    }

    // 3. Fallback: Network fetch
    return await _fetchAndCacheActivePrograms(onRevalidated);
  }

  static void _refreshActiveProgramsInBackground([Function(List<SeriesProgram>)? onRevalidated]) {
    _fetchAndCacheActivePrograms(onRevalidated).catchError((_) => <SeriesProgram>[]);
  }

  static Future<List<SeriesProgram>> _fetchAndCacheActivePrograms([Function(List<SeriesProgram>)? onRevalidated]) async {
    List<SeriesProgram> fresh = [];

    try {
      final response = await ApiService.authGet(_endpoint);
      if (response.success && response.data != null && response.data is List) {
        fresh = (response.data as List)
            .map((e) => SeriesProgram.fromJson(e as Map<String, dynamic>))
            .toList();
      } else {
        debugPrint('[SeriesService] FastAPI getActivePrograms returned success=false: ${response.error}');
      }
    } catch (e) {
      debugPrint('[SeriesService] FastAPI getActivePrograms error: $e');
    }

    if (fresh.isNotEmpty) {
      _cachedActivePrograms = fresh;
      _saveHiveActivePrograms(fresh);
      onRevalidated?.call(fresh);
      return fresh;
    }

    return _cachedActivePrograms ?? const [];
  }

  /// Fetch full program hierarchy: weeks, days, activities, and enrollment status (SWR)
  static Future<SeriesProgram?> getProgramDetail(
    String programId, {
    bool forceRefresh = false,
    Function(SeriesProgram)? onRevalidated,
  }) async {
    if (programId.trim().isEmpty) return null;

    // 1. Return in-memory cache if available (0ms)
    if (!forceRefresh && _cachedProgramDetails.containsKey(programId)) {
      _refreshProgramDetailInBackground(programId, onRevalidated);
      return _cachedProgramDetails[programId];
    }

    // 2. Return persistent Hive cache
    if (!forceRefresh) {
      final hiveDetail = await _loadHiveProgramDetail(programId);
      if (hiveDetail != null) {
        _cachedProgramDetails[programId] = hiveDetail;
        _refreshProgramDetailInBackground(programId, onRevalidated);
        return hiveDetail;
      }
    }

    // 3. Fallback: Network fetch
    return await _fetchAndCacheProgramDetail(programId, onRevalidated);
  }

  static void _refreshProgramDetailInBackground(String programId, [Function(SeriesProgram)? onRevalidated]) {
    _fetchAndCacheProgramDetail(programId, onRevalidated).catchError((_) => null);
  }

  static Future<SeriesProgram?> _fetchAndCacheProgramDetail(String programId, [Function(SeriesProgram)? onRevalidated]) async {
    SeriesProgram? fresh;

    try {
      final response = await ApiService.authGet('$_endpoint/$programId');
      if (response.success && response.data != null && response.data is Map<String, dynamic>) {
        fresh = SeriesProgram.fromJson(response.data as Map<String, dynamic>);
      }
    } catch (e) {
      debugPrint('[SeriesService] FastAPI getProgramDetail error: $e');
    }

    if (fresh != null) {
      _cachedProgramDetails[programId] = fresh;
      _saveHiveProgramDetail(fresh);
      onRevalidated?.call(fresh);
      return fresh;
    }

    return _cachedProgramDetails[programId];
  }

  /// Enroll current user in the series
  static Future<bool> enrollInProgram(String programId) async {
    // Optimistically update local cache
    final current = _cachedProgramDetails[programId];
    if (current != null) {
      final updated = current.copyWith(
        enrollment: SeriesEnrollment(currentWeek: 1, currentDay: 1),
      );
      _cachedProgramDetails[programId] = updated;
      _saveHiveProgramDetail(updated);
    }

    try {
      final response = await ApiService.authPost('$_endpoint/$programId/enroll', body: {});
      return response.success;
    } catch (e) {
      debugPrint('[SeriesService] enrollInProgram error: $e');
      return false;
    }
  }

  /// Mark a daily workout routine complete
  static Future<bool> completeDay({
    required String programId,
    required String dayId,
    int durationSeconds = 0,
    int caloriesBurned = 0,
  }) async {
    // Optimistically update local cache
    final current = _cachedProgramDetails[programId];
    if (current != null) {
      final updatedCompleted = Set<String>.from(current.completedDayIds)..add(dayId);
      final updated = current.copyWith(completedDayIds: updatedCompleted);
      _cachedProgramDetails[programId] = updated;
      _saveHiveProgramDetail(updated);
    }

    try {
      final response = await ApiService.authPost(
        '$_endpoint/$programId/days/$dayId/complete',
        body: {
          'durationSeconds': durationSeconds,
          'caloriesBurned': caloriesBurned,
        },
      );
      return response.success;
    } catch (e) {
      debugPrint('[SeriesService] completeDay error: $e');
      return false;
    }
  }

  // --- HIVE PERSISTENCE HELPERS ---

  static Future<List<SeriesProgram>> _loadHiveActivePrograms() async {
    try {
      final box = await HiveService.instance.getBox(_boxName);
      final raw = box.get('active_programs');
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((m) => SeriesProgram.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (e) {
      debugPrint('[SeriesService] Error loading hive active programs: $e');
    }
    return const [];
  }

  static Future<void> _saveHiveActivePrograms(List<SeriesProgram> programs) async {
    try {
      final box = await HiveService.instance.getBox(_boxName);
      await box.put('active_programs', programs.map((p) => p.toJson()).toList());
    } catch (e) {
      debugPrint('[SeriesService] Error saving hive active programs: $e');
    }
  }

  static Future<SeriesProgram?> _loadHiveProgramDetail(String id) async {
    try {
      final box = await HiveService.instance.getBox(_boxName);
      final raw = box.get('detail_$id');
      if (raw is Map) {
        return SeriesProgram.fromJson(Map<String, dynamic>.from(raw));
      }
    } catch (e) {
      debugPrint('[SeriesService] Error loading hive program detail: $e');
    }
    return null;
  }

  static Future<void> _saveHiveProgramDetail(SeriesProgram program) async {
    try {
      final box = await HiveService.instance.getBox(_boxName);
      await box.put('detail_${program.id}', program.toJson());
    } catch (e) {
      debugPrint('[SeriesService] Error saving hive program detail: $e');
    }
  }

  static Future<void> clearCache() async {
    _cachedActivePrograms = null;
    _cachedProgramDetails.clear();
    try {
      await HiveService.instance.clear(_boxName);
    } catch (_) {}
  }
}
