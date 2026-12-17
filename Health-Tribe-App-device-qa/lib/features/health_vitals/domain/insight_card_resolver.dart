import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:intl/intl.dart';

/// A single metric slot rendered inside the Insights Fitness or Health card.
class InsightMetricSlot {
  final String key;
  final String label;
  final String value;
  final String unit;
  final String? goalText;
  final bool hasData;

  const InsightMetricSlot({
    required this.key,
    required this.label,
    required this.value,
    this.unit = '',
    this.goalText,
    this.hasData = true,
  });
}

/// Resolved presentation model for `_InsightFitnessCard`.
class InsightFitnessViewModel {
  final InsightMetricSlot primary;
  final InsightMetricSlot secondary;
  final String? badgeText;
  final String? footerText;

  const InsightFitnessViewModel({
    required this.primary,
    required this.secondary,
    this.badgeText,
    this.footerText,
  });
}

/// Resolved presentation model for `_InsightHealthCard`.
class InsightHealthViewModel {
  final List<InsightMetricSlot> slots;
  final bool needsHealthConnection;
  final String connectLabel;

  const InsightHealthViewModel({
    required this.slots,
    this.needsHealthConnection = false,
    required this.connectLabel,
  });
}

/// Pure resolver that selects the most relevant Fitness & Health metrics
/// based on available Health Connect / Apple Health data and `diseaseProfile`.
class InsightCardResolver {
  const InsightCardResolver._();

  static InsightFitnessViewModel resolveFitness(HealthProvider health) {
    final summary = health.latestSummary;
    final stepsVital =
        health.getLatestVital('steps') ?? health.getLatestVital('step_count');
    final int? stepsInt =
        health.todaySteps ??
        _toInt(stepsVital?['value']);

    final String stepsText;
    if (health.isSyncingHealthHub && stepsInt == null) {
      stepsText = '---';
    } else if (stepsInt != null) {
      stepsText = stepsInt >= 1000
          ? NumberFormat('#,###').format(stepsInt)
          : stepsInt.toString();
    } else {
      stepsText = '----';
    }

    final primary = InsightMetricSlot(
      key: 'steps',
      label: 'Steps',
      value: stepsText,
      unit: 'steps',
      goalText: 'Goal 10 k',
      hasData: stepsInt != null,
    );

    // Secondary metric priority: Active Burn -> Active Time -> Distance -> Floors
    final activeCaloriesVal =
        _positiveNum(summary?.activeCalories) ??
        _firstVitalNum(health, [
          'active_calories',
          'active_energy_burned',
          'active_energy',
          'calories_burned',
        ]);
    final activeMinutesVal =
        _positiveNum(summary?.activeMinutes) ??
        _firstVitalNum(health, [
          'exercise_time',
          'active_minutes',
          'workout_duration',
        ]);
    final distanceKmVal =
        (summary != null && summary.distanceMeters > 0)
            ? summary.distanceMeters / 1000.0
            : _firstVitalNum(health, [
                'distance',
                'walking_running_distance',
                'distance_walking_running',
              ]);
    final floorsVal = _firstVitalNum(health, [
      'flights_climbed',
      'flights',
      'stairs',
    ]);

    late final InsightMetricSlot secondary;
    if (activeCaloriesVal != null) {
      secondary = InsightMetricSlot(
        key: 'active_calories',
        label: 'Active Burn',
        value: activeCaloriesVal.round().toString(),
        unit: 'kcal',
        goalText: 'Goal 500 kcal',
      );
    } else if (activeMinutesVal != null) {
      secondary = InsightMetricSlot(
        key: 'exercise_time',
        label: 'Active Time',
        value: activeMinutesVal.round().toString(),
        unit: 'mins',
        goalText: 'Goal 30 mins',
      );
    } else if (distanceKmVal != null) {
      secondary = InsightMetricSlot(
        key: 'distance',
        label: 'Distance',
        value: distanceKmVal.toStringAsFixed(1),
        unit: 'km',
        goalText: 'Goal 5.0 km',
      );
    } else if (floorsVal != null) {
      secondary = InsightMetricSlot(
        key: 'flights_climbed',
        label: 'Floors',
        value: floorsVal.round().toString(),
        unit: 'floors',
        goalText: 'Goal 10 floors',
      );
    } else {
      secondary = const InsightMetricSlot(
        key: 'active_calories',
        label: 'Active Burn',
        value: '--',
        unit: 'kcal',
        goalText: 'Goal 500 kcal',
        hasData: false,
      );
    }

    final String? badgeText =
        activeMinutesVal != null && activeMinutesVal > 0
            ? '${activeMinutesVal.round()}m active'
            : null;

    String? footerText;
    if (summary?.lastWorkoutName != null &&
        (summary?.lastWorkoutMinutes ?? 0) > 0) {
      footerText =
          'Last: ${summary!.lastWorkoutName} · ${summary.lastWorkoutMinutes}m';
    } else if (health.isHealthHubConnected && stepsInt != null) {
      footerText = '${health.healthSourceLabel} synced';
    }

    return InsightFitnessViewModel(
      primary: primary,
      secondary: secondary,
      badgeText: badgeText,
      footerText: footerText,
    );
  }

