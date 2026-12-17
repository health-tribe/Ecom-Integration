import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  HealthSyncService._internal();

  final Health _health = Health();
  static const String _prefKeyConnected = 'health_sync_connected';
  static const String _prefKeyFullConnected =
      'health_sync_full_permissions_v1';
  static const String _prefKeyPermissionDenied =
      'health_sync_permission_denied';

  int? _lastSyncedSteps;
  DateTime? _lastSyncTime;

  // Primary step types for lightweight and focused syncing
  static const List<HealthDataType> stepTypes = [HealthDataType.STEPS];

  // Cross-platform health metrics supported on both iOS HealthKit and Android Health Connect
  static const List<HealthDataType> readTypes = [
    HealthDataType.STEPS,
    HealthDataType.HEART_RATE,
    HealthDataType.RESTING_HEART_RATE,
    HealthDataType.HEART_RATE_VARIABILITY_SDNN,
    HealthDataType.ACTIVE_ENERGY_BURNED,
    HealthDataType.BASAL_ENERGY_BURNED,
    HealthDataType.WEIGHT,
    HealthDataType.BLOOD_PRESSURE_SYSTOLIC,
    HealthDataType.BLOOD_PRESSURE_DIASTOLIC,
    HealthDataType.BLOOD_GLUCOSE,
    HealthDataType.BLOOD_OXYGEN,
    HealthDataType.BODY_TEMPERATURE,
    HealthDataType.RESPIRATORY_RATE,
    HealthDataType.WORKOUT,
  ];

  static List<HealthDataType> get _platformSleepTypes => Platform.isIOS
      ? const [
          HealthDataType.SLEEP_ASLEEP,
          HealthDataType.SLEEP_DEEP,
          HealthDataType.SLEEP_REM,
          HealthDataType.SLEEP_LIGHT,
          HealthDataType.SLEEP_IN_BED,
        ]
      : const [HealthDataType.SLEEP_SESSION];

  static List<HealthDataType> get _platformNonSleepReadTypes => [
    ...readTypes,
    if (Platform.isAndroid) HealthDataType.DISTANCE_DELTA,
    if (Platform.isIOS) HealthDataType.DISTANCE_WALKING_RUNNING,
    if (Platform.isIOS) HealthDataType.EXERCISE_TIME,
    if (Platform.isIOS) HealthDataType.FLIGHTS_CLIMBED,
  ];

  /// Platform-appropriate read types across fitness, workouts, sleep, and vitals.
  /// Crucially excludes Android-only `SLEEP_SESSION` on iOS so HealthKit never
  /// rejects the batch permission/query request.
  static List<HealthDataType> get platformReadTypes => [
    ..._platformNonSleepReadTypes,
    ..._platformSleepTypes,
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

  /// Whether full fitness + vitals permissions (sleep, HR, workouts, calories, etc.) were requested.
  Future<bool> hasFullFitnessPermissions() async {
    try {
      if (Platform.isAndroid) {
        final available = await isHealthAvailable();
        if (!available) return false;
        final has = await _health.hasPermissions(platformReadTypes);
        return has == true;
      } else if (Platform.isIOS) {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getBool(_prefKeyFullConnected) ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[HealthSyncService] hasFullFitnessPermissions error: $e');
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
      if (!stepsOnly) {
        await prefs.setBool(_prefKeyFullConnected, isSuccess);
      }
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

  /// Fetch comprehensive daily summary for today
  Future<HealthDailySummary> fetchTodaySummary() async {
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day);

    int? totalSteps;
    double totalCalories = 0.0;
    double workoutCalories = 0.0;
    int activeMinutes = 0;
    int workoutMinutes = 0;
    double totalDistanceMeters = 0.0;
    final List<double> heartRateSamples = [];
    double? restingHeartRate;
    int sleepStageMinutes = 0;
    int sleepAsleepMinutes = 0;
    int sleepSessionMinutes = 0;
    int sleepInBedMinutes = 0;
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

    // 1. Fetch aggregate steps first for guaranteed accuracy
    try {
      totalSteps = await fetchTodaySteps();
    } catch (e) {
      debugPrint(
        '[HealthSyncService] Error fetching today steps in summary: $e',
      );
    }

    // 2. Query non-sleep fitness, workouts, and vitals for today
    try {
      final queryTypes = _platformNonSleepReadTypes
          .where((t) => t != HealthDataType.STEPS)
          .toList(growable: false);
      final dataPoints = await _health.getHealthDataFromTypes(
        types: queryTypes,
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
              // HealthKit often returns SpO2 as fraction (0.98) rather than percentage (98)
              spo2 = (numVal > 0 && numVal <= 1.5) ? numVal * 100.0 : numVal;
              break;
            case HealthDataType.BODY_TEMPERATURE:
              bodyTemp = numVal;
              break;
            default:
              break;
          }
        } else if (point.type == HealthDataType.WORKOUT) {
          final duration = point.dateTo.difference(point.dateFrom).inMinutes;
          if (value is WorkoutHealthValue) {
            workoutCalories += (value.totalEnergyBurned ?? 0).toDouble();
          }
          if (duration > 0) {
            workoutMinutes += duration;
            if (lastWorkoutEnd == null || point.dateTo.isAfter(lastWorkoutEnd)) {
              lastWorkoutEnd = point.dateTo;
              lastWorkoutMinutes = duration;
              if (value is WorkoutHealthValue) {
                lastWorkoutName = _formatWorkoutType(
                  value.workoutActivityType.name,
                );
              } else {
                lastWorkoutName = 'Workout';
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint(
        '[HealthSyncService] fetchTodaySummary detailed vitals error (non-fatal): $e',
      );
    }

    // 3. Query overnight sleep (from 16:00 previous day through now)
    try {
      final sleepWindowStart = midnight.subtract(const Duration(hours: 8));
      final sleepPoints = await _health.getHealthDataFromTypes(
        types: _platformSleepTypes,
        startTime: sleepWindowStart,
        endTime: now,
      );
      for (final point in sleepPoints) {
        if (point.sourceName.isNotEmpty) {
          sources.add(point.sourceName);
        }
        final duration = point.dateTo.difference(point.dateFrom).inMinutes;
        if (duration <= 0) continue;
        switch (point.type) {
          case HealthDataType.SLEEP_DEEP:
          case HealthDataType.SLEEP_REM:
          case HealthDataType.SLEEP_LIGHT:
            sleepStageMinutes += duration;
            break;
          case HealthDataType.SLEEP_ASLEEP:
            sleepAsleepMinutes += duration;
            break;
          case HealthDataType.SLEEP_SESSION:
            sleepSessionMinutes += duration;
            break;
          case HealthDataType.SLEEP_IN_BED:
            sleepInBedMinutes += duration;
            break;
          default:
            break;
        }
      }
    } catch (e) {
      debugPrint(
        '[HealthSyncService] fetchTodaySummary sleep error (non-fatal): $e',
      );
    }

    final int sleepDurationMinutes = sleepStageMinutes > 0
        ? sleepStageMinutes
        : (sleepAsleepMinutes > 0
              ? sleepAsleepMinutes
              : (sleepSessionMinutes > 0
                    ? sleepSessionMinutes
                    : sleepInBedMinutes));

    if (totalCalories <= 0 && workoutCalories > 0) {
      totalCalories = workoutCalories;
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
      final hasAnyMetric =
          summary.hasSteps ||
          summary.activeCalories > 0 ||
          summary.activeMinutes > 0 ||
          summary.avgHeartRate != null ||
          summary.restingHeartRate != null ||
          summary.sleepMinutes != null ||
          summary.lastWorkoutMinutes != null ||
          summary.weightKg != null ||
          summary.spo2 != null ||
          summary.systolicBloodPressure != null ||
          summary.bloodGlucose != null ||
          summary.bodyTemperature != null;
      if (!hasAnyMetric) {
        debugPrint('[HealthSyncService] No valid health data available to sync.');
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
