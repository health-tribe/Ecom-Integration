import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/challenges/services/run_challenge_store.dart';
import '../../features/challenges/services/run_health_dedup.dart';
import 'api_service.dart';
import 'engagement/engagement_hooks.dart';

/// Structured daily summary model containing normalized health metrics
class HealthDailySummary {
  final DateTime date;
  final int steps;
  final bool hasSteps;
  final double activeCalories;
  final int activeMinutes;
  final double distanceMeters;
  final double? avgHeartRate;
  final double? restingHeartRate;
  final int? sleepMinutes;
  final double? weightKg;
  final double? systolicBloodPressure;
  final double? diastolicBloodPressure;
  final double? bloodGlucose;
  final double? spo2;
  final double? bodyTemperature;
  final String? lastWorkoutName;
  final int? lastWorkoutMinutes;
  final List<String> sourceApps;

  const HealthDailySummary({
    required this.date,
    required this.steps,
    this.hasSteps = true,
    required this.activeCalories,
    this.activeMinutes = 0,
    this.distanceMeters = 0.0,
    this.avgHeartRate,
    this.restingHeartRate,
    this.sleepMinutes,
    this.weightKg,
    this.systolicBloodPressure,
    this.diastolicBloodPressure,
    this.bloodGlucose,
    this.spo2,
    this.bodyTemperature,
    this.lastWorkoutName,
    this.lastWorkoutMinutes,
    this.sourceApps = const [],
  });

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String().substring(0, 10),
    'steps': steps,
    'active_calories': activeCalories,
    'active_minutes': activeMinutes,
    'distance_meters': distanceMeters,
    'avg_heart_rate': avgHeartRate,
    'resting_heart_rate': restingHeartRate,
    'sleep_minutes': sleepMinutes,
    'weight_kg': weightKg,
    'systolic_bp': systolicBloodPressure,
    'diastolic_bp': diastolicBloodPressure,
    'blood_glucose': bloodGlucose,
    'spo2': spo2,
    'temperature': bodyTemperature,
    'last_workout_name': lastWorkoutName,
    'last_workout_minutes': lastWorkoutMinutes,
    'source_apps': sourceApps,
  };
}

/// Central service for HealthKit (iOS), Health Connect (Android), and Live Pedometer
class HealthSyncService {
  static final HealthSyncService instance = HealthSyncService._internal();
  HealthSyncService._internal() : _health = Health();

  @visibleForTesting
  HealthSyncService.forTesting({Health? health})
    : _health = health ?? Health();

  final Health _health;
  Future<List<RecordedGpsRunWindow>> Function(DateTime dayStart, DateTime dayEnd)?
  _gpsRunWindowLoader;

  /// Registers an optional account-scoped GPS run loader so [fetchTodaySummary]
  /// deduplicates HealthKit / Health Connect workouts against local/synced runs.
  void configureGpsRunWindowLoader(
    Future<List<RecordedGpsRunWindow>> Function(
      DateTime dayStart,
      DateTime dayEnd,
    )?
    loader,
  ) {
    _gpsRunWindowLoader = loader;
  }

  /// Helper building [RecordedGpsRunWindow] items from [RunChallengeStore] history
  /// (including offline pending runs so they are never double-counted).
  static Future<List<RecordedGpsRunWindow>> loadGpsRunWindowsForAccount(
    String accountId, {
    required DateTime dayStart,
    required DateTime dayEnd,
    RunChallengeStore? store,
  }) async {
    if (accountId.trim().isEmpty) return const [];
    final runStore = store ?? RunChallengeStore(accountId);
    final runs = await runStore.loadActivityHistory();
    final windows = <RecordedGpsRunWindow>[];
    for (final run in runs) {
      if (run.rejected || !run.meters.isFinite || run.meters <= 0) continue;
      final runStart = run.started.toUtc();
      final runEnd = (run.ended ?? run.started.add(run.elapsed)).toUtc();
      if (runEnd.isBefore(dayStart.toUtc()) || runStart.isAfter(dayEnd.toUtc())) {
        continue;
      }
      windows.add(
        RecordedGpsRunWindow(
          sessionId: run.id,
          serverSessionId: run.serverSessionId,
          start: runStart,
          end: runEnd,
          distanceMeters: run.meters,
          isServerConfirmed: run.hasAuthoritativeServerConfirmation,
          isRejected: run.rejected,
        ),
      );
    }
    return windows;
  }
  static const String _prefKeyConnected = 'health_sync_connected';
  static const String _prefKeyPermissionDenied =
      'health_sync_permission_denied';

