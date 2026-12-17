import 'dart:math' as math;

/// Represents an external workout/distance interval imported from Apple HealthKit
/// or Android Health Connect for deduplication against Health Tribe GPS runs.
class ExternalHealthWorkoutInterval {
  const ExternalHealthWorkoutInterval({
    required this.start,
    required this.end,
    required this.distanceMeters,
    this.externalWorkoutId,
    this.healthTribeSessionId,
    this.sourceId,
    this.sourceName,
    this.activityType = 'running',
    this.calories,
    this.isManualEntry = false,
  });

  final DateTime start;
  final DateTime end;
  final double distanceMeters;
  final String? externalWorkoutId;
  final String? healthTribeSessionId;
  final String? sourceId;
  final String? sourceName;
  final String activityType;
  final double? calories;
  final bool isManualEntry;

  Duration get duration {
    final diff = end.toUtc().difference(start.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }
}

/// Recorded Health Tribe GPS run window used for cross-source deduplication.
/// Covers both server-confirmed and offline/local Health Tribe GPS runs.
class RecordedGpsRunWindow {
  const RecordedGpsRunWindow({
    required this.sessionId,
    required this.start,
    required this.end,
    required this.distanceMeters,
    this.serverSessionId,
    this.activityType = 'running',
    this.isServerConfirmed = false,
    this.isRejected = false,
  });

  final String sessionId;
  final String? serverSessionId;
  final DateTime start;
  final DateTime end;
  final double distanceMeters;
  final String activityType;
  final bool isServerConfirmed;
  final bool isRejected;

  Duration get duration {
    final diff = end.toUtc().difference(start.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }
}

enum WorkoutDedupReason {
  ownAppSource,
  matchingSessionId,
  externalDuplicateRecord,
  watchOrHealthRunningMatch,
  manualEntryExcluded,
}

class ExternalWorkoutDedupMatch {
  const ExternalWorkoutDedupMatch({
    required this.interval,
    required this.reason,
    this.matchedSessionId,
  });

  final ExternalHealthWorkoutInterval interval;
  final WorkoutDedupReason reason;
  final String? matchedSessionId;
}

class HealthWorkoutDedupResult {
  const HealthWorkoutDedupResult({
    required this.keptExternalWorkouts,
    required this.excludedWorkouts,
    required this.gpsDistanceMeters,
    required this.externalDistanceMeters,
    required this.externalWorkoutMinutes,
    required this.externalCalories,
  });

  final List<ExternalHealthWorkoutInterval> keptExternalWorkouts;
  final List<ExternalWorkoutDedupMatch> excludedWorkouts;
  final double gpsDistanceMeters;
  final double externalDistanceMeters;
  final int externalWorkoutMinutes;
  final double externalCalories;

  double get totalDistanceMeters => gpsDistanceMeters + externalDistanceMeters;
}

/// Prevents double-counting workouts or distance recorded by Health Tribe's
/// GPS RunTracker alongside Apple HealthKit / Android Health Connect imports.
///
/// Key invariants:
/// - Does NOT discard genuinely different workouts that merely share a brief
///   boundary overlap (e.g., 1-2 minute transition between a run and yoga/cycling).
/// - Distinguishes running-family workouts from distinct activities (walking/cycling/etc.).
/// - Deduplicates multiple imported records representing one external workout.
/// - Includes offline local Health Tribe runs so pre-sync runs are not double-counted.
/// - Never subtracts daily step counts or invents new calorie estimation math.
class RunHealthDeduplication {
  const RunHealthDeduplication._();

  static const Set<String> ownSourceIdentifiers = {
    'com.healthtribe.app',
    'com.healthtribe.app.gpstest',
    'app.healthtribe',
    'health tribe',
    'healthtribe',
  };

  static const Set<String> _runningActivityTypes = {
    'running',
    'running_treadmill',
    'jogging',
    'trail_running',
    'track_and_field',
    'running_sand',
    'walking_running',
    'other',
    'unknown',
    '',
  };

  static String _normActivity(String raw) =>
      raw.trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');

  static bool _isRunningCompatible(String rawActivity) {
    final norm = _normActivity(rawActivity);
    if (_runningActivityTypes.contains(norm)) return true;
    return norm.contains('run') || norm.contains('jog');
  }

  static bool _areCompatibleActivities(String a, String b) {
    final na = _normActivity(a);
    final nb = _normActivity(b);
    if (_isRunningCompatible(na) && _isRunningCompatible(nb)) return true;
    if (na.isEmpty || na == 'unknown' || na == 'other') return true;
    if (nb.isEmpty || nb == 'unknown' || nb == 'other') return true;
    return na == nb;
  }

