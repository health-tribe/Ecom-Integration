import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/features/health_vitals/domain/insight_card_resolver.dart';

void main() {
  group('InsightCardResolver.resolveFitness', () {
    test('prefers Active Burn over Distance and Floors when available', () {
      final health = HealthProvider();
      health.seedInsightStateForTest(
        todaySteps: 7840,
        hasStepPermission: true,
        latestSummary: HealthDailySummary(
          date: DateTime(2026, 12, 11),
          steps: 7840,
          activeCalories: 420,
          activeMinutes: 32,
          distanceMeters: 5600,
          lastWorkoutName: 'Running',
          lastWorkoutMinutes: 25,
        ),
      );

      final model = InsightCardResolver.resolveFitness(health);

      expect(model.primary.value, '7,840');
      expect(model.secondary.key, 'active_calories');
      expect(model.secondary.value, '420');
      expect(model.secondary.unit, 'kcal');
      expect(model.badgeText, '32m active');
      expect(model.footerText, 'Last: Running · 25m');
    });

    test('falls back to Distance when Active Burn and Active Time are absent', () {
      final health = HealthProvider();
      health.seedInsightStateForTest(
        todaySteps: 5120,
        hasStepPermission: true,
        vitals: [
          {'metric_type': 'distance', 'value': 3.8},
        ],
      );

      final model = InsightCardResolver.resolveFitness(health);

      expect(model.secondary.key, 'distance');
      expect(model.secondary.value, '3.8');
      expect(model.secondary.unit, 'km');
    });
  });

  group('InsightCardResolver.resolveHealth', () {
    test('auto-fills Sleep, Pulse, and SpO2 for wearable user', () {
      final health = HealthProvider();
      health.seedInsightStateForTest(
        hasStepPermission: true,
        lastHealthSyncAt: DateTime.now().subtract(const Duration(minutes: 2)),
        latestSummary: HealthDailySummary(
          date: DateTime(2026, 12, 11),
          steps: 6000,
          activeCalories: 300,
          sleepMinutes: 440,
          avgHeartRate: 64,
          spo2: 98,
        ),
      );

      final model = InsightCardResolver.resolveHealth(health);

      expect(model.needsHealthConnection, isFalse);
      expect(model.slots.map((s) => s.key).toList(), ['sleep', 'pulse', 'spo2']);
      expect(model.slots[0].value, '7h 20m');
      expect(model.slots[1].value, '64 bpm');
      expect(model.slots[2].value, '98%');
    });

    test('pins BP and Pulse first when diseaseProfile indicates hypertension', () {
      final health = HealthProvider();
      health.seedInsightStateForTest(
        hasStepPermission: true,
        diseaseProfile: {'condition': 'Hypertension'},
        latestSummary: HealthDailySummary(
          date: DateTime(2026, 12, 11),
          steps: 4000,
          activeCalories: 150,
          sleepMinutes: 420,
          avgHeartRate: 74,
          systolicBloodPressure: 122,
          diastolicBloodPressure: 80,
          spo2: 98,
        ),
      );

      final model = InsightCardResolver.resolveHealth(health);

      expect(model.slots.map((s) => s.key).toList(), ['bp', 'pulse', 'sleep']);
      expect(model.slots[0].value, '122/80');
    });

    test('requests Health Connect / Apple Health connection when disconnected and empty', () {
      final health = HealthProvider();

      final model = InsightCardResolver.resolveHealth(health);

      expect(model.needsHealthConnection, isTrue);
      expect(model.connectLabel, startsWith('Connect '));
    });
  });
}
