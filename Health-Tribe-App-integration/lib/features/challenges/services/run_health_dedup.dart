/// Represents an external workout/distance interval imported from Apple HealthKit
/// or Android Health Connect for deduplication against Health Tribe GPS runs.
class ExternalHealthWorkoutInterval {
  const ExternalHealthWorkoutInterval({
    required this.start,
    required this.end,
    required this.distanceMeters,
    this.sourceId,
    this.sourceName,
    this.isManualEntry = false,
  });

  final DateTime start;
  final DateTime end;
  final double distanceMeters;
  final String? sourceId;
  final String? sourceName;
  final bool isManualEntry;
}

/// Recorded Health Tribe GPS run window used for cross-source deduplication.
class RecordedGpsRunWindow {
  const RecordedGpsRunWindow({
    required this.sessionId,
    required this.start,
    required this.end,
    required this.distanceMeters,
  });

  final String sessionId;
  final DateTime start;
  final DateTime end;
  final double distanceMeters;
}

/// Prevents double-counting workouts or distance recorded by Health Tribe's
/// GPS RunTracker alongside Apple HealthKit / Android Health Connect imports.
class RunHealthDeduplication {
  const RunHealthDeduplication._();

  static const Set<String> ownSourceIdentifiers = {
    'com.healthtribe.app',
    'com.healthtribe.app.gpstest',
    'app.healthtribe',
    'health tribe',
  };

  /// Returns true if [interval] originated from Health Tribe itself or overlaps
  /// a recorded GPS run window within [tolerance] (default 60 seconds).
  static bool isDuplicateOfGpsRun(
    ExternalHealthWorkoutInterval interval,
    Iterable<RecordedGpsRunWindow> gpsRuns, {
    Duration tolerance = const Duration(seconds: 60),
  }) {
    final sourceIdLower = interval.sourceId?.trim().toLowerCase();
    final sourceNameLower = interval.sourceName?.trim().toLowerCase();
    if (sourceIdLower != null && ownSourceIdentifiers.contains(sourceIdLower)) {
      return true;
    }
    if (sourceNameLower != null &&
        ownSourceIdentifiers.contains(sourceNameLower)) {
      return true;
    }
    final iStart = interval.start.toUtc().subtract(tolerance);
    final iEnd = interval.end.toUtc().add(tolerance);
    for (final run in gpsRuns) {
      final rStart = run.start.toUtc();
      final rEnd = run.end.toUtc();
      if (rStart.isBefore(iEnd) && rEnd.isAfter(iStart)) {
        return true;
      }
    }
    return false;
  }

  /// Filters out manual/duplicated intervals and returns only non-overlapping
  /// external workouts alongside the authoritative GPS run total.
  static double aggregateDeduplicatedDistanceMeters({
    required Iterable<RecordedGpsRunWindow> gpsRuns,
    required Iterable<ExternalHealthWorkoutInterval> externalWorkouts,
    bool excludeManualEntries = true,
  }) {
    var total = 0.0;
    for (final run in gpsRuns) {
      if (run.distanceMeters.isFinite && run.distanceMeters > 0) {
        total += run.distanceMeters;
      }
    }
    for (final ext in externalWorkouts) {
      if (excludeManualEntries && ext.isManualEntry) continue;
      if (!ext.distanceMeters.isFinite || ext.distanceMeters <= 0) continue;
      if (isDuplicateOfGpsRun(ext, gpsRuns)) continue;
      total += ext.distanceMeters;
    }
    return total;
  }
}