  static Duration _overlapDuration(
    DateTime aStart,
    DateTime aEnd,
    DateTime bStart,
    DateTime bEnd,
  ) {
    final sA = aStart.toUtc();
    final eA = aEnd.toUtc();
    final sB = bStart.toUtc();
    final eB = bEnd.toUtc();
    final start = sA.isAfter(sB) ? sA : sB;
    final end = eA.isBefore(eB) ? eA : eB;
    if (!end.isAfter(start)) return Duration.zero;
    return end.difference(start);
  }

  static bool _isOwnSource(ExternalHealthWorkoutInterval interval) {
    final sourceIdLower = interval.sourceId?.trim().toLowerCase();
    final sourceNameLower = interval.sourceName?.trim().toLowerCase();
    if (sourceIdLower != null && ownSourceIdentifiers.contains(sourceIdLower)) {
      return true;
    }
    if (sourceNameLower != null &&
        ownSourceIdentifiers.contains(sourceNameLower)) {
      return true;
    }
    return false;
  }

  static bool _matchesGpsSessionId(
    ExternalHealthWorkoutInterval interval,
    RecordedGpsRunWindow run,
  ) {
    final htId = interval.healthTribeSessionId?.trim();
    if (htId != null && htId.isNotEmpty) {
      if (htId == run.sessionId || htId == run.serverSessionId) return true;
    }
    final extId = interval.externalWorkoutId?.trim();
    if (extId != null && extId.isNotEmpty) {
      if (extId == run.sessionId || extId == run.serverSessionId) return true;
    }
    return false;
  }

  static bool _isSameWorkoutWindow({
    required DateTime extStart,
    required DateTime extEnd,
    required String extActivity,
    required double extDistance,
    required DateTime runStart,
    required DateTime runEnd,
    required String runActivity,
    required double runDistance,
    Duration boundaryTolerance = const Duration(seconds: 90),
    double minOverlapFraction = 0.50,
  }) {
    if (!_areCompatibleActivities(extActivity, runActivity)) {
      return false;
    }
    final extDur = extEnd.toUtc().difference(extStart.toUtc());
    final runDur = runEnd.toUtc().difference(runStart.toUtc());
    if (extDur <= Duration.zero || runDur <= Duration.zero) {
      return false;
    }
    final minDurSeconds = math.min(extDur.inSeconds, runDur.inSeconds);
    if (minDurSeconds <= 0) return false;

    final overlap = _overlapDuration(extStart, extEnd, runStart, runEnd);
    final overlapFraction = overlap.inSeconds / minDurSeconds;
    if (overlapFraction >= minOverlapFraction) {
      // If both workouts report finite non-zero distance and differ wildly (>2x + 500m),
      // only treat as duplicate if overlap is near-complete (>= 80%).
      if (extDistance > 0 && runDistance > 0) {
        final maxDist = math.max(extDistance, runDistance);
        final minDist = math.min(extDistance, runDistance);
        final ratio = maxDist / minDist;
        if (ratio > 2.0 && (maxDist - minDist) > 500 && overlapFraction < 0.80) {
          return false;
        }
      }
      return true;
    }

    // Also detect clock-shifted mirrors (same start/duration/distance within boundary tolerance)
    final startDiff = (extStart.toUtc().difference(runStart.toUtc())).abs();
    final durDiff = (extDur - runDur).abs();
    final maxAllowedDurDiff = Duration(
      seconds: math.max(
        boundaryTolerance.inSeconds,
        (minDurSeconds * 0.20).round(),
      ),
    );
    if (startDiff <= boundaryTolerance * 2 && durDiff <= maxAllowedDurDiff) {
      if (extDistance > 0 && runDistance > 0) {
        final distDiffRatio =
            (extDistance - runDistance).abs() /
            math.max(extDistance, runDistance);
        return distDiffRatio <= 0.25;
      }
      return true;
    }

    return false;
  }

  /// Evaluates whether [interval] duplicates a recorded Health Tribe GPS run.
  static ExternalWorkoutDedupMatch? matchGpsRunDuplicate(
    ExternalHealthWorkoutInterval interval,
    Iterable<RecordedGpsRunWindow> gpsRuns, {
    Duration tolerance = const Duration(seconds: 90),
  }) {
    if (_isOwnSource(interval)) {
      return ExternalWorkoutDedupMatch(
        interval: interval,
        reason: WorkoutDedupReason.ownAppSource,
      );
    }

    for (final run in gpsRuns) {
      if (run.isRejected) continue;
      if (_matchesGpsSessionId(interval, run)) {
        return ExternalWorkoutDedupMatch(
          interval: interval,
          reason: WorkoutDedupReason.matchingSessionId,
          matchedSessionId: run.sessionId,
        );
      }
      if (_isSameWorkoutWindow(
        extStart: interval.start,
        extEnd: interval.end,
        extActivity: interval.activityType,
        extDistance: interval.distanceMeters,
        runStart: run.start,
        runEnd: run.end,
        runActivity: run.activityType,
        runDistance: run.distanceMeters,
        boundaryTolerance: tolerance,
      )) {
        return ExternalWorkoutDedupMatch(
          interval: interval,
          reason: WorkoutDedupReason.watchOrHealthRunningMatch,
          matchedSessionId: run.sessionId,
        );
      }
    }
    return null;
  }