  int? _lastSyncedSteps;
  DateTime? _lastSyncTime;

  // Primary step types for lightweight and focused syncing
  static const List<HealthDataType> stepTypes = [HealthDataType.STEPS];

  // Comprehensive health metrics requested by Health Tribe
  static const List<HealthDataType> readTypes = [
    HealthDataType.STEPS,
    HealthDataType.HEART_RATE,
    HealthDataType.RESTING_HEART_RATE,
    HealthDataType.ACTIVE_ENERGY_BURNED,
    HealthDataType.SLEEP_SESSION,
    HealthDataType.WEIGHT,
    HealthDataType.BLOOD_PRESSURE_SYSTOLIC,
    HealthDataType.BLOOD_PRESSURE_DIASTOLIC,
    HealthDataType.BLOOD_GLUCOSE,
    HealthDataType.BLOOD_OXYGEN,
    HealthDataType.BODY_TEMPERATURE,
    HealthDataType.WORKOUT,
  ];

  /// Platform-appropriate read types including distance and exercise time.
  static List<HealthDataType> get platformReadTypes => [
    ...readTypes,
    if (Platform.isAndroid) HealthDataType.DISTANCE_DELTA,
    if (Platform.isIOS) HealthDataType.DISTANCE_WALKING_RUNNING,
    if (Platform.isIOS) HealthDataType.EXERCISE_TIME,
  ];

  /// Check whether Health Hub is available on device
  Future<bool> isHealthAvailable() async {
    try {
      if (Platform.isAndroid) {
        final status = await _health.getHealthConnectSdkStatus();
        return status == HealthConnectSdkStatus.sdkAvailable;
      }
      return true;
    } catch (e) {
      debugPrint('[HealthSyncService] isHealthAvailable check error: $e');
      return false;
    }
  }

  /// Verifies specifically whether Step reading permission is currently granted.
  /// On Android Health Connect, this checks the actual granted permissions set directly.
  Future<bool> hasStepPermission() async {
    try {
      if (Platform.isAndroid) {
        final available = await isHealthAvailable();
        if (!available) return false;
        final has = await _health.hasPermissions([HealthDataType.STEPS]);
        return has == true;
      } else if (Platform.isIOS) {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getBool(_prefKeyConnected) ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[HealthSyncService] hasStepPermission error: $e');
      return false;
    }
  }

  /// Check if user has previously authorized health connection or currently has step permissions.
  Future<bool> isConnected() async {
    if (Platform.isAndroid) {
      final hasSteps = await hasStepPermission();
      if (hasSteps) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefKeyConnected, true);
        return true;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKeyConnected) ?? false;
  }