  static InsightHealthViewModel resolveHealth(HealthProvider health) {
    final summary = health.latestSummary;
    final candidates = _buildHealthCandidates(health, summary);
    final priorityOrder = _healthPriorityOrder(health.diseaseProfile);

    final List<InsightMetricSlot> available = [];
    final List<InsightMetricSlot> missing = [];

    for (final key in priorityOrder) {
      final slot = candidates[key];
      if (slot == null) continue;
      if (slot.hasData) {
        available.add(slot);
      } else {
        missing.add(slot);
      }
    }

    final slots = <InsightMetricSlot>[
      ...available.take(3),
      if (available.length < 3) ...missing.take(3 - available.length),
    ];

    final bool hasAnyHealthData = available.isNotEmpty;
    final bool needsConnection =
        !health.isHealthHubConnected && !hasAnyHealthData;

    return InsightHealthViewModel(
      slots: slots,
      needsHealthConnection: needsConnection,
      connectLabel: 'Connect ${health.healthSourceLabel}',
    );
  }

  static List<String> _healthPriorityOrder(Map<String, dynamic>? profile) {
    final profileText = (profile?.values.join(' ') ?? '').toLowerCase();
    final hasBpFocus =
        profileText.contains('hypertension') ||
        profileText.contains('blood pressure') ||
        profileText.contains('heart') ||
        profileText.contains('cardiac');
    final hasSugarFocus =
        profileText.contains('diabetes') ||
        profileText.contains('sugar') ||
        profileText.contains('glucose');

    final pinned = <String>[];
    if (hasBpFocus) {
      pinned.addAll(['bp', 'pulse']);
    }
    if (hasSugarFocus) {
      pinned.add('sugar');
    }

    const defaults = ['sleep', 'pulse', 'spo2', 'bp', 'sugar', 'weight'];
    for (final key in defaults) {
      if (!pinned.contains(key)) {
        pinned.add(key);
      }
    }
    return pinned;
  }

  static Map<String, InsightMetricSlot> _buildHealthCandidates(
    HealthProvider health,
    HealthDailySummary? summary,
  ) {
    // Sleep
    final sleepMins =
        summary?.sleepMinutes ??
        _firstVitalNum(health, ['sleep', 'sleep_minutes', 'sleep_session'])
            ?.round();
    final sleepSlot = InsightMetricSlot(
      key: 'sleep',
      label: 'Sleep',
      value: sleepMins != null && sleepMins > 0 ? _formatSleep(sleepMins) : '--',
      hasData: sleepMins != null && sleepMins > 0,
    );

    // Pulse (prefer avg HR, fallback to resting HR)
    final pulseVal =
        _positiveNum(summary?.avgHeartRate) ??
        _positiveNum(summary?.restingHeartRate) ??
        _firstVitalNum(health, ['heart_rate', 'resting_heart_rate']);
    final pulseSlot = InsightMetricSlot(
      key: 'pulse',
      label: 'Pulse',
      value: pulseVal != null ? '${pulseVal.round()} bpm' : '--',
      hasData: pulseVal != null,
    );

    // SpO2
    final spo2Val =
        _positiveNum(summary?.spo2) ??
        _firstVitalNum(health, ['spo2', 'blood_oxygen']);
    final spo2Slot = InsightMetricSlot(
      key: 'spo2',
      label: 'SpO₂',
      value: spo2Val != null ? '${spo2Val.round()}%' : '--',
      hasData: spo2Val != null,
    );

    // Blood Pressure
    final bpCombined = health.getLatestVital('blood_pressure')?['value'];
    final sysVal =
        _positiveNum(summary?.systolicBloodPressure) ??
        _firstVitalNum(health, ['blood_pressure_systolic']);
    final diaVal =
        _positiveNum(summary?.diastolicBloodPressure) ??
        _firstVitalNum(health, ['blood_pressure_diastolic']);
    String? bpDisplay;
    if (sysVal != null && diaVal != null) {
      bpDisplay = '${sysVal.round()}/${diaVal.round()}';
    } else if (bpCombined != null && bpCombined.toString().trim().isNotEmpty) {
      bpDisplay = bpCombined.toString().trim();
    } else if (sysVal != null) {
      bpDisplay = '${sysVal.round()}';
    }
    final bpSlot = InsightMetricSlot(
      key: 'bp',
      label: 'BP',
      value: bpDisplay ?? '--',
      hasData: bpDisplay != null,
    );

    // Blood Sugar
    final sugarVal =
        _positiveNum(summary?.bloodGlucose) ??
        _firstVitalNum(health, ['blood_sugar', 'blood_glucose']);
    final sugarSlot = InsightMetricSlot(
      key: 'sugar',
      label: 'Sugar',
      value: sugarVal != null ? '${sugarVal.round()} mg' : '--',
      hasData: sugarVal != null,
    );

    // Weight
    final weightVal =
        _positiveNum(summary?.weightKg) ??
        _firstVitalNum(health, ['weight', 'weight_kg']);
    final weightSlot = InsightMetricSlot(
      key: 'weight',
      label: 'Weight',
      value: weightVal != null ? '${weightVal.toStringAsFixed(1)} kg' : '--',
      hasData: weightVal != null,
    );

    return {
      'sleep': sleepSlot,
      'pulse': pulseSlot,
      'spo2': spo2Slot,
      'bp': bpSlot,
      'sugar': sugarSlot,
      'weight': weightSlot,
    };
  }

  static String _formatSleep(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  static int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is num) return val.round();
    return int.tryParse(val.toString().trim());
  }

  static double? _positiveNum(num? val) {
    if (val == null || val <= 0) return null;
    return val.toDouble();
  }

  static double? _firstVitalNum(HealthProvider health, List<String> keys) {
    for (final key in keys) {
      final vital = health.getLatestVital(key);
      if (vital == null) continue;
      final raw = vital['value'];
      final parsed = raw is num
          ? raw.toDouble()
          : double.tryParse(raw?.toString().trim() ?? '');
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }
}