  /// Backward-compatible boolean helper matching against [gpsRuns].
  static bool isDuplicateOfGpsRun(
    ExternalHealthWorkoutInterval interval,
    Iterable<RecordedGpsRunWindow> gpsRuns, {
    Duration tolerance = const Duration(seconds: 90),
  }) =>
      matchGpsRunDuplicate(interval, gpsRuns, tolerance: tolerance) != null;

  /// Filters and deduplicates imported Apple HealthKit / Google Health Connect workouts
  /// against Health Tribe GPS runs (including offline runs) AND collapses duplicate external
  /// mirrors (e.g., identical workout synced via multiple health connectors).
  static HealthWorkoutDedupResult filterExternalWorkouts({
    required Iterable<RecordedGpsRunWindow> gpsRuns,
    required Iterable<ExternalHealthWorkoutInterval> externalWorkouts,
    bool excludeManualEntries = true,
    Duration tolerance = const Duration(seconds: 90),
  }) {
    final activeRuns = gpsRuns
        .where((run) => !run.isRejected && run.distanceMeters.isFinite)
        .toList();

    var gpsDistance = 0.0;
    for (final run in activeRuns) {
      if (run.distanceMeters > 0) {
        gpsDistance += run.distanceMeters;
      }
    }

    final kept = <ExternalHealthWorkoutInterval>[];
    final excluded = <ExternalWorkoutDedupMatch>[];
    final seenExternalIds = <String>{};

    for (final ext in externalWorkouts) {
      if (excludeManualEntries && ext.isManualEntry) {
        excluded.add(
          ExternalWorkoutDedupMatch(
            interval: ext,
            reason: WorkoutDedupReason.manualEntryExcluded,
          ),
        );
        continue;
      }

      final match = matchGpsRunDuplicate(ext, activeRuns, tolerance: tolerance);
      if (match != null) {
        excluded.add(match);
        continue;
      }

      final extId = ext.externalWorkoutId?.trim();
      if (extId != null && extId.isNotEmpty) {
        if (!seenExternalIds.add(extId)) {
          excluded.add(
            ExternalWorkoutDedupMatch(
              interval: ext,
              reason: WorkoutDedupReason.externalDuplicateRecord,
            ),
          );
          continue;
        }
      }

      // Collapse duplicate external records representing the same non-HT workout
      final duplicatesKept = kept.any(
        (existing) => _isSameWorkoutWindow(
          extStart: ext.start,
          extEnd: ext.end,
          extActivity: ext.activityType,
          extDistance: ext.distanceMeters,
          runStart: existing.start,
          runEnd: existing.end,
          runActivity: existing.activityType,
          runDistance: existing.distanceMeters,
          boundaryTolerance: tolerance,
          minOverlapFraction: 0.70,
        ),
      );
      if (duplicatesKept) {
        excluded.add(
          ExternalWorkoutDedupMatch(
            interval: ext,
            reason: WorkoutDedupReason.externalDuplicateRecord,
          ),
        );
        continue;
      }

      kept.add(ext);
    }

    var externalDistance = 0.0;
    var externalMinutes = 0;
    var externalCalories = 0.0;
    for (final item in kept) {
      if (item.distanceMeters.isFinite && item.distanceMeters > 0) {
        externalDistance += item.distanceMeters;
      }
      externalMinutes += item.duration.inMinutes;
      if (item.calories != null && item.calories!.isFinite && item.calories! > 0) {
        externalCalories += item.calories!;
      }
    }

    return HealthWorkoutDedupResult(
      keptExternalWorkouts: List.unmodifiable(kept),
      excludedWorkouts: List.unmodifiable(excluded),
      gpsDistanceMeters: gpsDistance,
      externalDistanceMeters: externalDistance,
      externalWorkoutMinutes: externalMinutes,
      externalCalories: externalCalories,
    );
  }

  /// Convenience distance aggregate returning deduplicated total meters.
  static double aggregateDeduplicatedDistanceMeters({
    required Iterable<RecordedGpsRunWindow> gpsRuns,
    required Iterable<ExternalHealthWorkoutInterval> externalWorkouts,
    bool excludeManualEntries = true,
  }) => filterExternalWorkouts(
    gpsRuns: gpsRuns,
    externalWorkouts: externalWorkouts,
    excludeManualEntries: excludeManualEntries,
  ).totalDistanceMeters;
}