  /// Whether the user previously explicitly denied or dismissed permissions.
  Future<bool> wasPermissionDenied() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKeyPermissionDenied) ?? false;
  }

  /// Request permissions from Apple HealthKit or Google Health Connect.
  /// Does not abort step syncing if unrelated categories are unavailable.
  Future<bool> requestPermissions({bool stepsOnly = false}) async {
    try {
      if (stepsOnly && await hasStepPermission()) return true;
      if (Platform.isAndroid) {
        // 1. Android Activity Recognition (for pedometer hardware sensor)
        try {
          final activityStatus = await Permission.activityRecognition.request();
          debugPrint(
            '[HealthSyncService] Activity recognition permission status: $activityStatus',
          );
        } catch (e) {
          debugPrint(
            '[HealthSyncService] Activity recognition request non-fatal error: $e',
          );
        }

        // 2. Check Health Connect availability
        final status = await _health.getHealthConnectSdkStatus();
        debugPrint('[HealthSyncService] Health Connect SDK status: $status');
        if (status != HealthConnectSdkStatus.sdkAvailable) {
          if (status ==
              HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired) {
            await _health.installHealthConnect();
          }
          return false;
        }
      }

      // 3. Request permissions. On Android, if stepsOnly is true we avoid asking for all categories at once.
      final typesToRequest = stepsOnly ? stepTypes : platformReadTypes;
      debugPrint(
        '[HealthSyncService] Requesting health permissions: $typesToRequest',
      );
      final bool authorized = await _health.requestAuthorization(
        typesToRequest,
      );
      debugPrint(
        '[HealthSyncService] requestAuthorization result: $authorized',
      );

      // Crucial: check if step permission is granted now, even if requestAuthorization returned false
      // (e.g. because user already granted permissions in Health Connect app or partial grant).
      final hasSteps = await hasStepPermission();
      final isSuccess = authorized || hasSteps;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKeyConnected, isSuccess);
      await prefs.setBool(_prefKeyPermissionDenied, !isSuccess);
      if (isSuccess) {
        unawaited(EngagementHooks.onHealthDeviceConnected());
      }

      return isSuccess;
    } catch (e) {
      debugPrint('[HealthSyncService] requestPermissions error: $e');
      return false;
    }
  }

  /// Revoke or disconnect local sync preference
  Future<void> disconnect() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKeyConnected, false);
    _lastSyncedSteps = null;
    _lastSyncTime = null;
  }

  /// Fetch total steps counted today within local day boundary [midnight, now].
  /// Returns null if query failed or permission missing; returns confirmed integer count (including 0) on success.
  Future<int?> fetchTodaySteps() async {
    try {
      final now = DateTime.now();
      final midnight = DateTime(now.year, now.month, now.day);
      debugPrint(
        '[HealthSyncService] Fetching steps between $midnight and $now',
      );
      final steps = await _health.getTotalStepsInInterval(midnight, now);
      debugPrint('[HealthSyncService] Today steps returned: $steps');
      return steps;
    } catch (e) {
      debugPrint('[HealthSyncService] fetchTodaySteps error: $e');
      return null;
    }
  }

  /// Fetch comprehensive daily summary for today.
  ///
  /// When GPS runs are available via [gpsRuns] or [configureGpsRunWindowLoader],
  /// imported HealthKit/Health Connect workouts are filtered through
  /// [RunHealthDeduplication.filterExternalWorkouts] without subtracting daily steps
  /// or inventing calorie estimation math.
  Future<HealthDailySummary> fetchTodaySummary({
    Iterable<RecordedGpsRunWindow>? gpsRuns,
    DateTime? referenceNow,
    List<HealthDataPoint>? overrideDataPoints,
    int? overrideSteps,
  }) async {
    final now = referenceNow ?? DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day);

    int? totalSteps;
    double totalCalories = 0.0;
    int activeMinutes = 0;
    int workoutMinutes = 0;
    double totalDistanceMeters = 0.0;
    final List<double> heartRateSamples = [];
    double? restingHeartRate;
    int sleepDurationMinutes = 0;
    double? latestWeight;
    double? systolicBp;
    double? diastolicBp;
    double? bloodGlucose;
    double? spo2;
    double? bodyTemp;
    String? lastWorkoutName;
    int? lastWorkoutMinutes;
    DateTime? lastWorkoutEnd;
    final Set<String> sources = {};
    final List<(HealthDataPoint point, ExternalHealthWorkoutInterval interval)>
    workoutEntries = [];

    // 1. Fetch aggregate steps first for guaranteed accuracy (never subtracted on workout overlap)
    try {
      totalSteps = overrideSteps ?? await fetchTodaySteps();
    } catch (e) {
      debugPrint(
        '[HealthSyncService] Error fetching today steps in summary: $e',
      );
    }

    // 2. Query detailed vitals in separate block so unrelated metric failures never crash step summary
    try {
      final dataPoints =
          overrideDataPoints ??
          await _health.getHealthDataFromTypes(
            types: platformReadTypes,
            startTime: midnight,
            endTime: now,
          );

      for (final point in dataPoints) {
        if (point.sourceName.isNotEmpty) {
          sources.add(point.sourceName);
        }

        final value = point.value;
        if (value is NumericHealthValue) {
          final numVal = value.numericValue.toDouble();
          switch (point.type) {
            case HealthDataType.ACTIVE_ENERGY_BURNED:
              totalCalories += numVal;
              break;
            case HealthDataType.EXERCISE_TIME:
              activeMinutes += numVal.round();
              break;
            case HealthDataType.DISTANCE_DELTA:
            case HealthDataType.DISTANCE_WALKING_RUNNING:
              totalDistanceMeters += numVal;
              break;
            case HealthDataType.HEART_RATE:
              heartRateSamples.add(numVal);
              break;
            case HealthDataType.RESTING_HEART_RATE:
              restingHeartRate = numVal;
              break;
            case HealthDataType.WEIGHT:
              latestWeight = numVal;
              break;
            case HealthDataType.BLOOD_PRESSURE_SYSTOLIC:
              systolicBp = numVal;
              break;
            case HealthDataType.BLOOD_PRESSURE_DIASTOLIC:
              diastolicBp = numVal;
              break;
            case HealthDataType.BLOOD_GLUCOSE:
              bloodGlucose = numVal;
              break;
            case HealthDataType.BLOOD_OXYGEN:
              spo2 = numVal;
              break;
            case HealthDataType.BODY_TEMPERATURE:
              bodyTemp = numVal;
              break;
            default:
              break;
          }
        } else if (point.type == HealthDataType.SLEEP_SESSION) {
          final duration = point.dateTo.difference(point.dateFrom).inMinutes;
          if (duration > 0) {
            sleepDurationMinutes += duration;
          }
        } else if (point.type == HealthDataType.WORKOUT) {
          final workoutVal = value is WorkoutHealthValue ? value : null;
          final rawActivity =
              workoutVal?.workoutActivityType.name ?? 'unknown';
          final metaSessionId =
              point.metadata?['health_tribe_session_id']?.toString() ??
              point.metadata?['client_session_id']?.toString();
          final interval = ExternalHealthWorkoutInterval(
            start: point.dateFrom,
            end: point.dateTo,
            distanceMeters: (workoutVal?.totalDistance ?? 0).toDouble(),
            externalWorkoutId: point.uuid,
            healthTribeSessionId: metaSessionId,
            sourceId: point.sourceId,
            sourceName: point.sourceName,
            activityType: rawActivity,
            calories: workoutVal?.totalEnergyBurned?.toDouble(),
            isManualEntry: point.recordingMethod == RecordingMethod.manual,
          );
          workoutEntries.add((point, interval));
        }
      }

      final activeGpsRuns =
          gpsRuns?.toList() ??
          (await _gpsRunWindowLoader?.call(midnight, now)) ??
          const <RecordedGpsRunWindow>[];

      if (workoutEntries.isNotEmpty || activeGpsRuns.isNotEmpty) {
        final dedup = RunHealthDeduplication.filterExternalWorkouts(
          gpsRuns: activeGpsRuns,
          externalWorkouts: workoutEntries.map((e) => e.$2),
        );
        final keptSet = dedup.keptExternalWorkouts.toSet();
        for (final entry in workoutEntries) {
          if (!keptSet.contains(entry.$2)) continue;
          final point = entry.$1;
          final duration = point.dateTo.difference(point.dateFrom).inMinutes;
          if (duration > 0) {
            workoutMinutes += duration;
            if (lastWorkoutEnd == null || point.dateTo.isAfter(lastWorkoutEnd)) {
              lastWorkoutEnd = point.dateTo;
              lastWorkoutMinutes = duration;
              final val = point.value;
              lastWorkoutName = val is WorkoutHealthValue
                  ? _formatWorkoutType(val.workoutActivityType.name)
                  : 'Workout';
            }
          }
        }
        for (final run in activeGpsRuns) {
          if (!run.isRejected && run.duration.inMinutes > 0) {
            workoutMinutes += run.duration.inMinutes;
            if (lastWorkoutEnd == null || run.end.isAfter(lastWorkoutEnd)) {
              lastWorkoutEnd = run.end;
              lastWorkoutMinutes = run.duration.inMinutes;
              lastWorkoutName = 'Running';
            }
          }
        }
        // Only deduct calories explicitly reported by excluded duplicate workouts when positive.
        if (totalCalories > 0) {
          for (final dup in dedup.excludedWorkouts) {
            final cal = dup.interval.calories;
            if (cal != null && cal.isFinite && cal > 0 && totalCalories >= cal) {
              totalCalories -= cal;
            }
          }
        }
        if (dedup.totalDistanceMeters > totalDistanceMeters &&
            totalDistanceMeters == 0) {
          totalDistanceMeters = dedup.totalDistanceMeters;
        }
      }
    } catch (e) {
      debugPrint(
        '[HealthSyncService] fetchTodaySummary detailed vitals error (non-fatal): $e',
      );
    }

    final double? avgHeartRate = heartRateSamples.isNotEmpty
        ? heartRateSamples.reduce((a, b) => a + b) / heartRateSamples.length
        : null;

    return HealthDailySummary(
      date: midnight,
      steps: totalSteps ?? 0,
      hasSteps: totalSteps != null,
      activeCalories: totalCalories,
      activeMinutes: activeMinutes > 0 ? activeMinutes : workoutMinutes,
      distanceMeters: totalDistanceMeters,
      avgHeartRate: avgHeartRate != null
          ? double.parse(avgHeartRate.toStringAsFixed(1))
          : null,
      restingHeartRate: restingHeartRate,
      sleepMinutes: sleepDurationMinutes > 0 ? sleepDurationMinutes : null,
      weightKg: latestWeight,
      systolicBloodPressure: systolicBp,
      diastolicBloodPressure: diastolicBp,
      bloodGlucose: bloodGlucose,
      spo2: spo2,
      bodyTemperature: bodyTemp,
      lastWorkoutName: lastWorkoutName,
      lastWorkoutMinutes: lastWorkoutMinutes,
      sourceApps: sources.toList(),
    );
  }

  String _formatWorkoutType(String raw) {
    if (raw.isEmpty) return 'Workout';
    final words = raw
        .toLowerCase()
        .split('_')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}');
    return words.isEmpty ? 'Workout' : words.join(' ');
  }

  /// Live hardware pedometer stream for sub-second step counting
  Stream<int> get liveStepCountStream {
    return Pedometer.stepCountStream.map((event) => event.steps).handleError((
      error,
    ) {
      debugPrint('[HealthSyncService] Pedometer stream error: $error');
      return 0;
    });
  }

  /// Push normalized daily summary to Health Tribe backend API with deduplication
  Future<bool> syncDailySummaryToBackend(HealthDailySummary summary) async {
    try {
      if (!summary.hasSteps) {
        debugPrint('[HealthSyncService] No valid step data available to sync.');
        return false;
      }

      final source = Platform.isIOS ? 'apple_health' : 'health_connect';

      // 1. Try batch sync endpoint first
      try {
        final res = await ApiService.authPost(
          'api/health/sync-hub',
          body: summary.toJson(),
        );
        if (res.success) {
          debugPrint(
            '[HealthSyncService] Synced via api/health/sync-hub successfully',
          );
          _lastSyncedSteps = summary.steps;
          _lastSyncTime = DateTime.now();
          unawaited(
            EngagementHooks.onStepsSynced(
              date: summary.date.toIso8601String().substring(0, 10),
              steps: summary.steps,
              recordedAt: summary.date,
              syncedAt: _lastSyncTime,
            ),
          );
          return true;
        }
      } catch (e) {
        debugPrint('[HealthSyncService] Batch sync-hub non-fatal fallback: $e');
      }

      // 2. Resilient fallback: log core vitals to existing api/health/vitals endpoint
      // Avoid duplicate API requests if steps haven't changed in the last 5 minutes
      final isDuplicate =
          summary.steps == _lastSyncedSteps &&
          _lastSyncTime != null &&
          DateTime.now().difference(_lastSyncTime!) <
              const Duration(minutes: 5);

      if (isDuplicate) {
        debugPrint(
          '[HealthSyncService] Steps (${summary.steps}) unchanged since last sync. Skipping duplicate backend post.',
        );
        return true;
      }

      final fallbackFutures = <Future<ApiResponse>>[];

      // Post steps (including legitimate 0) so the backend record is created
      fallbackFutures.add(
        ApiService.authPost(
          'api/health/vitals',
          body: {
            'metric_type': 'steps',
            'value': summary.steps.toDouble(),
            'unit': 'count',
            'source': source,
          },
        ),
      );

      if (summary.avgHeartRate != null && summary.avgHeartRate! > 0) {
        fallbackFutures.add(
          ApiService.authPost(
            'api/health/vitals',
            body: {
              'metric_type': 'heart_rate',
              'value': summary.avgHeartRate!,
              'unit': 'bpm',
              'source': source,
            },
          ),
        );
      }
      if (summary.weightKg != null && summary.weightKg! > 0) {
        fallbackFutures.add(
          ApiService.authPost(
            'api/health/vitals',
            body: {
              'metric_type': 'weight',
              'value': summary.weightKg!,
              'unit': 'kg',
              'source': source,
            },
          ),
        );
      }
      if (summary.sleepMinutes != null && summary.sleepMinutes! > 0) {
        fallbackFutures.add(
          ApiService.authPost(
            'api/health/vitals',
            body: {
              'metric_type': 'sleep',
              'value': summary.sleepMinutes!.toDouble(),
              'unit': 'minutes',
              'source': source,
            },
          ),
        );
      }

      if (fallbackFutures.isNotEmpty) {
        final responses = await Future.wait(fallbackFutures);
        final anySuccess = responses.any((r) => r.success);
        if (anySuccess) {
          _lastSyncedSteps = summary.steps;
          _lastSyncTime = DateTime.now();
        }
        return anySuccess;
      }

      return true;
    } catch (e) {
      debugPrint('[HealthSyncService] syncDailySummaryToBackend error: $e');
      return false;
    }
  }
}
